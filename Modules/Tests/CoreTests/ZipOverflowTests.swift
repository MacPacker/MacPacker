//
//  ZipOverflowTests.swift
//  Modules
//
//  Tests modulo-2^32 header recovery for classic (non-Zip64) zip archives
//  larger than 4 GiB using sparse virtual byte maps so CI runs in milliseconds
//  without writing multi-gigabyte files to disk.
//

import Foundation
import Swift7zip
import Testing
@testable import Core

extension AllCoreTests {

    struct ZipOverflowTests {

        private struct SparseBytes {
            struct Chunk {
                let offset: UInt64
                let data: [UInt8]
            }

            let totalSize: UInt64
            private(set) var chunks: [Chunk] = []

            mutating func write(_ offset: UInt64, _ bytes: [UInt8]) {
                chunks.append(Chunk(offset: offset, data: bytes))
            }

            func read(offset: UInt64, into buffer: UnsafeMutableBufferPointer<UInt8>) -> Bool {
                guard offset <= totalSize, UInt64(buffer.count) <= totalSize - offset else {
                    return false
                }
                // Default fill is zeros (representing huge stored payloads).
                buffer.initialize(repeating: 0)
                let reqEnd = offset + UInt64(buffer.count)
                for chunk in chunks {
                    let chunkEnd = chunk.offset + UInt64(chunk.data.count)
                    let start = max(offset, chunk.offset)
                    let end = min(reqEnd, chunkEnd)
                    if start < end {
                        let dstStart = Int(start - offset)
                        let srcStart = Int(start - chunk.offset)
                        let len = Int(end - start)
                        for i in 0..<len {
                            buffer[dstStart + i] = chunk.data[srcStart + i]
                        }
                    }
                }
                return true
            }
        }

        private struct Spec {
            let name: String
            let size: UInt64
            let method: UInt16
            let crc: UInt32
            let withDataDescriptor: Bool
            let ddHasSignature: Bool
            let localCrcOverride: UInt32?
            let localNameOverride: String?
            let includeZip64Extra: Bool

            init(
                name: String,
                size: UInt64,
                method: UInt16 = 0,
                crc: UInt32 = 0x12345678,
                withDataDescriptor: Bool = false,
                ddHasSignature: Bool = true,
                localCrcOverride: UInt32? = nil,
                localNameOverride: String? = nil,
                includeZip64Extra: Bool = false
            ) {
                self.name = name
                self.size = size
                self.method = method
                self.crc = crc
                self.withDataDescriptor = withDataDescriptor
                self.ddHasSignature = ddHasSignature
                self.localCrcOverride = localCrcOverride
                self.localNameOverride = localNameOverride
                self.includeZip64Extra = includeZip64Extra
            }
        }

        private func le16(_ v: UInt16) -> [UInt8] {
            [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]
        }

        private func le32(_ v: UInt32) -> [UInt8] {
            [
                UInt8(v & 0xFF),
                UInt8((v >> 8) & 0xFF),
                UInt8((v >> 16) & 0xFF),
                UInt8((v >> 24) & 0xFF),
            ]
        }

        private func le64(_ v: UInt64) -> [UInt8] {
            (0..<8).map { UInt8((v >> (UInt64($0) * 8)) & 0xFF) }
        }

