//
//  GzipWriter.swift
//  Modules
//
//  gzip as pigz writes it, with zlib's deflate (#228): the file in blocks of
//  128 KiB, a batch of them compressed at once, one per core, each primed with
//  the 32 KiB before it, so they join into one deflate stream. 7-Zip's gzip
//  encoder runs on one core: a 2.5 GB tar took it 26 s.
//

import CZlib
import Foundation

enum GzipWriter {
    /// zlib's version.
    static var version: String { String(cString: cz_version()) }

    /// What a block holds: pigz's.
    static let blockSize = 128 << 10
    /// How far back deflate refers: what a block is primed with.
    private static let window = 32 << 10

    /// Writes the file at `source` as a gzip at `destination`, at `level` on
    /// 7-Zip's scale of 0 to 9 the save options use. Removed again when that
    /// fails.
    /// `blocksPerBatch` is for the tests, whose batches must not depend on the
    /// cores of the Mac they run on.
    static func encode(
        _ source: URL, to destination: URL, level: Int, blocksPerBatch: Int? = nil, progress: StreamProgress? = nil
    ) throws {
        var input = try StreamInput(source)
        defer { input.close() }
        let output = try StreamOutput(destination)
        do {
            try encode(&input, into: output, level: min(max(level, 0), 9),
                       blocksPerBatch: blocksPerBatch ?? ProcessInfo.processInfo.activeProcessorCount * 16,
                       progress: progress ?? { _, _ in true })
            try output.close()
        } catch {
            try? output.close()
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    /// Writes what `input` brings, a pipe's too, as a gzip into `output`.
    static func encode(_ input: inout StreamInput, into output: StreamOutput, level: Int, progress: StreamProgress) throws {
        try encode(&input, into: output, level: min(max(level, 0), 9),
                   blocksPerBatch: ProcessInfo.processInfo.activeProcessorCount * 16, progress: progress)
    }

    private static func encode(
        _ input: inout StreamInput, into output: StreamOutput, level: Int, blocksPerBatch blocks: Int,
        progress: StreamProgress
    ) throws {
        // 7-Zip's Normal (5) is zlib's default, 6
        let zlibLevel = Int32([1, 1, 2, 3, 4, 6, 6, 7, 8, 9][level])
        let bound = cz_deflate_block_bound(blockSize)
        // the 32 KiB before the batch, then the batch. Each block's worker
        // writes only its own slots: shared, unsafe, without a race.
        nonisolated(unsafe) let plain = UnsafeMutableRawBufferPointer.allocate(
            byteCount: window + blocks * blockSize, alignment: 16)
        nonisolated(unsafe) let packed = UnsafeMutableRawBufferPointer.allocate(byteCount: blocks * bound, alignment: 16)
        nonisolated(unsafe) let sizes = UnsafeMutableBufferPointer<Int>.allocate(capacity: blocks)
        nonisolated(unsafe) let crcs = UnsafeMutableBufferPointer<UInt32>.allocate(capacity: blocks)
        defer { plain.deallocate(); packed.deallocate(); sizes.deallocate(); crcs.deallocate() }

        // magic, deflate, no name, no time, the level's hint, Unix
        let hint: UInt8 = zlibLevel == 9 ? 2 : zlibLevel == 1 ? 4 : 0
        try write([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, hint, 3], to: output)
        var crc: UInt32 = 0
        var total: UInt64 = 0
        var primed = 0
        while true {
            let read = try input.read(into: UnsafeMutableRawBufferPointer(rebasing: plain[window...]))
            let ended = read < blocks * blockSize
            let count = (read + blockSize - 1) / blockSize
            if count == 0 {
                // the file ended with a batch, and no block ended the stream:
                // an empty last block does
                try write([3, 0], to: output)
                break
            }
            let dictionary = primed
            DispatchQueue.concurrentPerform(iterations: count) { i in
                let start = plain.baseAddress! + window + i * blockSize
                let length = min(blockSize, read - i * blockSize)
                let before = i == 0 ? dictionary : window
                sizes[i] = cz_deflate_block(
                    zlibLevel, start - before, before, start, length, ended && i == count - 1 ? 1 : 0,
                    packed.baseAddress! + i * bound, bound)
                crcs[i] = cz_crc32(0, start, length)
            }
            for i in 0..<count {
                guard sizes[i] >= 0 else { throw StreamCodecError.library("zlib failed to compress") }
                try output.write(UnsafeRawBufferPointer(rebasing: packed[i * bound ..< i * bound + sizes[i]]))
                crc = cz_crc32_combine(crc, crcs[i], Int64(min(blockSize, read - i * blockSize)))
            }
            total += UInt64(read)
            guard progress(input.consumed, input.size) else { throw StreamCodecError.cancelled }
            if ended { break }
            // the batch's last 32 KiB: what the next one's first block refers to
            plain.baseAddress!.copyMemory(from: plain.baseAddress! + read, byteCount: window)
            primed = window
        }
        // CRC-32 and size, little-endian
        try write(withUnsafeBytes(of: crc.littleEndian, Array.init)
                  + withUnsafeBytes(of: UInt32(truncatingIfNeeded: total).littleEndian, Array.init), to: output)
    }

    private static func write(_ bytes: [UInt8], to output: StreamOutput) throws {
        try bytes.withUnsafeBytes { try output.write($0) }
    }
}
