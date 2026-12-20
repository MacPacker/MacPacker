//
//  CommandLineInstaller.swift
//  MacPacker
//
//  Downloads and installs the `macpacker` command-line tool. Modeled on
//  FrameBeast's installer.
//
//  The tool is not inside the app: every executable in a Mac App Store bundle
//  has to be sandboxed, and a sandboxed tool cannot read the paths it is given
//  (argv grants no file access). So it ships as its own notarized file on the
//  app's GitHub release, the same for every edition, and the app fetches it
//  on demand: one install path instead of two.
//
//  The app is sandboxed too, so it downloads into its own container and asks
//  for the destination with an open panel. That click is the grant; a
//  security-scoped bookmark keeps it, so updating later takes one click.
//

import AppKit
import Core
import CryptoKit
import Foundation
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "commandline")

extension FileManager {
    /// The user's real home. In a sandboxed app `NSHomeDirectory()` is the
    /// container; the password database is not redirected.
    static var realHome: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir))
        }
        return URL(fileURLWithPath: NSHomeDirectory())
    }
}

@MainActor
enum CommandLineInstaller {
    static let toolName = "macpacker"

    private static let bookmarkKey = "commandLineInstallFolderBookmark"
    private static let installedByKey = "commandLineInstalledByBuild"
    /// Debug builds only: where the zip comes from instead, e.g. a local
    /// server: `defaults write <bundle id> commandLineDownloadURL http://127.0.0.1:8765/macpacker-command-line-tool.zip`
    private static let downloadOverrideKey = "commandLineDownloadURL"

    enum Failure: LocalizedError {
        case cancelled
        /// The release has no such file: reported as a download failure.
        case notFound
        /// Any step of an install, with its reason: the system's words
        /// mostly, which macOS has translated already.
        case install(String)
        case remove(String)

        var errorDescription: String? {
            switch self {
            case .cancelled: nil
            case .notFound: String(localized: .commandLineErrorInstall("HTTP 404"))
            case .install(let why): String(localized: .commandLineErrorInstall(why))
            case .remove(let why): String(localized: .commandLineErrorUninstall(why))
            }
        }
    }

    // MARK: Where it comes from

    /// The app's own version: the tool built from the same tag as the app.
    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    /// Debug builds only: the zip from `commandLineDownloadURL` instead of a release.
    private static var downloadOverride: URL? {
        #if DEBUG
        UserDefaults.standard.string(forKey: downloadOverrideKey).flatMap(URL.init(string:))
        #else
        nil
        #endif
    }

    // MARK: What is installed

