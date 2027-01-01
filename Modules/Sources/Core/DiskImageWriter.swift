//
//  DiskImageWriter.swift
//  Modules
//
//  A dmg, made by macOS's hdiutil — the one format MacPacker writes with a
//  program instead of a library, as no library writes a dmg macOS makes:
//  `makehybrid` lays a folder out as an HFS+ volume, `convert` compresses it.
//

import Foundation
import Swift7zip

enum DiskImageWriter {
    /// Writes `items`, all of them additions, as a compressed dmg at
    /// `destination`. The folder hdiutil reads is cloned into `scratch`, inside
    /// the app's own container, and the image moved to `destination` from there.
    static func write(
        _ items: [ArchiveUpdateItem], to destination: URL, level: UInt32, scratch: URL,
        progress: @escaping StreamProgress
    ) throws {
        let fm = FileManager.default
        // Each path as 7-Zip extracts it and the window lists it: without its
        // empty, "." and ".." parts. Taken as the archive has it, a path puts
        // its file wherever it climbs to.
        let entries: [(item: ArchiveUpdateItem, path: String)] = items.compactMap { item in
            guard let path = item.addedPath.map(SevenZipArchive.extractedPath(of:)), !path.isEmpty else { return nil }
            return (item, path)
        }

        // 7-Zip lists a dmg's volume as a folder of its name. A dmg of one folder
        // is that folder as a volume, so it opens with the paths it was given;
        // of anything else, the volume is named after the image.
        var volume = destination.deletingPathExtension().lastPathComponent
        var prefix = ""
        if let top = entries.first?.path.split(separator: "/").first.map(String.init),
           entries.allSatisfy({ entry in
               if case .addDirectory = entry.item, entry.path == top { return true }
               return entry.path.hasPrefix(top + "/")
           }) {
            volume = top
            prefix = top + "/"
        }

        // A disk holds one file at a path, and its volume ignores case and
        // Unicode normalization, as the folder it is laid out in does: refused
        // before anything is written, not left to the copy, whose error names
        // that folder.
        var isFolder: [String: Bool] = [:]
        for (item, path) in entries {
            let parts = path.precomposedStringWithCanonicalMapping.lowercased().split(separator: "/")
            for depth in parts.indices {
                let key = parts[...depth].joined(separator: "/")
                var folder = depth < parts.count - 1
                if case .addDirectory = item { folder = true }
                if let was = isFolder[key], !(was && folder) {
                    throw ArchiveError.saveRefused("A disk image can't hold two files named “\(path)”. Save it as zip, 7z or tar to keep both.")
                }
                isFolder[key] = folder
            }
        }

        let root = scratch.appendingPathComponent("image")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var folders: [(url: URL, attributes: [FileAttributeKey: Any])] = []
        for (item, path) in entries {
            let inner = path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : ""
            let target = root.appendingPathComponent(inner)
            if passesALink(inner, in: root) {
                throw ArchiveError.saveRefused("\(path) is behind a link that leads out of the archive, so it can't go into a disk image.")
            }
            switch item {
            case .addDirectory(_, let disk, let date, let mode):
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                folders.append((target, attributes(date, mode, of: disk)))
            case .addFile(_, let disk, let date, let mode):
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                // a clone, on the same volume: a link stays a link
                try fm.copyItem(at: disk, to: target)
                try setAttributes(attributes(date, mode, of: nil), of: target)
            case .addData(_, let data, let date, let mode):
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: target)
                try setAttributes(attributes(date, mode, of: nil), of: target)
            case .remove, .move:
                continue
            }
        }
        // only now: putting something in a folder changes its date. Writable
        // again once the image is made: a read-only folder keeps what it holds,
        // and the scratch folder would stay behind with a copy of it all.
        defer { for folder in folders { try? setAttributes([.posixPermissions: 0o700], of: folder.url) } }
        for folder in folders { try setAttributes(folder.attributes, of: folder.url) }

