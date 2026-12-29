//
//  SnappyEngineTests.swift
//  Modules
//
//  The Snappy engine: Google's snappy, in the framing format snzip and Keka
//  write as .sz. What it reads was written by snzip; what it writes is read
//  back by a decoder written here from snappy's two specifications, which
//  shares no code with the library or the engine.
//

import CryptoKit
import Foundation
import Testing
import CSnappy
@testable import Core

struct ReferenceSnappyError: Error, CustomStringConvertible {
    let description: String
}

/// The CRC-32C of `bytes`, a bit at a time, masked as snappy's framing format
/// stores it.
func referenceMaskedCRC32C<Bytes: Sequence<UInt8>>(_ bytes: Bytes) -> UInt32 {
    var crc: UInt32 = 0xFFFF_FFFF
    for byte in bytes {
        crc ^= UInt32(byte)
        for _ in 0..<8 { crc = crc & 1 != 0 ? (crc >> 1) ^ 0x82F6_3B78 : crc >> 1 }
    }
    crc = ~crc
    return ((crc >> 15) | (crc << 17)) &+ 0xA282_EAD8
}

/// A snappy framed stream, decoded by `framing_format.txt`: the stream
/// identifier first, then chunks, each checked against its CRC-32C.
func referenceSnappyDecode(_ file: Data) throws -> Data {
    let bytes = [UInt8](file)
    guard bytes.starts(with: [0xFF, 0x06, 0x00, 0x00] + Array("sNaPpY".utf8)) else {
        throw ReferenceSnappyError(description: "no stream identifier")
    }
    var out: [UInt8] = []
    var at = 0
    while at < bytes.count {
        guard at + 4 <= bytes.count else { throw ReferenceSnappyError(description: "a header cut short") }
        let type = bytes[at]
        let length = Int(bytes[at + 1]) | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3]) << 16
        at += 4
        guard at + length <= bytes.count else { throw ReferenceSnappyError(description: "a chunk cut short") }
        let body = Array(bytes[at..<at + length])
        at += length
        switch type {
        case 0x00, 0x01:
            guard body.count >= 4 else { throw ReferenceSnappyError(description: "no checksum") }
            let crc = UInt32(body[0]) | UInt32(body[1]) << 8 | UInt32(body[2]) << 16 | UInt32(body[3]) << 24
            let data = type == 0x00 ? try referenceSnappyBlock(Array(body[4...])) : Array(body[4...])
            guard data.count <= 65536 else { throw ReferenceSnappyError(description: "a chunk over 64 KiB") }
            guard referenceMaskedCRC32C(data) == crc else { throw ReferenceSnappyError(description: "checksum") }
            out += data
        case 0xFF:
            guard body == Array("sNaPpY".utf8) else { throw ReferenceSnappyError(description: "a bad identifier") }
        case 0x02...0x7F:
            throw ReferenceSnappyError(description: "reserved chunk \(type)")
        default:
            break
        }
    }
    return Data(out)
}

/// One snappy block, decoded by `format_description.txt`: its unpacked length
/// as a varint, then literals and copies.
func referenceSnappyBlock(_ block: [UInt8]) throws -> [UInt8] {
    let bad = ReferenceSnappyError(description: "a bad block")
    var at = 0
    var length = 0
    var shift = 0
    while true {
        guard at < block.count, shift < 35 else { throw bad }
        let byte = block[at]
        at += 1
        length |= Int(byte & 0x7F) << shift
        shift += 7
        if byte < 0x80 { break }
    }
    var out: [UInt8] = []
    out.reserveCapacity(length)
    func number(_ count: Int) throws -> Int {
        guard at + count <= block.count else { throw bad }
        defer { at += count }
        return (0..<count).reduce(0) { $0 | Int(block[at + $1]) << (8 * $1) }
    }
    while at < block.count {
        let tag = block[at]
        at += 1
        let count: Int
        let offset: Int
        switch tag & 3 {
        case 0:
            // a literal: up to 60 bytes long in the tag, longer in 1 to 4 bytes after it
            let upper = Int(tag >> 2)
            let n = upper < 60 ? upper + 1 : try number(upper - 59) + 1
            guard at + n <= block.count else { throw bad }
            out += block[at..<at + n]
            at += n
            continue
        case 1:
            count = Int(tag >> 2 & 7) + 4
            offset = Int(tag >> 5) << 8 | (try number(1))
        case 2:
            count = Int(tag >> 2) + 1
            offset = try number(2)
        default:
            count = Int(tag >> 2) + 1
            offset = try number(4)
        }
        guard offset > 0, offset <= out.count else { throw bad }
        // byte by byte: a copy may overlap what it writes
        for _ in 0..<count { out.append(out[out.count - offset]) }
    }
    guard out.count == length else { throw bad }
    return out
}

/// The chunks of a framed stream: their types and the size of what each holds.
private func chunks(of file: Data) -> [(type: UInt8, length: Int)] {
    let bytes = [UInt8](file)
    var result: [(UInt8, Int)] = []
    var at = 0
    while at + 4 <= bytes.count {
        let length = Int(bytes[at + 1]) | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3]) << 16
        result.append((bytes[at], length))
        at += 4 + length
    }
    return result
}