    /// The folder granted at install time, if the tool is still in it. Always
    /// the URL the bookmark resolved to: only that one carries the grant.
    static var installedFolder: URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let folder = try? URL(resolvingBookmarkData: data, options: .withSecurityScope,
                                    relativeTo: nil, bookmarkDataIsStale: &stale), !stale
        else { return nil }
        let accessed = folder.startAccessingSecurityScopedResource()
        defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
        // fileExists, not isExecutableFile: outside the container the sandbox
        // answers false for the latter even for a file the user owns
        return FileManager.default.fileExists(atPath: folder.appendingPathComponent(toolName).path) ? folder : nil
    }

    /// The MacPacker build that installed the tool: another one means the app
    /// was updated since. Not its version: every TestFlight build of 1.5.0 is
    /// 1.5.0. Nor the tool's, which a TestFlight build's never equals.
    static var installedByBuild: String? {
        installedFolder == nil ? nil : UserDefaults.standard.string(forKey: installedByKey)
    }

    /// The folder of a `macpacker` on PATH that this MacPacker does not
    /// remember installing. Update and Uninstall ask for it in the panel first.
    static var foundFolder: URL? {
        CommandLineTool.existingCopy(in: toolFolders)?.deletingLastPathComponent()
    }

    // MARK: Install, update, uninstall

    /// Downloads the tool, checks it, and writes it into the folder the user
    /// points at — or the remembered one, so an update is a single click. It
    /// stays quarantined: it is notarized, and Gatekeeper checks it once, on
    /// its first run.
    static func install(reusingLocation: Bool = true, startingIn start: URL? = nil) async throws {
        let (staged, version) = try await download()
        defer { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
        let remembered = reusingLocation ? installedFolder : nil
        let folder = try remembered ?? chooseFolder(startingIn: start)
        let accessed = folder.startAccessingSecurityScopedResource()
        defer { if accessed { folder.stopAccessingSecurityScopedResource() } }

        do {
            // a folder of root's, such as /usr/local/bin on a Mac without
            // Homebrew, fails here: the panel's grant is not root
            try CommandLineTool.place(staged, in: folder)
        } catch {
            throw Failure.install(error.localizedDescription)
        }
        remember(folder)
        log.notice("Installed the command-line tool", context: ["folder": folder.path, "version": version])
    }

    /// Removes the tool from the remembered folder, or from a copy's folder
    /// `start` once the panel grants it.
    static func uninstall(startingIn start: URL? = nil) throws {
        guard let folder = try installedFolder
            ?? start.map({ try chooseFolder(startingIn: $0, prompt: String(localized: .commandLineUninstall), message: nil) })
        else { return }
        let accessed = folder.startAccessingSecurityScopedResource()
        defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
        do {
            try CommandLineTool.remove(from: folder)
        } catch {
            throw Failure.remove(error.localizedDescription)
        }
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: installedByKey)
        log.notice("Removed the command-line tool", context: ["folder": folder.path])
    }

    // MARK: Steps

    /// Fetches the zip and its checksum into the container, verifies, unpacks.
    /// - Returns: the tool, in a folder of its own, and its version.
    private static func download() async throws -> (tool: URL, version: String) {
        var version = appVersion
        var zipURL = downloadOverride ?? CommandLineTool.downloadURL(tag: "v\(version)")
        var zipData: Data
        let expected: String
        do {
            do {
                zipData = try await fetch(zipURL)
            } catch Failure.notFound where downloadOverride == nil {
                // a TestFlight build, whose version has no release until it is
                // released, or a beta whose tool is not there yet: the newest
                // tool there is
                let tag = try await newestReleaseTag()
                version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                zipURL = CommandLineTool.downloadURL(tag: tag)
                zipData = try await fetch(zipURL)
            }
            expected = String(decoding: try await fetch(zipURL.appendingPathExtension("sha256")), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: " ").first.map(String.init) ?? ""
        } catch Failure.notFound {
            throw Failure.install("\(zipURL.lastPathComponent): HTTP 404")
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.install(error.localizedDescription)
        }
        // verify before unpacking: a damaged or substituted download is never
        // written anywhere, let alone made executable
        let digest = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
        guard !expected.isEmpty, digest.caseInsensitiveCompare(expected) == .orderedSame else {
            throw Failure.install(String(localized: .archiveTestChecksumMismatch))
        }

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("command-line-tool-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let zip = work.appendingPathComponent("macpacker-command-line-tool.zip")
            try zipData.write(to: zip)
            // unpacked as MacPacker unpacks any zip; nothing is asked: the
            // folder is the app's own
            var actions = ArchiveActions(services: ArchiveServices(), progressCenter: ExtractionProgressCenter())
            actions.folderAccessProvider = { _ in true }
            let unpacked = await actions.extract(zip, into: work, smart: false)
            try? FileManager.default.removeItem(at: zip)
            if case .failed(let why) = unpacked.outcome { throw Failure.install(why) }
            let tool = work.appendingPathComponent(toolName)
            guard FileManager.default.fileExists(atPath: tool.path) else {
                throw Failure.install("no \(toolName) in the download")
            }
            return (tool, version)
        } catch {
            try? FileManager.default.removeItem(at: work)
            throw (error as? Failure) ?? Failure.install(error.localizedDescription)
        }
    }

    /// The tag of the newest release that has the tool, pre-releases included.
    private static func newestReleaseTag() async throws -> String {
        var request = URLRequest(url: CommandLineTool.newestReleaseQuery)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let tag = CommandLineTool.newestTag(in: data) else {
            throw Failure.notFound
        }
        return tag
    }

    private static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            if http.statusCode == 404 { throw Failure.notFound }
            throw Failure.install("\(url.lastPathComponent): HTTP \(http.statusCode)")
        }
        return data
    }

    /// The folders on PATH the tool is put into, those that exist.
    private static var toolFolders: [URL] {
        (["/opt/homebrew/bin", "/usr/local/bin"].map { URL(fileURLWithPath: $0) }
            + [".local/bin", "bin"].map { FileManager.realHome.appendingPathComponent($0) })
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Folders on PATH, those the user owns first: the panel's grant does not
    /// confer root, so a root-owned /usr/local/bin would only fail.
    private static var candidateFolders: [URL] {
        let existing = toolFolders
        return existing.filter(ownedByUser) + existing.filter { !ownedByUser($0) } + [FileManager.realHome]
    }

    private static func ownedByUser(_ url: URL) -> Bool {
        let owner = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.ownerAccountID]
        return (owner as? NSNumber)?.uint32Value == getuid()
    }

    /// Opens on `start`, or the first good candidate, so the click is a
    /// confirmation.
    private static func chooseFolder(
        startingIn start: URL?,
        prompt: String = String(localized: .commandLineInstallHere),
        message: String? = String(localized: .commandLineChooseToolFolder)
    ) throws -> URL {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        panel.message = message
        panel.directoryURL = start ?? candidateFolders.first
        guard panel.runModal() == .OK, let chosen = panel.url else { throw Failure.cancelled }
        return chosen
    }

    private static func remember(_ folder: URL) {
        UserDefaults.standard.set(Bundle.main.appBuild, forKey: installedByKey)
        if let data = try? folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
    }
}
