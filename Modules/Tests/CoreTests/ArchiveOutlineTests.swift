//
//  ArchiveOutlineTests.swift
//  Modules
//
//  The list the archive window and Quick Look share (#251), driven without a
//  window: what it lists, what a row selects, what each host may do. Keys a
//  user presses and drags go to the app tests.
//

import AppKit
import Quartz
import Testing
import Foundation
@testable import ArchiveUI
@testable import Core

extension AllCoreTests {

    @MainActor struct ArchiveOutlineTests {

        /// docs/ (a.txt, b.txt, sub/c.txt), top.txt and zeta.txt.
        private func openArchive(in dir: URL) async throws -> ArchiveState {
            let source = dir.appendingPathComponent("source")
            for path in ["docs/a.txt", "docs/b.txt", "docs/sub/c.txt", "top.txt", "zeta.txt"] {
                let url = source.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(path.utf8).write(to: url)
            }
            let archive = dir.appendingPathComponent("list.zip")
            try run("/usr/bin/zip", ["-r", archive.path, "."], cwd: source)

            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            let defaults = UserDefaults(suiteName: "ArchiveOutlineTests-\(UUID().uuidString)")!
            state.defaults = defaults
            state.listDefaults = defaults
            state.open(url: archive)
            try await state.openTask?.value
            return state
        }

        private func makeList(_ features: ArchiveOutlineFeatures, for state: ArchiveState) -> ArchiveOutlineController {
            let controller = ArchiveOutlineController(features: features)
            _ = controller.view
            controller.state = state
            return controller
        }

        private func names(_ controller: ArchiveOutlineController) -> [String] {
            let outline = controller.outlineView
            return (0..<outline.numberOfRows).compactMap { (outline.item(atRow: $0) as? ArchiveItem)?.name }
        }

        private func enter(_ name: String, in state: ArchiveState) async throws {
            let folder = try #require(state.childItems?.first { $0.name == name })
            try await state.openAsync(item: folder)
        }

        /// #251 A1. An archive holding a single folder at its top opens it in
        /// the tree, in the window and in Quick Look; not again after a save,
        /// which keeps it as it was left.
        @Test func aSingleFolderAtTheTopOpensByItself() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("source")
            for path in ["project/readme.txt", "project/src/main.c"] {
                let url = source.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(path.utf8).write(to: url)
            }
            let archive = dir.appendingPathComponent("project.zip")
            try run("/usr/bin/zip", ["-r", archive.path, "project"], cwd: source)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            let defaults = UserDefaults(suiteName: "ArchiveOutlineTests-\(UUID().uuidString)")!
            state.defaults = defaults
            state.listDefaults = defaults
            state.open(url: archive)
            try await state.openTask?.value
            let project = try #require(state.childItems?.first { $0.name == "project" })

            let window = makeList(.window, for: state)
            #expect(window.outlineView.isItemExpanded(project), "the single folder stayed shut")
            #expect(makeList(.preview, for: state).outlineView.isItemExpanded(project), "not in Quick Look")

            window.outlineView.collapseItem(project)
            // inside it: still a single folder at the top, which would open by itself
            let added = dir.appendingPathComponent("added.txt")
            try Data("added".utf8).write(to: added)
            #expect(await state.add(urls: [added], into: project).value)
            let save = try #require(state.save())
            await save.value
            #expect(state.error == nil)
            let reread = try #require(state.childItems?.first { $0.name == "project" })
            #expect(state.childItems?.count == 1)
            #expect(try await eventually { window.outlineView.row(forItem: reread) >= 0 }, "rows: \(names(window))")
            #expect(!window.outlineView.isItemExpanded(reread), "a save opened what was left shut")
        }

