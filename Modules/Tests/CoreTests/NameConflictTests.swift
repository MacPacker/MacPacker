//
//  NameConflictTests.swift
//  Modules
//
//  What extraction does with a name that is taken in the destination, once the
//  user has chosen (#494). What it does unasked is in SmartExtractionTests.
//

import Foundation
import Testing
@testable import Core

extension AllCoreTests {
    @MainActor struct NameConflictTests {
        private let files = FileManager.default

        /// A folder of its own for each test, with a destination and a Trash.
        private struct Place {
            let dir: URL
            var out: URL { dir.appending(component: "out") }
            var trash: URL { dir.appending(component: "trash") }
            var staging: URL { dir.appending(component: "staging") }
        }

        private func place(_ body: (Place) async throws -> Void) async throws {
            let place = Place(dir: files.temporaryDirectory.appending(component: UUID().uuidString))
            for folder in [place.out, place.trash, place.staging] {
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            defer { try? files.removeItem(at: place.dir) }
            try await body(place)
        }

        /// Writes `path` into `folder`, its text being `text`.
        private func write(_ path: String, _ text: String, in folder: URL, date: Date? = nil) throws {
            let url = folder.appending(path: path)
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
            if let date { try files.setAttributes([.modificationDate: date], ofItemAtPath: url.path) }
        }

        private func text(_ path: String, in folder: URL) -> String? {
            try? String(contentsOf: folder.appending(path: path), encoding: .utf8)
        }

        private func names(in folder: URL) throws -> [String] {
            try files.contentsOfDirectory(atPath: folder.path).sorted()
        }

        /// What the user would have answered about names in `place.out`.
        private func answers(_ choices: [String: NameConflict.Choice], in place: Place) throws -> [NameConflict.Answer] {
            try choices.map { name, choice in
                let conflict = NameConflict(name: name, isFolder: true, date: nil, isOnlyOne: false, in: place.out)
                return NameConflict.Answer(try #require(conflict), choice)
            }
        }

        private func extractor(
            _ choices: [String: NameConflict.Choice], in place: Place,
            isCancelled: @escaping @Sendable () -> Bool = { false },
            moveItem: @escaping @Sendable (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }
        ) throws -> ArchiveExtractor {
            let trash = place.trash
            return try ArchiveExtractor(
                archiveEngineSelector: ArchiveEngineSelector7zip(),
                passwordResolver: { _ in nil },
                answers: answers(choices, in: place),
                isCancelled: isCancelled,
                moveItem: moveItem,
                trashItem: {
                    let trashed = trash.appending(component: $0.lastPathComponent)
                    try FileManager.default.moveItem(at: $0, to: trashed)
                    return trashed
                }
            )
        }

        private func moveOut(_ names: [String], choices: [String: NameConflict.Choice], in place: Place) throws -> [String] {
            try extractor(choices, in: place)
                .moveOut(names.map { place.staging.appending(component: $0) }, into: place.out)
                .map(\.lastPathComponent)
        }

        /// The number goes before a package's extension: "Demo.app 2" is no
        /// app. A plain folder is still not split at a dot.
        @Test func aSecondAppStaysAnApp() async throws {
            try await place { place in
                for name in ["Demo.app", "photos.2024"] { try write("\(name)/x", "", in: place.out) }
                #expect(SmartExtraction.freeName("Demo.app", in: place.out, isDirectory: true) == "Demo 2.app")
                #expect(SmartExtraction.freeName("photos.2024", in: place.out, isDirectory: true) == "photos.2024 2")
            }
        }

        /// An app is replaced whole: nothing of the old one is left in it.
        @Test func aReplacedAppGoesToTheTrashWhole() async throws {
            try await place { place in
                try write("Demo.app/Contents/old", "old", in: place.out)
                try write("Demo.app/Contents/new", "new", in: place.staging)
                #expect(try moveOut(["Demo.app"], choices: ["Demo.app": .replace], in: place) == ["Demo.app"])
                #expect(try names(in: place.out) == ["Demo.app"])
                #expect(try names(in: place.out.appending(path: "Demo.app/Contents")) == ["new"])
                #expect(text("Demo.app/Contents/old", in: place.trash) == "old")
            }
        }

        /// A link is replaced itself: what it points to stays.
        @Test func aReplacedLinkIsNotFollowed() async throws {
            try await place { place in
                try write("elsewhere/mine", "mine", in: place.dir)
                try files.createSymbolicLink(
                    at: place.out.appending(component: "Docs"), withDestinationURL: place.dir.appending(component: "elsewhere"))
                try write("Docs/new", "new", in: place.staging)
                _ = try moveOut(["Docs"], choices: ["Docs": .replace], in: place)
                #expect(try names(in: place.out.appending(component: "Docs")) == ["new"])
                #expect(text("elsewhere/mine", in: place.dir) == "mine")
            }
        }

        /// Each name has its own answer, and one nobody was asked about gets a
        /// free name.
        @Test func eachNameHasItsOwnAnswer() async throws {
            try await place { place in
                for name in ["a", "b", "c"] {
                    try write("\(name).txt", "old", in: place.out)
                    try write("\(name).txt", "new", in: place.staging)
                }
                let placed = try moveOut(
                    ["a.txt", "b.txt", "c.txt"], choices: ["a.txt": .replace, "b.txt": .keepBoth], in: place)
                #expect(placed == ["a.txt", "b 2.txt", "c 2.txt"])
                #expect(try names(in: place.out) == ["a.txt", "b 2.txt", "b.txt", "c 2.txt", "c.txt"])
                #expect(text("a.txt", in: place.out) == "new")
                #expect(text("b.txt", in: place.out) == "old")
                #expect(try names(in: place.trash) == ["a.txt"])
            }
        }

        /// The newer of two files stays, in subfolders too, and an app inside
        /// is not merged.
        @Test func mergingKeepsTheNewerItems() async throws {
            try await place { place in
                let old = Date(timeIntervalSinceNow: -5000), new = Date(timeIntervalSinceNow: -1000)
                try write("Docs/sub/mine newer", "mine", in: place.out, date: new)
                try write("Docs/sub/mine older", "mine", in: place.out, date: old)
                try write("Docs/only mine", "mine", in: place.out)
                try write("Docs/Demo.app/old", "", in: place.out)
                try files.setAttributes([.modificationDate: old], ofItemAtPath: place.out.appending(path: "Docs/Demo.app").path)
                try write("Docs/sub/mine newer", "theirs", in: place.staging, date: old)
                try write("Docs/sub/mine older", "theirs", in: place.staging, date: new)
                try write("Docs/only theirs", "theirs", in: place.staging)
                try write("Docs/Demo.app/new", "", in: place.staging)
                try files.setAttributes([.modificationDate: new], ofItemAtPath: place.staging.appending(path: "Docs/Demo.app").path)

                #expect(try moveOut(["Docs"], choices: ["Docs": .merge], in: place) == ["Docs"])
                #expect(try names(in: place.out) == ["Docs"])
                #expect(try names(in: place.out.appending(component: "Docs")) == ["Demo.app", "only mine", "only theirs", "sub"])
                #expect(try names(in: place.out.appending(path: "Docs/sub")) == ["mine newer", "mine older"])
                #expect(text("Docs/sub/mine newer", in: place.out) == "mine")
                #expect(text("Docs/sub/mine older", in: place.out) == "theirs")
                #expect(try names(in: place.out.appending(path: "Docs/Demo.app")) == ["new"])
                #expect(try names(in: place.trash) == ["Demo.app", "mine older"])
            }
        }

        /// A name can be as long as a volume allows: with a number it is not.
        @Test func anItemWithTheLongestNameIsReplaced() async throws {
            try await place { place in
                let name = String(repeating: "a", count: 255)
                try write(name, "old", in: place.out)
                try write(name, "new", in: place.staging)
                #expect(try moveOut([name], choices: [name: .replace], in: place) == [name])
                #expect(text(name, in: place.out) == "new")
            }
        }

        /// The old item is only gone once the new one is in its place: a copy
        /// that fails, as onto a full disk, never touches it, and a last step
        /// that fails brings it back.
        @Test(arguments: [1, 2]) func aFailedReplaceLeavesTheOldItem(failingMove: Int) async throws {
            struct Full: Error {}
            final class Moves: @unchecked Sendable { var count = 0 }
            try await place { place in
                try write("a.txt", "old", in: place.out)
                try write("a.txt", "new", in: place.staging)
                let moves = Moves()
                let extractor = try extractor(["a.txt": .replace], in: place, moveItem: { from, to in
                    moves.count += 1
                    if moves.count == failingMove { throw Full() }
                    try FileManager.default.moveItem(at: from, to: to)
                })
                #expect(throws: Full.self) {
                    try extractor.moveOut(
                        [place.staging.appending(component: "a.txt")], into: place.out)
                }
                #expect(text("a.txt", in: place.out) == "old")
                #expect(try names(in: place.out) == ["a.txt"])
            }
        }

        /// Without a Trash on the volume, as on a server, the old item is
        /// deleted, but not before the new one is there.
        @Test(arguments: [false, true]) func withoutATrashTheOldItemIsDeleted(lastMoveFails: Bool) async throws {
            struct Lost: Error {}
            try await place { place in
                try write("Docs/old", "old", in: place.out)
                try write("Docs/new", "new", in: place.staging)
                let there = place.out.appending(component: "Docs").path
                let extractor = try ArchiveExtractor(
                    archiveEngineSelector: ArchiveEngineSelector7zip(),
                    passwordResolver: { _ in nil },
                    answers: answers(["Docs": .replace], in: place),
                    moveItem: { from, to in
                        if lastMoveFails, to.path == there { throw Lost() }
                        try FileManager.default.moveItem(at: from, to: to)
                    },
                    trashItem: { _ in throw CocoaError(.featureUnsupported) }
                )
                let moveOut = {
                    try extractor.moveOut(
                        [place.staging.appending(component: "Docs")], into: place.out)
                }
                if lastMoveFails { #expect(throws: Lost.self) { try moveOut() } } else { _ = try moveOut() }
                #expect(try names(in: place.out) == ["Docs"])
                #expect(try names(in: place.out.appending(component: "Docs")) == [lastMoveFails ? "old" : "new"])
            }
        }

        /// A merge is no permission to replace a folder with a file.
        @Test func mergingKeepsAFileAndAFolderApart() async throws {
            try await place { place in
                try write("Docs/Reports/mine", "mine", in: place.out, date: .distantPast)
                try files.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: place.out.appending(path: "Docs/Reports").path)
                try write("Docs/Reports", "theirs", in: place.staging, date: Date(timeIntervalSinceNow: -1000))
                // not the name the other one gets
                try write("Docs/Reports 2", "another", in: place.staging, date: Date(timeIntervalSinceNow: -500))
                _ = try moveOut(["Docs"], choices: ["Docs": .merge], in: place)
                #expect(text("Docs/Reports/mine", in: place.out) == "mine")
                #expect(text("Docs/Reports 2", in: place.out) == "another")
                #expect(text("Docs/Reports 3", in: place.out) == "theirs")
                #expect(try names(in: place.trash) == [])
            }
        }

        /// An archive need not hold a folder's date, or any: what was
        /// extracted then has today's, and is not the newer one for that.
        @Test(arguments: [false, true]) func mergingIsNotFooledByAMissingDate(newerInside: Bool) async throws {
            try await place { place in
                let old = Date(timeIntervalSinceNow: -5000), new = Date(timeIntervalSinceNow: -1000)
                try write("Docs/Demo.app/Contents/x", "mine", in: place.out, date: newerInside ? old : new)
                // the folder's own is that of when it was extracted, later than both
                try files.setAttributes(
                    [.modificationDate: Date(timeIntervalSinceNow: -100)], ofItemAtPath: place.out.appending(path: "Docs/Demo.app/Contents").path)
                try write("Docs/ahead.txt", "mine", in: place.out, date: old)
                try write("Docs/ahead.txt", "theirs", in: place.staging, date: Date(timeIntervalSinceNow: 3600))
                try write("Docs/a.txt", "mine", in: place.out, date: old)
                try write("Docs/Demo.app/Contents/x", "theirs", in: place.staging, date: newerInside ? new : old)
                let extractor = try extractor(["Docs": .merge], in: place)
                try write("Docs/a.txt", "theirs", in: place.staging)
                try extractor.moveOut([place.staging.appending(component: "Docs")], into: place.out)
                #expect(text("Docs/ahead.txt", in: place.out) == "theirs")
                #expect(text("Docs/Demo.app/Contents/x", in: place.out) == (newerInside ? "theirs" : "mine"))
                #expect(text("Docs/a.txt", in: place.out) == "mine")
            }
        }

        /// What the user changed in it since the extraction began counts.
        @Test func mergingKeepsAPackageChangedMeanwhile() async throws {
            try await place { place in
                try write("Docs/Demo.app/Contents/x", "mine", in: place.out, date: Date(timeIntervalSinceNow: -5000))
                try write("Docs/Demo.app/Contents/x", "theirs", in: place.staging, date: Date(timeIntervalSinceNow: -1000))
                let extractor = try extractor(["Docs": .merge], in: place)
                try write("Docs/Demo.app/Contents/edited", "just now", in: place.out)
                try extractor.moveOut([place.staging.appending(component: "Docs")], into: place.out)
                #expect(text("Docs/Demo.app/Contents/x", in: place.out) == "mine")
                #expect(text("Docs/Demo.app/Contents/edited", in: place.out) == "just now")
            }
        }

        /// The attributes of a file that was not taken over are not given to
        /// the one that stays, but any file can have a name with "._".
        @Test func mergingLeavesOutOnlyTheAttributesOfWhatStays() async throws {
            try await place { place in
                let old = Date(timeIntervalSinceNow: -5000), new = Date(timeIntervalSinceNow: -1000)
                let appleDouble = Data([0x00, 0x05, 0x16, 0x07, 0x00, 0x02, 0x00, 0x00])
                for name in ["kept", "real"] {
                    try write("Docs/\(name)", "mine", in: place.out, date: new)
                    try write("Docs/\(name)", "theirs", in: place.staging, date: old)
                }
                try write("Docs/._real", "mine", in: place.out, date: old)
                try write("Docs/._real", "theirs", in: place.staging, date: new)
                try appleDouble.write(to: place.staging.appending(path: "Docs/._kept"))
                try appleDouble.write(to: place.staging.appending(path: "._Docs"))
                #expect(try moveOut(["Docs", "._Docs"], choices: ["Docs": .merge], in: place) == ["Docs"])
                #expect(try names(in: place.out) == ["Docs"])
                // no listing of Foundation's tells these names
                for name in ["._Docs", "Docs/._kept"] {
                    #expect(!files.fileExists(atPath: place.out.appending(path: name).path))
                }
                #expect(text("Docs/._real", in: place.out) == "theirs")
            }
        }

        /// The answer was about the item there was. Another one that takes its
        /// name, before or while the new one is copied, stays.
        @Test(arguments: [NameConflict.Choice.replace, .merge], [false, true])
        func anItemNobodyWasAskedAboutStays(choice: NameConflict.Choice, whileCopying: Bool) async throws {
            // merging copies nothing beside the folder
            if choice == .merge, whileCopying { return }
            try await place { place in
                try write("Docs/asked", "", in: place.out)
                try write("Docs/new", "new", in: place.staging)
                let there = place.out.appending(component: "Docs")
                let swap: @Sendable () throws -> Void = {
                    try FileManager.default.removeItem(at: there)
                    try FileManager.default.createDirectory(at: there, withIntermediateDirectories: false)
                    try Data().write(to: there.appending(component: "not asked"))
                }
                let extractor = try extractor(["Docs": choice], in: place, moveItem: { from, to in
                    try FileManager.default.moveItem(at: from, to: to)
                    if whileCopying { try swap() }
                })
                if !whileCopying { try swap() }
                let placed = try extractor.moveOut([place.staging.appending(component: "Docs")], into: place.out)
                #expect(placed.map(\.lastPathComponent) == ["Docs 2"])
                #expect(try names(in: there) == ["not asked"])
                #expect(try names(in: place.trash) == [])
            }
        }

        /// The new item is not left behind out of sight when it can't get the
        /// free name either.
        @Test func aFailedMoveToAFreeNameLeavesNothingHidden() async throws {
            struct TooLong: Error {}
            try await place { place in
                try write("a.txt", "asked", in: place.out)
                try write("a.txt", "new", in: place.staging)
                let there = place.out.appending(component: "a.txt")
                let extractor = try extractor(["a.txt": .replace], in: place, moveItem: { from, to in
                    if to.lastPathComponent == "a 2.txt" { throw TooLong() }
                    try FileManager.default.moveItem(at: from, to: to)
                    try Data("not asked".utf8).write(to: there)
                })
                #expect(throws: TooLong.self) {
                    try extractor.moveOut([place.staging.appending(component: "a.txt")], into: place.out)
                }
                #expect(try names(in: place.out) == ["a.txt"])
                #expect(text("a.txt", in: place.out) == "not asked")
            }
        }

