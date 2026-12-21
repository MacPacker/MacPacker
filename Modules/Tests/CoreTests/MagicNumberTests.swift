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

        /// A 22-byte End-of-Central-Directory record. `diskNumber` is the 2-byte
        /// field at offset 4 that the zip-spanned marker tests: 0 in an empty ZIP,
        /// above 0 in the last volume of a spanned one.
        private func eocd(diskNumber: UInt16) -> [UInt8] {
            var b = [UInt8](repeating: 0x00, count: 22)
            b[0] = 0x50; b[1] = 0x4B; b[2] = 0x05; b[3] = 0x06   // EOCD signature
            b[4] = UInt8(diskNumber & 0xFF)                       // number of this disk (LE)
            b[5] = UInt8((diskNumber >> 8) & 0xFF)
            return b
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

        @Test func spannedZipEocdIsNotSwallowedByPlainZipMagic() {
            // An EOCD with a non-zero disk field is the terminal volume of a
            // spanned set. Adding `50 4B 05 06` to zip's magic must not make the
            // plain-zip match swallow it — the detector reclassifies it as spanned.
            let detector = ArchiveTypeDetector(catalog: ArchiveTypeCatalog())
            let url = writeTemp(eocd(diskNumber: 2), named: "spanned_\(UUID().uuidString).bin")
            defer { try? FileManager.default.removeItem(at: url) }

            let result = detector.detect(for: url)

            #expect(result?.type.id == "zip")
            #expect(result?.split?.scheme == "spanned", "a non-zero disk field must keep the spanned classification")
        }
    }
}
