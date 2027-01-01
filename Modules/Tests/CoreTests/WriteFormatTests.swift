//
//  WriteFormatTests.swift
//  Modules
//
//  The formats MacPacker writes besides zip and 7z: tar, the tarballs, wim,
//  dmg and iso. Each archive is read back by a tool that shares no code with
//  the writer — macOS's own tar for a tar, compressed or not — and by MacPacker
//  itself. macOS's tar reads no zstd and no brotli: 7-Zip's command line takes
//  off a zstd, Apple's Compression framework a brotli. Nothing on a Mac reads a
//  wim but 7-Zip, so its command line does. libarchive writes the tars and the
//  iso, macOS's hdiutil the dmg: 7-Zip reads both back, and macOS mounts them.
//

import Testing
import Foundation
import Compression
import Swift7zip
@testable import Core

extension CompressionOptions.Format {
    /// The formats beyond zip and 7z.
    static let others: [Self] = allCases.filter { !zipAnd7z.contains($0) }
    /// The tars, compressed or not.
    static let tars: [Self] = allCases.filter(\.isTar)
}

/// The folder each test packs, `project`: a text file, a script that can be
/// run, a link to the text, an empty folder, a name outside ASCII, and a file a
/// level down.
private func makeProject(in dir: URL) throws -> URL {
    let fm = FileManager.default
    let project = dir.appendingPathComponent("project")
    try fm.createDirectory(at: project.appendingPathComponent("sub"), withIntermediateDirectories: true)
    try fm.createDirectory(at: project.appendingPathComponent("empty"), withIntermediateDirectories: true)
    try "hello\n".write(to: project.appendingPathComponent("readme.txt"), atomically: true, encoding: .utf8)
    try "#!/bin/sh\necho hi\n".write(to: project.appendingPathComponent("run.sh"), atomically: true, encoding: .utf8)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: project.appendingPathComponent("run.sh").path)
    try fm.createSymbolicLink(atPath: project.appendingPathComponent("link.txt").path, withDestinationPath: "readme.txt")
    try "grüße\n".write(to: project.appendingPathComponent("Grüße.txt"), atomically: true, encoding: .utf8)
    try "deep\n".write(to: project.appendingPathComponent("sub/deep.txt"), atomically: true, encoding: .utf8)
    return project
}

/// Runs macOS's tar on `archive`, which tells a tarball's compression by its
/// bytes. Where it reads none, another reader takes it off first: 7-Zip's
/// command line a zstd, Apple's Compression framework a brotli, lrzip's own
/// program — there is no other — an lrzip, and a decoder written from snappy's
/// specifications (`SnappyEngineTests`) a snappy.
@discardableResult
private func tar(_ args: [String], _ archive: URL) throws -> String {
    var tar = archive
    switch CompressionOptions.Format(fileName: archive.lastPathComponent) {
    case .tarZst?:
        let out = archive.deletingLastPathComponent().appendingPathComponent("tar-\(UUID().uuidString)")
        try sevenZip(sevenZipTool(), ["e", "-y", "-o\(out.path)", archive.path])
        tar = try #require(FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil).first)
    case .tarBr?:
        tar = archive.deletingLastPathComponent().appendingPathComponent("tar-\(UUID().uuidString).tar")
        try appleBrotli(decode: Data(contentsOf: archive)).write(to: tar)
    case .tarLrz?:
        tar = archive.deletingLastPathComponent().appendingPathComponent("tar-\(UUID().uuidString).tar")
        try lrzip(["-d", "-f", "-o", tar.path, archive.path])
    case .tarSz?:
        tar = archive.deletingLastPathComponent().appendingPathComponent("tar-\(UUID().uuidString).tar")
        try referenceSnappyDecode(Data(contentsOf: archive)).write(to: tar)
    default:
        break
    }
    return try run("/usr/bin/tar", args + ["-f", tar.path])
}

/// `data` through Apple's brotli, the Compression framework's, which shares no
/// code with MacPacker's. Room for 64 MB, more than a test writes.
private func appleBrotli(decode data: Data) throws -> Data {
    try appleBrotli(data, COMPRESSION_STREAM_DECODE)
}

private func appleBrotli(encode data: Data) throws -> Data {
    try appleBrotli(data, COMPRESSION_STREAM_ENCODE)
}

private func appleBrotli(_ data: Data, _ operation: compression_stream_operation) throws -> Data {
    let capacity = 64 << 20
    var out = Data(count: capacity)
    let count = out.withUnsafeMutableBytes { target in
        data.withUnsafeBytes { source in
            let target = target.bindMemory(to: UInt8.self).baseAddress!
            let source = source.bindMemory(to: UInt8.self).baseAddress!
            return operation == COMPRESSION_STREAM_DECODE
                ? compression_decode_buffer(target, capacity, source, data.count, nil, COMPRESSION_BROTLI)
                : compression_encode_buffer(target, capacity, source, data.count, nil, COMPRESSION_BROTLI)
        }
    }
    try #require(count > 0 && count < capacity, "Apple's brotli took none of it")
    return out.prefix(count)
}

/// Extracts with the format's own tool: macOS's tar for a tar, 7-Zip for a wim.
private func extractWithItsOwnTool(_ archive: URL, to out: URL) throws {
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    if CompressionOptions.Format(fileName: archive.lastPathComponent)?.isTar == true {
        try tar(["-x", "-C", out.path], archive)
    } else {
        try sevenZip(sevenZipTool(), ["x", "-y", "-o\(out.path)", archive.path])
    }
}

/// The paths 7-Zip's command line lists, in order.
private func sevenZipPaths(_ archive: URL) throws -> [String] {
    let listing = try sevenZip(sevenZipTool(), ["l", "-slt", archive.path])
    return listing.components(separatedBy: "----------\n").dropFirst().joined()
        .split(separator: "\n").filter { $0.hasPrefix("Path = ") }.map { String($0.dropFirst("Path = ".count)) }
}

/// What macOS's tar lists, in order.
private func tarEntries(_ archive: URL) throws -> [String] {
    try tar(["-t"], archive).split(separator: "\n").map(String.init)
}

