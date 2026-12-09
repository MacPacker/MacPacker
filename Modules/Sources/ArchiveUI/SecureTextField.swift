//
//  SecureTextField.swift
//  ArchiveUI
//

import AppKit
import Carbon
import SwiftUI
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "password")

/// A password field that switches a Chinese, Japanese or Korean input method to
/// a Roman layout while it has focus, as every AppKit password field does, and
/// back after (#447). Typing a password through an input method hands it to
/// that method, often a third party's, and may turn it into other characters.
///
/// SwiftUI's `SecureField` is the same `NSSecureTextField`, but SwiftUI resets
/// the cell's `allowedInputSourceLocales` to `[]` on every update (macOS 27),
/// and the modifier that would set it, `inputSourceLocales(_:)`, is not public.
/// Here SwiftUI never touches the cell, so AppKit's Roman-only default holds.
/// Back to `SecureField` once SwiftUI keeps that default, and AppKit switches
/// back on its own.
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
        let field = Field(string: text)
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

/// Puts back the input method a password field switched away from (#447).
/// AppKit switches to a Roman layout as the field takes focus, but leaves it on
/// after, until the user switches apps.
private final class Field: NSSecureTextField {
    /// The input method the user had before the first password field.
    private static var previous: TISInputSource?

    override func becomeFirstResponder() -> Bool {
        log.debug("Password field focused")
        Self.rememberInputMethod()
        return super.becomeFirstResponder()
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        log.debug("Password field left")
        Self.restoreInputMethod()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
        center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        // gone: its prompt closed, or the eye showed the password
        guard let window else {
            log.debug("Password field gone")
            return Self.restoreInputMethod()
        }
        // back from another window, or its prompt or sheet closed
        center.addObserver(self, selector: #selector(windowDidBecomeKey), name: NSWindow.didBecomeKeyNotification, object: window)
        center.addObserver(self, selector: #selector(windowDidResignKey), name: NSWindow.didResignKeyNotification, object: window)
    }

    @objc private func windowDidBecomeKey(_ notification: Notification) {
        if currentEditor() != nil { Self.rememberInputMethod() }
    }

    @objc private func windowDidResignKey(_ notification: Notification) {
        log.debug("Password window left")
        Self.restoreInputMethod()
    }

    private static func rememberInputMethod() {
        guard previous == nil, let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              !isRoman(current) else { return }
        previous = current
        log.debug("Input method remembered", context: ["source": id(current)])
    }

    /// Once focus has settled, so that from one password field to the next the
    /// Roman layout stays on. In the background macOS has put it back itself.
    private static func restoreInputMethod() {
        Task { @MainActor in
            guard let previous else { return }
            guard NSApplication.shared.isActive, !passwordFieldHasFocus else {
                return log.debug("Input method kept", context: ["active": "\(NSApplication.shared.isActive)"])
            }
            Self.previous = nil
            let status = TISSelectInputSource(previous)
            log.info("Input method put back", context: ["source": id(previous), "status": "\(status)"])
        }
    }

    private static var passwordFieldHasFocus: Bool {
        guard let window = NSApplication.shared.keyWindow,
              let editor = window.firstResponder as? NSTextView else { return false }
        return (editor.delegate as? NSSecureTextField)?.window === window
    }

    private static func id(_ source: TISInputSource) -> String {
        guard let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return "?" }
        return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
    }

    private static func isRoman(_ source: TISInputSource) -> Bool {
        guard let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(value).takeUnretainedValue())
    }
}