        /// Cancel, while the new item is still being copied, replaces nothing.
        @Test func cancellingWhileCopyingReplacesNothing() async throws {
            try await place { place in
                try write("a.txt", "old", in: place.out)
                try write("a.txt", "new", in: place.staging)
                let cancel = ExtractionCancelFlag()
                let extractor = try extractor(["a.txt": .replace], in: place, isCancelled: { cancel.isCancelled }, moveItem: { from, to in
                    try FileManager.default.moveItem(at: from, to: to)
                    cancel.cancel()
                })
                #expect(throws: CancellationError.self) {
                    try extractor.moveOut([place.staging.appending(component: "a.txt")], into: place.out)
                }
                #expect(try names(in: place.out) == ["a.txt"])
                #expect(text("a.txt", in: place.out) == "old")
                #expect(try names(in: place.trash) == [])
            }
        }

        // MARK: From an archive

        /// Two selected items can have the same name: the answer is about the
        /// one that was asked about, whichever arrives first.
        @Test func theAnswerIsForOneOfTwoItemsOfAName() async throws {
            try await place { place in
                let state = try await open(["A/Docs/new": "new", "B/Docs": "a file"], as: "Pack", in: place)
                try write("Docs/mine", "mine", in: place.out)
                let items = state.entries.values.filter { $0.name == "Docs" }
                #expect(items.count == 2)
                let folder = try #require(items.first { $0.isFolder })
                let asked = await state.nameConflicts(extracting: [folder], to: place.out, smart: false)
                _ = await state.extract(
                    items: items, to: place.out, smart: false, answers: asked.map { NameConflict.Answer($0, .merge) }).value
                #expect(await state.nameConflicts(extracting: items, to: place.out, smart: false).count == 1)
                #expect(state.error == nil)
                #expect(try names(in: place.out) == ["Docs", "Docs 2"])
                #expect(try names(in: place.out.appending(component: "Docs")) == ["mine", "new"])
                #expect(text("Docs 2", in: place.out) == "a file")
            }
        }

