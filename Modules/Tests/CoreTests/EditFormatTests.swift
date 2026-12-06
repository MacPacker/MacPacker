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

/// Extracts `archive` with a tool of its format that is not MacPacker's:
/// macOS's tar for a tar, any tarball but zstd and brotli, and an iso;
/// 7-Zip's command line for a wim and for what macOS's tar can't read.
private func extractWithAnotherTool(_ archive: URL, to out: URL) throws {
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    switch CompressionOptions.Format(fileName: archive.lastPathComponent) {
    case .wim?:
        try sevenZip(sevenZipTool(), ["x", "-y", "-o\(out.path)", archive.path])
    case .tarZst?, .tarBr?, .tarLrz?:
        // 7-Zip reads zstd; macOS's Compression framework reads brotli; lrzip's
        // own program, as there is no other, lrzip
        let tar = out.deletingLastPathComponent().appendingPathComponent("unpacked-\(UUID().uuidString).tar")
        if archive.pathExtension == "lrz" {
            try lrzip(["-d", "-f", "-o", tar.path, archive.path])
        } else if archive.pathExtension == "zst" {
            let folder = out.deletingLastPathComponent().appendingPathComponent("zst-\(UUID().uuidString)")
            try sevenZip(sevenZipTool(), ["e", "-y", "-o\(folder.path)", archive.path])
            let inner = try #require(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
            try FileManager.default.moveItem(at: inner, to: tar)
        } else {
            try appleDecode(brotli: archive, to: tar)
        }
        try run("/usr/bin/tar", ["-x", "-C", out.path, "-f", tar.path])
    default:
        try run("/usr/bin/tar", ["-x", "-C", out.path, "-f", archive.path])
    }
}

/// `file`, a brotli stream, decoded by Apple's Compression framework.
private func appleDecode(brotli file: URL, to out: URL) throws {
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
            #expect(await writer.compress([try makeProject(in: dir)], to: archive), "\(writer.saveError ?? "")")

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
    }
}
