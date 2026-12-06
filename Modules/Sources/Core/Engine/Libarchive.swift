//
//  Libarchive.swift
//  Modules
//
//  The door to libarchive, the library macOS's own tar is built on: it reads,
//  writes and changes tar and iso. Changing one is a copy, entry by entry, from
//  the old archive into a new one — what is kept travels byte for byte, with
//  every header field and Mac metadata it had.
//

import CArchive
import Foundation
import Swift7zip

struct LibarchiveError: Error, CustomStringConvertible {
    let message: String
    /// The archive ended before it should have: cut short.
    let truncated: Bool

    var description: String { message }

    init(_ archive: OpaquePointer?, _ fallback: String) {
        let text = archive.flatMap { archive_error_string($0) }.map { String(cString: $0) } ?? fallback
        message = text
        let lowered = text.lowercased()
        truncated = lowered.contains("truncated") || lowered.contains("premature end")
            || lowered.contains("unexpected end")
    }
}

enum Libarchive {
    /// "3.8.11", from the library itself.
    static var version: String {
        String(cString: archive_version_string()).replacingOccurrences(of: "libarchive ", with: "")
    }

    /// Runs `body` with this thread's character set UTF-8. libarchive converts
    /// every name to and from it, and an app starts in the C locale, whose
    /// ASCII would turn each name that is not into an error.
    static func inUTF8<T>(_ body: () throws -> T) rethrows -> T {
        let utf8 = newlocale(LC_CTYPE_MASK, "en_US.UTF-8", nil)
        let previous = uselocale(utf8)
        defer {
            uselocale(previous)
            if let utf8 { freelocale(utf8) }
        }
        return try body()
    }

    /// The path an entry is listed and extracted under: no `./` or `/` in
    /// front, no `/` at the end, no `.` or `..` parts. Empty for the archive's
    /// own root (`./`).
    static func listedPath(_ raw: String) -> String {
        raw.split(separator: "/").filter { $0 != "." && $0 != ".." }.joined(separator: "/")
    }

    // MARK: - Reading

    /// An archive read front to back, one entry at a time.
    final class Reader {
        let handle: OpaquePointer
        let size: UInt64

        init(_ url: URL) throws {
            guard let handle = archive_read_new() else { throw LibarchiveError(nil, "libarchive could not start") }
            self.handle = handle
            archive_read_support_format_tar(handle)
            archive_read_support_format_iso9660(handle)
            size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(UInt64.init) ?? 0
            guard archive_read_open_filename(handle, url.path, 1 << 16) == ARCHIVE_OK else {
                let error = LibarchiveError(handle, "\(url.lastPathComponent) could not be opened")
                archive_read_free(handle)
                throw error
            }
        }

        deinit { archive_read_free(handle) }

        /// The next entry, nil at the end. A warning is no reason to stop: it is
        /// a name in a character set it could not convert, a field it skipped.
        func next() throws -> OpaquePointer? {
            var entry: OpaquePointer?
            switch archive_read_next_header(handle, &entry) {
            case ARCHIVE_OK, ARCHIVE_WARN: return entry
            case ARCHIVE_EOF: return nil
            default: throw LibarchiveError(handle, "The archive could not be read")
            }
        }

        /// Bytes of the file read so far.
        var consumed: UInt64 { UInt64(max(archive_filter_bytes(handle, -1), 0)) }

