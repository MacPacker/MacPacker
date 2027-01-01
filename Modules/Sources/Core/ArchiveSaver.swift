//
//  ArchiveSaver.swift
//  Modules
//
//  Writes an archive to disk — a new one, a Save, a Save As — as ArchiveLoader
//  reads one and ArchiveExtractor extracts from one. The window's ArchiveState
//  keeps what it shows; this is the write itself, with what it may need on the
//  way: access to the files a save adds, access to the folder, and the source
//  archive's password.
//

import Foundation
import Swift7zip
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "archive")

/// Off the main actor, like the loader and the extractor: only the progress it
/// reports goes back there.
final actor ArchiveSaver {
    /// What a save wrote: the file to open again — the first volume, when the
    /// archive was split — and the password that opens it, if it takes one.
    struct Saved: Sendable {
        let url: URL
        let password: String?
    }

    /// The archive on disk the save starts from; `nil` for a new one.
    private let source: URL?
    /// The name the window shows when `source` is a volume of a split archive
    /// — `x.zip` for `x.zip.001` — and `nil` for a single file. Only the name:
    /// nothing is read to know it.
    private let splitArchiveName: String?
    /// The source's file as the window opened it; `nil` for a new archive.
    private let sourceAsOpened: FileStamp?
    private let target: URL
    private let items: [ArchiveUpdateItem]
    private let options: CompressionOptions
    /// A Save As writes every entry again with `options`, onto the source's own
    /// file too. A Save updates the archive in place: what it keeps stays as is.
    /// Into another file, it updates a copy it makes there: an archive inside is
    /// saved that way, as it would be in a window of its own.
    private let isSaveAs: Bool
    /// The source's password, when it is known already.
    private let sourcePassword: String?
    /// What the user picked for the source's names; `nil` leaves it to detection.
    /// A Save As writes them again, under the names the window shows.
    private let sourceNameEncoding: ArchiveNameEncoding?
    private let passwordResolver: ArchivePasswordResolver
    private let folderAccessProvider: ArchiveFolderAccessUserProvider?
    /// Bytes written, of how many, and when 7-Zip said so — on the main actor.
    private let onProgress: @MainActor @Sendable (_ completed: UInt64, _ total: UInt64, _ at: Date) -> Void
    /// Set to stop the write. 7-Zip is told at its next progress report, and
    /// removes what it had written.
    private let cancel: ExtractionCancelFlag?
    /// The engine that writes a zip, 7z or wim. Tests pass a fake one.
    private let writer: ArchiveWriting
    private let opened: Opened?

    /// How the source was opened: the engine that numbered its entries — the
    /// numbers `items` name them by — the file it read, for a tar.gz the tar
    /// inside, and the format a save in place writes, nil for one MacPacker
    /// doesn't write.
    struct Opened: Sendable {
        let engine: any ArchiveEngine
        let engineType: ArchiveEngineType
        let listed: URL
        let format: CompressionOptions.Format?
        /// All entries together, unpacked, where the engine said.
        let unpackedSize: Int64?
    }

    /// Which library writes a format: 7-Zip a zip, a 7z and a wim, libarchive
    /// a tar and an iso — the stream around a tarball is the stream's own —
    /// and macOS's hdiutil a dmg.
    enum Writer: Equatable {
        case sevenZip, libarchive, diskImage

        init(_ format: CompressionOptions.Format) {
            switch format {
            case .zip, .sevenZ, .wim: self = .sevenZip
            case .dmg: self = .diskImage
            case .tar, .tarGz, .tarBz2, .tarXz, .tarLz, .tarZst, .tarBr, .tarLz4, .tarSz, .tarLrz, .iso: self = .libarchive
            }
        }

    }

    /// How often the source's password is asked for before the save gives up.
    static let passwordPrompts = 5

    init(
        source: URL?,
        splitArchiveName: String?,
        sourceAsOpened: FileStamp?,
        target: URL,
        items: [ArchiveUpdateItem],
        options: CompressionOptions,
        isSaveAs: Bool,
        sourcePassword: String?,
        sourceNameEncoding: ArchiveNameEncoding? = nil,
        passwordResolver: @escaping ArchivePasswordResolver,
        folderAccessProvider: ArchiveFolderAccessUserProvider?,
        onProgress: @escaping @MainActor @Sendable (_ completed: UInt64, _ total: UInt64, _ at: Date) -> Void,
        cancel: ExtractionCancelFlag? = nil,
        writer: ArchiveWriting = SevenZipArchiveWriter(),
        opened: Opened? = nil
    ) {
        self.source = source
        self.splitArchiveName = splitArchiveName
        self.sourceAsOpened = sourceAsOpened
        self.target = target
        self.items = items
        self.options = options
        self.isSaveAs = isSaveAs
        self.sourcePassword = sourcePassword
        self.sourceNameEncoding = sourceNameEncoding
        self.passwordResolver = passwordResolver
        self.folderAccessProvider = folderAccessProvider
        self.onProgress = onProgress
        self.cancel = cancel
        self.writer = writer
        self.opened = opened
    }

    /// What is written: what Save As picked, else what the archive is.
    private var format: CompressionOptions.Format {
        isSaveAs || source == nil ? options.format : (opened?.format ?? options.format)
    }

    /// Whether the writer can't read the source: its entries are extracted by
    /// the engine that listed them and written anew. 7-Zip reads a zip, 7z or
    /// wim whichever engine listed it, as it always has; libarchive reads what
    /// it listed itself, numbered its way; hdiutil reads nothing.
    private var extractsSource: Bool {
        guard source != nil, let opened else { return false }
        switch Writer(format) {
        case .sevenZip: return !(opened.format.map(SevenZipArchive.writtenFormats.contains) ?? true)
        case .libarchive: return opened.engineType != .libarchive
        case .diskImage: return true
        }
    }

    func save() async throws -> Saved {
        // A removal names its entry by position in the source as the window read
        // it, and a Save As reads the source by those positions too. Once anything
        // else has written to it — another window's save, another app — they point
        // at other entries.
        if let sourceAsOpened, FileStamp(sourceAsOpened.url) != sourceAsOpened {
            log.notice("Refusing to save a source changed since it was opened", context: ["file": sourceAsOpened.url.lastPathComponent])
            throw ArchiveError.saveRefused(
                "\(splitArchiveName ?? sourceAsOpened.url.lastPathComponent) was changed by another window or app after it was opened, so your changes can't be saved. Close the window and open the archive again.")
        }
        // A set of volumes is not changed in place — 7-Zip does not update one
        // either, and a new file over the first volume would leave the others to
        // be read as part of it. Save As writes the change elsewhere.
        if let splitArchiveName, let source, target.standardizedFileURL == source.standardizedFileURL {
            log.notice("Refusing to save a split archive in place", context: ["file": source.lastPathComponent])
            throw ArchiveError.saveRefused(
                "\(splitArchiveName) is split into volumes, so it can't be changed in place. Use Save As to write it as a new archive.")
        }
        // refused, not dropped: written without it, nobody would know it's open
        if options.encrypts, !CompressionOptions.canEncrypt(format) {
            log.notice("Refusing a password for a format without encryption", context: ["format": format.rawValue])
            throw ArchiveError.saveRefused("A \(format.rawValue) can't be locked with a password.")
        }
        // nor a split: the save would name a first volume that isn't there
        if (options.volumeSize ?? 0) > 0, !CompressionOptions.canSplit(format) {
            log.notice("Refusing a split for a format without volumes", context: ["format": format.rawValue])
            throw ArchiveError.saveRefused("A \(format.rawValue) can't be split into volumes.")
        }
        log.info("Writing archive", context: [
            "file": target.lastPathComponent,
            "format": format.rawValue,
            "writer": "\(Writer(format))",
            "extractsSource": "\(extractsSource)",
            "excludeMacData": "\(options.excludeMacData)"
        ])
        try checkFreeSpace()
        // 7-Zip updates the file it writes: a copy of the source, when that is
        // another. The others read the source and write the target.
        let copyMode = Writer(format) == .sevenZip && !extractsSource ? try await copySource() : nil
        let password = try await write(prompts: 0, sourcePassword: sourcePassword)
        if let copyMode { chmod(target.path, copyMode) }
        let written = (options.volumeSize ?? 0) > 0
            ? target.deletingLastPathComponent().appendingPathComponent(target.lastPathComponent + ".001")
            : target
        // the password just set for it, or else the source's, which a copy or an
        // update keeps
        return Saved(url: written, password: options.password ?? password)
    }

    /// For a Save into another file: puts a copy of the source there, not of a
    /// link to it. A read-only source's copy can be written.
    ///
    /// - Returns: the permissions the copy gets back once it is written; `nil`
    ///   when there is no copy
    private func copySource() async throws -> mode_t? {
        guard let source, !isSaveAs, source.standardizedFileURL != target.standardizedFileURL else { return nil }
        return try await runBlocking { [target] in
            let fm = FileManager.default
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: source.resolvingSymlinksInPath(), to: target)
            var status = stat()
            lstat(target.path, &status)
            chmod(target.path, status.st_mode | S_IWUSR)
            return status.st_mode
        }
    }

    /// Writes, and writes again after each answer while the source's password is
    /// missing or wrong — at most `passwordPrompts` answers. Returns the password
    /// that worked.
    private func write(prompts: Int, sourcePassword: String?) async throws -> String? {
        do {
            try await writeWithFolderAccess(sourcePassword: sourcePassword)
            return sourcePassword
        } catch where source != nil && prompts < Self.passwordPrompts && Self.isWrongPassword(error) != nil {
            let attempt = prompts + 1
            let wrong = Self.isWrongPassword(error) == true
            log.notice("Save needs the source archive's password", context: [
                "attempt": "\(attempt)", "wrong": "\(wrong)"
            ])
            // Asked for the way extraction asks. A wrong one counts as a repeat
            // request, which drops it from the cache so it is not tried again.
            let request = ArchivePasswordRequest(url: source!, attempt: wrong ? max(attempt, 2) : attempt)
            guard let answer = await passwordResolver(request) else { throw error }
            return try await write(prompts: attempt, sourcePassword: answer)
        }
    }

    /// The archive may have been opened with a read-only grant (e.g. a path
    /// handed over without a powerbox grant), and the volumes of a split save
    /// sit beside the file the save panel granted. Either write fails with a
    /// no-permission error: ask for folder access exactly like the split-volume
    /// loader does, and retry once.
    private func writeWithFolderAccess(sourcePassword: String?) async throws {
        do {
            try await writeOnce(sourcePassword: sourcePassword)
        } catch where Self.isPermissionError(error) {
            log.notice("Save hit a permission error — asking for folder access", context: ["target": target.lastPathComponent])
            guard let folderAccessProvider, await folderAccessProvider(target) else { throw error }
            try await writeOnce(sourcePassword: sourcePassword)
        }
    }

    /// The write is a long synchronous C call: kept off the cooperative pool,
    /// inside any stored security-scoped grant for the target.
    private func writeOnce(sourcePassword: String?) async throws {
        // Directories as well as files: a folder entry stores no contents, but
        // the writer reads the folder's own extended attributes to store its
        // metadata — a custom folder icon lives there. Without the grant that
        // read is refused under the sandbox and the metadata is dropped silently,
        // which is invisible to the unit tests because they do not run sandboxed.
        var accessedFiles: [URL] = []
        var diskPaths: [URL] = []
        for item in items {
            let diskPath: URL?
            switch item {
            case .addFile(_, let url, _, _): diskPath = url
            case .addDirectory(_, let url, _, _): diskPath = url
            default: diskPath = nil
            }
            guard let diskPath else { continue }
            diskPaths.append(diskPath)
            if diskPath.startAccessingSecurityScopedResource() {
                accessedFiles.append(diskPath)
            }
        }
        defer { for f in accessedFiles { f.stopAccessingSecurityScopedResource() } }
        // An added file gone since, named the same in every format before anything
        // is written. Each writer stopped at it in its own words, a tar's without
        // the name. lstat: a link is added as a link, its target may be gone. Only
        // ENOENT: a refused read goes on to ask for folder access.
        var status = stat()
        if let gone = diskPaths.first(where: { lstat($0.path, &status) != 0 && errno == ENOENT }) {
            log.notice("Refusing to save without an added file that is gone", context: ["file": gone.lastPathComponent])
            throw ArchiveError.saveRefused("\(gone.lastPathComponent) no longer exists, so it can't be added to the archive.")
        }

        let progress = progressHandler()
        do {
            try await Sandbox.access(url: target) { [self] in
                switch Writer(format) {
                case .sevenZip: try await writeWith7Zip(sourcePassword: sourcePassword, progress: progress)
                case .libarchive: try await writeWithLibarchive(progress: progress)
                case .diskImage: try await writeDiskImage(progress: progress)
                }
            }
        } catch StreamCodecError.cancelled {
            throw SevenZipError.cancelled
        } catch is CancellationError {
            throw SevenZipError.cancelled
        } catch where FreeSpace.isOutOfSpace(error) {
            log.error("Save ran out of space", context: ["target": target.lastPathComponent])
            throw ArchiveError.saveRefused(
                "There isn't enough free space to save \(target.lastPathComponent). Free up some space and try again.")
        }
    }

    private func writeWith7Zip(sourcePassword: String?, progress: @escaping @Sendable (UInt64, UInt64) -> Bool) async throws {
        let (target, writer) = (target, writer)
        if extractsSource, let opened {
            let scratch = try Self.scratch()
            defer { try? FileManager.default.removeItem(at: scratch) }
            let items = try await kept(opened, in: scratch, progress: Self.phase(0, of: 2, progress))
            let job = ArchiveWriteJob(
                source: nil,
                replacesSource: false,
                rewrite: false,
                items: items,
                options: options,
                sourcePassword: nil,
                sourceNameEncoding: nil,
                progress: Self.phase(1, of: 2, progress)
            )
            try await runBlocking { try Self.write(job, with: writer, to: target) }
            return
        }
        // A Save updates the file it writes to: the source, or its copy.
        let updated = isSaveAs || source == nil ? source : target
        let (items, options, sourceNameEncoding) = (items, options, sourceNameEncoding)
        func job(rewrite: Bool) -> ArchiveWriteJob {
            ArchiveWriteJob(
                source: updated,
                replacesSource: updated?.standardizedFileURL == target.standardizedFileURL,
                rewrite: rewrite,
                items: items,
                options: options,
                sourcePassword: sourcePassword,
                sourceNameEncoding: sourceNameEncoding,
                progress: progress
            )
        }
        let update = job(rewrite: isSaveAs)
        do {
            try await runBlocking { try Self.write(update, with: writer, to: target) }
        } catch SevenZipError.updateUnsupported where !update.rewrite {
            // A wim compressed with LZMS keeps no entry as it is: each is
            // written anew, as a Save As writes it.
            log.notice("7-Zip can't update the archive: writing every entry anew", context: ["file": target.lastPathComponent])
            let anew = job(rewrite: true)
            try await runBlocking { try Self.write(anew, with: writer, to: target) }
        }
    }

    /// `job` written by `writer` to `target`. 7-Zip empties the file it
    /// writes as it starts and removes it when it fails, and it can't write over
    /// the archive it reads. So when there is a file at `target` — the source,
    /// or the file a Save As replaces — the engine writes to a work file, and we
    /// swap that file in once it is complete: a save that fails or is stopped
    /// leaves what was there. Volumes are new files beside `target`, and 7-Zip
    /// refuses ones that are there. We delete the work folder in every case:
    /// after the swap, after an error, and after a cancelled write.
    private nonisolated static func write(_ job: ArchiveWriteJob, with writer: ArchiveWriting, to target: URL) throws {
        guard job.replacesSource || ((job.options.volumeSize ?? 0) == 0 && occupied(target)) else {
            try writer.write(job, to: target)
            return
        }
        let folder = try workFolder(for: target)
        defer { try? FileManager.default.removeItem(at: folder) }
        let workFile = folder.appendingPathComponent(target.lastPathComponent)
        try writer.write(job, to: workFile)
        try SafeFileReplacer.swap(target, with: workFile)
    }

    /// A tar or an iso, by libarchive: from the source as libarchive read it,
    /// each entry kept copied as it is. A tarball's tar is written first and
    /// then compressed, by the library of its compression.
    private func writeWithLibarchive(progress: @escaping @Sendable (UInt64, UInt64) -> Bool) async throws {
        let format = format
        let scratch = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        // a compressor that reads a pipe takes the tar as it is written, as
        // `tar | gzip` runs; lrzip and 7-Zip's bzip2 and xz read a file of it
        let piped = Self.pipedCompressor(for: format, level: Int(options.level))
        let compressedAfter = format.tarCompressor != nil && piped == nil
        let steps: UInt64 = (extractsSource ? 1 : 0) + 1 + (compressedAfter ? 1 : 0)
        var step: UInt64 = 0
        func nextStep() -> StreamProgress {
            defer { step += 1 }
            return Self.phase(step, of: steps, progress)
        }

        var source: URL? = nil
        var changes = options.excludeMacData ? items.excludingMacData() : items
        if self.source != nil, let opened {
            if extractsSource {
                changes = try await kept(opened, in: scratch, progress: nextStep())
            } else {
                source = opened.listed
            }
        }
        // Over a file that is there — the archive it was read from, or the
        // file a Save As replaces — through a file of its own: a save that
        // fails or is stopped leaves it as it was.
        let replaces = Self.occupied(target)
        // built on the target's drive, so that swapping it in is a rename on
        // an external drive too (#486)
        let file = target
        let work = replaces ? try await runBlocking { try Self.workFolder(for: file) } : nil
        defer { if let work { try? FileManager.default.removeItem(at: work) } }
        let output = work?.appendingPathComponent(file.lastPathComponent) ?? file
        let written = compressedAfter ? scratch.appendingPathComponent(Self.tarName(for: target)) : output
        let libarchiveFormat: Libarchive.Format = format == .iso
            ? .iso(volume: target.deletingPathExtension().lastPathComponent) : .tar
        let writing = nextStep()
        let compressing = compressedAfter ? nextStep() : nil
        // left out of what is added, not of what the source keeps
        let bare = options.excludeMacData ? Set(items.compactMap(\.addedPath)) : []
        let (level, lrzipVersion, changesToWrite) = (options.level, options.lrzipVersion, changes)
        do {
            try await runBlocking { [source] in
                if let piped {
                    try runPiped(write: { fd in
                        try Libarchive.write(
                            libarchiveFormat, to: output, descriptor: fd, source: source, changes: changesToWrite,
                            bare: bare, scratch: scratch, progress: writing)
                    }, read: { fd in
                        var input = StreamInput(pipe: fd)
                        let stream = try StreamOutput(output)
                        do { try piped(&input, stream) } catch { try? stream.close(); throw error }
                        try stream.close()
                    })
                    return
                }
                try Libarchive.write(
                    libarchiveFormat, to: written, source: source, changes: changesToWrite,
                    bare: bare, scratch: scratch, progress: writing)
                if let compressing {
                    try Self.compress(
                        written, to: output, as: format, level: level, lrzipVersion: lrzipVersion, progress: compressing)
                }
            }
            if replaces { try await runBlocking { try SafeFileReplacer.swap(file, with: output) } }
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }

    /// A dmg, by hdiutil, which reads no archive: a source is extracted first.
    private func writeDiskImage(progress: @escaping @Sendable (UInt64, UInt64) -> Bool) async throws {
        let scratch = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        var additions = options.excludeMacData ? items.excludingMacData() : items
        var report = progress
        if source != nil, let opened {
            additions = try await kept(opened, in: scratch, progress: Self.phase(0, of: 2, progress))
            report = Self.phase(1, of: 2, progress)
        }
        let (target, level, written) = (target, options.level, additions)
        try await runBlocking {
            try DiskImageWriter.write(written, to: target, level: level, scratch: scratch, progress: report)
        }
    }

    /// The entries the source keeps, extracted into `scratch` by the engine
    /// that listed them, as files to add — together with what `items` add —
    /// for a writer that can't read the source's format.
    private func kept(_ opened: Opened, in scratch: URL, progress: @escaping StreamProgress) async throws -> [ArchiveUpdateItem] {
        var removed = Set<UInt32>()
        var moved: [UInt32: String] = [:]
        var added: [ArchiveUpdateItem] = []
        for item in options.excludeMacData ? items.excludingMacData() : items {
            switch item {
            case .remove(let index): removed.insert(index)
            case .move(let index, let path): moved[index] = path
            default: added.append(item)
            }
        }
        let listing = try await opened.engine.loadArchive(url: opened.listed, passwordResolver: passwordResolver)
        // written without one, it would be the archive's contents for anybody
        if listing.isEncrypted && !options.encrypts {
            throw ArchiveError.saveRefused(
                "An encrypted archive can't be saved as \(format.rawValue) without a password: it would lose its encryption.")
        }
        let kept = listing.items.values
            .filter { $0.index.map { !removed.contains($0) } ?? false }
            .sorted { $0.index! < $1.index! }
        // The scratch disk ignores case and Unicode normalization, archive names
        // don't: "Readme.txt" and "README.txt" would land on one file, and so
        // would "a.txt" and "../a.txt", as extraction drops the "..". Each
        // path's first entry is extracted with the rest, its second with the
        // other seconds into a folder of their own, and so on.
        var seen: [String: Int] = [:]
        var rounds: [[ArchiveItem]] = []
        for item in kept {
            let key = SevenZipArchive.extractedPath(of: item.virtualPath ?? item.name)
                .precomposedStringWithCanonicalMapping.lowercased()
            let round = seen[key, default: 0]
            seen[key] = round + 1
            if round == rounds.count { rounds.append([]) }
            rounds[round].append(item)
        }
        var found: [UUID: URL] = [:]
        let reported: ArchiveExtractionProgress = { done, total in progress(UInt64(max(done, 0)), UInt64(max(total, 0))) }
        for (round, items) in rounds.enumerated() {
            let folder = scratch.appendingPathComponent(round == 0 ? "kept" : "kept-\(round)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // ponytail: the few repeats a later round holds report no progress
            let extracted = try await opened.engine.extract(
                items: items, from: opened.listed, to: folder, passwordResolver: passwordResolver,
                onProgress: round == 0 ? reported : nil)
            found.merge(extracted.urlsByItemID) { _, new in new }
        }
        let result = try Self.additions(of: kept, moved: moved, extracted: ArchiveExtractionResult(urlsByItemID: found))
        log.info("Source extracted to be written anew", context: [
            "engine": opened.engineType.configId, "kept": "\(result.count)", "added": "\(added.count)"
        ])
        return result + added
    }

    /// The entries kept, as files and folders to add from where `extracted`
    /// put them, each at its own path or where `moved` takes it. A file that
    /// isn't there fails the save, which would lose it; only a `._` sidecar the
    /// engine folded into the file it belongs to travels with that file.
    static func additions(
        of kept: [ArchiveItem], moved: [UInt32: String], extracted: ArchiveExtractionResult
    ) throws -> [ArchiveUpdateItem] {
        let fm = FileManager.default
        let paths = Set(kept.compactMap(\.virtualPath))
        var result: [ArchiveUpdateItem] = []
        for item in kept {
            guard let index = item.index, let path = moved[index] ?? item.virtualPath else { continue }
            let disk = extracted[item]
            let mode = item.posixPermissions.map { UInt16(truncatingIfNeeded: $0 & 0o7777) }
            if item.type == .directory {
                result.append(.addDirectory(archivePath: path, diskPath: disk, modificationDate: item.modificationDate,
                                            posixPermissions: mode))
            } else if let disk, (try? fm.attributesOfItem(atPath: disk.path)) != nil {
                result.append(.addFile(archivePath: path, diskPath: disk, modificationDate: item.modificationDate,
                                       posixPermissions: mode))
            } else if !isFoldedSidecar(item.virtualPath ?? path, among: paths) {
                log.error("A kept entry was not extracted", context: ["index": "\(index)"])
                throw ArchiveError.saveRefused("\(path) could not be read from the archive, so saving would lose it.")
            }
        }
        return result
    }

    /// Whether `path` is the `._` sidecar of a file in `paths`, beside it or
    /// in the `__MACOSX` folder Finder writes them to.
    private static func isFoldedSidecar(_ path: String, among paths: Set<String>) -> Bool {
        var parts = path.split(separator: "/").map(String.init)
        guard let name = parts.last, name.hasPrefix("._") else { return false }
        parts[parts.count - 1] = String(name.dropFirst(2))
        if parts.first == "__MACOSX" { parts.removeFirst() }
        return paths.contains(parts.joined(separator: "/"))
    }

    /// Before anything is written: refused, with what it needs and what there
    /// is, when a disk it writes to hasn't room for it.
    private func checkFreeSpace() throws {
        if let short = FreeSpace.shortfall(spaceNeeded(scratch: FileManager.default.temporaryDirectory)) {
            log.notice("Save refused: not enough free space", context: [
                "target": target.lastPathComponent, "needed": short.needed, "free": short.free
            ])
            throw ArchiveError.saveRefused(
                "Saving needs about \(short.needed) of free space on “\(short.volume)”, but only \(short.free) is free. Free up some space and try again.")
        }
    }

    /// What the save writes, and where: into `scratch`, the temporary folder,
    /// or beside the target. Roughly — an archive's size is known only once
    /// written, so it counts what it can't know as not compressing at all. A
    /// new archive is left to try.
    func spaceNeeded(scratch: URL) -> [FreeSpace.Need] {
        guard let source else { return [] }
        let added = FreeSpace.added(by: items)
        let archive = FreeSpace.size(of: source)
        let listed = FreeSpace.size(of: opened?.listed ?? source)
        let unpacked = max(opened?.unpackedSize ?? listed, 0)
        var needs: [FreeSpace.Need] = []
        // the source's entries, extracted for a writer that doesn't read it
        if extractsSource { needs.append(.init(bytes: unpacked, at: scratch)) }
        // What is written goes beside the target: in place, into a file of its
        // own on the target's drive, swapped in at the end (`workFolder`).
        // ponytail: where macOS gives no such folder it goes to the temporary
        // folder first, not counted there.
        func output(_ bytes: Int64) { needs.append(.init(bytes: bytes, at: target)) }
        // added up clamped: a crafted archive states sizes past what 64 bits hold
        let all = (extractsSource ? unpacked : listed).addingClamped(added)
        let written = (extractsSource ? unpacked : archive).addingClamped(added)
        switch Writer(format) {
        case .sevenZip:
            // a Save into another file updates a copy of the source made there
            if !extractsSource, !isSaveAs, source.standardizedFileURL != target.standardizedFileURL {
                needs.append(.init(bytes: archive, at: target))
            }
            output(written)
        case .libarchive where format == .iso:
            // libarchive keeps the data in a file of its own until the end
            needs.append(.init(bytes: all, at: scratch))
            output(all)
        case .libarchive where format.tarCompressor != nil && Self.pipedCompressor(for: format, level: 0) == nil:
            // the tar, for a compressor that reads a file of it
            needs.append(.init(bytes: all, at: scratch))
            output(written)
        case .libarchive:
            output(all)
        case .diskImage:
            // the volume, and the compressed image made from it
            needs.append(.init(bytes: all.addingClamped(all), at: scratch))
            output(all)
        }
        return needs
    }

    /// A folder of its own in the temporary directory, for one write.
    private static func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("save-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// `report` for one of `count` steps of equal weight, the first being 0.
    private static func phase(_ index: UInt64, of count: UInt64, _ report: @escaping StreamProgress) -> StreamProgress {
        { done, total in total == 0 ? report(0, 0) : report(index * total + done, count * total) }
    }

    /// The tar's name inside a tarball, which gzip keeps in its header:
    /// `x.tar` for `x.tar.gz`, and for anything else called `x`.
    static func tarName(for destination: URL) -> String {
        let name = destination.lastPathComponent
        let stem = CompressionOptions.Format(fileName: name)
            .map { String(name.dropLast($0.rawValue.count + 1)) }
            ?? destination.deletingPathExtension().lastPathComponent
        return stem + ".tar"
    }

    /// What compresses `format`'s tar as it comes through a pipe: zlib, lzlib,
    /// zstd, brotli, LZ4 and snappy, at `level`. nil for lrzip and 7-Zip's
    /// bzip2 and xz, which read a file, and for a format with no stream. The
    /// writer at the pipe's other end reports progress and stops for Cancel;
    /// the compressor ends with its input.
    static func pipedCompressor(
        for format: CompressionOptions.Format, level: Int
    ) -> ((inout StreamInput, StreamOutput) throws -> Void)? {
        let level = min(max(level, 0), 9)
        let goOn: StreamProgress = { _, _ in true }
        return switch format {
        case .tarGz: { try GzipWriter.encode(&$0, into: $1, level: level, progress: goOn) }
        case .tarLz: { try LzipCodec.encode(&$0, into: $1, level: level, progress: goOn) }
        case .tarZst: { try ZstdCodec.encode(&$0, into: $1, level: level, progress: goOn) }
        case .tarBr: { try BrotliCodec.encode(&$0, into: $1, level: level, progress: goOn) }
        case .tarLz4: { try Lz4Codec.encode(&$0, into: $1, level: level, progress: goOn) }
        case .tarSz: { try SnappyCodec.encode(&$0, into: $1, level: level, progress: goOn) }
        default: nil
        }
    }

    /// Compresses `tar` to `output` as `format`'s stream, by that stream's
    /// library: zlib a gzip, a block per core, 7-Zip a bzip2 or xz, lzlib an
    /// lzip, zstd, brotli, LZ4 and snappy their own, lrzip the program of the
    /// version picked.
    static func compress(
        _ tar: URL, to output: URL, as format: CompressionOptions.Format, level: UInt32,
        lrzipVersion: CompressionOptions.LrzipVersion, progress: @escaping StreamProgress
    ) throws {
        switch format {
        case .tarGz: try GzipWriter.encode(tar, to: output, level: Int(level), progress: progress)
        case .tarLz: try LzipCodec.encode(tar, to: output, level: Int(level), progress: progress)
        case .tarZst: try ZstdCodec.encode(tar, to: output, level: Int(level), progress: progress)
        case .tarBr: try BrotliCodec.encode(tar, to: output, level: Int(level), progress: progress)
        case .tarLz4: try Lz4Codec.encode(tar, to: output, level: Int(level), progress: progress)
        case .tarSz: try SnappyCodec.encode(tar, to: output, level: Int(level), progress: progress)
        case .tarLrz: try LrzipCodec.encode(tar, to: output, level: Int(level), version: lrzipVersion, progress: progress)
        default: try SevenZipArchive.compress(tar, to: output, as: format, level: level, progress: progress)
        }
    }

    /// A new, empty folder for the work file of a save that replaces `original`.
    ///
    /// We ask macOS for a temporary folder on the same drive as `original`, so
    /// that the swap is a quick rename (#486). macOS also lets a sandboxed app
    /// use that folder for a file it may write to. If macOS gives us no such
    /// folder, we use a new folder in the system temp folder instead. This is
    /// blocking file work, so call it off the cooperative pool.
    /// Whether anything is at `url`, a link too, even one to nothing: written
    /// through, a link would put the archive wherever it points.
    nonisolated static func occupied(_ url: URL) -> Bool {
        var status = stat()
        return lstat(url.path, &status) == 0
    }

    nonisolated static func workFolder(for original: URL) throws -> URL {
        let fm = FileManager.default
        if let folder = try? fm.url(
            for: .itemReplacementDirectory, in: .userDomainMask,
            appropriateFor: original, create: true) {
            return folder
        }
        let folder = fm.temporaryDirectory.appendingPathComponent("MacPacker-save-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// The writer's byte progress. The callback fires on the writing (GCD) thread:
    /// throttled, then passed to the main actor with the time it was emitted —
    /// reports reach the main queue in bursts, and speed is worked out from how
    /// far apart they really were. What it returns is whether to go on.
    private func progressHandler() -> @Sendable (UInt64, UInt64) -> Bool {
        let throttle = ProgressThrottle()
        let (onProgress, cancel) = (onProgress, cancel)
        return { completed, total in
            let now = Date()
            if total > 0, throttle.shouldEmit(at: now) {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { onProgress(completed, total, now) }
                }
            }
            return cancel?.isCancelled != true
        }
    }

    private static func isPermissionError(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain,
           ns.code == NSFileWriteNoPermissionError || ns.code == NSFileReadNoPermissionError {
            return true
        }
        if case SevenZipError.writeFailed(let message) = error {
            return message.contains("Cannot create output file") || message.contains("Cannot open")
        }
        return false
    }

    /// Whether `error` says the source's password was wrong (`true`) or missing
    /// (`false`); `nil` when it is about something else.
    private static func isWrongPassword(_ error: Error) -> Bool? {
        switch error as? SevenZipError {
        case .passwordWrong?: true
        case .passwordMissing?: false
        default: nil
        }
    }
}

/// A file as it was at one moment, to tell later whether anything has written to
/// it since. Read inside the file's stored grant, as every read here is.
/// ponytail: modification date and size, rsync's quick check. A write that keeps
/// both slips through; hash the contents if that ever matters.
struct FileStamp: Equatable, Sendable {
    let url: URL
    private let modified: Date
    private let size: Int

    /// `nil` when the file can't be read: gone, or no access.
    init?(_ url: URL) {
        guard let attributes = Sandbox.accessSync(url: url, perform: {
                  try? FileManager.default.attributesOfItem(atPath: url.path)
              }),
              let modified = attributes[.modificationDate] as? Date,
              let size = attributes[.size] as? Int else { return nil }
        self.url = url
        self.modified = modified
        self.size = size
    }
}
