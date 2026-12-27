//
//  ChecksumsWindow.swift
//  MacPacker
//
//  Created by Claude on 11.12.26.
//

import AppKit
import Core
import SwiftUI

/// The Checksums window (#233): each file's CRC-32, MD5, SHA-1, SHA-256 and
/// SHA-512, each with a button that copies it. For Verify Checksum from
/// Clipboard it also says whether the clipboard holds one of them.
@MainActor
final class ChecksumsWindowController: NSWindowController, NSWindowDelegate {
    /// A window shown is kept until it closes.
    private static var shown: Set<ChecksumsWindowController> = []
    private let state: ChecksumsState

    /// Shows the window and starts reading the files. A window asked for comes
    /// to the front; one with a verdict comes up behind Finder's menu and
    /// leaves Finder the focus, as a test's verdict does.
    static func show(_ state: ChecksumsState, activates: Bool) {
        let controller = ChecksumsWindowController(state: state)
        shown.insert(controller)
        state.start()
        if activates {
            NSApp.activate(ignoringOtherApps: true)
            controller.showWindow(nil)
        } else {
            controller.window?.orderFrontRegardless()
        }
    }

    private init(state: ChecksumsState) {
        self.state = state
        // sized once, to content whose height stays as it is while the files
        // are read: no measuring while progress arrives
        let content = NSHostingView(rootView: ChecksumsView(state: state))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: content.fittingSize),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.contentView = content
        window.title = String(localized: .checksumsTitle)
        window.setAccessibilityIdentifier(AccessibilityIdentifier.checksumsWindow)
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func windowWillClose(_ notification: Notification) {
        state.stop()
        Self.shown.remove(self)
    }
}

private struct ChecksumsView: View {
    @ObservedObject var state: ChecksumsState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(state.rows) { row in
                    FileChecksumsView(row: row, verdict: state.verdict(for: row))
                }
            }
            .padding(20)
        }
        .frame(maxHeight: 600)
    }
}

/// One file: its name with how far it is read, or the verdict, then a row
/// per checksum.
private struct FileChecksumsView: View {
    let row: ChecksumsState.Row
    let verdict: FileChecksums.Verdict?

    /// The checksums' font, and how wide a SHA-256 is in it: a SHA-512 takes
    /// two lines of that.
    private static let font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    private static let width = ceil(("0" as NSString).size(withAttributes: [.font: font]).width * 64) + 1

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(verbatim: row.url.lastPathComponent)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    status
                }
                if let folder = row.folder {
                    // as wide as the checksums: a long path doesn't widen the window
                    Text(verbatim: folder)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                }
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(FileChecksums.Kind.allCases, id: \.self) { kind in
                    GridRow {
                        Text(verbatim: kind.name)
                            .foregroundStyle(.secondary)
                        // as wide as the checksum, unseen until it is there:
                        // the window keeps its size while the file is read
                        Text(verbatim: checksums?.values[kind] ?? String(repeating: "0", count: kind.length))
                            .font(Font(Self.font as CTFont))
                            .frame(width: Self.width, alignment: .leading)
                            .opacity(checksums == nil ? 0 : 1)
                            .textSelection(.enabled)
                        Button {
                            copy(checksums?.values[kind])
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                        .help(Text(.commonCopy))
                        .accessibilityLabel(Text(.commonCopy))
                        .disabled(checksums == nil)
                        // the checksum the clipboard holds
                        Image(systemName: "checkmark")
                            .foregroundStyle(.green)
                            .opacity(verdict == .matches(kind) ? 1 : 0)
                    }
                }
            }
        }
    }

    private var checksums: FileChecksums? {
        if case .done(let checksums) = row.status { checksums } else { nil }
    }

    /// Takes the place of the progress once the file is read, on the same line.
    @ViewBuilder
    private var status: some View {
        switch row.status {
        case .reading(let part):
            ProgressView(value: part)
                .controlSize(.small)
                .frame(width: 120)
        case .failed:
            Label { Text(.checksumsCantReadFile) } icon: { Image(systemName: "xmark.circle.fill") }
                .foregroundStyle(.red)
        case .done:
            switch verdict {
            case .matches:
                Label { Text(.checksumsMatchesClipboard) } icon: { Image(systemName: "checkmark.circle.fill") }
                    .foregroundStyle(.green)
            case .noMatch:
                Label { Text(.checksumsDoesNotMatchClipboard) } icon: { Image(systemName: "xmark.circle.fill") }
                    .foregroundStyle(.red)
            case .nothingToCompare:
                Text(.checksumsNoChecksumOnClipboard)
                    .foregroundStyle(.secondary)
            case nil:
                EmptyView()
            }
        }
    }

    private func copy(_ checksum: String?) {
        guard let checksum else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(checksum, forType: .string)
    }
}
