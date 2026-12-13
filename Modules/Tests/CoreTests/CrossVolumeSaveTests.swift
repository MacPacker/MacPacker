//
//  CrossVolumeSaveTests.swift
//  Modules
//
//  These tests check that MacPacker can save an edited archive that is on a
//  different drive than the temporary folder, such as an external drive (#486).
//

import Testing
import Foundation
@testable import Swift7zip
@testable import Core

/// A small disk image that one test creates and attaches. It gives the test a
/// second drive, separate from the drive that holds the temporary folder.
private struct ScratchVolume {
    let image: URL
    let mountPoint: URL

    init() throws {
        let dir = try makeTempDir()
        image = dir.appendingPathComponent("volume.dmg")
        mountPoint = dir.appendingPathComponent("mount")
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        try run("/usr/bin/hdiutil", ["create", "-size", "16m", "-fs", "HFS+", "-volname", "MPCrossVolume", image.path])
        try run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-mountpoint", mountPoint.path, image.path])
    }

    func detach() {
        _ = try? run("/usr/bin/hdiutil", ["detach", "-force", mountPoint.path])
        try? FileManager.default.removeItem(at: image.deletingLastPathComponent())
    }
}

private func volumeID(of url: URL) throws -> NSObject? {
    try url.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
}

extension AllCoreTests {
    @Suite struct CrossVolumeSaveTests {

        @Test func anArchiveOnAnotherVolumeIsSavedInPlace() throws {
            let volume = try ScratchVolume()
            defer { volume.detach() }
            // Make sure the test has the setup from the report: the archive and
            // the temporary folder are on different drives.
            try #require(try volumeID(of: volume.mountPoint) != volumeID(of: FileManager.default.temporaryDirectory))

            let src = volume.mountPoint.appendingPathComponent("src")
            try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
            try "keep".write(to: src.appendingPathComponent("keep.txt"), atomically: true, encoding: .utf8)
            try "drop".write(to: src.appendingPathComponent("drop.txt"), atomically: true, encoding: .utf8)
            let archive = volume.mountPoint.appendingPathComponent("test.zip")
            try run("/usr/bin/zip", ["-r", archive.path, "keep.txt", "drop.txt"], cwd: src)

            let added = volume.mountPoint.appendingPathComponent("added.txt")
            try "added".write(to: added, atomically: true, encoding: .utf8)
            let victim = try #require(try SevenZipArchive(url: archive).entries.first { $0.path == "drop.txt" })

            try SevenZipArchive.writeArchive(
                source: archive,
                destination: archive,
                items: [
                    .remove(sourceIndex: victim.index),
                    .addFile(archivePath: "added.txt", diskPath: added),
                ],
                options: .init(format: .zip)
            )

            let listing = try run("/usr/bin/unzip", ["-Z1", archive.path])
            let names = Set(listing.split(separator: "\n").map(String.init))
            #expect(names == ["keep.txt", "added.txt"])
            try run("/usr/bin/unzip", ["-t", archive.path])
            // Make sure the save left no temporary files next to the archive.
            let left = try FileManager.default.contentsOfDirectory(atPath: volume.mountPoint.path)
                .filter { !$0.hasPrefix(".") || $0.hasPrefix(".test.zip") }
            #expect(Set(left) == ["src", "test.zip", "added.txt"])
        }

        /// Sometimes macOS gives the app no temporary folder on the archive's
        /// drive. Then the app builds the new archive in its own temporary folder,
        /// which is on another drive. This test checks that the new file still
        /// replaces the original in that case.
        @Test func aFileFromAnotherVolumeReplacesTheArchive() throws {
            let volume = try ScratchVolume()
            defer { volume.detach() }
            let archive = volume.mountPoint.appendingPathComponent("test.zip")
            try "old".write(to: archive, atomically: true, encoding: .utf8)
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let built = dir.appendingPathComponent("built.zip")
            try "new".write(to: built, atomically: true, encoding: .utf8)
            try #require(try volumeID(of: volume.mountPoint) != volumeID(of: dir))

            try SevenZipArchive.replaceItem(at: archive, withItemAt: built)

            #expect(try String(contentsOf: archive, encoding: .utf8) == "new")
            let left = try FileManager.default.contentsOfDirectory(atPath: volume.mountPoint.path)
                .filter { !$0.hasPrefix(".") || $0.hasPrefix(".test.zip") }
            #expect(left == ["test.zip"])
        }
    }
}
