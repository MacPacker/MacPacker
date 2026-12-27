//
//  ArchiveWindow.swift
//  MacPacker
//
//  Created by Stephan Arenswald on 21.09.25.
//

import AppKit
import ArchiveUI
import Combine
import Core
import SwiftUI
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "lifecycle")

class ArchiveWindowController: NSWindowController, NSWindowDelegate {
    let archiveState: ArchiveState
    let appState: AppState

    let contentService: ArchiveContentService = ArchiveContentService()

    var willCloseHandler: (() -> Void)?
    var didBecomeMain: (() -> Void)?

    private var cancellables = Set<AnyCancellable>()
    /// Keeps the toolbar's Sidebar button in sight (`toolbarWillAddItem`).
    var sidebarButton: AnyCancellable?
    private let openArchiveInNewWindow: @MainActor (URL) -> Void
    let openQuickCompressWindow: @MainActor () -> Void
    /// Opens Settings, for the toolbar's More menu: SwiftUI hands the action
    /// only to a view, so the window's content passes it on.
    var openSettings: OpenSettingsAction?
    /// The card over the toolbar that opens a file dragged over the window,
    /// while the list adds it (#251 G2).
    private lazy var dropCard: ArchiveDropCard = {
        let card = ArchiveDropCard()
        card.open = { [weak self] urls in
            guard let self else { return }
            self.dropCard.hide()
            for url in urls {
                log.notice("Drop → open in a new window", context: ["file": url.lastPathComponent])
                self.openArchiveInNewWindow(url)
            }
        }
        card.onLeave = { [weak self] phase in self?.fileDrag(phase) }
        return card
    }()
    
