//
//  AppUrlCompressHandler.swift
//  MacPacker
//
//  Created by Stephan Arenswald on 16.07.26.
//

import AppKit
import Core
import FinderMenu
import Foundation
import Swift7zip
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "url")

/// Writes `items` into a new archive at `destination` through the same
/// add/save path the UI uses. Without `options`, the format follows the
/// destination's extension and the rest the settings.
///
/// There is no window to show it in, so it goes to the progress window: that
/// comes up once the compress takes long enough, can cancel it, and stays up
/// to say why it failed.
/// - Returns: the archive written, its first volume when split; `nil` when
///   none was.
@MainActor
private func writeArchive(
    _ items: [URL],
    to destination: URL,
    options: CompressionOptions? = nil,
    catalog: ArchiveTypeCatalog,
    engineSelector: ArchiveEngineSelectorProtocol
) async -> URL? {
    log.notice("Compressing \(items.count) item(s) to \(destination.lastPathComponent)")
    let state = ArchiveState(catalog: catalog, engineSelector: engineSelector)
    // A save that hits a permission error asks for the folder and retries
    // once: the volumes of a split go beside the file a save panel granted.
    state.folderAccessProvider = { await FolderAccessStore.shared.ensureAccess(forFileIn: $0) }
    guard await state.compress(items, to: destination, options: options, showingProgress: true) else {
        if let error = state.error {
            log.error("Compress failed", context: ["error": error])
        } else {
            log.notice("Compress cancelled", context: ["file": destination.lastPathComponent])
        }
        return nil
    }
    // what the save reopened: the first volume, when it was split
    let written = state.url ?? destination
    log.notice("Compress done", context: ["file": written.lastPathComponent])
    return written
}

/// Finder actions "Compress to <name>.zip" and ".7z", optionally with the
/// date and time in the name, and "Compress to <name>.zip for Windows":
/// creates the archive next to the selected files without further questions
/// (one folder-access prompt is unavoidable under the sandbox).
class AppUrlCompressHandler: AppUrlHandler {
    private let catalog: ArchiveTypeCatalog
    private let engineSelector: ArchiveEngineSelectorProtocol

    init(catalog: ArchiveTypeCatalog, engineSelector: ArchiveEngineSelectorProtocol) {
        self.catalog = catalog
        self.engineSelector = engineSelector
    }

    func handle(appUrl: AppUrl, archiveWindowManager: ArchiveWindowManager) async {
        log.notice("Compress handler: \(appUrl.files.count) file(s)", context: ["target": appUrl.target.path])

        // access to the folder covers reading the inputs and writing the archive
        guard await FolderAccessStore.shared.ensureAccess(forFolder: appUrl.target) else {
            log.error("No access to \(appUrl.target.lastPathComponent) — cannot compress")
            return
        }
        let ext = appUrl.format ?? "zip"
        let name = appUrl.archiveName(
            CompressDestination.name(files: appUrl.files, target: appUrl.target, ext: ext),
            extension: ext
        )
        let dest = CompressDestination.unique(named: name, in: appUrl.target)
        // For Windows, Mac-specific data stays out whatever the setting says.
        let options = appUrl.action == .compressForWindows
            ? CompressionOptions(format: .zip, excludeMacData: true) : nil
        if let written = await writeArchive(appUrl.files, to: dest, options: options,
                                            catalog: self.catalog, engineSelector: self.engineSelector) {
            NSWorkspace.shared.activateFileViewerSelecting([written])
        }
    }
}

/// Finder action "Compress To…": the save panel for the selection — name,
/// place, format, and the password behind Options… — then writes it as
/// "Compress to" does, without a window (#382).
class AppUrlCompressToChosenFileHandler: AppUrlHandler {
    private let catalog: ArchiveTypeCatalog
    private let engineSelector: ArchiveEngineSelectorProtocol

    init(catalog: ArchiveTypeCatalog, engineSelector: ArchiveEngineSelectorProtocol) {
        self.catalog = catalog
        self.engineSelector = engineSelector
    }

