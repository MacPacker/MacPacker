//
//  FavoritesSidebar.swift
//  MacPacker
//

import AppKit
import ArchiveUI
import Core
import SwiftUI
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "favorites")

/// Settings and all open archive windows share the same favorites and order.
@MainActor
final class Favorites: ObservableObject {
    static let shared = Favorites()

    #if STORE
    private static let takesApplications = false
    #else
    private static let takesApplications = true
    #endif

    @Published var folders = FavoriteFolders(
        paths: UserDefaults.standard.stringArray(forKey: Keys.favoriteFolders),
        home: FolderAccessStore.homeFolder,
        downloads: FolderAccessStore.downloadsFolder,
        takesApplications: takesApplications
    ) {
        didSet { UserDefaults.standard.set(folders.paths, forKey: Keys.favoriteFolders) }
    }

    private var openPanel: NSOpenPanel?

    /// One panel for every + there is. A second one would open right on top of
    /// the first, and be left there, looking the same, once a folder is added.
    func chooseFolders(allowsMultipleSelection: Bool, refusesApplications: Binding<Bool>) {
        if let openPanel { return openPanel.makeKeyAndOrderFront(nil) }
        let panel = NSOpenPanel()
        openPanel = panel
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = allowsMultipleSelection
        panel.prompt = String(localized: .commonAdd)
        panel.begin { response in
            self.openPanel = nil
            if response == .OK { refusesApplications.wrappedValue = self.add(panel.urls) }
        }
    }

    /// Whether an Applications folder was among them. It is left out, and
    /// `applicationsRefused` says why.
    func add(_ urls: [URL]) -> Bool {
        for url in urls where FavoriteFolders.accepts(url) && !folders.isApplications(url) {
            // Keep the grant even for an existing favorite picked again in the panel.
            // The bookmark key includes the trailing slash. A file URL from
            // the drag pasteboard can omit it even for a directory.
            let folder = url.hasDirectoryPath ? url : FolderAccess.folder(for: url, isDirectory: true)
            Sandbox.storeBookmark(url: folder)
            folders.add(folder)
        }
        return urls.contains(where: folders.isApplications)
    }

    /// The sandbox can refuse even a metadata read before the first grant.
    /// Keep that folder actionable so extraction can ask for access.
    nonisolated static func exists(_ folder: URL) -> Bool {
        Sandbox.accessSync(url: folder) {
            do {
                var folder = folder
                folder.removeAllCachedResourceValues()
                return try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
            } catch CocoaError.fileReadNoPermission {
                return true
            } catch {
                return false
            }
        }
    }
}

extension View {
    /// Says why an Applications folder is no favorite. A sheet: a modal alert
    /// held up the drop it answered, and the dragged folder's image stayed on
    /// screen until it was closed.
    func applicationsRefused(_ isPresented: Binding<Bool>) -> some View {
        let applications = FileManager.default.displayName(atPath: "/Applications")
        return alert(
            Text(.archiveSidebarCantBeFavorite(applications)),
            isPresented: isPresented
        ) {
            // none of its own: macOS adds an OK that Return presses
        } message: {
            Text(.archiveSidebarAppsCantUpdate(applications))
        }
    }
}

struct FavoritesSidebar: View {
    @EnvironmentObject private var state: ArchiveState
    @Environment(\.fileDragOverWindow) private var fileDragOverWindow
    @ObservedObject private var favorites = Favorites.shared
    @State private var missing: Set<URL> = []
    @State private var refresh = 0
    @State private var refusesApplications = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(.archiveSidebarExtractTo)
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            FavoriteTable(state: state, folders: favorites.folders, missing: missing)
            Divider()
            Button {
                favorites.chooseFolders(allowsMultipleSelection: false, refusesApplications: $refusesApplications)
            } label: {
                Label {
                    Text(.commonAdd)
                } icon: {
                    Image(systemName: "plus")
                }
                .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help(.commonAdd)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .onDrop(of: [.fileURL], delegate: FolderDrop(fileDrag: fileDragOverWindow, refusesApplications: $refusesApplications))
        .applicationsRefused($refusesApplications)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh += 1
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in
            refresh += 1
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in
            refresh += 1
        }
        .onChange(of: favorites.folders) { refresh += 1 }
        .task(id: refresh) {
            // Resolving bookmarks on a network volume can block.
            let folders = favorites.folders
            let unavailable = await Task.detached { folders.missing(exists: Favorites.exists) }.value
            if !Task.isCancelled { missing = unavailable }
        }
    }
}

/// Finder drops belong to the whole sidebar, including the empty space below the rows.
private struct FolderDrop: DropDelegate {
    let fileDrag: @MainActor (ArchiveFileDrag) -> Void
    @Binding var refusesApplications: Bool

    /// An app dragged out of a list is no folder to add (#477): only a
    /// favorite takes it. SwiftUI asks `dropUpdated`, and drops, also after
    /// `validateDrop` said no.
    private var isArchiveRow: Bool { NSPasteboard(name: .drag).holdsArchiveRow }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL]) && !isArchiveRow }
    func dropEntered(info: DropInfo) { fileDrag(.entered) }
    func dropExited(info: DropInfo) { fileDrag(.exited) }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: isArchiveRow ? .forbidden : .copy) }

    func performDrop(info: DropInfo) -> Bool {
        if isArchiveRow { return false }
        fileDrag(.ended)
        loadDroppedFileURLs(from: info.itemProviders(for: [.fileURL])) { refusesApplications = Favorites.shared.add($0) }
        return true
    }
}