    init(
        archiveState: ArchiveState,
        appState: AppState,
        dropCompressor: DropCompressor,
        quickCompressOptions: ArchiveSaveOptions,
        openQuickCompressWindow: @escaping @MainActor () -> Void,
        openArchiveInNewWindow: @escaping @MainActor (URL) -> Void,
        cascadeFrom: NSWindow? = nil
    ) {
        self.archiveState = archiveState
        self.appState = appState
        self.openArchiveInNewWindow = openArchiveInNewWindow
        self.openQuickCompressWindow = openQuickCompressWindow

        let window = ArchiveWindow()
        window.isRestorable = false
        window.setAccessibilityIdentifier(AccessibilityIdentifier.archiveWindow)
        super.init(window: window)

        // the list, on its left the folders to extract to (#500), and on its
        // right Apple's own full-height inspector (#478)
        let content = NSHostingController(rootView: ContentView(keepOpenSettings: { [weak self] in self?.openSettings = $0 })
            .environmentObject(appState)
            .environmentObject(archiveState)
            .environmentObject(dropCompressor)
            .environmentObject(quickCompressOptions)
            .environment(\.openArchiveInNewWindow, openArchiveInNewWindow)
            .environment(\.fileDragOverWindow, { [weak self] phase in self?.fileDrag(phase) })
            .environment(\.openQuickCompressWindow, openQuickCompressWindow))
        // its .navigationTitle and .navigationSubtitle name the window
        content.sceneBridgingOptions = [.title]
        let sidebar = NSHostingController(rootView: FavoritesSidebar()
            .environmentObject(archiveState)
            .environment(\.fileDragOverWindow, { [weak self] phase in self?.fileDrag(phase) }))
        // a drag that leaves the window over the inspector takes the card down too
        let inspector = NSHostingController(rootView: InspectorView(archiveState: archiveState)
            .onDrop(of: [.fileURL], delegate: WindowDragTracker { [weak self] phase in self?.fileDrag(phase) }))
        // the split view keeps their width: SwiftUI's ideal one would snap it to the minimum
        sidebar.sizingOptions = [.minSize]
        inspector.sizingOptions = [.minSize]
        let split = ArchiveSplitViewController(
            state: archiveState, sidebar: sidebar, content: content, inspector: inspector)
        window.contentViewController = split
        // the view controller sized the window to its view, which has no size yet
        window.setContentSize(NSSize(width: 800, height: 500))
        window.toolbar = makeToolbar()
        window.toolbarStyle = .unified
        split.hideUnwantedSidebar()

        if let cascadeFrom {
            // macOS convention: inherit the size of the window in use, step
            // down-right. `.zero` asks for the next point without moving anything,
            // so the existing window stays put.
            window.setFrame(cascadeFrom.frame, display: false)
            window.setFrameTopLeftPoint(window.cascadeTopLeft(from: .zero))
            log.info("window placed cascaded frame=\(NSStringFromRect(window.frame))")
        } else if !window.setFrameUsingName(Self.frameName)
                    || !WindowFramePlacement.isUsable(window.frame, on: NSScreen.screens.map(\.visibleFrame)) {
            // nothing remembered, or remembered on a display that is gone —
            // an off-screen window looks like one that never opened
            window.center()
            log.info("window placed centered frame=\(NSStringFromRect(window.frame))")
        } else {
            log.info("window placed restored frame=\(NSStringFromRect(window.frame))")
        }
        // only now: told of the resizes of setting it up, it would remember
        // those as the frame to open the next window with
        window.delegate = self

        // native unsaved-changes affordance: the close button shows a dot while
        // there are pending edits (mirrors NSDocument's isDocumentEdited)
        archiveState.pendingChangesPublisher
            .sink { [weak window] edited in window?.isDocumentEdited = edited }
            .store(in: &cancellables)

        // read once the change is made: objectWillChange comes before it
        archiveState.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.updateToolbar() }
            .store(in: &cancellables)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    /// A file dragged over the list, or another part of the window: the card
    /// over the toolbar shows while it is over the window, if the list can
    /// take it. A read-only archive has its one card over the whole window.
    func fileDrag(_ phase: ArchiveFileDrag) {
        guard let window else { return }
        log.debug("File drag over the window", context: ["phase": "\(phase)"])
        switch phase {
        case .entered:
            guard archiveState.hasArchive, archiveState.canBeEdited else { return }
            let first = (NSPasteboard(name: .drag).readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
            ) as? [URL])?.first
            dropCard.show(over: window, createsArchive: first.map { !archiveState.looksLikeArchive(url: $0) } ?? false)
        case .exited:
            // still over the window: into another part of it, the card's included
            if !window.frame.contains(NSEvent.mouseLocation) { dropCard.hide() }
        case .ended:
            dropCard.hide()
        }
    }

    /// A single shared entry, not one per window: rewritten by whichever window the
    /// user last moved or resized, and read only when no window is open. A new window
    /// alongside others copies the main window instead. `setFrameAutosaveName` cannot
    /// do this — one live window owns the name, every later one silently gets none.
    private static let frameName = "ArchiveWindow"

    func windowDidResize(_ notification: Notification) { rememberFrame(notification) }
    func windowDidMove(_ notification: Notification) { rememberFrame(notification) }

    private func rememberFrame(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        window.saveFrame(usingName: Self.frameName)
        log.info("window frame remembered \(NSStringFromRect(window.frame))")
    }

    /// Set while the close waits for what is on its way: a second click
    /// would ask twice.
    private var isSettlingToClose = false

    /// Closing a window with unsaved edits asks to save first, like a document
    /// (this is a plain NSWindow, not an NSDocument, so it's wired by hand).
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard archiveState.canBeEdited, !archiveState.isSaving else { return true }
        // A save in an editor, or a file still being read in, is not a pending
        // change yet: closed now, it would go without a word. Asked once it's in.
        if let settling = archiveState.settleChanges() {
            if !isSettlingToClose {
                isSettlingToClose = true
                log.notice("Close waits for changes on their way")
                Task { @MainActor [weak self] in
                    await settling.value
                    guard let self else { return }
                    self.isSettlingToClose = false
                    if self.windowShouldClose(sender) { sender.close() }
                }
            }
            return false
        }
        guard archiveState.hasPendingChanges else { return true }

        let name = archiveState.name ?? String(localized: .archiveSaveDefaultName)
        let alert = NSAlert()
        alert.messageText = String(localized: .archiveSaveUnsavedChangesPrompt(name))
        alert.informativeText = String(localized: .archiveSaveUnsavedChangesWarning)
        alert.addButton(withTitle: String(localized: .commonSave))
        alert.addButton(withTitle: String(localized: .commonCancel))
        alert.addButton(withTitle: String(localized: .archiveSaveDiscardChanges))
        alert.buttons[1].keyEquivalent = "\u{1b}"                                  // Esc = Cancel
        alert.buttons[2].keyEquivalent = "d"; alert.buttons[2].keyEquivalentModifierMask = .command  // ⌘D = Don't Save

        alert.beginSheetModal(for: sender) { [weak self] response in
            switch response {
            case .alertFirstButtonReturn: self?.saveThenClose(window: sender) // Save
            case .alertThirdButtonReturn: sender.close()                      // Don't Save
            default: break                                                     // Cancel
            }
        }
        return false
    }

    /// Saves the pending changes and closes the window once the write finishes.
    /// A cancelled save panel (new archive) or a failed write keeps it open.
    private func saveThenClose(window: NSWindow) {
        let closeWhenSaved: (Task<Void, Never>?) -> Void = { [weak self] task in
            guard let self, let task else { return }
            Task { @MainActor in
                await task.value
                if !self.archiveState.hasPendingChanges { window.close() }
            }
        }
        if archiveState.url == nil {
            ArchiveSavePanel.runAndSave(state: archiveState, window: window, onSave: closeWhenSaved)
        } else {
            closeWhenSaved(archiveState.save())
        }
    }

    /// Back from the editor: what was saved there comes back as an unsaved change.
    func windowDidBecomeKey(_ notification: Notification) {
        archiveState.takeBackEdits()
    }

    func windowWillClose(_ notification: Notification) {
        archiveState.clean()
        willCloseHandler?()
    }
}

class ArchiveWindow: NSWindow {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
    }
}

