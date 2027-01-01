//
//  EditFormatTests.swift
//  Modules
//
//  Every format MacPacker writes, it also changes: a tar and each tarball, an
//  iso and a wim open editable, take files in and let them go, and are saved
//  again. Each result is read back by a tool that shares no code with the
//  writer — macOS's tar, 7-Zip's command line, macOS mounting an iso.
//

import Testing
import Foundation
import Swift7zip
import Compression
@testable import Core

extension CompressionOptions.Format {
    /// The formats a window changes besides zip and 7z: all MacPacker writes
    /// but a dmg.
    static let editedOthers: [Self] = others.filter { $0 != .dmg }
}

/// `project`: a text file, a script that can be run, a link to the text, an
/// empty folder, a name outside ASCII, and a file a level down.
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

/// A window on `archive`, its engines the ones MacPacker starts with.
@MainActor
private func opened(_ archive: URL) async throws -> ArchiveState {
    let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
    state.defaults = isolatedDefaults()
    state.open(url: archive)
    try await state.openTask?.value
    #expect(state.error == nil, "\(archive.lastPathComponent): \(state.error ?? "")")
    return state
}

/// The entry called `name` in the folder the window shows.
@MainActor
private func item(_ name: String, in state: ArchiveState) throws -> ArchiveItem {
    try #require(state.childItems?.first { $0.name == name }, "no \(name) in \(state.childItems?.map(\.name) ?? [])")
}

/// The tar inside a tarball macOS's tar isn't trusted with, decoded by a tool
/// that is not MacPacker's: 7-Zip a zstd stream, macOS's Compression framework
/// a brotli one, lrzip's own program, as there is no other, an lrzip one, the
/// decoder written from snappy's specifications a snappy one. Nil for any other
/// tarball, which macOS's tar reads itself.
private func decodedTar(_ archive: URL) throws -> URL? {
    let scratch = archive.deletingLastPathComponent()
    let tar = scratch.appendingPathComponent("unpacked-\(UUID().uuidString).tar")
    switch CompressionOptions.Format(fileName: archive.lastPathComponent) {
    case .tarLrz?:
        try lrzip(["-d", "-f", "-o", tar.path, archive.path])
    case .tarZst?:
        let folder = scratch.appendingPathComponent("zst-\(UUID().uuidString)")
        try sevenZip(sevenZipTool(), ["e", "-y", "-o\(folder.path)", archive.path])
        let inner = try #require(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        try FileManager.default.moveItem(at: inner, to: tar)
    case .tarBr?:
        try appleDecode(brotli: archive, to: tar)
    case .tarSz?:
        try referenceSnappyDecode(Data(contentsOf: archive)).write(to: tar)
    default:
        return nil
    }
    return tar
}

/// An iso mounted by macOS, which reads it with code of its own, and copied
/// out with its modes and links.
private func copyMounted(iso: URL, to out: URL) throws {
    let mount = iso.deletingLastPathComponent().appendingPathComponent("mounted-\(UUID().uuidString)")
    try run("/usr/bin/hdiutil", ["attach", "-quiet", "-readonly", "-nobrowse", "-mountpoint", mount.path, iso.path])
    defer { _ = try? run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) }
    try run("/usr/bin/ditto", [mount.path, out.path])
}

/// Extracts `archive` with a tool of its format that is not MacPacker's:
/// macOS's tar for a tar and a tarball, 7-Zip's command line for a wim, and
/// macOS mounting an iso.
func extractWithAnotherTool(_ archive: URL, to out: URL) throws {
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    switch CompressionOptions.Format(fileName: archive.lastPathComponent) {
    case .wim?:
        try sevenZip(sevenZipTool(), ["x", "-y", "-o\(out.path)", archive.path])
    case .iso?:
        try copyMounted(iso: archive, to: out)
    default:
        try run("/usr/bin/tar", ["-x", "-C", out.path, "-f", (try decodedTar(archive) ?? archive).path])
    }
}

