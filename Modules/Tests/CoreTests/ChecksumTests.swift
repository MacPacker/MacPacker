//
//  ChecksumTests.swift
//  Modules
//
//  Checksums of files on disk, and checking them against a pasted text (#233).
//  Every expected value comes from the system's own tools: `crc32`, `md5 -q`,
//  `shasum -a 1`, `-a 256` and `-a 512` on the same bytes.
//

import Foundation
import Testing
@testable import Core

extension AllCoreTests {
    @MainActor struct ChecksumTests {

        private static let fox = Data("The quick brown fox jumps over the lazy dog".utf8)
        private static let foxChecksums = FileChecksums(values: [
            .crc32: "414fa339",
            .md5: "9e107d9d372bb6826bd81d3542a419d6",
            .sha1: "2fd4e1c67a2d28fced849ee1bb76e7391b93eb12",
            .sha256: "d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592",
            .sha512: "07e547d9586f6a73f73fbac0435ed76951218fb7d0c8d788a309d785436bbb64"
                + "2e93a252a954f23912547d1e8a3b5ed6e1bfd7097821233fa0538f3db854fee6",
        ])

        private func file(_ name: String, _ data: Data) throws -> URL {
            let folder = FileManager.default.temporaryDirectory
                .appending(component: "ChecksumTests-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(component: name)
            try data.write(to: url)
            return url
        }

        /// 10,040,000 bytes: read in three parts, the last one short.
        private func patternFile() throws -> URL {
            let block = Data(0...250)
            var data = Data(capacity: block.count * 40_000)
            for _ in 0..<40_000 { data.append(block) }
            return try file("pattern.bin", data)
        }

        @Test("A file's checksums are the ones the system's tools compute")
        func checksumsOfAFile() async throws {
            #expect(try await FileChecksums.of(file("fox.txt", Self.fox)) == Self.foxChecksums)
        }

        @Test("An empty file has the checksums of nothing")
        func emptyFile() async throws {
            #expect(try await FileChecksums.of(file("empty", Data())) == FileChecksums(values: [
                .crc32: "00000000",
                .md5: "d41d8cd98f00b204e9800998ecf8427e",
                .sha1: "da39a3ee5e6b4b0d3255bfef95601890afd80709",
                .sha256: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
                .sha512: "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce"
                    + "47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e",
            ]))
        }

        @Test("A file read in parts gives the checksums of the whole, and its progress ends at 1")
        func fileReadInParts() async throws {
            let reported = Reported()
            let checksums = try await FileChecksums.of(patternFile()) { await reported.add($0) }
            #expect(checksums == FileChecksums(values: [
                .crc32: "bfd7b373",
                .md5: "258b803768d254eb8c138c8b234a3475",
                .sha1: "79fa4df5a27dd0aa89c70a0d4dbb2f256fd42dd0",
                .sha256: "67132c7357fa21d2d61eb41a5a524a2e9a05e2a0b5ee0b955d235e57e1ed3e8e",
                .sha512: "6f17a072207ac472bd4a80514c6059364b3a9ad88096420350bb8c47bb35527d"
                    + "41bad1a95c3d7efea4bbc9b358f66a403ebd45d1b387caedac24dd10e5076ba5",
            ]))
            let parts = await reported.parts
            #expect(parts.count == 3)
            #expect(parts == parts.sorted())
            #expect(parts.last == 1)
        }

        @Test("Reading stops when its task is cancelled")
        func cancelledRead() async throws {
            let url = try patternFile()
            let read = Task { try await FileChecksums.of(url) }
            read.cancel()
            await #expect(throws: CancellationError.self) { try await read.value }
        }

        @Test("A text holds one of the file's checksums, in either case, among anything else", arguments: [
            ("d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592", FileChecksums.Kind.sha256),
            ("  D7A8FBB307D7809469CA9ABCB0082E4F8D5651E46D3CDB762D02D0BF37C9E592\n", .sha256),
            ("SHA256 (fox.txt) = d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592", .sha256),
            ("""
            0000000000000000000000000000000000000000000000000000000000000000  other.iso
            d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592 *fox.txt
            """, .sha256),
            ("sha1:2fd4e1c67a2d28fced849ee1bb76e7391b93eb12", .sha1),
            ("MD5: 9E107D9D372BB6826BD81D3542A419D6", .md5),
            ("CRC32 0x414FA339", .crc32),
            ("SHA2-256(fox.txt)= d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592", .sha256),
            ("SHA512 (fox.txt) = 07e547d9586f6a73f73fbac0435ed76951218fb7d0c8d788a309d785436bbb64"
                + "2e93a252a954f23912547d1e8a3b5ed6e1bfd7097821233fa0538f3db854fee6", .sha512),
        ])
        func textHoldsAChecksum(text: String, kind: FileChecksums.Kind) {
            #expect(Self.foxChecksums.verdict(on: text, name: "fox.txt") == .matches(kind))
        }

        @Test("A checksum of something else doesn't match", arguments: [
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
            "d41d8cd98f00b204e9800998ecf8427e",
            // a different file's in a SHA256SUMS
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  fox.txt",
            // a SHA-512 of something else
            String(repeating: "ab", count: 64),
        ])
        func checksumOfSomethingElse(text: String) {
            #expect(Self.foxChecksums.verdict(on: text, name: "fox.txt") == .noMatch)
        }

        @Test("A text without a checksum of these kinds has nothing to compare", arguments: [
            "",
            "Download fox.txt",
            // SHA-384, which isn't computed
            String(repeating: "ab", count: 48),
            // the file's SHA-256 inside a longer run of hex digits isn't it
            "d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e5920",
        ])
        func nothingToCompare(text: String) {
            #expect(Self.foxChecksums.verdict(on: text, name: "fox.txt") == .nothingToCompare)
        }

        @Test("A file is checked against the checksums meant for it: not hex digits in a name, not another file's line", arguments: [
            // the file's CRC-32 in a name, beside a SHA-256 that isn't the file's
            "SHA256 (414fa339.txt) = 0000000000000000000000000000000000000000000000000000000000000000",
            "Show [414FA339].mkv  SHA-256: 0000000000000000000000000000000000000000000000000000000000000000",
            // the file's SHA-256 on another file's line, a wrong one on its own
            """
            0000000000000000000000000000000000000000000000000000000000000000  fox.txt
            d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592  other.iso
            """,
        ])
        func checksumMeantForSomethingElse(text: String) async throws {
            let state = ChecksumsState(files: [try file("fox.txt", Self.fox)], expected: text)
            await state.start().value
            #expect(state.verdict(for: state.rows[0]) == .noMatch)
        }

        @Test("A file renamed since its list was written is checked against all of the list")
        func renamedFile() async throws {
            let state = ChecksumsState(
                files: [try file("fox (1).txt", Self.fox)],
                expected: "d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592  fox.txt"
            )
            await state.start().value
            #expect(state.verdict(for: state.rows[0]) == .matches(.sha256))
        }

        @Test("The window's files are read one by one; one that can't be read doesn't stop the rest")
        func stateReadsEveryFile() async throws {
            let fox = try file("fox.txt", Self.fox)
            let missing = fox.deletingLastPathComponent().appending(component: "missing.txt")
            let empty = try file("empty", Data())
            let state = ChecksumsState(files: [fox, missing, empty], expected: Self.foxChecksums.values[.sha256])

            await state.start().value

            #expect(state.rows.map(\.url) == [fox, missing, empty])
            #expect(state.rows[0].status == .done(Self.foxChecksums))
            #expect(state.rows[1].status == .failed)
            #expect(state.verdict(for: state.rows[0]) == .matches(.sha256))
            #expect(state.verdict(for: state.rows[1]) == nil)
            #expect(state.verdict(for: state.rows[2]) == .noMatch)
        }

        @Test("A file that isn't a regular one, a named pipe for one, fails at once and holds up nothing")
        func namedPipe() async throws {
            let fox = try file("fox.txt", Self.fox)
            let pipe = fox.deletingLastPathComponent().appending(component: "pipe")
            #expect(mkfifo(pipe.path, 0o600) == 0)
            // a read stuck on the pipe waits for a writer: one comes after 5 s,
            // so the test ends either way
            let writer = Task {
                try await Task.sleep(for: .seconds(5))
                let end = open(pipe.path, O_WRONLY | O_NONBLOCK)
                if end >= 0 { close(end) }
            }
            defer { writer.cancel() }
            let state = ChecksumsState(files: [pipe, fox])
            let started = ContinuousClock.now

            await state.start().value

            #expect(ContinuousClock.now - started < .seconds(5))
            #expect(state.rows[0].status == .failed)
            #expect(state.rows[1].status == .done(Self.foxChecksums))
        }

        @Test("The clipboard's text is read once, not again each time the window shows the verdicts")
        func verdictIsKept() async throws {
            // a SHA256SUMS of 2,000 files
            let list = (0..<2_000).map { String(format: "%064lx  file%ld.iso", $0, $0) }.joined(separator: "\n")
            let state = ChecksumsState(files: [try file("fox.txt", Self.fox)], expected: list)
            await state.start().value
            // the window asks on each progress update of the files still read
            let asked = ContinuousClock().measure {
                for _ in 0..<1_000 { _ = state.verdict(for: state.rows[0]) }
            }
            #expect(state.verdict(for: state.rows[0]) == .noMatch)
            #expect(asked < .milliseconds(100))
        }

        @Test("Files of the same name show their folders, the home folder as ~; a name of its own shows none")
        func repeatedNamesShowTheirFolders() {
            let home = String(cString: getpwuid(getuid()).pointee.pw_dir)
            let state = ChecksumsState(files: [
                URL(fileURLWithPath: "\(home)/Downloads/download.zip"),
                URL(fileURLWithPath: "/Volumes/Backup/download.zip"),
                URL(fileURLWithPath: "\(home)/Downloads/fox.txt"),
            ])
            #expect(state.rows.map(\.folder) == ["~/Downloads", "/Volumes/Backup", nil])
        }

        @Test("A read file keeps its folder")
        func readFileKeepsItsFolder() async throws {
            let fox = try file("fox.txt", Self.fox)
            let other = try file("fox.txt", Self.fox)
            let state = ChecksumsState(files: [fox, other])
            await state.start().value
            #expect(state.rows.map(\.status) == [.done(Self.foxChecksums), .done(Self.foxChecksums)])
            #expect(state.rows.map(\.folder) == [fox, other].map { $0.deletingLastPathComponent().path })
        }

        @Test("Without a text to check against, a read file has no verdict")
        func noVerdictWithoutText() async throws {
            let state = ChecksumsState(files: [try file("fox.txt", Self.fox)])
            await state.start().value
            #expect(state.rows[0].status == .done(Self.foxChecksums))
            #expect(state.verdict(for: state.rows[0]) == nil)
        }

        @Test("A window closed before its files are read leaves them unread")
        func stoppedState() async throws {
            let state = ChecksumsState(files: [try patternFile()])
            let work = state.start()
            state.stop()
            await work.value
            #expect(state.rows[0].status == .reading(0))
        }
    }
}

/// The progress a read reported, in order.
private actor Reported {
    private(set) var parts: [Double] = []
    func add(_ part: Double) { parts.append(part) }
}
