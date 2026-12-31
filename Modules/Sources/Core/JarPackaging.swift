//
//  JarPackaging.swift
//  Modules
//
//  What makes a zip a Java archive: the classes at its root, and a manifest
//  that comes first, where the `jar` tool puts it and `JarInputStream` looks.
//

import Foundation
import Swift7zip

/// How a new archive is laid out when it is saved as jar.
public struct JarPackaging: Sendable {
    /// Whether an archive without a manifest gets a minimal one.
    public var addsManifest: Bool
    /// Whether the one folder that holds everything is left out, so that what it
    /// holds is at the root: class paths start there.
    public var leavesOutEnclosingFolder: Bool

    public init(addsManifest: Bool, leavesOutEnclosingFolder: Bool) {
        self.addsManifest = addsManifest
        self.leavesOutEnclosingFolder = leavesOutEnclosingFolder
    }

    private static let folderName = "META-INF"
    private static let manifestName = "MANIFEST.MF"
    private static let minimalManifest = Data("Manifest-Version: 1.0\r\n\r\n".utf8)

    /// The additions of a new archive, laid out as a jar.
    public func apply(to items: [ArchiveUpdateItem]) -> [ArchiveUpdateItem] {
        // first, so that a stray `.DS_Store` does not hide a lone folder
        var items = items.excludingMacData()
        if leavesOutEnclosingFolder, let folder = Self.enclosingFolder(of: items) {
            items = items.compactMap { $0.movedUp(outOf: folder) }
        }
        return withManifestFirst(items)
    }

    /// The top-level folder all of `items` lie in, unless it has to stay.
    private static func enclosingFolder(of items: [ArchiveUpdateItem]) -> String? {
        guard items.count > 1,
              let folder = items.first?.addedPath?.split(separator: "/").first.map(String.init),
              !startsAPackage(folder), !isSame(folder, folderName) else { return nil }
        var isFolder = false
        for item in items {
            guard let path = item.addedPath else { return nil }
            if path == folder {
                guard case .addDirectory = item else { return nil }
                isFolder = true
            } else if !path.hasPrefix(folder + "/") {
                return nil
            }
        }
        return isFolder ? folder : nil
    }

    /// Whether `name` looks like the first part of a Java package (`com`, `io`):
    /// without it, no class below would be found under its name.
    private static func startsAPackage(_ name: String) -> Bool {
        let name = name.lowercased()
        return ["com", "org", "net", "edu", "gov", "mil", "int"].contains(name)
            || (name.count == 2 && name.allSatisfy { $0.isASCII && $0.isLetter })
    }

    /// Java finds the manifest and its folder whatever their case.
    private static func isSame(_ path: String?, _ other: String) -> Bool {
        path?.lowercased() == other.lowercased()
    }

    /// `items` with `META-INF` and the manifest in front, in this order. The rest
    /// keeps its order.
    private func withManifestFirst(_ items: [ArchiveUpdateItem]) -> [ArchiveUpdateItem] {
        var rest = items
        var folder: ArchiveUpdateItem?
        if let index = rest.firstIndex(where: { Self.isSame($0.addedPath, Self.folderName) }) {
            // a file by that name leaves no place for a manifest
            guard case .addDirectory = rest[index] else { return items }
            folder = rest.remove(at: index)
        }
        var manifest: ArchiveUpdateItem?
        if let index = rest.firstIndex(where: { Self.isSame($0.addedPath, Self.folderName + "/" + Self.manifestName) }) {
            manifest = rest.remove(at: index)
        } else if addsManifest {
            manifest = .addData(
                archivePath: (folder?.addedPath ?? Self.folderName) + "/" + Self.manifestName,
                data: Self.minimalManifest,
                modificationDate: Date())
            folder = folder ?? .addDirectory(archivePath: Self.folderName, modificationDate: Date())
        }
        return [folder, manifest].compactMap { $0 } + rest
    }
}

private extension ArchiveUpdateItem {
    /// This addition without `folder` in front of its path; nil for the folder itself.
    func movedUp(outOf folder: String) -> ArchiveUpdateItem? {
        guard let path = addedPath, path != folder else { return nil }
        let newPath = String(path.dropFirst(folder.count + 1))
        switch self {
        case .addFile(_, let diskPath, let date, let permissions):
            return .addFile(archivePath: newPath, diskPath: diskPath, modificationDate: date, posixPermissions: permissions)
        case .addData(_, let data, let date, let permissions):
            return .addData(archivePath: newPath, data: data, modificationDate: date, posixPermissions: permissions)
        case .addDirectory(_, let diskPath, let date, let permissions):
            return .addDirectory(archivePath: newPath, diskPath: diskPath, modificationDate: date, posixPermissions: permissions)
        case .remove, .move:
            return self
        }
    }
}
