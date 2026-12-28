//
//  NameConflictPrompt.swift
//  MacPacker
//

import AppKit
import Core
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "extract")

/// Asks what Finder asks when a copy meets a name that is taken, in its words
/// and with its buttons (#494).
@MainActor
enum NameConflictPrompt {
    /// Asks about one conflict after the other, before anything is extracted.
    /// - Returns: the answers, or nil when the user stopped it all: then
    ///   nothing is extracted, as Finder takes back what it had copied
    static func answers(for conflicts: [NameConflict], in window: NSWindow?) async -> [NameConflict.Answer]? {
        var answers: [NameConflict.Answer] = []
        var rest = conflicts[...]
        while let conflict = rest.first {
            guard let (choice, toAll) = await ask(about: conflict, offersAll: rest.count > 1, in: window) else { return nil }
            // the others are asked about: for them it is no choice
            let answered = toAll ? rest.filter { offered(for: $0).contains(choice) } : [conflict]
            answers += answered.map { NameConflict.Answer($0, choice) }
            rest = rest.filter { !answered.contains($0) }[...]
        }
        return answers
    }

    private static func ask(
        about conflict: NameConflict, offersAll: Bool, in window: NSWindow?
    ) async -> (choice: NameConflict.Choice, toAll: Bool)? {
        let alert = NSAlert()
        alert.messageText = String(localized: message(for: conflict))
        let choices = offered(for: conflict)
        for choice in choices { alert.addButton(withTitle: String(localized: title(of: choice))) }
        // Return answers nothing, as in Finder: it would replace
        alert.buttons[0].keyEquivalent = ""
        alert.addButton(withTitle: String(localized: .archiveConflictStop)).keyEquivalent = "\u{1b}"
        if offersAll {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = String(localized: .archiveConflictApplyToAll)
        }
        let response = if let window { await alert.beginSheetModal(for: window) } else { alert.runModal() }
        let button = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        // Stop, or a sheet its window took along
        guard choices.indices.contains(button) else { return nil }
        return (choices[button], alert.suppressionButton?.state == .on)
    }

    /// Finder's: two folders are merged or replaced, all else is replaced or
    /// kept beside it.
    private static func offered(for conflict: NameConflict) -> [NameConflict.Choice] {
        conflict.areFolders ? [.merge, .replace] : [.replace, .keepBoth]
    }

    private static func title(of choice: NameConflict.Choice) -> LocalizedStringResource {
        switch choice {
        case .replace: .archiveConflictReplace
        case .keepBoth: .archiveConflictKeepBoth
        case .merge: .archiveConflictMerge
        }
    }

    private static func message(for conflict: NameConflict) -> LocalizedStringResource {
        switch (conflict.areFolders, conflict.existing) {
        case (false, .unknown): .archiveConflictItem(conflict.name)
        case (false, .older): .archiveConflictItemOlder(conflict.name)
        case (false, .newer): .archiveConflictItemNewer(conflict.name)
        case (true, .unknown): .archiveConflictFolder(conflict.name)
        case (true, .older): .archiveConflictFolderOlder(conflict.name)
        case (true, .newer): .archiveConflictFolderNewer(conflict.name)
        }
    }
}

extension ArchiveState {
    /// Extracts `items`, or everything when nil, to a folder the user picked
    /// from this archive's window, asking first about names taken there.
    func extractAsking(_ items: [ArchiveItem]?, to folder: URL, in window: NSWindow?) async {
        let root = root
        let smart = Keys.smartExtractionEnabled()
        let conflicts = await nameConflicts(extracting: items, to: folder, smart: smart)
        guard let answers = await NameConflictPrompt.answers(for: conflicts, in: window) else {
            log.notice("Extraction stopped at a taken name")
            return
        }
        // The folder can be gone by now: smart extraction would make it anew.
        // And the archive can have changed while the question was open.
        guard await Task.detached(operation: { Favorites.exists(folder.resolvingSymlinksInPath()) }).value,
              !isSaving, self.root === root else {
            log.notice("Extraction dropped: the folder is gone, or the archive changed")
            return
        }
        if let items {
            guard items.allSatisfy({ entries[$0.id] === $0 }) else { return }
            extract(items: items, to: folder, smart: smart, answers: answers)
        } else {
            extract(to: folder, smart: smart, answers: answers)
        }
    }
}
