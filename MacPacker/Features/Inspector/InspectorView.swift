//
//  InspectorView.swift
//  MacPacker
//
//  Created by Claude on 11.12.26.
//

import AppKit
import Core
import SwiftUI
import UniformTypeIdentifiers

/// The inspector on the right of an archive window (#478): what is selected,
/// or with nothing selected, the archive; then its checksums. A preview can
/// take a section of its own here later.
struct InspectorView: View {
    @ObservedObject var archiveState: ArchiveState
    @StateObject private var checksums: InspectorChecksums
    @AppStorage(Keys.showsInspector) private var showsInspector = false
    @AppStorage(Keys.inspectorInfoExpanded) private var infoExpanded = true
    @AppStorage(Keys.inspectorChecksumsExpanded) private var checksumsExpanded = true
    /// The archive's file: its kind, size and date.
    @State private var file: ArchiveFile?
    @State private var commentExpanded = true

    init(archiveState: ArchiveState) {
        self.archiveState = archiveState
        _checksums = StateObject(wrappedValue: InspectorChecksums(state: archiveState))
    }

    private var subject: InspectorChecksums.Subject? {
        InspectorChecksums.subject(in: archiveState)
    }

    /// As `ArchiveSplitViewController` shows it. Folded away, the view stays
    /// and is told of every change: nothing is read for it then.
    private var isShown: Bool {
        showsInspector && archiveState.hasArchive
    }

