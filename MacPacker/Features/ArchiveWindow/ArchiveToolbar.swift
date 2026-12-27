//
//  ArchiveToolbar.swift
//  MacPacker
//
//  The archive window's toolbar: AppKit's own, as the sidebar's and the
//  inspector's splits run through it (#478, #500). SwiftUI's `.toolbar` doesn't
//  reach the window from inside a split view controller.
//

import AppKit
import ArchiveUI
import Combine
import Core

extension NSToolbarItem.Identifier {
    static let archiveBack = Self("archive.back")
    static let archiveAdd = Self("archive.add")
    static let archiveDelete = Self("archive.delete")
    static let archivePreview = Self("archive.preview")
    static let archiveExtractSelected = Self("archive.extractSelected")
    static let archiveExtractArchive = Self("archive.extractArchive")
    static let archiveTest = Self("archive.test")
    static let archiveMore = Self("archive.more")
    static let archiveSearch = Self("archive.search")
}

extension ArchiveWindowController: NSToolbarDelegate, NSToolbarItemValidation {

    func makeToolbar() -> NSToolbar {
        let toolbar = NSToolbar(identifier: "ArchiveWindow")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        // its display mode and items, the same in every archive window
        toolbar.autosavesConfiguration = true
        // #141 kept the display mode under a key of its own
        let saved = UserDefaults.standard.integer(forKey: Keys.toolbarDisplayMode)
        if saved > 0, let mode = NSToolbar.DisplayMode(rawValue: UInt(saved)) {
            toolbar.displayMode = mode
            UserDefaults.standard.removeObject(forKey: Keys.toolbarDisplayMode)
        }
        return toolbar
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator,
         .archiveBack, .archiveAdd, .archiveDelete, .flexibleSpace,
         .archivePreview, .archiveExtractSelected, .archiveExtractArchive, .flexibleSpace,
         .archiveTest, .flexibleSpace, .archiveMore, .flexibleSpace, .archiveSearch,
         .inspectorTrackingSeparator, .flexibleSpace, .toggleInspector]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [.space]
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier id: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        switch id {
        case .archiveBack:
            let item = button(id, .commonBack, symbol: "chevron.backward",
                              help: .archiveBrowseEnclosingFolder, action: #selector(goBack(_:)))
            item.isNavigational = true
            return item
        case .archiveAdd:
            return button(id, .commonAdd, symbol: "plus",
                          help: .archiveContentViewerAddHint, action: #selector(addFiles(_:)))
        case .archiveDelete:
            return button(id, .commonDelete, symbol: "trash",
                          help: .archiveBrowseDeleteSelectedHint, action: #selector(deleteSelected(_:)))
        case .archivePreview:
            return button(id, .commonPreview, image: "custom.document.badge.eye",
                          help: .archiveBrowseQuickLook, action: #selector(preview(_:)))
        case .archiveExtractSelected:
            let item = button(id, .commonExtractSelected, image: "custom.document.badge.arrow.down",
                              help: .commonExtractSelected, action: #selector(extractSelected(_:)))
            // short of room, as while a search is open, the other buttons go to
            // the overflow menu first: what a search finds is extracted next
            item.visibilityPriority = .high
            return item
        case .archiveExtractArchive:
            let item = button(id, .commonExtractArchive, image: "custom.shippingbox.badge.arrow.down",
                              help: .commonExtractArchive, action: #selector(extractArchive(_:)))
            item.visibilityPriority = .high
            return item
        case .archiveTest:
            return button(id, .commonTestArchive, symbol: "checkmark.seal",
                          help: .commonTestArchive, action: #selector(testArchive(_:)))
        case .archiveMore:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.label = String(localized: .commonMore)
            item.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
            item.showsIndicator = false
            item.menu = moreMenu()
            return item
        case .archiveSearch:
            let item = NSSearchToolbarItem(itemIdentifier: id)
            item.visibilityPriority = .high
            // narrower by the sidebar's button: beside an open search, as many of
            // the others stay in the toolbar as without it
            item.preferredWidthForSearchField -= 48
            let field = item.searchField
            field.setAccessibilityIdentifier(AccessibilityIdentifier.searchField)
            // as the user types, as Finder filters
            field.sendsSearchStringImmediately = true
            field.target = self
            field.action = #selector(search(_:))
            field.stringValue = archiveState.searchText
            field.isEnabled = archiveState.root != nil
            return item
        default:
            return nil
        }
    }

    /// With text in the toolbar, AppKit moves the Sidebar button into the
    /// overflow menu (») as soon as the sidebar is hidden, or too narrow for its
    /// label, however wide the window is. As a navigational item, beside Back,
    /// it stays.
    func toolbarWillAddItem(_ notification: Notification) {
        guard let toolbar = notification.object as? NSToolbar,
              let item = notification.userInfo?["item"] as? NSToolbarItem,
              item.itemIdentifier == .toggleSidebar else { return }
        sidebarButton = toolbar.publisher(for: \.displayMode)
            .sink { item.isNavigational = $0 != .iconOnly }
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        let state = archiveState
        switch item.itemIdentifier {
        case .archiveBack: return state.canGoUp
        case .archiveAdd: return state.canAddHere
        case .archiveDelete: return state.canRemove(state.selectedItems)
        case .archivePreview, .archiveExtractSelected: return state.canReadArchive && !state.selectedItems.isEmpty
        case .archiveExtractArchive, .archiveTest: return state.canReadArchive
        default: return true
        }
    }

    /// AppKit validates the items after an event; an archive loads without one.
    func updateToolbar() {
        window?.toolbar?.validateVisibleItems()
        guard let field = searchItem?.searchField else { return }
        // search filters what the window lists: on the start page, nothing
        field.isEnabled = archiveState.root != nil
        // -SearchQuery, and a search the window ends by itself, going into a folder
        if field.stringValue != archiveState.searchText {
            field.stringValue = archiveState.searchText
        }
    }

    /// Edit ▸ Find.
    func beginSearch() {
        searchItem?.beginSearchInteraction()
    }

    private var searchItem: NSSearchToolbarItem? {
        window?.toolbar?.items.first { $0.itemIdentifier == .archiveSearch } as? NSSearchToolbarItem
    }

    private func button(
        _ id: NSToolbarItem.Identifier,
        _ label: LocalizedStringResource,
        symbol: String? = nil,
        image: String? = nil,
        help: LocalizedStringResource,
        action: Selector
    ) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = String(localized: label)
        item.toolTip = String(localized: help)
        item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            ?? image.flatMap { NSImage(named: $0) }
        item.isBordered = true
        item.target = self
        item.action = action
        return item
    }

    // MARK: Actions

    @objc private func goBack(_ sender: Any?) {
        archiveState.openParent()
    }

    /// Adds the files and folders the user picks where the window is.
    @objc private func addFiles(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: .commonAdd)
        let state = archiveState
        panel.begin { response in
            guard response == .OK else { return }
            Task { @MainActor in
                state.add(urls: panel.urls)
            }
        }
    }

    @objc private func deleteSelected(_ sender: Any?) {
        archiveState.remove(items: archiveState.selectedItems)
    }

    @objc private func preview(_ sender: Any?) {
        archiveState.updateSelectedItemForQuickLook()
    }

    @objc private func extractSelected(_ sender: Any?) {
        let state = archiveState
        let items = state.selectedItems
        NSOpenPanel.chooseExtractionFolder { state.extract(items: items, to: $0, smart: Keys.smartExtractionEnabled()) }
    }

    @objc private func extractArchive(_ sender: Any?) {
        let state = archiveState
        NSOpenPanel.chooseExtractionFolder { state.extract(to: $0, smart: Keys.smartExtractionEnabled()) }
    }

    @objc private func testArchive(_ sender: Any?) {
        if let url = archiveState.url { archiveState.test(url) }
    }

    @objc private func search(_ sender: NSSearchField) {
        archiveState.search(sender.stringValue)
    }

    // MARK: More menu

    private func moreMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(entry(String(localized: .commonQuickCompressWindow), symbol: "shippingbox",
                           action: #selector(quickCompress(_:))))
        menu.addItem(.separator())
        menu.addItem(entry(String(localized: .commonSettings), symbol: "gear", action: #selector(showSettings(_:))))
        menu.addItem(.separator())
        menu.addItem(entry(String(localized: .archiveContentViewerArchiveInfo), symbol: "info.circle",
                           action: #selector(showArchiveInfo(_:))))
        menu.addItem(.separator())

        var smile = [link(String(localized: .feedbackStarRepo), URL(string: Constants.gitHubLink))]
        #if STORE
        smile.append(link(String(localized: .feedbackAppStoreReview), URL(string: Constants.appStoreReviewLink)))
        #endif
        menu.addItem(submenu(String(localized: .feedbackSendSmile), symbol: "face.smiling", smile))
        menu.addItem(link(String(localized: .commonHelpWithTranslation),
                          URL(string: "https://poeditor.com/join/project/J2Qq2SUzYr"), symbol: "flag"))
        menu.addItem(submenu(String(localized: .contactMenuIntro), symbol: "exclamationmark.bubble", [
            link(String(localized: .contactFeature),
                 URL(string: "https://github.com/sarensw/MacPacker/issues/new?assignees=&labels=enhancement&projects=&template=&title="),
                 symbol: "shippingbox"),
            link(String(localized: .contactBug),
                 URL(string: "https://github.com/sarensw/MacPacker/issues/new?assignees=&labels=bug&projects=&template=bug_report.md&title="),
                 symbol: "ladybug"),
            link(String(localized: .contactEmail(Constants.supportMail)),
                 URL(string: "mailto:\(Constants.supportMail)"), symbol: "mail"),
        ]))
        menu.addItem(.separator())

        menu.addItem(submenu(String(localized: .LeanBytes.moreApps), symbol: "square.grid.2x2", [
            app(Constants.otherAppFlowMoose, String(localized: .LeanBytes.flowMooseShort),
                Constants.otherAppFlowMooseURL, icon: "AppIcon_FlowMoose"),
            app(Constants.otherAppFileFillet, String(localized: .LeanBytes.fileFilletShort),
                Constants.otherAppFileFilletURL, icon: "AppIcon_FileFillet"),
            app(Constants.otherAppFrameBeast, String(localized: .LeanBytes.frameBeast),
                Constants.otherAppFrameBeastURL, icon: "AppIcon_FrameBeast"),
            app(Constants.otherAppTailBeat, String(localized: .LeanBytes.tailBeatShort),
                Constants.otherAppTailBeatURL, icon: "AppIcon_TailBeat"),
        ]))
        menu.addItem(link(String(localized: .commonWebsite),
                          URL(string: "https://macpacker.app/?utm_source=macpacker&utm_content=moremenu&utm_medium=ui")))
        menu.addItem(link(Constants.otherAppGitHub, URL(string: "https://github.com/sarensw/MacPacker/")))
        menu.addItem(link("Discord", Constants.discordURL))
        menu.addItem(entry(String(localized: .commonAbout(Bundle.main.displayName)), symbol: "info.circle",
                           action: #selector(showAbout(_:))))
        return menu
    }

    private func entry(_ title: String, symbol: String? = nil, action: Selector?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        // as SwiftUI's .titleAndIcon had them: macOS 27 hides a menu's images unless asked
        if #available(macOS 27, *) { item.preferredImageVisibility = .visible }
        return item
    }

    private func link(_ title: String, _ url: URL?, symbol: String? = nil) -> NSMenuItem {
        let item = entry(title, symbol: symbol, action: #selector(openLink(_:)))
        item.representedObject = url
        return item
    }

    private func app(_ name: String, _ about: String, _ url: URL, icon: String) -> NSMenuItem {
        let item = link(name, url)
        item.image = .menuIcon(named: icon)
        item.subtitle = about
        return item
    }

    private func submenu(_ title: String, symbol: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = entry(title, symbol: symbol, action: nil)
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        item.submenu = menu
        return item
    }

    @objc private func openLink(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func quickCompress(_ sender: Any?) {
        openQuickCompressWindow()
    }

    @objc private func showSettings(_ sender: Any?) {
        appState.selectedSettingsTab = .general
        openSettings?()
    }

    @objc private func showAbout(_ sender: Any?) {
        appState.selectedSettingsTab = .about
        openSettings?()
    }

    @objc private func showArchiveInfo(_ sender: Any?) {
        if let url = archiveState.url { contentService.openGetInfoWnd(for: [url]) }
    }
}

extension NSImage {
    static func menuIcon(named name: String, pointSize: CGFloat = 24) -> NSImage {
        let src = NSImage(imageLiteralResourceName: name)
        src.size = NSSize(width: pointSize, height: pointSize)
        return src
    }
}
