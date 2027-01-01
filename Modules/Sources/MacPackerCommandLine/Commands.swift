//
//  Commands.swift
//  macpacker
//

import ArgumentParser
import Core
import Foundation
import Swift7zip

struct MacPackerCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "macpacker",
        abstract: "Open, extract, test and create archives — MacPacker on the command line.",
        discussion: """
        Short forms work too: macpacker x archive.7z -oOut -pSecret,
        macpacker a -tzip -mx=9 backup.zip Documents, macpacker l, t, d, h.

        Exit codes: 0 ok, 1 warning (not every entry could be checked),
        2 error, 7 command-line error, 255 cancelled.
        """,
        // the release's version, which scripts/build-command-line-tool.sh links
        // in; a build of the package itself is 0.0.0-dev, as the app's is
        version: EmbeddedSection.data(segment: "__TEXT", section: CommandLineTool.versionSection)
            .map { String(decoding: $0, as: UTF8.self) } ?? "0.0.0-dev",
        subcommands: [List.self, Extract.self, Test.self, Create.self, Delete.self, Info.self, Checksum.self, Formats.self, Skill.self]
    )
}

// MARK: list

struct List: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List the contents of an archive.",
        aliases: ["l", "ls"])

    @Argument(help: "The archive.") var archive: String
    @Flag(help: "One block of properties per entry.") var details = false
    @Flag(help: "Print JSON.") var json = false
    @Flag(name: .customLong("no-hidden"), help: "Leave out hidden entries (.DS_Store, ._*).") var noHidden = false
    @Option(help: ArgumentHelp("Read file names in this encoding (shiftJIS, gb18030, dosLatin, …). Default: detected.", valueName: "encoding")) var encoding: String?
    @OptionGroup var passwordOptions: PasswordOptions
    @OptionGroup var engineOptions: EngineOptions
    @OptionGroup var output: OutputOptions

    func run() async throws {
        let url = URL(commandLinePath: archive)
        try requireExisting(url)
        let session = try await Session(output: output, engine: engineOptions, password: passwordOptions.resolve(for: url.lastPathComponent))
        let state = try await opened(url, in: session, encoding: encoding)
        let entries = await Listing.entries(of: state, includeHidden: !noHidden)
        try await Listing.print(entries, archive: url, state: state, json: json, details: details)
    }
}

// MARK: extract

