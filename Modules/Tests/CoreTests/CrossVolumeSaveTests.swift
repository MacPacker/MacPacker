//
//  CrossVolumeSaveTests.swift
//  Modules
//
//  These tests check that MacPacker can save an edited archive that is on a
//  different drive than the temporary folder, such as an external drive (#486).
//  They also check how ArchiveSaver and SafeFileReplacer share the work: the
//  engine writes a complete archive to a work file, and Core swaps it in.
//

import Testing
import Foundation
import Swift7zip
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

    /// The names in the top folder of the volume, without the hidden files that
    /// macOS keeps there. Hidden files that a save leaves behind still count.
    func visibleNames() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: mountPoint.path)
            .filter { !$0.hasPrefix(".") || $0.hasPrefix(".test.zip") })
    }
}

private func volumeID(of url: URL) throws -> NSObject? {
    try url.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
}

/// A Save of `archive` into itself, as the window does it, with `writer` as
/// the engine.
private func saveInPlace(
    _ archive: URL, items: [ArchiveUpdateItem], writer: ArchiveWriting = SevenZipArchiveWriter()
) async throws {
    let saver = ArchiveSaver(
        source: archive,
        splitArchiveName: nil,
        sourceAsOpened: nil,
        target: archive,
        items: items,
        options: .init(format: .zip),
        isSaveAs: false,
        sourcePassword: nil,
        passwordResolver: { _ in nil },
        folderAccessProvider: nil,
        onProgress: { _, _, _ in },
        writer: writer
    )
    _ = try await saver.save()
}

/// A writing engine that only records what Core asks of it. It checks the
/// original while it "writes", and then writes `contents` to the work file, or
/// fails halfway if `fails` is set.
private final class FakeWriter: ArchiveWriting, @unchecked Sendable {
    let original: URL
    let originalContents: Data
    let contents: String
    let fails: Bool
    private(set) var destination: URL?
    private(set) var originalWasUntouched = false
    /// The drive of the work file's folder, read while the folder still exists.
    private(set) var destinationDrive: NSObject?

    init(original: URL, contents: String = "new", fails: Bool = false) throws {
        self.original = original
        self.originalContents = try Data(contentsOf: original)
        self.contents = contents
        self.fails = fails
    }

    struct Failure: Error {}

    func write(_ job: ArchiveWriteJob, to destination: URL) throws {
        self.destination = destination
        destinationDrive = try volumeID(of: destination.deletingLastPathComponent())
        originalWasUntouched = (try? Data(contentsOf: original)) == originalContents
        try contents.write(to: destination, atomically: false, encoding: .utf8)
        if fails { throw Failure() }
    }
}

extension AllCoreTests {
    @Suite struct CrossVolumeSaveTests {

        @Test func anArchiveOnAnotherDriveIsSavedInPlace() async throws {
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

            try await saveInPlace(archive, items: [
                .remove(sourceIndex: victim.index),
                .addFile(archivePath: "added.txt", diskPath: added),
            ])

            let listing = try run("/usr/bin/unzip", ["-Z1", archive.path])
            #expect(Set(listing.split(separator: "\n").map(String.init)) == ["keep.txt", "added.txt"])
            try run("/usr/bin/unzip", ["-t", archive.path])
            // Make sure the save left no temporary files next to the archive.
            #expect(try volume.visibleNames() == ["src", "test.zip", "added.txt"])
        }

