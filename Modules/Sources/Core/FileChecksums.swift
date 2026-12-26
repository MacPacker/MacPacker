//
//  FileChecksums.swift
//  Modules
//
//  Created by Claude on 11.12.26.
//

import Combine
import CryptoKit
import Foundation
import tb
import zlib

private let log = tb.Logger(subsystem: "app.MacPacker", category: "checksum")

/// The checksums download pages publish, of a file on disk (#233). One read
/// gives all of them; no engine is involved: CryptoKit hashes, zlib does the CRC.
public struct FileChecksums: Equatable, Sendable {

    /// In the order the Checksums window lists them.
    public enum Kind: CaseIterable, Sendable {
        case crc32, md5, sha1, sha256, sha512

        /// As download pages and other archivers write it, in every language.
        public var name: String {
            switch self {
            case .crc32: "CRC-32"
            case .md5: "MD5"
            case .sha1: "SHA-1"
            case .sha256: "SHA-256"
            case .sha512: "SHA-512"
            }
        }

        /// Hex digits in the checksum.
        public var length: Int {
            switch self {
            case .crc32: 8
            case .md5: 32
            case .sha1: 40
            case .sha256: 64
            case .sha512: 128
            }
        }
    }

    /// Lowercase hex, as `shasum` prints it.
    public let values: [Kind: String]

    /// What a text, the clipboard's for one, says about the file.
    public enum Verdict: Equatable, Sendable {
        /// The text holds this checksum of the file.
        case matches(Kind)
        /// The text holds checksums, none of them the file's.
        case noMatch
        /// The text holds nothing that could be one of these checksums.
        case nothingToCompare
    }

    /// Looks for the file's checksums in `text`, the clipboard's for one.
    /// - Parameter name: the file's name, which the text's lines may give.
    public func verdict(on text: String, name: String) -> Verdict {
        verdict(on: Self.entries(in: text), name: name)
    }

    /// What a text's `entries` say about this file. Where the text names the
    /// file, only its own lines count; a file renamed since, `x (1).iso`, is
    /// checked against all of them.
    func verdict(on entries: [Entry], name: String) -> Verdict {
        let own = entries.filter { $0.name == name }
        let compared = own.isEmpty ? entries : own
        guard !compared.isEmpty else { return .nothingToCompare }
        return Kind.allCases.first { kind in compared.contains { $0.kind == kind && $0.digest == values[kind] } }
            .map(Verdict.matches) ?? .noMatch
    }

    /// A checksum a text holds, and the file its line gives it to, if the
    /// line names one.
    struct Entry: Equatable, Sendable {
        let kind: Kind
        /// Lowercase hex.
        let digest: String
        let name: String?
    }

    /// The checksums in `text`, in upper or lower case. A line as `shasum` or
    /// `md5` writes it gives its checksum to the file it names: `…  x.iso`,
    /// `… *x.iso`, `SHA256 (x.iso) = …`. Anywhere else a checksum is a word of
    /// its own, as in a page's `SHA-256: …`: hex digits inside a longer word,
    /// a file's name, aren't one.
    static func entries(in text: String) -> [Entry] {
        func entry(_ word: Substring, name: Substring? = nil) -> Entry? {
            var digest = word.trimmingCharacters(in: .alphanumerics.inverted)
            if digest.lowercased().hasPrefix("0x") { digest.removeFirst(2) }
            guard let kind = Kind.allCases.first(where: { $0.length == digest.count }),
                  digest.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
            let file = name.map { (String($0).trimmingCharacters(in: .whitespaces) as NSString).lastPathComponent }
            return Entry(kind: kind, digest: digest.lowercased(), name: file)
        }
        // built once: a literal in the loop would be compiled for every line
        let gnu = #/\s*\\?([0-9A-Fa-f]+) [ *](.+)/#
        let bsd = #/\s*[\w-]+ ?\((.+)\) ?= ?([0-9A-Fa-f]+)\s*/#
        return text.split(whereSeparator: \.isNewline).flatMap { line -> [Entry?] in
            if let sum = line.wholeMatch(of: gnu), let found = entry(sum.1, name: sum.2) {
                return [found]
            }
            if let sum = line.wholeMatch(of: bsd), let found = entry(sum.2, name: sum.1) {
                return [found]
            }
            return line.split { $0.isWhitespace || $0 == ":" || $0 == "=" }.map { entry($0) }
        }.compactMap { $0 }
    }

