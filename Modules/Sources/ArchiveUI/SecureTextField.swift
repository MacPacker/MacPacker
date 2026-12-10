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
/// `isRevealed` shows the password as typed, still in a Roman layout.
///
/// SwiftUI's `SecureField` is the same `NSSecureTextField`, but SwiftUI resets
/// the cell's `allowedInputSourceLocales` to `[]` on every update (macOS 27),
/// and the modifier that would set it, `inputSourceLocales(_:)`, is not public;
/// its `TextField` does the same. Here SwiftUI never touches the cell, so the
/// Roman-only setting holds. Back to SwiftUI's fields once they keep it, and
/// AppKit switches back on its own.
public struct SecureTextField: View {
    @Binding private var text: String
    private let prompt: String
    private let isRevealed: Bool
    private let bezelStyle: NSTextField.BezelStyle
    private let onSubmit: (() -> Void)?

    /// `bezelStyle: .roundedBezel` looks like `.textFieldStyle(.roundedBorder)`.
    public init(
        _ prompt: String = "",
        text: Binding<String>,
        isRevealed: Bool = false,
        bezelStyle: NSTextField.BezelStyle = .squareBezel,
        onSubmit: (() -> Void)? = nil
    ) {
        self.prompt = prompt
        _text = text
        self.isRevealed = isRevealed
        self.bezelStyle = bezelStyle
        self.onSubmit = onSubmit
    }

    public var body: some View {
        // a field of its own for each: AppKit's password field shows no text
        if isRevealed {
            Field(text: $text, prompt: prompt, isRevealed: true, bezelStyle: bezelStyle, onSubmit: onSubmit)
        } else {
            Field(text: $text, prompt: prompt, isRevealed: false, bezelStyle: bezelStyle, onSubmit: onSubmit)
        }
    }
}

private struct Field: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    let isRevealed: Bool
    let bezelStyle: NSTextField.BezelStyle
    let onSubmit: (() -> Void)?

    func makeNSView(context: Context) -> NSTextField {
        // `init(string:)` sets a field up like SwiftUI's: one line that scrolls
        let field: NSTextField = isRevealed ? ShownField(string: text) : HiddenField(string: text)
        // AppKit's password field takes Roman input only by itself
        if isRevealed { (field.cell as? NSTextFieldCell)?.allowedInputSourceLocales = [NSAllRomanInputSourcesLocaleIdentifier] }
        field.placeholderString = prompt
        field.bezelStyle = bezelStyle
        field.drawsBackground = bezelStyle != .roundedBezel
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        // a change from outside, such as the field cleared for another try
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: Field

        init(parent: Field) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        /// Return submits; without `onSubmit` it does what it does in AppKit.
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)), let onSubmit = parent.onSubmit else { return false }
            onSubmit()
            return true
        }
    }
}

/// AppKit's password field.
private final class HiddenField: NSSecureTextField {
    override func becomeFirstResponder() -> Bool {
        InputMethod.remember()
        return super.becomeFirstResponder()
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        InputMethod.putBack()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // its prompt closed, or the eye turned
        if window == nil { InputMethod.putBack() }
    }
}

/// The password as typed, in a field that takes Roman input only.
private final class ShownField: NSTextField {
    override func becomeFirstResponder() -> Bool {
        InputMethod.remember()
        return super.becomeFirstResponder()
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        InputMethod.putBack()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { InputMethod.putBack() }
    }
}

/// Puts back the input method a password field switched away from (#447).
/// AppKit switches to a Roman layout as a password field takes focus, but
/// leaves it on after, until the user switches apps.
@MainActor private enum InputMethod {
    /// The input method the user had before the first password field.
    private static var previous: TISInputSource?

    /// A password field's window closed or gave up being key; or it is key
    /// again, with the field's Roman layout back on.
    private static let windowObservers: Void = {
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { putBack() }
        }
        center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if passwordFieldHasFocus { remember() } }
        }
    }()

    static func remember() {
        _ = windowObservers
        guard previous == nil, let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              !isRoman(current) else { return }
        previous = current
        log.debug("Input method remembered", context: ["source": id(current)])
    }

    /// Once focus has settled, so that from one password field to the next the
    /// Roman layout stays on. In the background macOS has put it back itself.
    static func putBack() {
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
              let field = (window.firstResponder as? NSTextView)?.delegate as? NSTextField else { return false }
        return (field is HiddenField || field is ShownField) && field.window === window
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