struct Extract: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Extract archives.",
        discussion: """
        Without --output, archives are extracted into the current folder. With
        --smart (the default) an archive with more than one item at its top
        level gets a folder named after it, so nothing spills out loose.
        """,
        aliases: ["x"])

    @Argument(help: "The archives to extract.") var archives: [String]
    @Option(name: .shortAndLong, help: ArgumentHelp("Folder to extract into.", valueName: "folder")) var output: String?
    @Flag(help: "Extract next to each archive, like Finder's Extract Here.") var here = false
    @Flag(name: .customLong("to-folder"), help: "Extract each archive into a new folder named after it.") var toFolder = false
    @Flag(inversion: .prefixedNo, help: "Wrap the contents in a folder when they would spill out.") var smart = true
    @Option(name: [.customShort("i"), .customLong("entry")], help: ArgumentHelp("Extract only this entry (a path inside the archive). Repeatable.", valueName: "path"))
    var entries: [String] = []
    @Flag(help: .hidden) var flat = false
    @Flag(help: "Print JSON.") var json = false
    @OptionGroup var passwordOptions: PasswordOptions
    @OptionGroup var engineOptions: EngineOptions
    @OptionGroup var outputOptions: OutputOptions

    func validate() throws {
        guard !archives.isEmpty else { throw ValidationError("Name at least one archive.") }
        if flat { throw ValidationError("e (extract without paths) is not supported yet; use x.") }
        if here && output != nil { throw ValidationError("--here and --output exclude each other.") }
        if !entries.isEmpty && archives.count > 1 { throw ValidationError("--entry needs exactly one archive.") }
        if !entries.isEmpty && toFolder { throw ValidationError("--entry and --to-folder exclude each other.") }
    }

    func run() async throws {
        let session = try await Session(output: outputOptions, engine: engineOptions, password: passwordOptions.resolve(for: archives[0]), json: json)
        var worst = ExitStatus.ok
        for path in archives {
            try await session.next()
            let url = URL(commandLinePath: path)
            try requireExisting(url)
            let target = here ? url.deletingLastPathComponent() : URL(commandLinePath: output ?? ".")
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            let status = await extract(url, to: target, session: session)
            worst = max(worst, status)
        }
        await session.results.print()
        if worst != ExitStatus.ok { throw CommandFailure(message: "", code: worst) }
    }

    @MainActor
    private func extract(_ url: URL, to target: URL, session: Session) async -> Int32 {
        if !entries.isEmpty {
            return await extractEntries(url, to: target, session: session)
        }
        let result: ArchiveExtractOutcome
        if toFolder {
            let made = await session.actions.extractToFolder(url, in: target, replacing: outputOptions.writesOver)
            result = ArchiveExtractOutcome(outcome: made.result.outcome, added: made.folder.map { [$0] } ?? [])
        } else {
            result = await session.actions.extract(url, into: target, smart: smart, replacing: outputOptions.writesOver)
        }
        session.progress.clear()
        let outcome = session.passwords.explain(result.outcome)
        let added = result.added.sorted { $0.lastPathComponent < $1.lastPathComponent }
        session.results.report(outcome, verb: "Extracted", url: url, detail: added.map(\.lastPathComponent), fields: ["extracted": added.map(\.path)])
        return code(for: outcome)
    }

    /// The entries named, each in the folders it is in inside the archive:
    /// docs/a.txt lands in <target>/docs/a.txt, beside src/a.txt.
    @MainActor
    private func extractEntries(_ url: URL, to target: URL, session: Session) async -> Int32 {
        let failed = { (reason: String) -> Int32 in
            session.results.report(.failed(reason), verb: "Extracted", url: url, detail: [])
            return ExitStatus.fatal
        }
        let state: ArchiveState
        do {
            state = try await opened(url, in: session)
        } catch {
            return failed((error as? CommandFailure)?.message ?? error.localizedDescription)
        }
        if let reason = state.openError {
            return failed(reason)
        }
        // by the folder they are in, in the order named
        var groups: [(folder: [String], items: [ArchiveItem])] = []
        for path in entries {
            guard let item = Listing.item(atPath: path, in: state) else {
                return failed("no entry \(path)")
            }
            let folder = Array(path.split(separator: "/").map(String.init).dropLast())
            if let index = groups.firstIndex(where: { $0.folder == folder }) {
                groups[index].items.append(item)
            } else {
                groups.append((folder, [item]))
            }
        }
        var written: [String] = []
        var extracted: [String] = []
        var outcome = ArchiveActionOutcome.done
        for group in groups where outcome == .done {
            let folder: URL
            do {
                folder = try Self.folder(group.folder, in: target)
            } catch {
                outcome = .failed((error as? CommandFailure)?.message ?? error.localizedDescription)
                break
            }
            let jobsBefore = Set(session.center.jobs.map(\.id))
            let placed = await state.extract(items: group.items, to: folder, smart: false, replacing: outputOptions.writesOver).value
            outcome = session.center.jobs.last { !jobsBefore.contains($0.id) }.map { job -> ArchiveActionOutcome in
                switch job.state {
                case .done: .done
                case .cancelled: .cancelled
                case .failed(let reason): .failed(reason)
                case .running: .failed("still running")
                }
            } ?? .failed("nothing was extracted")
            // as the extraction named it
            let sorted = placed.sorted { $0.lastPathComponent < $1.lastPathComponent }
            written += sorted.map { (group.folder + [$0.lastPathComponent]).joined(separator: "/") }
            extracted += sorted.map(\.path)
        }
        session.progress.clear()
        outcome = session.passwords.explain(outcome)
        session.results.report(outcome, verb: "Extracted", url: url, detail: written, fields: ["extracted": extracted])
        return code(for: outcome)
    }

    /// `target`/`names`, made folder by folder inside `target` and never
    /// through a link that is there: what is extracted stays below `target`.
    static func folder(_ names: [String], in target: URL) throws -> URL {
        var folder = target
        for name in names {
            guard name != "..", name != "." else { throw CommandFailure(message: "\(name) is not a folder name") }
            folder.appendPathComponent(name, isDirectory: true)
            // the link itself, not what it points to
            switch (try? FileManager.default.attributesOfItem(atPath: folder.path))?[.type] as? FileAttributeType {
            case nil: try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            case .typeDirectory?: continue
            default: throw CommandFailure(message: "\(folder.path) is not a folder")
            }
        }
        return folder
    }
}

