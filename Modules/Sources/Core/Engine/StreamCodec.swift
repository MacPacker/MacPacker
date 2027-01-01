//
//  StreamCodec.swift
//  Modules
//
//  One compressed stream, from one library: what a .br, .zst, .lz4, .lz or .sz
//  file is. Each codec is the door to its library — Google's brotli, Meta's
//  zstd, LZ4's own, the lzip format's own lzlib, Google's snappy — and an
//  engine of its own (`ArchiveStreamEngine`).
//

import CBrotli
import CLz4
import CLzlib
import CSnappy
import CZstd
import Foundation

/// Bytes of the input read so far, of how many. Returns `false` to stop.
typealias StreamProgress = @Sendable (_ done: UInt64, _ total: UInt64) -> Bool

enum StreamCodecError: LocalizedError {
    /// The stream does not decode: cut short, a checksum that fails, or bytes
    /// that make no sense to the library.
    case damaged(ArchiveDamage)
    case cancelled
    /// The stream is encrypted, and MacPacker takes no password for its format.
    case locked
    /// The library refused, for a reason of its own (memory, a parameter),
    /// which names it: for the log, not for the message.
    case library(String)
    /// The stream is compressed with a method the library was built without,
    /// which it names.
    case unsupportedMethod(String)

    /// What a save that fails with one of these shows: the engines map them to
    /// messages of their own where they open and extract.
    var errorDescription: String? {
        switch self {
        case .damaged: "The archive is damaged."
        case .cancelled: "Cancelled."
        case .locked: "The archive is locked with a password."
        case .library: "The archive could not be compressed."
        case .unsupportedMethod(let method): "The archive is compressed with \(method), which MacPacker can't read."
        }
    }
}

/// A compressed file format, one file in it, read and written by one library:
/// what `ArchiveStreamEngine` runs and a tarball's tar is compressed with.
protocol FileCodec: Sendable {
    /// The library's version, as the engine info popover shows it.
    static var version: String { get }
    /// Short names that stand for a tar compressed this way: `tbr` is `.tar.br`.
    static var tarAliases: Set<String> { get }
    /// Decodes the file at `source` into `destination`, or into nothing, as a
    /// test does. What was written of a file that fails is removed again.
    static func decode(_ source: URL, to destination: URL?, progress: StreamProgress?) throws
    /// Encodes the file at `source` into `destination` at `level`, on 7-Zip's
    /// scale of 0 to 9 the save options use. Removed again when that fails.
    static func encode(_ source: URL, to destination: URL, level: Int, progress: StreamProgress?) throws
    /// How big the file inside is, where the format stores it; nil where it
    /// doesn't. Opening a tarball checks first that there is room for its tar.
    static func unpackedSize(of source: URL) -> Int64?
}

extension FileCodec {
    // ponytail: brotli has no size field, and the lz4 tool writes one only when asked
    static func unpackedSize(of source: URL) -> Int64? { nil }
}

extension Data {
    /// The little-endian number in the 8 bytes from `offset` on.
    func littleEndian64(at offset: Int) -> UInt64 {
        self[startIndex + offset..<startIndex + offset + 8].reversed().reduce(0) { $0 << 8 | UInt64($1) }
    }
}

/// A compressed stream format whose library runs in MacPacker's process.
protocol StreamCodec: FileCodec {
    /// Decodes `input` to its end into `output`; `nil` keeps nothing, as a test does.
    static func decode(_ input: inout StreamInput, into output: StreamOutput?, progress: StreamProgress) throws
    /// Encodes `input` to its end into `output` at `level`, on 7-Zip's scale of
    /// 0 to 9 the save options use: 5 is the library's own default.
    static func encode(_ input: inout StreamInput, into output: StreamOutput, level: Int, progress: StreamProgress) throws
}

extension StreamCodec {
    /// Decodes the file at `source` into `destination`, or into nothing.
    /// What was written of a stream that fails is removed again.
    static func decode(_ source: URL, to destination: URL?, progress: StreamProgress? = nil) throws {
        var input = try StreamInput(source)
        defer { input.close() }
        let output = try destination.map(StreamOutput.init)
        do {
            try decode(&input, into: output, progress: progress ?? { _, _ in true })
            try output?.close()
        } catch {
            try? output?.close()
            if let destination { try? FileManager.default.removeItem(at: destination) }
            throw error
        }
    }