    var body: some View {
        ScrollView {
            // ponytail: walks a selected folder's entries with every change of
            // the window's state; keep the totals if huge folders feel slow
            if isShown, let info = archiveState.inspectorInfo(file: file) {
                VStack(alignment: .leading, spacing: 0) {
                    InspectorHeader(info: info, icon: icon)
                    Divider()
                    InspectorSection(title: Text(.commonInfo), isExpanded: $infoExpanded) {
                        InspectorInfoRows(info: info)
                    }
                    if let comment = info.archiveComment, !comment.allSatisfy(\.isWhitespace) {
                        Divider()
                        InspectorSection(title: Text(.inspectorArchiveComment), isExpanded: $commentExpanded) {
                            Text(verbatim: comment)
                                .font(.callout)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if subject != nil {
                        Divider()
                        InspectorSection(title: Text(.checksumsTitle), isExpanded: $checksumsExpanded) {
                            InspectorChecksumRows(
                                status: checksums.status,
                                verdict: checksums.verdict,
                                calculate: { checksums.calculate() },
                                compare: { checksums.compare(with: NSPasteboard.general.string(forType: .string) ?? "") },
                                copy: copy
                            )
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier(AccessibilityIdentifier.inspector)
        .task(id: FileKey(url: archiveState.url, saves: archiveState.rereadsAfterSave)) {
            file = nil
            guard let url = archiveState.url else { return }
            file = try? await ArchiveFile.at(url)
        }
        .onChange(of: subject, initial: true) { update() }
        .onChange(of: checksumsExpanded) { update() }
        .onChange(of: isShown) { update() }
        .onDisappear { checksums.stop() }
    }

    private struct FileKey: Equatable {
        let url: URL?
        let saves: Int
    }

    /// Read only while they show.
    private func update() {
        if isShown && checksumsExpanded {
            checksums.show(subject)
        } else {
            checksums.stop()
        }
    }

    /// That the clipboard then matches says nothing: the answer goes.
    private func copy(_ checksum: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(checksum, forType: .string)
        checksums.verdict = nil
    }

    private var icon: NSImage {
        let workspace = NSWorkspace.shared
        switch archiveState.selectedItems.count {
        // by type: the file's own would be read from disk with every change
        case 0:
            let type = archiveState.url.flatMap { UTType(filenameExtension: $0.pathExtension) }
            return workspace.icon(for: type ?? .archive)
        case 1:
            let item = archiveState.selectedItems[0]
            if item.isFolder { return workspace.icon(for: .folder) }
            return workspace.icon(for: UTType(filenameExtension: (item.name as NSString).pathExtension) ?? .data)
        default:
            return NSImage(named: NSImage.multipleDocumentsName) ?? workspace.icon(for: .data)
        }
    }
}

/// Its icon, name and kind, as Finder's Get Info window starts.
private struct InspectorHeader: View {
    let info: InspectorInfo
    let icon: NSImage

    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            Group {
                if let name = info.name {
                    Text(verbatim: name)
                } else {
                    Text(.commonItemCount(info.itemCount ?? 0))
                }
            }
            .font(.headline)
            .multilineTextAlignment(.center)
            .textSelection(.enabled)
            if let subtitle {
                Text(verbatim: subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(16)
    }

    /// "Folder · 12 items": several entries are counted in the name already.
    private var subtitle: String? {
        let count = info.name == nil ? nil : info.itemCount.map { String(localized: .commonItemCount($0)) }
        let parts = [info.kind, count].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// A part of the inspector that opens and closes; it stays as it was left.
private struct InspectorSection<Content: View>: View {
    let title: Text
    @Binding var isExpanded: Bool
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    title.font(.headline)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            if isExpanded {
                content
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// Where it is, its sizes, date and permissions: what the archive says.
private struct InspectorInfoRows: View {
    let info: InspectorInfo

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 6) {
            if !info.location.isEmpty {
                row(.inspectorWhere, info.location.joined(separator: " › "))
            }
            if let size = info.size {
                row(.columnSize, Self.bytes(size))
            }
            if let packed = info.packedSize {
                row(.columnPackedSize, Self.bytes(packed))
            }
            if let ratio = info.ratio {
                row(.inspectorRatio, ratio.formatted(.percent.precision(.fractionLength(0))))
            }
            if let modified = info.modified {
                row(.columnDateModified, EntryText.date(modified))
            }
            if let permissions = info.permissions {
                row(.columnPermissions, EntryText.permissions(permissions))
            }
        }
        .font(.callout)
    }

    private func row(_ label: LocalizedStringResource, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            Text(verbatim: value)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// "109 KB (108,949 bytes)", as Finder writes a size; below a kilobyte
    /// the bytes alone.
    private static func bytes(_ count: Int64) -> String {
        guard count >= 1000 else { return EntryText.size(count) }
        let exact = ByteCountFormatter()
        exact.allowedUnits = .useBytes
        exact.countStyle = .file
        return "\(EntryText.size(count)) (\(exact.string(fromByteCount: count)))"
    }
}

/// All the checksums at once, each with its copy button, and Compare with
/// Clipboard: the clipboard is read on that click only. A big file's wait for
/// Calculate.
private struct InspectorChecksumRows: View {
    let status: InspectorChecksums.Status
    let verdict: FileChecksums.Verdict?
    let calculate: () -> Void
    let compare: () -> Void
    let copy: (String) -> Void

    var body: some View {
        switch status {
        case .none:
            EmptyView()
        case .waiting:
            Button(action: calculate) {
                Text(.commonCalculate)
            }
        case .reading(let part):
            ProgressView(value: part)
        case .failed:
            Label {
                Text(.checksumsCantReadFile)
            } icon: {
                Image(systemName: "xmark.circle.fill")
            }
            .foregroundStyle(.red)
        case .done(let checksums):
            VStack(alignment: .leading, spacing: 10) {
                Button(action: compare) {
                    Text(.inspectorCompareWithClipboard)
                }
                switch verdict {
                case .matches:
                    Label {
                        Text(.checksumsMatchesClipboard)
                    } icon: {
                        Image(systemName: "checkmark.circle.fill")
                    }
                    .foregroundStyle(.green)
                case .noMatch:
                    Label {
                        Text(.checksumsDoesNotMatchClipboard)
                    } icon: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .foregroundStyle(.red)
                case .nothingToCompare:
                    Text(.checksumsNoChecksumOnClipboard)
                        .foregroundStyle(.secondary)
                case nil:
                    EmptyView()
                }
                ForEach(FileChecksums.Kind.allCases, id: \.self) { kind in
                    if let value = checksums.values[kind] {
                        ChecksumRow(kind: kind, value: value, matches: verdict == .matches(kind), copy: copy)
                    }
                }
            }
        }
    }
}

/// Its name and copy button, then the value: in groups of eight, which the
/// eye compares more easily and lines break between. The copy is without
/// the gaps.
private struct ChecksumRow: View {
    let kind: FileChecksums.Kind
    let value: String
    let matches: Bool
    let copy: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(verbatim: kind.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if matches {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
                Spacer()
                Button {
                    copy(value)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .help(Text(.commonCopy))
                .accessibilityLabel(Text(.commonCopy))
            }
            Text(verbatim: grouped)
                .font(.system(.subheadline, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background(matches ? AnyShapeStyle(.green.opacity(0.12)) : AnyShapeStyle(.quaternary.opacity(0.6)),
                            in: .rect(cornerRadius: 6))
                .overlay {
                    if matches {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(.green.opacity(0.7))
                    }
                }
                .contextMenu {
                    Button {
                        copy(value)
                    } label: {
                        Text(.commonCopy)
                    }
                }
        }
    }

    private var grouped: String {
        stride(from: 0, to: value.count, by: 8).map { start in
            let from = value.index(value.startIndex, offsetBy: start)
            return String(value[from..<(value.index(from, offsetBy: 8, limitedBy: value.endIndex) ?? value.endIndex)])
        }
        // four groups to a line at the inspector's first width, 300 pt
        .joined(separator: " ")
    }
}
