//
//  ArchiveSearchFieldSync.swift
//  ArchiveUI
//
//  Keeps the archive window's toolbar search field in sync with
//  `ArchiveState.searchText` without overwriting keystrokes that have not
//  reached `search(_:)` yet (#527).
//

import AppKit

/// Tracks the search text last exchanged with the toolbar's search field so
/// `updateToolbar()` only writes changes that came from outside the field
/// (`-SearchQuery`, entering a folder, closing the archive).
@MainActor
public final class ArchiveSearchFieldSync {
    private var lastSynced: String

    public init(_ initial: String = "") {
        lastSynced = initial
    }

    /// Initializes the field when it is inserted into the toolbar.
    public func attach(_ field: NSSearchField, stateText: String) {
        field.stringValue = stateText
        lastSynced = stateText
    }

    /// Records the state text after the field delivered user input to
    /// `ArchiveState.search(_:)`, so queued toolbar updates for that change
    /// do not overwrite newer keystrokes already in the field.
    public func recordFieldInput(stateText: String) {
        lastSynced = stateText
    }

    /// Writes `stateText` to `field` only when it changed outside the field.
    public func update(_ field: NSSearchField, stateText: String) {
        guard stateText != lastSynced else { return }
        lastSynced = stateText
        if field.stringValue != stateText {
            field.stringValue = stateText
        }
    }
}