    /// Encodes the file at `source` into `destination`, which is removed again
    /// when that fails.
    static func encode(_ source: URL, to destination: URL, level: Int, progress: StreamProgress? = nil) throws {
        var input = try StreamInput(source)
        defer { input.close() }
        let output = try StreamOutput(destination)
        do {
            try encode(&input, into: output, level: min(max(level, 0), 9), progress: progress ?? { _, _ in true })
            try output.close()
        } catch {
            try? output.close()
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
}

// MARK: - Reading and writing

/// The size every codec reads and writes in.
private let chunkSize = 1 << 16

/// A file read front to back in chunks, or what a pipe brings.
struct StreamInput {
    private let fd: Int32
    /// What there is to read; 0 for a pipe, which doesn't say.
    let size: UInt64
    /// Whether `size` is known: a file's is, a pipe's isn't.
    let knowsSize: Bool
    private(set) var consumed: UInt64 = 0

    init(_ url: URL) throws {
        fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { throw CocoaError.error(.fileReadNoSuchFile, url: url) }
        var status = stat()
        size = fstat(fd, &status) == 0 ? UInt64(max(status.st_size, 0)) : 0
        knowsSize = true
    }

    /// The read end of a pipe, read until the writer closes its end. The
    /// caller closes it.
    init(pipe fd: Int32) {
        self.fd = fd
        size = 0
        knowsSize = false
    }

    /// Fills `buffer` as far as the file goes: fewer bytes than it holds, the
    /// file has ended.
    mutating func read(into buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        var filled = 0
        while filled < buffer.count {
            let n = Darwin.read(fd, buffer.baseAddress! + filled, buffer.count - filled)
            if n < 0 {
                if errno == EINTR { continue }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            if n == 0 { break }
            filled += n
        }
        consumed += UInt64(filled)
        return filled
    }

    func close() { Darwin.close(fd) }
}

/// A file written front to back, created anew.
struct StreamOutput {
    private let fd: Int32

    init(_ url: URL) throws {
        fd = open(url.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    func write(_ bytes: UnsafeRawBufferPointer) throws {
        var written = 0
        while written < bytes.count {
            let n = Darwin.write(fd, bytes.baseAddress! + written, bytes.count - written)
            if n < 0 {
                if errno == EINTR { continue }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            written += n
        }
    }

    func close() throws {
        guard Darwin.close(fd) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}

/// Two chunk-sized buffers, freed when `body` returns.
private func withBuffers<T>(
    _ inSize: Int = chunkSize, _ outSize: Int = chunkSize,
    _ body: (UnsafeMutableRawBufferPointer, UnsafeMutableRawBufferPointer) throws -> T
) rethrows -> T {
    let inBuffer = UnsafeMutableRawBufferPointer.allocate(byteCount: inSize, alignment: 16)
    let outBuffer = UnsafeMutableRawBufferPointer.allocate(byteCount: outSize, alignment: 16)
    defer { inBuffer.deallocate(); outBuffer.deallocate() }
    return try body(inBuffer, outBuffer)
}

private extension UnsafeMutableRawBufferPointer {
    var bytes: UnsafeMutablePointer<UInt8> { baseAddress!.assumingMemoryBound(to: UInt8.self) }

    func prefix(_ count: Int) -> UnsafeRawBufferPointer {
        UnsafeRawBufferPointer(rebasing: self[..<count])
    }
}

// MARK: - Brotli

/// Google's brotli. A brotli stream has no magic number and no checksum:
/// damage shows only where it breaks the decoding.
enum BrotliCodec: StreamCodec {
    static var version: String {
        let v = BrotliDecoderVersion()
        return "\(v >> 24).\((v >> 12) & 0xFFF).\(v & 0xFFF)"
    }

    static let tarAliases: Set<String> = ["tbr"]

    static func decode(_ input: inout StreamInput, into output: StreamOutput?, progress: StreamProgress) throws {
        guard let state = BrotliDecoderCreateInstance(nil, nil, nil) else {
            throw StreamCodecError.library("brotli could not start")
        }
        defer { BrotliDecoderDestroyInstance(state) }

        try withBuffers { inBuffer, outBuffer in
            var availableIn = 0
            var nextIn: UnsafePointer<UInt8>? = UnsafePointer(inBuffer.bytes)
            var ended = false
            var result = BROTLI_DECODER_RESULT_NEEDS_MORE_INPUT
            while true {
                if result == BROTLI_DECODER_RESULT_NEEDS_MORE_INPUT {
                    // what the file had, and the stream wants more: cut short
                    if ended { throw StreamCodecError.damaged(.endsEarly) }
                    availableIn = try input.read(into: inBuffer)
                    ended = availableIn < inBuffer.count
                    nextIn = UnsafePointer(inBuffer.bytes)
                    guard progress(input.consumed, input.size) else { throw StreamCodecError.cancelled }
                }
                var availableOut = outBuffer.count
                var nextOut: UnsafeMutablePointer<UInt8>? = outBuffer.bytes
                result = BrotliDecoderDecompressStream(state, &availableIn, &nextIn, &availableOut, &nextOut, nil)
                try output?.write(outBuffer.prefix(outBuffer.count - availableOut))
                if result == BROTLI_DECODER_RESULT_ERROR { throw StreamCodecError.damaged(.other) }
                if result == BROTLI_DECODER_RESULT_SUCCESS {
                    // anything after the stream's end is no part of it
                    let trailing = try availableIn > 0 || (!ended && input.read(into: inBuffer) > 0)
                    if trailing { throw StreamCodecError.damaged(.other) }
                    return
                }
            }
        }
    }

    static func encode(_ input: inout StreamInput, into output: StreamOutput, level: Int, progress: StreamProgress) throws {
        guard let state = BrotliEncoderCreateInstance(nil, nil, nil) else {
            throw StreamCodecError.library("brotli could not start")
        }
        defer { BrotliEncoderDestroyInstance(state) }
        // 7-Zip's levels in brotli's qualities: Normal (5) is 6, and Ultra (9)
        // brotli's highest, 11, its command line's default
        let qualities: [UInt32] = [1, 1, 3, 4, 5, 6, 8, 9, 10, 11]
        guard BrotliEncoderSetParameter(state, BROTLI_PARAM_QUALITY, qualities[level]) != 0,
              BrotliEncoderSetParameter(state, BROTLI_PARAM_LGWIN, window(for: input)) != 0,
              BrotliEncoderSetParameter(state, BROTLI_PARAM_SIZE_HINT, UInt32(min(input.size, 1 << 30))) != 0
        else { throw StreamCodecError.library("brotli refused the settings") }

        try withBuffers { inBuffer, outBuffer in
            var availableIn = 0
            var nextIn: UnsafePointer<UInt8>? = UnsafePointer(inBuffer.bytes)
            var ended = false
            while BrotliEncoderIsFinished(state) == 0 {
                if availableIn == 0 && !ended {
                    availableIn = try input.read(into: inBuffer)
                    ended = availableIn < inBuffer.count
                    nextIn = UnsafePointer(inBuffer.bytes)
                    guard progress(input.consumed, input.size) else { throw StreamCodecError.cancelled }
                }
                var availableOut = outBuffer.count
                var nextOut: UnsafeMutablePointer<UInt8>? = outBuffer.bytes
                guard BrotliEncoderCompressStream(
                    state, ended ? BROTLI_OPERATION_FINISH : BROTLI_OPERATION_PROCESS,
                    &availableIn, &nextIn, &availableOut, &nextOut, nil) != 0
                else { throw StreamCodecError.library("brotli failed to compress") }
                try output.write(outBuffer.prefix(outBuffer.count - availableOut))
            }
        }
    }
}

extension BrotliCodec {
    /// The window brotli's command line compresses with (`DEFAULT_LGWIN` in
    /// its brotli.c): 16 MiB, or for a file the least that reaches across it.
    /// The library's own default, 4 MiB, packs a big tar 10 % larger.
    static func window(for input: StreamInput) -> UInt32 {
        guard input.knowsSize else { return 24 }
        var bits: UInt32 = 10
        // how far back a window of `bits` reaches: BROTLI_MAX_BACKWARD_LIMIT
        while (UInt64(1) << bits) - 16 < input.size && bits < 24 {
            bits += 1
        }
        return bits
    }
}

// MARK: - Zstandard

/// Meta's zstd. Frames one after the other decode as one stream, as the zstd
/// command line reads them; each frame written here carries its checksum.
enum ZstdCodec: StreamCodec {
    /// Every frame's content size added up, as the zstd tool writes it for a
    /// file; nil when a frame leaves it out.
    static func unpackedSize(of source: URL) -> Int64? {
        guard let data = try? Data(contentsOf: source, options: .alwaysMapped) else { return nil }
        return data.withUnsafeBytes { buffer -> Int64? in
            guard let base = buffer.baseAddress else { return nil }
            var offset = 0
            var total: UInt64 = 0
            while offset < buffer.count {
                let content = ZSTD_getFrameContentSize(base + offset, buffer.count - offset)
                // the two largest values: not stored, or not a frame
                guard content < UInt64.max - 1 else { return nil }
                let length = ZSTD_findFrameCompressedSize(base + offset, buffer.count - offset)
                guard ZSTD_isError(length) == 0, length > 0 else { return nil }
                total = total.addingClamped(content)
                offset += length
            }
            return Int64(clamping: total)
        }
    }

    static var version: String { String(cString: ZSTD_versionString()) }

    static let tarAliases: Set<String> = ["tzst"]

    static func decode(_ input: inout StreamInput, into output: StreamOutput?, progress: StreamProgress) throws {
        guard let context = ZSTD_createDCtx() else { throw StreamCodecError.library("zstd could not start") }
        defer { ZSTD_freeDCtx(context) }

        try withBuffers(ZSTD_DStreamInSize(), ZSTD_DStreamOutSize()) { inBuffer, outBuffer in
            // what the last call said is still to come: 0 once a frame is complete
            var pending = 1
            var sawAny = false
            func decodeStep(_ source: inout ZSTD_inBuffer) throws -> Int {
                var target = ZSTD_outBuffer(dst: outBuffer.baseAddress, size: outBuffer.count, pos: 0)
                let result = ZSTD_decompressStream(context, &target, &source)
                if ZSTD_isError(result) != 0 {
                    throw StreamCodecError.damaged(
                        ZSTD_getErrorCode(result) == ZSTD_error_checksum_wrong ? .checksum : .other)
                }
                try output?.write(outBuffer.prefix(target.pos))
                pending = result
                return target.pos
            }
            while true {
                let read = try input.read(into: inBuffer)
                guard read > 0 else { break }
                sawAny = true
                var source = ZSTD_inBuffer(src: inBuffer.baseAddress, size: read, pos: 0)
                while source.pos < source.size { _ = try decodeStep(&source) }
                guard progress(input.consumed, input.size) else { throw StreamCodecError.cancelled }
            }
            // what the decoder still holds once the file is read
            var empty = ZSTD_inBuffer(src: nil, size: 0, pos: 0)
            while pending != 0, try decodeStep(&empty) > 0 {}
            if !sawAny || pending != 0 { throw StreamCodecError.damaged(.endsEarly) }
        }
    }

    static func encode(_ input: inout StreamInput, into output: StreamOutput, level: Int, progress: StreamProgress) throws {
        guard let context = ZSTD_createCCtx() else { throw StreamCodecError.library("zstd could not start") }
        defer { ZSTD_freeCCtx(context) }
        // 7-Zip's levels in zstd's: Normal (5) is zstd's default, 3, and Ultra
        // (9) its highest without --ultra, 19
        let levels: [Int32] = [1, 1, 2, 2, 3, 3, 7, 12, 16, 19]
        for result in [
            ZSTD_CCtx_setParameter(context, ZSTD_c_compressionLevel, levels[level]),
            ZSTD_CCtx_setParameter(context, ZSTD_c_checksumFlag, 1),
            // a thread per core, as the zstd command line's -T0
            ZSTD_CCtx_setParameter(context, ZSTD_c_nbWorkers, Int32(ProcessInfo.processInfo.activeProcessorCount)),
            // the size in the frame header, as the zstd command line writes it
            // for a file; from a pipe, as `tar | zstd`, there is none
            // (ZSTD_CONTENTSIZE_UNKNOWN)
            ZSTD_CCtx_setPledgedSrcSize(context, input.knowsSize ? input.size : UInt64.max),
        ] where ZSTD_isError(result) != 0 {
            throw StreamCodecError.library(String(cString: ZSTD_getErrorName(result)))
        }

        try withBuffers(ZSTD_CStreamInSize(), ZSTD_CStreamOutSize()) { inBuffer, outBuffer in
            var last = false
            while !last {
                let read = try input.read(into: inBuffer)
                last = read < inBuffer.count
                var source = ZSTD_inBuffer(src: inBuffer.baseAddress, size: read, pos: 0)
                var finished = false
                while !finished {
                    var target = ZSTD_outBuffer(dst: outBuffer.baseAddress, size: outBuffer.count, pos: 0)
                    let left = ZSTD_compressStream2(context, &target, &source, last ? ZSTD_e_end : ZSTD_e_continue)
                    if ZSTD_isError(left) != 0 {
                        throw StreamCodecError.library(String(cString: ZSTD_getErrorName(left)))
                    }
                    try output.write(outBuffer.prefix(target.pos))
                    finished = last ? left == 0 : source.pos == source.size
                }
                guard progress(input.consumed, input.size) else { throw StreamCodecError.cancelled }
            }
        }
    }
}

// MARK: - LZ4

/// LZ4's own library, by Yann Collet. An .lz4 file is one LZ4 frame or several
/// one after another, each with the checksums its writer chose.
enum Lz4Codec: StreamCodec {
    static var version: String { String(cString: LZ4_versionString()) }

    static let tarAliases: Set<String> = ["tlz4"]

    static func decode(_ input: inout StreamInput, into output: StreamOutput?, progress: StreamProgress) throws {
        var context: OpaquePointer?
        guard LZ4F_isError(LZ4F_createDecompressionContext(&context, UInt32(LZ4F_VERSION))) == 0, let context else {
            throw StreamCodecError.library("lz4 could not start")
        }
        defer { LZ4F_freeDecompressionContext(context) }

        // room for a whole block, 4 MiB at most, so that every call gets on
        try withBuffers(chunkSize, 4 << 20) { inBuffer, outBuffer in
            // what the last call said is still to come: 0 once a frame is complete
            var pending = 1
            var sawAny = false
            func decodeStep(_ source: UnsafeRawPointer?, _ available: Int) throws -> (read: Int, written: Int) {
                var read = available
                var written = outBuffer.count
                let result = LZ4F_decompress(context, outBuffer.baseAddress, &written, source, &read, nil)
                if LZ4F_isError(result) != 0 {
                    let code = LZ4F_getErrorCode(result)
                    throw StreamCodecError.damaged(
                        code == LZ4F_ERROR_contentChecksum_invalid || code == LZ4F_ERROR_blockChecksum_invalid
                            ? .checksum : .other)
                }
                try output?.write(outBuffer.prefix(written))
                pending = result
                return (read, written)
            }
            while true {
                let read = try input.read(into: inBuffer)
                guard read > 0 else { break }
                sawAny = true
                var offset = 0
                while offset < read {
                    let step = try decodeStep(inBuffer.baseAddress! + offset, read - offset)
                    guard step.read > 0 || step.written > 0 else { throw StreamCodecError.damaged(.other) }
                    offset += step.read
                }
                guard progress(input.consumed, input.size) else { throw StreamCodecError.cancelled }
            }
            // what the decoder still holds once the file is read
            while pending != 0, try decodeStep(nil, 0).written > 0 {}
            if !sawAny || pending != 0 { throw StreamCodecError.damaged(.endsEarly) }
        }
    }

    /// One frame, laid out as the lz4 command line writes it: blocks of 4 MiB
    /// at most, each on its own, and the checksum of the content at the end.
    static func encode(_ input: inout StreamInput, into output: StreamOutput, level: Int, progress: StreamProgress) throws {
        var context: OpaquePointer?
        guard LZ4F_isError(LZ4F_createCompressionContext(&context, UInt32(LZ4F_VERSION))) == 0, let context else {
            throw StreamCodecError.library("lz4 could not start")
        }
        defer { LZ4F_freeCompressionContext(context) }
        // 7-Zip's levels in LZ4's: Normal (5) is the lz4 command line's default,
        // 1; below it LZ4 trades size for speed (`lz4 --fast`), and Ultra (9) is
        // its highest, 12
        let levels: [Int32] = [1, -3, -3, -1, -1, 1, 4, 9, 11, 12]
        var preferences = LZ4F_preferences_t()
        preferences.compressionLevel = levels[level]
        preferences.frameInfo.blockSizeID = LZ4F_max4MB
        preferences.frameInfo.blockMode = LZ4F_blockIndependent
        preferences.frameInfo.contentChecksumFlag = LZ4F_contentChecksumEnabled

        let outSize = max(LZ4F_compressBound(chunkSize, &preferences), Int(LZ4F_HEADER_SIZE_MAX))
        try withBuffers(chunkSize, outSize) { inBuffer, outBuffer in
            func check(_ result: Int) throws -> Int {
                guard LZ4F_isError(result) == 0 else {
                    throw StreamCodecError.library(String(cString: LZ4F_getErrorName(result)))
                }
                return result
            }
            try output.write(outBuffer.prefix(check(LZ4F_compressBegin(context, outBuffer.baseAddress, outSize, &preferences))))
            while true {
                let read = try input.read(into: inBuffer)
                if read > 0 {
                    try output.write(outBuffer.prefix(check(LZ4F_compressUpdate(
                        context, outBuffer.baseAddress, outSize, inBuffer.baseAddress, read, nil))))
                }
                guard progress(input.consumed, input.size) else { throw StreamCodecError.cancelled }
                if read < inBuffer.count { break }
            }
            try output.write(outBuffer.prefix(check(LZ4F_compressEnd(context, outBuffer.baseAddress, outSize, nil))))
        }
    }
}

// MARK: - lzip

/// lzlib, the lzip format's own library. A file of several members decodes
/// as one stream; each member carries its CRC and its size.
enum LzipCodec: StreamCodec {
    /// Every member's data size added up, read from the end: a member ends
    /// in its data size and its own size, which leads to the one before it.
    static func unpackedSize(of source: URL) -> Int64? {
        guard let data = try? Data(contentsOf: source, options: .alwaysMapped) else { return nil }
        var end = data.count
        var total: UInt64 = 0
        while end > 0 {
            // a header of 6 bytes, a trailer of 20
            guard end >= 26 else { return nil }
            let member = data.littleEndian64(at: end - 8)
            guard member >= 26, member <= UInt64(end) else { return nil }
            let start = end - Int(member)
            guard data[data.startIndex + start..<data.startIndex + start + 4] == Data("LZIP".utf8) else { return nil }
            total = total.addingClamped(data.littleEndian64(at: end - 16))
            end = start
        }
        return Int64(clamping: total)
    }

    static var version: String { String(cString: LZ_version()) }

    static let tarAliases: Set<String> = ["tlz"]

    static func decode(_ input: inout StreamInput, into output: StreamOutput?, progress: StreamProgress) throws {
        guard let decoder = LZ_decompress_open(), LZ_decompress_errno(decoder) == LZ_ok else {
            throw StreamCodecError.library("lzlib could not start")
        }
        defer { LZ_decompress_close(decoder) }

        try withBuffers { inBuffer, outBuffer in
            var ended = false
            while true {
                let room = min(inBuffer.count, Int(LZ_decompress_write_size(decoder)))
                if room > 0 && !ended {
                    let read = try input.read(into: UnsafeMutableRawBufferPointer(rebasing: inBuffer[..<room]))
                    if LZ_decompress_write(decoder, inBuffer.bytes, Int32(read)) < 0 { break }
                    if read < room {
                        ended = true
                        LZ_decompress_finish(decoder)
                    }
                    guard progress(input.consumed, input.size) else { throw StreamCodecError.cancelled }
                }
                let decoded = LZ_decompress_read(decoder, outBuffer.bytes, Int32(outBuffer.count))
                if decoded < 0 { break }
                try output?.write(outBuffer.prefix(Int(decoded)))
                if LZ_decompress_finished(decoder) == 1 { return }
            }
            switch LZ_decompress_errno(decoder) {
            case LZ_unexpected_eof: throw StreamCodecError.damaged(.endsEarly)
            case LZ_data_error: throw StreamCodecError.damaged(.checksum)
            default: throw StreamCodecError.damaged(.other)
            }
        }
    }

    /// Members as plzip cuts them, compressed at once, one per core, as many
    /// as memory allows: lzlib itself runs on one. A member is twice the
    /// dictionary, at least 1 MiB; each holds its CRC and its sizes.
    static func encode(_ input: inout StreamInput, into output: StreamOutput, level: Int, progress: StreamProgress) throws {
        try encode(&input, into: output, level: level, membersPerBatch: nil, progress: progress)
    }

    /// `membersPerBatch` is for the tests, whose batches must not depend on
    /// the cores and the memory of the Mac they run on.
    static func encode(_ source: URL, to destination: URL, level: Int, membersPerBatch: Int) throws {
        var input = try StreamInput(source)
        defer { input.close() }
        let output = try StreamOutput(destination)
        try encode(&input, into: output, level: level, membersPerBatch: membersPerBatch) { _, _ in true }
        try output.close()
    }

    private static func encode(
        _ input: inout StreamInput, into output: StreamOutput, level: Int, membersPerBatch: Int?,
        progress: StreamProgress
    ) throws {
        // lzip's own levels: dictionary size and match length limit, -0 to -9.
        // 7-Zip's Normal (5) is lzip's default, -6.
        let lzipLevel = [1, 1, 2, 3, 4, 6, 6, 7, 8, 9][level]
        let settings: [(dictionary: Int32, matchLength: Int32)] = [
            (65535, 16), (1 << 20, 5), (3 << 19, 6), (1 << 21, 8), (3 << 20, 12),
            (1 << 22, 20), (1 << 23, 36), (1 << 24, 68), (3 << 23, 132), (1 << 25, 273),
        ]
        let (dictionary, matchLength) = settings[lzipLevel]
        let memberSize = max(2 * Int(dictionary), 1 << 20)
        // lzlib's encoder takes about 11 times its dictionary; with the member
        // and what it becomes, a quarter of the memory at most
        let perMember = 11 * Int(dictionary) + 2 * memberSize
        let members = membersPerBatch ?? max(1, min(ProcessInfo.processInfo.activeProcessorCount,
                                                    Int(ProcessInfo.processInfo.physicalMemory / 4) / perMember))
        // each member's worker writes only its own slot: shared, unsafe,
        // without a race
        nonisolated(unsafe) let plain = UnsafeMutableRawBufferPointer.allocate(
            byteCount: members * memberSize, alignment: 16)
        nonisolated(unsafe) let packed = UnsafeMutableBufferPointer<[UInt8]?>.allocate(capacity: members)
        packed.initialize(repeating: nil)
        defer { plain.deallocate(); packed.deinitialize(); packed.deallocate() }

        var first = true
        while true {
            let read = try input.read(into: plain)
            // an empty file is one empty member
            let count = first ? max(1, (read + memberSize - 1) / memberSize) : (read + memberSize - 1) / memberSize
            first = false
            DispatchQueue.concurrentPerform(iterations: count) { i in
                let length = min(memberSize, read - i * memberSize)
                packed[i] = member(UnsafeRawBufferPointer(rebasing: plain[i * memberSize ..< i * memberSize + length]),
                                   dictionary: dictionary, matchLength: matchLength)
            }
            for i in 0..<count {
                guard let bytes = packed[i] else { throw StreamCodecError.library("lzlib failed to compress") }
                try bytes.withUnsafeBytes { try output.write($0) }
                packed[i] = nil
            }
            guard progress(input.consumed, input.size) else { throw StreamCodecError.cancelled }
            if read < plain.count { return }
        }
    }

    /// One lzip member of `data`, or nil when lzlib fails.
    private static func member(_ data: UnsafeRawBufferPointer, dictionary: Int32, matchLength: Int32) -> [UInt8]? {
        // as lzip does: no bigger a dictionary than what it holds
        let dictionary = max(min(dictionary, Int32(clamping: data.count)), LZ_min_dictionary_size())
        guard let encoder = LZ_compress_open(dictionary, matchLength, UInt64(Int64.max)),
              LZ_compress_errno(encoder) == LZ_ok else { return nil }
        defer { LZ_compress_close(encoder) }
        var bytes: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 1 << 16)
        var offset = 0
        var finished = false
        while true {
            let room = min(data.count - offset, Int(LZ_compress_write_size(encoder)))
            if room > 0 {
                guard LZ_compress_write(encoder, data.baseAddress!.assumingMemoryBound(to: UInt8.self) + offset,
                                        Int32(room)) >= 0 else { return nil }
                offset += room
            }
            if offset == data.count && !finished {
                LZ_compress_finish(encoder)
                finished = true
            }
            let encoded = LZ_compress_read(encoder, &chunk, Int32(chunk.count))
            guard encoded >= 0 else { return nil }
            bytes += chunk[..<Int(encoded)]
            if LZ_compress_finished(encoder) == 1 { return bytes }
        }
    }
}

// MARK: - Snappy

/// Google's snappy, in the framing format snzip, Keka and most tools write as
/// `.sz`: chunks of at most 64 KiB, each with the CRC-32C of what it holds,
/// compressed or stored as it is. The format has no end marker and no size:
/// a stream cut between two chunks reads as whole.
enum SnappyCodec: StreamCodec {
    static var version: String {
        let v = csnappy_version()
        return "\(v >> 16).\((v >> 8) & 0xFF).\(v & 0xFF)"
    }

    static let tarAliases: Set<String> = ["tsz", "tsnz"]

    /// The most one chunk holds, unpacked.
    private static let chunkData = 1 << 16

    /// The CRC-32C of `bytes`, masked as the format stores it.
    private static func maskedCRC(_ bytes: UnsafeRawBufferPointer) -> UInt32 {
        let crc = csnappy_crc32c(bytes.baseAddress, bytes.count)
        return ((crc >> 15) | (crc << 17)) &+ 0xA282_EAD8
    }

    static func decode(_ input: inout StreamInput, into output: StreamOutput?, progress: StreamProgress) throws {
        // room for a chunk's data: what 64 KiB compress to at worst
        try withBuffers(4 + snappy_max_compressed_length(chunkData), chunkData) { inBuffer, outBuffer in
            var first = true
            while true {
                let read = try input.read(into: UnsafeMutableRawBufferPointer(rebasing: inBuffer[..<4]))
                if read == 0 && !first { return }
                guard read == 4 else { throw StreamCodecError.damaged(.endsEarly) }
                let type = inBuffer[0]
                let length = Int(inBuffer[1]) | Int(inBuffer[2]) << 8 | Int(inBuffer[3]) << 16
                // a snappy stream starts with its identifier
                guard !first || type == 0xFF else { throw StreamCodecError.damaged(.other) }
                first = false
                switch type {
                case 0x00, 0x01, 0xFF:
                    guard length <= inBuffer.count, type == 0xFF ? length == 6 : length >= 4 else {
                        throw StreamCodecError.damaged(.other)
                    }
                    let body = UnsafeMutableRawBufferPointer(rebasing: inBuffer[..<length])
                    guard try input.read(into: body) == length else { throw StreamCodecError.damaged(.endsEarly) }
                    // the identifier again: streams put one after another
                    if type == 0xFF {
                        guard body.elementsEqual("sNaPpY".utf8) else { throw StreamCodecError.damaged(.other) }
                        break
                    }
                    let crc = UInt32(body[0]) | UInt32(body[1]) << 8 | UInt32(body[2]) << 16 | UInt32(body[3]) << 24
                    let payload = UnsafeRawBufferPointer(rebasing: body[4...])
                    var data = payload
                    if type == 0x00 {
                        // more than 64 KiB in one chunk is as damaged as the rest
                        var size = outBuffer.count
                        guard snappy_uncompress(
                            payload.baseAddress?.assumingMemoryBound(to: CChar.self), payload.count,
                            outBuffer.baseAddress?.assumingMemoryBound(to: CChar.self), &size) == SNAPPY_OK
                        else { throw StreamCodecError.damaged(.other) }
                        data = outBuffer.prefix(size)
                    } else if payload.count > chunkData {
                        throw StreamCodecError.damaged(.other)
                    }
                    guard maskedCRC(data) == crc else { throw StreamCodecError.damaged(.checksum) }
                    try output?.write(data)
                case 0x02...0x7F:
                    // reserved, not to be skipped: a later format than this one reads
                    throw StreamCodecError.damaged(.other)
                default:
                    // padding, and what may be skipped
                    var left = length
                    while left > 0 {
                        let piece = UnsafeMutableRawBufferPointer(rebasing: inBuffer[..<min(left, inBuffer.count)])
                        guard try input.read(into: piece) == piece.count else { throw StreamCodecError.damaged(.endsEarly) }
                        left -= piece.count
                    }
                }
                guard progress(input.consumed, input.size) else { throw StreamCodecError.cancelled }
            }
        }
    }

    /// Chunks of 64 KiB, each compressed unless that saves less than an
    /// eighth of it, as Go's snappy writes them: stored, it reads faster.
    static func encode(_ input: inout StreamInput, into output: StreamOutput, level: Int, progress: StreamProgress) throws {
        // snappy's two levels: 1, its default, and 2, smaller and slower, for
        // Maximum (7) and Ultra (9)
        let snappyLevel: Int32 = level >= 7 ? 2 : 1
        // the stream identifier: a chunk of type 0xFF holding "sNaPpY"
        let identifier: [UInt8] = [0xFF, 0x06, 0x00, 0x00, 0x73, 0x4E, 0x61, 0x50, 0x70, 0x59]
        try identifier.withUnsafeBytes { try output.write($0) }
        // the chunk's header and checksum, 8 bytes, then the data
        try withBuffers(chunkData, 8 + snappy_max_compressed_length(chunkData)) { inBuffer, outBuffer in
            while true {
                let read = try input.read(into: inBuffer)
                if read > 0 {
                    let data = inBuffer.prefix(read)
                    var size = outBuffer.count - 8
                    guard snappy_compress_with_level(
                        data.baseAddress?.assumingMemoryBound(to: CChar.self), read, snappyLevel,
                        (outBuffer.baseAddress! + 8).assumingMemoryBound(to: CChar.self), &size) == SNAPPY_OK
                    else { throw StreamCodecError.library("snappy failed to compress") }
                    let stored = size >= read - read / 8
                    let length = 4 + (stored ? read : size)
                    let crc = maskedCRC(data)
                    let header: [UInt8] = [
                        stored ? 0x01 : 0x00, UInt8(length & 0xFF), UInt8(length >> 8 & 0xFF), UInt8(length >> 16),
                        UInt8(crc & 0xFF), UInt8(crc >> 8 & 0xFF), UInt8(crc >> 16 & 0xFF), UInt8(crc >> 24),
                    ]
                    outBuffer.copyBytes(from: header)
                    if stored {
                        try output.write(outBuffer.prefix(8))
                        try output.write(data)
                    } else {
                        try output.write(outBuffer.prefix(8 + size))
                    }
                }
                guard progress(input.consumed, input.size) else { throw StreamCodecError.cancelled }
                if read < inBuffer.count { break }
            }
        }
    }
}
