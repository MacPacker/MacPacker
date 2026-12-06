import Foundation

extension SevenZipArchive {

    /// Writes `items` as a disk image with macOS's own hdiutil, as Keka does in
    /// its sandbox: `makehybrid` lays a folder out as the image's file system,
    /// HFS+ for a dmg, ISO 9660 with Joliet's names for an iso, and `convert`
    /// compresses the dmg. The folder is `items`, cloned into `scratch`.
    ///
    /// hdiutil writes into `scratch` only, inside the app's own container: the
    /// image is moved to `destination` from here, which holds the access to it.
    /// An iso keeps no modes and no links — a link becomes a file holding its
    /// target's path — and cuts a name at Joliet's 64 characters.
    static func writeDiskImage(
        _ items: [ResolvedItem], options: CompressionOptions, to destination: URL,
        scratch: URL, progress: WriteProgressHandler?
    ) throws {
        let fm = FileManager.default
        let isDMG = options.format == .dmg
        let entries: [(item: ResolvedItem, path: String)] = items.compactMap { item in
            item.archivePath.map { (item, $0.trimmingCharacters(in: CharacterSet(charactersIn: "/"))) }
        }

        // 7-Zip lists a dmg's volume as a folder of its name. A dmg of one folder
        // is that folder as a volume, so it opens with the paths it was given;
        // of anything else, the volume is named after the image. An iso's volume
        // is listed as no folder.
        var volume = destination.deletingPathExtension().lastPathComponent
        var prefix = ""
        if isDMG, let top = entries.first?.path.split(separator: "/").first.map(String.init),
           entries.allSatisfy({ entry in
               if case .addDirectory = entry.item, entry.path == top { return true }
               return entry.path.hasPrefix(top + "/")
           }) {
            volume = top
            prefix = top + "/"
        }

        let root = scratch.appendingPathComponent("image")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var folders: [(url: URL, attributes: [FileAttributeKey: Any])] = []
        for (item, path) in entries {
            let target = root.appendingPathComponent(path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : "")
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
            case .keep, .move:
                continue
            }
        }
        // only now: putting something in a folder changes its date
        for folder in folders { try setAttributes(folder.attributes, of: folder.url) }

        // ponytail: makehybrid reports no progress, so it is stopped only between
        // the steps; the time it takes is about that of copying the files once.
        if progress?(0, 0) == false { throw SevenZipError.cancelled }
        let hybrid = scratch.appendingPathComponent(isDMG ? "hybrid.dmg" : "image.iso")
        try hdiutil(["makehybrid", "-o", hybrid.path] + (isDMG ? ["-hfs"] : ["-iso", "-joliet"])
                    + ["-default-volume-name", volume, root.path])
        var image = hybrid
        if isDMG {
            if progress?(0, 0) == false { throw SevenZipError.cancelled }
            image = scratch.appendingPathComponent("image.dmg")
            let size = (try fm.attributesOfItem(atPath: hybrid.path)[.size] as? NSNumber)?.uint64Value ?? 0
            // it counts to 100 twice, the second time for the little it adds at the end
            var highest = 0.0
            try hdiutil(["convert", hybrid.path, "-format", "UDZO", "-imagekey", "zlib-level=\(min(options.level, 9))",
                         "-puppetstrings", "-o", image.path]) { percent in
                highest = max(highest, percent)
                return progress?(UInt64(highest / 100 * Double(size)), size) ?? true
            }
        }
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: image, to: destination)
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
        if cancelled { throw SevenZipError.cancelled }
        guard process.terminationStatus == 0 else {
            // "hdiutil: makehybrid failed - No space left on device"
            let reason = message.split(separator: "\n").last { $0.contains("failed - ") }
                .flatMap { line in line.range(of: "failed - ").map { String(line[$0.upperBound...]) } }
            throw SevenZipError.writeFailed("The disk image could not be made" + (reason.map { ": " + $0 } ?? ""))
        }
    }
}