private func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

/// The fixtures' own tar: `defaultArchive.tar`, and `hello world.txt`.
private let defaultTarSHA256 = "94a495738884b163d15c364e66112b4995ee145596465e4521d34d9424c7e231"
private let helloWorldSHA256 = "03ba204e50d126e4674c005e04d82e84c21366780af1f43bd54a37816b6ab340"

extension AllCoreTests {
    @MainActor struct SnappyEngineTests {

        private func fixture(_ path: String) throws -> URL {
            let parts = path.split(separator: "/", maxSplits: 1).map(String.init)
            return try #require(Bundle.module.url(forResource: parts[0], withExtension: nil, subdirectory: "TestArchives"))
                .appendingPathComponent(parts[1])
        }

        /// The CRC-32C the hardware computes is RFC 3720's: its examples, and
        /// every length up to 100 bytes against the one computed a bit at a time.
        @Test func theCRC32CIsRFC3720s() {
            func crc(_ bytes: [UInt8]) -> UInt32 { bytes.withUnsafeBytes { csnappy_crc32c($0.baseAddress, $0.count) } }
            #expect(crc([UInt8](repeating: 0, count: 32)) == 0x8A91_36AA)
            #expect(crc([UInt8](repeating: 0xFF, count: 32)) == 0x62A8_AB43)
            #expect(crc(Array(0...31)) == 0x46DD_794E)
            #expect(crc(Array((0...31).reversed())) == 0x113F_DB5C)
            #expect(crc(Array("123456789".utf8)) == 0xE306_9283)
            let random = [UInt8](noise(bytes: 100))
            for length in 0...100 {
                let bytes = Array(random.prefix(length))
                let c = crc(bytes)
                #expect(((c >> 15) | (c << 17)) &+ 0xA282_EAD8 == referenceMaskedCRC32C(bytes), "\(length) bytes")
            }
        }

        /// Snappy files open with the Snappy engine, the only one there is.
        @Test func snappyFilesOpenWithTheSnappyEngine() {
            let catalog = ArchiveTypeCatalog()
            #expect(catalog.defaultEngine(for: "snappy") == .snappy)
            let store = ArchiveEngineConfigStore(catalog: catalog, defaults: isolatedDefaults())
            #expect(store.engineOptions(for: "snappy").map(\.id) == ["snappy"])
        }

        /// What snzip wrote decodes to what it compressed: a tar stored in one
        /// chunk, one in compressed and stored chunks, and a single file.
        @Test(.enabled(if: testArchivesAvailable), arguments: [
            ("defaultArchives/defaultArchive.tar.sz", defaultTarSHA256),
            ("snappy/framing_compressed.tar.sz", defaultTarSHA256),
            ("compressed/hello world.txt.sz", helloWorldSHA256),
        ])
        func snzipsFilesDecode(_ path: String, sha: String) throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let out = dir.appendingPathComponent("out")
            try SnappyCodec.decode(try fixture(path), to: out)
            #expect(sha256(try Data(contentsOf: out)) == sha)
        }

        /// A tar.sz opens to what its tar holds, and tests whole; an .sz to
        /// the one file inside.
        @Test(.enabled(if: testArchivesAvailable), arguments: [
            ("defaultArchives/defaultArchive.tar.sz", ["folder", "hello world.txt"]),
            ("snappy/framing_compressed.tar.sz", ["folder", "hello world.txt"]),
            ("compressed/hello world.txt.sz", ["hello world.txt"]),
        ])
        func aWindowOpensSnzipsFiles(_ path: String, names: [String]) async throws {
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            state.open(url: try fixture(path))
            try await state.openTask?.value
            #expect(state.error == nil, "\(state.error ?? "")")
            #expect(state.childItems?.map(\.name).sorted() == names)

            let result = try await ArchiveEngineType.snappy.makeEngine()
                .test(try fixture(path), passwordResolver: { _ in nil }, onProgress: nil)
            #expect(result.damagedEntries.isEmpty && result.archiveDamage == nil, "\(result)")
        }

        /// What the engine writes, the reference decodes to the same bytes, in
        /// chunks of 64 KiB at most: compressed where that saves an eighth,
        /// stored where it doesn't, as noise doesn't. At both levels.
        @Test(arguments: [5, 9])
        func whatItWritesTheReferenceReads(level: Int) throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            // text, noise, then text that ends mid-chunk
            let plain = sampleText(bytes: 200_000) + noise(bytes: 150_000) + sampleText(bytes: 70_001)
            let source = dir.appendingPathComponent("plain")
            try plain.write(to: source)
            let archive = dir.appendingPathComponent("plain.sz")
            try SnappyCodec.encode(source, to: archive, level: level)

            let written = try Data(contentsOf: archive)
            #expect(try referenceSnappyDecode(written) == plain)
            let out = dir.appendingPathComponent("out")
            try SnappyCodec.decode(archive, to: out)
            #expect(try Data(contentsOf: out) == plain)

