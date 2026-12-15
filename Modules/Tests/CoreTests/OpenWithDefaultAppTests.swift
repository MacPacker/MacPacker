//
//  OpenWithDefaultAppTests.swift
//  Modules
//
//  Open with: an entry goes to the app macOS opens it with, as a copy, also an
//  archive the window would open itself, such as a disk image in a zip (#489).
//  The archives are made at test time.
//

import Testing
import Foundation
@testable import Core

extension AllCoreTests {

    @MainActor struct OpenWithDefaultAppTests {

        private final class Handed { var urls: [URL] = [] }

        /// outer.zip holding inner.zip, an archive the window opens itself.
        private func open(in dir: URL) async throws -> (ArchiveState, Handed) {
            let src = dir.appending(component: "src")
            try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
            try "p1\n".write(to: src.appending(component: "p1.txt"), atomically: true, encoding: .utf8)
            try pack(.zip, ["p1.txt"], of: src, into: src.appending(component: "inner.zip"))
            let outer = dir.appending(component: "outer.zip")
            try pack(.zip, ["inner.zip"], of: src, into: outer)

            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.defaults = isolatedDefaults()
            let handed = Handed()
            state.openFileExternally = { handed.urls.append($0) }
            state.open(url: outer)
            try await state.openTask?.value
            return (state, handed)
        }

        private func inner(in state: ArchiveState) throws -> ArchiveItem {
            try #require(state.entries.values.first { $0.name == "inner.zip" && $0.type == .file })
        }

        /// The archive goes to its app whole, and the window stays where it is.
        @Test func anArchiveGoesToItsAppNotIntoTheWindow() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, handed) = try await open(in: dir)
            let item = try inner(in: state)
            let shown = state.selectedItem

            try await state.openWithDefaultAppAsync(item: item)

            #expect(handed.urls.map(\.lastPathComponent) == ["inner.zip"])
            let copy = try #require(handed.urls.first)
            #expect(try Data(contentsOf: copy) == Data(contentsOf: dir.appending(path: "src/inner.zip")))
            #expect(item.children == nil, "it opened in the window")
            #expect(state.selectedItem === shown, "the window went into it")
            #expect(!state.isBusy)
        }

        /// One already open below its row goes all the same: it is unpacked
        /// from the archive around it once more.
        @Test func anArchiveOpenInTheWindowGoesToo() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, handed) = try await open(in: dir)
            let item = try inner(in: state)
            try await state.openInPlace(item: item)
            #expect(item.children?.isEmpty == false)

            try await state.openWithDefaultAppAsync(item: item)

            let copy = try #require(handed.urls.first)
            #expect(try Data(contentsOf: copy) == Data(contentsOf: dir.appending(path: "src/inner.zip")))
        }

        /// Closing the window removes the copy, whether or not its app is done
        /// with it: a mounted disk image keeps reading the file it opened.
        @Test func closingTheWindowRemovesTheCopy() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, handed) = try await open(in: dir)
            try await state.openWithDefaultAppAsync(item: try inner(in: state))
            let copy = try #require(handed.urls.first)

            state.clean()
            await state.cleanTask?.value

            #expect(!FileManager.default.fileExists(atPath: copy.path))
        }
    }
}
