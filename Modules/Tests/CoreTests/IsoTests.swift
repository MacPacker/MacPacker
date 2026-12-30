//
//  IsoTests.swift
//  Modules
//

import Foundation
import Swift7zip
import Testing
@testable import Core

extension AllCoreTests {

    /// Many ISO images hold their files twice: with Joliet names for Windows,
    /// and with Rock Ridge data, which knows permissions, and mostly names too.
    /// The Joliet names are the ones that count.
    final class IsoTests {

        /// The Rock Ridge data `hdiutil` writes has no names.
        private static let hdiutil = ["/usr/bin/hdiutil", "makehybrid", "-quiet", "-iso", "-joliet", "-o"]
        /// Other tools, `bsdtar` for one, write full names there.
        private static let bsdtar = ["/usr/bin/bsdtar", "--format", "iso9660", "-cf"]

        private static let names = [
            "run.sh", "Unterlagen/Größe 表示.txt", "Unterlagen/A rather long name, but not too long.txt"]

        private let fm = FileManager.default
        private let folder: URL
        private var image: URL { folder.appending(component: "image.iso") }

        init() throws {
            folder = fm.temporaryDirectory.appending(component: "IsoTests-\(UUID().uuidString)")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        deinit {
            try? fm.removeItem(at: folder)
        }

        /// Read without Joliet, `run.sh` is `RUN.SH`.
        @Test func anImageMadeByMacOSKeepsItsNames() async throws {
            let files = Dictionary(uniqueKeysWithValues: Self.names.map { ($0, $0) })
            try makeImage(of: files, with: Self.hdiutil)

            #expect(try await extract() == files.mapValues { Data($0.utf8) })
            #expect(fm.isExecutableFile(atPath: folder.appending(path: "destination/run.sh").path))
        }

        /// Rock Ridge stores a name this long in two parts, and the first ones
        /// are the same: read alone, they make one folder of the two.
        @Test func foldersWhoseLongNamesDifferOnlyAtTheEndStayApart() async throws {
            let start = String(repeating: "a", count: 200)
            try makeImage(of: ["\(start)1/file.txt": "one", "\(start)2/file.txt": "two"], with: Self.bsdtar)

            let extracted = try await extract()
            #expect(extracted.count == 2)
            #expect(Set(extracted.values) == [Data("one".utf8), Data("two".utf8)])
        }

        /// Rock Ridge stores a folder this deep elsewhere in the image.
        @Test func aDeeplyNestedFileStaysInItsFolder() async throws {
            let path = "1/2/3/4/5/6/7/8/9/10/file.txt"
            try makeImage(of: [path: "deep"], with: Self.bsdtar)

            #expect(try await extract() == [path: Data("deep".utf8)])
        }

        /// A boot image can span the folders of the image it is in. It comes out
        /// as it is stored, whichever names the files have.
        @Test func aBootImageKeepsItsContents() async throws {
            try makeImage(
                of: ["boot.img": String(repeating: "boot", count: 512), "run.sh": "run"],
                with: Array(Self.hdiutil.dropLast()) + [
                    "-eltorito-boot", "source/boot.img", "-no-emul-boot", "-o"])

            var bytes = try Data(contentsOf: image)
            let record = try #require(bytes.range(of: Data("EL TORITO SPECIFICATION".utf8))).lowerBound - 7
            let entry = Int(Self.littleEndian(bytes, at: record + 71)) * 2048 + 32
            // One sector, which stands for all up to the image's end, from sector 16 on.
            bytes.replaceSubrange(entry + 6 ..< entry + 12, with: [1, 0, 16, 0, 0, 0])
            try bytes.write(to: image)

            let archive = try SevenZipArchive(url: image)
            let entries = try archive.entries
            #expect(entries.contains { $0.path == "run.sh" })
            // By itself: extracting everything leaves it out, as 7-Zip does.
            let boot = try #require(entries.first { $0.path.hasPrefix("[BOOT]/") })
            let extracted = try archive.extract(index: boot.index, to: folder)
            let file = try #require(extracted[boot.index])
            #expect(try Data(contentsOf: file) == bytes[(16 * 2048)...])
        }

        /// Without the Joliet names, one file would replace the other: better no
        /// files than one of the two.
        @Test func anImageWithDamagedJolietNamesDoesNotOpen() async throws {
            let start = String(repeating: "a", count: 200)
            // Strict keeps the files writable, so that one could replace the other.
            try makeImage(
                of: ["\(start)1/file.txt": "one", "\(start.uppercased())2/file.txt": "two"],
                with: Array(Self.bsdtar.dropLast()) + ["--options", "rockridge=strict", "-cf"])
            try damage(tree: 2)

            await #expect(throws: (any Error).self) { try await self.extract() }
            #expect(try extractedFiles().isEmpty)
        }

        /// An archive in an image that is damaged is not the image.
        @Test func anArchiveInADamagedImageDoesNotOpenInItsPlace() async throws {
            let inner = folder.appending(path: "source/inner.7z")
            try makeImage(of: ["inner.txt": "inner"], at: inner, with: ["/usr/bin/bsdtar", "--format", "7zip", "-cf"])
            try fm.removeItem(at: folder.appending(path: "source/inner.txt"))
            #expect(try SevenZipArchive(url: inner).entries.contains { $0.path.hasSuffix("inner.txt") })
            try makeImage(of: ["run.sh": "run"], with: Self.hdiutil)
            #expect(try SevenZipArchive(url: image).entries.contains { $0.path == "inner.7z" })
            try damage(tree: 2)

            #expect(throws: (any Error).self) { try SevenZipArchive(url: self.image) }
        }

        /// The other names don't matter then.
        @Test func anImageWithOnlyItsJolietNamesIntactOpens() async throws {
            try makeImage(of: ["run.sh": "run", "Unterlagen/Größe.txt": "size"], with: Self.bsdtar)
            try damage(tree: 1)

            #expect(try await extract() == ["run.sh": Data("run".utf8), "Unterlagen/Größe.txt": Data("size".utf8)])
        }

        @Test func anImageWithFilesOnlyInJolietShowsThem() async throws {
            try makeImage(
                of: ["run.sh": "run", "Unterlagen/Größe.txt": "size"],
                with: Array(Self.hdiutil.dropLast()) + ["-only-joliet", "source/*", "-o"])

            #expect(try await extract() == ["run.sh": Data("run".utf8), "Unterlagen/Größe.txt": Data("size".utf8)])
        }

        /// Some tools can leave out single files, or get them wrong, next to full
        /// Rock Ridge names.
        @Test func filesAreReadAsJolietHasThem() async throws {
            try makeImage(of: ["empty.txt": "", "first.txt": "first", "last.txt": "last"], with: Self.bsdtar)

            var bytes = try Data(contentsOf: image)
            // One byte instead of five, in both byte orders.
            let first = try #require(bytes.range(of: Data("FIRST.TXT".utf8))).lowerBound - 33
            bytes.replaceSubrange(first + 10 ..< first + 18, with: [1, 0, 0, 0, 0, 0, 0, 1])
            // Without its record, the last one in the first tree.
            let last = try #require(bytes.range(of: Data("LAST.TXT".utf8))).lowerBound - 33
            let length = Int(bytes[last])
            bytes.replaceSubrange(last ..< last + length, with: Data(count: length))
            try bytes.write(to: image)

            #expect(try await extract() == [
                "empty.txt": Data(), "first.txt": Data("first".utf8), "last.txt": Data("last".utf8)])
        }