// MARK: test

struct Test: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Check that every entry decompresses and matches its checksum. Writes nothing.",
        aliases: ["t"])

    @Argument(help: "The archives to test.") var archives: [String]
    @Flag(help: "Print JSON.") var json = false
    @OptionGroup var passwordOptions: PasswordOptions
    @OptionGroup var engineOptions: EngineOptions
    @OptionGroup var output: OutputOptions

    func run() async throws {
        let session = try await Session(output: output, engine: engineOptions, password: passwordOptions.resolve(for: archives.first ?? ""))
        var worst = ExitStatus.ok
        var report: [[String: Any]] = []
        for path in archives {
            try await session.next()
            let url = URL(commandLinePath: path)
            try requireExisting(url)
            let tested = await session.actions.test(url)
            await session.progress.clear()
            let status: Int32
            let verdict: String
            if let result = tested.result {
                if result.isIntact { status = ExitStatus.ok; verdict = "ok" }
                else if result.isDamaged { status = ExitStatus.fatal; verdict = "damaged" }
                else { status = ExitStatus.warning; verdict = "unchecked" }
                if !json {
                    Console.info("\(url.lastPathComponent): \(verdict == "ok" ? "OK" : verdict == "damaged" ? "DAMAGED" : "NOT FULLY CHECKED")")
                    for name in result.damagedEntries { Console.info("  damaged:   \(name)") }
                    for name in result.uncheckedEntries { Console.info("  unchecked: \(name)") }
                    if let damage = result.archiveDamage { Console.info("  archive:   \(damage.rawValue)") }
                }
                report.append([
                    "archive": url.path, "result": verdict,
                    "damagedEntries": result.damagedEntries, "uncheckedEntries": result.uncheckedEntries,
                    "archiveDamage": result.archiveDamage?.rawValue ?? NSNull()
                ])
            } else {
                let outcome = await session.passwords.explain(tested.outcome)
                status = code(for: outcome)
                if case .failed(let reason) = outcome {
                    if !json { Console.error("\(url.lastPathComponent): \(reason)") }
                    report.append(["archive": url.path, "result": "error", "error": reason])
                } else {
                    report.append(["archive": url.path, "result": "cancelled"])
                }
            }
            worst = max(worst, status)
        }
        if json { Console.json(report) }
        if worst != ExitStatus.ok { throw CommandFailure(message: "", code: worst) }
    }
}

// MARK: create