        private func buildVirtualZip(
            _ specs: [Spec],
            thisDisk: UInt16 = 0,
            comment: [UInt8] = [],
            includeZip64Locator: Bool = false,
            cdSignatureOverride: UInt32? = nil,
            trailingGarbageBeforeCD: UInt64 = 0,
            cdOffsetOverride: UInt32? = nil
        ) -> SparseBytes {
            var writes: [(UInt64, [UInt8])] = []
            var cdRecords: [(spec: Spec, lhOffset: UInt64, size32: UInt32)] = []
            var cursor: UInt64 = 0

            for spec in specs {
                let lhOffset = cursor
                let nameBytes = Array(spec.name.utf8)
                let localNameBytes = Array((spec.localNameOverride ?? spec.name).utf8)
                let size32 = UInt32(truncatingIfNeeded: spec.size)
                let flags: UInt16 = spec.withDataDescriptor ? 0x0008 : 0x0000
                let extra: [UInt8] = spec.includeZip64Extra
                    ? le16(0x0001) + le16(16) + le64(spec.size) + le64(spec.size)
                    : []

                var lh: [UInt8] = []
                lh += le32(0x04034B50)
                lh += le16(20)
                lh += le16(flags)
                lh += le16(spec.method)
                lh += le16(0) + le16(0x5421)
                lh += le32(spec.withDataDescriptor ? 0 : (spec.localCrcOverride ?? spec.crc))
                lh += le32(spec.withDataDescriptor ? 0 : size32)
                lh += le32(spec.withDataDescriptor ? 0 : size32)
                lh += le16(UInt16(localNameBytes.count))
                lh += le16(UInt16(extra.count))
                lh += localNameBytes
                lh += extra
                writes.append((lhOffset, lh))
                cursor += UInt64(lh.count) + spec.size

                if spec.withDataDescriptor {
                    var dd: [UInt8] = []
                    if spec.ddHasSignature { dd += le32(0x08074B50) }
                    dd += le32(spec.crc)
                    dd += le32(size32)
                    dd += le32(size32)
                    writes.append((cursor, dd))
                    cursor += UInt64(dd.count)
                }

                cdRecords.append((spec, lhOffset, size32))
            }

            cursor += trailingGarbageBeforeCD
            let cdOffset = cursor
            var cdBytes: [UInt8] = []
            for rec in cdRecords {
                let nameBytes = Array(rec.spec.name.utf8)
                let flags: UInt16 = rec.spec.withDataDescriptor ? 0x0008 : 0x0000
                cdBytes += le32(cdSignatureOverride ?? 0x02014B50)
                cdBytes += le16(20) + le16(20)
                cdBytes += le16(flags)
                cdBytes += le16(rec.spec.method)
                cdBytes += le16(0) + le16(0x5421)
                cdBytes += le32(rec.spec.crc)
                cdBytes += le32(rec.size32)
                cdBytes += le32(rec.size32)
                cdBytes += le16(UInt16(nameBytes.count))
                cdBytes += le16(0) + le16(0)
                cdBytes += le16(0) + le16(0)
                cdBytes += le32(0)
                cdBytes += le32(UInt32(truncatingIfNeeded: rec.lhOffset))
                cdBytes += nameBytes
            }
            writes.append((cdOffset, cdBytes))
            cursor += UInt64(cdBytes.count)

            if includeZip64Locator {
                var loc: [UInt8] = []
                loc += le32(0x07064B50)
                loc += le32(0)
                loc += le64(cdOffset)
                loc += le32(1)
                writes.append((cursor, loc))
                cursor += UInt64(loc.count)
            }

            var eocd: [UInt8] = []
            eocd += le32(0x06054B50)
            eocd += le16(thisDisk)
            eocd += le16(thisDisk)
            eocd += le16(UInt16(truncatingIfNeeded: cdRecords.count))
            eocd += le16(UInt16(truncatingIfNeeded: cdRecords.count))
            eocd += le32(UInt32(truncatingIfNeeded: cdBytes.count))
            eocd += le32(cdOffsetOverride ?? UInt32(truncatingIfNeeded: cdOffset))
            eocd += le16(UInt16(comment.count))
            eocd += comment
            writes.append((cursor, eocd))
            cursor += UInt64(eocd.count)

            var sparse = SparseBytes(totalSize: cursor)
            for (offset, data) in writes {
                sparse.write(offset, data)
            }
            return sparse
        }

        private func plan(_ zip: SparseBytes) -> [SevenZipArchive.ZipOverflowEntry]? {
            SevenZipArchive.planZipOverflowRepair(fileSize: zip.totalSize) { offset, buf in
                zip.read(offset: offset, into: buf)
            }
        }

        /// Case B: single >4 GiB stored entry with wrapped 32-bit size + entry past 4 GiB.
        @Test func recoversSingleEntryOver4GiBWithoutZip64() throws {
            let huge: UInt64 = 4_300_000_000
            let after: UInt64 = 1_408
            let zip = buildVirtualZip([
                Spec(name: "huge.bin", size: huge, crc: 0x47289C63),
                Spec(name: "after4gb.txt", size: after, crc: 0x8F4D981C),
            ])

            let repaired = try #require(plan(zip))
            #expect(repaired.count == 2)
            #expect(repaired[0].compressedSize == huge)
            #expect(repaired[0].uncompressedSize == huge)
            #expect(repaired[0].localHeaderOffset == 0)
            #expect(repaired[0].virtualLocalHeaderOffset == 0)

            let expectedAfterRaw = UInt64(30 + "huge.bin".utf8.count) + huge
            #expect(repaired[1].compressedSize == after)
            #expect(repaired[1].uncompressedSize == after)
            #expect(repaired[1].localHeaderOffset == expectedAfterRaw)
            // +20 bytes for Zip64 extra field synthesized on huge.bin's local header
            #expect(repaired[1].virtualLocalHeaderOffset == expectedAfterRaw + 20)
        }

        /// Case B with data descriptor (16-byte with PK\x07\x08 signature).
        @Test func recoversSingleEntryOver4GiBWithSignedDataDescriptor() throws {
            let huge: UInt64 = 4_300_000_000
            let after: UInt64 = 1_408
            let zip = buildVirtualZip([
                Spec(name: "huge.bin", size: huge, withDataDescriptor: true, ddHasSignature: true),
                Spec(name: "after4gb.txt", size: after),
            ])

            let repaired = try #require(plan(zip))
            #expect(repaired.count == 2)
            #expect(repaired[0].compressedSize == huge)
            #expect(repaired[0].uncompressedSize == huge)
            #expect(repaired[1].compressedSize == after)
            // +20 for Zip64 local extra +8 for expanding 16-byte DD to 24-byte Zip64 DD
            #expect(repaired[1].virtualLocalHeaderOffset == repaired[1].localHeaderOffset + 28)
        }