        /// Makes the image with `tool`, of `files`: contents by path.
        private func makeImage(of files: [String: String], at url: URL? = nil, with tool: [String]) throws {
            let source = folder.appending(component: "source")
            for (path, contents) in files {
                let file = source.appending(path: path)
                try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(contents.utf8).write(to: file)
                if path == "run.sh" {
                    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
                }
            }

            let isBsdtar = tool[0] == Self.bsdtar[0]
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool[0])
            process.arguments = tool.dropFirst() + [(url ?? image).path] + (isBsdtar ? ["-C", "source", "."] : ["source"])
            process.currentDirectoryURL = folder
            process.environment = ["LC_ALL": "en_US.UTF-8"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
        }

        /// Makes the top folder of one of the image's trees unreadable: 1 is the
        /// first, 2 the one with Joliet names.
        private func damage(tree: UInt8) throws {
            var bytes = try Data(contentsOf: image)
            let descriptor = try #require(bytes.range(of: Data([tree] + "CD001".utf8))).lowerBound
            // Its first two records, the folder itself and its parent, stay.
            var record = Int(Self.littleEndian(bytes, at: descriptor + 158)) * 2048
            for _ in 0..<2 { record += Int(bytes[record]) }
            bytes[record] = 1
            try bytes.write(to: image)
        }

        /// Extracts the image: the contents of its files by path, spelled as in
        /// the image, as the disk doesn't mind upper case.
        private func extract() async throws -> [String: Data] {
            let destination = folder.appending(component: "destination")
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            let extractor = ArchiveExtractor(archiveEngineSelector: ArchiveEngineSelector7zip(), passwordResolver: { _ in nil })
            try await extractor.extractAll(image, archiveTypeId: "iso", to: destination)
            return try extractedFiles()
        }

        private func extractedFiles() throws -> [String: Data] {
            let destination = folder.appending(component: "destination")
            var files: [String: Data] = [:]
            for path in try fm.subpathsOfDirectory(atPath: destination.path) {
                let file = destination.appending(path: path)
                if try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                    files[path.precomposedStringWithCanonicalMapping] = try Data(contentsOf: file)
                }
            }
            return files
        }

        private static func littleEndian(_ bytes: Data, at offset: Int) -> UInt32 {
            (0..<4).reduce(0) { $0 | UInt32(bytes[offset + $1]) << (8 * UInt32($1)) }
        }
    }
}