struct Create: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Create an archive, or add files to an existing one.",
        discussion: """
        The format follows the archive's extension (.zip or .7z) unless --format
        says otherwise. Naming an archive that exists adds the files to it, for
        formats MacPacker can write.

        With --each, every input becomes its own archive and no archive name is
        given: macpacker create --each -o Archives photos/*.
        """,
        aliases: ["a", "add", "compress"])

    @Argument(help: "The archive to write, then the files and folders to put in it.") var paths: [String]
    @Option(name: [.customShort("t"), .long], help: ArgumentHelp("zip or 7z.", valueName: "format")) var format: String?
    @Option(name: .shortAndLong, help: ArgumentHelp("Compression level 0 (store) to 9 (ultra). Default 5.", valueName: "0-9")) var level: UInt32?
    @Option(name: .shortAndLong, help: ArgumentHelp("deflate, lzma, lzma2, bzip2, ppmd, copy.", valueName: "method")) var method: String?
    @Option(help: ArgumentHelp("zip encryption: aes256 (default) or zipcrypto.", valueName: "kind")) var encryption: String?
    @Flag(name: .customLong("encrypt-names"), help: "7z: encrypt the file names too.") var encryptNames = false
    @Flag(inversion: .prefixedNo, help: "7z: solid compression.") var solid: Bool?
    @Option(help: ArgumentHelp("Dictionary size, e.g. 64m.", valueName: "size")) var dictionary: String?
    @Option(name: .customLong("word-size"), help: ArgumentHelp("Word size, e.g. 64.", valueName: "n")) var wordSize: UInt32?
    @Option(name: .customLong("volume-size"), help: ArgumentHelp("Split into volumes of this size, e.g. 100m, 4g.", valueName: "size")) var volumeSize: String?
    @Flag(name: .customLong("exclude-mac-data"), help: "Leave out .DS_Store, __MACOSX and resource forks.") var excludeMacData = false
    @Flag(name: .customLong("for-windows"), help: "A zip for Windows: no Mac-specific data.") var forWindows = false
    @Flag(help: "Every input becomes its own archive.") var each = false
    @Flag(help: "Archive what is inside the folder, without the folder itself.") var contents = false
    @Option(name: .shortAndLong, help: ArgumentHelp("With --each: folder for the archives (default: next to each input).", valueName: "folder")) var output: String?
    @Flag(help: "Print JSON.") var json = false
    @OptionGroup var passwordOptions: PasswordOptions
    @OptionGroup var outputOptions: OutputOptions

    func validate() throws {
        if each {
            guard !paths.isEmpty else { throw ValidationError("Name the files to compress.") }
        } else {
            guard paths.count >= 2 else { throw ValidationError("Name the archive, then the files to put in it.") }
        }
        if contents && (each || paths.count != 2) { throw ValidationError("--contents takes the archive and one folder.") }
        if let level, level > 9 { throw ValidationError("--level is 0 to 9.") }
    }

    func run() async throws {
        let session = try await Session(output: outputOptions, json: json)
        let catalog = session.services.catalog

        if each {
            let inputs = paths.map(URL.init(commandLinePath:))
            try inputs.forEach(requireExisting)
            let format = try Self.format(named: self.format, archive: nil, forWindows: forWindows, catalog: catalog)
            let opts = try options(format, password: passwordOptions.resolveNew(for: "the new archives"))
            var worst = ExitStatus.ok
            for input in inputs {
                try await session.next()
                let target = output.map(URL.init(commandLinePath:)) ?? input.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                let dest = CompressDestination.unique(named: CompressDestination.name(files: [input], target: target, ext: format.rawValue), in: target)
                let written = await session.actions.compressArchive([input], to: dest, options: opts)
                await session.progress.clear()
                await session.results.report(written.outcome, verb: "Created", url: written.archive, detail: [], fields: Self.volumes(of: written.archive))
                worst = max(worst, code(for: written.outcome))
            }
            await session.results.print()
            if worst != ExitStatus.ok { throw CommandFailure(message: "", code: worst) }
            return
        }

        var archive = URL(commandLinePath: paths[0])
        let inputs = paths.dropFirst().map(URL.init(commandLinePath:))
        try inputs.forEach(requireExisting)

        // A name without an extension is the archive with the new one's:
        // `backup` is backup.zip, and that one is added to when it exists.
        if archive.pathExtension.isEmpty, !FileManager.default.fileExists(atPath: archive.path) {
            archive.appendPathExtension(try Self.format(named: self.format, archive: archive, forWindows: forWindows, catalog: catalog).rawValue)
        }
        if FileManager.default.fileExists(atPath: archive.path) {
            do {
                let added = try await addToExisting(archive, inputs: inputs, session: session)
                await session.results.add(.done, url: archive, line: "Updated \(archive.path): added \(added.count) item(s)", fields: ["added": added])
            } catch {
                try await session.results.fail(archive, error)
            }
            await session.results.print()
            return
        }
        let format = try Self.format(named: self.format, archive: archive, forWindows: forWindows, catalog: catalog)
        let opts = try options(format, password: passwordOptions.resolveNew(for: archive.lastPathComponent))
        let written: (outcome: ArchiveActionOutcome, archive: URL)
        if contents {
            written = await session.actions.compressContents(of: inputs[0], to: archive, options: opts)
        } else {
            written = await session.actions.compressArchive(inputs, to: archive, options: opts)
        }
        await session.progress.clear()
        // as it was written: the first volume of a split one
        await session.results.report(written.outcome, verb: "Created", url: written.archive, detail: [], fields: Self.volumes(of: written.archive))
        await session.results.print()
        if written.outcome != .done { throw CommandFailure(message: json ? "" : "The archive was not written", code: code(for: written.outcome)) }
    }

    /// Each volume of `archive` when it was split — `x.7z.001`, `x.7z.002`,
    /// … — for --json.
    static func volumes(of archive: URL) -> [String: Any] {
        let ext = archive.pathExtension
        guard ext.count >= 3, ext.allSatisfy({ ("0"..."9").contains($0) }) else { return [:] }
        let folder = archive.deletingLastPathComponent()
        let volume = "^" + NSRegularExpression.escapedPattern(for: archive.deletingPathExtension().lastPathComponent) + "\\.[0-9]{3,}$"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return ["volumes": names.sorted().filter { $0.range(of: volume, options: .regularExpression) != nil }.map { folder.appending(component: $0).path }]
    }

    /// Adds to an archive that exists, in its own format: what the options say
    /// goes for what is added.
    /// - Returns: the names added at its top level
    @MainActor
    private func addToExisting(_ archive: URL, inputs: [URL], session: Session) async throws -> [String] {
        if volumeSize != nil {
            throw CommandFailure(message: "\(archive.lastPathComponent) exists, and an archive is split into volumes only when it is written new.", code: ExitStatus.usage)
        }
        session.passwords.given = try passwordOptions.resolve(for: archive.lastPathComponent)
        let state = try await opened(archive, in: session)
        if let reason = state.openError { throw CommandFailure(message: "\(archive.lastPathComponent): \(reason)") }
        guard state.canBeEdited, let type = state.type,
              let written = session.services.catalog.writtenFormat(of: type, in: state.compositionType) else {
            throw CommandFailure(message: "\(archive.lastPathComponent) exists and MacPacker cannot change this kind of archive.")
        }
        if format != nil, try Self.format(named: format, archive: nil, forWindows: false, catalog: session.services.catalog) != written {
            throw CommandFailure(message: "\(archive.lastPathComponent) is a \(written.rawValue) archive, and --format says \(format ?? "").", code: ExitStatus.usage)
        }
        var opts = try options(written, password: session.passwords.given)
        // What is added to an encrypted archive takes its password and cipher.
        // The one given is that password, which the save checks before it
        // writes: taken as a new one, a wrong one went in unchecked beside it.
        if state.isEncrypted == true { opts.password = nil }
        let added = contents ? try FileManager.default.contentsOfDirectory(at: inputs[0], includingPropertiesForKeys: nil) : inputs
        guard await state.add(urls: added).value else {
            throw CommandFailure(message: state.error ?? "Could not add the files")
        }
        // a job, so that Ctrl-C stops the write and it cleans up after itself
        await state.save(options: opts, showingProgress: true)?.value
        session.progress.clear()
        try stopped(archive, session: session)
        // in the words the other commands use when it was the password
        if let error = state.saveError ?? state.error { throw CommandFailure(message: session.passwords.failure ?? error) }
        return added.map(\.lastPathComponent)
    }

    /// The format to write: `name` — a format's extension or its id, in any
    /// case — else the archive's extension, else a new archive's.
    static func format(named name: String?, archive: URL?, forWindows: Bool, catalog: ArchiveTypeCatalog) throws -> CompressionOptions.Format {
        let writes = CompressionOptions.Format.allCases.map(\.rawValue).joined(separator: ", ")
        var named: CompressionOptions.Format?
        if let name {
            let lower = name.lowercased()
            // compound extensions too: tar.gz, tgz
            named = catalog.writtenFormat(forName: "archive." + lower)
                ?? catalog.getType(for: lower).flatMap(catalog.writtenFormat(of:))
            guard named != nil else {
                throw CommandFailure(message: "MacPacker writes \(writes), not '\(name)'.", code: ExitStatus.usage)
            }
        }
        let ext = archive?.pathExtension ?? ""
        // by the whole name: a .tar.gz is a tarball, not a gzip
        let byExtension = ext.isEmpty ? nil : archive.flatMap { catalog.writtenFormat(forName: $0.lastPathComponent) }
        if let named, let byExtension, named != byExtension {
            throw CommandFailure(message: "\(archive?.lastPathComponent ?? "") is named as \(byExtension.rawValue), and --format says \(named.rawValue).", code: ExitStatus.usage)
        }
        if named == nil, byExtension == nil, !ext.isEmpty {
            throw CommandFailure(message: "MacPacker writes \(writes), not '\(ext)': name the archive for one, or give --format.", code: ExitStatus.usage)
        }
        let format = named ?? byExtension ?? .newArchive
        if forWindows && format != .zip {
            throw CommandFailure(message: "--for-windows writes zip, not \(format.rawValue).", code: ExitStatus.usage)
        }
        return format
    }

    private func options(_ format: CompressionOptions.Format, password: String?) throws -> CompressionOptions {
        // Encryption asked for that would not happen is refused, not left out:
        // the archive would come out readable by anyone.
        if password?.isEmpty == true {
            throw CommandFailure(message: "The password is empty.", code: ExitStatus.usage)
        }
        if password == nil, encryption != nil || encryptNames {
            throw CommandFailure(message: "--encryption and --encrypt-names need a password: -p, --ask-password or MACPACKER_PASSWORD.", code: ExitStatus.usage)
        }
        if encryptNames, !CompressionOptions.canEncryptFileNames(format) {
            throw CommandFailure(message: "--encrypt-names is for 7z: a \(format.rawValue) lists its names in the clear.", code: ExitStatus.usage)
        }
        // as is a split that would not happen: the first volume named wouldn't be there
        if volumeSize != nil, !CompressionOptions.canSplit(format) {
            throw CommandFailure(message: "--volume-size is for zip and 7z: a \(format.rawValue) is written as one file.", code: ExitStatus.usage)
        }
        var opts = CompressionOptions(format: format, level: level ?? 5)
        if let method {
            guard let m = CompressionOptions.Method(rawValue: method.lowercased()),
                  CompressionOptions.methods(for: opts.format).contains(m) else {
                throw CommandFailure(message: "Method '\(method)' is not available for \(opts.format.rawValue).", code: ExitStatus.usage)
            }
            opts.method = m
        }
        opts.password = password
        if let encryption {
            switch encryption.lowercased() {
            case "aes256", "aes": opts.encryption = .aes256
            case "zipcrypto": opts.encryption = .zipCrypto
            default: throw CommandFailure(message: "Encryption is aes256 or zipcrypto.", code: ExitStatus.usage)
            }
        } else if password != nil && opts.format == .zip {
            opts.encryption = .aes256
        }
        if let password, opts.format == .zip, !CompressionOptions.isValidZipPassword(password, encryption: opts.encryption) {
            throw CommandFailure(message: "A zip password must be printable ASCII (and at most \(CompressionOptions.zipAESPasswordLimit) characters for AES).", code: ExitStatus.usage)
        }
        opts.encryptFileNames = encryptNames
        opts.solidMode = solid
        if let dictionary {
            guard let bytes = Format.size(dictionary) else { throw CommandFailure(message: "Bad --dictionary '\(dictionary)'.", code: ExitStatus.usage) }
            opts.dictionarySize = bytes
        }
        opts.wordSize = wordSize
        if let volumeSize {
            guard let bytes = Format.size(volumeSize), bytes > 0 else { throw CommandFailure(message: "Bad --volume-size '\(volumeSize)'.", code: ExitStatus.usage) }
            opts.volumeSize = bytes
        }
        opts.excludeMacData = excludeMacData || forWindows
        return opts
    }
}

