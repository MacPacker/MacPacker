//
//  StreamEngineTests.swift
//  Modules
//
//  A compressed file of one file, opened by its format's own library:
//  Zstandard, Brotli, lzlib and lrzip (LZ4's are in Lz4EngineTests). Each
//  lists the file inside under its own name and extracts what another tool
//  decodes. Where the format stores how big that file is, the engine says so,
//  and opening a tarball checks first that its tar fits on the disk.
//

import Foundation
import Testing
@testable import Core

extension AllCoreTests {
    @Suite(.enabled(if: testArchivesAvailable))
    @MainActor struct StreamEngineTests {

        /// `path` in the test archives.
        private func fixture(_ path: String) -> URL {
            let parts = path.split(separator: "/", maxSplits: 1)
            return Bundle.module.url(forResource: String(parts[0]), withExtension: nil, subdirectory: "TestArchives")!
                .appendingPathComponent(String(parts[1]))
        }

        /// A window on `archive`, opened with the engines MacPacker starts with.
        private func open(_ archive: URL) async -> ArchiveState {
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            state.open(url: archive)
            try? await state.openTask?.value
            return state
        }

        /// The one file `state` shows, extracted into `folder`.
        private func extractTheFile(of state: ArchiveState, to folder: URL) async throws -> URL {
            let file = try #require(state.childItems?.first)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            await withCheckedContinuation { continuation in
                state.onStatusChange = { if $0 == .done { continuation.resume() } }
                state.extract(items: [file], to: folder, smart: false)
            }
            #expect(state.error == nil, "\(state.error ?? "")")
            return folder.appendingPathComponent(file.name)
        }

        /// A zstd and an lrzip file of `hello world.txt` open with their own
        /// library, show the file inside, and extract what gzip holds of it.
        @Test(arguments: [("hello world.txt.zst", ArchiveEngineType.zstd), ("hello world.txt.lrz", .lrzip)])
        func aCompressedTextOpensWithItsOwnLibrary(_ name: String, engine: ArchiveEngineType) async throws {
            _ = builtLrzip
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = await open(fixture("compressed/\(name)"))
            #expect(state.error == nil, "\(state.error ?? "")")
            #expect(state.activeEngine == engine)
            #expect(state.childItems?.map(\.name) == ["hello world.txt"])

            let file = try await extractTheFile(of: state, to: dir.appendingPathComponent("out"))
            let gzip = try run("/usr/bin/gunzip", ["-c", fixture("compressed/hello world.txt.gz").path])
            #expect(try String(contentsOf: file, encoding: .utf8) == gzip)
        }

        /// A brotli and an lzip file not named for a tarball open as the one
        /// file they hold: here a tar, the one Apple's Compression framework
        /// decodes from the brotli file, and the one macOS's tar lists in the
        /// tarball the lzip file came from.
        @Test(arguments: [("tar.br", "br", ArchiveEngineType.brotli), ("tar.lz", "lz", .lzlib)])
        func aCompressedFileOpensAsTheOneFileItHolds(_ tarball: String, renamed: String, engine: ArchiveEngineType) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let original = fixture("defaultArchives/defaultArchive.\(tarball)")
            let archive = dir.appendingPathComponent("defaultArchive.\(renamed)")
            try FileManager.default.copyItem(at: original, to: archive)
            let state = await open(archive)
            #expect(state.error == nil, "\(state.error ?? "")")
            #expect(state.activeEngine == engine)
            #expect(state.childItems?.map(\.name) == ["defaultArchive"])

