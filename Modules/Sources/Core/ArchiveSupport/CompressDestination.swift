//
//  CompressDestination.swift
//  Modules
//
//  Where a "compress these files" action puts its archive, and what it calls it.
//  Shared by the Finder "Compress to …" action, its menu label (the Finder
//  extension builds the name the same way) and the drop window — one rule, so a
//  drop and a right-click on the same selection produce the same file.
//

import Foundation
import Swift7zip

public enum CompressDestination {

    /// The archive name for a selection: one item → its own stem, several → the
    /// folder they sit in. `ext` is the format extension without a dot ("zip", "7z").
    ///
    /// A folder's stem is its whole name: "A vs. B" and "Photos.2024" have no
    /// extension (#481). A file or package loses only what `pathExtension`
    /// calls one, as NSString does; `URL.deletingPathExtension()` also cuts
    /// "Notes vs. Plan" at its last period.
    public static func name(files: [URL], target: URL, ext: String = "zip") -> String {
        if files.count == 1, let only = files.first {
            let name = only.lastPathComponent
            let values = try? only.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let isFolder = values?.isDirectory == true && values?.isPackage != true
            return (isFolder ? name : (name as NSString).deletingPathExtension) + "." + ext
        }
        return target.lastPathComponent + "." + ext
    }

    /// First non-existing variant of `name` in `dir`: "x.zip", "x 2.zip", "x 3.zip", …
    /// Never overwrites — a repeated drop of the same selection makes a new file.
    /// So does any volume of a split archive: "x.zip.001", "x.zip.002", …
    /// A tarball's number goes before its whole ending: "x 2.tar.gz".
    public static func unique(named name: String, in dir: URL) -> URL {
        let ext = CompressionOptions.Format(fileName: name)?.rawValue ?? (name as NSString).pathExtension
        let stem = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
        var candidate = dir.appendingPathComponent(name)
        var counter = 2
        while taken(candidate) {
            candidate = dir.appendingPathComponent("\(stem) \(counter).\(ext)")
            counter += 1
        }
        return candidate
    }

    private static func taken(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
            || SevenZipArchive.existingVolume(of: url) != nil
    }
}
