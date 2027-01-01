//
//  LibarchiveEngineTests.swift
//  Modules
//
//  libarchive, the engine MacPacker reads, writes and changes tar and iso
//  with. It opens what other tools wrote, extracts it, and changes it in
//  place, keeping what a change does not touch as it was: modes, links, hard
//  links, long names, Finder tags. Each result is read back by a tool that
//  shares no code with MacPacker's copy of libarchive — macOS's own tar, which
//  is an older libarchive of Apple's build, 7-Zip, and macOS mounting an iso.
//

import Testing
import Foundation
import Swift7zip
@testable import Core

/// A window on `archive` with the engines MacPacker starts with.
@MainActor
private func window(on archive: URL, password: String? = nil) async throws -> ArchiveState {
    let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
    state.defaults = isolatedDefaults()
    state.passwordProvider = { _ in password }
    state.folderAccessProvider = { _ in true }
    state.open(url: archive)
    try await state.openTask?.value
    #expect(state.error == nil, "\(archive.lastPathComponent): \(state.error ?? "")")
    return state
}

/// The entry at `path`, as the window lists it.
@MainActor
private func entry(_ path: String, in state: ArchiveState) throws -> ArchiveItem {
    try #require(state.entries.values.first { $0.virtualPath == path },
                 "no \(path) in \(state.entries.values.compactMap(\.virtualPath).sorted())")
}

/// Every path the window lists, folders included, sorted.
@MainActor
private func paths(in state: ArchiveState) -> [String] {
    state.entries.values.compactMap(\.virtualPath).filter { !$0.isEmpty }.sorted()
}

/// Extracts `items` the way a drag out of the window does, and waits for it.
@MainActor
private func extract(_ items: [ArchiveItem], from state: ArchiveState, to folder: URL) async throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    await withCheckedContinuation { continuation in
        // once: the window says done again after a later save
        state.onStatusChange = { if $0 == .done { state.onStatusChange = nil; continuation.resume() } }
        state.extract(items: items, to: folder, smart: false)
    }
    #expect(state.error == nil, "\(state.error ?? "")")
}

/// Every file below `folder`, by its path there, with its contents.
private func files(in folder: URL) throws -> [String: Data] {
    var result: [String: Data] = [:]
    let base = folder.resolvingSymlinksInPath().path
    for case let url as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])! {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
        let path = url.resolvingSymlinksInPath().path
        result[String(path.dropFirst(base.count + 1))] = try Data(contentsOf: url)
    }
    return result
}

private func inode(_ url: URL) throws -> UInt64 {
    try #require(FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? UInt64)
}

private func mode(_ url: URL) throws -> Int {
    try #require(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
}

/// A folder holding what a tar has to keep: a script that runs, a link, a
/// hard link, a name longer than ustar's 100 bytes, a name outside ASCII, a
/// folder only its owner may enter, and a file with an extended attribute,
/// as Finder's tags are.
private func makeRichProject(in dir: URL) throws -> URL {
    let fm = FileManager.default
    let project = dir.appendingPathComponent("rich")
    let deep = project.appendingPathComponent(String(repeating: "long-folder-name/", count: 4))
    try fm.createDirectory(at: deep, withIntermediateDirectories: true)
    try fm.createDirectory(at: project.appendingPathComponent("private"), withIntermediateDirectories: true)
    try "hello\n".write(to: project.appendingPathComponent("readme.txt"), atomically: true, encoding: .utf8)
    try "remove me\n".write(to: project.appendingPathComponent("gone.txt"), atomically: true, encoding: .utf8)
    try "#!/bin/sh\necho hi\n".write(to: project.appendingPathComponent("run.sh"), atomically: true, encoding: .utf8)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: project.appendingPathComponent("run.sh").path)
    try fm.createSymbolicLink(atPath: project.appendingPathComponent("link.txt").path, withDestinationPath: "readme.txt")
    try fm.linkItem(at: project.appendingPathComponent("readme.txt"), to: project.appendingPathComponent("hard.txt"))
    try "deep\n".write(to: deep.appendingPathComponent("a-file-whose-path-is-longer-than-a-hundred-bytes.txt"),
                       atomically: true, encoding: .utf8)
    try "grüße\n".write(to: project.appendingPathComponent("Grüße.txt"), atomically: true, encoding: .utf8)
    try "secret\n".write(to: project.appendingPathComponent("private/note.txt"), atomically: true, encoding: .utf8)
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: project.appendingPathComponent("private").path)
    try run("/usr/bin/xattr", ["-w", "com.example.tag", "kept", project.appendingPathComponent("readme.txt").path])
    return project
}

/// A tar macOS's tar wrote of `a.txt` and two hard links to it, `b.txt` and
/// `c.txt`: `a.txt` holds the data, each link only names it.
private func hardLinkedTar(in dir: URL) throws -> URL {
    let source = dir.appendingPathComponent("files")
    try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    try "a\n".write(to: source.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    for name in ["b.txt", "c.txt"] {
        try FileManager.default.linkItem(at: source.appendingPathComponent("a.txt"), to: source.appendingPathComponent(name))
    }
    let tar = dir.appendingPathComponent("linked.tar")
    try run("/usr/bin/tar", ["-cf", tar.path, "-C", source.path, "a.txt", "b.txt", "c.txt"])
    return tar
}

/// A tar of sixteen GNU sparse files, `00.bin` to `15.bin`, each just below
/// 2^60 bytes long by its header — the most libarchive takes — with one byte
/// stored: what a crafted file can claim. Together they claim 2^64.
private func hugeSparseTar() -> Data {
    let size: UInt64 = (1 << 60) - 1
    func bigEndian(_ value: UInt64, _ count: Int) -> [UInt8] {
        (0..<count).reversed().map { $0 < 8 ? UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) : 0 }
    }
    func header(_ name: String) -> Data {
        var h = [UInt8](repeating: 0, count: 512)
        func put(_ bytes: [UInt8], at offset: Int) { h.replaceSubrange(offset..<offset + bytes.count, with: bytes) }
        put(Array(name.utf8), at: 0)
        for (field, offset) in [("0000644", 100), ("0000000", 108), ("0000000", 116), ("00000000001", 124),
                                ("00000000000", 136), ("00000000001", 398)] {
            put(Array(field.utf8) + [0], at: offset)
        }
        put(Array("S".utf8), at: 156)
        put(Array("ustar  ".utf8) + [0], at: 257)
        // its one run, the last byte, and its length unpacked, in base 256
        put([0x80] + bigEndian(size - 1, 11), at: 386)
        put([0x80] + bigEndian(size, 11), at: 483)
        put(Array(repeating: 0x20, count: 8), at: 148)
        put(Array(String(format: "%06o", h.reduce(0) { $0 + Int($1) }).utf8) + [0, 0x20], at: 148)
        return Data(h)
    }
    let stored = Data("x".utf8) + Data(count: 511)
    return (0..<16).reduce(Data()) { $0 + header(String(format: "%02d.bin", $1)) + stored } + Data(count: 1024)
}