/// Compresses `items` the way Finder's entries and Quick Compress do.
@MainActor
private func compress(_ items: [URL], to archive: URL, options: CompressionOptions? = nil,
                      excludeMacData: Bool = false) async throws -> ArchiveState {
    let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
    state.defaults = isolatedDefaults()
    state.defaults.set(excludeMacData, forKey: Keys.excludeMacData)
    let written = await state.compress(items, to: archive, options: options)
    #expect(written != nil, "\(archive.lastPathComponent): \(state.error ?? state.saveError ?? "not written")")
    return state
}

extension AllCoreTests {

    @MainActor struct WriteFormatTests {

        /// A folder comes out whole in every format: each file with its
        /// contents, the empty folder, the name outside ASCII. The format follows
        /// the name, as it does for Finder's entries, which pass no options.
        @Test(arguments: CompressionOptions.Format.others)
        func aFolderComesOutWhole(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let archive = dir.appendingPathComponent("project.\(format.rawValue)")
            _ = try await compress([makeProject(in: dir)], to: archive)

            let out = dir.appendingPathComponent("out")
            try extractWithItsOwnTool(archive, to: out)
            let root = out.appendingPathComponent("project")
            #expect(try String(contentsOf: root.appendingPathComponent("readme.txt"), encoding: .utf8) == "hello\n")
            #expect(try String(contentsOf: root.appendingPathComponent("sub/deep.txt"), encoding: .utf8) == "deep\n")
            #expect(try String(contentsOf: root.appendingPathComponent("Grüße.txt"), encoding: .utf8) == "grüße\n")
            var isDirectory: ObjCBool = false
            #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("empty").path, isDirectory: &isDirectory)
                    && isDirectory.boolValue, "the empty folder is missing")
        }