        /// Of an archive opened in place and a file in it, both arrive.
        @Test func aFileInAnOpenedArchiveIsAskedAboutToo() async throws {
            try await place { place in
                _ = try await open(["report.txt": "new"], as: "Inner", in: place)
                try files.removeItem(at: place.dir.appending(component: "source"))
                try files.createDirectory(at: place.dir.appending(component: "source"), withIntermediateDirectories: true)
                try files.moveItem(at: place.dir.appending(component: "Inner.zip"), to: place.dir.appending(path: "source/Inner.zip"))
                let state = try await open([:], as: "Outer", in: place)
                let found = try await state.entries(along: "Inner.zip/report.txt")
                let items = try #require(found)
                #expect(items.count == 2)
                try write("report.txt", "old", in: place.out)
                #expect(await state.nameConflicts(extracting: items, to: place.out, smart: false).map(\.name) == ["report.txt"])
            }
        }

        /// Smart extraction fills a folder of its own first, out of sight:
        /// stopped, at the password say, that goes again.
        @Test func aStoppedMergeLeavesNoSecondFolder() async throws {
            try await place { place in
                let state = try await open(["a.txt": "new", "b.txt": "new"], as: "Pack", in: place, password: "x")
                try write("Pack/mine", "mine", in: place.out)
                let items = Array(state.entries.values.filter { $0.type != .root })
                let answers = await state.nameConflicts(extracting: items, to: place.out, smart: true)
                    .map { NameConflict.Answer($0, .merge) }
                final class Seen: @unchecked Sendable { var names: [String] = [] }
                let seen = Seen()
                state.passwordProvider = { _ in
                    // half way, with something in it
                    let names = (try? FileManager.default.contentsOfDirectory(atPath: place.out.path)) ?? []
                    seen.names = names
                    for name in names where name.hasPrefix(".MacPacker-") {
                        try? Data().write(to: place.out.appending(path: "\(name)/half"))
                    }
                    return nil
                }
                _ = await state.extract(items: items, to: place.out, smart: true, answers: answers).value
                #expect(seen.names.count == 2)
                #expect(seen.names.filter { !$0.hasPrefix(".MacPacker-") } == ["Pack"])
                #expect(try names(in: place.out) == ["Pack"])
                #expect(try names(in: place.out.appending(component: "Pack")) == ["mine"])
            }
        }

