//
//  ArchiveWriting.swift
//  Modules
//
//  The one thing Core asks of an engine that can write archives: write a
//  complete archive to the file Core names. The engine knows nothing about
//  drives, temporary folders or the sandbox. ArchiveSaver decides where the
//  archive is written and moves it into place.
//

import Foundation
import Swift7zip

/// Everything an engine needs to write one archive.
struct ArchiveWriteJob: Sendable {
    /// The archive that the new one starts from, or `nil` for a new archive.
    /// The engine only reads this file. It never writes to it.
    let source: URL?
    /// Whether the new archive will take the place of `source`. In that case
    /// the engine keeps the entries of the source as they are, unless `rewrite`
    /// is set. Moving the new archive into place is not the engine's job.
    let replacesSource: Bool
    /// Whether a Save As onto the source's own file writes every entry again.
    let rewrite: Bool
    /// The changes to apply to `source`, or the entries of a new archive.
    let items: [ArchiveUpdateItem]
    let options: CompressionOptions
    /// The password of `source`, when we know it.
    let sourcePassword: String?
    /// The text encoding the user picked for the names in `source`. `nil`
    /// leaves it to detection.
    let sourceNameEncoding: ArchiveNameEncoding?
    /// Reports the bytes written so far. It returns `false` to stop the write.
    let progress: (@Sendable (_ completed: UInt64, _ total: UInt64) -> Bool)?
}

/// An engine that can write archives.
protocol ArchiveWriting: Sendable {
    /// Writes the complete archive to `destination`, which is never the same
    /// file as `job.source`. The call blocks until the archive is written.
    func write(_ job: ArchiveWriteJob, to destination: URL) throws
}

/// Writes archives with 7-Zip.
struct SevenZipArchiveWriter: ArchiveWriting {
    func write(_ job: ArchiveWriteJob, to destination: URL) throws {
        try SevenZipArchive.writeArchive(
            source: job.source,
            destination: destination,
            items: job.items,
            options: job.options,
            sourcePassword: job.sourcePassword,
            rewrite: job.rewrite,
            replacesSource: job.replacesSource,
            readSourceNames: { Archive7ZipEngine.readNames(of: $0, chosen: job.sourceNameEncoding) },
            progress: job.progress
        )
    }
}