/// The archive window's list, on its left the sidebar of favorite folders
/// (#500) and, on its right, Apple's own full-height inspector (#478), with the
/// toolbar split above them. Shown or not in every window alike, as the View
/// menu says they are; the inspector never on the start page, which has nothing
/// to inspect.
final class ArchiveSplitViewController: NSSplitViewController, NSToolbarItemValidation {
    private let state: ArchiveState
    private let sidebar: NSSplitViewItem
    private let inspector: NSSplitViewItem
    private var subscriptions = Set<AnyCancellable>()
    private var collapses: [NSKeyValueObservation] = []

    init(state: ArchiveState, sidebar: NSViewController, content: NSViewController, inspector: NSViewController) {
        self.state = state
        self.sidebar = NSSplitViewItem(sidebarWithViewController: sidebar)
        self.inspector = NSSplitViewItem(inspectorWithViewController: inspector)
        super.init(nibName: nil, bundle: nil)
        self.sidebar.minimumThickness = 140
        self.sidebar.maximumThickness = 300
        // a narrow window keeps it: collapsed, it would be hidden in every window
        self.sidebar.canCollapseFromWindowResize = false
        sidebar.view.frame.size.width = 180
        addSplitViewItem(self.sidebar)
        addSplitViewItem(NSSplitViewItem(viewController: content))
        self.inspector.minimumThickness = 260
        self.inspector.maximumThickness = 440
        // its first width, at which a checksum shows four groups to a line
        inspector.view.frame.size.width = 300
        self.inspector.isCollapsed = !isInspectorWanted
        addSplitViewItem(self.inspector)

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .map { _ in () }
            .merge(with: state.$hasArchive.removeDuplicates().map { _ in () })
            // read once the change is made: a @Published sends before it
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.follow() } }
            .store(in: &subscriptions)
        // dragged shut by its edge: hidden as with the button, in every window
        collapses = [
            self.sidebar.observe(\.isCollapsed) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    guard let self, self.sidebar.isCollapsed, self.isSidebarWanted else { return }
                    UserDefaults.standard.set(false, forKey: Keys.showFavoritesSidebar)
                }
            },
            self.inspector.observe(\.isCollapsed) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    guard let self, self.inspector.isCollapsed, self.isInspectorWanted else { return }
                    UserDefaults.standard.set(false, forKey: Keys.showsInspector)
                }
            },
        ]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var isSidebarWanted: Bool {
        UserDefaults.standard.bool(forKey: Keys.showFavoritesSidebar)
    }

    private var isInspectorWanted: Bool {
        UserDefaults.standard.bool(forKey: Keys.showsInspector) && state.hasArchive
    }

    private func follow() {
        if sidebar.isCollapsed == isSidebarWanted {
            sidebar.animator().isCollapsed = !isSidebarWanted
        }
        if inspector.isCollapsed == isInspectorWanted {
            inspector.animator().isCollapsed = !isInspectorWanted
        }
    }

    /// Called once the window has its toolbar: with the sidebar hidden before
    /// that, macOS 27.0 puts its button into the toolbar's overflow menu (»),
    /// however wide the window is.
    func hideUnwantedSidebar() {
        sidebar.isCollapsed = !isSidebarWanted
    }

    /// The toolbar's Sidebar button does what View ▸ Show Sidebar does.
    override func toggleSidebar(_ sender: Any?) {
        let defaults = UserDefaults.standard
        defaults.set(!defaults.bool(forKey: Keys.showFavoritesSidebar), forKey: Keys.showFavoritesSidebar)
    }

    /// The toolbar's Inspector button does what View ▸ Show Inspector does.
    override func toggleInspector(_ sender: Any?) {
        let defaults = UserDefaults.standard
        defaults.set(!defaults.bool(forKey: Keys.showsInspector), forKey: Keys.showsInspector)
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        item.action != #selector(toggleInspector(_:)) || state.hasArchive
    }
}

/// Lets a window's content open a *different* archive in a new window (the
/// ⌥-drag-to-open gesture) without holding — or cycling with — the window manager.
/// `ArchiveWindowController` injects a weakly-captured closure from the manager.
private struct OpenArchiveInNewWindowKey: EnvironmentKey {
    static let defaultValue: @MainActor (URL) -> Void = { _ in }
}

extension EnvironmentValues {
    var openArchiveInNewWindow: @MainActor (URL) -> Void {
        get { self[OpenArchiveInNewWindowKey.self] }
        set { self[OpenArchiveInNewWindowKey.self] = newValue }
    }
}

/// Opens the floating quick-compress window. An action, not state, so it travels
/// as a closure rather than as an object a view has to hold.
private struct OpenQuickCompressWindowKey: EnvironmentKey {
    static let defaultValue: @MainActor () -> Void = { }
}

extension EnvironmentValues {
    var openQuickCompressWindow: @MainActor () -> Void {
        get { self[OpenQuickCompressWindowKey.self] }
        set { self[OpenQuickCompressWindowKey.self] = newValue }
    }
}