// MARK: delete

struct Delete: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Remove entries from an archive.",
        aliases: ["d", "rm"])

    @Argument(help: "The archive.") var archive: String
    @Argument(help: "Paths inside the archive to remove.") var entries: [String]
    @Flag(help: "Print JSON.") var json = false
    @OptionGroup var passwordOptions: PasswordOptions
    @OptionGroup var output: OutputOptions

    func run() async throws {
        let url = URL(commandLinePath: archive)
        try requireExisting(url)
        let session = try await Session(output: output, password: passwordOptions.resolve(for: url.lastPathComponent), json: json)
        do {
            let count = try await remove(url, session: session)
            await session.results.add(.done, url: url, line: "Removed \(count) entr\(count == 1 ? "y" : "ies") from \(url.lastPathComponent)", fields: ["removed": entries])
        } catch {
            try await session.results.fail(url, error)
        }
        await session.results.print()
    }

    /// - Returns: how many entries it removed
    @MainActor
    private func remove(_ url: URL, session: Session) async throws -> Int {
        let state = try await opened(url, in: session)
        if let reason = state.openError { throw CommandFailure(message: reason) }
        guard state.canBeEdited else { throw CommandFailure(message: "MacPacker cannot change this kind of archive.") }
        var items: [ArchiveItem] = []
        for path in entries {
            guard let item = Listing.item(atPath: path, in: state) else { throw CommandFailure(message: "No entry \(path)") }
            items.append(item)
        }
        state.remove(items: items)
        await state.save(showingProgress: true)?.value
        session.progress.clear()
        try stopped(url, session: session)
        if let error = state.saveError ?? state.error { throw CommandFailure(message: session.passwords.failure ?? error) }
        return items.count
    }
}

