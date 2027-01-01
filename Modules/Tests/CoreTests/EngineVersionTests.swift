//
//  EngineVersionTests.swift
//  Modules
//
//  Created by Stephan Arenswald on 27.07.26.
//
//  Guard rails for the engine versions shown in the "Info on Engines" popover.
//  7-Zip, XAD, libarchive, brotli, zstd, LZ4 and lzlib report their own version at
//  runtime -- these tests catch those lookups silently breaking, each checked
//  against the vendored copy's own header. lrzip runs as a program of its own:
//  its version is written down, and checked against its source and the program.
//  snappy's build writes its version into a header MacPacker writes in its
//  place: checked against the release it comes from. SWCompression reports nothing, so
//  its value is hardcoded and checked here against the pin it claims to mirror.
//

import Foundation
import Testing
@testable import Core

extension AllCoreTests {
    struct EngineVersionTests {

        /// Repo root, derived from this file's location at compile time.
        /// `Bundle.module` is no help -- none of these files are test resources.
        private static var repoRoot: URL {
            URL(fileURLWithPath: #filePath)          // Modules/Tests/CoreTests/EngineVersionTests.swift
                .deletingLastPathComponent()         // Modules/Tests/CoreTests
                .deletingLastPathComponent()         // Modules/Tests
                .deletingLastPathComponent()         // Modules
                .deletingLastPathComponent()         // <repo>
        }

        @Test("7-Zip version comes from the vendored submodule")
        func sevenZipVersionMatchesVendoredSource() throws {
            let header = Self.repoRoot
                .appending(path: "Modules/Sources/CSevenZip/vendor/7zip/C/7zVersion.h")
            let source = try String(contentsOf: header, encoding: .utf8)

            let match = try #require(
                source.firstMatch(of: /#define\s+MY_VERSION_NUMBERS\s+"([^"]+)"/),
                "MY_VERSION_NUMBERS not found in \(header.path)"
            )

            #expect(ArchiveEngineType.`7zip`.libraryVersion == String(match.1))
        }

        /// The numbers `pattern` finds in the vendored header at `path`.
        private static func numbers(in path: String, _ pattern: Regex<(Substring, Substring)>) throws -> [String] {
            let source = try String(contentsOf: Self.repoRoot.appending(path: path), encoding: .utf8)
            return source.matches(of: pattern).map { String($0.1) }
        }

        @Test("libarchive's version comes from the vendored submodule")
        func libarchiveVersionMatchesVendoredSource() throws {
            let number = try #require(try Self.numbers(
                in: "Modules/Sources/CArchive/vendor/libarchive/libarchive/archive.h",
                /#define\s+ARCHIVE_VERSION_NUMBER\s+(\d+)/).first.flatMap { Int($0) })
            #expect(ArchiveEngineType.libarchive.libraryVersion
                    == "\(number / 1_000_000).\(number / 1000 % 1000).\(number % 1000)")
        }

        /// zlib writes gzip, and opens nothing: no engine, but a library to
        /// keep up to date all the same. Its version is the vendored one, not
        /// macOS's older libz, which libarchive and XADMaster link.
        @Test("zlib's version comes from the vendored submodule")
        func zlibVersionMatchesVendoredSource() throws {
            let version = try #require(try Self.numbers(
                in: "Modules/Sources/CZlib/vendor/zlib/zlib.h",
                /#define\s+ZLIB_VERSION\s+"([^"]+)"/).first)
            #expect(GzipWriter.version == version)
        }

