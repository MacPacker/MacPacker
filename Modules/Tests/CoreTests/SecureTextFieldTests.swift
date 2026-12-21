//
//  SecureTextFieldTests.swift
//  Modules
//
//  Password fields switch Chinese, Japanese and Korean input methods to a Roman
//  layout while they have focus, as AppKit's own do, shown with the eye too
//  (#447).
//

import AppKit
import SwiftUI
import Testing
@testable import ArchiveUI

extension AllCoreTests {

    @MainActor struct SecureTextFieldTests {

        private final class Typed {
            var text = ""
            var submitted: String?
        }

        /// The view in a window, its password field focused: the field editor.
        private func focus(_ view: some View, secure: Bool = true) throws -> NSTextView {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
            let host = NSHostingView(rootView: view)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            func textField(in view: NSView) -> NSTextField? {
                view as? NSTextField ?? view.subviews.lazy.compactMap(textField).first
            }
            let field = try #require(textField(in: host), "no password field")
            #expect(field is NSSecureTextField == secure)
            #expect(window.makeFirstResponder(field))
            return try #require(window.firstResponder as? NSTextView, "the field has no field editor")
        }

        /// What switches an input method off, and back on after: the focused
        /// field's input context takes Roman input sources only. SwiftUI's
        /// `SecureField` in its place fails here, its context takes any.
        @Test func aFocusedPasswordFieldTakesRomanInputOnly() throws {
            let editor = try focus(SecureTextField(text: .constant("")))
            #expect(editor.inputContext?.allowedInputSourceLocales == [NSAllRomanInputSourcesLocaleIdentifier])
        }

        /// The eye shows the password in another field, a Roman one too. Typing
        /// more into the shown password goes no other way than into the hidden
        /// one. SwiftUI's `TextField` in its place fails here.
        @Test func aShownPasswordTakesRomanInputOnlyToo() throws {
            let editor = try focus(SecureTextField(text: .constant(""), isRevealed: true), secure: false)
            #expect(editor.inputContext?.allowedInputSourceLocales == [NSAllRomanInputSourcesLocaleIdentifier])
        }

        @Test func typingReachesTheBindingAndReturnSubmits() throws {
            let typed = Typed()
            let editor = try focus(SecureTextField(
                text: Binding(get: { typed.text }, set: { typed.text = $0 }),
                onSubmit: { typed.submitted = typed.text }
            ))
            editor.insertText("secret", replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(typed.text == "secret")
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            #expect(typed.submitted == "secret")
        }
    }
}
