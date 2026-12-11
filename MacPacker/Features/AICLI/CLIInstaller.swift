//
//  CLIInstaller.swift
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
import CryptoKit
import Foundation
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "cli")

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
enum CLIInstaller {
    static let toolName = "macpacker"

    private static let bookmarkKey = "cliInstallFolderBookmark"
    private static let versionKey = "cliInstalledVersion"
    /// Debug builds only: where the zip comes from instead, e.g. a local
    /// server: `defaults write <bundle id> cliDownloadURL http://127.0.0.1:8765/macpacker-cli.zip`
    private static let downloadOverrideKey = "cliDownloadURL"

    enum Failure: LocalizedError {
        case cancelled
        case download(String)
        case checksum
        case unpack(String)
        case place(String)

        var errorDescription: String? {
            switch self {
            case .cancelled: nil
            case .download(let why): String(localized: .aiCliErrorDownload(why))
            case .checksum: String(localized: .aiCliErrorChecksum)
            case .unpack(let why): String(localized: .aiCliErrorUnpack(why))
            case .place(let why): String(localized: .aiCliErrorPlace(why))
            }
        }
    }

    // MARK: Where it comes from

    /// The app's own version: the CLI built from the same tag as the app.
    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    /// `macpacker-cli.zip` on the GitHub release of this app's tag; its
    /// checksum is the same URL with `.sha256`.
    static var downloadURL: URL {
        #if DEBUG
        if let override = UserDefaults.standard.string(forKey: downloadOverrideKey),
           let url = URL(string: override) {
            return url
        }
        #endif
        return URL(string: "https://github.com/sarensw/MacPacker/releases/download/v\(appVersion)/macpacker-cli.zip")!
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

    static var installedVersion: String? {
        installedFolder == nil ? nil : UserDefaults.standard.string(forKey: versionKey)
    }

    // MARK: Install, update, uninstall

    /// Downloads the tool, checks it, and writes it into the folder the user
    /// points at — or the remembered one, so an update is a single click.
    static func install(reusingLocation: Bool = true) async throws {
        let staged = try await download()
        let remembered = reusingLocation ? installedFolder : nil
        let folder = try remembered ?? chooseFolder()
        let accessed = folder.startAccessingSecurityScopedResource()
        defer { if accessed { folder.stopAccessingSecurityScopedResource() } }

        let destination = folder.appendingPathComponent(toolName)
        do {
            // Homebrew's link is Homebrew's to replace
            if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: destination.path),
               target.contains("Cellar/") {
                throw Failure.place("\(destination.path) belongs to Homebrew")
            }
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: staged, to: destination)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
            // notarized, so Gatekeeper accepts it quarantined too; clearing the
            // flag saves the online check on the first run
            try? (destination as NSURL).setResourceValue(nil, forKey: .quarantinePropertiesKey)
        } catch let failure as Failure {
            throw failure
        } catch where (error as NSError).code == NSFileWriteNoPermissionError {
            // /usr/local/bin is root's on a Mac without Homebrew, and the
            // panel's grant is not root
            throw Failure.place(String(localized: .aiCliErrorNotWritable(folder.path)))
        } catch {
            throw Failure.place(error.localizedDescription)
        }
        remember(folder)
        log.notice("Installed the command-line tool", context: ["folder": folder.path, "version": appVersion])
    }

    static func uninstall() throws {
        guard let folder = installedFolder else { return }
        let accessed = folder.startAccessingSecurityScopedResource()
        defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
        try FileManager.default.removeItem(at: folder.appendingPathComponent(toolName))
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: versionKey)
        log.notice("Removed the command-line tool", context: ["folder": folder.path])
    }

    // MARK: Steps

    /// Fetches the zip and its checksum into the container, verifies, unpacks.
    private static func download() async throws -> URL {
        let zipURL = downloadURL
        let sumURL = zipURL.appendingPathExtension("sha256")
        let zipData: Data
        let expected: String
        do {
            zipData = try await fetch(zipURL)
            expected = String(decoding: try await fetch(sumURL), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: " ").first.map(String.init) ?? ""
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.download(error.localizedDescription)
        }
        // verify before unpacking: a damaged or substituted download is never
        // written anywhere, let alone made executable
        let digest = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
        guard !expected.isEmpty, digest.caseInsensitiveCompare(expected) == .orderedSame else {
            throw Failure.checksum
        }

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("cli-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let zip = work.appendingPathComponent("macpacker-cli.zip")
        try zipData.write(to: zip)

        let unpack = Process()
        unpack.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unpack.arguments = ["-x", "-k", zip.path, work.path]
        unpack.standardError = FileHandle.nullDevice
        do { try unpack.run() } catch { throw Failure.unpack(error.localizedDescription) }
        unpack.waitUntilExit()
        guard unpack.terminationStatus == 0 else { throw Failure.unpack("ditto \(unpack.terminationStatus)") }

        let tool = work.appendingPathComponent(toolName)
        guard FileManager.default.fileExists(atPath: tool.path) else {
            throw Failure.unpack("no \(toolName) in the download")
        }
        return tool
    }

    private static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw Failure.download("\(url.lastPathComponent): HTTP \(http.statusCode)")
        }
        return data
    }

    /// Folders on PATH, those the user owns first: the panel's grant does not
    /// confer root, so a root-owned /usr/local/bin would only fail.
    private static var candidateFolders: [URL] {
        let candidates = ["/opt/homebrew/bin", "/usr/local/bin"].map { URL(fileURLWithPath: $0) }
            + [".local/bin", "bin"].map { FileManager.realHome.appendingPathComponent($0) }
        let existing = candidates.filter { FileManager.default.fileExists(atPath: $0.path) }
        return existing.filter(ownedByUser) + existing.filter { !ownedByUser($0) } + [FileManager.realHome]
    }

    private static func ownedByUser(_ url: URL) -> Bool {
        let owner = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.ownerAccountID]
        return (owner as? NSNumber)?.uint32Value == getuid()
    }

    /// Opens on the first good candidate, so the click is a confirmation.
    private static func chooseFolder() throws -> URL {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: .aiCliInstallHere)
        panel.message = String(localized: .aiCliChooseToolFolder)
        panel.directoryURL = candidateFolders.first
        guard panel.runModal() == .OK, let chosen = panel.url else { throw Failure.cancelled }
        return chosen
    }

    private static func remember(_ folder: URL) {
        UserDefaults.standard.set(appVersion, forKey: versionKey)
        if let data = try? folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
    }
}