/// What a change to a rich project must leave as it was, read from `root`,
/// where another tool extracted it.
private func expectRichProjectKept(at root: URL) throws {
    let fm = FileManager.default
    #expect(try String(contentsOf: root.appendingPathComponent("readme.txt"), encoding: .utf8) == "hello\n")
    #expect(try mode(root.appendingPathComponent("run.sh")) == 0o755)
    #expect(try fm.destinationOfSymbolicLink(atPath: root.appendingPathComponent("link.txt").path) == "readme.txt")
    #expect(try inode(root.appendingPathComponent("hard.txt")) == inode(root.appendingPathComponent("readme.txt")),
            "the hard link came out as a copy")
    let long = root.appendingPathComponent(String(repeating: "long-folder-name/", count: 4)
                                           + "a-file-whose-path-is-longer-than-a-hundred-bytes.txt")
    #expect(try String(contentsOf: long, encoding: .utf8) == "deep\n")
    #expect(try String(contentsOf: root.appendingPathComponent("Grüße.txt"), encoding: .utf8) == "grüße\n")
    #expect(try mode(root.appendingPathComponent("private")) == 0o700)
    #expect(extendedAttribute("com.example.tag", at: root.appendingPathComponent("readme.txt")) == Data("kept".utf8),
            "the tag is gone")
}

extension AllCoreTests {

    // MARK: - What other tools wrote

    @MainActor struct LibarchiveForeignTests {

        /// A tar macOS's tar wrote — `._` entries for the tags, pax headers for
        /// the long name, a hard link — opens editable, loses a file, gains one,
        /// and is saved over itself: macOS's tar finds everything else as it
        /// was. Compressed too, by each codec macOS's tar writes.
        @Test(arguments: [("tar", [String]()), ("tar.gz", ["-z"]), ("tar.bz2", ["-j"]),
                          ("tar.xz", ["-J"]), ("tar.lz", ["--lzip"])])
        func aTarFromMacOSTarIsChangedKeepingTheRest(_ ending: String, _ flags: [String]) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let project = try makeRichProject(in: dir)
            let archive = dir.appendingPathComponent("rich.\(ending)")
            try run("/usr/bin/tar", ["-c"] + flags + ["-f", archive.path, "-C", dir.path, "rich"])

            let state = try await window(on: archive)
            #expect(state.canBeEdited, "\(ending) from macOS's tar opens read-only")
            #expect(state.activeEngine == .libarchive)
            state.remove(items: [try entry("rich/gone.txt", in: state)])
            let added = dir.appendingPathComponent("added.txt")
            try "added\n".write(to: added, atomically: true, encoding: .utf8)
            #expect(await state.add(urls: [added], into: try entry("rich", in: state)).value)
            await state.save()?.value
            #expect(state.saveError == nil, "\(state.saveError ?? "")")

            let out = dir.appendingPathComponent("out")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            try run("/usr/bin/tar", ["-x", "-C", out.path, "-f", archive.path])
            let root = out.appendingPathComponent("rich")
            try expectRichProjectKept(at: root)
            #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("gone.txt").path))
            #expect(try String(contentsOf: root.appendingPathComponent("added.txt"), encoding: .utf8) == "added\n")
            _ = project
        }

        /// MacPacker extracts what macOS's tar wrote as macOS's tar does: the
        /// tag on its file, the hard link a link, no stray `._` file.
        @Test func aTarFromMacOSTarExtractsWhole() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            _ = try makeRichProject(in: dir)
            let archive = dir.appendingPathComponent("rich.tar.gz")
            try run("/usr/bin/tar", ["-czf", archive.path, "-C", dir.path, "rich"])