            let file = try await extractTheFile(of: state, to: dir.appendingPathComponent("out"))
            if engine == .brotli {
                let decoded = dir.appendingPathComponent("decoded.tar")
                try appleDecode(brotli: original, to: decoded)
                #expect(FileManager.default.contentsEqual(atPath: file.path, andPath: decoded.path))
            } else {
                #expect(try run("/usr/bin/tar", ["-tf", file.path]) == run("/usr/bin/tar", ["-tf", original.path]))
            }
        }

        /// Zstandard, lzip and lrzip store how big the file inside is, and the
        /// engine says exactly that.
        @Test(arguments: [
            "compressed/hello world.txt.zst", "defaultArchives/defaultArchive.tar.lz",
            "defaultArchives/defaultArchive.tlz", "defaultArchives/defaultArchive.tar.lrz",
            "compressed/hello world.txt.lrz", "lrzip/method_bzip2.tar.lrz", "lrzip/method_gzip.tar.lrz",
            "lrzip/method_none.tar.lrz", "lrzip/method_zpaq.tar.lrz",
        ])
        func theStoredSizeIsTheSizeOfTheFileInside(_ path: String) throws {
            _ = builtLrzip
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let file = fixture(path)
            let out = dir.appendingPathComponent("out")
            let stored: Int64?
            switch file.pathExtension {
            case "zst", "tzst":
                stored = ZstdCodec.unpackedSize(of: file)
                try ZstdCodec.decode(file, to: out)
            case "lz", "tlz":
                stored = LzipCodec.unpackedSize(of: file)
                try LzipCodec.decode(file, to: out)
            default:
                stored = LrzipCodec.unpackedSize(of: file)
                try LrzipCodec.decode(file, to: out, progress: nil)
            }
            let size = try #require(try out.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            #expect(stored == Int64(size))
        }

        /// None is read where none is stored: the zstd tool leaves it out when it
        /// compresses a pipe, as `tar | zstd` does, a locked lrzip file has its
        /// salt there, and brotli has no place for it.
        @Test func noSizeIsReadWhereNoneIsStored() {
            #expect(ZstdCodec.unpackedSize(of: fixture("defaultArchives/defaultArchive.tar.zst")) == nil)
            #expect(LrzipCodec.unpackedSize(of: fixture("lrzip/password.tar.lrz")) == nil)
            #expect(LrzipCodec.unpackedSize(of: fixture("lrzip/password_v07.tar.lrz")) == nil)
            #expect(BrotliCodec.unpackedSize(of: fixture("defaultArchives/defaultArchive.tar.br")) == nil)
        }

        /// Sizes a file states that add up past what 64 bits hold — two zstd
        /// frames, two lzip members of 2^63 bytes each — are read as the most
        /// there can be, not added up until the app crashes.
        @Test func sizesPastWhatCanBeCountedAreTheMost() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let huge = withUnsafeBytes(of: (UInt64(1) << 63).littleEndian) { Data($0) }
            // magic, 8 bytes of content size and a window, the size; an empty last block
            let frame = Data([0x28, 0xB5, 0x2F, 0xFD, 0xC0, 0x38]) + huge + Data([0x01, 0x00, 0x00])
            let zst = dir.appendingPathComponent("huge.zst")
            try (frame + frame).write(to: zst)
            #expect(ZstdCodec.unpackedSize(of: zst) == Int64.max)

            var member = try Data(contentsOf: fixture("defaultArchives/defaultArchive.tar.lz"))
            member.replaceSubrange(member.count - 16..<member.count - 8, with: huge)
            let lz = dir.appendingPathComponent("huge.tar.lz")
            try (member + member).write(to: lz)
            #expect(LzipCodec.unpackedSize(of: lz) == Int64.max)
        }

        /// A tarball whose tar would not fit on the disk is not opened: the
        /// message says how much it needs and how much is free. Each says it
        /// holds a petabyte: a zstd frame by its content size, an lzip member by
        /// its trailer. (lrzip reads the size in its header to decode, so one
        /// changed there no longer opens at all.)
        @Test(arguments: ["tar.zst", "tar.lz"])
        func aTarballWithoutRoomForItsTarIsNotOpened(_ ending: String) async throws {
            _ = builtLrzip
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let petabyte = withUnsafeBytes(of: UInt64(1 << 50).littleEndian) { Data($0) }
            var bytes: Data
            switch ending {
            case "tar.zst":
                // magic; a window of 128 KiB and 8 bytes of content size; four
                // raw blocks of 128 KiB, more than opening decodes to check it;
                // an empty last block
                let block = Data([0x00, 0x00, 0x10]) + Data(count: 1 << 17)
                bytes = Data([0x28, 0xB5, 0x2F, 0xFD, 0xC0, 0x38]) + petabyte
                    + Data(repeatElement(block, count: 4).joined()) + Data([0x01, 0x00, 0x00])
            default:
                bytes = try Data(contentsOf: fixture("defaultArchives/defaultArchive.tar.lz"))
                bytes.replaceSubrange(bytes.count - 16..<bytes.count - 8, with: petabyte)
            }
            let archive = dir.appendingPathComponent("huge.\(ending)")
            try bytes.write(to: archive)

            let state = await open(archive)
            let message = try #require(state.error, "opened")
            #expect(message.contains("needs about") && message.contains("free"), "\(message)")
        }
    }
}
