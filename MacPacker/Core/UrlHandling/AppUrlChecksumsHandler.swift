//
//  AppUrlChecksumsHandler.swift
//  MacPacker
//
//  Created by Claude on 11.12.26.
//

import AppKit
import Core
import FinderMenu
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "url")

/// Finder actions "Checksums…" and "Verify Checksum from Clipboard" (#233):
/// a window with the checksums of the selected files. Verify checks them
/// against the clipboard and leaves the focus in Finder.
class AppUrlChecksumsHandler: AppUrlHandler {

    func handle(appUrl: AppUrl, archiveWindowManager: ArchiveWindowManager) async {
        log.notice("Checksums handler: \(appUrl.files.count) file(s)", context: ["action": appUrl.action.rawValue])

        // the selected files share one folder: a single grant covers them all
        guard await FolderAccessStore.shared.ensureAccess(forFolder: appUrl.target) else {
            log.error("No access to \(appUrl.target.lastPathComponent) — cannot read checksums")
            return
        }
        let expected = appUrl.action == .verifyChecksum ? NSPasteboard.general.string(forType: .string) ?? "" : nil
        ChecksumsWindowController.show(
            ChecksumsState(files: appUrl.files, expected: expected),
            activates: appUrl.action.bringsAppToFront
        )
    }
}
