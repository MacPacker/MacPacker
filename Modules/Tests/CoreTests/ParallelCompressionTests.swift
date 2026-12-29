//
//  ParallelCompressionTests.swift
//  Modules
//
//  gzip, lzip and zstd compress on every core (#228): gzip in blocks, as pigz
//  writes them, lzip in members, as plzip cuts them, zstd with its own worker
//  threads. What gzip writes is read back by macOS's gzip, which shares no code
//  with the writer; lzip by lzlib, member by member.
//

import CZstd
import Foundation
import Testing
@testable import Core

extension AllCoreTests {

    struct ParallelCompressionTests {

        /// Text and noise, in pieces shorter than a block: blocks that deflate
        /// well and blocks that hardly do, and text a block refers back to.
        private func mixed(bytes: Int) -> Data {
            var data = Data()
            let text = Data(String(repeating: "MacPacker writes gzip on every core. ", count: 300).utf8)
            var piece = 0
            while data.count < bytes {
                data += piece % 3 == 2 ? noise(bytes: 5_000 + piece) : text
                piece += 1
            }
            return data.prefix(bytes)
        }

        private func gzip(_ data: Data, level: Int = 5, blocksPerBatch: Int = 3, in dir: URL) throws -> URL {
            let plain = dir.appendingPathComponent("plain")
            try data.write(to: plain)
            let packed = dir.appendingPathComponent("plain.gz")
            try GzipWriter.encode(plain, to: packed, level: level, blocksPerBatch: blocksPerBatch)
            return packed
        }

        /// The blocks join into one gzip stream whatever the size: none, less
        /// than a block, a block exactly, a batch of three exactly — where the
        /// stream is ended by an empty block of its own — and several batches.
        @Test(arguments: [0, 1, GzipWriter.blockSize - 1, GzipWriter.blockSize, GzipWriter.blockSize + 1,
                          3 * GzipWriter.blockSize, 3 * GzipWriter.blockSize + 1, 7 * GzipWriter.blockSize + 5])
        func gzipJoinsItsBlocks(size: Int) throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let data = mixed(bytes: size)
            let packed = try gzip(data, in: dir)

            try run("/usr/bin/gzip", ["-t", packed.path])
            let out = dir.appendingPathComponent("out")
            try run("/bin/sh", ["-c", "/usr/bin/gzip -dc \"$0\" > \"$1\"", packed.path, out.path])
            #expect(try Data(contentsOf: out) == data)
        }

        /// Every level the save options offer writes what gzip reads back.
        @Test(arguments: [1, 3, 5, 7, 9])
        func gzipWritesEveryLevel(level: Int) throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let data = mixed(bytes: 2 * GzipWriter.blockSize + 99)
            let packed = try gzip(data, level: level, in: dir)
            let out = dir.appendingPathComponent("out")
            try run("/bin/sh", ["-c", "/usr/bin/gzip -dc \"$0\" > \"$1\"", packed.path, out.path])
            #expect(try Data(contentsOf: out) == data)
        }

        /// Each block is primed with the 32 KiB before it, as pigz does: a
        /// block repeating what ends the one before it shrinks to almost
        /// nothing. Unprimed, every block would start over with 16 KiB of
        /// noise.
        @Test func gzipBlocksReferBackIntoTheOneBefore() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let chunk = noise(bytes: 16 << 10)
            let data = Data((0..<(16 * GzipWriter.blockSize / chunk.count)).flatMap { _ in chunk })
            let packed = try gzip(data, in: dir)
            let size = try Data(contentsOf: packed).count
            #expect(size < 2 * chunk.count, "\(size) bytes for 16 blocks")
            let out = dir.appendingPathComponent("out")
            try run("/bin/sh", ["-c", "/usr/bin/gzip -dc \"$0\" > \"$1\"", packed.path, out.path])
            #expect(try Data(contentsOf: out) == data)
        }

        /// The lzip members, as the file holds them: their data sizes, read
        /// from the end, as lzip itself finds them.
        private func memberSizes(of file: URL) throws -> [UInt64] {
            let data = try Data(contentsOf: file)
            var end = data.count
            var sizes: [UInt64] = []
            while end > 0 {
                let member = Int(data.littleEndian64(at: end - 8))
                sizes.insert(data.littleEndian64(at: end - 16), at: 0)
                end -= member
            }
            return sizes
        }

        /// lzip at its fastest has a 1 MiB dictionary: members of 2 MiB, two
        /// to a batch here. Each is whole, so the file reads as one stream, and
        /// a batch that ends with the file adds no empty member.
        @Test(arguments: [(0, [0]), (1, [1]), (4 << 20, [2 << 20, 2 << 20]),
                          (5 << 20 + 3, [2 << 20, 2 << 20, 1 << 20 + 3])] as [(Int, [UInt64])])
        func lzipWritesAMemberPerPiece(size: Int, members: [UInt64]) throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let data = mixed(bytes: size)
            let plain = dir.appendingPathComponent("plain")
            try data.write(to: plain)
            let packed = dir.appendingPathComponent("plain.lz")
            try LzipCodec.encode(plain, to: packed, level: 1, membersPerBatch: 2)

            #expect(try memberSizes(of: packed) == members)
            let out = dir.appendingPathComponent("out")
            try LzipCodec.decode(packed, to: out)
            #expect(try Data(contentsOf: out) == data)
        }

        /// A tar goes into its compressor through a pipe. A compressor that
        /// fails closes its end: the tar's write breaks instead of waiting for
        /// it forever, the app isn't quit by SIGPIPE, and the compressor's error
        /// is the one thrown.
        @Test func aCompressorThatFailsEndsTheTarWrittenIntoIt() {
            struct CompressorFailed: Error {}
            #expect(throws: CompressorFailed.self) {
                try runPiped(write: { fd in
                    let block = [UInt8](repeating: 1, count: 1 << 20)
                    // far more than a pipe holds
                    for _ in 0..<64 {
                        guard block.withUnsafeBytes({ Darwin.write(fd, $0.baseAddress, $0.count) }) == block.count
                        else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                    }
                }, read: { _ in throw CompressorFailed() })
            }
        }

        /// A tar that fails ends its compressor's input: the compressor
        /// finishes with what came, and the tar's error is the one thrown.
        @Test func aTarThatFailsEndsItsCompressor() {
            struct TarFailed: Error {}
            let received = Received()
            #expect(throws: TarFailed.self) {
                try runPiped(write: { fd in
                    _ = Darwin.write(fd, "tar", 3)
                    throw TarFailed()
                }, read: { fd in
                    var input = StreamInput(pipe: fd)
                    var buffer = [UInt8](repeating: 0, count: 64)
                    received.count = try buffer.withUnsafeMutableBytes { try input.read(into: $0) }
                })
            }
            #expect(received.count == 3)
        }

        /// zstd is built with its worker threads, which the writer asks for:
        /// without ZSTD_MULTITHREAD, zstd refuses them.
        @Test func zstdHasWorkerThreads() throws {
            let context = try #require(ZSTD_createCCtx())
            defer { ZSTD_freeCCtx(context) }
            #expect(ZSTD_isError(ZSTD_CCtx_setParameter(context, ZSTD_c_nbWorkers, 4)) == 0)
        }
    }
}

/// What the reader in `runPiped` got, handed over when it ends.
private final class Received: @unchecked Sendable {
    var count = 0
}
