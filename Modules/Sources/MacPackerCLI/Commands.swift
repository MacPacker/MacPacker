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
        7-Zip's short forms work too: macpacker x archive.7z -oOut -pSecret,
        macpacker a -tzip -mx=9 backup.zip Documents, macpacker l, t, d.

        Exit codes: 0 ok, 1 warning (not every entry could be checked),
        2 error, 7 command-line error, 255 cancelled.
        """,
        version: "0.1.0-poc",
        subcommands: [List.self, Extract.self, Test.self, Create.self, Delete.self, Info.self, Formats.self, Open.self, Skill.self]
    )
}

// MARK: list

struct List: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List the contents of an archive.",
        aliases: ["l", "ls"])

    @Argument(help: "The archive.") var archive: String
    @Flag(help: "One block of properties per entry, like 7z -slt.") var details = false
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
    @OptionGroup var passwordOptions: PasswordOptions
    @OptionGroup var engineOptions: EngineOptions
    @OptionGroup var outputOptions: OutputOptions

    func validate() throws {
        guard !archives.isEmpty else { throw ValidationError("Name at least one archive.") }
        if flat { throw ValidationError("7z e (extract without paths) is not supported yet; use x.") }
        if here && output != nil { throw ValidationError("--here and --output exclude each other.") }
        if !entries.isEmpty && archives.count > 1 { throw ValidationError("--entry needs exactly one archive.") }
    }

    func run() async throws {
        let session = try await Session(output: outputOptions, engine: engineOptions, password: passwordOptions.resolve(for: archives[0]))
        var worst = ExitStatus.ok
        for path in archives {
            let url = URL(commandLinePath: path)
            try requireExisting(url)
            let target = here ? url.deletingLastPathComponent() : URL(commandLinePath: output ?? ".")
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            let status = await extract(url, to: target, session: session)
            worst = max(worst, status)
        }
        if worst != ExitStatus.ok { throw CLIFailure(message: "", code: worst) }
    }

    @MainActor
    private func extract(_ url: URL, to target: URL, session: Session) async -> Int32 {
        if !entries.isEmpty {
            return await extractEntries(url, to: target, session: session)
        }
        let result: ArchiveExtractOutcome
        if toFolder {
            let made = await session.actions.extractToFolder(url, in: target)
            result = ArchiveExtractOutcome(outcome: made.result.outcome, added: made.folder.map { [$0] } ?? [])
        } else {
            result = await session.actions.extract(url, into: target, smart: smart)
        }
        session.progress.clear()
        let outcome = PasswordPrompt.rejected ? .failed("Wrong password") : result.outcome
        report(outcome, verb: "Extracted", url: url, detail: result.added.map(\.lastPathComponent))
        return code(for: outcome)
    }

    @MainActor
    private func extractEntries(_ url: URL, to target: URL, session: Session) async -> Int32 {
        guard let state = try? await opened(url, in: session) else { return ExitStatus.fatal }
        if let reason = state.openError {
            Terminal.error("\(url.lastPathComponent): \(reason)")
            return ExitStatus.fatal
        }
        var items: [ArchiveItem] = []
        for path in entries {
            guard let item = Listing.item(atPath: path, in: state) else {
                Terminal.error("\(url.lastPathComponent): no entry \(path)")
                return ExitStatus.fatal
            }
            items.append(item)
        }
        state.extract(items: items, to: target, smart: false)
        await session.waitForJobs()
        session.progress.clear()
        let outcome = session.center.jobs.last.map { job -> ArchiveActionOutcome in
            switch job.state {
            case .done: .done
            case .cancelled: .cancelled
            case .failed(let reason): .failed(reason)
            case .running: .failed("still running")
            }
        } ?? .failed("nothing was extracted")
        report(outcome, verb: "Extracted", url: url, detail: entries)
        return code(for: outcome)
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
                    Terminal.info("\(url.lastPathComponent): \(verdict == "ok" ? "OK" : verdict == "damaged" ? "DAMAGED" : "NOT FULLY CHECKED")")
                    for name in result.damagedEntries { Terminal.info("  damaged:   \(name)") }
                    for name in result.uncheckedEntries { Terminal.info("  unchecked: \(name)") }
                    if let damage = result.archiveDamage { Terminal.info("  archive:   \(damage.rawValue)") }
                }
                report.append([
                    "archive": url.path, "result": verdict,
                    "damagedEntries": result.damagedEntries, "uncheckedEntries": result.uncheckedEntries,
                    "archiveDamage": result.archiveDamage?.rawValue ?? NSNull()
                ])
            } else {
                let outcome = await PasswordPrompt.rejected ? .failed("Wrong password") : tested.outcome
                status = code(for: outcome)
                if case .failed(let reason) = outcome {
                    if !json { Terminal.error("\(url.lastPathComponent): \(reason)") }
                    report.append(["archive": url.path, "result": "error", "error": reason])
                } else {
                    report.append(["archive": url.path, "result": "cancelled"])
                }
            }
            worst = max(worst, status)
        }
        if json { Terminal.json(report) }
        if worst != ExitStatus.ok { throw CLIFailure(message: "", code: worst) }
    }
}

// MARK: create

struct Create: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Create an archive, or add files to an existing one.",
        discussion: """
        The format follows the archive's extension (.zip or .7z) unless --format
        says otherwise. Naming an archive that exists adds the files to it, as
        7z a does — for formats MacPacker can write.

        With --each, every input becomes its own archive and no archive name is
        given: macpacker create --each -o Archives photos/*.
        """,
        aliases: ["a", "add", "compress"])

    @Argument(help: "The archive to write, then the files and folders to put in it.") var paths: [String]
    @Option(name: [.customShort("t"), .long], help: ArgumentHelp("zip or 7z.", valueName: "format")) var format: String?
    @Option(name: .shortAndLong, help: ArgumentHelp("Compression level 0 (store) to 9 (ultra). Default 5.", valueName: "0-9")) var level: UInt32?
    @Option(name: .shortAndLong, help: ArgumentHelp("deflate, lzma, lzma2, bzip2, ppmd, copy.", valueName: "method")) var method: String?
    @Option(help: ArgumentHelp("zip encryption: aes256 (default) or zipcrypto.", valueName: "kind")) var encryption: String?
    @Flag(name: .customLong("encrypt-names"), help: "7z: encrypt the file names too (7z -mhe=on).") var encryptNames = false
    @Flag(inversion: .prefixedNo, help: "7z: solid compression.") var solid: Bool?
    @Option(help: ArgumentHelp("Dictionary size, e.g. 64m.", valueName: "size")) var dictionary: String?
    @Option(name: .customLong("word-size"), help: ArgumentHelp("Word size, e.g. 64.", valueName: "n")) var wordSize: UInt32?
    @Option(name: .customLong("volume-size"), help: ArgumentHelp("Split into volumes of this size, e.g. 100m, 4g.", valueName: "size")) var volumeSize: String?
    @Flag(name: .customLong("exclude-mac-data"), help: "Leave out .DS_Store, __MACOSX and resource forks.") var excludeMacData = false
    @Flag(name: .customLong("for-windows"), help: "A zip for Windows: no Mac-specific data.") var forWindows = false
    @Flag(help: "Every input becomes its own archive.") var each = false
    @Flag(help: "Archive what is inside the folder, without the folder itself.") var contents = false
    @Option(name: .shortAndLong, help: ArgumentHelp("With --each: folder for the archives (default: next to each input).", valueName: "folder")) var output: String?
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
        let password = try passwordOptions.resolve(for: "the new archive")
        let session = try await Session(output: outputOptions, password: password)

        if each {
            let inputs = paths.map(URL.init(commandLinePath:))
            try inputs.forEach(requireExisting)
            let ext = format.map { $0 == "7z" ? "7z" : "zip" } ?? "zip"
            var worst = ExitStatus.ok
            for input in inputs {
                let target = output.map(URL.init(commandLinePath:)) ?? input.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                let dest = CompressDestination.unique(named: CompressDestination.name(files: [input], target: target, ext: ext), in: target)
                let outcome = await session.actions.compress([input], to: dest, options: try options(for: dest, password: password))
                await session.progress.clear()
                await report(outcome, verb: "Created", url: dest, detail: [])
                worst = max(worst, code(for: outcome))
            }
            if worst != ExitStatus.ok { throw CLIFailure(message: "", code: worst) }
            return
        }

        var archive = URL(commandLinePath: paths[0])
        if archive.pathExtension.isEmpty { archive.appendPathExtension(format == "7z" ? "7z" : "zip") }
        let inputs = paths.dropFirst().map(URL.init(commandLinePath:))
        try inputs.forEach(requireExisting)

        if FileManager.default.fileExists(atPath: archive.path) {
            try await addToExisting(archive, inputs: inputs, session: session)
            return
        }
        let outcome: ArchiveActionOutcome
        let opts = try options(for: archive, password: password)
        if contents {
            outcome = await session.actions.compressContents(of: inputs[0], to: archive, options: opts)
        } else {
            outcome = await session.actions.compress(inputs, to: archive, options: opts)
        }
        await session.progress.clear()
        await report(outcome, verb: "Created", url: archive, detail: [])
        if outcome != .done { throw CLIFailure(message: "The archive was not written", code: code(for: outcome)) }
    }

    @MainActor
    private func addToExisting(_ archive: URL, inputs: [URL], session: Session) async throws {
        let state = try await opened(archive, in: session)
        guard state.canBeEdited else {
            throw CLIFailure(message: "\(archive.lastPathComponent) exists and MacPacker cannot change this kind of archive.")
        }
        guard await state.add(urls: inputs).value else {
            throw CLIFailure(message: state.error ?? "Could not add the files")
        }
        await state.save()?.value
        session.progress.clear()
        if let error = state.saveError ?? state.error { throw CLIFailure(message: error) }
        Terminal.info("Updated \(archive.path): added \(inputs.count) item(s)")
    }

    private func options(for archive: URL, password: String?) throws -> CompressionOptions {
        let name = (format ?? archive.pathExtension).lowercased()
        guard let fmt = CompressionOptions.Format(rawValue: name == "7zip" ? "7z" : name) else {
            throw CLIFailure(message: "MacPacker writes zip and 7z, not '\(name)'.", code: ExitStatus.usage)
        }
        var opts = CompressionOptions(format: forWindows ? .zip : fmt, level: level ?? 5)
        if let method {
            guard let m = CompressionOptions.Method(rawValue: method.lowercased()),
                  CompressionOptions.methods(for: opts.format).contains(m) else {
                throw CLIFailure(message: "Method '\(method)' is not available for \(opts.format.rawValue).", code: ExitStatus.usage)
            }
            opts.method = m
        }
        opts.password = password
        if let encryption {
            switch encryption.lowercased() {
            case "aes256", "aes": opts.encryption = .aes256
            case "zipcrypto": opts.encryption = .zipCrypto
            default: throw CLIFailure(message: "Encryption is aes256 or zipcrypto.", code: ExitStatus.usage)
            }
        } else if password != nil && opts.format == .zip {
            opts.encryption = .aes256
        }
        if let password, opts.format == .zip, !CompressionOptions.isValidZipPassword(password, encryption: opts.encryption) {
            throw CLIFailure(message: "A zip password must be printable ASCII (and at most 99 characters for AES).", code: ExitStatus.usage)
        }
        opts.encryptFileNames = encryptNames
        opts.solidMode = solid
        if let dictionary {
            guard let bytes = Format.size(dictionary) else { throw CLIFailure(message: "Bad --dictionary '\(dictionary)'.", code: ExitStatus.usage) }
            opts.dictionarySize = bytes
        }
        opts.wordSize = wordSize
        if let volumeSize {
            guard let bytes = Format.size(volumeSize), bytes > 0 else { throw CLIFailure(message: "Bad --volume-size '\(volumeSize)'.", code: ExitStatus.usage) }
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
    @OptionGroup var passwordOptions: PasswordOptions
    @OptionGroup var output: OutputOptions

    func run() async throws {
        let url = URL(commandLinePath: archive)
        try requireExisting(url)
        let session = try await Session(output: output, password: passwordOptions.resolve(for: url.lastPathComponent))
        try await remove(url, session: session)
    }

    @MainActor
    private func remove(_ url: URL, session: Session) async throws {
        let state = try await opened(url, in: session)
        if let reason = state.openError { throw CLIFailure(message: reason) }
        guard state.canBeEdited else { throw CLIFailure(message: "MacPacker cannot change this kind of archive.") }
        var items: [ArchiveItem] = []
        for path in entries {
            guard let item = Listing.item(atPath: path, in: state) else { throw CLIFailure(message: "No entry \(path)") }
            items.append(item)
        }
        state.remove(items: items)
        await state.save()?.value
        session.progress.clear()
        if let error = state.saveError ?? state.error { throw CLIFailure(message: error) }
        Terminal.info("Removed \(items.count) entr\(items.count == 1 ? "y" : "ies") from \(url.lastPathComponent)")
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
            let url = URL(commandLinePath: path)
            try requireExisting(url)
            let state = try await opened(url, in: session)
            let entries = await Listing.entries(of: state, includeHidden: true)
            let summary = await Listing.summary(of: state, url: url, entries: entries)
            all.append(summary)
            if !json {
                for key in ["archive", "format", "compound", "engine", "files", "folders", "size", "packedSize", "encrypted", "editable", "nameEncoding", "error"] {
                    if let value = summary[key] { Terminal.info((key + ":").padding(toLength: 14, withPad: " ", startingAt: 0) + "\(value)") }
                }
                if archives.count > 1 { Terminal.info("") }
            }
        }
        if json { Terminal.json(archives.count == 1 ? all[0] : all) }
        if all.contains(where: { $0["error"] != nil }) { throw CLIFailure(message: "Not every archive could be read") }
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
            Terminal.json(types.map { type in [
                "id": type.id, "name": type.name, "extensions": type.extensions,
                "writes": CompressionOptions.Format(rawValue: type.id) != nil || type.id == "7zip",
                "engines": type.engines.map { ["id": $0.id, "default": $0.default ?? false, "capabilities": $0.capabilities] }
            ] })
            return
        }
        Terminal.info("ID          Ext                         Engines (default first)        Name")
        for type in types {
            let engines = type.engines.sorted { ($0.default ?? false) && !($1.default ?? false) }
                .map { $0.id + ($0.canEdit ? "(rw)" : "") }.joined(separator: ", ")
            let exts = type.extensions.prefix(4).joined(separator: " ")
            Terminal.info("\(type.id.padding(toLength: 11, withPad: " ", startingAt: 0)) \(exts.padding(toLength: 27, withPad: " ", startingAt: 0)) \(engines.padding(toLength: 30, withPad: " ", startingAt: 0)) \(type.name)")
        }
        Terminal.info("\n(rw) = MacPacker can also write and edit this format with that engine.")
    }
}

// MARK: open

struct Open: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Open archives in the MacPacker app.")

    @Argument(help: "The archives.") var archives: [String]

    func run() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-b", "com.sarensx.MacPacker"] + archives.map { URL(commandLinePath: $0).path }
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw CLIFailure(message: "Could not open MacPacker") }
    }
}

// MARK: shared steps

@MainActor
func opened(_ url: URL, in session: Session, encoding: String? = nil) async throws -> ArchiveState {
    let state = await session.actions.open(url)
    if let encoding {
        guard let chosen = ArchiveNameEncoding.allCases.first(where: { $0.rawValue.lowercased() == encoding.lowercased() }) else {
            let known = ArchiveNameEncoding.allCases.map(\.rawValue).joined(separator: ", ")
            throw CLIFailure(message: "Unknown encoding '\(encoding)'. Known: \(known)", code: ExitStatus.usage)
        }
        state.readNames(as: chosen)
        _ = try? await state.openTask?.value
    }
    session.progress.clear()
    return state
}

@MainActor
func report(_ outcome: ArchiveActionOutcome, verb: String, url: URL, detail: [String]) {
    switch outcome {
    case .done:
        let shown = detail.isEmpty ? "" : " → " + detail.prefix(5).joined(separator: ", ") + (detail.count > 5 ? ", …" : "")
        Terminal.info("\(verb) \(url.lastPathComponent)\(shown)")
    case .cancelled:
        Terminal.error("\(url.lastPathComponent): cancelled")
    case .failed(let reason):
        Terminal.error("\(url.lastPathComponent): \(PasswordPrompt.describe(reason))")
    }
}
