//
//  FreeSpace.swift
//  Modules
//
//  Before a save writes an archive anew, or an open unpacks one: whether the
//  disks it writes to have room for it, roughly — and if not, a message that
//  says how much it needs and how much there is.
//

import Foundation
import Swift7zip

enum FreeSpace {
    /// Bytes to be written below a folder, or next to a file.
    struct Need {
        let bytes: Int64
        let at: URL
    }

    /// The first volume with less free than `needs` add up to on it: what
    /// they need there, what it has, and its name, ready to be shown. Nil when
    /// each has room, or can't say what it has free — taken at its word.
    static func shortfall(_ needs: [Need]) -> (needed: String, free: String, volume: String)? {
        var byVolume: [String: (bytes: Int64, at: URL)] = [:]
        for need in needs where need.bytes > 0 {
            let folder = existingFolder(of: need.at)
            let volume = (try? folder.resourceValues(forKeys: [.volumeURLKey]).volume)?.path ?? folder.path
            byVolume[volume, default: (0, folder)].bytes = byVolume[volume]?.bytes.addingClamped(need.bytes) ?? need.bytes
        }
        for (_, need) in byVolume {
            let values = try? need.at.resourceValues(forKeys: [
                .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeNameKey])
            // The room for an important write counts what the startup disk can
            // purge. Other disks, external drives and disk images, say 0 there:
            // their room is the plain free capacity.
            let readings = [values?.volumeAvailableCapacityForImportantUsage,
                            values?.volumeAvailableCapacity.map(Int64.init)].compactMap { $0 }
            guard let free = readings.max(), free < need.bytes else { continue }
            return (ByteCountFormatter.string(fromByteCount: need.bytes, countStyle: .file),
                    ByteCountFormatter.string(fromByteCount: max(free, 0), countStyle: .file),
                    values?.volumeName ?? need.at.lastPathComponent)
        }
        return nil
    }

    /// Whether `error` is a write that ran out of room.
    static func isOutOfSpace(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOSPC) { return true }
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError { return true }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error, isOutOfSpace(underlying) { return true }
        let text = String(describing: error).lowercased()
        return text.contains("no space left") || text.contains("not enough space")
    }

    /// The size of the file at `url`, 0 for none.
    static func size(of url: URL?) -> Int64 {
        guard let url else { return 0 }
        return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    /// What `items` add, in bytes.
    static func added(by items: [ArchiveUpdateItem]) -> Int64 {
        items.reduce(0) { total, item in
            switch item {
            case .addFile(_, let url, _, _): total + size(of: url)
            case .addData(_, let data, _, _): total + Int64(data.count)
            default: total
            }
        }
    }

    /// `url` if it is a folder, else the folder it is in, else the nearest one
    /// above that is there: a file not written yet is on its folder's volume.
    private static func existingFolder(of url: URL) -> URL {
        var folder = url
        var isDirectory: ObjCBool = false
        while !(FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) && isDirectory.boolValue),
              folder.path != "/" {
            folder = folder.deletingLastPathComponent()
        }
        return folder
    }
}

extension FixedWidthInteger {
    /// `self + other`, or the most there can be where that doesn't fit: for
    /// sizes an archive states, which a crafted one makes as large as it likes.
    func addingClamped(_ other: Self) -> Self {
        let (sum, overflow) = addingReportingOverflow(other)
        return overflow ? (other < 0 ? .min : .max) : sum
    }
}
