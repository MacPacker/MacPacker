//
//  ExtractedApps.swift
//  Modules
//

import Foundation

/// The apps an extraction put into an Applications folder, for macOS to run
/// from there rather than from a hidden copy, where they can't update
/// themselves (#477).
///
/// Only those: the hidden copy keeps a downloaded app away from the files that
/// came along with it. Putting an app into Applications installs it, as moving
/// it there in Finder does. One extracted anywhere else, or inside a folder,
/// keeps that protection.
public enum ExtractedApps {
    /// Has macOS run the apps from where they are. Set once, as the app
    /// launches, by a build that can: a sandboxed process can't, and what an
    /// unsandboxed one writes, as the command-line tool, isn't quarantined.
    nonisolated(unsafe) public static var runInPlace: (@Sendable ([URL]) -> Void)?

    /// The Mac's Applications folder and the user's own. In the sandbox
    /// `NSHomeDirectory()` is the container, so the home comes from the account.
    static let applicationsFolders: [URL] = {
        let home = getpwuid(getuid()).map { URL(fileURLWithPath: String(cString: $0.pointee.pw_dir), isDirectory: true) }
        return [URL(fileURLWithPath: "/Applications", isDirectory: true), home?.appending(component: "Applications")]
            .compactMap { $0 }
    }()

    /// The apps among `placed` that went right into one of `folders`, each with
    /// the apps within it: its updater is one. In a folder inside them, which
    /// may be one that smart extraction made, an app has files beside it. A
    /// link is not followed.
    static func installed(_ placed: [URL], into folders: [URL]) -> [URL] {
        let isApp = { (url: URL) in
            url.pathExtension.lowercased() == "app"
                && (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        // where they are, not where a link in their place leads: Downloads, say
        let folders = folders.map {
            $0.deletingLastPathComponent().resolvingSymlinksInPath().appending(component: $0.lastPathComponent).path
        }
        return placed.flatMap { app -> [URL] in
            guard isApp(app),
                  folders.contains(app.deletingLastPathComponent().resolvingSymlinksInPath().path) else { return [] }
            let inside = FileManager.default.enumerator(at: app, includingPropertiesForKeys: [.isDirectoryKey])
            return [app] + (inside?.compactMap { $0 as? URL }.filter(isApp) ?? [])
        }
    }
}