// MARK: info

struct Info: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show what an archive is: format, engine, size, encryption.")

    @Argument(help: "The archives.") var archives: [String]
    @Flag(help: "Print JSON.") var json = false
    @OptionGroup var passwordOptions: PasswordOptions
    @OptionGroup var engineOptions: EngineOptions
    @OptionGroup var output: OutputOptions

    func run() async throws {
        let session = try await Session(output: output, engine: engineOptions, password: passwordOptions.resolve(for: archives.first ?? ""))
        var all: [[String: Any]] = []
        for path in archives {
            try await session.next()
            let url = URL(commandLinePath: path)
            try requireExisting(url)
            let summary: [String: Any]
            do {
                let state = try await opened(url, in: session)
                let entries = await Listing.entries(of: state, includeHidden: true)
                summary = await Listing.summary(of: state, url: url, entries: entries)
                await state.clean()
            } catch let failure as CommandFailure where failure.code == ExitStatus.fatal {
                summary = ["archive": url.path, "error": failure.message]
            }
            all.append(summary)
            if !json {
                for key in ["archive", "format", "compound", "engine", "files", "folders", "size", "packedSize", "encrypted", "editable", "nameEncoding", "error"] {
                    if let value = summary[key] { Console.info((key + ":").padding(toLength: 14, withPad: " ", startingAt: 0) + "\(value)") }
                }
                if archives.count > 1 { Console.info("") }
            }
        }
        if json { Console.json(archives.count == 1 ? all[0] : all) }
        if all.contains(where: { $0["error"] != nil }) { throw CommandFailure(message: "Not every archive could be read") }
    }
}

