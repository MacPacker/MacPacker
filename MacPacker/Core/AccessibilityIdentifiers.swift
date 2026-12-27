//
//  AccessibilityIdentifiers.swift
//  MacPacker
//

import AppKit

/// Stable names for the windows and controls that something other than a mouse
/// needs to address: VoiceOver, the XCUITests, and the screenshot plan.
///
/// An identifier is not a label. Labels are translated, so anything matching on
/// one breaks in fourteen languages; identifiers never change, which is exactly
/// why automation should target them. They are also invisible to users, so
/// naming one costs nothing.
enum AccessibilityIdentifier {
    /// The archive window's toolbar search field (`ArchiveToolbar.swift`).
    static let searchField = "archive.searchField"
    /// The inspector on the right of an archive window (`InspectorView`):
    /// folded away, it is gone or has no width.
    static let inspector = "archive.inspector"

    /// An archive window, which is the start page while it holds no archive.
    static let archiveWindow = "archive.window"
    static let welcomeWindow = "welcome.window"
    /// The floating Quick Compress (drop) window.
    static let quickCompressWindow = "quickCompress.window"
    /// The extraction and compression progress window.
    static let progressWindow = "progress.window"
    /// The window with the checksums of files selected in Finder.
    static let checksumsWindow = "checksums.window"
    /// Settings ▸ General ▸ Show hidden files. Its row label is a separate text,
    /// so the toggle itself has no name to find it by.
    static let showHiddenFilesSetting = "settings.showHiddenFiles"
}
