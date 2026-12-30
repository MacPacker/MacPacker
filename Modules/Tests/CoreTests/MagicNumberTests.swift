//
//  MagicNumberTests.swift
//  Modules
//
//  Created by Stephan Arenswald on 11.03.26.
//

import Foundation
import Testing
@testable import Core

extension AllCoreTests {
    @Suite(.enabled(if: testArchivesAvailable))
    @MainActor struct MagicNumberTests {
        
        @Test("Test magic numbers", arguments: [
            ("7z", "7zip"),
            ("arj", "arj"),
            ("ar", "ar"),
            ("cab", "cab"),
            ("cpio", "cpio"),
            ("lzh", "lha"),
            ("rar", "rar"),
            ("tar", "tar"),
            ("xar", "pkg"), // additional `[TOC].xml`
            ("zip", "zip"),
            // compression: the stream, not the tar inside it
            ("tar.zst", "zstd"),
            // installers
            ("rpm", "rpm"),
            // disk images
            ("dmg", "dmg"),
            ("iso", "iso"),
            ("qcow2", "qcow2"),
            ("vdi", "vdi"),
            ("vhd", "vhd"),
            ("vhdx", "vhdx"),
            ("vmdk", "vmdk")
        ])
        func magicNumber(arg: (String, String)) async throws {
            let ext = arg.0
            let id = arg.1
            let detector = ArchiveTypeDetector(catalog: ArchiveTypeCatalog())
            let folderURL = Bundle.module.url(forResource: "defaultArchives", withExtension: nil, subdirectory: "TestArchives")!

            let url = folderURL.appendingPathComponent("defaultArchive.\(ext)")

            let result = detector.detectByMagicNumber(for: url)

            #expect(result?.type.id == id)
        }

        // MARK: - ZIP by content (#503)

        private func writeTemp(_ bytes: [UInt8], named name: String) -> URL {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            FileManager.default.createFile(atPath: url.path, contents: Data(bytes))
            return url
        }

        /// An empty ZIP is its end record alone, so it starts with `50 4B 05 06`
        /// instead of `50 4B 03 04`. Where the name doesn't tell the type either,
        /// opening it failed with "is not a recognised archive type" (#503).
        @Test(arguments: ["empty", "empty.bin"])
        func anEmptyZipOpensByItsContent(name: String) async throws {
            let zips = Bundle.module.url(forResource: "zip", withExtension: nil, subdirectory: "TestArchives")!
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let url = dir.appendingPathComponent(name)
            try FileManager.default.copyItem(at: zips.appendingPathComponent("empty.zip"), to: url)

            let loader = ArchiveLoader(
                archiveTypeDetector: ArchiveTypeDetector(catalog: ArchiveTypeCatalog()),
                archiveEngineSelector: ArchiveEngineSelector7zip(),
                passwordResolver: { _ in nil }
            )
            let result = try await loader.loadEntries(url: url)

            #expect(result.type.id == "zip")
            #expect(result.entries.isEmpty)
            #expect(result.firstVolumeURL == nil, "taken for the last volume of a spanned ZIP")
        }

        /// No ZIP record has either signature. The catalog listed both, so a file
        /// that starts with one was taken for a ZIP (#503).
        @Test(arguments: [[0x50, 0x4B, 0x03, 0x06], [0x50, 0x4B, 0x03, 0x08]] as [[UInt8]])
        func invalidZipSignaturesAreNotRecognized(signature: [UInt8]) {
            let url = writeTemp(signature + [UInt8](repeating: 0x00, count: 28), named: "\(UUID().uuidString).bin")
            defer { try? FileManager.default.removeItem(at: url) }

            #expect(ArchiveTypeDetector(catalog: ArchiveTypeCatalog()).detect(for: url) == nil)
        }

        /// The last volume of a spanned ZIP can be its end record alone, which
        /// starts like an empty ZIP. Only its disk number tells them apart (#503).
        @Test func aLastVolumeThatStartsLikeAnEmptyZipIsSpanned() async throws {
            let zips = Bundle.module.url(forResource: "zip", withExtension: nil, subdirectory: "TestArchives")!
            let last = zips.appendingPathComponent("split_endrecord.zip")
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).bin")
            try FileManager.default.copyItem(at: last, to: url)
            defer { try? FileManager.default.removeItem(at: url) }

            let detector = ArchiveTypeDetector(catalog: ArchiveTypeCatalog())
            let result = detector.detect(for: url)
            #expect(result?.type.id == "zip")
            #expect(result?.split?.scheme == "spanned")

            // under its own name, it opens as the whole set
            let loader = ArchiveLoader(
                archiveTypeDetector: detector,
                archiveEngineSelector: ArchiveEngineSelector7zip(),
                passwordResolver: { _ in nil }
            )
            let set = try await loader.loadEntries(url: last)
            #expect(set.entries.values.map(\.name) == ["lorem.txt"])
            #expect(set.firstVolumeURL?.lastPathComponent == "split_endrecord.z01")
        }

        /// A package's `Payload` has no extension; its bytes say gzip, and what
        /// the gzip holds says cpio, so it opens to its files as a `.cpgz` would.
        @Test func thePayloadOfAPackageIsAGzippedCpio() async throws {
            let package = Bundle.module.url(forResource: "pkg", withExtension: nil, subdirectory: "TestArchives")!
                .appendingPathComponent("distribution.pkg")
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.open(url: package)
            try await state.openTask?.value
            let item = try #require(state.entries.values.first { $0.name == "Payload" && $0.type != .root })
            let payload = try await state.extractToTemp(item: item)

            let result = ArchiveTypeDetector(catalog: ArchiveTypeCatalog()).detect(for: payload)

            #expect(result?.type.id == "cpio")
            #expect(result?.composition?.id == "cpio.gz")
            #expect(result?.source == .magic)
        }

        /// A gzip without an extension that holds no archive stays a gzip.
        @Test func aGzippedFileWithoutAnExtensionStaysAGzip() throws {
            let gz = Bundle.module.url(forResource: "compressed", withExtension: nil, subdirectory: "TestArchives")!
                .appendingPathComponent("hello world.txt.gz")
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let bare = dir.appendingPathComponent("hello")
            try FileManager.default.copyItem(at: gz, to: bare)

            let result = ArchiveTypeDetector(catalog: ArchiveTypeCatalog()).detect(for: bare)

            #expect(result?.type.id == "gzip")
            #expect(result?.composition == nil)
        }
    }

    @MainActor struct CompoundMagicTests {
        /// A `.tar.gz` that lost its extension still opens to its files.
        @Test func aTarGzWithoutAnExtensionIsACompound() throws {
            let smoke = Bundle.module.url(forResource: "SmokeArchives", withExtension: nil)!
                .appendingPathComponent("smoke.tar.gz")
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let bare = dir.appendingPathComponent("smoke")
            try FileManager.default.copyItem(at: smoke, to: bare)

            let detector = ArchiveTypeDetector(catalog: ArchiveTypeCatalog())

            #expect(detector.detect(for: bare)?.type.id == "tar")
            #expect(detector.detect(for: bare)?.composition?.id == "tar.gz")
            #expect(detector.detect(for: bare, considerComposition: false)?.composition == nil)
        }
    }
}
