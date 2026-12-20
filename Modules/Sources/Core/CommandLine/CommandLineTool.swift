//
//  CommandLineTool.swift
//  Core
//
//  The `macpacker` command-line tool as Settings ▸ CLI installs it: put
//  into a folder on PATH, or taken out of it, and where a download of it is.
//

import Foundation

public enum CommandLineTool {
    public static let name = "macpacker"

    /// The section `scripts/build-command-line-tool.sh` links the version into. Every build
    /// of the tool holds this name, and a file of the user's called `macpacker`
    /// does not: it is how Settings tells the tool from theirs. Keep it.
    public static let versionSection = "__mp_version"

    public enum Failure: LocalizedError, Equatable {
        /// Homebrew's link: Homebrew's to replace or remove.
        case homebrew(URL)
        /// A folder by the tool's name.
        case folder(URL)
        /// A file by the tool's name that is not the tool: the user's own.
        case notTheTool(URL)

        public var errorDescription: String? {
            switch self {
            case .homebrew(let url): "\(url.path) belongs to Homebrew"
            case .folder(let url): "\(url.path) is a folder"
            case .notTheTool(let url): "\(url.path) is not MacPacker's command-line tool"
            }
        }
    }

    /// Copies `tool` into `folder` as `macpacker`, executable, in place of an
    /// earlier copy: never of a folder, a file of the user's, or Homebrew's
    /// link. The copy is made beside it and renamed over it once complete, so
    /// a copy that fails leaves the earlier one working.
    @discardableResult
    public static func place(_ tool: URL, in folder: URL) throws -> URL {
        let destination = folder.appendingPathComponent(name, isDirectory: false)
        _ = try ours(destination)
        let staged = folder.appendingPathComponent(".\(name)-\(UUID().uuidString)", isDirectory: false)
        do {
            try FileManager.default.copyItem(at: tool, to: staged)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staged.path)
            // over a link, the link is replaced and what it points at stays
            guard rename(staged.path, destination.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
        return destination
    }

    /// Removes `macpacker` from `folder`, as long as it is the tool or a link
    /// that is not Homebrew's. Returns whether there was one.
    @discardableResult
    public static func remove(from folder: URL) throws -> Bool {
        let destination = folder.appendingPathComponent(name, isDirectory: false)
        guard try ours(destination) else { return false }
        try FileManager.default.removeItem(at: destination)
        return true
    }

    /// The `macpacker` Homebrew installed, if there is one: Settings leaves it
    /// to Homebrew. Homebrew's two standard places, Apple silicon's first.
    // ponytail: a custom HOMEBREW_PREFIX goes unseen here; place/remove still
    // refuse its link
    public static func homebrewInstall(
        prefixes: [URL] = ["/opt/homebrew", "/usr/local"].map { URL(fileURLWithPath: $0) }
    ) -> URL? {
        prefixes.map { $0.appendingPathComponent("bin/\(name)", isDirectory: false) }.first(where: isHomebrewLink)
    }

    /// The first `macpacker` in `folders` that may be ours: one Settings no
    /// longer remembers installing, or a download put there by hand. Homebrew's
    /// link and a folder of that name are not. Found without reading it;
    /// Update and Uninstall check that it is the tool.
    public static func existingCopy(in folders: [URL]) -> URL? {
        folders.map { $0.appendingPathComponent(name, isDirectory: false) }.first { (try? removable($0)) == true }
    }

    /// A path as Settings shows it: under the home folder as `~/…`, as the
    /// agents' skills folders read. NSString's tilde abbreviation would take a
    /// sandboxed app's container for home.
    public static func displayPath(_ url: URL, home: URL) -> String {
        let path = url.path, home = home.path
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    /// A link into Homebrew's Cellar (a formula) or Caskroom (a cask). A
    /// sandboxed app may read the link, though not what it points at.
    static func isHomebrewLink(_ url: URL) -> Bool {
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) else { return false }
        return target.contains("Cellar/") || target.contains("Caskroom/")
    }

    /// Whether something is at `destination` that is not a folder nor
    /// Homebrew's link. Settings shows it without reading it: under the
    /// sandbox it may not be able to until the user grants the folder.
    private static func removable(_ destination: URL) throws -> Bool {
        // not following a link: a link to a folder is replaced, the folder stays
        guard let type = (try? FileManager.default.attributesOfItem(atPath: destination.path))?[.type] as? FileAttributeType else {
            return false
        }
        if isHomebrewLink(destination) { throw Failure.homebrew(destination) }
        if type == .typeDirectory { throw Failure.folder(destination) }
        return true
    }

    /// `removable`, and a file there holds the tool: only the tool, or a link,
    /// is ever replaced or removed. Read inside the folder's grant.
    private static func ours(_ destination: URL) throws -> Bool {
        guard try removable(destination) else { return false }
        let isLink = (try? FileManager.default.attributesOfItem(atPath: destination.path))?[.type] as? FileAttributeType == .typeSymbolicLink
        // ponytail: reads the whole file, a few MB, once per install or removal
        guard isLink || (try? Data(contentsOf: destination, options: .mappedIfSafe))?.range(of: Data(versionSection.utf8)) != nil else {
            throw Failure.notTheTool(destination)
        }
        return true
    }

    // MARK: Downloads

    private static let zipName = "macpacker-command-line-tool.zip"

    /// The tool's zip on the GitHub release tagged `tag`; its checksum is the
    /// same URL with `.sha256`.
    public static func downloadURL(tag: String) -> URL {
        URL(string: "https://github.com/MacPacker/MacPacker/releases/download/\(tag)/\(zipName)")!
    }

    /// The newest releases, pre-releases included: a TestFlight build has no
    /// release of its own version until that version is released.
    public static let newestReleaseQuery = URL(string: "https://api.github.com/repos/MacPacker/MacPacker/releases?per_page=10")!

    /// The tag of the newest release that has the tool, in GitHub's answer to
    /// `newestReleaseQuery`. A beta gets the tool some minutes after the app,
    /// and not at all when its run fails half-way.
    public static func newestTag(in answer: Data) -> String? {
        struct Release: Decodable {
            struct File: Decodable { let name: String }
            let tag_name: String
            let assets: [File]
        }
        return (try? JSONDecoder().decode([Release].self, from: answer))?
            .first { Set($0.assets.map(\.name)).isSuperset(of: [zipName, zipName + ".sha256"]) }?.tag_name
    }
}