        /// Reads the current entry's data, holes filled with zeros, into `sink`.
        func readData(into sink: (UnsafeRawBufferPointer) throws -> Void) throws {
            let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 1 << 16, alignment: 16)
            defer { buffer.deallocate() }
            while true {
                let n = archive_read_data(handle, buffer.baseAddress, buffer.count)
                if n == 0 { return }
                if n < 0 { throw LibarchiveError(handle, "An entry could not be read") }
                try sink(UnsafeRawBufferPointer(rebasing: buffer[..<n]))
            }
        }
    }

    /// One listed entry.
    struct Entry {
        let index: UInt32
        let path: String
        let isDirectory: Bool
        let size: Int64
        let modified: Date?
        let mode: UInt16
    }

    static func entry(_ e: OpaquePointer, index: UInt32) -> Entry {
        let path = (archive_entry_pathname_utf8(e) ?? archive_entry_pathname(e)).map { String(cString: $0) } ?? ""
        return Entry(
            index: index,
            path: path,
            isDirectory: archive_entry_filetype(e) == S_IFDIR,
            size: archive_entry_size_is_set(e) != 0 ? archive_entry_size(e) : 0,
            modified: archive_entry_mtime_is_set(e) != 0
                ? Date(timeIntervalSince1970: TimeInterval(archive_entry_mtime(e))
                       + TimeInterval(archive_entry_mtime_nsec(e)) / 1e9)
                : nil,
            mode: UInt16(archive_entry_perm(e)))
    }

    /// Every entry of the archive at `url`, numbered in the order they come.
    static func list(_ url: URL) throws -> [Entry] {
        try inUTF8 {
            let reader = try Reader(url)
            var entries: [Entry] = []
            var index: UInt32 = 0
            while let e = try reader.next() {
                entries.append(entry(e, index: index))
                index += 1
            }
            return entries
        }
    }

    // MARK: - Extracting

    /// Extracts the entries numbered `indices` — all of them for nil — below
    /// `folder`, as macOS's tar would: modes, dates, extended attributes and
    /// Mac metadata, but not the owner. Returns where each went.
    static func extract(
        _ url: URL, indices: Set<UInt32>?, to folder: URL, progress: StreamProgress
    ) throws -> [UInt32: URL] {
        try inUTF8 {
            let reader = try Reader(url)
            guard let disk = archive_write_disk_new() else { throw LibarchiveError(nil, "libarchive could not start") }
            defer { archive_write_free(disk) }
            // Nothing written through a link, nor above `folder`: every path below
            // is relative to it, and no part of it a link to anywhere else. Its own
            // path is resolved first, as /var is a link to /private/var.
            archive_write_disk_set_options(disk, ARCHIVE_EXTRACT_TIME | ARCHIVE_EXTRACT_PERM | ARCHIVE_EXTRACT_XATTR
                                           | ARCHIVE_EXTRACT_MAC_METADATA | ARCHIVE_EXTRACT_SECURE_SYMLINKS
                                           | ARCHIVE_EXTRACT_SECURE_NODOTDOT)
            // realpath, not resolvingSymlinksInPath, which gives /private/var back as /var
            let root = realpath(folder.path, nil).map { resolved in
                defer { free(resolved) }
                return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            } ?? folder
            var written: [UInt32: URL] = [:]
            var index: UInt32 = 0
            while let e = try reader.next() {
                defer { index += 1 }
                let listed = listedPath(entry(e, index: index).path)
                guard indices?.contains(index) ?? true, !listed.isEmpty else { continue }
                let target = root.appendingPathComponent(listed)
                archive_entry_copy_pathname(e, target.path)
                if let link = archive_entry_hardlink(e).map({ String(cString: $0) }) {
                    let linked = listedPath(link)
                    // what it links to was not extracted: a hard link to nothing fails
                    guard indices == nil || FileManager.default.fileExists(
                        atPath: root.appendingPathComponent(linked).path) else { continue }
                    archive_entry_copy_hardlink(e, root.appendingPathComponent(linked).path)
                }
                guard archive_write_header(disk, e) >= ARCHIVE_WARN else {
                    throw LibarchiveError(disk, "\(listed) could not be extracted")
                }
                if archive_entry_size(e) > 0 {
                    try reader.readData { bytes in
                        guard archive_write_data(disk, bytes.baseAddress, bytes.count) >= 0 else {
                            throw LibarchiveError(disk, "\(listed) could not be written")
                        }
                    }
                }
                guard archive_write_finish_entry(disk) >= ARCHIVE_WARN else {
                    throw LibarchiveError(disk, "\(listed) could not be extracted")
                }
                // under the folder as the caller named it
                written[index] = folder.appendingPathComponent(listed)
                guard progress(reader.consumed, reader.size) else { throw StreamCodecError.cancelled }
            }
            // the dates and modes of folders, which writing into them changed
            guard archive_write_close(disk) >= ARCHIVE_WARN else {
                throw LibarchiveError(disk, "The extracted folders could not be finished")
            }
            return written
        }
    }

    /// Reads every entry of `url` to its end, writing nothing. Throws where
    /// the archive does not read.
    static func test(_ url: URL, progress: StreamProgress) throws {
        try inUTF8 {
            let reader = try Reader(url)
            while try reader.next() != nil {
                try reader.readData { _ in }
                guard progress(reader.consumed, reader.size) else { throw StreamCodecError.cancelled }
            }
        }
    }

    // MARK: - Writing

    enum Format {
        case tar
        /// An iso, its volume named `volume`: ISO 9660 with Rock Ridge, which
        /// keeps modes, links and long names, and Joliet's names for Windows.
        case iso(volume: String)
    }

    /// Writes `format` to `destination`: what `source` holds, as `changes` say —
    /// an entry kept is copied as it is, header and data — and what they add.
    /// `source` is read by libarchive, the engine that numbered its entries.
    /// What is added at a path in `bare` carries no tags, icons or other
    /// extended attributes; everything else keeps its own.
    static func write(
        _ format: Format, to destination: URL, source: URL?, changes: [ArchiveUpdateItem],
        bare: Set<String> = [], scratch: URL, progress: StreamProgress
    ) throws {
        try inUTF8 {
            guard let archive = archive_write_new() else { throw LibarchiveError(nil, "libarchive could not start") }
            defer { archive_write_free(archive) }
            switch format {
            case .tar:
                // what macOS's tar writes: ustar, and pax headers only where an
                // entry needs one — a long name, a big file, Mac metadata
                archive_write_set_format_pax_restricted(archive)
            case .iso(let volume):
                archive_write_set_format_iso9660(archive)
                // level 3: files over 4 GB; Joliet's long names, 103 characters;
                // Rock Ridge strict: each mode as it is, not made "useful"
                let name = String(volume.map { ",=".contains($0) ? "_" : $0 }.prefix(32))
                guard archive_write_set_options(archive, "iso9660:iso-level=3,iso9660:joliet=long,"
                        + "iso9660:rockridge=strict,iso9660:volume-id=\(name)") >= ARCHIVE_WARN
                else { throw LibarchiveError(archive, "The iso could not be set up") }
            }
            guard archive_write_open_filename(archive, destination.path) == ARCHIVE_OK else {
                throw LibarchiveError(archive, "\(destination.lastPathComponent) could not be created")
            }

            var removed = Set<UInt32>()
            var moved: [UInt32: String] = [:]
            var added: [ArchiveUpdateItem] = []
            for change in changes {
                switch change {
                case .remove(let index): removed.insert(index)
                case .move(let index, let path): moved[index] = path
                default: added.append(change)
                }
            }

            let addedBytes = added.reduce(UInt64(0)) { total, item in
                guard case .addFile(_, let url, _, _) = item else { return total }
                return total + UInt64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
            let reader = try source.map(Reader.init)
            let total = (reader?.size ?? 0) + addedBytes
            var addedDone: UInt64 = 0
            func report() -> Bool { progress((reader?.consumed ?? 0) + addedDone, total) }

            if let reader {
                // a hard link follows what it links to, when that moves
                var movedPaths: [String: String] = [:]
                var index: UInt32 = 0
                while let e = try reader.next() {
                    defer { index += 1 }
                    if removed.contains(index) { continue }
                    if let path = moved[index] {
                        let old = archive_entry_pathname(e).map { String(cString: $0) } ?? ""
                        let isDirectory = archive_entry_filetype(e) == S_IFDIR
                        movedPaths[old] = path
                        archive_entry_copy_pathname(e, isDirectory && !path.hasSuffix("/") ? path + "/" : path)
                    }
                    if let link = archive_entry_hardlink(e).map({ String(cString: $0) }), let to = movedPaths[link] {
                        archive_entry_copy_hardlink(e, to)
                    }
                    // written out whole: a sparse file comes back with its holes filled
                    archive_entry_sparse_clear(e)
                    try writeHeader(archive, e)
                    if archive_entry_size(e) > 0 {
                        try reader.readData { bytes in try writeData(archive, bytes) }
                    }
                    guard report() else { throw StreamCodecError.cancelled }
                }
            }

            for item in added {
                let keepsMetadata = !(item.addedPath.map(bare.contains) ?? false)
                try add(item, to: archive, macMetadata: keepsMetadata, scratch: scratch) { bytes in
                    addedDone += bytes
                    return report()
                }
            }
            guard archive_write_close(archive) == ARCHIVE_OK else {
                throw LibarchiveError(archive, "\(destination.lastPathComponent) could not be finished")
            }
        }
    }

    private static func writeHeader(_ archive: OpaquePointer, _ entry: OpaquePointer) throws {
        guard archive_write_header(archive, entry) >= ARCHIVE_WARN else {
            throw LibarchiveError(archive, "An entry could not be written")
        }
    }

    private static func writeData(_ archive: OpaquePointer, _ bytes: UnsafeRawBufferPointer) throws {
        var offset = 0
        while offset < bytes.count {
            let n = archive_write_data(archive, bytes.baseAddress! + offset, bytes.count - offset)
            guard n > 0 else { throw LibarchiveError(archive, "An entry could not be written") }
            offset += n
        }
    }

    /// Writes one added file, folder or piece of data. `advanced` gets the
    /// bytes of each chunk written, and stops the write with `false`.
    private static func add(
        _ item: ArchiveUpdateItem, to archive: OpaquePointer, macMetadata keepsMetadata: Bool, scratch: URL,
        advanced: (UInt64) -> Bool
    ) throws {
        guard let entry = archive_entry_new() else { throw LibarchiveError(nil, "libarchive could not start") }
        defer { archive_entry_free(entry) }

        func dated(_ date: Date?) {
            guard let date else { return }
            let seconds = date.timeIntervalSince1970.rounded(.down)
            archive_entry_set_mtime(entry, time_t(seconds), Int((date.timeIntervalSince1970 - seconds) * 1e9))
        }
        func stamped(_ url: URL) throws {
            var status = stat()
            guard lstat(url.path, &status) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            archive_entry_copy_stat(entry, &status)
            // whose it was is nobody's business where the archive goes
            archive_entry_set_uname(entry, nil)
            archive_entry_set_gname(entry, nil)
        }
        func macMetadata(of url: URL) throws {
            guard keepsMetadata else { return }
            if let packed = try SevenZipArchive.packedMetadata(of: url, scratch: scratch) {
                packed.withUnsafeBytes { archive_entry_copy_mac_metadata(entry, $0.baseAddress, $0.count) }
            }
        }

        switch item {
        case .addFile(let path, let url, let date, let mode):
            try stamped(url)
            archive_entry_copy_pathname(entry, path)
            dated(date)
            if let mode { archive_entry_set_perm(entry, mode_t(mode & 0o7777)) }
            let isLink = archive_entry_filetype(entry) == S_IFLNK
            if isLink {
                let target = try FileManager.default.destinationOfSymbolicLink(atPath: url.path)
                archive_entry_copy_symlink(entry, target)
            } else {
                try macMetadata(of: url)
            }
            try writeHeader(archive, entry)
            guard archive_entry_filetype(entry) == S_IFREG else { return }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            while let chunk = try handle.read(upToCount: 1 << 16), !chunk.isEmpty {
                try chunk.withUnsafeBytes { try writeData(archive, $0) }
                guard advanced(UInt64(chunk.count)) else { throw StreamCodecError.cancelled }
            }
        case .addData(let path, let data, let date, let mode):
            archive_entry_copy_pathname(entry, path)
            archive_entry_set_filetype(entry, UInt32(S_IFREG))
            archive_entry_set_perm(entry, mode_t((mode ?? 0o644) & 0o7777))
            archive_entry_set_size(entry, Int64(data.count))
            dated(date ?? Date())
            try writeHeader(archive, entry)
            try data.withUnsafeBytes { try writeData(archive, $0) }
        case .addDirectory(let path, let url, let date, let mode):
            if let url {
                try stamped(url)
                try macMetadata(of: url)
            } else {
                archive_entry_set_filetype(entry, UInt32(S_IFDIR))
                archive_entry_set_perm(entry, 0o755)
                dated(Date())
            }
            archive_entry_copy_pathname(entry, path.hasSuffix("/") ? path : path + "/")
            archive_entry_set_size(entry, 0)
            dated(date)
            if let mode { archive_entry_set_perm(entry, mode_t(mode & 0o7777)) }
            try writeHeader(archive, entry)
        case .remove, .move:
            return
        }
    }
}