// MARK: checksum

/// The same checksums as the Checksums window (#233).
struct Checksum: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Print the CRC-32, MD5, SHA-1, SHA-256 and SHA-512 of files.",
        discussion: """
        One read of each file gives all five. When one matches the checksum a
        download page publishes, the download is complete and unchanged.
        """,
        aliases: ["h"])

    @Argument(help: "The files.") var files: [String]
    @Flag(help: "Print JSON.") var json = false
    @OptionGroup var output: OutputOptions

    func run() async throws {
        output.apply()
        let showsProgress = !output.noProgress && Console.stderrIsTTY && !Console.quiet
        var report: [[String: Any]] = []
        for (index, path) in files.enumerated() {
            let url = URL(commandLinePath: path)
            try requireExisting(url)
            do {
                var isFolder: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue {
                    throw CommandFailure(message: "is a folder")
                }
                let checksums = try await FileChecksums.of(url) { part in
                    if showsProgress { Console.status("\r\u{1B}[KReading \(url.lastPathComponent)" + String(format: "  %3.0f%%", part * 100)) }
                }
                if showsProgress { Console.status("\r\u{1B}[K") }
                var object: [String: Any] = ["file": url.path, "result": "ok"]
                // keyed by the case's name: crc32, md5, sha1, sha256, sha512
                for kind in FileChecksums.Kind.allCases { object["\(kind)"] = checksums.values[kind] }
                report.append(object)
                if !json {
                    if index > 0 { Console.info("") }
                    Console.info(path)
                    for kind in FileChecksums.Kind.allCases {
                        Console.info("  " + kind.name.padding(toLength: 9, withPad: " ", startingAt: 0) + (checksums.values[kind] ?? ""))
                    }
                }
            } catch {
                if showsProgress { Console.status("\r\u{1B}[K") }
                let reason = (error as? CommandFailure)?.message ?? error.localizedDescription
                if !json { Console.error("\(path): \(reason)") }
                report.append(["file": url.path, "result": "error", "error": reason])
            }
        }
        if json { Console.json(report) }
        // each file that failed said so already
        if report.contains(where: { $0["result"] as? String == "error" }) { throw CommandFailure(message: "") }
    }
}

