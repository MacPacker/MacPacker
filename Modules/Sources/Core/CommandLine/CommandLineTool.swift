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

    public enum Failure: LocalizedError, Equatable {
        /// Homebrew's link: Homebrew's to replace or remove.
        case homebrew(URL)
        /// A folder by the tool's name.
        case folder(URL)

        public var errorDescription: String? {
            switch self {
            case .homebrew(let url): "\(url.path) belongs to Homebrew"
            case .folder(let url): "\(url.path) is a folder"
            }
        }
    }

    /// Copies `tool` into `folder` as `macpacker`, executable, in place of an
    /// earlier copy. Never in place of a folder, nor of Homebrew's link.
    @discardableResult
    public static func place(_ tool: URL, in folder: URL) throws -> URL {
        let destination = folder.appendingPathComponent(name, isDirectory: false)
        if try removable(destination) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: tool, to: destination)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        return destination
    }

    /// Removes `macpacker` from `folder`, as long as it is a file or a link of
    /// our own. Returns whether there was one.
    @discardableResult
    public static func remove(from folder: URL) throws -> Bool {
        let destination = folder.appendingPathComponent(name, isDirectory: false)
        guard try removable(destination) else { return false }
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

    /// The first `macpacker` in `folders` that is ours to replace: one Settings
    /// no longer remembers installing, or a download put there by hand.
    /// Homebrew's link and a folder of that name are not.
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

    /// Whether something is at `destination` that is ours to replace.
    private static func removable(_ destination: URL) throws -> Bool {
        // not following a link: a link to a folder is replaced, the folder stays
        guard let type = (try? FileManager.default.attributesOfItem(atPath: destination.path))?[.type] as? FileAttributeType else {
            return false
        }
        if isHomebrewLink(destination) { throw Failure.homebrew(destination) }
        if type == .typeDirectory { throw Failure.folder(destination) }
        return true
    }

    // MARK: Downloads

    /// The tool's zip on the GitHub release tagged `tag`; its checksum is the
    /// same URL with `.sha256`.
    public static func downloadURL(tag: String) -> URL {
        URL(string: "https://github.com/MacPacker/MacPacker/releases/download/\(tag)/macpacker-cli.zip")!
    }

    /// The newest release, pre-releases included: a TestFlight build has no
    /// release of its own version until that version is released.
    public static let newestReleaseQuery = URL(string: "https://api.github.com/repos/MacPacker/MacPacker/releases?per_page=1")!

    /// The tag of the newest release in GitHub's answer to `newestReleaseQuery`.
    public static func newestTag(in answer: Data) -> String? {
        struct Release: Decodable { let tag_name: String }
        return (try? JSONDecoder().decode([Release].self, from: answer))?.first?.tag_name
    }
}
