//
//  SafeFileReplacer.swift
//  Modules
//
//  Swaps a finished file in for an original, also across drives. ArchiveSaver
//  uses it at the end of a save. The function does blocking file work, so call
//  it off the cooperative pool.
//

import Foundation

enum SafeFileReplacer {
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