/// Every path a tool that is not MacPacker's lists in `archive`, as the window
/// shows them: no `./` in front, no `/` at the end. 7-Zip's command line lists
/// a wim and an iso, macOS's tar the rest.
func listWithAnotherTool(_ archive: URL) throws -> [String] {
    let listed: [String]
    switch CompressionOptions.Format(fileName: archive.lastPathComponent) {
    case .wim?, .iso?:
        listed = try sevenZip(sevenZipTool(), ["l", "-ba", "-slt", archive.path])
            .split(separator: "\n").filter { $0.hasPrefix("Path = ") }.map { String($0.dropFirst(7)) }
    default:
        listed = try run("/usr/bin/tar", ["-t", "-f", (try decodedTar(archive) ?? archive).path])
            .split(separator: "\n").map(String.init)
    }
    return listed.map(Libarchive.listedPath).filter { !$0.isEmpty }.sorted()
}

/// `path` in the test archives.
private func testArchive(_ path: String) -> URL {
    let parts = path.split(separator: "/", maxSplits: 1)
    return Bundle.module.url(forResource: String(parts[0]), withExtension: nil, subdirectory: "TestArchives")!
        .appendingPathComponent(String(parts[1]))
}

/// `file`, a brotli stream, decoded by Apple's Compression framework.
func appleDecode(brotli file: URL, to out: URL) throws {
    let filter = try OutputFilter(.decompress, using: .brotli) { data in
        if let data { try FileHandle(forWritingTo: out).withEnd { try $0.write(contentsOf: data) } }
    }
    FileManager.default.createFile(atPath: out.path, contents: nil)
    let data = try Data(contentsOf: file)
    var offset = 0
    while offset < data.count {
        let end = min(offset + 65_536, data.count)
        try filter.write(data[offset..<end])
        offset = end
    }
    try filter.finalize()
}

private extension FileHandle {
    func withEnd(_ body: (FileHandle) throws -> Void) throws {
        defer { try? close() }
        try seekToEnd()
        try body(self)
    }
}

extension AllCoreTests {

    @MainActor struct EditFormatTests {

        /// What MacPacker wrote opens editable, loses a file, gains one in a
        /// folder, and is saved over itself: another tool finds exactly that,
        /// the rest as it was — contents, mode, link.
        @Test(arguments: CompressionOptions.Format.editedOthers)
        func whatItWritesItChanges(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let archive = dir.appendingPathComponent("project.\(format.rawValue)")
            let writer = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            writer.defaults = isolatedDefaults()
            #expect(await writer.compress([try makeProject(in: dir)], to: archive) != nil, "\(writer.saveError ?? "")")

            let state = try await opened(archive)
            #expect(state.canBeEdited, "\(format.rawValue) opens read-only")
            let project = try item("project", in: state)
            try await state.openAsync(item: project)
            state.remove(items: [try item("readme.txt", in: state)])
            let added = dir.appendingPathComponent("added.txt")
            try "added\n".write(to: added, atomically: true, encoding: .utf8)
            #expect(await state.add(urls: [added], into: project).value)
            await state.save()?.value
            #expect(state.saveError == nil, "\(state.saveError ?? "")")

            let out = dir.appendingPathComponent("out")
            try extractWithAnotherTool(archive, to: out)
            let root = out.appendingPathComponent("project")
            let fm = FileManager.default
            #expect(!fm.fileExists(atPath: root.appendingPathComponent("readme.txt").path), "the removed file is back")
            #expect(try String(contentsOf: root.appendingPathComponent("added.txt"), encoding: .utf8) == "added\n")
            #expect(try String(contentsOf: root.appendingPathComponent("sub/deep.txt"), encoding: .utf8) == "deep\n")
            #expect(try String(contentsOf: root.appendingPathComponent("Grüße.txt"), encoding: .utf8) == "grüße\n")
            if format != .wim {
                let mode = try fm.attributesOfItem(atPath: root.appendingPathComponent("run.sh").path)[.posixPermissions] as? Int
                #expect(mode == 0o755)
                #expect(try fm.destinationOfSymbolicLink(atPath: root.appendingPathComponent("link.txt").path) == "readme.txt")
            }

            // and the window, read again from the file it wrote
            let again = try await opened(archive)
            try await again.openAsync(item: try item("project", in: again))
            #expect(again.childItems?.map(\.name).sorted() == ["Grüße.txt", "added.txt", "empty", "link.txt", "run.sh", "sub"])
        }