        /// #251 A2. A second archive opened in the window starts with its
        /// folders shut, though one of the first, of the same name, was open.
        @Test func aSecondArchiveForgetsTheFoldersOpenInTheFirst() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            let docs = try #require(state.childItems?.first { $0.name == "docs" })
            list.outlineView.expandItem(docs)
            let second = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: second) }
            let other = try await openArchive(in: second)
            let url = try #require(other.url)

            state.open(url: url)
            try await state.openTask?.value

            let docsAgain = try #require(state.childItems?.first { $0.name == "docs" })
            #expect(docsAgain !== docs)
            #expect(try await eventually { list.outlineView.row(forItem: docsAgain) >= 0 }, "the second archive's rows aren't shown")
            #expect(!list.outlineView.isItemExpanded(docsAgain), "a folder of the first archive opened in the second")
        }

        /// #251 B16. Shown, hidden files are listed greyed, in opened folders
        /// too; and folders open stay open when the setting changes.
        @Test func hiddenFilesAreGreyedAndOpenFoldersStayOpen() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("source")
            for path in ["docs/readme.txt", "docs/.secret", ".config", "top.txt"] {
                let url = source.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(path.utf8).write(to: url)
            }
            let archive = dir.appendingPathComponent("hidden.zip")
            try run("/usr/bin/zip", ["-r", archive.path, "."], cwd: source)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            let defaults = UserDefaults(suiteName: "ArchiveOutlineTests-\(UUID().uuidString)")!
            state.defaults = defaults
            state.listDefaults = defaults
            state.showsHiddenFiles = false
            state.open(url: archive)
            try await state.openTask?.value
            let list = makeList(.window, for: state)
            let docs = try #require(state.childItems?.first { $0.name == "docs" })
            list.outlineView.expandItem(docs)
            #expect(!names(list).contains(".secret"))

            state.showsHiddenFiles = true
            #expect(try await eventually { names(list).contains(".secret") && names(list).contains(".config") }, "\(names(list))")

            #expect(list.outlineView.isItemExpanded(docs), "the folder closed when the setting changed")
            let column = try #require(list.outlineView.tableColumn(withIdentifier: ArchiveViewerColumn.name.identifier))
            let secret = try #require(state.displayedChildren(of: docs).first { $0.name == ".secret" })
            let readme = try #require(state.displayedChildren(of: docs).first { $0.name == "readme.txt" })
            #expect(list.outlineView(list.outlineView, viewFor: column, item: secret)?.alphaValue == 0.5, "not greyed")
            #expect(list.outlineView(list.outlineView, viewFor: column, item: readme)?.alphaValue == 1)
        }

        /// #251 D1. Search results are a flat list: no row of it has a
        /// triangle.
        @Test func searchResultsHaveNoTriangles() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            state.search("s")
            #expect(try await eventually { names(list).contains("docs") && names(list).contains("sub") }, "\(names(list))")
            let docs = try #require(state.entries.values.first { $0.name == "docs" })
            let sub = try #require(state.entries.values.first { $0.name == "sub" })
            #expect(!list.outlineView(list.outlineView, isItemExpandable: docs), "docs has a triangle")
            #expect(!list.outlineView(list.outlineView, isItemExpandable: sub), "sub has a triangle")
        }

        /// #251 B9. A click on a header sorts every level by that column and
        /// is kept where the window and Quick Look read it.
        @Test func aHeaderClickSortsAndIsKept() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            #expect(names(list) == ["docs", "top.txt", "zeta.txt"])

            list.outlineView.sortDescriptors = [NSSortDescriptor(key: ArchiveSortOrder.name.rawValue, ascending: false)]

            #expect(Keys.sortOrder(in: state.listDefaults).column == .name)
            #expect(Keys.sortOrder(in: state.listDefaults).ascending == false, "the choice was not kept")
            // folders first, as before; then the files by name, backwards
            #expect(try await eventually { names(list) == ["docs", "zeta.txt", "top.txt"] }, "not sorted: \(names(list))")
            let docs = try #require(state.childItems?.first { $0.name == "docs" })
            list.outlineView.expandItem(docs)
            #expect(state.displayedChildren(of: docs).map(\.name) == ["sub", "b.txt", "a.txt"], "the level below kept another order")
        }

        /// #251 B9. An order chosen in another window is followed at once: the
        /// header shows it, and the rows are sorted by it. Both kept the old
        /// order, while the rows opened later sorted by the new one.
        @Test func anOrderChosenInAnotherWindowIsFollowed() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let other = try await openArchive(in: dir.appendingPathComponent("other"))
            other.listDefaults = state.listDefaults
            let list = makeList(.window, for: state)
            let otherList = makeList(.window, for: other)
            #expect(names(list) == ["docs", "top.txt", "zeta.txt"])

            otherList.outlineView.sortDescriptors = [NSSortDescriptor(key: ArchiveSortOrder.name.rawValue, ascending: false)]

            #expect(try await eventually { names(list) == ["docs", "zeta.txt", "top.txt"] }, "not sorted: \(names(list))")
            #expect(list.outlineView.sortDescriptors.first?.ascending == false, "the header shows the order of before")
        }

        /// #251 H. With the Quick Look panel open, ↑ and ↓ typed in it move the
        /// list's selection, and nothing else does. The list took ↑ typed in
        /// another window's search field too, and ⌘↑, and they went no further.
        @Test func onlyArrowsTypedInTheQuickLookPanelMoveTheSelection() throws {
            let panel = try #require(QLPreviewPanel.shared())
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
            // an arrow key comes with these two
            let arrow: NSEvent.ModifierFlags = [.numericPad, .function]

            #expect(ArchiveOutlineView.movesQuickLookSelection(126, arrow, in: panel))
            #expect(ArchiveOutlineView.movesQuickLookSelection(125, arrow, in: panel))
            #expect(!ArchiveOutlineView.movesQuickLookSelection(126, arrow, in: window), "↑ in another window")
            #expect(!ArchiveOutlineView.movesQuickLookSelection(126, arrow.union(.command), in: panel), "⌘↑")
            #expect(!ArchiveOutlineView.movesQuickLookSelection(126, arrow, in: nil))
            #expect(!ArchiveOutlineView.movesQuickLookSelection(0, [], in: panel), "another key")
        }

        /// #251 A1. With more than one row at the top, nothing opens by itself.
        @Test func severalRowsAtTheTopStayShut() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            let docs = try #require(state.childItems?.first { $0.name == "docs" })

            #expect(!list.outlineView.isItemExpanded(docs))
        }

        /// #251 B3, #426. ⌘↑ goes up and selects the folder just left. 1.3.0
        /// emptied the selection right after `openParent` had set it.
        @Test func goingUpSelectsTheFolderJustLeft() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            try await enter("docs", in: state)
            let list = makeList(.window, for: state)

            list.goUp()
            list.reload()

            #expect(state.selectedItems.map(\.name) == ["docs"])
            let row = list.outlineView.selectedRow
            #expect((list.outlineView.item(atRow: row) as? ArchiveItem)?.name == "docs", "the row of the folder left is not selected")
        }

        /// #426. At the top level there is nothing to go up to, but ⌘↑ ends a
        /// search there all the same, and the list shows the top level again.
        /// 1.3.0 emptied the search field and left the results in the list.
        @Test func goingUpAtTheTopEndsASearch() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            let top = names(list)
            state.search("top")
            list.reload()
            #expect(names(list) == ["top.txt"])

            list.goUp()
            list.reload()

            #expect(state.searchText == "")
            #expect(names(list) == top, "the list still shows the results of a search whose text is gone")
        }

        /// #251 D2, D4, #427. The rows come from what the list showed at its
        /// last reload. A search narrows the state's list at once, the reload
        /// follows a moment later; a row AppKit asks for in between is still
        /// there. 1.3.0 read the live list and crashed now and then.
        @Test func aRowAskedForBeforeTheReloadIsStillThere() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            #expect(list.outlineView.numberOfRows == 3)

            state.search("top")   // the state's list is one row long now
            #expect(state.childItems?.count == 1)

            let last = list.outlineView(list.outlineView, child: 2, ofItem: nil) as? ArchiveItem
            #expect(last?.name == "zeta.txt")
            list.reload()
            #expect(names(list) == ["top.txt"])
        }

        /// #251 C2. The selection stays with its entries when the list is
        /// ordered anew around them.
        @Test func theSelectionStaysWithItsEntryWhenTheOrderChanges() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            let zeta = try #require(state.childItems?.first { $0.name == "zeta.txt" })
            state.select([zeta])
            list.reload()

            state.listDefaults.set(false, forKey: Keys.defaultOrderColumnAscending)
            state.loadChildren()
            list.reload()

            #expect(names(list) == ["docs", "zeta.txt", "top.txt"])
            #expect((list.outlineView.item(atRow: list.outlineView.selectedRow) as? ArchiveItem) === zeta)
        }

        /// #251 B14. A folder opens in place on its triangle: its rows follow
        /// it, one level in, and the window stays in the folder it shows.
        @Test func aFolderOpensInPlaceInTheTree() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            let docs = try #require(state.childItems?.first { $0.name == "docs" })
            #expect(list.outlineView.isExpandable(docs))

            list.outlineView.expandItem(docs)

            #expect(names(list) == ["docs", "sub", "a.txt", "b.txt", "top.txt", "zeta.txt"])
            #expect(list.outlineView.level(forItem: try #require(state.entries.values.first { $0.name == "a.txt" })) == 1)
            #expect(state.selectedItem === state.root, "the window left the folder it shows")
        }

        /// #251 B15. An archive inside opens in place on its triangle: what it
        /// holds hangs below its row, and the window keeps its folder, its title
        /// and its selection. Before, opening one took the window into it.
        @Test func anArchiveInsideOpensInPlace() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("source")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try Data("inside".utf8).write(to: source.appendingPathComponent("inside.txt"))
            try Data("top".utf8).write(to: source.appendingPathComponent("top.txt"))
            try run("/usr/bin/zip", ["inner.zip", "inside.txt"], cwd: source)
            let outer = dir.appendingPathComponent("outer.zip")
            try run("/usr/bin/zip", [outer.path, "inner.zip", "top.txt"], cwd: source)

            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.open(url: outer)
            try await state.openTask?.value
            let top = try #require(state.childItems?.first { $0.name == "top.txt" })
            state.select([top])
            let inner = try #require(state.childItems?.first { $0.name == "inner.zip" })

            try await state.openInPlace(item: inner)

            #expect(state.displayedChildren(of: inner).map(\.name) == ["inside.txt"])
            #expect(state.selectedItem === state.root, "the window went into the archive")
            #expect(state.name == "outer.zip", "the title follows the archive inside")
            #expect(state.selectedItems.map(\.name) == ["top.txt"], "the selection is gone")
        }

        /// `-ExpandItem` and a path in `-SelectItem`: a path names entries
        /// from the rows shown down, and an archive inside on the way opens in
        /// place, the window staying where it is.
        @Test func aPathLeadsThroughAnArchiveInside() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("source")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try Data("inside".utf8).write(to: source.appendingPathComponent("inside.txt"))
            try run("/usr/bin/zip", ["inner.zip", "inside.txt"], cwd: source)
            let outer = dir.appendingPathComponent("outer.zip")
            try run("/usr/bin/zip", [outer.path, "inner.zip"], cwd: source)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.open(url: outer)
            try await state.openTask?.value

            let found = try await state.entries(along: "inner.zip/inside.txt")

            #expect(found?.map(\.name) == ["inner.zip", "inside.txt"])
            #expect(state.selectedItem === state.root, "the window went into the archive")
            #expect(try await state.entries(along: "inner.zip/missing.txt") == nil)
        }

        /// What a launch asks to show open opens at the next reload, outer
        /// rows first, and only once: a row closed afterwards stays closed.
        @Test func rowsALaunchAsksForOpenOnce() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            let along = try #require(try await state.entries(along: "docs/sub"))

            state.itemsToShowOpen = along
            state.isReloadNeeded = true

            #expect(try await eventually { along.allSatisfy(list.outlineView.isItemExpanded) }, "rows: \(names(list))")
            #expect(names(list) == ["docs", "sub", "c.txt", "a.txt", "b.txt", "top.txt", "zeta.txt"])
            #expect(state.itemsToShowOpen.isEmpty)
            list.outlineView.collapseItem(along[0])
            list.reload()
            #expect(!list.outlineView.isItemExpanded(along[0]), "a row opened a second time")
        }

        /// A file in a tar.gz inside the archive comes out for Quick Look. Its
        /// entries are the tar's, but were asked of the .tar.gz, which holds
        /// one entry: "Failed to read entry", and Space did nothing.
        @Test func aFileInATarGzInsideComesOut() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("source")
            try FileManager.default.createDirectory(at: source.appendingPathComponent("photos"), withIntermediateDirectories: true)
            try Data("p1".utf8).write(to: source.appendingPathComponent("photos/p1.txt"))
            try run("/usr/bin/tar", ["czf", "inner.tar.gz", "photos"], cwd: source)
            let outer = dir.appendingPathComponent("outer.zip")
            try run("/usr/bin/zip", [outer.path, "inner.tar.gz"], cwd: source)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.open(url: outer)
            try await state.openTask?.value
            let inner = try #require(state.childItems?.first { $0.name == "inner.tar.gz" })
            try await state.openInPlace(item: inner)
            let photos = try #require(state.displayedChildren(of: inner).first { $0.name == "photos" })
            let file = try #require(state.displayedChildren(of: photos).first { $0.name == "p1.txt" })

            state.select([file])
            state.updateSelectedItemForQuickLook()

            #expect(try await eventually { state.previewItemUrl != nil || state.error != nil })
            let shown = try #require(state.previewItemUrl, "\(state.error ?? "")")
            #expect(try String(contentsOf: shown, encoding: .utf8) == "p1")
        }

        /// outer.zip with inner.zip (inside.txt), its entries encrypted with
        /// `password` when one is given.
        private func openZipWithAZipInside(in dir: URL, password: String? = nil) async throws -> (ArchiveState, ArchiveItem) {
            let source = dir.appendingPathComponent("source")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try Data("inside".utf8).write(to: source.appendingPathComponent("inside.txt"))
            try Data("top".utf8).write(to: source.appendingPathComponent("top.txt"))
            try run("/usr/bin/zip", ["inner.zip", "inside.txt"], cwd: source)
            let outer = dir.appendingPathComponent("outer.zip")
            try run("/usr/bin/zip", (password.map { ["-P", $0] } ?? []) + [outer.path, "inner.zip", "top.txt"], cwd: source)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.open(url: outer)
            try await state.openTask?.value
            return (state, try #require(state.childItems?.first { $0.name == "inner.zip" }))
        }

        /// #251 G2. A drag resting on an archive inside an encrypted archive
        /// marks it locked, as one encrypted itself: the archive around it
        /// wanted the password no hover asks for. Its row didn't say so, and
        /// every hover unpacked it again.
        @Test func aHoverOnAnArchiveInsideAnEncryptedOneMarksItLocked() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, inner) = try await openZipWithAZipInside(in: dir, password: "secret")

            _ = try? await state.openInPlace(item: inner, askingForPassword: false)

            #expect(inner.children == nil)
            #expect(state.lockedNested.contains(inner.id), "not marked locked")
        }

        /// An archive inside removed while it is listed stays out: what the
        /// listing found came in all the same, and a search found rows of an
        /// archive no longer there.
        @Test func anArchiveInsideRemovedWhileListedLeavesNothingBehind() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, inner) = try await openZipWithAZipInside(in: dir)

            let opening = Task { try await state.openInPlace(item: inner) }
            state.remove(items: [inner])
            _ = try? await opening.value

            #expect(!state.entries.values.contains { $0.name == "inside.txt" }, "the listing of a removed archive came in")
        }

        /// #251 D2. A search lists flat results; cleared, the tree is back with
        /// the folders that were open.
        @Test func clearingASearchOpensTheFoldersAgain() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            let docs = try #require(state.childItems?.first { $0.name == "docs" })
            list.outlineView.expandItem(docs)

            state.search("txt")
            list.reload()
            #expect(!list.outlineView.isExpandable(docs), "a search result has a triangle")
            state.search("")
            list.reload()

            #expect(list.outlineView.isItemExpanded(docs), "the folder opened before the search is closed")
            #expect(names(list) == ["docs", "sub", "a.txt", "b.txt", "top.txt", "zeta.txt"])
        }

        /// #251 C4, F2. In a tree a folder can be selected together with rows
        /// inside it. Extracted, what the folder holds comes once, in the
        /// folder, not a second time on its own. (It held before the tree:
        /// a guard against a change of the extraction.)
        @Test func aFolderSelectedWithRowsInsideItIsExtractedOnce() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let docs = try #require(state.childItems?.first { $0.name == "docs" })
            let a = try #require(state.entries.values.first { $0.name == "a.txt" })
            let dest = dir.appendingPathComponent("out")
            try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

            await withCheckedContinuation { continuation in
                state.onStatusChange = { status in
                    if status == .done { continuation.resume() }
                }
                state.extract(items: [docs, a], to: dest, smart: false)
            }

            let contents = try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted()
            #expect(contents == ["docs"], "a file of the folder came a second time: \(contents)")
            let inDocs = try FileManager.default.contentsOfDirectory(atPath: dest.appendingPathComponent("docs").path).sorted()
            #expect(inDocs == ["a.txt", "b.txt", "sub"], "a file of the folder came a second time: \(inDocs)")
        }

        /// #251 C4, F5. Dragged out together with its folder, a row inside it
        /// comes with the folder, not a second time on its own: each dragged row
        /// is a file of its own that Finder asks for.
        @Test func aRowInsideAFolderDraggedAlongComesWithTheFolder() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            let docs = try #require(state.childItems?.first { $0.name == "docs" })
            let a = try #require(state.entries.values.first { $0.name == "a.txt" })
            let top = try #require(state.childItems?.first { $0.name == "top.txt" })

            state.select([docs, a, top])

            #expect(list.outlineView(list.outlineView, pasteboardWriterForItem: docs) != nil)
            #expect(list.outlineView(list.outlineView, pasteboardWriterForItem: top) != nil)
            #expect(list.outlineView(list.outlineView, pasteboardWriterForItem: a) == nil, "the file comes a second time, beside its folder")

            // AppKit starts the session with just the rows that got a promise.
            // A sidebar drop belongs to this archive and to those exact rows.
            let outline = list.outlineView
            let session = NSDraggingSession()
            let other = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            outline.dataSource?.outlineView?(outline, draggingSession: session, willBeginAt: .zero, forItems: [docs, top])
            state.select([a])
            #expect(outline.draggedItems(in: state).map(\.id) == [docs.id, top.id])
            #expect(outline.draggedItems(in: other).isEmpty)
            outline.dataSource?.outlineView?(outline, draggingSession: session, endedAt: .zero, operation: .copy)
            #expect(outline.draggedItems(in: state).isEmpty)
        }

        /// Probe.app (Contents/Info.plist, Contents/MacOS/Probe) and notes.txt,
        /// their contents encrypted with `password`, their names readable.
        private func openAppArchive(in dir: URL, password: String? = nil) async throws -> ArchiveState {
            let source = dir.appendingPathComponent("source")
            for path in ["Probe.app/Contents/Info.plist", "Probe.app/Contents/MacOS/Probe", "notes.txt"] {
                let url = source.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(path.utf8).write(to: url)
            }
            let archive = dir.appendingPathComponent("app.zip")
            try run("/usr/bin/zip", (password.map { ["-P", $0] } ?? []) + ["-r", archive.path, "."], cwd: source)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            let defaults = UserDefaults(suiteName: "ArchiveOutlineTests-\(UUID().uuidString)")!
            state.defaults = defaults
            state.listDefaults = defaults
            state.open(url: archive)
            try await state.openTask?.value
            return state
        }

        /// What a reader that coordinates, as Finder's copy does, finds at `url`.
        private func coordinatedContents(of url: URL) async throws -> [String] {
            // off the main thread, which the unpacking reports to
            try await runBlocking { @Sendable in
                var error: NSError?
                var names: [String] = []
                NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { url in
                    names = (FileManager.default.subpaths(atPath: url.path) ?? []).sorted()
                }
                if let error { throw error }
                return names
            }
        }

        /// #477. An app dragged out goes as the file itself, for Finder to
        /// copy, not as a promise: an app MacPacker put in place itself, macOS
        /// runs from a random hidden copy. Finder turns down a drag whose file
        /// isn't there yet, and copies only once the app is all there. Every
        /// other row stays a promise.
        @Test func anAppIsDraggedOutAsAFile() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openAppArchive(in: dir)
            let list = makeList(.window, for: state)
            let app = try #require(state.childItems?.first { $0.name == "Probe.app" })
            let notes = try #require(state.childItems?.first { $0.name == "notes.txt" })

            #expect(list.outlineView(list.outlineView, pasteboardWriterForItem: notes) is NSFilePromiseProvider)
            let writer = try #require(list.outlineView(list.outlineView, pasteboardWriterForItem: app) as? NSPasteboardItem,
                                      "the app goes as a promise")
            let url = try #require(writer.string(forType: .fileURL).flatMap(URL.init(string:)))
            #expect(url.lastPathComponent == "Probe.app")
            #expect(FileManager.default.fileExists(atPath: url.path), "nothing there for Finder to see as the drag reaches it")
            #expect(try await coordinatedContents(of: url) == ["Contents", "Contents/Info.plist", "Contents/MacOS", "Contents/MacOS/Probe"])
        }

        /// #477. MacPacker's own drop targets take file URLs, and an app row
        /// goes out as one: they leave it alone, as they leave rows dragged
        /// out as promises. Let go over its own window, the app was opened
        /// as an archive, or added to the archive it came from.
        @Test func anAppRowIsNoFileToDropIntoMacPacker() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openAppArchive(in: dir)
            let list = makeList(.window, for: state)
            let app = try #require(state.childItems?.first { $0.name == "Probe.app" })
            let writer = try #require(list.outlineView(list.outlineView, pasteboardWriterForItem: app))
            let row = FileDrag(writing: writer)
            let (_, file) = try drag("dropped.txt", in: dir)

            #expect(row.draggingPasteboard.holdsArchiveRow, "taken for a file from Finder")
            #expect(!file.draggingPasteboard.holdsArchiveRow)
            // a drag from Quick Look, too, comes with no source to tell by
            #expect(list.outlineView(list.outlineView, validateDrop: row, proposedItem: nil, proposedChildIndex: 1) == [],
                    "added to the archive it came from")
            #expect(list.outlineView(list.outlineView, validateDrop: file, proposedItem: nil, proposedChildIndex: 1) == .copy)
        }

        /// #477. Unpacked as the drag began, an app of an encrypted archive
        /// asked for its password mid-drag, and Finder's copy waited for the
        /// answer, as did a quit. It goes as a promise, as before: the
        /// password is asked for after the drop.
        @Test func anAppOfAnEncryptedArchiveGoesAsAPromise() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openAppArchive(in: dir, password: "secret")
            let list = makeList(.window, for: state)
            let app = try #require(state.childItems?.first { $0.name == "Probe.app" })

            #expect(list.outlineView(list.outlineView, pasteboardWriterForItem: app) is NSFilePromiseProvider,
                    "unpacked as the drag begins, behind a password prompt")
        }

        /// #500. The sidebar of favorite folders takes a row whatever it goes
        /// out as: a promise, or, an app, the file itself (#477). Registered
        /// for promises only, it let an app fall through to what takes folders
        /// from Finder, and the drop did nothing.
        @Test func theSidebarTakesAnAppRowLikeAnyOther() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openAppArchive(in: dir)
            let list = makeList(.window, for: state)

            for name in ["Probe.app", "notes.txt"] {
                let item = try #require(state.childItems?.first { $0.name == name })
                let row = FileDrag(writing: try #require(list.outlineView(list.outlineView, pasteboardWriterForItem: item)))
                #expect(row.draggingPasteboard.availableType(from: ArchiveOutlineView.draggedTypes) != nil,
                        "\(name) dropped on a favorite is not extracted")
            }
            let (_, file) = try drag("dropped.txt", in: dir)
            #expect(file.draggingPasteboard.availableType(from: ArchiveOutlineView.draggedTypes) == nil,
                    "a file from Finder is taken for a row")
        }

        /// #500, #477. Dropped on the sidebar, an app is extracted by
        /// MacPacker itself: the copy unpacked from the drag's start, for
        /// Finder, goes. Taken for dropped on Finder, it stayed until quit, and
        /// the progress window showed the app twice.
        @Test func anAppDroppedOnTheSidebarLeavesNoCopyForFinder() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openAppArchive(in: dir)
            let list = makeList(.window, for: state)
            let outline = list.outlineView
            let app = try #require(state.childItems?.first { $0.name == "Probe.app" })
            let writer = try #require(list.outlineView(outline, pasteboardWriterForItem: app) as? NSPasteboardItem)
            let copy = try #require(writer.string(forType: .fileURL).flatMap(URL.init(string:)))
            #expect(try await coordinatedContents(of: copy).contains("Contents/MacOS/Probe"))
            let session = NSDraggingSession()
            list.outlineView(outline, draggingSession: session, willBeginAt: .zero, forItems: [app])

            #expect(outline.takeDraggedItems(in: state).map(\.id) == [app.id])
            list.outlineView(outline, draggingSession: session, endedAt: .zero, operation: .copy)

            let folder = copy.deletingLastPathComponent()
            #expect(try await eventually { !FileManager.default.fileExists(atPath: folder.path) }, "the copy for Finder is kept")
        }

        /// #477. An app inside an encrypted archive within the archive went
        /// as a file: only the outer archive's flag was looked at. Its unpack,
        /// which asks for no password mid-drag, was refused one and failed at
        /// the drop, and it told an open on hover running meanwhile that its
        /// archive wanted one, which then showed a lock. It goes as a promise,
        /// as an app of an encrypted archive does.
        @Test func anAppInsideAnEncryptedArchiveWithinGoesAsAPromise() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("source")
            for path in ["Probe.app/Contents/Info.plist", "Probe.app/Contents/MacOS/Probe", "Plain.app/Contents/Info.plist"] {
                let url = source.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(path.utf8).write(to: url)
            }
            try run("/usr/bin/zip", ["-P", "secret", "-r", "inner.zip", "Probe.app"], cwd: source)
            try run("/usr/bin/zip", ["-r", "plain.zip", "Plain.app"], cwd: source)
            let outer = dir.appendingPathComponent("outer.zip")
            try run("/usr/bin/zip", [outer.path, "inner.zip", "plain.zip"], cwd: source)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            let defaults = UserDefaults(suiteName: "ArchiveOutlineTests-\(UUID().uuidString)")!
            state.defaults = defaults
            state.listDefaults = defaults
            // the prompt as the archive within opens: cancelled, its names list all the same
            state.passwordProvider = { _ in nil }
            state.open(url: outer)
            try await state.openTask?.value
            let inner = try #require(state.childItems?.first { $0.name == "inner.zip" })
            try await state.openInPlace(item: inner)
            let app = try #require(state.displayedChildren(of: inner).first { $0.name == "Probe.app" })
            let plain = try #require(state.childItems?.first { $0.name == "plain.zip" })
            try await state.openInPlace(item: plain)
            let plainApp = try #require(state.displayedChildren(of: plain).first { $0.name == "Plain.app" })
            let list = makeList(.window, for: state)

            #expect(list.outlineView(list.outlineView, pasteboardWriterForItem: app) is NSFilePromiseProvider,
                    "unpacked as the drag begins, without the password it needs")
            #expect(list.outlineView(list.outlineView, pasteboardWriterForItem: plainApp) is NSPasteboardItem,
                    "an app in an archive within that needs none goes as the file still")
        }

        private actor PasswordAsks {
            var count = 0
            func add() { count += 1 }
        }

        /// #477. An app unpacked for a drag asks for no password, also where
        /// one turns up unannounced, as in an encrypted archive inside: the
        /// prompt came up mid-drag, Finder's copy waited for it, and a quit
        /// while it waited never ended.
        @Test func anAppUnpackedForADragAsksForNoPassword() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openAppArchive(in: dir, password: "secret")
            let asks = PasswordAsks()
            state.passwordProvider = { _ in
                await asks.add()
                return nil
            }
            let app = try #require(state.childItems?.first { $0.name == "Probe.app" })

            let drag = try state.dragOutAsFile(item: app)
            await drag.work?.value

            #expect(await asks.count == 0, "asked for the password mid-drag")
            #expect(!FileManager.default.fileExists(atPath: drag.url.path), "an empty app left for Finder to copy")
        }

        /// #477. An app is unpacked as the drag begins, so every drag of it
        /// unpacks it: dropped nowhere, what was unpacked goes as the drag
        /// ends, not when the window closes.
        @Test func anAppDroppedNowhereIsNotKept() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openAppArchive(in: dir)
            let app = try #require(state.childItems?.first { $0.name == "Probe.app" })
            let drag = try state.dragOutAsFile(item: app)
            await drag.work?.value
            let folder = drag.url.deletingLastPathComponent()
            #expect(FileManager.default.fileExists(atPath: drag.url.path))

            drag.dragEnded(dropped: false)

            #expect(try await eventually { !FileManager.default.fileExists(atPath: folder.path) }, "the unpacked app is kept")
        }

        /// #477. Finder copies the dropped app from where it was unpacked, and
        /// when it does is Finder's affair: dropped while still unpacked, it
        /// starts once the app is all there. The window closed right after
        /// the drop leaves the app for that copy; it goes as the app quits.
        @Test func closingTheWindowLeavesADroppedAppToFinder() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openAppArchive(in: dir)
            let app = try #require(state.childItems?.first { $0.name == "Probe.app" })
            let drag = try state.dragOutAsFile(item: app)

            drag.dragEnded(dropped: true)
            state.clean()
            await state.cleanTask?.value
            await drag.work?.value

            #expect(try await coordinatedContents(of: drag.url) == ["Contents", "Contents/Info.plist", "Contents/MacOS", "Contents/MacOS/Probe"],
                    "gone before Finder copied it")
        }

        /// #251 C. A row dragged out shows its icon and its name, as in
        /// Finder: the other columns add nothing to its image. Their cells,
        /// with no image or text outlet, went in as snapshots, a band across
        /// every column.
        @Test func aDraggedRowShowsOnlyItsIconAndName() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            let top = try #require(state.childItems?.first { $0.name == "top.txt" })

            for column in list.outlineView.tableColumns {
                // no cell would add nothing either, and pass for one that adds nothing
                let cell = try #require(list.outlineView(list.outlineView, viewFor: column, item: top) as? NSTableCellView,
                                        "no cell in \(column.identifier.rawValue)")
                let parts = cell.draggingImageComponents.count
                if column.identifier == ArchiveViewerColumn.name.identifier {
                    #expect(parts > 0, "the name adds nothing to the drag image")
                } else {
                    #expect(parts == 0, "\(column.identifier.rawValue) adds to the drag image")
                }
            }
        }

        /// #493. Taken through file coordination (an `NSFilePromiseReceiver`
        /// drop target), a dragged row's promise is asked for its queue on
        /// file coordination's own queue by macOS 15. The answer checked for
        /// the main actor there, and the app crashed. Apple's file promise
        /// article says the file name may be asked off the main actor too.
        /// In a process of its own: the crash would take every test.
        @Test func aDraggedRowAnswersAppKitOffTheMainThread() async {
            await #expect(processExitsWith: .success) {
                let dragOut = await MainActor.run {
                    ArchiveDragOut(state: ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip()))
                }
                await withCheckedContinuation { continuation in
                    DispatchQueue(label: "file coordination").async {
                        // as AppKit asks, by selector
                        let provider = NSFilePromiseProvider()
                        _ = dragOut.perform(NSSelectorFromString("filePromiseProvider:fileNameForType:"), with: provider, with: "public.data")
                        _ = dragOut.perform(NSSelectorFromString("operationQueueForFilePromiseProvider:"), with: provider)
                        continuation.resume()
                    }
                }
            }
        }

        /// #251 G2. No part of a row takes a file dragged over the list: the
        /// list does. A row's icon, an image view, took image and file drags
        /// of its own: over an icon the drag left the list, rows opened by
        /// the drag closed, faded rows came back, and a drop there went nowhere.
        @Test func noPartOfARowTakesADragAwayFromTheList() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)

            // no row, or no cell, would take no drag either
            let rows = try #require(state.childItems.flatMap { $0.isEmpty ? nil : $0 }, "no rows to look at")
            for item in rows {
                for column in list.outlineView.tableColumns {
                    let cell = try #require(list.outlineView(list.outlineView, viewFor: column, item: item),
                                            "no cell in \(item.name)'s \(column.identifier.rawValue)")
                    var views: [NSView] = [cell]
                    while let view = views.popLast() {
                        #expect(view.registeredDraggedTypes.isEmpty,
                                "\(type(of: view)) in \(item.name)'s \(column.identifier.rawValue) takes drags of its own")
                        views += view.subviews
                    }
                }
            }
        }

        /// #251. The names read at the system size, as in Finder; the list's
        /// small row style set them in 11 pt beside the other columns' 13.
        @Test func theNamesReadAtTheSystemSize() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = list.view
            list.view.layoutSubtreeIfNeeded()

            let cell = list.outlineView.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView
            #expect(cell?.textField?.font?.pointSize == NSFont.systemFontSize, "the name reads in \(cell?.textField?.font?.pointSize ?? 0) pt")
        }

        /// Adds a file, so there is something to save, and saves.
        private func addAndSave(_ state: ArchiveState, in dir: URL) async throws {
            let added = dir.appendingPathComponent("added.txt")
            try Data("added".utf8).write(to: added)
            #expect(await state.add(url: added).value)
            let save = try #require(state.save())
            await save.value
            #expect(state.error == nil)
        }

        /// #251 G7, C2. A save reads the archive anew, every entry a new
        /// object; the window stays in the folder it shows, and the selection
        /// stays with its entries. 1.3.0 went back to the top level.
        @Test func aSaveKeepsTheFolderShownAndTheSelection() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            try await enter("docs", in: state)
            let a = try #require(state.childItems?.first { $0.name == "a.txt" })
            state.select([a])

            try await addAndSave(state, in: dir)

            #expect(state.selectedItem?.name == "docs", "the window went back to the top level")
            #expect(state.selectedItems.map(\.name) == ["a.txt"])
            #expect(state.selectedItems.first !== a, "the entry was not read anew")
        }

        /// #251 G7. A new archive's first save keeps them too. Its top was not
        /// among its entries, so the way up from a row stopped short of it,
        /// and the window went back to the top with nothing selected.
        @Test func aNewArchiveKeepsTheFolderShownAndTheSelectionOnItsFirstSave() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let docs = dir.appendingPathComponent("docs")
            try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
            try Data("a".utf8).write(to: docs.appendingPathComponent("a.txt"))
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.create()
            #expect(await state.add(url: docs).value)
            try await enter("docs", in: state)
            state.select([try #require(state.childItems?.first { $0.name == "a.txt" })])

            let save = try #require(state.save(to: dir.appendingPathComponent("new.zip")))
            await save.value

            #expect(state.error == nil)
            #expect(state.selectedItem?.name == "docs", "the window went back to the top level")
            #expect(state.selectedItems.map(\.name) == ["a.txt"])
        }

        /// #251 G7. The folders open in the tree when a save began are open
        /// again once it has read the archive anew.
        @Test func aSaveKeepsTheFoldersOpen() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            let docs = try #require(state.childItems?.first { $0.name == "docs" })
            list.outlineView.expandItem(docs)
            let sub = try #require(state.entries.values.first { $0.name == "sub" })
            list.outlineView.expandItem(sub)

            try await addAndSave(state, in: dir)
            list.reload()

            let names = names(list)
            #expect(names.prefix(5) == ["docs", "sub", "c.txt", "a.txt", "b.txt"], "\(names)")
        }

        /// #251 G7. Rows open inside an archive inside are open again after a
        /// save: the archive inside opens again first. The save's reading anew
        /// left it closed, and the list found nothing below it to open.
        @Test func aSaveKeepsTheRowsOpenInsideAnArchiveInside() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("source")
            try FileManager.default.createDirectory(at: source.appendingPathComponent("docs"), withIntermediateDirectories: true)
            try Data("a".utf8).write(to: source.appendingPathComponent("docs/a.txt"))
            try Data("top".utf8).write(to: source.appendingPathComponent("top.txt"))
            try run("/usr/bin/zip", ["-r", "inner.zip", "docs"], cwd: source)
            let outer = dir.appendingPathComponent("outer.zip")
            try run("/usr/bin/zip", [outer.path, "inner.zip", "top.txt"], cwd: source)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.listDefaults = UserDefaults(suiteName: "ArchiveOutlineTests-\(UUID().uuidString)")!
            state.open(url: outer)
            try await state.openTask?.value
            let list = makeList(.window, for: state)
            let inner = try #require(state.childItems?.first { $0.name == "inner.zip" })
            list.outlineView.expandItem(inner)
            #expect(try await eventually { list.outlineView.isItemExpanded(inner) }, "the archive inside didn't open")
            list.outlineView.expandItem(try #require(state.displayedChildren(of: inner).first { $0.name == "docs" }))

            try await addAndSave(state, in: dir)
            list.reload()

            #expect(names(list) == ["added.txt", "inner.zip", "docs", "a.txt", "top.txt"], "\(names(list))")
        }

        /// docs/ selected at the top, 30 files and inner.zip below it, in a
        /// window too small for them, scrolled to the bottom.
        private func scrolledAwayFromTheSelection(in dir: URL) async throws -> (ArchiveState, ArchiveOutlineController, NSWindow) {
            let source = dir.appendingPathComponent("source")
            try FileManager.default.createDirectory(at: source.appendingPathComponent("docs"), withIntermediateDirectories: true)
            try Data("a".utf8).write(to: source.appendingPathComponent("docs/a.txt"))
            for number in 1...30 {
                try Data("f".utf8).write(to: source.appendingPathComponent(String(format: "f%02d.txt", number)))
            }
            try run("/usr/bin/zip", ["inner.zip", "f01.txt"], cwd: source)
            let outer = dir.appendingPathComponent("outer.zip")
            try run("/usr/bin/zip", ["-r", outer.path, "."], cwd: source)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.listDefaults = UserDefaults(suiteName: "ArchiveOutlineTests-\(UUID().uuidString)")!
            state.open(url: outer)
            try await state.openTask?.value
            let list = makeList(.window, for: state)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = list.view
            list.view.layoutSubtreeIfNeeded()
            let outline = list.outlineView
            let docs = try #require(state.childItems?.first { $0.name == "docs" })
            outline.selectRowIndexes(IndexSet(integer: outline.row(forItem: docs)), byExtendingSelection: false)
            // what the list was told so far is done, as long before a click
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
            outline.scrollRowToVisible(outline.numberOfRows - 1)
            #expect(outline.visibleRect.minY > 0)
            return (state, list, window)
        }

        /// #251. Opening an archive inside by its triangle leaves the list
        /// where it was scrolled, as Finder does: it jumped back to the row
        /// selected at the top.
        @Test func openingAnArchiveInsideKeepsTheListWhereItIs() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, list, window) = try await scrolledAwayFromTheSelection(in: dir)
            let outline = list.outlineView
            let scrolled = outline.visibleRect.minY
            let inner = try #require(state.childItems?.first { $0.name == "inner.zip" })

            outline.expandItem(inner)

            #expect(try await eventually { outline.isItemExpanded(inner) && !state.isReloadNeeded }, "the archive inside didn't open")
            #expect(outline.visibleRect.minY == scrolled, "the list jumped to the selected row")
            #expect(state.selectedItems.map(\.name) == ["docs"])
            withExtendedLifetime(window) {}
        }

        /// #251. A save reads every entry anew and puts the selection back on
        /// the new ones: the same selection, and the list stays where it is.
        @Test func aSaveKeepsTheListWhereItIs() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, list, window) = try await scrolledAwayFromTheSelection(in: dir)
            let scrolled = list.outlineView.visibleRect.minY

            try await addAndSave(state, in: dir)

            #expect(try await eventually { !state.isReloadNeeded })
            #expect(list.outlineView.visibleRect.minY == scrolled, "the list jumped to the selected row")
            #expect(state.selectedItems.map(\.name) == ["docs"])
            withExtendedLifetime(window) {}
        }

        /// #426. ⌘↑ brings the folder just left into view, far down the level
        /// above: a new selection, not one a reload puts back.
        @Test func goingUpBringsTheFolderJustLeftIntoView() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("source")
            for number in 1...30 {
                let folder = source.appendingPathComponent(String(format: "d%02d", number))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data("a".utf8).write(to: folder.appendingPathComponent("a.txt"))
            }
            let archive = dir.appendingPathComponent("folders.zip")
            try run("/usr/bin/zip", ["-r", archive.path, "."], cwd: source)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.listDefaults = UserDefaults(suiteName: "ArchiveOutlineTests-\(UUID().uuidString)")!
            state.open(url: archive)
            try await state.openTask?.value
            try await enter("d30", in: state)
            let list = makeList(.window, for: state)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = list.view
            list.view.layoutSubtreeIfNeeded()
            let outline = list.outlineView

            list.goUp()

            #expect(try await eventually { !state.isReloadNeeded && outline.selectedRow >= 0 })
            #expect(state.selectedItems.map(\.name) == ["d30"])
            #expect(outline.visibleRect.intersects(outline.rect(ofRow: outline.selectedRow)), "the folder just left is out of sight")
            withExtendedLifetime(window) {}
        }

        /// #251 H1. The preview lists the whole archive as a tree from its top,
        /// and may only look: no double click into folders, nothing to drag
        /// out, no key that deletes.
        @Test func thePreviewOnlyLooks() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            try await enter("docs", in: state)   // a window would now show docs
            let list = makeList(.preview, for: state)

            #expect(names(list) == ["docs", "top.txt", "zeta.txt"], "the preview does not start at the top")
            let docs = try #require(list.outlineView.item(atRow: 0) as? ArchiveItem)
            #expect(list.outlineView.isExpandable(docs))
            #expect(list.outlineView.doubleAction == nil)
            #expect(list.outlineView(list.outlineView, pasteboardWriterForItem: docs) == nil)
            state.select([docs])
            #expect(!list.canDeleteSelection)
        }

        // MARK: Drops (#251 G2)

        private func eventually(_ condition: () -> Bool) async throws -> Bool {
            for _ in 0..<500 {
                if condition() { return true }
                try await Task.sleep(for: .milliseconds(10))
            }
            return condition()
        }

        /// A file to drop, and a drag carrying it.
        private func drag(_ name: String, in dir: URL) throws -> (URL, FileDrag) {
            let file = dir.appendingPathComponent(name)
            try Data(name.utf8).write(to: file)
            return (file, FileDrag(file))
        }

        /// Asks the list about a drop on `item` (nil: beside the rows), as
        /// AppKit does while the file is over it.
        @discardableResult
        private func hover(_ list: ArchiveOutlineController, _ drag: FileDrag, over item: ArchiveItem?) -> NSDragOperation {
            list.outlineView(list.outlineView, validateDrop: drag, proposedItem: item, proposedChildIndex: NSOutlineViewDropOnItemIndex)
        }

        private func drop(_ list: ArchiveOutlineController, _ drag: FileDrag, on item: ArchiveItem?) -> Bool {
            hover(list, drag, over: item)
            return list.outlineView(list.outlineView, acceptDrop: drag, item: item, childIndex: NSOutlineViewDropOnItemIndex)
        }

        private func isFaded(_ list: ArchiveOutlineController, _ item: ArchiveItem) throws -> Bool {
            let column = try #require(list.outlineView.tableColumn(withIdentifier: ArchiveViewerColumn.name.identifier))
            let cell = list.outlineView(list.outlineView, viewFor: column, item: item) as? NSTableCellView
            return cell?.textField?.textColor == .tertiaryLabelColor
        }

        /// #251 G2. A file dropped on a folder row goes into that folder; on a
        /// file row, into the folder that file is in; beside the rows, into the
        /// folder shown. The status bar says where, while it is over the row.
        @Test func aDropGoesWhereTheRowSays() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            let docs = try #require(state.childItems?.first { $0.name == "docs" })
            list.outlineView.expandItem(docs)
            let sub = try #require(state.displayedChildren(of: docs).first { $0.name == "sub" })
            let a = try #require(state.displayedChildren(of: docs).first { $0.name == "a.txt" })

            let (_, onFolder) = try drag("onFolder.txt", in: dir)
            hover(list, onFolder, over: sub)
            #expect(state.dropHint == .addInto(["docs", "sub"]), "the status bar did not say where")
            #expect(drop(list, onFolder, on: sub))
            let (_, onFile) = try drag("onFile.txt", in: dir)
            #expect(drop(list, onFile, on: a))
            let (_, beside) = try drag("beside.txt", in: dir)
            hover(list, beside, over: nil)
            #expect(state.dropHint == .addInto([]))
            #expect(drop(list, beside, on: nil))

            #expect(try await eventually {
                state.displayedChildren(of: sub).contains { $0.name == "onFolder.txt" } &&
                state.displayedChildren(of: docs).contains { $0.name == "onFile.txt" } &&
                (state.childItems ?? []).contains { $0.name == "beside.txt" }
            }, "dropped elsewhere: \(state.entries.values.map(\.name).sorted())")
            #expect(state.dropHint == nil, "the status bar still names a target")
        }

        /// #251 G2, G5. A rar inside the zip can't take a file: its row fades
        /// while a file is over the list, refuses the drop, doesn't open on
        /// hover, and the status bar names it. The other rows take the file.
        @Test(.enabled(if: testArchivesAvailable)) func aRowThatCantTakeTheFileFadesAndRefusesIt() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let outer = try copyOfFixture("nested", "rarInZip.zip", in: dir)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.open(url: outer)
            try await state.openTask?.value
            let list = makeList(.window, for: state)
            let rar = try #require(state.childItems?.first { $0.name == "inner.rar" })
            let readme = try #require(state.childItems?.first { $0.name == "readme.txt" })
            let (_, file) = try drag("dropped.txt", in: dir)
            #expect(try !isFaded(list, rar), "faded with no drag under way")

            #expect(hover(list, file, over: rar) == [])
            #expect(state.dropHint == .cantChange("inner.rar"))
            #expect(try isFaded(list, rar))
            #expect(try !isFaded(list, readme))
            #expect(!list.outlineView(list.outlineView, shouldExpandItem: rar), "a drag opens an archive nothing goes into")
            #expect(hover(list, file, over: readme) == .copy)
            #expect(!drop(list, file, on: rar), "dropped into the rar")

            #expect(try !isFaded(list, rar), "still faded once the drag is over")
        }

        /// #251 G2. A drop on an archive inside, still closed, unpacks it and
        /// adds the file to its top level.
        @Test func aDropOnAClosedArchiveInsideGoesIntoIt() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("source")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try Data("inside".utf8).write(to: source.appendingPathComponent("inside.txt"))
            try run("/usr/bin/zip", ["inner.zip", "inside.txt"], cwd: source)
            let outer = dir.appendingPathComponent("outer.zip")
            try run("/usr/bin/zip", [outer.path, "inner.zip"], cwd: source)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.open(url: outer)
            try await state.openTask?.value
            let list = makeList(.window, for: state)
            let inner = try #require(state.childItems?.first { $0.name == "inner.zip" })
            let (_, file) = try drag("dropped.txt", in: dir)

            #expect(drop(list, file, on: inner))

            #expect(try await eventually { state.displayedChildren(of: inner).contains { $0.name == "dropped.txt" } },
                    "not added into the archive inside: \(state.displayedChildren(of: inner).map(\.name))")
        }

        /// The archive of `7z_encrypted_header.7z` inside a zip: its listing
        /// needs the password, `password`.
        private func openLockedInside(in dir: URL) async throws -> (ArchiveState, ArchiveItem) {
            let source = dir.appendingPathComponent("source")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            _ = try copyOfFixture("password", "7z_encrypted_header.7z", in: source)
            let outer = dir.appendingPathComponent("outer.zip")
            try run("/usr/bin/zip", [outer.path, "7z_encrypted_header.7z"], cwd: source)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.open(url: outer)
            try await state.openTask?.value
            return (state, try #require(state.childItems?.first { $0.name == "7z_encrypted_header.7z" }))
        }

        /// #251 G2. A drag never asks for a password: an archive inside that
        /// needs one stays closed, shows no alert, and the status bar says a
        /// drop asks for it.
        @Test(.enabled(if: testArchivesAvailable)) func aDragOpensNoArchiveThatNeedsItsPassword() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, locked) = try await openLockedInside(in: dir)
            let answers = Answers(["password"])
            state.passwordProvider = { _ in await answers.next() }
            let list = makeList(.window, for: state)

            try await state.openInPlace(item: locked, askingForPassword: false)

            #expect(await answers.asked == 0, "asked for the password during a drag")
            #expect(locked.children == nil, "opened without its password")
            #expect(state.lockedNested.contains(locked.id))
            #expect(state.error == nil, "an alert for the password a drag could not ask for")
            let (_, file) = try drag("dropped.txt", in: dir)
            #expect(hover(list, file, over: locked) == .copy)
            #expect(state.dropHint == .needsPassword("7z_encrypted_header.7z"))
            #expect(!list.outlineView(list.outlineView, shouldExpandItem: locked), "a drag opens it again")
        }

        /// #251 G2. Dropped on, it asks for the password after the drop, and
        /// the file goes in; Cancel adds nothing.
        @Test(.enabled(if: testArchivesAvailable)) func aDropOnALockedArchiveAsksAfterTheDrop() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, locked) = try await openLockedInside(in: dir)
            try await state.openInPlace(item: locked, askingForPassword: false)
            let list = makeList(.window, for: state)

            let answers = Answers([nil, "password"])
            state.passwordProvider = { _ in await answers.next() }
            let (_, cancelled) = try drag("cancelled.txt", in: dir)
            #expect(drop(list, cancelled, on: locked))
            #expect(try await eventually { !list.loadingItems.contains(locked.id) })
            #expect(await answers.asked == 1, "no password asked for after the drop")
            #expect(locked.children == nil, "opened though the password was cancelled")

            let (_, file) = try drag("dropped.txt", in: dir)
            #expect(drop(list, file, on: locked))
            #expect(try await eventually { state.displayedChildren(of: locked).contains { $0.name == "dropped.txt" } },
                    "not added after the password: \(state.displayedChildren(of: locked).map(\.name))")
            #expect(!state.displayedChildren(of: locked).contains { $0.name == "cancelled.txt" })
            #expect(!state.lockedNested.contains(locked.id))
        }

        /// #251 G2. A drop on a locked archive inside while the drag's own
        /// silent open of it is still running asks for the password all the
        /// same, and the file goes in. Both opens running at once, the drop's
        /// lost its leave to ask: the app test saw no prompt.
        @Test(.enabled(if: testArchivesAvailable)) func aDropWhileTheHoverStillOpensTheArchiveAsks() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, locked) = try await openLockedInside(in: dir)
            let answers = Answers(["password"])
            state.passwordProvider = { _ in await answers.next() }
            let list = makeList(.window, for: state)
            let (_, file) = try drag("dropped.txt", in: dir)

            hover(list, file, over: locked)
            #expect(!list.outlineView(list.outlineView, shouldExpandItem: locked))
            #expect(list.loadingItems.contains(locked.id), "the hover did not start unpacking")
            #expect(list.outlineView(list.outlineView, acceptDrop: file, item: locked, childIndex: NSOutlineViewDropOnItemIndex))

            #expect(try await eventually { state.displayedChildren(of: locked).contains { $0.name == "dropped.txt" } },
                    "not added: \(state.displayedChildren(of: locked).map(\.name))")
            let asked = await answers.asked
            #expect(asked == 1, "asked \(asked) times")
        }

        /// #251 G2. A password asked for elsewhere while a drag's silent open
        /// of an archive inside runs, as the preview's, is asked for all the
        /// same. The silence was the whole window's: the preview got neither a
        /// prompt nor a password.
        @Test(.enabled(if: testArchivesAvailable)) func aPasswordAskedForWhileAHoverOpensIsAsked() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, locked) = try await openLockedInside(in: dir)
            let answers = Answers(["secret"])
            state.passwordProvider = { _ in await answers.next() }
            // the preview's, once the hover's open is under way
            var preview: Task<String?, Never>?
            let busy = state.$isBusy.dropFirst().filter { $0 }.first().sink { _ in
                MainActor.assumeIsolated {
                    let resolver = state.makePasswordResolver()
                    let request = ArchivePasswordRequest(url: dir.appendingPathComponent("previewed.zip"))
                    preview = Task { await resolver(request) }
                }
            }

            try await state.openInPlace(item: locked, askingForPassword: false)
            busy.cancel()

            let password = await preview?.value
            #expect(password == "secret", "the preview got no password")
            #expect(await answers.asked == 1)
            #expect(locked.children == nil && state.lockedNested.contains(locked.id), "the hover asked for its own")
        }

        /// #251 G2. The list is not read anew while a file is dragged over it:
        /// AppKit's drop target goes with a reload, and the drop with it. An
        /// archive inside opened by hovering asked for one, and the app tests'
        /// drops on it never arrived. Once the drag is over, it is read anew.
        @Test func aReloadAskedForDuringADragWaitsForItsEnd() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            let rows = list.outlineView.numberOfRows
            let (_, file) = try drag("dragged.txt", in: dir)
            let added = dir.appendingPathComponent("added.txt")
            try Data("added".utf8).write(to: added)

            hover(list, file, over: nil)
            #expect(await state.add(url: added).value)
            try await Task.sleep(for: .milliseconds(100))

            #expect(list.outlineView.numberOfRows == rows, "the list was read anew under the drag")
            list.outlineView.draggingExited(file)
            #expect(try await eventually { list.outlineView.numberOfRows == rows + 1 }, "not read anew once the drag left")
        }

        /// #251 G2. A drag that ends over the list ends cleanly: the rows look
        /// as before, and the window is told. Its end threw once, in a call to
        /// a `draggingEnded` NSTableView doesn't have, and the window took no
        /// drag after the first.
        @Test func aDragThatEndsOverTheListEndsCleanly() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            var phases: [ArchiveFileDrag] = []
            list.onFileDrag = { phases.append($0) }
            let (_, file) = try drag("dragged.txt", in: dir)

            hover(list, file, over: nil)
            #expect(list.isDraggingOver)
            list.outlineView.draggingEnded(file)

            #expect(!list.isDraggingOver, "the drag is still on")
            #expect(phases.last == .ended, "the window was not told: \(phases)")
        }

        /// #251 G2. AppKit shows where the file goes, as BetterZip and Finder's
        /// list show it: a folder's row lights up, and between rows a line
        /// marks the place in the folder it goes into. Over a file row the
        /// line moves to that file's place in its folder, where the file goes.
        @Test func theLineShowsTheFolderTheFileGoesInto() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            let docs = try #require(state.childItems?.first { $0.name == "docs" })
            list.outlineView.expandItem(docs)
            let b = try #require(state.displayedChildren(of: docs).first { $0.name == "b.txt" })
            let top = try #require(state.childItems?.first { $0.name == "top.txt" })
            let onRow = NSOutlineViewDropOnItemIndex

            let onFolder = list.dropPosition(on: docs, at: onRow)
            #expect(onFolder.item === docs && onFolder.index == onRow, "a folder's row doesn't light up")
            let between = list.dropPosition(on: docs, at: 1)
            #expect(between.item === docs && between.index == 1, "AppKit's line was moved")
            let onFile = list.dropPosition(on: b, at: onRow)
            #expect(onFile.item === docs && onFile.index == 2, "no line at b.txt's place in docs: \(onFile)")
            let onTopFile = list.dropPosition(on: top, at: onRow)
            #expect(onTopFile.item == nil && onTopFile.index == 1, "no line at top.txt's place: \(onTopFile)")
        }

        /// The archive of `openArchive`, with photos.zip (p1.txt) added to it and
        /// not saved, in the window's list.
        private func addUnsavedArchive(in dir: URL) async throws -> (ArchiveState, ArchiveOutlineController, ArchiveItem) {
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            let photos = dir.appendingPathComponent("photos")
            try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
            try Data("p".utf8).write(to: photos.appendingPathComponent("p1.txt"))
            try run("/usr/bin/zip", ["../photos.zip", "p1.txt"], cwd: photos)
            #expect(await state.add(url: dir.appendingPathComponent("photos.zip")).value)
            list.reload()
            return (state, list, try #require(state.childItems?.first { $0.name == "photos.zip" }))
        }

        /// #450. An archive added but not saved has a triangle, as one that is
        /// in the archive, and opens below its row. #440 made it a file like
        /// any other until it was saved: read from the archive, where it isn't
        /// yet, it opened to nothing. A save keeps it open.
        @Test func anUnsavedArchiveOpensOnItsTriangle() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, list, photos) = try await addUnsavedArchive(in: dir)
            #expect(list.outlineView.isExpandable(photos), "no triangle")

            list.outlineView.expandItem(photos)

            #expect(try await eventually { list.outlineView.isItemExpanded(photos) }, "didn't open: \(state.error ?? "")")
            #expect(names(list) == ["docs", "photos.zip", "p1.txt", "top.txt", "zeta.txt"], "\(names(list))")
            #expect(state.selectedItem === state.root, "the window went into it")

            let save = try #require(state.save())
            await save.value
            #expect(state.saveError == nil && state.rereadsAfterSave == 1, "\(state.saveError ?? "not read anew")")
            list.reload()
            let reread = try #require(state.childItems?.first { $0.name == "photos.zip" })
            #expect(reread !== photos && list.outlineView.isItemExpanded(reread), "closed after the save")
            #expect(names(list) == ["docs", "photos.zip", "p1.txt", "top.txt", "zeta.txt"], "after the save: \(names(list))")
        }

        /// #450. A file dropped on it goes into it, whether it is open or still
        /// closed: it went beside it (#440), and was lost before that. Over its
        /// row the status bar says so.
        @Test(arguments: [true, false])
        func aDropOnAnUnsavedArchiveGoesIntoIt(open: Bool) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, list, photos) = try await addUnsavedArchive(in: dir)
            if open { try await state.openInPlace(item: photos) }
            let (_, file) = try drag("dropped.txt", in: dir)
            let onRow = NSOutlineViewDropOnItemIndex

            let position = list.dropPosition(on: photos, at: onRow)
            #expect(position.item === photos && position.index == onRow, "the line shows it going beside it")
            #expect(hover(list, file, over: photos) == .copy)
            #expect(state.dropHint == .addInto(["photos.zip"]))
            #expect(drop(list, file, on: photos))

            #expect(try await eventually { state.displayedChildren(of: photos).contains { $0.name == "dropped.txt" } },
                    "not added into it: \(state.displayedChildren(of: photos).map(\.name))")
            #expect(state.childItems?.contains { $0.name == "dropped.txt" } == false, "added beside it")
        }

        /// #450. A link to an archive, added and not saved, is a link: no
        /// triangle, and a file dropped on it goes beside it. Opened below its
        /// row it would be another archive's files, which the link doesn't hold.
        @Test func anUnsavedLinkToAnArchiveHasNoTriangle() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, list, _) = try await addUnsavedArchive(in: dir)
            let link = dir.appendingPathComponent("link.zip")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir.appendingPathComponent("photos.zip"))
            #expect(await state.add(url: link).value)
            list.reload()
            let item = try #require(state.childItems?.first { $0.name == "link.zip" })

            #expect(!list.outlineView.isExpandable(item), "a triangle")
            #expect(list.dropPosition(on: item, at: NSOutlineViewDropOnItemIndex).item == nil, "a file dropped on it goes into it")
        }

        /// #450. One that can't be written, as a rar, takes no file, as one that
        /// is in the archive: it fades, refuses the drop, and the status bar
        /// names it.
        @Test(.enabled(if: testArchivesAvailable)) func anUnsavedArchiveThatCantBeWrittenRefusesADrop() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            #expect(await state.add(url: try copyOfFixture("defaultArchives", "defaultArchive.rar", in: dir)).value)
            list.reload()
            let rar = try #require(state.childItems?.first { $0.name == "defaultArchive.rar" })
            let (_, file) = try drag("dropped.txt", in: dir)

            #expect(list.outlineView.isExpandable(rar), "no triangle")
            #expect(hover(list, file, over: rar) == [])
            #expect(state.dropHint == .cantChange("defaultArchive.rar"))
            #expect(try isFaded(list, rar))
            #expect(!drop(list, file, on: rar), "dropped into the rar")
        }

        /// #251 G2. A file dropped between rows goes into the folder whose rows
        /// the line runs between; at the top level, into the folder shown.
        @Test func aDropBetweenRowsGoesIntoTheFolderOfTheLine() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await openArchive(in: dir)
            let list = makeList(.window, for: state)
            let docs = try #require(state.childItems?.first { $0.name == "docs" })
            list.outlineView.expandItem(docs)
            let (_, inDocs) = try drag("inDocs.txt", in: dir)
            let (_, atTop) = try drag("atTop.txt", in: dir)

            #expect(list.outlineView(list.outlineView, validateDrop: inDocs, proposedItem: docs, proposedChildIndex: 1) == .copy)
            #expect(state.dropHint == .addInto(["docs"]), "the status bar did not say where")
            #expect(list.outlineView(list.outlineView, acceptDrop: inDocs, item: docs, childIndex: 1))
            #expect(list.outlineView(list.outlineView, validateDrop: atTop, proposedItem: nil, proposedChildIndex: 2) == .copy)
            #expect(state.dropHint == .addInto([]))
            #expect(list.outlineView(list.outlineView, acceptDrop: atTop, item: nil, childIndex: 2))

            #expect(try await eventually {
                state.displayedChildren(of: docs).contains { $0.name == "inDocs.txt" } &&
                    (state.childItems ?? []).contains { $0.name == "atTop.txt" }
            }, "dropped elsewhere: \(state.entries.values.map(\.name).sorted())")
        }

        /// #251 G2. What a drag opened closes again when the drag leaves the
        /// list or ends without a drop, and stays open after a drop, as in
        /// BetterZip (user, 2026-11-30): AppKit's own rule for the rows its
        /// hover opens. The list keeps to it for an archive inside whose
        /// unpacking outlasted AppKit's hover, which it opens itself.
        @Test func whatADragOpenedClosesWhenItLeavesAndStaysAfterADrop() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("source")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try Data("inside".utf8).write(to: source.appendingPathComponent("inside.txt"))
            try run("/usr/bin/zip", ["left.zip", "inside.txt"], cwd: source)
            try run("/usr/bin/zip", ["kept.zip", "inside.txt"], cwd: source)
            let outer = dir.appendingPathComponent("outer.zip")
            try run("/usr/bin/zip", [outer.path, "left.zip", "kept.zip"], cwd: source)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.open(url: outer)
            try await state.openTask?.value
            let list = makeList(.window, for: state)
            let left = try #require(state.childItems?.first { $0.name == "left.zip" })
            let kept = try #require(state.childItems?.first { $0.name == "kept.zip" })

            #expect(list.outlineView.shouldCollapseAutoExpandedItems(forDeposited: false), "AppKit's rows stay open after the drag left")
            #expect(!list.outlineView.shouldCollapseAutoExpandedItems(forDeposited: true), "AppKit's rows close after a drop")

            // AppKit's hover comes before the unpacking is done
            let (_, file) = try drag("dropped.txt", in: dir)
            hover(list, file, over: left)
            #expect(!list.outlineView(list.outlineView, shouldExpandItem: left))
            #expect(try await eventually { list.outlineView.isItemExpanded(left) }, "not opened once unpacked")
            list.outlineView.draggingExited(file)
            #expect(!list.outlineView.isItemExpanded(left), "still open after the drag left")

            let (_, dropped) = try drag("kept.txt", in: dir)
            hover(list, dropped, over: kept)
            #expect(!list.outlineView(list.outlineView, shouldExpandItem: kept))
            #expect(try await eventually { list.outlineView.isItemExpanded(kept) }, "not opened once unpacked")
            #expect(drop(list, dropped, on: kept))
            #expect(list.outlineView.isItemExpanded(kept), "closed after the drop")
            #expect(try await eventually { state.displayedChildren(of: kept).contains { $0.name == "kept.txt" } })
        }

        /// #251 G2. A drag that moves on before an archive inside is unpacked
        /// stops the unpacking: it stays closed.
        @Test func aLoadADragStartedStopsOnceTheDragMovesOn() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("source")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try Data("inside".utf8).write(to: source.appendingPathComponent("inside.txt"))
            try run("/usr/bin/zip", ["inner.zip", "inside.txt"], cwd: source)
            let outer = dir.appendingPathComponent("outer.zip")
            try run("/usr/bin/zip", [outer.path, "inner.zip"], cwd: source)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.open(url: outer)
            try await state.openTask?.value
            let inner = try #require(state.childItems?.first { $0.name == "inner.zip" })
            let movedOn = ExtractionCancelFlag()
            movedOn.cancel()

            await #expect(throws: (any Error).self) {
                try await state.openInPlace(item: inner, askingForPassword: false, cancel: movedOn)
            }

            #expect(inner.children == nil, "opened after the drag moved on")
        }

        /// #251 G2. An archive inside under a drag is unpacked while the drag
        /// rests on it, without a spinner, so that the hover opens it as it
        /// opens a folder: ready when AppKit's own hover expand asks.
        @Test func anArchiveInsideUnderADragIsReadyWhenTheHoverOpensIt() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("source")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try Data("inside".utf8).write(to: source.appendingPathComponent("inside.txt"))
            try run("/usr/bin/zip", ["inner.zip", "inside.txt"], cwd: source)
            let outer = dir.appendingPathComponent("outer.zip")
            try run("/usr/bin/zip", [outer.path, "inner.zip"], cwd: source)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.open(url: outer)
            try await state.openTask?.value
            let list = makeList(.window, for: state)
            let inner = try #require(state.childItems?.first { $0.name == "inner.zip" })
            let column = try #require(list.outlineView.tableColumn(withIdentifier: ArchiveViewerColumn.name.identifier))
            let (_, file) = try drag("dropped.txt", in: dir)

            hover(list, file, over: inner)
            #expect(list.quietLoads.contains(inner.id), "not unpacking while the drag rests on it")
            let cell = list.outlineView(list.outlineView, viewFor: column, item: inner) as? NSTableCellView
            #expect(cell?.imageView != nil, "a spinner while the drag only passes")

            #expect(try await eventually { inner.children != nil && !list.loadingItems.contains(inner.id) })
            #expect(!list.outlineView.isItemExpanded(inner), "opened before the hover's own expand")
            #expect(list.outlineView(list.outlineView, shouldExpandItem: inner), "not ready when the hover opens it")
        }

        /// #251 G2. A read-only archive leaves a dropped file to the window,
        /// whose one card opens it; an editable one's list takes it.
        @Test(.enabled(if: testArchivesAvailable)) func onlyAnEditableArchivesListTakesDrops() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let zip = try await openArchive(in: dir)
            let zipList = makeList(.window, for: zip)
            let rar = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            rar.open(url: try copyOfFixture("defaultArchives", "defaultArchive.rar", in: dir))
            try await rar.openTask?.value
            let rarList = makeList(.window, for: rar)
            let preview = makeList(.preview, for: zip)

            #expect(try await eventually { zipList.outlineView.registeredDraggedTypes.contains(.fileURL) })
            #expect(rarList.outlineView.registeredDraggedTypes.isEmpty)
            #expect(preview.outlineView.registeredDraggedTypes.isEmpty, "Quick Look takes drops")
        }

        /// #525. A list with 60 folders `f01`..`f60` in a window too small for
        /// all of them.
        private func scrollableFolders(count: Int = 60, in dir: URL) async throws -> (ArchiveState, ArchiveOutlineController, NSWindow) {
            let source = dir.appendingPathComponent("source")
            for number in 1...count {
                let folder = source.appendingPathComponent(String(format: "f%02d", number))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            let outer = dir.appendingPathComponent("folders.zip")
            try run("/usr/bin/zip", ["-r", outer.path, "."], cwd: source)
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.listDefaults = UserDefaults(suiteName: "ArchiveOutlineTests-\(UUID().uuidString)")!
            state.open(url: outer)
            try await state.openTask?.value
            let list = makeList(.window, for: state)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = list.view
            list.view.layoutSubtreeIfNeeded()
            return (state, list, window)
        }

        /// #525. When the list scrolls under a stationary drag pointer, both
        /// the status bar hint and the drop itself target the folder now under
        /// the pointer, not the one scrolled out of sight.
        @Test func aDropAfterScrollingTargetsTheFolderUnderThePointer() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, list, window) = try await scrollableFolders(in: dir)
            let outline = list.outlineView

            let visible = outline.rows(in: outline.visibleRect)
            #expect(visible.length > 2 && visible.upperBound < outline.numberOfRows, "list did not overflow the window")
            let initialRow = visible.upperBound - 2
            let initialFolder = try #require(outline.item(atRow: initialRow) as? ArchiveItem)
            let initialRect = outline.rect(ofRow: initialRow)
            let windowPoint = outline.convert(NSPoint(x: initialRect.midX, y: initialRect.midY), to: nil)

            let (_, file) = try drag("dropped.txt", in: dir)
            file.location = windowPoint
            #expect(hover(list, file, over: initialFolder) == .copy)
            #expect(state.dropHint == .addInto([initialFolder.name]))

            // Scroll to the bottom without moving the pointer or calling validateDrop again.
            outline.scrollRowToVisible(outline.numberOfRows - 1)
            let scrolledRow = outline.row(at: outline.convert(windowPoint, from: nil))
            let scrolledFolder = try #require(outline.item(atRow: scrolledRow) as? ArchiveItem)
            #expect(scrolledFolder !== initialFolder, "scrolling did not move a different folder under the pointer")

            // Status bar must already reflect the folder now under the pointer before the drop.
            #expect(state.dropHint == .addInto([scrolledFolder.name]),
                    "status bar still shows stale target \(String(describing: state.dropHint)) instead of \(scrolledFolder.name)")

            // Drop arrives with AppKit's stale proposed item (initialFolder), while pointer is over scrolledFolder.
            #expect(list.outlineView(outline, acceptDrop: file, item: initialFolder, childIndex: NSOutlineViewDropOnItemIndex))
            #expect(try await eventually {
                state.displayedChildren(of: scrolledFolder).contains { $0.name == "dropped.txt" }
            }, "dropped into \(initialFolder.name) instead of \(scrolledFolder.name)")
            #expect(!state.displayedChildren(of: initialFolder).contains { $0.name == "dropped.txt" },
                    "file went into the out-of-sight folder \(initialFolder.name)")
            withExtendedLifetime(window) {}
        }

        /// #525. Scrolling upward while dragging also updates the status bar
        /// and drop target to the row now under the pointer.
        @Test func aDropAfterScrollingUpTargetsTheFolderUnderThePointer() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, list, window) = try await scrollableFolders(in: dir)
            let outline = list.outlineView

            outline.scrollRowToVisible(outline.numberOfRows - 1)
            let visible = outline.rows(in: outline.visibleRect)
            #expect(visible.location > 0 && visible.length > 4)
            let initialRow = visible.location + 3
            let initialFolder = try #require(outline.item(atRow: initialRow) as? ArchiveItem)
            let initialRect = outline.rect(ofRow: initialRow)
            let windowPoint = outline.convert(NSPoint(x: initialRect.midX, y: initialRect.midY), to: nil)

            let (_, file) = try drag("up.txt", in: dir)
            file.location = windowPoint
            #expect(hover(list, file, over: initialFolder) == .copy)
            #expect(state.dropHint == .addInto([initialFolder.name]))

            outline.scrollRowToVisible(0)
            let scrolledRow = outline.row(at: outline.convert(windowPoint, from: nil))
            let scrolledFolder = try #require(outline.item(atRow: scrolledRow) as? ArchiveItem)
            #expect(scrolledFolder !== initialFolder)
            #expect(state.dropHint == .addInto([scrolledFolder.name]))

            #expect(list.outlineView(outline, acceptDrop: file, item: initialFolder, childIndex: NSOutlineViewDropOnItemIndex))
            #expect(try await eventually {
                state.displayedChildren(of: scrolledFolder).contains { $0.name == "up.txt" }
            })
            #expect(!state.displayedChildren(of: initialFolder).contains { $0.name == "up.txt" })
            withExtendedLifetime(window) {}
        }

        /// #525. Scrolling onto a file row inside an expanded folder targets
        /// its parent folder, and scrolling after a drag leaves does nothing.
        @Test func scrollingOntoAFileTargetsItsParentAndNormalScrollingDoesNothing() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("source")
            for number in 1...40 {
                try FileManager.default.createDirectory(at: source.appendingPathComponent(String(format: "f%02d", number)), withIntermediateDirectories: true)
            }
            let zDocs = source.appendingPathComponent("z_docs")
            try FileManager.default.createDirectory(at: zDocs, withIntermediateDirectories: true)
            try Data("a".utf8).write(to: zDocs.appendingPathComponent("a.txt"))
            try Data("b".utf8).write(to: zDocs.appendingPathComponent("b.txt"))
            try Data("c".utf8).write(to: zDocs.appendingPathComponent("c.txt"))
            let outer = dir.appendingPathComponent("mixed.zip")
            try run("/usr/bin/zip", ["-r", outer.path, "."], cwd: source)

            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.listDefaults = UserDefaults(suiteName: "ArchiveOutlineTests-\(UUID().uuidString)")!
            state.open(url: outer)
            try await state.openTask?.value
            let list = makeList(.window, for: state)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = list.view
            list.view.layoutSubtreeIfNeeded()

            let outline = list.outlineView
            let docs = try #require(state.childItems?.first { $0.name == "z_docs" })
            outline.expandItem(docs)

            // Hover over a top folder, then scroll so a file inside z_docs is under the pointer.
            let visible = outline.rows(in: outline.visibleRect)
            let initialRow = visible.upperBound - 2
            let initialFolder = try #require(outline.item(atRow: initialRow) as? ArchiveItem)
            let initialRect = outline.rect(ofRow: initialRow)
            let windowPoint = outline.convert(NSPoint(x: initialRect.midX, y: initialRect.midY), to: nil)

            let (_, file) = try drag("onFileAfterScroll.txt", in: dir)
            file.location = windowPoint
            #expect(hover(list, file, over: initialFolder) == .copy)
            #expect(state.dropHint == .addInto([initialFolder.name]))

            outline.scrollRowToVisible(outline.numberOfRows - 1)
            let scrolledRow = outline.row(at: outline.convert(windowPoint, from: nil))
            let scrolledItem = try #require(outline.item(atRow: scrolledRow) as? ArchiveItem)
            #expect(!scrolledItem.isFolder, "expected a file inside z_docs, got \(scrolledItem.name)")
            #expect(state.dropHint == .addInto(["z_docs"]))

            #expect(list.outlineView(outline, acceptDrop: file, item: initialFolder, childIndex: NSOutlineViewDropOnItemIndex))
            #expect(try await eventually {
                state.displayedChildren(of: docs).contains { $0.name == "onFileAfterScroll.txt" }
            })
            #expect(state.dropHint == nil)

            // Normal scrolling with no drag active must not set a drop hint.
            outline.scrollRowToVisible(0)
            #expect(state.dropHint == nil)

            // Dragging out clears drag state so subsequent scrolling does nothing.
            let (_, exited) = try drag("exited.txt", in: dir)
            exited.location = windowPoint
            #expect(hover(list, exited, over: initialFolder) == .copy)
            outline.draggingExited(exited)
            #expect(state.dropHint == nil && !list.isDraggingOver)
            outline.scrollRowToVisible(outline.numberOfRows - 1)
            #expect(state.dropHint == nil)
            withExtendedLifetime(window) {}
        }

        /// #525. Even if a scroll lands on the drop frame before a bounds
        /// notification fires, `acceptDrop` resolves the target from the drag
        /// location rather than dropping into the stale folder.
        @Test func acceptDropDefensivelyResolvesTargetAfterScrollWithoutNotification() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, list, window) = try await scrollableFolders(in: dir)
            let outline = list.outlineView

            let visible = outline.rows(in: outline.visibleRect)
            let initialRow = visible.upperBound - 2
            let initialFolder = try #require(outline.item(atRow: initialRow) as? ArchiveItem)
            let initialRect = outline.rect(ofRow: initialRow)
            let windowPoint = outline.convert(NSPoint(x: initialRect.midX, y: initialRect.midY), to: nil)

            let (_, file) = try drag("defensive.txt", in: dir)
            file.location = windowPoint
            #expect(hover(list, file, over: initialFolder) == .copy)

            // Suppress bounds notifications to simulate a final scroll tick on the drop frame.
            let clipView = try #require(outline.enclosingScrollView?.contentView)
            clipView.postsBoundsChangedNotifications = false
            outline.scrollRowToVisible(outline.numberOfRows - 1)
            clipView.postsBoundsChangedNotifications = true

            let scrolledRow = outline.row(at: outline.convert(windowPoint, from: nil))
            let scrolledFolder = try #require(outline.item(atRow: scrolledRow) as? ArchiveItem)
            #expect(scrolledFolder !== initialFolder)

            #expect(list.outlineView(outline, acceptDrop: file, item: initialFolder, childIndex: NSOutlineViewDropOnItemIndex))
            #expect(try await eventually {
                state.displayedChildren(of: scrolledFolder).contains { $0.name == "defensive.txt" }
            })
            #expect(!state.displayedChildren(of: initialFolder).contains { $0.name == "defensive.txt" })
            withExtendedLifetime(window) {}
        }
    }
}

/// What the password prompt answers, one after the other.
private actor Answers {
    private var given: [String?]
    private(set) var asked = 0

    init(_ given: [String?]) { self.given = given }

    func next() -> String? {
        asked += 1
        return given.isEmpty ? nil : given.removeFirst()
    }
}

/// A file dragged over the list, as AppKit hands it to the list's checks.
@MainActor
private final class FileDrag: NSObject, @preconcurrency NSDraggingInfo {
    let draggingPasteboard: NSPasteboard

    private static var drags = 0
    /// Each drag its own, as AppKit numbers them.
    let draggingSequenceNumber: Int

    convenience init(_ file: URL) {
        self.init(writing: file as NSURL)
    }

    /// What a drag out of a list carries, a row's own item.
    init(writing item: NSPasteboardWriting) {
        Self.drags += 1
        draggingSequenceNumber = Self.drags
        draggingPasteboard = NSPasteboard(name: NSPasteboard.Name("ArchiveOutlineTests-\(UUID().uuidString)"))
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects([item])
    }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    /// Where the pointer is, in the coordinates a destination converts from.
    var location: NSPoint = .zero
    var draggingLocation: NSPoint { location }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions = [],
        for view: NSView?,
        classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}