            let found = chunks(of: written)
            #expect(found.first.map { $0.type == 0xFF && $0.length == 6 } == true)
            let data = found.dropFirst()
            #expect(data.allSatisfy { $0.type <= 1 && $0.length <= 4 + 76_490 })
            #expect(data.count == (plain.count + 65535) / 65536)
            #expect(data.contains { $0.type == 0x00 }, "nothing compressed")
            #expect(data.contains { $0.type == 0x01 }, "noise compressed")
        }

        /// Level 2, Ultra, packs text smaller than snappy's default.
        @Test func ultraPacksSmaller() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("text")
            try sampleText(bytes: 500_000).write(to: source)
            var sizes: [Int] = []
            for level in [5, 9] {
                let archive = dir.appendingPathComponent("\(level).sz")
                try SnappyCodec.encode(source, to: archive, level: level)
                sizes.append(try Data(contentsOf: archive).count)
            }
            #expect(sizes[1] < sizes[0], "\(sizes)")
        }

        /// An empty file is the stream identifier alone, and decodes to nothing.
        @Test func anEmptyFileIsTheIdentifierAlone() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("empty")
            try Data().write(to: source)
            let archive = dir.appendingPathComponent("empty.sz")
            try SnappyCodec.encode(source, to: archive, level: 5)
            #expect(try Data(contentsOf: archive) == Data([0xFF, 0x06, 0x00, 0x00] + Array("sNaPpY".utf8)))
            let out = dir.appendingPathComponent("out")
            try SnappyCodec.decode(archive, to: out)
            #expect(try Data(contentsOf: out).isEmpty)
        }

        /// What a reader skips, it skips: padding, a chunk it may skip, and the
        /// identifier again, as streams put one after another have it.
        @Test func skippableChunksAreSkipped() throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let plain = sampleText(bytes: 100_000)
            let source = dir.appendingPathComponent("plain")
            try plain.write(to: source)
            let archive = dir.appendingPathComponent("plain.sz")
            try SnappyCodec.encode(source, to: archive, level: 5)
            var bytes = try Data(contentsOf: archive)
            let identifier = Data([0xFF, 0x06, 0x00, 0x00] + Array("sNaPpY".utf8))
            let padding = Data([0xFE, 0x10, 0x00, 0x00] + [UInt8](repeating: 0, count: 16))
            let skippable = Data([0x80, 0x03, 0x00, 0x00, 1, 2, 3])
            bytes.insert(contentsOf: padding + skippable + identifier, at: identifier.count)
            bytes += padding
            try bytes.write(to: archive)

            let out = dir.appendingPathComponent("out")
            try SnappyCodec.decode(archive, to: out)
            #expect(try Data(contentsOf: out) == plain)
        }

        /// A damaged snappy file says how: a checksum that doesn't match, a
        /// chunk cut off, a chunk only a later format knows, no identifier.
        @Test(arguments: [
            ("checksum", ArchiveDamage.checksum), ("cut", .endsEarly), ("reserved", .other), ("identifier", .other),
        ])
        func aDamagedSnappyFileSaysSo(_ damage: String, as expected: ArchiveDamage) throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("plain")
            try (sampleText(bytes: 100_000) + noise(bytes: 70_000)).write(to: source)
            let archive = dir.appendingPathComponent("plain.sz")
            try SnappyCodec.encode(source, to: archive, level: 5)
            var bytes = try Data(contentsOf: archive)
            switch damage {
            // the last byte is data of the stored noise chunk at the end
            case "checksum": bytes[bytes.count - 1] ^= 0xFF
            case "cut": bytes.removeLast(1000)
            case "reserved": bytes += Data([0x02, 0x01, 0x00, 0x00, 0x00])
            default: bytes[4] = UInt8(ascii: "x")
            }
            try bytes.write(to: archive)

            let out = dir.appendingPathComponent("out")
            let error = #expect(throws: StreamCodecError.self) { try SnappyCodec.decode(archive, to: out) }
            guard case .damaged(let found)? = error else { Issue.record("\(String(describing: error))"); return }
            #expect(found == expected)
            #expect(!FileManager.default.fileExists(atPath: out.path), "what failed was kept")
        }

        /// A byte changed in a compressed chunk is damage, whichever way it shows.
        @Test func aChangedCompressedChunkIsDamage() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("plain.tar")
            try sampleText(bytes: 100_000).write(to: source)
            let archive = dir.appendingPathComponent("plain.tar.sz")
            try SnappyCodec.encode(source, to: archive, level: 5)
            var bytes = try Data(contentsOf: archive)
            #expect(chunks(of: bytes)[1].type == 0x00)
            bytes[40] ^= 0x55
            try bytes.write(to: archive)

            let result = try await ArchiveEngineType.snappy.makeEngine().test(archive, passwordResolver: { _ in nil }, onProgress: nil)
            #expect(result.damagedEntries == ["plain.tar"])
        }
    }
}