    func handle(appUrl: AppUrl, archiveWindowManager: ArchiveWindowManager) async {
        log.notice("Compress-to handler: \(appUrl.files.count) item(s)")

        // the selection is read from its folder, wherever the archive goes
        guard await FolderAccessStore.shared.ensureAccess(forFolder: appUrl.target) else {
            log.error("No access to \(appUrl.target.lastPathComponent) — cannot compress")
            return
        }
        // A free name, as "Compress to" picks: x.zip selected must not offer
        // to replace itself.
        let options = ArchiveSaveOptions()
        let name = CompressDestination.unique(
            named: CompressDestination.name(files: appUrl.files, target: appUrl.target, ext: options.format.rawValue),
            in: appUrl.target
        ).lastPathComponent
        NSApp.activate(ignoringOtherApps: true)
        guard let picked = await ArchiveSavePanel.ask(options: options, name: name, in: appUrl.target) else {
            log.notice("Compress-to cancelled")
            return
        }
        if let written = await writeArchive(appUrl.files, to: picked.url, options: picked.options,
                                            catalog: self.catalog, engineSelector: self.engineSelector) {
            NSWorkspace.shared.activateFileViewerSelecting([written])
        }
    }
}

/// Finder action "Compress Each Item Separately": one zip per selected item,
/// each next to its source. One folder grant covers them all.
class AppUrlCompressEachHandler: AppUrlHandler {
    private let catalog: ArchiveTypeCatalog
    private let engineSelector: ArchiveEngineSelectorProtocol

    init(catalog: ArchiveTypeCatalog, engineSelector: ArchiveEngineSelectorProtocol) {
        self.catalog = catalog
        self.engineSelector = engineSelector
    }

    func handle(appUrl: AppUrl, archiveWindowManager: ArchiveWindowManager) async {
        log.notice("Compress-each handler: \(appUrl.files.count) item(s)")

        guard await FolderAccessStore.shared.ensureAccess(forFolder: appUrl.target) else {
            log.error("No access to \(appUrl.target.lastPathComponent) — cannot compress")
            return
        }
        var written: [URL] = []
        for item in appUrl.files {
            let dest = CompressDestination.unique(
                named: CompressDestination.name(files: [item], target: appUrl.target),
                in: appUrl.target
            )
            if let archive = await writeArchive([item], to: dest, catalog: self.catalog, engineSelector: self.engineSelector) {
                written.append(archive)
            }
        }
        if !written.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(written)
        }
    }
}

/// Finder action "Compress Contents of "<folder>"": zips what is inside the
/// folder, without the folder itself, as `<folder>.zip` next to it. The grant
/// on the surrounding folder covers reading the contents too.
class AppUrlCompressContentsHandler: AppUrlHandler {
    private let catalog: ArchiveTypeCatalog
    private let engineSelector: ArchiveEngineSelectorProtocol

    init(catalog: ArchiveTypeCatalog, engineSelector: ArchiveEngineSelectorProtocol) {
        self.catalog = catalog
        self.engineSelector = engineSelector
    }

    func handle(appUrl: AppUrl, archiveWindowManager: ArchiveWindowManager) async {
        guard let folder = appUrl.files.first else { return }
        log.notice("Compress-contents handler", context: ["folder": folder.lastPathComponent])

        guard await FolderAccessStore.shared.ensureAccess(forFolder: appUrl.target) else {
            log.error("No access to \(appUrl.target.lastPathComponent) — cannot compress")
            return
        }
        let contents: [URL]
        do {
            // the stored grant found above gives access only inside its scope (#278)
            contents = try Sandbox.accessSync(url: folder) {
                try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            }
        } catch {
            log.error("Could not list the folder", context: ["error": error.localizedDescription])
            return
        }
        guard !contents.isEmpty else {
            log.notice("Folder is empty — nothing to compress")
            return
        }
        let dest = CompressDestination.unique(
            named: CompressDestination.name(files: [folder], target: appUrl.target),
            in: appUrl.target
        )
        if let written = await writeArchive(contents, to: dest, catalog: self.catalog, engineSelector: self.engineSelector) {
            NSWorkspace.shared.activateFileViewerSelecting([written])
        }
    }
}

/// Finder action "Add to Archive…": opens a new-archive window pre-filled
/// with the selection; the user picks name/format/level on save.
class AppUrlAddToArchiveHandler: AppUrlHandler {

    func handle(appUrl: AppUrl, archiveWindowManager: ArchiveWindowManager) async {
        log.notice("Add-to-archive handler: \(appUrl.files.count) file(s)")

        // the selected files live in the target folder — one folder grant
        // makes them readable for the later save
        guard await FolderAccessStore.shared.ensureAccess(forFolder: appUrl.target) else {
            log.error("No access to \(appUrl.target.lastPathComponent) — cannot add to archive")
            return
        }
        archiveWindowManager.openCreateArchiveWindow(with: appUrl.files)
        NSApp.activate(ignoringOtherApps: true)
    }
}
