//
//  EmbeddedSection.swift
//  Core
//
//  Reads a section linked into the main executable (`-sectcreate`).
//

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
}
