//
//  ArchiveStreamEngine.swift
//  Modules
//
//  The engine for a file that is one compressed stream — .br, .zst, .lz, .lrz
//  — run by that format's own library (`FileCodec`). It lists the one file
//  inside, named after the archive, as 7-Zip names it.
//

import Foundation
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "engine")

final actor ArchiveStreamEngine<Codec: FileCodec>: ArchiveEngine {
    private var statusContinuation: AsyncStream<EngineStatus>.Continuation?

    func statusStream() -> AsyncStream<EngineStatus> {
        AsyncStream { continuation in
            self.statusContinuation = continuation
            continuation.yield(.idle)
        }
    }

    func cancel() async {}

    /// The name of the file inside: the archive's without its extension, and a
    /// tar's short form (`x.tzst`) spelled out (`x.tar`).
    static func innerName(of url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        let base = url.deletingPathExtension().lastPathComponent
        if Codec.tarAliases.contains(ext) { return base + ".tar" }
        return base.isEmpty ? url.lastPathComponent : base
    }

    func loadArchive(
        url: URL,
        passwordResolver: @escaping ArchivePasswordResolver
    ) async throws -> ArchiveEngineLoadResult {
        // A brotli stream has no magic number: whether a file is one shows only
        // in decoding it. Its first 64 KB will do, as 7-Zip checks a header. One
        // that is cut short or fails its checksum is one, damaged: it opens, and
        // Test says so.
        do {
            try await runBlocking { try Codec.decode(url, to: nil, progress: { done, _ in done < 1 << 16 }) }
        } catch StreamCodecError.cancelled {
            // decodes as far as it was asked to
        } catch StreamCodecError.damaged(let damage) where damage != .other {
            log.notice("Stream opens damaged", context: ["file": url.lastPathComponent, "damage": damage.rawValue])
        } catch StreamCodecError.locked {
            throw Self.locked(url)
        } catch StreamCodecError.unsupportedMethod(let method) {
            log.notice("Stream is compressed with a method MacPacker lacks",
                       context: ["file": url.lastPathComponent, "method": method])
            throw ArchiveError.loadFailed("\(url.lastPathComponent) is compressed with \(method), which MacPacker can't open.")
        } catch {
            log.notice("Stream does not decode from its start", context: ["file": url.lastPathComponent])
            throw ArchiveError.loadFailed("\(url.lastPathComponent) is damaged or isn't the format its name says.")
        }
        let packed = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
        let item = ArchiveItem(
            name: Self.innerName(of: url), virtualPath: Self.innerName(of: url), type: .file,
            compressedSize: packed,
            uncompressedSize: Codec.unpackedSize(of: url).map { Int(clamping: $0) },
            modificationDate: try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        statusContinuation?.yield(.done)
        return ArchiveEngineLoadResult(items: [item.id: item], hasTree: false, uncompressedSize: 0)
    }

    func extract(
        items: [ArchiveItem],
        from url: URL,
        to destination: URL,
        passwordResolver: @escaping ArchivePasswordResolver
    ) async throws -> ArchiveExtractionResult {
        try await extract(items: items, from: url, to: destination, passwordResolver: passwordResolver, onProgress: nil)
    }

    func extract(
        items: [ArchiveItem],
        from url: URL,
        to destination: URL,
        passwordResolver: @escaping ArchivePasswordResolver,
        onProgress: ArchiveExtractionProgress?
    ) async throws -> ArchiveExtractionResult {
        guard let item = items.first else { throw ArchiveError.extractionFailed("No items to extract") }
        let target = try await decode(url, into: destination, onProgress: onProgress)
        return ArchiveExtractionResult(urlsByItemID: [item.id: target])
    }

    func extract(
        _ url: URL,
        to destination: URL,
        passwordResolver: @escaping ArchivePasswordResolver
    ) async throws {
        _ = try await decode(url, into: destination, onProgress: nil)
    }

    func extract(
        _ url: URL,
        to destination: URL,
        passwordResolver: @escaping ArchivePasswordResolver,
        onProgress: ArchiveExtractionProgress?
    ) async throws {
        _ = try await decode(url, into: destination, onProgress: onProgress)
    }

    func test(
        _ url: URL,
        passwordResolver: @escaping ArchivePasswordResolver,
        onProgress: ArchiveExtractionProgress?
    ) async throws -> ArchiveTestResult {
        do {
            try await runBlocking { try Codec.decode(url, to: nil, progress: Self.progress(onProgress)) }
            return ArchiveTestResult(damagedEntries: [])
        } catch StreamCodecError.damaged(let damage) {
            log.notice("Stream test findings", context: ["file": url.lastPathComponent, "damage": damage.rawValue])
            return ArchiveTestResult(damagedEntries: [Self.innerName(of: url)], archiveDamage: damage)
        } catch StreamCodecError.cancelled {
            throw CancellationError()
        } catch StreamCodecError.locked {
            throw Self.locked(url)
        }
    }

    /// For a stream locked with a password: MacPacker asks for none.
    private static func locked(_ url: URL) -> ArchiveError {
        log.notice("Stream is locked", context: ["file": url.lastPathComponent])
        return .loadFailed("\(url.lastPathComponent) is locked with a password, which MacPacker can't unlock for this kind of file.")
    }

    /// Decodes `url` into `folder`, as the one file it holds. A stream that
    /// fails leaves no file behind.
    private func decode(_ url: URL, into folder: URL, onProgress: ArchiveExtractionProgress?) async throws -> URL {
        let target = folder.appendingPathComponent(Self.innerName(of: url), isDirectory: false)
        do {
            try await runBlocking { try Codec.decode(url, to: target, progress: Self.progress(onProgress)) }
            return target
        } catch StreamCodecError.cancelled {
            throw CancellationError()
        } catch StreamCodecError.damaged(let damage) {
            log.error("Stream does not decode", context: ["file": url.lastPathComponent, "damage": damage.rawValue])
            throw ArchiveError.extractionFailed("\(url.lastPathComponent) is damaged and could not be extracted.")
        } catch StreamCodecError.library(let reason) {
            log.error("Stream codec failed", context: ["file": url.lastPathComponent, "reason": reason])
            throw ArchiveError.extractionFailed("\(url.lastPathComponent) could not be extracted.")
        } catch StreamCodecError.locked {
            throw Self.locked(url)
        }
    }

    private static func progress(_ onProgress: ArchiveExtractionProgress?) -> StreamProgress {
        { done, total in onProgress?(Int64(clamping: done), Int64(clamping: total)) ?? true }
    }
}