// MARK: formats

struct Formats: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List the formats MacPacker reads and writes, and their engines.")

    @Flag(help: "Print JSON.") var json = false

    func run() async throws {
        let catalog = ArchiveTypeCatalog()
        let types = catalog.getAllTypes().sorted { $0.id < $1.id }
        if json {
            Console.json(types.map { type in [
                "id": type.id, "name": type.name, "extensions": type.extensions,
                "writes": catalog.writtenFormat(of: type) != nil,
                "engines": type.engines.map { ["id": $0.id, "default": $0.default ?? false, "capabilities": $0.capabilities] }
            ] })
            return
        }
        Console.info("ID          Ext                         Engines (default first)        Name")
        for type in types {
            let engines = type.engines.sorted { ($0.default ?? false) && !($1.default ?? false) }
                .map { $0.id + ($0.canEdit ? "(rw)" : "") }.joined(separator: ", ")
            let exts = type.extensions.prefix(4).joined(separator: " ")
            Console.info("\(type.id.padding(toLength: 11, withPad: " ", startingAt: 0)) \(exts.padding(toLength: 27, withPad: " ", startingAt: 0)) \(engines.padding(toLength: 30, withPad: " ", startingAt: 0)) \(type.name)")
        }
        Console.info("\n(rw) = MacPacker can also write and edit this format with that engine.")
    }
}

// MARK: shared steps

@MainActor
func opened(_ url: URL, in session: Session, encoding: String? = nil) async throws -> ArchiveState {
    let state = await session.actions.open(url)
    // only when it kept the archive from opening: a zip lists its names
    // without the password its files need
    if state.root == nil, let failure = session.passwords.failure {
        state.clean()
        throw CommandFailure(message: "\(url.lastPathComponent): \(failure)")
    }
    if let encoding {
        guard let chosen = ArchiveNameEncoding.allCases.first(where: { $0.rawValue.lowercased() == encoding.lowercased() }) else {
            let known = ArchiveNameEncoding.allCases.map(\.rawValue).joined(separator: ", ")
            throw CommandFailure(message: "Unknown encoding '\(encoding)'. Known: \(known)", code: ExitStatus.usage)
        }
        state.readNames(as: chosen)
        _ = try? await state.openTask?.value
    }
    session.progress.clear()
    return state
}

/// After a save: stopped by Ctrl-C, it says so, and the command ends there.
@MainActor
func stopped(_ url: URL, session: Session) throws {
    if session.center.jobs.last?.state == .cancelled {
        throw CommandFailure(message: "\(url.lastPathComponent): cancelled", code: ExitStatus.cancelled)
    }
}