        /// Case B with unsigned 12-byte data descriptor (no PK\x07\x08 signature).
        @Test func recoversSingleEntryOver4GiBWithUnsignedDataDescriptor() throws {
            let huge: UInt64 = 4_300_000_000
            let after: UInt64 = 512
            let zip = buildVirtualZip([
                Spec(name: "huge.bin", size: huge, withDataDescriptor: true, ddHasSignature: false),
                Spec(name: "after4gb.txt", size: after),
            ])

            let repaired = try #require(plan(zip))
            #expect(repaired.count == 2)
            #expect(repaired[0].compressedSize == huge)
            // +20 for Zip64 local extra +12 for expanding 12-byte DD to 24-byte Zip64 DD
            #expect(repaired[1].virtualLocalHeaderOffset == repaired[1].localHeaderOffset + 32)
        }

        /// Entry >8 GiB wraps modulo 2^32 twice (k = 2).
        @Test func recoversEntryWrappingTwiceOver8GiB() throws {
            let huge: UInt64 = 8_600_000_000
            let zip = buildVirtualZip([
                Spec(name: "giant.bin", size: huge),
                Spec(name: "tail.txt", size: 64),
            ])

            let repaired = try #require(plan(zip))
            #expect(repaired.count == 2)
            #expect(repaired[0].compressedSize == huge)
            #expect(repaired[0].uncompressedSize == huge)
            #expect(repaired[1].compressedSize == 64)
        }

        /// Decoy PK\x05\x06 bytes inside the archive comment must not hide the real EOCD.
        @Test func ignoresDecoyEocdInComment() throws {
            let huge: UInt64 = 4_300_000_000
            let decoy: [UInt8] = [0x50, 0x4B, 0x05, 0x06] + Array(repeating: 0, count: 18)
            let zip = buildVirtualZip([
                Spec(name: "huge.bin", size: huge),
                Spec(name: "after.txt", size: 32),
            ], comment: decoy)

            let repaired = try #require(plan(zip))
            #expect(repaired.count == 2)
            #expect(repaired[0].compressedSize == huge)
        }

        /// Case A: multiple <4 GiB entries crossing 4 GiB need no stream wrapper
        /// because 7-Zip already recovers wrapped offsets via Overflow32bit.
        @Test func leavesMultiEntryOffsetOnlyWrapToSevenZip() {
            let zip = buildVirtualZip([
                Spec(name: "part1.bin", size: 2_150_000_000),
                Spec(name: "part2.bin", size: 2_150_000_000),
                Spec(name: "after4gb.txt", size: 1_408),
            ])
            #expect(plan(zip) == nil)
        }

        @Test func ignoresNormalZipUnder4GiB() {
            let zip = buildVirtualZip([
                Spec(name: "small.txt", size: 128),
            ])
            #expect(plan(zip) == nil)
        }

        @Test func ignoresGenuineZip64Archive() {
            let zip = buildVirtualZip([
                Spec(name: "huge.bin", size: 4_300_000_000, includeZip64Extra: true),
            ], includeZip64Locator: true)
            #expect(plan(zip) == nil)
        }

        @Test func ignoresSpannedMultiDiskArchive() {
            let zip = buildVirtualZip([
                Spec(name: "huge.bin", size: 4_300_000_000),
            ], thisDisk: 1)
            #expect(plan(zip) == nil)
        }

        @Test func rejectsCorruptCentralDirectorySignature() {
            let zip = buildVirtualZip([
                Spec(name: "huge.bin", size: 4_300_000_000),
            ], cdSignatureOverride: 0xDEADBEEF)
            #expect(plan(zip) == nil)
        }

        @Test func rejectsNonMultipleOf4GiBGap() {
            let zip = buildVirtualZip([
                Spec(name: "huge.bin", size: 4_300_000_000),
            ], trailingGarbageBeforeCD: 17)
            #expect(plan(zip) == nil)
        }

        @Test func rejectsLocalHeaderCrcMismatch() {
            let zip = buildVirtualZip([
                Spec(name: "huge.bin", size: 4_300_000_000, crc: 0x11111111, localCrcOverride: 0x22222222),
            ])
            #expect(plan(zip) == nil)
        }

        @Test func rejectsLocalHeaderNameMismatch() {
            let zip = buildVirtualZip([
                Spec(name: "huge.bin", size: 4_300_000_000, localNameOverride: "evil.bin"),
            ])
            #expect(plan(zip) == nil)
        }

        @Test func rejectsWrappedDeflateEntryWhoseUncompressedSizeIsUnknown() {
            let zip = buildVirtualZip([
                Spec(name: "huge.bin", size: 4_300_000_000, method: 8),
                Spec(name: "after.txt", size: 64),
            ])
            #expect(plan(zip) == nil)
        }
    }
}
