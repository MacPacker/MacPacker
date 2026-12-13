//
//  SafeFileReplacer.swift
//  Modules
//
//  Replaces a file with a new version without ever writing into the original.
//  The new version is written to a separate work file first, and only a
//  complete file is swapped in. If anything fails, the original stays as it was.
//

import Foundation

enum SafeFileReplacer {
    /// Replaces `original` with the file that `write` creates.
    ///
    /// We call `write` with the path of a work file in a temporary folder. When
    /// `write` returns, we swap the work file in for `original`. We delete the
    /// temporary folder in every case: after the swap, after an error, and after
    /// a cancelled write.
    static func replace(_ original: URL, write: (_ workFile: URL) throws -> Void) throws {
        let folder = try workFolder(for: original)
        defer { try? FileManager.default.removeItem(at: folder) }
        let workFile = folder.appendingPathComponent(original.lastPathComponent)
        try write(workFile)
        try swap(original, with: workFile)
    }

    /// A new, empty folder for the work file.
    ///
    /// We ask macOS for a temporary folder on the same drive as `original`, so
    /// that the swap is a quick rename (#486). macOS also lets a sandboxed app
    /// use that folder for a file it may write to. If macOS gives us no such
    /// folder, we use a new folder in the system temp folder instead.
    static func workFolder(for original: URL) throws -> URL {
        let fm = FileManager.default
        if let folder = try? fm.url(
            for: .itemReplacementDirectory, in: .userDomainMask,
            appropriateFor: original, create: true) {
            return folder
        }
        let folder = fm.temporaryDirectory.appendingPathComponent("MacPacker-save-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Replaces `original` with `newFile` in a single step.
    ///
    /// If the two files are on different drives, macOS refuses the swap with
    /// `EXDEV`. In that case we first copy `newFile` into the folder of
    /// `original`, under a hidden name, and then swap in the copy. Either way the
    /// original is never left half written.
    static func swap(_ original: URL, with newFile: URL) throws {
        let fm = FileManager.default
        do {
            _ = try fm.replaceItemAt(original, withItemAt: newFile)
        } catch let error as NSError where error.isCrossDeviceLink {
            let beside = original.deletingLastPathComponent()
                .appendingPathComponent("." + original.lastPathComponent + "." + UUID().uuidString)
            defer { try? fm.removeItem(at: beside) }
            try fm.copyItem(at: newFile, to: beside)
            _ = try fm.replaceItemAt(original, withItemAt: beside)
        }
    }
}

private extension NSError {
    /// Whether this error, or an error it wraps, is `EXDEV`. macOS reports
    /// `EXDEV` when a move would cross from one drive to another.
    var isCrossDeviceLink: Bool {
        if domain == NSPOSIXErrorDomain && code == Int(EXDEV) { return true }
        return (userInfo[NSUnderlyingErrorKey] as? NSError)?.isCrossDeviceLink ?? false
    }
}