/// A table distinguishes a drop *between* rows (move a favorite) from one
/// *on* a row (extract), and exposes the outline that started the drag.
private struct FavoriteTable: NSViewRepresentable {
    let state: ArchiveState
    let folders: FavoriteFolders
    let missing: Set<URL>

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.autoresizingMask = [.width]
        table.headerView = nil
        table.style = .sourceList
        table.backgroundColor = .clear
        table.rowHeight = 24
        table.addTableColumn(NSTableColumn(identifier: .init("folder")))
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        table.menu = NSMenu()
        table.menu?.delegate = context.coordinator
        table.menu?.autoenablesItems = false
        // a click on a favorite leaves the keys with the archive's list, as in Finder
        table.refusesFirstResponder = true
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.setDraggingSourceOperationMask([], forLocal: false)
        table.registerForDraggedTypes([Coordinator.favorite] + ArchiveOutlineView.draggedTypes)
        context.coordinator.table = table

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        // a mouse's scroll bar only once there is something to scroll
        scroll.autohidesScrollers = true
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        let changed = folders != coordinator.parent.folders || missing != coordinator.parent.missing
        coordinator.parent = self
        if changed { coordinator.table?.reloadData() }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource, NSMenuDelegate {
        static let favorite = NSPasteboard.PasteboardType("com.sarensx.MacPacker.favorite")
        weak var table: NSTableView?
        var parent: FavoriteTable
        private var urls: [URL] { parent.folders.urls }
        private var state: ArchiveState { parent.state }

        init(_ parent: FavoriteTable) { self.parent = parent }

        func numberOfRows(in tableView: NSTableView) -> Int { urls.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let folder = urls[row]
            let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: folder.path))
            icon.unregisterDraggedTypes()
            icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 18).isActive = true
            let name = NSTextField(labelWithString: FileManager.default.displayName(atPath: folder.path))
            name.lineBreakMode = .byTruncatingMiddle
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let cell = NSStackView(views: [icon, name])
            cell.toolTip = folder.path
            cell.alphaValue = parent.missing.contains(folder) ? 0.45 : 1
            return cell
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            let item = NSPasteboardItem()
            item.setString(urls[row].path, forType: Self.favorite)
            return item
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo,
                       proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
            if info.draggingSource as? NSTableView === tableView {
                tableView.setDropRow(row, dropOperation: .above)
                return .move
            }
            guard let source = info.draggingSource as? ArchiveOutlineView,
                  !source.draggedItems(in: state).isEmpty, state.canReadArchive else { return [] }
            let target = tableView.row(at: tableView.convert(info.draggingLocation, from: nil))
            guard urls.indices.contains(target), !parent.missing.contains(urls[target]) else { return [] }
            tableView.setDropRow(target, dropOperation: .on)
            return .copy
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo,
                       row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
            if info.draggingSource as? NSTableView === tableView,
               let path = info.draggingPasteboard.string(forType: Self.favorite) {
                Favorites.shared.folders.move(URL(fileURLWithPath: path, isDirectory: true), before: row)
                return true
            }
            guard let source = info.draggingSource as? ArchiveOutlineView, urls.indices.contains(row) else { return false }
            let items = source.takeDraggedItems(in: state)
            guard !items.isEmpty else { return false }
            extract(items, to: urls[row])
            return true
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let row = table?.clickedRow, urls.indices.contains(row) else { return }
            let folder = urls[row]
            let available = !parent.missing.contains(folder)
            let canExtract = available && state.canReadArchive

            func add(_ title: LocalizedStringResource, _ action: Selector, enabled: Bool = true) {
                let item = menu.addItem(withTitle: String(localized: title), action: action, keyEquivalent: "")
                item.target = self
                item.representedObject = folder
                item.isEnabled = enabled
            }

            add(.commonExtractSelected, #selector(extractSelected), enabled: canExtract && !state.selectedItems.isEmpty)
            add(.commonExtractArchive, #selector(extractArchive), enabled: canExtract)
            menu.addItem(.separator())
            add(.commonShowInFinder, #selector(showInFinder), enabled: available)
            add(.archiveSidebarRemove, #selector(removeFavorite))
        }

        @objc private func removeFavorite(_ sender: NSMenuItem) {
            if let folder = sender.representedObject as? URL { Favorites.shared.folders.remove(folder) }
        }

        @objc private func showInFinder(_ sender: NSMenuItem) {
            if let folder = sender.representedObject as? URL { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
        }

        @objc private func extractSelected(_ sender: NSMenuItem) {
            if let folder = sender.representedObject as? URL { extract(state.selectedItems, to: folder) }
        }

        @objc private func extractArchive(_ sender: NSMenuItem) {
            if let folder = sender.representedObject as? URL { extract(nil, to: folder) }
        }

        private func extract(_ items: [ArchiveItem]?, to folder: URL) {
            guard state.canReadArchive, items?.isEmpty != true, !parent.missing.contains(folder) else { return }
            let state = state
            let root = state.root
            Task {
                guard await FolderAccessStore.shared.ensureAccess(forFolder: folder) else {
                    log.notice("Favorite folder access declined", context: ["folder": folder.lastPathComponent])
                    return
                }
                // A panel can outlive the archive, a row or the destination.
                // Don't let smart extraction recreate a folder that disappeared.
                guard await Task.detached(operation: { Favorites.exists(folder) }).value,
                      state.canReadArchive, state.root === root else { return }
                if let items {
                    guard items.allSatisfy({ state.entries[$0.id] === $0 }) else { return }
                    state.extract(items: items, to: folder, smart: Keys.smartExtractionEnabled())
                } else {
                    state.extract(to: folder, smart: Keys.smartExtractionEnabled())
                }
            }
        }
    }
}
