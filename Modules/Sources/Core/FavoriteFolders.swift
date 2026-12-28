//
//  FavoriteFolders.swift
//  Modules
//

import Foundation

/// The order in the sidebar. Paths stay put when a bookmark follows a folder
/// to the Trash, and an unmounted volume keeps its place until it comes back.
public struct FavoriteFolders: Equatable, Sendable {
    public private(set) var urls: [URL] = []
    /// Settings always lists these in the same order, independent of sidebar order.
    public let standardURLs: [URL]
    public var otherURLs: [URL] { urls.filter { !standardURLs.contains($0) } }
    /// The Mac's Applications folder and the user's own, in a build that can't
    /// take them: macOS runs an app put there from a hidden copy, where it
    /// can't update itself, unless Finder puts it there (#477) or the direct
    /// build's helper has it run in place (`ExtractedApps`).
    private let applications: [URL]

    /// A saved empty list means the user removed the last favorite.
    public init(paths: [String]?, home: URL?, downloads: URL?, takesApplications: Bool = false) {
        let desktop = home?.appendingPathComponent("Desktop", isDirectory: true)
        let documents = home?.appendingPathComponent("Documents", isDirectory: true)
        let macApplications = URL(fileURLWithPath: "/Applications", isDirectory: true)
        applications = takesApplications ? [] : [
            macApplications,
            home?.appendingPathComponent("Applications", isDirectory: true)
        ].compactMap { $0.flatMap(Self.normalized) }
        var standard: [URL] = []
        for case let url? in [
            home, desktop, documents, downloads, takesApplications ? macApplications : nil,
            home?.appendingPathComponent("Pictures", isDirectory: true),
            home?.appendingPathComponent("Movies", isDirectory: true),
            home?.appendingPathComponent("Music", isDirectory: true)
        ] {
            Self.append(url, to: &standard)
        }
        standardURLs = standard

        if let paths {
            for path in paths where path.hasPrefix("/") {
                add(URL(fileURLWithPath: path, isDirectory: true))
            }
        } else {
            for case let url? in [desktop, downloads, documents, takesApplications ? macApplications : nil] { add(url) }
        }
    }

    public var paths: [String] { urls.map(\.path) }

    /// A folder, not a file or a package: Finder drops an app as a directory,
    /// and extracting into one would break its signature.
    public static func accepts(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return values?.isDirectory == true && values?.isPackage != true
    }

    private static func normalized(_ url: URL) -> URL? {
        guard url.isFileURL else { return nil }
        return FolderAccess.folder(for: url, isDirectory: true).standardizedFileURL
    }

    private static func append(_ url: URL, to urls: inout [URL]) {
        guard let folder = normalized(url) else { return }
        if !urls.contains(folder) { urls.append(folder) }
    }

    public func contains(_ url: URL) -> Bool {
        guard let folder = Self.normalized(url) else { return false }
        return urls.contains(folder)
    }

    public func isApplications(_ url: URL) -> Bool {
        guard let folder = Self.normalized(url) else { return false }
        return applications.contains(folder)
    }

    public mutating func add(_ url: URL) {
        if !isApplications(url) { Self.append(url, to: &urls) }
    }

    public mutating func remove(_ url: URL) {
        guard let folder = Self.normalized(url) else { return }
        urls.removeAll { $0 == folder }
    }

    /// The proposed insertion row is measured before the dragged row comes out.
    public mutating func move(_ url: URL, before row: Int) {
        guard let index = urls.firstIndex(of: url), (0...urls.count).contains(row) else { return }
        urls.remove(at: index)
        urls.insert(url, at: row > index ? row - 1 : row)
    }

    public func missing(exists: (URL) -> Bool) -> Set<URL> {
        Set(urls.filter { !exists($0) })
    }
}
