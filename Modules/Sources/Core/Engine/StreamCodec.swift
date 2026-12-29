//
//  StreamCodec.swift
//  Modules
//
//  One compressed stream, from one library: what a .br, .zst, .lz4 or .lz file
//  is. Each codec is the door to its library — Google's brotli, Meta's zstd,
//  LZ4's own, the lzip format's own lzlib — and an engine of its own
//  (`ArchiveStreamEngine`).
//

import CBrotli
import CLz4
import CLzlib
import CZstd
import Foundation

/// Bytes of the input read so far, of how many. Returns `false` to stop.
typealias StreamProgress = @Sendable (_ done: UInt64, _ total: UInt64) -> Bool

enum StreamCodecError: Error {
    /// The stream does not decode: cut short, a checksum that fails, or bytes
    /// that make no sense to the library.
    case damaged(ArchiveDamage)
    case cancelled
    /// The stream is encrypted, and MacPacker takes no password for its format.
    case locked
    /// The library refused, for a reason of its own (memory, a parameter).
    case library(String)
    /// The stream is compressed with a method the library was built without,
    /// which it names.
    case unsupportedMethod(String)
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

/// A file read front to back in chunks.
struct StreamInput {
    private let fd: Int32
    let size: UInt64
    private(set) var consumed: UInt64 = 0

    init(_ url: URL) throws {
        fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { throw CocoaError.error(.fileReadNoSuchFile, url: url) }
        var status = stat()
        size = fstat(fd, &status) == 0 ? UInt64(max(status.st_size, 0)) : 0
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
                total += content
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
            // the size in the frame header, as the zstd command line writes it
            ZSTD_CCtx_setPledgedSrcSize(context, input.size),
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
            total += data.littleEndian64(at: end - 16)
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

    static func encode(_ input: inout StreamInput, into output: StreamOutput, level: Int, progress: StreamProgress) throws {
        // lzip's own levels: dictionary size and match length limit, -0 to -9.
        // 7-Zip's Normal (5) is lzip's default, -6.
        let lzipLevel = [1, 1, 2, 3, 4, 6, 6, 7, 8, 9][level]
        let settings: [(dictionary: Int32, matchLength: Int32)] = [
            (65535, 16), (1 << 20, 5), (3 << 19, 6), (1 << 21, 8), (3 << 20, 12),
            (1 << 22, 20), (1 << 23, 36), (1 << 24, 68), (3 << 23, 132), (1 << 25, 273),
        ]
        var (dictionary, matchLength) = settings[lzipLevel]
        // as lzip does: no bigger a dictionary than the file
        if input.size < UInt64(dictionary) {
            dictionary = max(Int32(input.size), LZ_min_dictionary_size())
        }
        guard let encoder = LZ_compress_open(dictionary, matchLength, UInt64(Int64.max)),
              LZ_compress_errno(encoder) == LZ_ok else {
            throw StreamCodecError.library("lzlib could not start")
        }
        defer { LZ_compress_close(encoder) }

        try withBuffers { inBuffer, outBuffer in
            var ended = false
            while true {
                let room = min(inBuffer.count, Int(LZ_compress_write_size(encoder)))
                if room > 0 && !ended {
                    let read = try input.read(into: UnsafeMutableRawBufferPointer(rebasing: inBuffer[..<room]))
                    guard LZ_compress_write(encoder, inBuffer.bytes, Int32(read)) >= 0 else {
                        throw StreamCodecError.library("lzlib failed to compress")
                    }
                    if read < room {
                        ended = true
                        LZ_compress_finish(encoder)
                    }
                    guard progress(input.consumed, input.size) else { throw StreamCodecError.cancelled }
                }
                let encoded = LZ_compress_read(encoder, outBuffer.bytes, Int32(outBuffer.count))
                guard encoded >= 0 else { throw StreamCodecError.library("lzlib failed to compress") }
                try output.write(outBuffer.prefix(Int(encoded)))
                if LZ_compress_finished(encoder) == 1 { return }
            }
        }
    }
}
