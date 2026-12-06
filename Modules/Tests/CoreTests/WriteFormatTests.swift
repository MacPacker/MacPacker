//
//  WriteFormatTests.swift
//  Modules
//
//  The formats MacPacker writes besides zip and 7z: tar, the tarballs, wim.
//  Each archive is read back by a tool that shares no code with the writer —
//  macOS's own tar for a tar, compressed or not — and by MacPacker itself.
//  Nothing on a Mac reads a wim but 7-Zip, so its command line does.
//

import Testing
import Foundation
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
/// bytes. Where it reads none, zstd, the codec's own reader takes it off first:
/// 7-Zip's.
@discardableResult
private func tar(_ args: [String], _ archive: URL) throws -> String {
    var tar = archive
    if CompressionOptions.Format(fileName: archive.lastPathComponent) == .tarZst {
        let out = archive.deletingLastPathComponent().appendingPathComponent("tar-\(UUID().uuidString)")
        try sevenZip(sevenZipTool(), ["e", "-y", "-o\(out.path)", archive.path])
        tar = try #require(FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil).first)
    }
    return try run("/usr/bin/tar", args + ["-f", tar.path])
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

/// What macOS's tar lists, in order.
private func tarEntries(_ archive: URL) throws -> [String] {
    try tar(["-t"], archive).split(separator: "\n").map(String.init)
}

/// Compresses `items` the way Finder's entries and Quick Compress do.
@MainActor
private func compress(_ items: [URL], to archive: URL, options: CompressionOptions? = nil,
                      excludeMacData: Bool = false) async throws -> ArchiveState {
    let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
    state.defaults = isolatedDefaults()
    state.defaults.set(excludeMacData, forKey: Keys.excludeMacData)
    let written = await state.compress(items, to: archive, options: options)
    #expect(written, "\(archive.lastPathComponent): \(state.error ?? state.saveError ?? "not written")")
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

            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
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
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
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
        @Test(arguments: [CompressionOptions.Format.tarGz, .tarBz2, .tarZst])
        func theCodecsOwnToolChecksTheTarball(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let archive = dir.appendingPathComponent("project.\(format.rawValue)")
            _ = try await compress([makeProject(in: dir)], to: archive)
            switch format {
            case .tarGz: try run("/usr/bin/gzip", ["-t", archive.path])
            case .tarBz2: try run("/usr/bin/bzip2", ["-t", archive.path])
            default: #expect(try sevenZip(sevenZipTool(), ["t", archive.path]).contains("Everything is Ok"))
            }
        }

        /// Every level the options offer for a format is one its codec takes,
        /// and the highest packs smaller than the lowest.
        @Test(arguments: [CompressionOptions.Format.tarGz, .tarBz2, .tarXz, .tarLz, .tarZst])
        func everyLevelOfferedIsWritten(_ format: CompressionOptions.Format) throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            var sizes: [UInt32: Int] = [:]
            for level in CompressionOptions.levels(for: format) {
                let archive = dir.appendingPathComponent("level\(level).\(format.rawValue)")
                try SevenZipArchive.writeArchive(
                    destination: archive,
                    items: [.addData(archivePath: "text.txt", data: sampleText(bytes: 300_000))],
                    options: .init(format: format, level: level))
                #expect(try tarEntries(archive) == ["text.txt"])
                sizes[level] = try FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? Int
            }
            #expect(sizes[9]! < sizes[1]!, "\(sizes)")
        }

        /// A password is refused, not dropped: 7-Zip would write the archive
        /// in plain, and nobody would know.
        @Test(arguments: CompressionOptions.Format.others)
        func aPasswordIsRefused(_ format: CompressionOptions.Format) throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let archive = dir.appendingPathComponent("locked.\(format.rawValue)")
            #expect(throws: SevenZipError.self) {
                try SevenZipArchive.writeArchive(
                    destination: archive, items: [.addData(archivePath: "a.txt", data: Data("a".utf8))],
                    options: .init(format: format, password: "secret"))
            }
            #expect(!FileManager.default.fileExists(atPath: archive.path))
        }

        /// Save As turns a zip into a tarball: every entry is written again.
        @Test func aZipIsSavedAsATarball() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let zip = dir.appendingPathComponent("in.zip")
            try SevenZipArchive.writeArchive(
                destination: zip,
                items: [.addData(archivePath: "a.txt", data: Data("a".utf8)),
                        .addData(archivePath: "dir/b.txt", data: Data("b".utf8))],
                options: .init(format: .zip))
            let tarball = dir.appendingPathComponent("out.tar.xz")
            try SevenZipArchive.writeArchive(source: zip, destination: tarball, items: [],
                                             options: .init(format: .tarXz))
            let entries = try tarEntries(tarball)
            #expect(Set(entries) == ["a.txt", "dir/b.txt"])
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
            ("x.tar", .tar), ("x.wim", .wim),
            ("x.jar", .zip), ("x.7z", .sevenZ),
        ])
        func aNameSaysTheFormat(name: String, format: CompressionOptions.Format) {
            #expect(ArchiveTypeCatalog().writtenFormat(forName: name) == format)
        }

        /// A name the writer has no format for says none: a plain gz is one
        /// compressed file, not a tarball.
        @Test(arguments: ["x.gz", "x.lz", "x.zst", "x.rar", "x"])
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
            #expect(options.levels.count == (format.tarCompressor == nil ? 1 : 5))
        }

        /// An lzip file can hold several members, one after the other, as plzip
        /// writes it: they read as one stream.
        @Test func lzipMembersReadAsOneStream() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            var both = Data()
            var expected = Data()
            for (index, text) in [sampleText(bytes: 70_000), noise(bytes: 5_000)].enumerated() {
                let member = dir.appendingPathComponent("\(index).tar.lz")
                try SevenZipArchive.writeArchive(
                    destination: member, items: [.addData(archivePath: "\(index).txt", data: text)],
                    options: .init(format: .tarLz))
                both += try Data(contentsOf: member)
                expected += try Data(contentsOf: decompressed(member, in: dir))
            }
            let joined = dir.appendingPathComponent("both.lz")
            try both.write(to: joined)
            #expect(try Data(contentsOf: decompressed(joined, in: dir)) == expected)
            #expect(try !SevenZipArchive(url: joined).test().archiveIsDamaged)
        }

        /// A damaged lzip file says so: a member's trailer holds the checksum and
        /// sizes, and an end cut off is missing its trailer.
        @Test(arguments: ["checksum", "cut"])
        func aDamagedLzipFileSaysSo(_ damage: String) throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let archive = dir.appendingPathComponent("x.tar.lz")
            try SevenZipArchive.writeArchive(
                destination: archive, items: [.addData(archivePath: "x.txt", data: sampleText(bytes: 50_000))],
                options: .init(format: .tarLz))
            var bytes = try Data(contentsOf: archive)
            if damage == "checksum" { bytes[bytes.count - 20] ^= 0xFF } else { bytes.removeLast(10) }
            try bytes.write(to: archive)
            let result = try SevenZipArchive(url: archive).test()
            #expect(result.archiveIsDamaged || !result.damaged.isEmpty)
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

/// The one stream a compressed file holds, written out by MacPacker's engine.
private func decompressed(_ file: URL, in dir: URL) throws -> URL {
    let out = dir.appendingPathComponent("decompressed-\(UUID().uuidString)")
    let written = try SevenZipArchive(url: file).extractAll(to: out)
    return try #require(written.count == 1 ? written.values.first : nil)
}