        /// A tar keeps what Unix tools expect of one: the mode that makes a
        /// script runnable, and a link as a link. Without the link target the
        /// writer handed over, 7-Zip stored the link as a file holding its path.
        @Test(arguments: CompressionOptions.Format.tars)
        func aTarKeepsModesAndLinks(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let archive = dir.appendingPathComponent("project.\(format.rawValue)")
            _ = try await compress([makeProject(in: dir)], to: archive)

            let out = dir.appendingPathComponent("out")
            try extractWithItsOwnTool(archive, to: out)
            let root = out.appendingPathComponent("project")
            let mode = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent("run.sh").path)[.posixPermissions] as? Int
            #expect(mode == 0o755)
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: root.appendingPathComponent("link.txt").path) == "readme.txt")
            #expect(try tar(["-tv"], archive).contains("link.txt -> readme.txt"))
        }

        /// What MacPacker wrote, it opens again: the window that saved it shows
        /// the folder, and the folder its files.
        @Test(arguments: CompressionOptions.Format.others)
        func itOpensAgain(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let archive = dir.appendingPathComponent("project.\(format.rawValue)")
            _ = try await compress([makeProject(in: dir)], to: archive)

            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            state.open(url: archive)
            try await state.openTask?.value
            #expect(state.error == nil, "\(state.error ?? "")")
            #expect(state.childItems?.map(\.name) == ["project"])
            let project = try #require(state.childItems?.first)
            try await state.openAsync(item: project)
            #expect(state.childItems?.map(\.name).sorted() ==
                    ["Grüße.txt", "empty", "link.txt", "readme.txt", "run.sh", "sub"])
        }

        /// Finder's tags and other extended attributes travel in a tar the way
        /// macOS's own tar reads them back: a `._name` just before `name`, which
        /// it folds into the file and leaves out of its listing. After the file
        /// it extracts as a stray `._name`. MacPacker reads them back too.
        @Test(arguments: CompressionOptions.Format.tars)
        func macMetadataComesBack(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let folder = dir.appendingPathComponent("tagged")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("note.txt")
            try "note\n".write(to: file, atomically: true, encoding: .utf8)
            try run("/usr/bin/xattr", ["-w", "com.example.note", "kept", file.path])
            let archive = dir.appendingPathComponent("tagged.\(format.rawValue)")
            _ = try await compress([folder], to: archive)

            #expect(try sidecarsAsStored(archive, in: dir) == ["tagged/._note.txt"])
            let listed = try tarEntries(archive)
            #expect(listed == ["tagged/", "tagged/note.txt"], "the sidecar is not folded")
            let out = dir.appendingPathComponent("out")
            try extractWithItsOwnTool(archive, to: out)
            let extracted = out.appendingPathComponent("tagged/note.txt")
            #expect(try run("/usr/bin/xattr", ["-p", "com.example.note", extracted.path]) == "kept\n")
            #expect(!FileManager.default.fileExists(atPath: out.appendingPathComponent("tagged/._note.txt").path))

            // and MacPacker, which lists no sidecar and puts it back on its file
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            state.open(url: archive)
            try await state.openTask?.value
            let tagged = try #require(state.childItems?.first)
            try await state.openAsync(item: tagged)
            #expect(state.childItems?.map(\.name) == ["note.txt"])
            let ours = dir.appendingPathComponent("ours")
            try FileManager.default.createDirectory(at: ours, withIntermediateDirectories: true)
            await withCheckedContinuation { continuation in
                state.onStatusChange = { if $0 == .done { continuation.resume() } }
                state.extract(items: [tagged], to: ours, smart: false)
            }
            let ourCopy = ours.appendingPathComponent("tagged/note.txt")
            #expect(try run("/usr/bin/xattr", ["-p", "com.example.note", ourCopy.path]) == "kept\n")
        }

        /// Left out, the Mac's metadata leaves no `._` entry behind either.
        @Test(arguments: CompressionOptions.Format.tars)
        func macMetadataCanBeLeftOut(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let folder = dir.appendingPathComponent("tagged")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("note.txt")
            try "note\n".write(to: file, atomically: true, encoding: .utf8)
            try run("/usr/bin/xattr", ["-w", "com.example.note", "kept", file.path])
            let archive = dir.appendingPathComponent("tagged.\(format.rawValue)")
            _ = try await compress([folder], to: archive, excludeMacData: true)

            #expect(try sidecarsAsStored(archive, in: dir).isEmpty)
        }

        /// The tarball is the tar, compressed by the codec its name says: each
        /// codec's own tool checks the outer layer, checksum included.
        @Test(arguments: [CompressionOptions.Format.tarGz, .tarBz2, .tarZst, .tarBr, .tarLz4, .tarSz, .tarLrz])
        func theCodecsOwnToolChecksTheTarball(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let archive = dir.appendingPathComponent("project.\(format.rawValue)")
            _ = try await compress([makeProject(in: dir)], to: archive)
            switch format {
            case .tarGz: try run("/usr/bin/gzip", ["-t", archive.path])
            case .tarBz2: try run("/usr/bin/bzip2", ["-t", archive.path])
            // a brotli stream has no checksum: that it decodes is all there is
            case .tarBr: _ = try appleBrotli(decode: Data(contentsOf: archive))
            // its MD5 of what it holds
            case .tarLrz: try lrzip(["-t", archive.path])
            // no lz4 command line on macOS: SWCompression's LZ4, which shares no
            // code with LZ4's library, checks the checksum of the content
            case .tarLz4:
                let swc = ArchiveEngineType.swc.makeEngine()
                let items = try await swc.loadArchive(url: archive, passwordResolver: { _ in nil }).items.values
                _ = try await swc.extract(items: Array(items), from: archive, to: dir, passwordResolver: { _ in nil })
            // no snappy command line on macOS: the decoder written from its
            // specifications checks each chunk's CRC-32C
            case .tarSz: _ = try referenceSnappyDecode(Data(contentsOf: archive))
            default: #expect(try sevenZip(sevenZipTool(), ["t", archive.path]).contains("Everything is Ok"))
            }
        }

        /// Every level the options offer for a format is one its codec takes,
        /// and the highest packs smaller than the lowest.
        @Test(arguments: [CompressionOptions.Format.tarGz, .tarBz2, .tarXz, .tarLz, .tarZst, .tarBr, .tarLz4, .tarSz, .tarLrz, .dmg])
        func everyLevelOfferedIsWritten(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let text = dir.appendingPathComponent("text.txt")
            try sampleText(bytes: 300_000).write(to: text)
            var sizes: [UInt32: Int] = [:]
            for level in CompressionOptions.levels(for: format) {
                let archive = dir.appendingPathComponent("level\(level).\(format.rawValue)")
                _ = try await compress([text], to: archive, options: .init(format: format, level: level))
                if format.isTar {
                    #expect(try tarEntries(archive) == ["text.txt"])
                } else {
                    #expect(try sevenZipPaths(archive) == ["level\(level)", "level\(level)/text.txt"])
                }
                sizes[level] = try FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? Int
            }
            let levels = CompressionOptions.levels(for: format)
            #expect(sizes[levels.last!]! < sizes[levels.first!]!, "\(sizes)")
        }

        /// A password is refused, not dropped: the archive would be written in
        /// plain, and nobody would know.
        @Test(arguments: CompressionOptions.Format.others)
        func aPasswordIsRefused(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let file = dir.appendingPathComponent("a.txt")
            try "a".write(to: file, atomically: true, encoding: .utf8)
            let archive = dir.appendingPathComponent("locked.\(format.rawValue)")
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            #expect(await state.compress([file], to: archive, options: .init(format: format, password: "secret")) == nil)
            #expect((state.saveError ?? state.error)?.contains("password") == true, "\(state.saveError ?? state.error ?? "no error")")
            #expect(!FileManager.default.fileExists(atPath: archive.path))
        }

        /// Save As turns a zip into a tarball: every entry is written again.
        @Test func aZipIsSavedAsATarball() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openedZip(in: dir)
            let tarball = dir.appendingPathComponent("out.tar.xz")
            await state.save(to: tarball, options: .init(format: .tarXz))?.value
            #expect(state.saveError == nil, "\(state.saveError ?? "")")
            let entries = try tarEntries(tarball)
            #expect(Set(entries) == ["a.txt", "dir/b.txt"])
        }

        /// Save As turns a zip into a disk image. Of several items, a dmg's volume
        /// is named after the image, and 7-Zip lists it as their folder; an iso's
        /// is listed as none.
        @Test(arguments: [CompressionOptions.Format.dmg, .iso])
        func aZipIsSavedAsADiskImage(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openedZip(in: dir)
            let image = dir.appendingPathComponent("out.\(format.rawValue)")
            await state.save(to: image, options: .init(format: format))?.value
            #expect(state.saveError == nil, "\(state.saveError ?? "")")
            let paths = Set(try sevenZipPaths(image))
            #expect(paths == (format == .dmg ? ["out", "out/a.txt", "out/dir", "out/dir/b.txt"] : ["a.txt", "dir", "dir/b.txt"]))
        }

        /// Codex review of #520: a split asked for where the format has none is
        /// refused, not left out, as a password is. Written whole, the save named
        /// a first volume that wasn't there.
        @Test(arguments: [CompressionOptions.Format.tar, .tarGz, .iso, .wim, .dmg])
        func aSplitIsRefusedWhereTheFormatHasNone(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openedZip(in: dir)
            let target = dir.appendingPathComponent("out.\(format.rawValue)")
            await state.save(to: target, options: .init(format: format, volumeSize: 1 << 20))?.value
            #expect(state.saveError?.contains("split") == true, "\(state.saveError ?? "saved")")
            #expect(!FileManager.default.fileExists(atPath: target.path))
        }

        /// Codex review of #520: names that climb out, `../escaped_rel.txt` and
        /// `/escaped_abs.txt`, go into the image where the window lists them,
        /// at its top. Taken as they are, the first landed beside the folder the
        /// image is made of, and never in it.
        @Test(.enabled(if: testArchivesAvailable))
        func aDmgHoldsWhatClimbsOutWhereTheWindowListsIt() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let zipslip = try #require(Bundle.module.url(forResource: "zip", withExtension: nil, subdirectory: "TestArchives"))
                .appendingPathComponent("zipslip.zip")
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.open(url: zipslip)
            try await state.openTask?.value
            let image = dir.appendingPathComponent("out.dmg")
            await state.save(to: image, options: .init(format: .dmg))?.value
            #expect(state.saveError == nil, "\(state.saveError ?? "")")
            let paths = Set(try sevenZipPaths(image))
            #expect(paths == ["out", "out/safe.txt", "out/escaped_rel.txt", "out/escaped_abs.txt"], "\(paths.sorted())")
        }

        /// Codex review of #520: a read-only folder is read-only in the folder the
        /// image is made of too, and kept what it held there: removing the
        /// scratch folder failed, and a copy of the files stayed behind.
        @Test func aDmgOfAReadOnlyFolderLeavesNoCopyBehind() throws {
            let dir = try makeTempDir()
            defer {
                _ = try? run("/bin/chmod", ["-R", "u+rwx", dir.path])
                try? FileManager.default.removeItem(at: dir)
            }
            let scratch = dir.appendingPathComponent("scratch")
            try DiskImageWriter.write(
                [.addDirectory(archivePath: "locked", diskPath: nil, modificationDate: nil, posixPermissions: 0o555),
                 .addData(archivePath: "locked/a.txt", data: Data("a".utf8))],
                to: dir.appendingPathComponent("locked.dmg"), level: 5, scratch: scratch, progress: { _, _ in true })
            #expect(throws: Never.self) { try FileManager.default.removeItem(at: scratch) }
            #expect(!FileManager.default.fileExists(atPath: scratch.path))
        }

        /// Codex review of #520: nothing goes into the image through a link to a
        /// folder outside it — `up`, a link to `../..`, then `up/escaped.txt` —
        /// or lands where that link points.
        @Test func aDmgRefusesWhatALinkLeadsOutOfIt() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let link = dir.appendingPathComponent("up")
            try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "../..")
            #expect(throws: (any Error).self) {
                try DiskImageWriter.write(
                    [.addFile(archivePath: "up", diskPath: link, modificationDate: nil, posixPermissions: nil),
                     .addData(archivePath: "up/escaped.txt", data: Data("out".utf8))],
                    to: dir.appendingPathComponent("out.dmg"), level: 5,
                    scratch: dir.appendingPathComponent("scratch"), progress: { _, _ in true })
            }
            // the link, in the folder the image is made of, points at `dir`
            #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("escaped.txt").path))
        }

        /// The disk images mount: macOS reads them as it reads its own, a
        /// folder's date too, and modes and links — an iso's Rock Ridge has them.
        @Test(arguments: [CompressionOptions.Format.dmg, .iso])
        func aDiskImageMounts(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let image = dir.appendingPathComponent("project.\(format.rawValue)")
            let project = try makeProject(in: dir)
            let date = Date(timeIntervalSince1970: 1_000_000_000)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: project.appendingPathComponent("sub").path)
            _ = try await compress([project], to: image)

            let mount = dir.appendingPathComponent("mount")
            try run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-mountpoint", mount.path, image.path])
            defer { _ = try? run("/usr/bin/hdiutil", ["detach", mount.path]) }
            // a dmg of one folder is that folder; an iso holds it
            let root = format == .dmg ? mount : mount.appendingPathComponent("project")
            #expect(try String(contentsOf: root.appendingPathComponent("sub/deep.txt"), encoding: .utf8) == "deep\n")
            #expect(try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent("sub").path)[.modificationDate] as? Date == date)
            let mode = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent("run.sh").path)[.posixPermissions] as? Int
            #expect(mode == 0o755)
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: root.appendingPathComponent("link.txt").path) == "readme.txt")
        }

        /// brotli refers back as far as its command line does: for a file,
        /// the least window that reaches across it, 16 MiB at most; through a
        /// pipe, as a tar comes, 16 MiB. The library's own default is 4 MiB.
        @Test(arguments: [(1_000, 10), (5 << 20, 23), (20 << 20, 24)] as [(Int, Int)])
        func brotliHasItsCommandLinesWindow(size: Int, bits: Int) throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let plain = dir.appendingPathComponent("plain")
            try Data(count: size).write(to: plain)
            let packed = dir.appendingPathComponent("plain.br")
            try BrotliCodec.encode(plain, to: packed, level: 5)
            #expect(windowBits(of: try Data(contentsOf: packed)) == bits)

            let piped = dir.appendingPathComponent("piped.br")
            try runPiped(write: { fd in
                let zeros = [UInt8](repeating: 0, count: size)
                _ = zeros.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            }, read: { fd in
                var input = StreamInput(pipe: fd)
                let output = try StreamOutput(piped)
                try BrotliCodec.encode(&input, into: output, level: 5) { _, _ in true }
                try output.close()
            })
            #expect(windowBits(of: try Data(contentsOf: piped)) == 24)
        }

        /// The window a brotli stream says it has, in its first bits (RFC 7932, 9.1).
        private func windowBits(of stream: Data) -> Int {
            let bits = UInt32(stream[0]) | UInt32(stream[1]) << 8
            if bits & 1 == 0 { return 16 }
            let n = Int(bits >> 1 & 7)
            if n != 0 { return 17 + n }
            let m = Int(bits >> 4 & 7)
            return m == 0 ? 17 : 8 + m
        }

        /// Joliet, the names Windows reads, holds paths of 240 bytes at most, as
        /// libarchive counts them. An iso of a deeper folder is written without
        /// it instead of not at all, every name kept in Rock Ridge; one of short
        /// paths has both.
        @Test(arguments: [false, true])
        func anIsoOfDeepPathsGoesWithoutJoliet(deep: Bool) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let project = dir.appendingPathComponent("project")
            let name = String(repeating: deep ? "d" : "s", count: deep ? 60 : 10)
            let folder = (0..<4).reduce(project) { url, _ in url.appendingPathComponent(name) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try "deep\n".write(to: folder.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
            let image = dir.appendingPathComponent("project.iso")
            _ = try await compress([project], to: image)

            // 260 characters, or 60
            let path = (["project"] + Array(repeating: name, count: 4) + ["file.txt"]).joined(separator: "/")
            #expect(try sevenZipPaths(image).contains(path))
            #expect(try hasJoliet(image) == !deep)
        }

        /// Whether `image` has Joliet's volume descriptor: a supplementary one,
        /// with an escape sequence of UCS-2's.
        private func hasJoliet(_ image: URL) throws -> Bool {
            let data = try Data(contentsOf: image)
            // the descriptors start at sector 16; 255 ends them
            var offset = 16 * 2048
            while offset + 2048 <= data.count, data[offset] != 255 {
                if data[offset] == 2, data[offset + 88] == 0x25, data[offset + 89] == 0x2F,
                   [0x40, 0x43, 0x45].contains(data[offset + 90]) { return true }
                offset += 2048
            }
            return false
        }

        /// A dmg stopped while it is compressed is not written, and hdiutil stops too.
        @Test func aStoppedDmgIsNotWritten() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let image = dir.appendingPathComponent("stopped.dmg")
            let error = #expect(throws: StreamCodecError.self) {
                try DiskImageWriter.write(
                    [.addData(archivePath: "a.txt", data: sampleText(bytes: 100_000))], to: image, level: 5,
                    scratch: dir.appendingPathComponent("scratch"),
                    // goes on until the first progress hdiutil reports
                    progress: { _, total in total == 0 })
            }
            guard case .cancelled? = error else { Issue.record("not stopped: \(String(describing: error))"); return }
            #expect(!FileManager.default.fileExists(atPath: image.path))
        }

        /// A dmg written over another that doesn't make it there — here a drive
        /// too small for it — leaves the one that was there as it was: with Save
        /// As over the opened image, the only copy.
        @Test func aDmgThatDoesNotFitLeavesTheOldOne() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let disk = dir.appendingPathComponent("tiny.dmg")
            try run("/usr/bin/hdiutil", ["create", "-quiet", "-size", "6m", "-fs", "HFS+", "-volname", "Tiny", disk.path])
            let mount = dir.appendingPathComponent("Tiny")
            try run("/usr/bin/hdiutil", ["attach", "-quiet", "-nobrowse", "-mountpoint", mount.path, disk.path])
            defer { _ = try? run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) }
            let image = mount.appendingPathComponent("old.dmg")
            let old = Data("the image that was there".utf8)
            try old.write(to: image)

            #expect(throws: (any Error).self) {
                try DiskImageWriter.write(
                    [.addData(archivePath: "big.bin", data: noise(bytes: 8 << 20))], to: image, level: 5,
                    scratch: dir.appendingPathComponent("scratch"), progress: { _, _ in true })
            }
            #expect(try Data(contentsOf: image) == old)
        }

        /// A second tarball of the same name is numbered before its whole ending.
        @Test func aTarballsNumberGoesBeforeItsEnding() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            try Data().write(to: dir.appendingPathComponent("x.tar.gz"))
            #expect(CompressDestination.unique(named: "x.tar.gz", in: dir).lastPathComponent == "x 2.tar.gz")
            #expect(CompressDestination.unique(named: "y.tar.gz", in: dir).lastPathComponent == "y.tar.gz")
        }

        /// A name says the format, by the catalog: its compounds' names too.
        @Test(arguments: [
            ("x.tar.gz", CompressionOptions.Format.tarGz), ("X.TGZ", .tarGz), ("x.tar.bz2", .tarBz2),
            ("x.tbz2", .tarBz2), ("x.tar.xz", .tarXz), ("x.txz", .tarXz), ("x.tar.lz", .tarLz), ("x.tlz", .tarLz),
            ("x.tar.zst", .tarZst), ("x.tzst", .tarZst),
            ("x.tar.br", .tarBr), ("x.tbr", .tarBr), ("x.tar.lz4", .tarLz4), ("x.tlz4", .tarLz4), ("x.tar.sz", .tarSz), ("x.tar.lrz", .tarLrz),
            ("x.tar", .tar), ("x.wim", .wim), ("x.dmg", .dmg), ("X.ISO", .iso),
            ("x.jar", .zip), ("x.7z", .sevenZ),
        ])
        func aNameSaysTheFormat(name: String, format: CompressionOptions.Format) {
            #expect(ArchiveTypeCatalog().writtenFormat(forName: name) == format)
        }

        /// A name the writer has no format for says none: a plain gz is one
        /// compressed file, not a tarball.
        @Test(arguments: ["x.gz", "x.lz", "x.zst", "x.br", "x.lrz", "x.rar", "x"])
        func aNameWithoutAWrittenFormatSaysNone(name: String) {
            #expect(ArchiveTypeCatalog().writtenFormat(forName: name) == nil)
        }

        /// The options offer what the format has: no password, no volumes, no
        /// methods outside zip and 7z, and a level only where it compresses.
        @Test(arguments: CompressionOptions.Format.others)
        func theOptionsOfferWhatTheFormatHas(_ format: CompressionOptions.Format) {
            let options = ArchiveSaveOptions(defaults: isolatedDefaults())
            options.format = format
            #expect(!options.canEncrypt)
            #expect(options.volumeSizes.isEmpty)
            #expect(options.methods.isEmpty && options.dictionarySizes.isEmpty && options.wordSizes.isEmpty)
            #expect(options.levels.contains(options.level))
            // snappy's two: its default, and smaller and slower
            #expect(options.levels.count == ([.tar, .wim, .iso].contains(format) ? 1 : format == .tarSz ? 2 : 5))
        }

        /// An lzip file can hold several members, one after the other, as plzip
        /// writes it: they read as one stream.
        @Test func lzipMembersReadAsOneStream() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            var both = Data()
            var expected = Data()
            for (index, text) in [sampleText(bytes: 70_000), noise(bytes: 5_000)].enumerated() {
                let plain = dir.appendingPathComponent("\(index).txt")
                try text.write(to: plain)
                let member = dir.appendingPathComponent("\(index).lz")
                try LzipCodec.encode(plain, to: member, level: 5)
                both += try Data(contentsOf: member)
                expected += text
            }
            let joined = dir.appendingPathComponent("both.lz")
            try both.write(to: joined)
            #expect(try Data(contentsOf: decompressed(joined, in: dir)) == expected)
            #expect(try await isWhole(joined))
        }

        /// An lzip file written by another implementation, macOS's tar, opens,
        /// one member or several: the checksum each trailer holds agrees.
        @Test func lzipFromMacOSTarOpens() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let project = try makeProject(in: dir)
            let single = dir.appendingPathComponent("project.tar.lz")
            try run("/usr/bin/tar", ["--lzip", "-cf", single.path, "-C", dir.path, project.lastPathComponent])

            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            state.open(url: single)
            try await state.openTask?.value
            #expect(state.error == nil, "\(state.error ?? "")")
            #expect(state.childItems?.map(\.name) == ["project"])

            let other = dir.appendingPathComponent("other.tar.lz")
            try run("/usr/bin/tar", ["--lzip", "-cf", other.path, "-C", project.path, "sub"])
            let joined = dir.appendingPathComponent("joined.lz")
            try (Data(contentsOf: single) + Data(contentsOf: other)).write(to: joined)
            #expect(try await isWhole(joined))
            let both = try Data(contentsOf: decompressed(joined, in: dir))
            #expect(both == (try Data(contentsOf: decompressed(single, in: dir)) + Data(contentsOf: decompressed(other, in: dir))))
        }

        /// A brotli stream written by another implementation, Apple's, opens.
        @Test func brotliFromAppleOpens() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let project = try makeProject(in: dir)
            let plain = dir.appendingPathComponent("project.tar")
            try run("/usr/bin/tar", ["-cf", plain.path, "-C", dir.path, project.lastPathComponent])
            let archive = dir.appendingPathComponent("project.tar.br")
            try appleBrotli(encode: Data(contentsOf: plain)).write(to: archive)

            #expect(try Data(contentsOf: decompressed(archive, in: dir)) == Data(contentsOf: plain))
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            state.open(url: archive)
            try await state.openTask?.value
            #expect(state.error == nil, "\(state.error ?? "")")
            #expect(state.childItems?.map(\.name) == ["project"])
        }

        /// A brotli stream has no magic number, so only a name says it is one: a
        /// file named otherwise is left to the other formats, one named `.br`
        /// that does not decode opens as nothing, and one that does opens.
        @Test(arguments: [("x.bin", true, false), ("x.br", false, false), ("x.br", true, true)])
        func onlyANamedBrotliStreamOpens(name: String, isBrotli: Bool, opens: Bool) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let file = dir.appendingPathComponent(name)
            try (isBrotli ? appleBrotli(encode: sampleText(bytes: 20_000)) : noise(bytes: 20_000)).write(to: file)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            state.open(url: file)
            try? await state.openTask?.value
            #expect((state.error == nil) == opens, "\(state.error ?? "opened")")
            if opens { #expect(state.childItems?.map(\.name) == ["x"]) }
        }

        /// A damaged lzip file says so: a member's trailer holds the checksum and
        /// sizes, and an end cut off is missing its trailer.
        @Test(arguments: ["checksum", "cut"])
        func aDamagedLzipFileSaysSo(_ damage: String) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let plain = dir.appendingPathComponent("x.txt")
            try sampleText(bytes: 50_000).write(to: plain)
            let archive = dir.appendingPathComponent("x.lz")
            try LzipCodec.encode(plain, to: archive, level: 5)
            var bytes = try Data(contentsOf: archive)
            if damage == "checksum" { bytes[bytes.count - 20] ^= 0xFF } else { bytes.removeLast(10) }
            try bytes.write(to: archive)
            #expect(try await !isWhole(archive))
        }

        /// A tarball lrzip's own program wrote, with its own settings, opens and
        /// holds what went in: lrzip has no other implementation to check with.
        @Test func lrzipFromItsOwnProgramOpens() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let project = try makeProject(in: dir)
            let plain = dir.appendingPathComponent("project.tar")
            try run("/usr/bin/tar", ["-cf", plain.path, "-C", dir.path, project.lastPathComponent])
            let archive = dir.appendingPathComponent("project.tar.lrz")
            try lrzip(["-q", "-o", archive.path, plain.path])

            #expect(try Data(contentsOf: decompressed(archive, in: dir)) == Data(contentsOf: plain))
            #expect(try await isWhole(archive))
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            state.open(url: archive)
            try await state.openTask?.value
            #expect(state.error == nil, "\(state.error ?? "")")
            #expect(state.childItems?.map(\.name) == ["project"])
        }

        /// One file compressed with lrzip, not a tar, opens as that file and
        /// extracts as it went in; the engine's own file reads in lrzip's program.
        @Test func anLrzipFileHoldsOneFile() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let plain = dir.appendingPathComponent("notes.txt")
            try (sampleText(bytes: 300_000) + noise(bytes: 40_000)).write(to: plain)
            let archive = dir.appendingPathComponent("notes.txt.lrz")
            _ = try #require(builtLrzip)
            try LrzipCodec.encode(plain, to: archive, level: 7)
            let back = dir.appendingPathComponent("back.txt")
            try lrzip(["-q", "-d", "-o", back.path, archive.path])
            #expect(try Data(contentsOf: back) == Data(contentsOf: plain))

            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            state.open(url: archive)
            try await state.openTask?.value
            #expect(state.error == nil, "\(state.error ?? "")")
            #expect(state.activeEngine == .lrzip)
            #expect(state.childItems?.map(\.name) == ["notes.txt"])
            #expect(try Data(contentsOf: decompressed(archive, in: dir)) == Data(contentsOf: plain))
        }

        /// A damaged lrzip file says how: the MD5 it ends with no longer
        /// matches, or the end is cut off. A byte changed inside is damage
        /// either way.
        @Test(arguments: [("checksum", ArchiveDamage.checksum), ("cut", .endsEarly), ("changed", nil)])
        func aDamagedLrzipFileSaysSo(_ damage: String, as expected: ArchiveDamage?) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let plain = dir.appendingPathComponent("x.txt")
            try (sampleText(bytes: 200_000) + noise(bytes: 200_000)).write(to: plain)
            let archive = dir.appendingPathComponent("x.lrz")
            try lrzip(["-q", "-o", archive.path, plain.path])
            var bytes = try Data(contentsOf: archive)
            switch damage {
            // the MD5 is the file's last 16 bytes
            case "checksum": bytes[bytes.count - 5] ^= 0xFF
            case "cut": bytes.removeLast(bytes.count / 3)
            default: bytes[bytes.count / 2] ^= 0xFF
            }
            try bytes.write(to: archive)
            let result = try await engineTest(archive)
            #expect(result.damagedEntries == ["x"])
            if let expected { #expect(result.archiveDamage == expected) }
        }

        /// An lrzip file locked with a password says so, rather than that it is
        /// damaged: MacPacker asks for no password for lrzip.
        @Test func aLockedLrzipFileSaysSo() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let plain = dir.appendingPathComponent("x.txt")
            try sampleText(bytes: 50_000).write(to: plain)
            let archive = dir.appendingPathComponent("x.lrz")
            try lrzip(["-q", "--encrypt=secret", "-o", archive.path, plain.path])
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            state.open(url: archive)
            try? await state.openTask?.value
            #expect(state.error?.contains("locked with a password") == true, "\(state.error ?? "opened")")
        }

        /// Stopping lrzip as it writes stops its program, and leaves no file.
        @Test func stoppingLrzipLeavesNoFile() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let plain = dir.appendingPathComponent("x.bin")
            try (sampleText(bytes: 6_000_000) + noise(bytes: 3_000_000)).write(to: plain)
            let archive = dir.appendingPathComponent("x.lrz")
            _ = try #require(builtLrzip)
            #expect(throws: StreamCodecError.self) {
                try LrzipCodec.encode(plain, to: archive, level: 7, progress: { _, _ in false })
            }
            #expect(!FileManager.default.fileExists(atPath: archive.path))
        }

        /// A tar.lrz is written by lrzip 0.660 unless 0.7 is picked: what lrzip
        /// 0.7 writes, lrzip 0.6 can't open. Its header says which wrote it;
        /// either comes out whole, and opens in MacPacker.
        @Test(arguments: [(CompressionOptions.LrzipVersion?.none, "0.6"), (.v06, "0.6"), (.v07, "0.7")])
        func aTarLrzIsWrittenByTheLrzipPicked(_ picked: CompressionOptions.LrzipVersion?, header: String) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let archive = dir.appendingPathComponent("project.tar.lrz")
            _ = try await compress([makeProject(in: dir)], to: archive,
                                   options: picked.map { .init(format: .tarLrz, lrzipVersion: $0) })
            #expect(try lrzipVersion(of: archive) == header)
            #expect(try tarEntries(archive).contains("project/sub/deep.txt"))
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            state.open(url: archive)
            try await state.openTask?.value
            #expect(state.error == nil, "\(state.error ?? "")")
            #expect(state.childItems?.map(\.name) == ["project"])
        }

        /// What lrzip 0.660 writes, lrzip 0.660 reads — the lrzip version of
        /// Keka and of most Linux distributions — and what lrzip 0.7 writes, it
        /// refuses. lrzip 0.660 can't decompress on macOS (upstream 0a20786),
        /// so its `-i` reads each file's structure through to the MD5 of what
        /// it holds.
        @Test func onlyWhatLrzip06WritesOpensInLrzip06() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let plain = dir.appendingPathComponent("notes.txt")
            try sampleText(bytes: 200_000).write(to: plain)
            let md5 = try run("/sbin/md5", ["-q", plain.path]).trimmingCharacters(in: .whitespacesAndNewlines)
            _ = try #require(builtLrzip06)
            for version in CompressionOptions.LrzipVersion.allCases {
                let archive = dir.appendingPathComponent("notes-\(version.rawValue).lrz")
                try LrzipCodec.encode(plain, to: archive, level: 7, version: version)
                #expect(try lrzipVersion(of: archive) == version.rawValue)
                let info = try lrzip(["-i", archive.path], version: .v06, fails: version == .v07)
                if version == .v06 {
                    #expect(info.contains("MD5 Checksum: \(md5)"), "\(info)")
                    let size = try #require(try FileManager.default.attributesOfItem(atPath: plain.path)[.size] as? Int)
                    #expect(info.contains("Decompressed file size:") && info.contains(" \(size)\n"), "\(info)")
                } else {
                    #expect(info.contains("newer lrzip version"), "\(info)")
                }
            }
        }

        /// A tar.lrz lrzip 0.7 wrote is saved by lrzip 0.660 once changed, as
        /// every save without options is: what it holds opens in more apps, and
        /// in none fewer.
        @Test func aChangedTarLrzIsSavedAsLrzip06() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let archive = dir.appendingPathComponent("project.tar.lrz")
            _ = try await compress([makeProject(in: dir)], to: archive, options: .init(format: .tarLrz, lrzipVersion: .v07))
            #expect(try lrzipVersion(of: archive) == "0.7")
            let added = dir.appendingPathComponent("added.txt")
            try "added\n".write(to: added, atomically: true, encoding: .utf8)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            state.open(url: archive)
            try await state.openTask?.value
            #expect(state.canBeEdited)
            #expect(await state.add(urls: [added]).value)
            await state.save()?.value
            #expect(state.saveError == nil, "\(state.saveError ?? "")")
            #expect(try lrzipVersion(of: archive) == "0.6")
            #expect(try tarEntries(archive).contains("added.txt"))
        }

        /// A file named `.lrz` that isn't one doesn't open as one.
        @Test func noiseNamedLrzDoesNotOpen() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let file = dir.appendingPathComponent("x.lrz")
            try noise(bytes: 20_000).write(to: file)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            state.open(url: file)
            try? await state.openTask?.value
            #expect(state.error != nil)
        }

        /// An lrzip file of one file, as lrzip 0.6 wrote it, opens as that file,
        /// named after the archive (lrzip stores no name), and extracts as it
        /// went in.
        @Test(.enabled(if: testArchivesAvailable))
        func anLrzipFileFromLrzip06Opens() async throws {
            let archive = Bundle.module.url(forResource: "compressed", withExtension: nil, subdirectory: "TestArchives")!
                .appendingPathComponent("hello world.txt.lrz")
            let original = Bundle.module.url(forResource: "defaultArchiveContent", withExtension: nil, subdirectory: "TestArchives")!
                .appendingPathComponent("hello world.txt")
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            state.open(url: archive)
            try await state.openTask?.value
            #expect(state.error == nil, "\(state.error ?? "")")
            #expect(state.activeEngine == .lrzip)
            #expect(state.childItems?.map(\.name) == ["hello world.txt"])
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            #expect(try Data(contentsOf: decompressed(archive, in: dir)) == Data(contentsOf: original))
        }

        /// A tarball lrzip itself locked with a password says so, as one
        /// locked by MacPacker's own lrzip does: lrzip 0.651's, in 0.6's
        /// format, and 0.7.3's, in 0.7's.
        @Test(.enabled(if: testArchivesAvailable), arguments: ["password.tar.lrz", "password_v07.tar.lrz"])
        func aTarballLrzipLockedSaysSo(_ name: String) async throws {
            let archive = Bundle.module.url(forResource: "lrzip", withExtension: nil, subdirectory: "TestArchives")!
                .appendingPathComponent(name)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            state.open(url: archive)
            try? await state.openTask?.value
            #expect(state.error?.contains("locked with a password") == true, "\(state.error ?? "opened")")
        }

        /// The lrzip version is offered for tar.lrz alone, starts at 0.6,
        /// reaches the writer, and Quick Compress keeps it for the next time.
        @Test func theLrzipVersionIsATarLrzOption() throws {
            let defaults = isolatedDefaults()
            let options = ArchiveSaveOptions(defaults: defaults, storage: .quickCompress)
            options.format = .tarGz
            #expect(options.lrzipVersions.isEmpty)
            options.format = .tarLrz
            #expect(options.lrzipVersions == [.v06, .v07])
            #expect(options.lrzipVersion == .v06)
            #expect(try #require(options.compressionOptions).lrzipVersion == .v06)
            options.lrzipVersion = .v07
            #expect(try #require(options.compressionOptions).lrzipVersion == .v07)
            let next = ArchiveSaveOptions(defaults: defaults, storage: .quickCompress)
            #expect(next.format == .tarLrz)
            #expect(next.lrzipVersion == .v07)
            // another format's settings don't carry it
            next.format = .tarGz
            next.format = .tarLrz
            #expect(next.lrzipVersion == .v07)
        }

        /// A password typed for a zip does not reach a tar, and does not keep it
        /// from being saved; back on the zip, it is there again.
        @Test func aPasswordTypedForAZipStaysWithTheZip() throws {
            let options = ArchiveSaveOptions(defaults: isolatedDefaults())
            options.format = .zip
            options.password = "secret"
            options.passwordConfirmation = "other"
            options.format = .tarGz
            #expect(options.canSave)
            #expect(try #require(options.compressionOptions).password == nil)
            options.format = .zip
            #expect(options.passwordProblem == .mismatch)
        }
    }
}