        /// A file added under the name of one the archive holds takes its place:
        /// another tool lists the same paths, each once, and reads the new
        /// content.
        @Test(arguments: CompressionOptions.Format.editedOthers)
        func aFileAddedUnderItsNameReplacesIt(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let archive = dir.appendingPathComponent("project.\(format.rawValue)")
            let writer = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            writer.defaults = isolatedDefaults()
            #expect(await writer.compress([try makeProject(in: dir)], to: archive) != nil, "\(writer.saveError ?? "")")
            let before = try listWithAnotherTool(archive)

            let state = try await opened(archive)
            let project = try item("project", in: state)
            try await state.openAsync(item: project)
            let newer = dir.appendingPathComponent("newer")
            try FileManager.default.createDirectory(at: newer, withIntermediateDirectories: true)
            let replacement = newer.appendingPathComponent("readme.txt")
            try "replaced\n".write(to: replacement, atomically: true, encoding: .utf8)
            #expect(await state.add(urls: [replacement], into: project).value)
            await state.save()?.value
            #expect(state.saveError == nil, "\(state.saveError ?? "")")

            #expect(try listWithAnotherTool(archive) == before)
            let out = dir.appendingPathComponent("out")
            try extractWithAnotherTool(archive, to: out)
            #expect(try String(contentsOf: out.appendingPathComponent("project/readme.txt"), encoding: .utf8) == "replaced\n")
            #expect(try String(contentsOf: out.appendingPathComponent("project/sub/deep.txt"), encoding: .utf8) == "deep\n")
        }

        /// What other tools wrote — tars in each of the five header formats,
        /// isos plain, Joliet and Rock Ridge, wims of every compression, and
        /// the default fixtures — opens listing what another tool lists, and
        /// takes a change: that tool finds it, and every other file as it was.
        @Test(.enabled(if: testArchivesAvailable), arguments: [
            "tar/format_gnu.tar", "tar/format_oldgnu.tar", "tar/format_posix.tar", "tar/format_ustar.tar",
            "tar/format_v7.tar", "defaultArchives/defaultArchive.tar",
            "iso/joliet.iso", "iso/level1_plain.iso", "iso/rockridge.iso", "iso/rockridge_joliet.iso",
            "defaultArchives/defaultArchive.iso",
            "wim/compress_none.wim", "wim/compress_xpress.wim", "wim/compress_lzx.wim", "wim/compress_lzms.wim",
            "defaultArchives/defaultArchive.wim",
        ])
        func whatAnotherToolWroteIsChanged(_ path: String) async throws {
            let removed = "hello world.txt"
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let archive = dir.appendingPathComponent(URL(fileURLWithPath: path).lastPathComponent)
            try FileManager.default.copyItem(at: testArchive(path), to: archive)
            let before = try listWithAnotherTool(archive)
            let original = dir.appendingPathComponent("original")
            try extractWithAnotherTool(archive, to: original)

            let state = try await opened(archive)
            #expect(state.canBeEdited)
            #expect(state.entries.values.compactMap(\.virtualPath).filter { !$0.isEmpty }.sorted() == before)
            state.remove(items: [try item(removed, in: state)])
            let added = dir.appendingPathComponent("added.txt")
            try "added\n".write(to: added, atomically: true, encoding: .utf8)
            #expect(await state.add(urls: [added]).value)
            await state.save()?.value
            #expect(state.saveError == nil, "\(state.saveError ?? "")")

            #expect(try listWithAnotherTool(archive) == (before.filter { $0 != removed } + ["added.txt"]).sorted())
            let out = dir.appendingPathComponent("out")
            try extractWithAnotherTool(archive, to: out)
            #expect(try String(contentsOf: out.appendingPathComponent("added.txt"), encoding: .utf8) == "added\n")
            let fm = FileManager.default
            for kept in before where kept != removed {
                var isFolder: ObjCBool = false
                guard fm.fileExists(atPath: original.appendingPathComponent(kept).path, isDirectory: &isFolder),
                      !isFolder.boolValue else { continue }
                #expect(fm.contentsEqual(atPath: original.appendingPathComponent(kept).path,
                                         andPath: out.appendingPathComponent(kept).path), "\(kept) changed")
            }
        }
    }
}
