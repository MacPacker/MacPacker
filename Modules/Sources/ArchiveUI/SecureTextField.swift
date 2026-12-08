//
//  SecureTextField.swift
//  ArchiveUI
//

import AppKit
import SwiftUI

/// A password field that switches a Chinese, Japanese or Korean input method to
/// a Roman layout while it has focus, and back after, as every AppKit password
/// field does (#447). Typing a password through an input method hands it to
/// that method, often a third party's, and may turn it into other characters.
///
/// SwiftUI's `SecureField` is the same `NSSecureTextField`, but SwiftUI resets
/// the cell's `allowedInputSourceLocales` to `[]` on every update (macOS 27),
/// and the modifier that would set it, `inputSourceLocales(_:)`, is not public.
/// Here SwiftUI never touches the cell, so AppKit's Roman-only default holds.
/// Back to `SecureField` once SwiftUI keeps that default.
public struct SecureTextField: NSViewRepresentable {
    @Binding private var text: String
    private let prompt: String
    private let bezelStyle: NSTextField.BezelStyle
    private let onSubmit: (() -> Void)?

    /// `bezelStyle: .roundedBezel` looks like `.textFieldStyle(.roundedBorder)`.
    public init(
        _ prompt: String = "",
        text: Binding<String>,
        bezelStyle: NSTextField.BezelStyle = .squareBezel,
        onSubmit: (() -> Void)? = nil
    ) {
        self.prompt = prompt
        _text = text
        self.bezelStyle = bezelStyle
        self.onSubmit = onSubmit
    }

    public func makeNSView(context: Context) -> NSSecureTextField {
        // `init(string:)` sets a field up like SwiftUI's: one line that scrolls
        let field = NSSecureTextField(string: text)
        field.placeholderString = prompt
        field.bezelStyle = bezelStyle
        field.drawsBackground = bezelStyle != .roundedBezel
        field.delegate = context.coordinator
        return field
    }

    public func updateNSView(_ field: NSSecureTextField, context: Context) {
        context.coordinator.parent = self
        // a change from outside, such as the field cleared for another try
        if field.stringValue != text { field.stringValue = text }
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    public final class Coordinator: NSObject, NSTextFieldDelegate {
        fileprivate var parent: SecureTextField

        fileprivate init(parent: SecureTextField) { self.parent = parent }

        public func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        /// Return submits; without `onSubmit` it does what it does in AppKit.
        public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)), let onSubmit = parent.onSubmit else { return false }
            onSubmit()
            return true
        }
    }
}