        // ponytail: makehybrid reports no progress, so it is stopped only between
        // the steps; the time it takes is about that of copying the files once.
        guard progress(0, 0) else { throw StreamCodecError.cancelled }
        let hybrid = scratch.appendingPathComponent("hybrid.dmg")
        try hdiutil(["makehybrid", "-o", hybrid.path, "-hfs", "-default-volume-name", volume, root.path])
        guard progress(0, 0) else { throw StreamCodecError.cancelled }
        let image = scratch.appendingPathComponent("image.dmg")
        let size = (try fm.attributesOfItem(atPath: hybrid.path)[.size] as? NSNumber)?.uint64Value ?? 0
        // it counts to 100 twice, the second time for the little it adds at the end
        var highest = 0.0
        try hdiutil(["convert", hybrid.path, "-format", "UDZO", "-imagekey", "zlib-level=\(min(level, 9))",
                     "-puppetstrings", "-o", image.path]) { percent in
            highest = max(highest, percent)
            return progress(UInt64(highest / 100 * Double(size)), size)
        }
        // over a file there, swapped in once it is all there: a move that fails
        // halfway, on a full drive, leaves that file as it was
        if fm.fileExists(atPath: destination.path) {
            try SafeFileReplacer.swap(destination, with: image)
        } else {
            try fm.moveItem(at: image, to: destination)
        }
    }

    /// Whether a folder on the way to `path`, below `root`, is a link: what is
    /// written below one lands where it points, outside the image too.
    private static func passesALink(_ path: String, in root: URL) -> Bool {
        var url = root
        for part in path.split(separator: "/").dropLast() {
            url.appendPathComponent(String(part))
            var status = stat()
            if lstat(url.path, &status) == 0, status.st_mode & S_IFMT == S_IFLNK { return true }
        }
        return false
    }

    /// What an item sets, else what its file on disk has: the date and the mode.
    private static func attributes(_ date: Date?, _ mode: UInt16?, of disk: URL?) -> [FileAttributeKey: Any] {
        var attributes: [FileAttributeKey: Any] = [:]
        if let disk, let onDisk = try? FileManager.default.attributesOfItem(atPath: disk.path) {
            attributes[.modificationDate] = onDisk[.modificationDate]
            attributes[.posixPermissions] = onDisk[.posixPermissions]
        }
        if let date { attributes[.modificationDate] = date }
        if let mode { attributes[.posixPermissions] = Int(mode & 0o7777) }
        return attributes
    }

    /// Sets `attributes` on `url` itself: on a link they would land on what it
    /// points to, wherever that is.
    private static func setAttributes(_ attributes: [FileAttributeKey: Any], of url: URL) throws {
        let fm = FileManager.default
        guard !attributes.isEmpty,
              try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType != .typeSymbolicLink
        else { return }
        try fm.setAttributes(attributes, ofItemAtPath: url.path)
    }

    /// Runs hdiutil. With `percent`, its `-puppetstrings` progress goes there,
    /// and it is stopped when that returns `false`.
    private static func hdiutil(_ arguments: [String], percent: ((Double) -> Bool)? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments
        let output = Pipe(), errors = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try process.run()

        var cancelled = false
        var pending = Data()
        while case let chunk = output.fileHandleForReading.availableData, !chunk.isEmpty {
            pending.append(chunk)
            while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
                let line = String(decoding: pending[pending.startIndex..<end], as: UTF8.self)
                pending.removeSubrange(pending.startIndex...end)
                // -1 while it cannot tell
                if let percent, !cancelled, line.hasPrefix("PERCENT:"),
                   let value = Double(line.dropFirst("PERCENT:".count)), value >= 0, !percent(value) {
                    cancelled = true
                    process.terminate()
                }
            }
        }
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        exited.wait()
        if cancelled { throw StreamCodecError.cancelled }
        guard process.terminationStatus == 0 else {
            // "hdiutil: makehybrid failed - No space left on device"
            let reason = message.split(separator: "\n").last { $0.contains("failed - ") }
                .flatMap { line in line.range(of: "failed - ").map { String(line[$0.upperBound...]) } }
            throw ArchiveError.saveRefused("The disk image could not be made" + (reason.map { ": " + $0 } ?? "") + ".")
        }
    }
}
