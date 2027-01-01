//
//  EmbeddedSection.swift
//  Core
//
//  Files built into the `macpacker` tool. The app keeps such files in its
//  bundle; the tool is one file, copied anywhere, and has none. So the linker
//  puts them into the executable (`-sectcreate`, in Package.swift and
//  scripts/build-command-line-tool.sh) and this reads them back: the format
//  catalog, the tool's version, the agent skill and the lrzip programs.
//

import CryptoKit
import Foundation
import MachO

public enum EmbeddedSection {
    /// The bytes of `segment,section` in the main executable, or nil when it
    /// has no such section — the app and its extensions do not.
    public static func data(segment: String, section: String) -> Data? {
        guard let header = _dyld_get_image_header(0) else { return nil }
        var size: UInt = 0
        let pointer = header.withMemoryRebound(to: mach_header_64.self, capacity: 1) {
            getsectiondata($0, segment, section, &size)
        }
        guard let pointer, size > 0 else { return nil }
        return Data(bytes: pointer, count: Int(size))
    }

    /// The program called `name` in `__TEXT,section`, written out to the
    /// caches folder to be run from there — or to the temporary folder, where
    /// a sandbox the tool runs in keeps it out of the caches; nil when the
    /// executable has no such section, as the app has not, which keeps its
    /// programs in its bundle.
    /// ponytail: another build's copy stays in the caches folder, for macOS to
    /// clear; remove the others here if they ever add up.
    public static func program(_ name: String, section: String) -> URL? {
        guard let data = data(segment: "__TEXT", section: section) else { return nil }
        let fm = FileManager.default
        for folder in fm.urls(for: .cachesDirectory, in: .userDomainMask) + [fm.temporaryDirectory] {
            if let program = try? unpack(data, as: name, into: folder.appendingPathComponent(CommandLineTool.name)) {
                return program
            }
        }
        return nil
    }

    /// `data`, the program `name`, in a folder of `folder` named by its
    /// checksum — another build of the tool has its own — written there unless
    /// it is there as it is, and made executable. Written under another name
    /// first, so that another `macpacker` running finds it whole or not at all.
    static func unpack(_ data: Data, as name: String, into folder: URL) throws -> URL {
        let digest = SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
        let program = folder.appendingPathComponent("\(name)-\(digest)").appendingPathComponent(name)
        if (try? Data(contentsOf: program)) == data { return program }
        let fm = FileManager.default
        try fm.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        let partial = program.deletingLastPathComponent().appendingPathComponent(".\(name)-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: partial) }
        try data.write(to: partial)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: partial.path)
        guard rename(partial.path, program.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return program
    }
}