        /// The engine gets a work file on the same drive as the archive, so
        /// that Core can swap it in with a rename. The engine never touches the
        /// original, and Core deletes the work folder afterwards.
        @Test func theEngineWritesToAWorkFileOnTheArchivesDrive() async throws {
            let volume = try ScratchVolume()
            defer { volume.detach() }
            let archive = volume.mountPoint.appendingPathComponent("test.zip")
            try "old".write(to: archive, atomically: true, encoding: .utf8)
            let writer = try FakeWriter(original: archive)

            try await saveInPlace(archive, items: [], writer: writer)

            let destination = try #require(writer.destination)
            #expect(destination.standardizedFileURL != archive.standardizedFileURL)
            #expect(writer.destinationDrive != nil)
            #expect(writer.destinationDrive == (try volumeID(of: archive)))
            #expect(writer.originalWasUntouched, "the engine saw a changed original")
            #expect(try String(contentsOf: archive, encoding: .utf8) == "new")
            #expect(!FileManager.default.fileExists(atPath: destination.deletingLastPathComponent().path),
                    "the work folder was left behind")
            #expect(try volume.visibleNames() == ["test.zip"])
        }

        /// The work file is on the archive's drive while the engine writes it.
        @Test func theWorkFolderIsOnTheArchivesDrive() throws {
            let volume = try ScratchVolume()
            defer { volume.detach() }
            let archive = volume.mountPoint.appendingPathComponent("test.zip")
            try "old".write(to: archive, atomically: true, encoding: .utf8)

            var workDrive: NSObject?
            try SafeFileReplacer.replace(archive) { workFile in
                try "new".write(to: workFile, atomically: false, encoding: .utf8)
                workDrive = try volumeID(of: workFile)
            }

            #expect(workDrive != nil)
            #expect(workDrive == (try volumeID(of: archive)))
            #expect(try String(contentsOf: archive, encoding: .utf8) == "new")
        }

        /// When the engine fails or is cancelled, the original stays as it was,
        /// and Core deletes the half-written work file with its folder.
        @Test func aFailedWriteLeavesTheOriginalAndNoWorkFile() async throws {
            let volume = try ScratchVolume()
            defer { volume.detach() }
            let archive = volume.mountPoint.appendingPathComponent("test.zip")
            try "old".write(to: archive, atomically: true, encoding: .utf8)
            let writer = try FakeWriter(original: archive, contents: "half", fails: true)

            await #expect(throws: FakeWriter.Failure.self) {
                try await saveInPlace(archive, items: [], writer: writer)
            }

            #expect(try String(contentsOf: archive, encoding: .utf8) == "old")
            let destination = try #require(writer.destination)
            #expect(!FileManager.default.fileExists(atPath: destination.deletingLastPathComponent().path),
                    "the work folder was left behind")
            #expect(try volume.visibleNames() == ["test.zip"])
        }

        /// Sometimes macOS gives the app no temporary folder on the archive's
        /// drive. Then the work file is in the system temp folder, which is on
        /// another drive. This test checks that the new file still replaces the
        /// original in that case.
        @Test func aFileFromAnotherDriveReplacesTheArchive() throws {
            let volume = try ScratchVolume()
            defer { volume.detach() }
            let archive = volume.mountPoint.appendingPathComponent("test.zip")
            try "old".write(to: archive, atomically: true, encoding: .utf8)
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let built = dir.appendingPathComponent("built.zip")
            try "new".write(to: built, atomically: true, encoding: .utf8)
            try #require(try volumeID(of: volume.mountPoint) != volumeID(of: dir))

            try SafeFileReplacer.swap(archive, with: built)

            #expect(try String(contentsOf: archive, encoding: .utf8) == "new")
            #expect(try volume.visibleNames() == ["test.zip"])
        }

        /// 7-Zip can't write over the archive it reads, so the engine refuses
        /// a destination that is the source itself.
        @Test func theEngineRefusesToWriteOverItsSource() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            try "one".write(to: dir.appendingPathComponent("one.txt"), atomically: true, encoding: .utf8)
            let archive = dir.appendingPathComponent("test.zip")
            try run("/usr/bin/zip", [archive.path, "one.txt"], cwd: dir)
            let before = try Data(contentsOf: archive)

            #expect(throws: SevenZipError.self) {
                try SevenZipArchive.writeArchive(
                    source: archive, destination: archive, items: [], options: .init(format: .zip))
            }
            #expect(try Data(contentsOf: archive) == before)
        }
    }
}