/// The `._` entries of the tar in `archive`, as stored: macOS's tar lists
/// them with its Mac extensions turned off.
private func sidecarsAsStored(_ archive: URL, in dir: URL) throws -> [String] {
    try tar(["--options", "!mac-ext", "-t"], archive)
        .split(separator: "\n").map(String.init).filter { $0.split(separator: "/").last?.hasPrefix("._") == true }
}

/// The one stream a compressed file holds, written out by its library.
private func decompressed(_ file: URL, in dir: URL) throws -> URL {
    let out = dir.appendingPathComponent("decompressed-\(UUID().uuidString)")
    switch file.pathExtension {
    case "lrz":
        _ = try #require(builtLrzip)
        try LrzipCodec.decode(file, to: out)
    case "lz": try LzipCodec.decode(file, to: out)
    case "br": try BrotliCodec.decode(file, to: out)
    case "zst": try ZstdCodec.decode(file, to: out)
    default: Issue.record("no codec for \(file.lastPathComponent)")
    }
    return out
}

/// Whether the engine MacPacker opens `file` with finds it whole.
private func isWhole(_ file: URL) async throws -> Bool {
    let result = try await engineTest(file)
    return result.damagedEntries.isEmpty && result.archiveDamage == nil
}

/// What the engine MacPacker opens `file` with finds testing it.
private func engineTest(_ file: URL) async throws -> ArchiveTestResult {
    _ = builtLrzip
    let format = ["lz": "lzip", "br": "brotli", "zst": "zstd", "lrz": "lrzip"][file.pathExtension] ?? file.pathExtension
    let engine = try #require(ArchiveTypeCatalog().defaultEngine(for: format)).makeEngine()
    return try await engine.test(file, passwordResolver: { _ in nil }, onProgress: nil)
}

/// A window on a zip of `a.txt` and `dir/b.txt`, written by 7-Zip.
@MainActor
private func openedZip(in dir: URL) async throws -> ArchiveState {
    let zip = dir.appendingPathComponent("in.zip")
    try SevenZipArchive.writeArchive(
        destination: zip,
        items: [.addData(archivePath: "a.txt", data: Data("a".utf8)),
                .addData(archivePath: "dir/b.txt", data: Data("b".utf8))],
        options: .init(format: .zip))
    let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
    state.defaults = isolatedDefaults()
    state.open(url: zip)
    try await state.openTask?.value
    #expect(state.error == nil, "\(state.error ?? "")")
    return state
}
