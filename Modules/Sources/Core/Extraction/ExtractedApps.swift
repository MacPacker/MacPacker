//
//  ExtractedApps.swift
//  Modules
//

import Foundation

/// The apps an extraction put in place, for macOS to run from there rather
/// than from a hidden copy, where they can't update themselves (#477).
public enum ExtractedApps {
    /// Has macOS run the apps from where they are. Set once, as the app
    /// launches, by a build that can: a sandboxed process can't, and what an
    /// unsandboxed one writes, as the command-line tool, isn't quarantined.
    nonisolated(unsafe) public static var runInPlace: (@Sendable ([URL]) -> Void)?

    /// Every app among `items` and inside them, those within another app
    /// included: its updater is one. A link is not followed.
    static func apps(in items: [URL]) -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey]
        let isApp = { (url: URL) in
            url.pathExtension.lowercased() == "app" && (try? url.resourceValues(forKeys: keys).isDirectory) == true
        }
        return items.flatMap { item -> [URL] in
            guard (try? item.resourceValues(forKeys: keys).isDirectory) == true else { return [] }
            let inside = FileManager.default.enumerator(at: item, includingPropertiesForKeys: Array(keys))
            return [item].filter(isApp) + (inside?.compactMap { $0 as? URL }.filter(isApp) ?? [])
        }
    }
}