        @Test("brotli's version comes from the vendored submodule")
        func brotliVersionMatchesVendoredSource() throws {
            let parts = try Self.numbers(
                in: "Modules/Sources/CBrotli/vendor/brotli/c/common/version.h",
                /#define\s+BROTLI_VERSION_(?:MAJOR|MINOR|PATCH)\s+(\d+)/)
            #expect(parts.count == 3)
            #expect(ArchiveEngineType.brotli.libraryVersion == parts.joined(separator: "."))
        }

        @Test("zstd's version comes from the vendored submodule")
        func zstdVersionMatchesVendoredSource() throws {
            let parts = try Self.numbers(
                in: "Modules/Sources/CZstd/vendor/zstd/lib/zstd.h",
                /#define\s+ZSTD_VERSION_(?:MAJOR|MINOR|RELEASE)\s+(\d+)/)
            #expect(parts.count == 3)
            #expect(ArchiveEngineType.zstd.libraryVersion == parts.joined(separator: "."))
        }

        @Test("snappy's version comes from the vendored submodule")
        func snappyVersionMatchesVendoredSource() throws {
            let version = try #require(try Self.numbers(
                in: "Modules/Sources/CSnappy/vendor/snappy/CMakeLists.txt",
                /project\(Snappy VERSION (\d+\.\d+\.\d+)/).first)
            #expect(ArchiveEngineType.snappy.libraryVersion == version)
        }

        @Test("LZ4's version comes from the vendored submodule")
        func lz4VersionMatchesVendoredSource() throws {
            let parts = try Self.numbers(
                in: "Modules/Sources/CLz4/vendor/lz4/lib/lz4.h",
                /#define\s+LZ4_VERSION_(?:MAJOR|MINOR|RELEASE)\s+(\d+)/)
            #expect(parts.count == 3)
            #expect(ArchiveEngineType.lz4.libraryVersion == parts.joined(separator: "."))
        }

        @Test("lzlib's version comes from the vendored release")
        func lzlibVersionMatchesVendoredSource() throws {
            let version = try Self.numbers(
                in: "Modules/Sources/CLzlib/vendor/lzlib/lzlib.h",
                /LZ_version_string\s*=\s*"([^"]+)"/).first
            #expect(ArchiveEngineType.lzlib.libraryVersion == version)
        }

        @Test("lrzip's version comes from the vendored submodule, and its program says it")
        func lrzipVersionMatchesVendoredSource() throws {
            let parts = try Self.numbers(
                in: "Modules/Sources/CLrzip/vendor/lrzip/configure.ac",
                /m4_define\(\[v_(?:maj|min|mic)\],\s*\[(\d+)\]\)/)
            #expect(parts.count == 3)
            #expect(ArchiveEngineType.lrzip.libraryVersion == parts.joined(separator: "."))
            #expect(try lrzip(["-V"]).contains("lrzip version \(ArchiveEngineType.lrzip.libraryVersion)"))
        }

        @Test("lrzip 0.660's version comes from its submodule, and its program says it")
        func lrzip06VersionMatchesVendoredSource() throws {
            let parts = try Self.numbers(
                in: "Modules/Sources/CLrzip06/vendor/lrzip/configure.ac",
                /m4_define\(\[v_(?:maj|min|mic)\],\s*\[(\d+)\]\)/)
            #expect(parts.count == 3)
            // lrzip 0.6 joins minor and micro: 0.660
            #expect(LrzipCodec.version06 == "\(parts[0]).\(parts[1])\(parts[2])")
            #expect(try lrzip(["-V"], version: .v06).contains("lrzip version \(LrzipCodec.version06)"))
        }

        @Test("XAD version matches the XADMaster submodule")
        func xadVersionMatchesSubmodule() throws {
            let plist = Self.repoRoot.appending(path: "Modules/Sources/XADMaster/XADMaster/Info.plist")
            let info = try #require(NSDictionary(contentsOf: plist))
            #expect(ArchiveEngineType.xad.libraryVersion == info["CFBundleVersion"] as? String)
        }

        @Test("SWCompression version matches the resolved package pin")
        func swcVersionMatchesResolvedPin() throws {
            // The app builds against the workspace Package.resolved, not Modules/.
            let resolved = Self.repoRoot
                .appending(path: "MacPacker.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
            let data = try Data(contentsOf: resolved)

            struct Resolved: Decodable {
                struct Pin: Decodable {
                    struct State: Decodable { let version: String? }
                    let identity: String
                    let state: State
                }
                let pins: [Pin]
            }

            let pin = try #require(
                try JSONDecoder().decode(Resolved.self, from: data)
                    .pins.first { $0.identity == "swcompression" },
                "no swcompression pin in \(resolved.path)"
            )

            #expect(ArchiveEngineType.swc.libraryVersion == pin.state.version)
        }
    }
}