            let state = try await window(on: archive)
            let out = dir.appendingPathComponent("ours")
            try await extract([try entry("rich", in: state)], from: state, to: out)
            try expectRichProjectKept(at: out.appendingPathComponent("rich"))
            #expect(!FileManager.default.fileExists(atPath: out.appendingPathComponent("rich/._readme.txt").path))
        }

        /// A tar whose entries claim more than 64 bits can add up — sixteen
        /// sparse files of 2^60 bytes, as a crafted one can — opens, its size
        /// the most there can be, and doesn't crash the app.
        @Test func entriesPastWhatCanBeCountedOpen() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let tar = dir.appendingPathComponent("huge.tar")
            try hugeSparseTar().write(to: tar)

            let listed = try await ArchiveLibarchiveEngine().loadArchive(url: tar, passwordResolver: { _ in nil })
            #expect(listed.uncompressedSize == Int64.max)
            let state = try await window(on: tar)
            #expect(paths(in: state) == (0..<16).map { String(format: "%02d.bin", $0) })
        }

        /// A copy of that tar as a zip or a dmg, with a file added, extracts
        /// its entries on the way: refused for want of room, not crashed adding
        /// up what that needs.
        @Test(arguments: [CompressionOptions.Format.zip, .dmg])
        func aCopyOfEntriesPastWhatCanBeCountedIsRefused(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let tar = dir.appendingPathComponent("huge.tar")
            try hugeSparseTar().write(to: tar)
            let added = dir.appendingPathComponent("added.txt")
            try "added\n".write(to: added, atomically: true, encoding: .utf8)

            let state = try await window(on: tar)
            #expect(await state.add(urls: [added]).value)
            let copy = dir.appendingPathComponent("copy.\(format.rawValue)")
            await state.save(to: copy, options: .init(format: format))?.value
            #expect(state.saveError?.contains("free space") == true, "\(state.saveError ?? "saved")")
            #expect(!FileManager.default.fileExists(atPath: copy.path))
        }

        /// An iso hdiutil made opens editable, loses a file, gains one, and is
        /// saved over itself: macOS mounts it, everything else as it was.
        @Test func anIsoFromHdiutilIsChanged() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("disc")
            try FileManager.default.createDirectory(at: source.appendingPathComponent("docs"), withIntermediateDirectories: true)
            try "keep\n".write(to: source.appendingPathComponent("docs/keep.txt"), atomically: true, encoding: .utf8)
            try "gone\n".write(to: source.appendingPathComponent("gone.txt"), atomically: true, encoding: .utf8)
            let image = dir.appendingPathComponent("disc.iso")
            try run("/usr/bin/hdiutil", ["makehybrid", "-quiet", "-iso", "-joliet", "-o", image.path, source.path])

            let state = try await window(on: image)
            #expect(state.canBeEdited)
            state.remove(items: [try entry("gone.txt", in: state)])
            let added = dir.appendingPathComponent("added.txt")
            try "added\n".write(to: added, atomically: true, encoding: .utf8)
            #expect(await state.add(urls: [added], into: try entry("docs", in: state)).value)
            await state.save()?.value
            #expect(state.saveError == nil, "\(state.saveError ?? "")")

            let mount = dir.appendingPathComponent("mount")
            try run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-mountpoint", mount.path, image.path])
            defer { _ = try? run("/usr/bin/hdiutil", ["detach", mount.path]) }
            #expect(try String(contentsOf: mount.appendingPathComponent("docs/keep.txt"), encoding: .utf8) == "keep\n")
            #expect(try String(contentsOf: mount.appendingPathComponent("docs/added.txt"), encoding: .utf8) == "added\n")
            #expect(!FileManager.default.fileExists(atPath: mount.appendingPathComponent("gone.txt").path))
        }

        /// An iso that boots, or carries a second file system — UDF, or HFS+
        /// for a Mac — opens with its files but can't be changed: saved, it
        /// would lose its boot record or that file system. A copy as a zip
        /// still is made. A plain iso stays editable.
        @Test(arguments: [
            (["-iso", "-joliet"], true),
            (["-iso", "-joliet", "-eltorito-boot", "BOOT", "-no-emul-boot"], false),
            (["-iso", "-joliet", "-udf"], false),
            (["-iso", "-joliet", "-hfs"], false),
        ])
        func anIsoWithMoreThanItsFilesIsReadOnly(_ options: [String], editable: Bool) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let image = try hdiutilIso(options, in: dir)

            let state = try await window(on: image)
            // 7-Zip lists a Mac hybrid's HFS+ side, its volume as a folder
            let file = try #require(paths(in: state).first { $0 == "a.txt" || $0 == "Disc/a.txt" },
                                    "\(paths(in: state))")
            #expect(state.canBeEdited == editable)
            guard !editable else { return }
            let copy = dir.appendingPathComponent("copy.zip")
            await state.save(to: copy, options: .init(format: .zip))?.value
            #expect(state.saveError == nil, "\(state.saveError ?? "")")
            #expect(try sevenZip(sevenZipTool(), ["e", "-so", copy.path, file]) == "a\n")
        }

        /// Such a disc is written as no format: as an iso it would lose what
        /// makes it that disc. A file named `.iso` still is written as one.
        @Test func aBootableOrHybridDiscIsWrittenAsNothing() throws {
            let catalog = ArchiveTypeCatalog()
            #expect(catalog.writtenFormat(of: try #require(catalog.getType(for: "isohybrid"))) == nil)
            #expect(catalog.writtenFormat(forExtension: "iso") == .iso)
        }

        /// An iso with a master boot record in front, as a Linux installer's
        /// has to boot from a USB stick, is read-only too.
        @Test func anIsoThatBootsFromAStickIsReadOnly() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let image = try hdiutilIso(["-iso", "-joliet"], in: dir)
            let handle = try FileHandle(forWritingTo: image)
            try handle.seek(toOffset: 510)
            try handle.write(contentsOf: Data([0x55, 0xAA]))
            try handle.close()

            let state = try await window(on: image)
            #expect(paths(in: state).contains("a.txt"))
            #expect(!state.canBeEdited)
        }

        /// A tar cut short — a download that stopped — opens with what it has,
        /// as it did before MacPacker wrote tars: through 7-Zip, unchanged.
        @Test func aCutShortTarOpens() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            try "a\n".write(to: dir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
            try noise(bytes: 1 << 16).write(to: dir.appendingPathComponent("b.bin"))
            let whole = dir.appendingPathComponent("whole.tar")
            try run("/usr/bin/tar", ["--no-mac-metadata", "-cf", whole.path, "-C", dir.path, "a.txt", "b.bin"])
            let bytes = try Data(contentsOf: whole)
            let cut = dir.appendingPathComponent("cut.tar")
            try bytes.prefix(bytes.count * 2 / 3).write(to: cut)

            let state = try await window(on: cut)
            #expect(paths(in: state).contains("a.txt"), "\(paths(in: state))")
            #expect(!state.canBeEdited)
        }

        /// An iso `hdiutil makehybrid` makes with `options` from a folder that
        /// holds `a.txt`; `BOOT` stands for a boot image of four sectors.
        private func hdiutilIso(_ options: [String], in dir: URL) throws -> URL {
            let source = dir.appendingPathComponent("disc")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try "a\n".write(to: source.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
            let boot = dir.appendingPathComponent("boot.img")
            try Data(count: 4 * 2048).write(to: boot)
            let image = dir.appendingPathComponent("disc.iso")
            try run("/usr/bin/hdiutil", ["makehybrid", "-quiet", "-o", image.path]
                    + options.map { $0 == "BOOT" ? boot.path : $0 } + ["-default-volume-name", "Disc", source.path])
            return image
        }
    }

    // MARK: - The fixtures every engine reads

    @Suite(.enabled(if: testArchivesAvailable))
    @MainActor struct LibarchiveFixtureTests {

        private static let folder = Bundle.module.url(
            forResource: "defaultArchives", withExtension: nil, subdirectory: "TestArchives")!

        /// What another tool extracts from the fixture with `ending`: macOS's
        /// tar from a GNU tar, 7-Zip from the iso, and from every tarball, which
        /// all hold the plain tar, macOS's tar from that.
        private static func reference(for ending: String, in dir: URL) throws -> [String: Data] {
            let out = dir.appendingPathComponent("reference")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            switch ending {
            case "iso":
                try sevenZip(sevenZipTool(), ["x", "-y", "-o\(out.path)", folder.appendingPathComponent("defaultArchive.iso").path])
            case "gtar":
                try run("/usr/bin/tar", ["-x", "-C", out.path, "-f", folder.appendingPathComponent("defaultArchive.gtar").path])
            default:
                try run("/usr/bin/tar", ["-x", "-C", out.path, "-f", folder.appendingPathComponent("defaultArchive.tar").path])
            }
            return try files(in: out)
        }

        /// Every tar, by every compression MacPacker opens, and the iso: the
        /// engines MacPacker starts with list them as 7-Zip does, and extract
        /// what another tool does, byte for byte.
        @Test(arguments: ["tar", "gtar", "tar.gz", "tgz", "tar.bz2", "tbz", "tbz2", "tar.xz", "txz",
                          "tar.lz", "tlz", "tar.zst", "tzst", "tar.br", "tbr", "tar.lrz", "tlrz",
                          "tar.lzma", "tlzma", "tar.Z", "taz", "tar.lz4", "tlz4", "tar.sz", "iso"])
        func opensAndExtractsWhatTheFixtureHolds(_ ending: String) async throws {
            let archive = Self.folder.appendingPathComponent("defaultArchive.\(ending)")
            let state = try await window(on: archive)
            #expect(state.type?.id == (ending == "iso" ? "iso" : "tar"))
            #expect(state.activeEngine == .libarchive)
            #expect(state.entries.count == 5, "\(paths(in: state))")
            #expect(state.root?.children?.count == 2)

            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let out = dir.appendingPathComponent("out")
            let top = (state.root?.children ?? []).compactMap { state.entries[$0] }
            try await extract(top, from: state, to: out)
            #expect(try files(in: out) == Self.reference(for: ending, in: dir))
        }

        /// sarensw/MacPacker#228. Keka names a snappy tar `.tsz` or `.tsnz`, as
        /// it names a brotli one `.tbr`: the fixture, under each name, opens as
        /// the tar it is; as a plain snappy stream, the file inside is its tar.
        @Test(arguments: ["tsz", "tsnz"])
        func opensASnappyTarByKekasShortName(_ ending: String) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let archive = dir.appendingPathComponent("defaultArchive.\(ending)")
            try FileManager.default.copyItem(at: Self.folder.appendingPathComponent("defaultArchive.tar.sz"), to: archive)
            let state = try await window(on: archive)
            #expect(state.type?.id == "tar")
            #expect(state.activeEngine == .libarchive)
            #expect(state.entries.count == 5, "\(paths(in: state))")
            #expect(state.root?.children?.count == 2)
            #expect(ArchiveStreamEngine<SnappyCodec>.innerName(of: archive) == "defaultArchive.tar")
        }

        /// A tarball lrzip 0.6 wrote with each of its other compressors but LZO,
        /// and with none, opens and extracts what the plain tar holds: lrzip
        /// picks one per file, and MacPacker's lrzip, a newer one, reads them.
        @Test(arguments: ["bzip2", "gzip", "none", "zpaq"])
        func anLrzipTarballOfEveryMethodOpens(_ method: String) async throws {
            let archive = Bundle.module.url(forResource: "lrzip", withExtension: nil, subdirectory: "TestArchives")!
                .appendingPathComponent("method_\(method).tar.lrz")
            let state = try await window(on: archive)
            #expect(state.entries.count == 5, "\(paths(in: state))")

            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let out = dir.appendingPathComponent("out")
            let top = (state.root?.children ?? []).compactMap { state.entries[$0] }
            try await extract(top, from: state, to: out)
            #expect(try files(in: out) == Self.reference(for: "tar.lrz", in: dir))
        }

        /// A tarball `lrzip -l` wrote says why it doesn't open: MacPacker's
        /// lrzip has no LZO for now (CLrzip/nolzo.c), and the file isn't damaged.
        @Test func anLrzipTarballOfLzoSaysWhyItDoesNotOpen() async throws {
            let archive = Bundle.module.url(forResource: "lrzip", withExtension: nil, subdirectory: "TestArchives")!
                .appendingPathComponent("method_lzo.tar.lrz")
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            state.open(url: archive)
            try? await state.openTask?.value
            #expect(state.error == "method_lzo.tar.lrz is compressed with LZO, which MacPacker can't open.",
                    "\(state.error ?? "opened")")
        }

        /// Discs named `.iso` that hold no ISO 9660 libarchive can save whole —
        /// UDF, a GameCube's, an Xbox's — open as they did before MacPacker
        /// wrote isos, through 7-Zip, and can't be changed: saved, the disc
        /// would be gone. nil: whatever 7-Zip lists.
        @Test(arguments: [
            ("udf/defaultArchive.iso", ["folder", "folder/NestedArchive.zip", "folder/README.md", "hello world.txt"]),
            ("gamecube/defaultArchive.iso", ["keynote.pdf", "photo.psd", "taxes.xlsx"]),
            ("xiso/defaultArchive.iso", nil),
        ])
        func aDiscOfAnotherKindIsReadOnly(_ path: String, listed: [String]?) async throws {
            let archive = Bundle.module.url(
                forResource: "alternative-extensions/\(path)", withExtension: nil, subdirectory: "TestArchives")!
            let state = try await window(on: archive)
            if let listed { #expect(paths(in: state) == listed) }
            #expect(!state.canBeEdited)
        }

        /// A tar whose paths start with `./`, as GNU tar writes them from `.`,
        /// lists as the one without.
        @Test func aDotSlashTarListsAsThePlainOne() async throws {
            let dotted = try await window(on: Self.folder.appendingPathComponent("defaultArchive-dotslash.tar"))
            let plain = try await window(on: Self.folder.appendingPathComponent("defaultArchive.tar"))
            #expect(paths(in: dotted) == paths(in: plain))
        }

        /// A GNU tar and a tarball of every compression MacPacker writes, as
        /// other tools made them, are changed in place: macOS's tar finds the
        /// change and the rest.
        @Test(arguments: ["gtar", "tar.gz", "tar.bz2", "tar.xz", "tar.lz", "tar.zst", "tar.br", "tar.lz4", "tar.sz", "tar.lrz"])
        func aFixtureIsChanged(_ ending: String) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let archive = dir.appendingPathComponent("copy.\(ending)")
            try FileManager.default.copyItem(at: Self.folder.appendingPathComponent("defaultArchive.\(ending)"), to: archive)
            let state = try await window(on: archive)
            #expect(state.canBeEdited)
            state.remove(items: [try entry("hello world.txt", in: state)])
            let added = dir.appendingPathComponent("added.txt")
            try "added\n".write(to: added, atomically: true, encoding: .utf8)
            #expect(await state.add(urls: [added]).value)
            await state.save()?.value
            #expect(state.saveError == nil, "\(state.saveError ?? "")")

            let out = dir.appendingPathComponent("out")
            try extractWithAnotherTool(archive, to: out)
            var expected = try Self.reference(for: ending, in: dir)
            expected["hello world.txt"] = nil
            expected["added.txt"] = Data("added\n".utf8)
            #expect(try files(in: out) == expected)
        }
    }

    // MARK: - Writing

    @MainActor struct LibarchiveWriterTests {

        /// A move renames the entry and nothing else; a hard link to it follows.
        @Test func aMoveRenamesAndAHardLinkFollows() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("files")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try "a\n".write(to: source.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
            try FileManager.default.linkItem(at: source.appendingPathComponent("a.txt"), to: source.appendingPathComponent("b.txt"))
            let tar = dir.appendingPathComponent("in.tar")
            try run("/usr/bin/tar", ["-cf", tar.path, "-C", source.path, "a.txt", "b.txt"])
            let listed = try Libarchive.list(tar)
            let a = try #require(listed.first { $0.path == "a.txt" })

            let moved = dir.appendingPathComponent("out.tar")
            try Libarchive.write(.tar, to: moved, source: tar, changes: [.move(sourceIndex: a.index, newPath: "c.txt")],
                                 scratch: dir, progress: { _, _ in true })
            let out = dir.appendingPathComponent("out")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            try run("/usr/bin/tar", ["-x", "-C", out.path, "-f", moved.path])
            #expect(try String(contentsOf: out.appendingPathComponent("c.txt"), encoding: .utf8) == "a\n")
            #expect(!FileManager.default.fileExists(atPath: out.appendingPathComponent("a.txt").path))
            #expect(try inode(out.appendingPathComponent("b.txt")) == inode(out.appendingPathComponent("c.txt")))
        }

        /// A file removed takes nothing from the hard links to it: the first
        /// takes its data, and the other still links to that one.
        @Test func aRemovedFileLeavesItsHardLinksTheirData() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let tar = try hardLinkedTar(in: dir)
            let a = try #require(try Libarchive.list(tar).first { $0.path == "a.txt" })

            let changed = dir.appendingPathComponent("out.tar")
            try Libarchive.write(.tar, to: changed, source: tar, changes: [.remove(sourceIndex: a.index)],
                                 scratch: dir, progress: { _, _ in true })
            let out = dir.appendingPathComponent("out")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            try run("/usr/bin/tar", ["-x", "-C", out.path, "-f", changed.path])
            #expect(!FileManager.default.fileExists(atPath: out.appendingPathComponent("a.txt").path))
            #expect(try String(contentsOf: out.appendingPathComponent("b.txt"), encoding: .utf8) == "a\n")
            #expect(try String(contentsOf: out.appendingPathComponent("c.txt"), encoding: .utf8) == "a\n")
            #expect(try inode(out.appendingPathComponent("b.txt")) == inode(out.appendingPathComponent("c.txt")))
        }

        /// A file replaced — removed, and added again at the end — leaves the
        /// hard links to it what they held, as replacing a file on a disk does.
        @Test func aReplacedFileLeavesItsHardLinksTheOldData() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let tar = try hardLinkedTar(in: dir)
            let a = try #require(try Libarchive.list(tar).first { $0.path == "a.txt" })
            let newer = dir.appendingPathComponent("newer.txt")
            try "new\n".write(to: newer, atomically: true, encoding: .utf8)

            let changed = dir.appendingPathComponent("out.tar")
            try Libarchive.write(.tar, to: changed, source: tar, changes: [
                .remove(sourceIndex: a.index),
                .addFile(archivePath: "a.txt", diskPath: newer, modificationDate: nil, posixPermissions: nil)
            ], scratch: dir, progress: { _, _ in true })
            let out = dir.appendingPathComponent("out")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            try run("/usr/bin/tar", ["-x", "-C", out.path, "-f", changed.path])
            #expect(try String(contentsOf: out.appendingPathComponent("a.txt"), encoding: .utf8) == "new\n")
            #expect(try String(contentsOf: out.appendingPathComponent("b.txt"), encoding: .utf8) == "a\n")
            #expect(try String(contentsOf: out.appendingPathComponent("c.txt"), encoding: .utf8) == "a\n")
            #expect(try inode(out.appendingPathComponent("b.txt")) == inode(out.appendingPathComponent("c.txt")))
        }

        /// A hard link dragged out on its own comes out with its data, not as
        /// nothing; and a Save As without the file it links to keeps it too.
        @Test func aHardLinkWithoutTheFileItLinksToKeepsItsData() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let tar = try hardLinkedTar(in: dir)

            let state = try await window(on: tar)
            let out = dir.appendingPathComponent("dragged")
            try await extract([try entry("b.txt", in: state)], from: state, to: out)
            #expect(try files(in: out) == ["b.txt": Data("a\n".utf8)])

            state.remove(items: [try entry("a.txt", in: state)])
            let zip = dir.appendingPathComponent("copy.zip")
            await state.save(to: zip, options: .init(format: .zip))?.value
            #expect(state.saveError == nil, "\(state.saveError ?? "")")
            let copied = dir.appendingPathComponent("copied")
            try sevenZip(sevenZipTool(), ["x", "-y", "-o\(copied.path)", zip.path])
            #expect(try files(in: copied) == ["b.txt": Data("a\n".utf8), "c.txt": Data("a\n".utf8)])
        }

        /// Stopped partway — by Cancel in a window, in Quick Compress or for
        /// the Finder's entries — a new archive of any format is not written.
        @Test(arguments: CompressionOptions.Format.others)
        func aStoppedSaveWritesNothing(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let big = dir.appendingPathComponent("big.bin")
            try noise(bytes: 8 << 20).write(to: big)
            let archive = dir.appendingPathComponent("stopped.\(format.rawValue)")
            let cancel = ExtractionCancelFlag()
            let saver = ArchiveSaver(
                source: nil, splitArchiveName: nil, sourceAsOpened: nil, target: archive,
                items: [.addFile(archivePath: "big.bin", diskPath: big, modificationDate: nil, posixPermissions: nil)],
                options: .init(format: format), isSaveAs: false, sourcePassword: nil,
                passwordResolver: { _ in nil }, folderAccessProvider: nil,
                onProgress: { _, _, _ in }, cancel: cancel)
            cancel.cancel()
            await #expect(throws: (any Error).self) { _ = try await saver.save() }
            #expect(!FileManager.default.fileExists(atPath: archive.path))
        }

        /// A save that fails — a file added was gone by then — leaves the
        /// archive as it was, byte for byte.
        @Test(arguments: CompressionOptions.Format.editedOthers)
        func aFailedSaveLeavesTheArchiveAlone(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let file = dir.appendingPathComponent("a.txt")
            try "a\n".write(to: file, atomically: true, encoding: .utf8)
            let archive = dir.appendingPathComponent("kept.\(format.rawValue)")
            let writer = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            writer.defaults = isolatedDefaults()
            #expect(await writer.compress([file], to: archive) != nil)
            let before = try Data(contentsOf: archive)

            let state = try await window(on: archive)
            let vanishing = dir.appendingPathComponent("vanishing.txt")
            try "soon gone\n".write(to: vanishing, atomically: true, encoding: .utf8)
            #expect(await state.add(urls: [vanishing]).value)
            try FileManager.default.removeItem(at: vanishing)
            await state.save()?.value
            #expect(state.saveError != nil, "saved without the file it was to add")
            #expect(try Data(contentsOf: archive) == before)
        }

        /// A Save As over another file — the save panel's Replace — that
        /// fails leaves that file as it was, byte for byte: until the new
        /// archive is complete it is written beside it, then swapped in. It
        /// was written over from the start and removed on the failure, in every
        /// format but dmg.
        @Test(arguments: CompressionOptions.Format.allCases)
        func aFailedSaveAsLeavesTheFileItWasToReplace(_ format: CompressionOptions.Format) async throws {
            _ = builtLrzip
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let file = dir.appendingPathComponent("a.txt")
            try "a\n".write(to: file, atomically: true, encoding: .utf8)
            let archive = dir.appendingPathComponent("source.zip")
            let writer = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            writer.defaults = isolatedDefaults()
            #expect(await writer.compress([file], to: archive) != nil)
            let existing = dir.appendingPathComponent("existing.\(format.rawValue)")
            let before = Data("not to be lost\n".utf8)
            try before.write(to: existing)

            let state = try await window(on: archive)
            let vanishing = dir.appendingPathComponent("vanishing.txt")
            try "soon gone\n".write(to: vanishing, atomically: true, encoding: .utf8)
            #expect(await state.add(urls: [vanishing]).value)
            try FileManager.default.removeItem(at: vanishing)
            await state.save(to: existing, options: .init(format: format))?.value
            #expect(state.saveError != nil, "saved without the file it was to add")
            #expect((try? Data(contentsOf: existing)) == before)
            #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == ["a.txt", "existing.\(format.rawValue)", "source.zip"])
        }

        /// A save whose added file was gone by then says which file, the same in
        /// every format. A tar said "The operation couldn't be completed. No such
        /// file or directory", a zip "Archive write failed: Cannot open file:"
        /// and the whole path.
        @Test(arguments: CompressionOptions.Format.allCases)
        func aSaveWhoseAddedFileIsGoneNamesIt(_ format: CompressionOptions.Format) async throws {
            _ = builtLrzip
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let file = dir.appendingPathComponent("a.txt")
            try "a\n".write(to: file, atomically: true, encoding: .utf8)
            let archive = dir.appendingPathComponent("source.zip")
            let writer = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            writer.defaults = isolatedDefaults()
            #expect(await writer.compress([file], to: archive) != nil)

            let state = try await window(on: archive)
            let vanishing = dir.appendingPathComponent("vanishing.txt")
            try "soon gone\n".write(to: vanishing, atomically: true, encoding: .utf8)
            #expect(await state.add(urls: [vanishing]).value)
            try FileManager.default.removeItem(at: vanishing)
            let target = dir.appendingPathComponent("new.\(format.rawValue)")
            await state.save(to: target, options: .init(format: format))?.value
            #expect(state.saveError == "vanishing.txt no longer exists, so it can't be added to the archive.")
            #expect(!FileManager.default.fileExists(atPath: target.path))
        }

        /// Stopped while it writes, a Save As over another file leaves that file
        /// as it was too, and a Save As that goes through replaces it.
        @Test(arguments: CompressionOptions.Format.allCases)
        func aStoppedSaveAsLeavesTheFileItWasToReplace(_ format: CompressionOptions.Format) async throws {
            _ = builtLrzip
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let big = dir.appendingPathComponent("big.bin")
            try noise(bytes: 8 << 20).write(to: big)
            let existing = dir.appendingPathComponent("existing.\(format.rawValue)")
            let before = Data("not to be lost\n".utf8)
            func saver(_ cancel: ExtractionCancelFlag, stopping: Bool) -> ArchiveSaver {
                ArchiveSaver(
                    source: nil, splitArchiveName: nil, sourceAsOpened: nil, target: existing,
                    items: [.addFile(archivePath: "big.bin", diskPath: big, modificationDate: nil, posixPermissions: nil)],
                    options: .init(format: format), isSaveAs: true, sourcePassword: nil,
                    passwordResolver: { _ in nil }, folderAccessProvider: nil,
                    onProgress: { _, _, _ in if stopping { cancel.cancel() } }, cancel: cancel)
            }
            try before.write(to: existing)
            await #expect(throws: (any Error).self) { _ = try await saver(ExtractionCancelFlag(), stopping: true).save() }
            #expect((try? Data(contentsOf: existing)) == before)
            #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == ["big.bin", "existing.\(format.rawValue)"])

            _ = try await saver(ExtractionCancelFlag(), stopping: false).save()
            #expect((try? Data(contentsOf: existing)) != before)
        }

        /// A save that fails says why: libarchive in its own words, which
        /// name the entry or the limit, a compressor in a sentence that names
        /// no library. Never "The operation couldn't be completed. (Core.…)".
        @Test func aFailedSaveSaysWhy() {
            #expect(LibarchiveError(nil, "Pathname too long").localizedDescription == "Pathname too long")
            for error in [StreamCodecError.damaged(.other), .locked, .library("zstd could not start")] {
                #expect(!error.localizedDescription.contains("Core."), "\(error.localizedDescription)")
                #expect(!error.localizedDescription.contains("zstd"), "\(error.localizedDescription)")
            }
        }

        /// A tarball inside a zip is changed like one on its own: the zip
        /// takes it back, compressed as it was.
        @Test func aTarballInsideAZipIsChanged() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let file = dir.appendingPathComponent("a.txt")
            try "a\n".write(to: file, atomically: true, encoding: .utf8)
            let tarball = dir.appendingPathComponent("inner.tar.gz")
            try run("/usr/bin/tar", ["-czf", tarball.path, "-C", dir.path, "a.txt"])
            let outer = dir.appendingPathComponent("outer.zip")
            try SevenZipArchive.writeArchive(
                destination: outer, items: [.addFile(archivePath: "inner.tar.gz", diskPath: tarball)],
                options: .init(format: .zip))

            let state = try await window(on: outer)
            let inner = try entry("inner.tar.gz", in: state)
            try await state.openInPlace(item: inner)
            let added = dir.appendingPathComponent("b.txt")
            try "b\n".write(to: added, atomically: true, encoding: .utf8)
            #expect(await state.add(urls: [added], into: inner).value)
            await state.save()?.value
            #expect(state.saveError == nil, "\(state.saveError ?? "")")

            let out = dir.appendingPathComponent("out")
            try sevenZip(sevenZipTool(), ["x", "-y", "-o\(out.path)", outer.path])
            try run("/usr/bin/gzip", ["-t", out.appendingPathComponent("inner.tar.gz").path])
            #expect(try run("/usr/bin/tar", ["-tf", out.appendingPathComponent("inner.tar.gz").path])
                        .split(separator: "\n").sorted() == ["a.txt", "b.txt"])
        }
    }

    // MARK: - From one format to another

    @MainActor struct CrossFormatSaveAsTests {

        /// Save As writes any archive MacPacker opens as any format it writes:
        /// read by the engine that opened it, written by the target's. The copy
        /// holds the same files. Each format is written from a zip, and read
        /// into a 7z, and a few go from one new format to another.
        @Test(arguments: CompressionOptions.Format.others.map { (CompressionOptions.Format.zip, $0) }
            + CompressionOptions.Format.others.map { ($0, CompressionOptions.Format.sevenZ) }
            + [(.tar, .iso), (.iso, .tarZst), (.tarLz, .dmg), (.wim, .tarXz), (.tarLrz, .tarBr)])
        func aSaveAsCopiesTheFiles(_ from: CompressionOptions.Format, _ to: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let project = dir.appendingPathComponent("project")
            try FileManager.default.createDirectory(at: project.appendingPathComponent("sub"), withIntermediateDirectories: true)
            try "one\n".write(to: project.appendingPathComponent("one.txt"), atomically: true, encoding: .utf8)
            try "two\n".write(to: project.appendingPathComponent("sub/two.txt"), atomically: true, encoding: .utf8)
            let source = dir.appendingPathComponent("source.\(from.rawValue)")
            let writer = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            writer.defaults = isolatedDefaults()
            #expect(await writer.compress([project], to: source) != nil, "\(writer.saveError ?? "")")

            let state = try await window(on: source)
            let copy = dir.appendingPathComponent("copy.\(to.rawValue)")
            await state.save(to: copy, options: .init(format: to))?.value
            #expect(state.saveError == nil, "\(state.saveError ?? "")")

            let again = try await window(on: copy)
            let out = dir.appendingPathComponent("out")
            let top = (again.root?.children ?? []).compactMap { again.entries[$0] }
            try await extract(top, from: again, to: out)
            // a dmg of one folder is a volume of that name, read as the folder
            #expect(try files(in: out) == ["project/one.txt": Data("one\n".utf8), "project/sub/two.txt": Data("two\n".utf8)])
        }

        /// Two names that differ only in case — the Linux kernel's source has
        /// such — stay two files with their own contents in a copy as another
        /// format, though the disk they are extracted to on the way takes them
        /// for one.
        @Test(arguments: [CompressionOptions.Format.zip, .sevenZ])
        func namesThatDifferOnlyInCaseStayTwoFiles(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await window(on: casedTar(in: dir))
            let copy = dir.appendingPathComponent("copy.\(format.rawValue)")
            await state.save(to: copy, options: .init(format: format))?.value
            #expect(state.saveError == nil, "\(state.saveError ?? "")")
            let tool = try sevenZipTool()
            #expect(try sevenZip(tool, ["e", "-so", "-ssc", copy.path, "Readme.txt"]) == "first")
            #expect(try sevenZip(tool, ["e", "-so", "-ssc", copy.path, "README.txt"]) == "second")
        }

        /// Codex review of #520: a dmg is a disk that ignores case, where the two
        /// are one file. The save is refused, naming it, and nothing is written.
        @Test func namesThatDifferOnlyInCaseAreRefusedInADmg() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await window(on: casedTar(in: dir))
            let image = dir.appendingPathComponent("copy.dmg")
            await state.save(to: image, options: .init(format: .dmg))?.value
            #expect(state.saveError?.contains("can't hold two files named “README.txt”") == true, "\(state.saveError ?? "saved")")
            #expect(!FileManager.default.fileExists(atPath: image.path))
        }

        /// A tar of `Readme.txt`, "first", and `README.txt`, "second".
        private func casedTar(in dir: URL) throws -> URL {
            for (folder, name, text) in [("one", "Readme.txt", "first"), ("two", "README.txt", "second")] {
                let source = dir.appendingPathComponent(folder)
                try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
                try text.write(to: source.appendingPathComponent(name), atomically: true, encoding: .utf8)
            }
            let tar = dir.appendingPathComponent("cased.tar")
            try run("/usr/bin/tar", ["--no-mac-metadata", "-cf", tar.path, "-s", ",^one/,,", "-s", ",^two/,,",
                                     "-C", dir.path, "one/Readme.txt", "two/README.txt"])
            return tar
        }

        /// A file the engine did not extract fails the save: written without
        /// it, the copy would silently lack it. Only a `._` sidecar has none of
        /// its own, folded by the engine into the file it belongs to.
        @Test func aFileNotExtractedFailsTheSave() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let onDisk = dir.appendingPathComponent("a.txt")
            try "a\n".write(to: onDisk, atomically: true, encoding: .utf8)
            func file(_ path: String, _ index: UInt32) -> ArchiveItem {
                ArchiveItem(index: index, name: (path as NSString).lastPathComponent, virtualPath: path, type: .file)
            }
            let delivered = file("a.txt", 0), sidecar = file("._a.txt", 1), lost = file("b.txt", 2)
            let extracted = ArchiveExtractionResult(urlsByItemID: [delivered.id: onDisk])

            let kept = try ArchiveSaver.additions(of: [delivered, sidecar], moved: [:], extracted: extracted)
            #expect(kept.compactMap(\.addedPath) == ["a.txt"])
            #expect(throws: ArchiveError.self) {
                try ArchiveSaver.additions(of: [delivered, lost], moved: [:], extracted: extracted)
            }
        }

        /// An encrypted zip is not saved as a tarball, which has no password:
        /// it would come out for anybody to read. Nothing is written.
        @Test func anEncryptedZipIsNotWrittenInPlain() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let zip = dir.appendingPathComponent("locked.zip")
            try SevenZipArchive.writeArchive(
                destination: zip, items: [.addData(archivePath: "a.txt", data: Data("a".utf8))],
                options: .init(format: .zip, password: "secret"))
            let state = try await window(on: zip, password: "secret")
            let tarball = dir.appendingPathComponent("open.tar.gz")
            await state.save(to: tarball, options: .init(format: .tarGz))?.value
            #expect(state.saveError?.contains("password") == true, "\(state.saveError ?? "saved")")
            #expect(!FileManager.default.fileExists(atPath: tarball.path))
        }
    }

    // MARK: - Room on the disk

    @MainActor struct FreeSpaceTests {

        @Test func aNeedThatFitsIsNoShortfall() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            #expect(FreeSpace.shortfall([.init(bytes: 1024, at: dir)]) == nil)
            #expect(FreeSpace.shortfall([]) == nil)
        }

        /// More than any disk has: what is needed, what is free, and where.
        @Test func aNeedThatDoesNotFitSaysHowMuchAndWhere() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let short = try #require(FreeSpace.shortfall([.init(bytes: Int64.max / 4, at: dir.appendingPathComponent("not-yet"))]))
            #expect(!short.needed.isEmpty && !short.free.isEmpty && !short.volume.isEmpty)
            // what two needs on one disk add up to
            let half = Int64.max / 8
            #expect(FreeSpace.shortfall([.init(bytes: half, at: dir), .init(bytes: half, at: dir)]) != nil)
        }

        /// A save counts what it writes once, beside the target: in place, the
        /// new archive is written there and swapped in, and nothing big goes to
        /// the temporary folder. Counted there too, adding a file to an archive
        /// of 60 GB on a startup disk with 100 GB free was refused. A Save into
        /// another file counts the copy of the source it updates there as well.
        @Test(arguments: [("zip", false), ("tar", false), ("zip", true)])
        func aSaveCountsWhatItWritesOnceBesideTheTarget(_ ending: String, intoAnother: Bool) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let scratch = dir.appendingPathComponent("scratch")
            let archive = dir.appendingPathComponent("archive.\(ending)")
            try noise(bytes: 1 << 20).write(to: archive)
            let addedFile = dir.appendingPathComponent("added.bin")
            try noise(bytes: 1000).write(to: addedFile)
            let target = intoAnother ? dir.appendingPathComponent("other/archive.\(ending)") : archive
            let format: CompressionOptions.Format = ending == "zip" ? .zip : .tar
            let saver = ArchiveSaver(
                source: archive, splitArchiveName: nil, sourceAsOpened: nil, target: target,
                items: [.addFile(archivePath: "added.bin", diskPath: addedFile, modificationDate: nil, posixPermissions: nil)],
                options: .init(format: format), isSaveAs: false, sourcePassword: nil,
                passwordResolver: { _ in nil }, folderAccessProvider: nil, onProgress: { _, _, _ in },
                opened: .init(engine: format == .zip ? Archive7ZipEngine() : ArchiveLibarchiveEngine(),
                              engineType: format == .zip ? .`7zip` : .libarchive,
                              listed: archive, format: format, unpackedSize: 1 << 20))

            let needs = await saver.spaceNeeded(scratch: scratch)
            func bytes(at folder: URL) -> Int64 { needs.filter { $0.at == folder }.reduce(0) { $0 + $1.bytes } }
            #expect(bytes(at: scratch) == 0)
            #expect(bytes(at: target) == (1 << 20) * (intoAnother ? 2 : 1) + 1000)
        }

        @Test func runningOutOfRoomIsToldApart() {
            #expect(FreeSpace.isOutOfSpace(POSIXError(.ENOSPC)))
            #expect(FreeSpace.isOutOfSpace(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)))
            #expect(!FreeSpace.isOutOfSpace(POSIXError(.EACCES)))
        }

        /// A disk other than the startup disk, such as an external drive or a disk
        /// image, has its room counted too: macOS gives 0 as the room for an
        /// important write there.
        @Test func aDiskImageHasRoom() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let image = dir.appendingPathComponent("roomy.dmg")
            try run("/usr/bin/hdiutil", ["create", "-quiet", "-size", "16m", "-fs", "HFS+", "-volname", "Roomy", image.path])
            let mount = dir.appendingPathComponent("Roomy")
            try run("/usr/bin/hdiutil", ["attach", "-quiet", "-nobrowse", "-mountpoint", mount.path, image.path])
            defer { _ = try? run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) }
            #expect(FreeSpace.shortfall([.init(bytes: 1 << 20, at: mount.appendingPathComponent("a.tar"))]) == nil)
        }

        /// A change to an archive on a disk without room for its new copy is
        /// refused before anything is written: the message says how much it
        /// needs and on which disk, and the archive stays as it was.
        @Test(arguments: [CompressionOptions.Format.tarGz, .tar, .zip])
        func aSaveWithoutRoomIsRefused(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let image = dir.appendingPathComponent("tiny.dmg")
            try run("/usr/bin/hdiutil", ["create", "-quiet", "-size", "6m", "-fs", "HFS+", "-volname", "Tiny", image.path])
            let mount = dir.appendingPathComponent("Tiny")
            try run("/usr/bin/hdiutil", ["attach", "-quiet", "-nobrowse", "-mountpoint", mount.path, image.path])
            defer { _ = try? run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) }

            let small = dir.appendingPathComponent("small.bin")
            try noise(bytes: 1 << 20).write(to: small)
            let archive = mount.appendingPathComponent("on-tiny.\(format.rawValue)")
            let writer = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            writer.defaults = isolatedDefaults()
            #expect(await writer.compress([small], to: archive) != nil, "\(writer.saveError ?? "")")
            let before = try Data(contentsOf: archive)

            let state = try await window(on: archive)
            let big = dir.appendingPathComponent("big.bin")
            try noise(bytes: 8 << 20).write(to: big)
            #expect(await state.add(urls: [big]).value)
            await state.save()?.value
            let message = try #require(state.saveError, "saved without room")
            #expect(message.contains("“Tiny”") && message.contains("free"), "\(message)")
            #expect(try Data(contentsOf: archive) == before)
        }

        /// A save that runs out of room while it writes says so, in every
        /// format MacPacker writes, and leaves the file it was to replace and
        /// nothing beside it. A new archive is not checked for room first: its
        /// size is known only once it is written.
        @Test(arguments: CompressionOptions.Format.allCases)
        func aSaveThatRunsOutOfRoomSaysSo(_ format: CompressionOptions.Format) async throws {
            _ = builtLrzip
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let image = dir.appendingPathComponent("tiny.dmg")
            try run("/usr/bin/hdiutil", ["create", "-quiet", "-size", "6m", "-fs", "HFS+", "-volname", "Tiny", image.path])
            let mount = dir.appendingPathComponent("Tiny")
            try run("/usr/bin/hdiutil", ["attach", "-quiet", "-nobrowse", "-mountpoint", mount.path, image.path])
            defer { _ = try? run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) }

            let big = dir.appendingPathComponent("big.bin")
            try noise(bytes: 8 << 20).write(to: big)
            let existing = mount.appendingPathComponent("existing.\(format.rawValue)")
            let before = Data("not to be lost\n".utf8)
            try before.write(to: existing)
            let saver = ArchiveSaver(
                source: nil, splitArchiveName: nil, sourceAsOpened: nil, target: existing,
                items: [.addFile(archivePath: "big.bin", diskPath: big, modificationDate: nil, posixPermissions: nil)],
                options: .init(format: format), isSaveAs: true, sourcePassword: nil,
                passwordResolver: { _ in nil }, folderAccessProvider: nil,
                onProgress: { _, _, _ in }, cancel: ExtractionCancelFlag())
            let error = await #expect(throws: (any Error).self) { _ = try await saver.save() }
            #expect(error?.localizedDescription
                    == "There isn't enough free space to save \(existing.lastPathComponent). Free up some space and try again.")
            #expect((try? Data(contentsOf: existing)) == before)
            let left = try FileManager.default.contentsOfDirectory(atPath: mount.path)
            #expect(left.filter { !$0.hasPrefix(".") || $0.hasPrefix(".existing") } == [existing.lastPathComponent])
        }
    }
}