    /// Reads `url` once for all of them.
    /// - Parameter progress: the part read so far, 0…1, in whole percent;
    ///   awaited, so nothing reported arrives after this returns
    ///
    /// ponytail: one core does all five, at about half the speed of MD5 alone.
    /// Hash each kind in a task of its own if big files feel slow.
    public static func of(
        _ url: URL,
        progress: @Sendable (Double) async -> Void = { _ in }
    ) async throws -> FileChecksums {
        try await Sandbox.access(url: url) {
            // without blocking: a named pipe would wait in `open` for a writer,
            // where no cancellation reaches it, and hold up the files after it
            let fd = open(url.path, O_RDONLY | O_NONBLOCK)
            guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw POSIXError(.EFTYPE) }
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK)
            let size = Int(info.st_size)

            var crc = crc32(0, nil, 0)
            var md5 = Insecure.MD5()
            var sha1 = Insecure.SHA1()
            var sha256 = SHA256()
            var sha512 = SHA512()
            var read = 0
            var percent = 0
            while true {
                try Task.checkCancellation()
                // a read can block, on a network volume for one
                guard let chunk = try await runBlocking({ try handle.read(upToCount: 4 << 20) }),
                      !chunk.isEmpty else { break }
                chunk.withUnsafeBytes {
                    crc = crc32(crc, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count))
                }
                md5.update(data: chunk)
                sha1.update(data: chunk)
                sha256.update(data: chunk)
                sha512.update(data: chunk)
                read += chunk.count
                let now = size > 0 ? min(100, read * 100 / size) : 0
                if now > percent {
                    percent = now
                    await progress(Double(now) / 100)
                }
            }
            log.info("Checksums read", context: ["bytes": "\(read)"])

            func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
                digest.map { String(format: "%02x", $0) }.joined()
            }
            return FileChecksums(values: [
                .crc32: String(format: "%08x", crc),
                .md5: hex(md5.finalize()),
                .sha1: hex(sha1.finalize()),
                .sha256: hex(sha256.finalize()),
                .sha512: hex(sha512.finalize()),
            ])
        }
    }
}

/// What the Checksums window shows (#233): each file's checksums once they
/// are read, and, for Verify Checksum from Clipboard, whether the clipboard
/// holds one of them. The window only shows it.
@MainActor
public final class ChecksumsState: ObservableObject {

    public enum Status: Equatable, Sendable {
        /// The part read so far, 0…1.
        case reading(Double)
        case done(FileChecksums)
        case failed
    }

    public struct Row: Identifiable, Equatable, Sendable {
        public let url: URL
        /// The file's folder when another file in the window has the same
        /// name, as two can in Finder's search results; `nil` otherwise.
        public let folder: String?
        public fileprivate(set) var status: Status
        /// Worked out once the file is read: the window asks on every update.
        fileprivate var verdict: FileChecksums.Verdict?
        public var id: URL { url }
    }

    @Published public private(set) var rows: [Row]
    /// What the files are checked against: the checksums in the clipboard's
    /// text, read once for all of them, for Verify Checksum from Clipboard;
    /// `nil` for Checksums.
    private let expected: [FileChecksums.Entry]?
    private var work: Task<Void, Never>?

    public init(files: [URL], expected: String? = nil) {
        let names = Dictionary(files.map { ($0.lastPathComponent, 1) }, uniquingKeysWith: +)
        // the user's own home: in the sandbox NSHomeDirectory() is the container's
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        rows = files.map { url in
            var folder = url.deletingLastPathComponent().path
            if folder == home || folder.hasPrefix(home + "/") { folder = "~" + folder.dropFirst(home.count) }
            return Row(url: url, folder: names[url.lastPathComponent, default: 0] > 1 ? folder : nil, status: .reading(0))
        }
        self.expected = expected.map(FileChecksums.entries(in:))
    }

    /// Reads the files one after the other: a disk serves one reader faster
    /// than several.
    @discardableResult
    public func start() -> Task<Void, Never> {
        let rows = rows
        let expected = expected
        let work = Task { [weak self] in
            for (index, var row) in rows.enumerated() {
                let url = row.url
                row.status = .failed
                do {
                    let checksums = try await FileChecksums.of(url) { @MainActor part in
                        self?.rows[index].status = .reading(part)
                    }
                    row.status = .done(checksums)
                    row.verdict = expected.map { checksums.verdict(on: $0, name: url.lastPathComponent) }
                } catch is CancellationError {
                    return
                } catch {
                    log.error("Could not read a file's checksums", context: ["error": "\(error)"])
                }
                self?.rows[index] = row
            }
        }
        self.work = work
        return work
    }

    /// The window closed: what is still being read is of no use any more.
    public func stop() {
        work?.cancel()
    }

    /// `nil` while the row is read, and when nothing is to be checked.
    public func verdict(for row: Row) -> FileChecksums.Verdict? {
        row.verdict
    }
}
