//
//  ArchiveLibarchiveEngine.swift
//  Modules
//
//  libarchive as an engine: tar and iso, read, tested and changed by the
//  library macOS's own tar is built on. A `._` entry in front of a file is
//  that file's Mac metadata, as macOS's tar reads it: no entry of its own.
//

import Foundation
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "engine")

final actor ArchiveLibarchiveEngine: ArchiveEngine {
    private var statusContinuation: AsyncStream<EngineStatus>.Continuation?
    /// What the user picked for the names a tar doesn't declare an encoding for.
    private let nameEncoding: ArchiveNameEncoding?
    /// Where each entry is listed and extracted, by its number, for each
    /// archive listed: its stored names, read in their encoding.
    private var paths: [URL: [UInt32: String]] = [:]

    init(nameEncoding: ArchiveNameEncoding? = nil) {
        self.nameEncoding = nameEncoding
    }

    nonisolated func readingNames(as encoding: ArchiveNameEncoding?) -> any ArchiveEngine {
        ArchiveLibarchiveEngine(nameEncoding: encoding)
    }

    func statusStream() -> AsyncStream<EngineStatus> {
        AsyncStream { continuation in
            self.statusContinuation = continuation
            continuation.yield(.idle)
        }
    }

    func cancel() async {}

    func loadArchive(
        url: URL,
        passwordResolver: @escaping ArchivePasswordResolver
    ) async throws -> ArchiveEngineLoadResult {
        let entries: [Libarchive.Entry]
        let encoding: ArchiveNameEncoding?
        do {
            (entries, encoding) = try await runBlocking { [nameEncoding] in try Libarchive.list(url, names: nameEncoding) }
        } catch let error as LibarchiveError {
            // not one libarchive reads, or not whole: another engine may, as a
            // cut tar or a UDF disc 7-Zip reads
            log.notice("libarchive could not list the archive", context: ["file": url.lastPathComponent, "error": error.message])
            throw ArchiveError.invalidArchive("\(url.lastPathComponent) could not be read.")
        }
        var items: [UUID: ArchiveItem] = [:]
        var total: Int64 = 0
        for entry in entries {
            let path = Libarchive.listedPath(entry.path)
            // the archive's own root, `./`: numbered, not shown
            guard !path.isEmpty else { continue }
            let item = ArchiveItem(
                index: entry.index,
                name: String(path.split(separator: "/").last ?? Substring(path)),
                virtualPath: path,
                type: entry.isDirectory ? .directory : .file,
                compressedSize: Int(entry.size),
                uncompressedSize: Int(entry.size),
                modificationDate: entry.modified,
                posixPermissions: Int(entry.mode))
            items[item.id] = item
            total = total.addingClamped(entry.size)
        }
        paths[url] = Dictionary(uniqueKeysWithValues: entries.map { ($0.index, $0.path) })
        statusContinuation?.yield(.done)
        return ArchiveEngineLoadResult(items: items, hasTree: false, uncompressedSize: total, nameEncoding: encoding)
    }

    /// The paths `url`'s entries are listed under, listing it if this engine
    /// hasn't yet.
    private func listedPaths(_ url: URL) async throws -> [UInt32: String] {
        if let known = paths[url] { return known }
        let (entries, _) = try await runBlocking { [nameEncoding] in try Libarchive.list(url, names: nameEncoding) }
        let listed = Dictionary(uniqueKeysWithValues: entries.map { ($0.index, $0.path) })
        paths[url] = listed
        return listed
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
        var ids: [UInt32: UUID] = [:]
        for item in items { if let index = item.index { ids[index] = item.id } }
        guard !ids.isEmpty else { throw ArchiveError.extractionFailed("No items to extract") }
        let paths = try await listedPaths(url)
        let written = try await run(url) { [ids] in
            try Libarchive.extract(url, indices: Set(ids.keys), to: destination, paths: paths, progress: Self.progress(onProgress))
        }
        return ArchiveExtractionResult(urlsByItemID: Dictionary(uniqueKeysWithValues: written.compactMap { index, url in
            ids[index].map { ($0, url) }
        }))
    }

    func extract(
        _ url: URL,
        to destination: URL,
        passwordResolver: @escaping ArchivePasswordResolver
    ) async throws {
        try await extract(url, to: destination, passwordResolver: passwordResolver, onProgress: nil)
    }

    func extract(
        _ url: URL,
        to destination: URL,
        passwordResolver: @escaping ArchivePasswordResolver,
        onProgress: ArchiveExtractionProgress?
    ) async throws {
        let paths = try await listedPaths(url)
        _ = try await run(url) {
            try Libarchive.extract(url, indices: nil, to: destination, paths: paths, progress: Self.progress(onProgress))
        }
    }

    func test(
        _ url: URL,
        passwordResolver: @escaping ArchivePasswordResolver,
        onProgress: ArchiveExtractionProgress?
    ) async throws -> ArchiveTestResult {
        do {
            try await runBlocking { try Libarchive.test(url, progress: Self.progress(onProgress)) }
            return ArchiveTestResult(damagedEntries: [])
        } catch let error as LibarchiveError {
            log.notice("libarchive test findings", context: ["file": url.lastPathComponent, "error": error.message])
            return ArchiveTestResult(damagedEntries: [], archiveDamage: error.truncated ? .endsEarly : .other)
        } catch StreamCodecError.cancelled {
            throw CancellationError()
        }
    }

    private func run<T>(_ url: URL, _ body: @escaping @Sendable () throws -> T) async throws -> T {
        do {
            return try await runBlocking(body)
        } catch StreamCodecError.cancelled {
            throw CancellationError()
        } catch let error as LibarchiveError {
            log.error("libarchive could not extract", context: ["file": url.lastPathComponent, "error": error.message])
            throw ArchiveError.extractionFailed("\(url.lastPathComponent) could not be extracted: \(error.message)")
        }
    }

    private static func progress(_ onProgress: ArchiveExtractionProgress?) -> StreamProgress {
        { done, total in onProgress?(Int64(clamping: done), Int64(clamping: total)) ?? true }
    }
}
