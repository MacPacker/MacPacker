//
//  ArchiveSearchFieldSyncTests.swift
//  Modules
//
//  The toolbar search field must not lose letters when queued toolbar updates
//  from `ArchiveState.objectWillChange` run after a newer keystroke has entered
//  the field editor but before `search(_:)` delivered it (#527), while still
//  reflecting programmatic changes (`-SearchQuery`, leaving search, closing).
//

import AppKit
import Combine
import Testing
@testable import ArchiveUI
@testable import Core

extension AllCoreTests {

    @MainActor struct ArchiveSearchFieldSyncTests {

        private func makeFocusedSearchField() throws -> (NSWindow, NSSearchField, NSTextView) {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 300, height: 100),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            let field = NSSearchField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
            field.sendsSearchStringImmediately = true
            window.contentView?.addSubview(field)
            #expect(window.makeFirstResponder(field))
            let editor = try #require(window.firstResponder as? NSTextView, "search field has no field editor")
            return (window, field, editor)
        }

        private func type(_ text: String, into editor: NSTextView) {
            editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        }

        private func drainMainQueue() async {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async {
                    continuation.resume()
                }
            }
        }

        /// Reproduces #527: `search("n")` updates `ArchiveState` and queues a
        /// toolbar update on the main queue, `"o"` lands in the field editor
        /// before `search("no")` fires, and the queued update runs while state
        /// still holds `"n"`.
        @Test func rapidTypingSurvivesQueuedStateUpdate() async throws {
            let (window, field, editor) = try makeFocusedSearchField()
            defer { _ = window }
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            let sync = ArchiveSearchFieldSync()
            sync.attach(field, stateText: state.searchText)

            var cancellables = Set<AnyCancellable>()
            state.objectWillChange
                .receive(on: DispatchQueue.main)
                .sink { sync.update(field, stateText: state.searchText) }
                .store(in: &cancellables)

            // Keystroke "n" arrives and is sent to state (queues objectWillChange updates)
            type("n", into: editor)
            state.search(field.stringValue)
            sync.recordFieldInput(stateText: state.searchText)

            // Next keystroke "o" reaches the field before search(_:) fires
            type("o", into: editor)
            #expect(field.stringValue == "no")

            // Queued updateToolbar() runs while state still has "n"
            await drainMainQueue()
            #expect(field.stringValue == "no")

            // Remaining letters continue cleanly
            state.search(field.stringValue)
            sync.recordFieldInput(stateText: state.searchText)
            for letter in ["t", "e", "s"] {
                type(letter, into: editor)
                await drainMainQueue()
                state.search(field.stringValue)
                sync.recordFieldInput(stateText: state.searchText)
            }

            #expect(field.stringValue == "notes")
            #expect(state.searchText == "notes")
        }

        /// An unrelated state update before the first `search(_:)` fires must
        /// not wipe out the character the user just typed.
        @Test func unrelatedUpdateBeforeFirstSearchActionKeepsInput() throws {
            let (window, field, editor) = try makeFocusedSearchField()
            defer { _ = window }
            let sync = ArchiveSearchFieldSync()
            sync.attach(field, stateText: "")

            type("n", into: editor)
            sync.update(field, stateText: "")
            #expect(field.stringValue == "n")
        }

        /// Clearing the field and immediately typing again must keep the new
        /// text when queued updates for `""` arrive.
        @Test func clearThenRapidTypeKeepsNewInput() throws {
            let (window, field, editor) = try makeFocusedSearchField()
            defer { _ = window }
            let sync = ArchiveSearchFieldSync()
            sync.attach(field, stateText: "")

            type("notes", into: editor)
            sync.recordFieldInput(stateText: "notes")

            // User clicks clear (×) or presses Backspace to empty the field
            editor.string = ""
            // Even before search("") fires, stale update for "notes" must not restore it
            sync.update(field, stateText: "notes")
            #expect(field.stringValue == "")

            // search("") fires, then user immediately types "a" before queued update runs
            sync.recordFieldInput(stateText: "")
            type("a", into: editor)
            sync.update(field, stateText: "")
            #expect(field.stringValue == "a")
        }

        /// Programmatic `-SearchQuery` changes must update the field even when
        /// it already has text and focus.
        @Test func programmaticSearchQueryUpdatesFocusedField() throws {
            let (window, field, editor) = try makeFocusedSearchField()
            defer { _ = window }
            let sync = ArchiveSearchFieldSync()
            sync.attach(field, stateText: "")

            type("old", into: editor)
            sync.recordFieldInput(stateText: "old")

            sync.update(field, stateText: "deep")
            #expect(field.stringValue == "deep")
        }

        /// Navigating into a folder, going up, or closing the archive clears
        /// `ArchiveState.searchText` outside the field and must clear the field
        /// even while it has text and focus.
        @Test func programmaticClearEmptiesFocusedField() throws {
            let (window, field, editor) = try makeFocusedSearchField()
            defer { _ = window }
            let sync = ArchiveSearchFieldSync()
            sync.attach(field, stateText: "")

            type("notes", into: editor)
            sync.recordFieldInput(stateText: "notes")

            sync.update(field, stateText: "")
            #expect(field.stringValue == "")
        }

        /// If the state stores a normalized form of what the field sent, queued
        /// updates for that normalized text must not rewrite the field mid-typing.
        @Test func normalizedStateFromFieldInputDoesNotOverwriteField() throws {
            let (window, field, editor) = try makeFocusedSearchField()
            defer { _ = window }
            let sync = ArchiveSearchFieldSync()
            sync.attach(field, stateText: "")

            type("a ", into: editor)
            // Suppose state stored trimmed "a"
            sync.recordFieldInput(stateText: "a")
            sync.update(field, stateText: "a")
            #expect(field.stringValue == "a ")
        }

        /// Attaching a newly created toolbar item initializes it to existing
        /// state text (e.g. `-SearchQuery` applied before toolbar creation or
        /// toolbar customization re-inserting the item).
        @Test func attachInitializesFieldAndPreventsRedundantOverwrite() throws {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 300, height: 100),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            defer { _ = window }
            let field = NSSearchField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
            field.sendsSearchStringImmediately = true
            window.contentView?.addSubview(field)

            let sync = ArchiveSearchFieldSync()
            sync.attach(field, stateText: "query")
            #expect(field.stringValue == "query")

            #expect(window.makeFirstResponder(field))
            let editor = try #require(window.firstResponder as? NSTextView)
            editor.setSelectedRange(NSRange(location: editor.string.count, length: 0))
            type("2", into: editor)
            sync.update(field, stateText: "query")
            #expect(field.stringValue == "query2")
        }

        /// Exercises real `ArchiveState` programmatic paths (`-SearchQuery` and
        /// `openParent()`) through the same `objectWillChange` subscription as
        /// `ArchiveWindowController`.
        @Test func archiveStateProgrammaticSearchAndClearSyncToFocusedField() async throws {
            let (window, field, editor) = try makeFocusedSearchField()
            defer { _ = window }
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            let sync = ArchiveSearchFieldSync()
            sync.attach(field, stateText: state.searchText)

            var cancellables = Set<AnyCancellable>()
            state.objectWillChange
                .receive(on: DispatchQueue.main)
                .sink { sync.update(field, stateText: state.searchText) }
                .store(in: &cancellables)

            // User types in the field
            type("old", into: editor)
            state.search(field.stringValue)
            sync.recordFieldInput(stateText: state.searchText)
            await drainMainQueue()
            #expect(field.stringValue == "old")

            // Programmatic search (e.g. -SearchQuery) replaces focused text
            state.search("deep")
            await drainMainQueue()
            #expect(field.stringValue == "deep")

            // Going up / leaving search clears focused text
            state.openParent()
            await drainMainQueue()
            #expect(state.searchText == "")
            #expect(field.stringValue == "")
        }
    }
}