        private func open(
            _ entries: [String: String], as name: String, in place: Place, password: String? = nil
        ) async throws -> ArchiveState {
            let source = place.dir.appending(component: "source")
            for (path, text) in entries { try write(path, text, in: source) }
            let zip = place.dir.appending(component: "\(name).zip")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            process.arguments = (password.map { ["-P", $0] } ?? []) + ["-qr", zip.path, "."]
            process.currentDirectoryURL = source
            try process.run()
            process.waitUntilExit()
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.open(url: zip)
            try await state.openTask?.value
            return state
        }

        /// Smart extraction puts several items into one folder: its name is the
        /// one to ask about, not theirs.
        @Test func theNamesAskedAboutAreThoseThatArrive() async throws {
            try await place { place in
                let state = try await open(["a.txt": "new", "Docs/b.txt": "new"], as: "Pack", in: place)
                for name in ["a.txt", "Docs/b.txt", "b.txt", "Pack/a.txt"] { try write(name, "old", in: place.out) }
                let items = state.entries.values.filter { $0.type != .root }
                let a = try #require(items.first { $0.name == "a.txt" })

                #expect(await state.nameConflicts(extracting: nil, to: place.out, smart: true).map(\.name) == ["Pack"])
                #expect(await state.nameConflicts(extracting: Array(items), to: place.out, smart: true).map(\.name) == ["Pack"])
                #expect(await state.nameConflicts(extracting: [a], to: place.out, smart: true).map(\.name) == ["a.txt"])
                // b.txt goes along in its folder
                let apart = await state.nameConflicts(extracting: Array(items), to: place.out, smart: false)
                #expect(apart.map(\.name) == ["a.txt", "Docs"])
                #expect(apart.map(\.areFolders) == [false, true])
                #expect(await state.nameConflicts(extracting: nil, to: place.out, smart: false).map(\.name) == apart.map(\.name))
                // told only of a single item, as Finder does
                #expect(apart.first?.existing == .unknown)
                try files.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: place.out.appending(path: "a.txt").path)
                #expect(await state.nameConflicts(extracting: [a], to: place.out, smart: true).map(\.existing) == [.older])
                #expect(await state.nameConflicts(extracting: nil, to: place.trash, smart: false).isEmpty)
            }
        }

        @Test func tellsTheOlderItemFromTheNewer() async throws {
            try await place { place in
                let date = Date(timeIntervalSinceNow: -5000)
                try write("a.txt", "", in: place.out, date: date)
                let age = { (offset: Double) in
                    NameConflict(name: "a.txt", isFolder: false, date: date.addingTimeInterval(offset), isOnlyOne: true, in: place.out)?.existing
                }
                #expect(age(60) == .older)
                #expect(age(-60) == .newer)
                #expect(age(1) == .unknown)
                #expect(NameConflict(name: "a.txt", isFolder: false, date: nil, isOnlyOne: true, in: place.out)?.existing == .unknown)
            }
        }

        /// The folder smart extraction makes is merged too, for the whole
        /// archive and for all of its items selected.
        @Test(arguments: [true, false]) func theContainerIsMerged(selected: Bool) async throws {
            try await place { place in
                // an item in it can have the folder's own name
                let state = try await open(["a.txt": "new", "Pack/b.txt": "new"], as: "Pack", in: place)
                try write("Pack/mine", "mine", in: place.out)
                let answers = await state.nameConflicts(
                    extracting: selected ? Array(state.entries.values.filter { $0.type != .root }) : nil, to: place.out, smart: true
                ).map { NameConflict.Answer($0, .merge) }
                #expect(answers.count == 1)
                let placed = if selected {
                    await state.extract(
                        items: state.entries.values.filter { $0.type != .root }, to: place.out, smart: true, answers: answers).value
                } else {
                    await state.extract(to: place.out, smart: true, answers: answers).value
                }
                #expect(state.error == nil)
                #expect(placed.map(\.lastPathComponent) == ["Pack"])
                #expect(try names(in: place.out) == ["Pack"])
                #expect(try names(in: place.out.appending(component: "Pack")) == ["Pack", "a.txt", "mine"])
            }
        }
    }
}
