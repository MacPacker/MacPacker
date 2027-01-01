//
//  ArchiveSavePanel.swift
//  MacPacker
//
//  Created by Stephan Arenswald on 16.07.26.
//

import AppKit
import ArchiveUI
import Core
import Swift7zip
import SwiftUI
import UniformTypeIdentifiers

/// Save's first step, as a sheet: the format and every option, the same rows
/// the Quick Compress window shows, as Pages' File ▸ Export To asks before its
/// save panel. The panel then opens with the name in that format: once it
/// shows, macOS takes no name from the app (#228).
struct ArchiveSaveOptionsView: View {
    @ObservedObject var options: ArchiveSaveOptions
    /// `true` for Continue, `false` for Cancel
    var onDone: (Bool) -> Void

    /// As wide as the Quick Compress window's options. The height follows the
    /// rows, which come and go with the format.
    static let width: CGFloat = 420

    var body: some View {
        VStack(spacing: 0) {
            SaveOptionsRows(options: options)
                .padding(16)
            Divider()
            HStack {
                Spacer()
                Button { onDone(false) } label: {
                    Text(.commonCancel)
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("saveOptionsCancelButton")
                // no archive is locked behind a password nobody confirmed
                Button { onDone(true) } label: {
                    Text(.commonContinue)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!options.canSave)
                .accessibilityIdentifier("saveOptionsContinueButton")
            }
            .padding(12)
        }
        .frame(width: Self.width)
    }
}

/// Every save option, as label-and-control rows. Rows rather than a grouped
/// form: the values line up in one column, a password field looks like a field,
/// and the whole set fits without scrolling. Only what works on macOS is here —
/// no self-extracting archives, update modes, thread counts or raw 7-Zip
/// parameters.
struct SaveOptionsRows: View {
    @ObservedObject var options: ArchiveSaveOptions
    /// Quick Compress keeps its format menu in the titlebar, so it hides the row.
    var showsFormat = true
    /// One switch for every way of compressing, the same as in Settings.
    @AppStorage(Keys.excludeMacData) private var excludeMacData = false
    /// The eye beside the password shows both fields as typed.
    @State private var showsPassword = false

    private let fieldWidth: CGFloat = 170

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsFormat {
                row(Text(.archiveSaveFormat)) {
                    Picker(selection: $options.format) {
                        ForEach(ArchiveSaveOptions.Format.allCases, id: \.self) { format in
                            Text(verbatim: format.rawValue).tag(format)
                        }
                    } label: {
                        EmptyView()
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("saveOptions.format")
                }
            }
            if options.levels.count > 1 {
                row(Text(.commonCompression)) {
                    // 7-Zip's names for the levels
                    Picker(selection: $options.level) {
                        ForEach(options.levels, id: \.self) { level in
                            Text(verbatim: compressionLevelName(level)).tag(level)
                        }
                    } label: {
                        EmptyView()
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("saveOptions.level")
                }
            }
            if !options.lrzipVersions.isEmpty {
                row(Text(.archiveSaveLrzipVersion)) {
                    Picker(selection: $options.lrzipVersion) {
                        ForEach(options.lrzipVersions, id: \.self) { version in
                            Text(verbatim: version.rawValue).tag(version)
                        }
                    } label: {
                        EmptyView()
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("saveOptions.lrzipVersion")
                }
                if options.lrzipVersion == .v07 {
                    note(Text(.archiveSaveLrzipVersionNote))
                        .accessibilityIdentifier("saveOptions.lrzipVersionNote")
                }
            }
            if !options.volumeSizes.isEmpty {
                row(Text(.archiveSaveSplitIntoVolumes)) {
                    VolumeControl(options: options)
                        .fixedSize()
                        .accessibilityIdentifier("saveOptions.volume")
                }
            }

            if options.canEncrypt {
                passwordRows
            }

            if !options.methods.isEmpty {
                Divider()
                codecRows
            }

            row(Text(.archiveSaveExcludeMacData)) {
                HStack(spacing: 6) {
                    MacDataInfoButton()
                    Toggle(isOn: $excludeMacData) { EmptyView() }
                        .labelsHidden()
                        .accessibilityIdentifier("saveOptions.excludeMacData")
                }
            }
        }
    }

    /// Password, its repetition, and how it locks: zip and 7z only.
    @ViewBuilder private var passwordRows: some View {
        Divider()

        row(Text(.commonPassword)) {
            HStack(spacing: 6) {
                passwordField($options.password, id: "saveOptions.password")
                PasswordRevealButton(isRevealed: $showsPassword)
                    .accessibilityIdentifier("saveOptions.showPassword")
            }
        }
        row(Text(.archiveSavePasswordVerify)) {
            HStack(spacing: 6) {
                passwordField($options.passwordConfirmation, id: "saveOptions.passwordVerify")
                // as wide as the eye above, so that the fields line up
                PasswordRevealButton(isRevealed: $showsPassword).hidden()
            }
        }
        // zip can still use ZipCrypto for old tools; 7z is AES-256 only
        if options.encryptions.count > 1 {
            row(Text(.archiveSaveEncryptionMethod)) {
                EncryptionControl(options: options)
                    .fixedSize()
                    .accessibilityIdentifier("saveOptions.encryptionMethod")
            }
        }
        // a zip always lists its file names in the clear
        if options.canEncryptFileNames {
            row(Text(.archiveSaveEncryptFileNames)) {
                Toggle(isOn: $options.encryptFileNames) { EmptyView() }
                    .labelsHidden()
                    .accessibilityIdentifier("saveOptions.encryptNames")
            }
        }
        encryptionNote
    }

    /// Method, dictionary, word size, solid blocks: for a format with methods to
    /// choose from.
    @ViewBuilder private var codecRows: some View {
        Group {
            row(Text(.archiveSaveMethod)) {
                MethodControl(options: options)
                    .fixedSize()
                    .accessibilityIdentifier("saveOptions.method")
            }
            if !options.dictionarySizes.isEmpty {
                row(Text(.archiveSaveDictionarySize)) {
                    DictionaryControl(options: options)
                        .fixedSize()
                        .accessibilityIdentifier("saveOptions.dictionary")
                }
            }
            if !options.wordSizes.isEmpty {
                row(Text(.archiveSaveWordSize)) {
                    WordSizeControl(options: options)
                        .fixedSize()
                        .accessibilityIdentifier("saveOptions.wordSize")
                }
            }
            if options.hasSolidBlocks {
                row(Text(.archiveSaveSolidBlockSize)) {
                    SolidControl(options: options)
                        .fixedSize()
                        .accessibilityIdentifier("saveOptions.solid")
                }
            }
        }
        // at Store nothing is compressed, so these do nothing
        .disabled(!options.compresses)
    }

    /// Dots, or the password as typed once the eye shows it.
    private func passwordField(_ text: Binding<String>, id: String) -> some View {
        // not SwiftUI's fields: they leave input methods on (#447)
        SecureTextField(text: text, isRevealed: showsPassword)
            .frame(width: fieldWidth)
            .accessibilityIdentifier(id)
    }

    /// Label left, control right, so every value sits in the same column.
    @ViewBuilder
    private func row<Control: View>(_ label: Text, @ViewBuilder _ control: () -> Control) -> some View {
        HStack(spacing: 12) {
            label
            Spacer(minLength: 8)
            control()
        }
    }

    @ViewBuilder private var encryptionNote: some View {
        switch options.passwordNote {
        case .problem(let problem):
            note(Text(verbatim: problem.message), red: true)
                .accessibilityIdentifier("saveOptions.problem")
        case .zipCryptoIsWeak:
            note(Text(.archivePasswordZipCryptoWarning))
        case .zipNamesStayReadable:
            note(Text(.archiveSaveEncryptFileNamesHint))
        case .builtInToolsCannotOpen:
            note(Text(.archivePasswordSevenZipBuiltInToolsHint))
        case nil:
            EmptyView()
        }
    }

    private func note(_ text: Text, red: Bool = false) -> some View {
        text
            .font(.caption)
            .foregroundStyle(red ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The ⓘ beside "Leave out Mac-specific data": what exactly stays out, as a
/// plain list. The writer's `excludingMacData` and sidecar rule are the same list.
struct MacDataInfoButton: View {
    @State private var isShown = false

    var body: some View {
        Button {
            isShown.toggle()
        } label: {
            Label {
                Text(.archiveSaveMacDataLeftOut)
            } icon: {
                Image(systemName: "info.circle")
            }
            .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .help(Text(.archiveSaveMacDataLeftOut))
        .accessibilityIdentifier("saveOptions.macDataInfo")
        .popover(isPresented: $isShown, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(Self.leftOut.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: "•")
                        Text(line)
                    }
                }
            }
            .padding(12)
        }
    }

    private static let leftOut: [LocalizedStringResource] = [
        .archiveSaveMacDataDsStoreFiles,
        .archiveSaveMacDataSidecars,
        .archiveSaveMacDataFinderTags,
        .archiveSaveMacDataCustomIcons,
        .archiveSaveMacDataHiddenFlags,
        .archiveSaveMacDataDownloadAddresses,
        .archiveSaveMacDataExtendedAttributes,
    ]
}

/// The option controls themselves, without labels: each menu's choices
/// written once.
struct VolumeControl: View {
    @ObservedObject var options: ArchiveSaveOptions

    var body: some View {
        Picker(selection: $options.volumeSize) {
            Text(.archiveSaveDontSplit)
                .tag(UInt64?.none)
            ForEach(options.volumeSizes, id: \.self) { size in
                Text(verbatim: sizeName(size)).tag(UInt64?.some(size))
            }
        } label: {
            EmptyView()
        }
        .labelsHidden()
    }
}

struct EncryptionControl: View {
    @ObservedObject var options: ArchiveSaveOptions

    var body: some View {
        Picker(selection: $options.encryption) {
            ForEach(options.encryptions, id: \.self) { encryption in
                Text(verbatim: encryption.displayName).tag(encryption)
            }
        } label: {
            EmptyView()
        }
        .labelsHidden()
    }
}

struct MethodControl: View {
    @ObservedObject var options: ArchiveSaveOptions

    var body: some View {
        Picker(selection: $options.method) {
            automaticEntry().tag(CompressionOptions.Method?.none)
            ForEach(options.methods, id: \.self) { method in
                Text(verbatim: method.displayName).tag(CompressionOptions.Method?.some(method))
            }
        } label: {
            EmptyView()
        }
        .labelsHidden()
    }
}

struct DictionaryControl: View {
    @ObservedObject var options: ArchiveSaveOptions

    var body: some View {
        Picker(selection: $options.dictionarySize) {
            automaticEntry().tag(UInt64?.none)
            ForEach(options.dictionarySizes, id: \.self) { size in
                Text(verbatim: sizeName(size)).tag(UInt64?.some(size))
            }
        } label: {
            EmptyView()
        }
        .labelsHidden()
    }
}

struct WordSizeControl: View {
    @ObservedObject var options: ArchiveSaveOptions

    var body: some View {
        Picker(selection: $options.wordSize) {
            automaticEntry().tag(UInt32?.none)
            ForEach(options.wordSizes, id: \.self) { size in
                Text(verbatim: "\(size)").tag(UInt32?.some(size))
            }
        } label: {
            EmptyView()
        }
        .labelsHidden()
    }
}

struct SolidControl: View {
    @ObservedObject var options: ArchiveSaveOptions

    var body: some View {
        Picker(selection: $options.solidBlockSize) {
            automaticEntry().tag(UInt64?.none)
            Text(.archiveSaveNonSolid)
                .tag(UInt64?.some(0))
            ForEach(options.solidBlockSizes.filter { $0 != .max }, id: \.self) { size in
                Text(verbatim: sizeName(size)).tag(UInt64?.some(size))
            }
            Text(.archiveSaveSolid)
                .tag(UInt64?.some(.max))
        } label: {
            EmptyView()
        }
        .labelsHidden()
    }
}

/// The entry that leaves a setting to the format and the level.
func automaticEntry() -> Text {
    Text(.archiveContentViewerAutomatic)
}

/// 7-Zip's name for a compression level.
func compressionLevelName(_ level: UInt32) -> String {
    switch level {
    case 0: String(localized: .archiveSaveLevelStore)
    case 1: String(localized: .archiveSaveLevelFastest)
    case 3: String(localized: .archiveSaveLevelFast)
    case 7: String(localized: .archiveSaveLevelMaximum)
    case 9: String(localized: .archiveSaveLevelUltra)
    default: String(localized: .archiveSaveLevelNormal)
    }
}

/// "64 KB", "16 MB": 7-Zip's sizes are binary, BZip2's block sizes decimal.
private func sizeName(_ bytes: UInt64) -> String {
    Int64(clamping: bytes).formatted(.byteCount(style: bytes % 1024 == 0 ? .memory : .decimal))
}

private extension CompressionOptions.Method {
    /// How 7-Zip spells the codec in its own UI.
    var displayName: String {
        switch self {
        case .lzma2: return "LZMA2"
        case .lzma: return "LZMA"
        case .deflate: return "Deflate"
        case .bzip2: return "BZip2"
        case .ppmd: return "PPMd"
        case .copy: return "Copy"
        }
    }
}

private extension CompressionOptions.Encryption {
    var displayName: String {
        switch self {
        case .aes256: return "AES-256"
        case .zipCrypto: return "ZipCrypto"
        }
    }
}

extension ArchiveSaveOptions.PasswordProblem {
    var message: String {
        switch self {
        case .mismatch:
            String(localized: .errorPasswordMismatch)
        case .notASCII:
            String(localized: .archiveContentViewerZipPasswordCharacterHint)
        case .tooLong:
            String(localized: .archivePasswordMaxLengthHint(CompressionOptions.zipAESPasswordLimit))
        }
    }
}

/// Shows the archive save panel — for a new archive, and for Save As — and
/// writes the archive to the picked location.
@MainActor
enum ArchiveSavePanel {
    /// - Parameter onSave: called with the running save `Task` once the user
    ///   confirms the panel, or `nil` if they cancel it. Lets callers (e.g. the
    ///   save-on-close prompt) wait for the write before acting.
    static func runAndSave(
        state: ArchiveState,
        window: NSWindow? = nil,
        onSave: ((Task<Void, Never>?) -> Void)? = nil
    ) {
        let options = ArchiveSaveOptions()
        // Save As starts from the archive's own format, a new archive from the
        // format saved last.
        if let own = state.url.flatMap({ ArchiveSaveOptions.Format(fileName: $0.lastPathComponent) }) {
            options.format = own
        }
        // Save As opens where the archive is, as documents do
        run(options: options,
            name: state.name ?? String(localized: .commonNewArchive),
            in: state.url?.deletingLastPathComponent(),
            window: window) { picked in
            // saved first: `onSave?(…)` would skip its argument, the save
            // included, for a caller without one
            let save = picked.flatMap { state.save(to: $0.url, options: $0.options) }
            onSave?(save)
        }
    }

    /// Finder's Compress To… (#382): the options and the panel for files no
    /// window holds.
    /// - Returns: where and how to write them, `nil` when it is cancelled
    static func ask(
        options: ArchiveSaveOptions,
        name: String,
        in folder: URL
    ) async -> (url: URL, options: CompressionOptions)? {
        await withCheckedContinuation { continuation in
            run(options: options, name: name, in: folder, window: nil) { continuation.resume(returning: $0) }
        }
    }

    /// The format and its options first, then the panel, starting at `name`
    /// in that format. `done` gets where and how to write, or `nil` for Cancel
    /// in either; what was picked is remembered for the next save.
    private static func run(
        options: ArchiveSaveOptions,
        name: String,
        in folder: URL?,
        window: NSWindow?,
        done: @escaping ((url: URL, options: CompressionOptions)?) -> Void
    ) {
        askOptions(options, on: window) { confirmed in
            guard confirmed else { return done(nil) }
            let panel = NSSavePanel()
            panel.canCreateDirectories = true
            panel.title = String(localized: .commonNewArchive)
            panel.directoryURL = folder
            // Both before the panel shows: after that it takes a new type but
            // no name, and swaps the last extension itself. The panel holds the
            // name to the type, so a zip is never written as x.7z; a tarball's
            // type is its last extension's, as no type is called `tar.gz`.
            let last = options.format.rawValue.components(separatedBy: ".").last ?? options.format.rawValue
            panel.allowedContentTypes = [UTType(filenameExtension: last) ?? .data]
            panel.nameFieldStringValue = options.format.fileName(from: name)

            let completion: (NSApplication.ModalResponse) -> Void = { response in
                // Continue is off while the password has a problem
                guard response == .OK, let url = panel.url, let compression = options.compressionOptions else {
                    return done(nil)
                }
                options.remember()
                done((url, compression))
            }
            if let window {
                panel.beginSheetModal(for: window, completionHandler: completion)
            } else {
                panel.begin(completionHandler: completion)
            }
        }
    }

    /// The options' own window, for Finder's Compress To…, which has none to
    /// put a sheet on. AppKit keeps no window alive for being on screen.
    private static var optionsWindow: NSWindow?

    /// The options as a sheet on `window`, or in a window of their own
    /// without one. `done` comes once they are gone, so the save panel can
    /// take their place. Under the App Sandbox that panel is a Powerbox window
    /// hosted out of process.
    ///
    /// Filled and sized before it is shown: a sheet presented first came down
    /// blank and then jumped to its real height once the content arrived.
    ///
    /// The window is built with the style mask it keeps. The old code created it
    /// from a controller and changed `styleMask` afterwards, which rebuilt the
    /// window's frame view around content that was already there — that is what
    /// left the switches without their knob until the first click.
    private static func askOptions(_ options: ArchiveSaveOptions, on window: NSWindow?, done: @escaping (Bool) -> Void) {
        let sheet = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: ArchiveSaveOptionsView.width, height: 100),
            styleMask: [.titled], backing: .buffered, defer: false)
        var confirmed = false
        let content = NSHostingView(rootView: ArchiveSaveOptionsView(options: options) { [weak sheet] next in
            guard let sheet else { return }
            confirmed = next
            if let parent = sheet.sheetParent {
                parent.endSheet(sheet)
            } else {
                // ordered out, not closed: a closed last window can quit the app
                sheet.orderOut(nil)
                optionsWindow = nil
                done(next)
            }
        })
        // Constraints, not a frame: 7z shows rows zip does not, and the sheet has
        // to follow when the format changes under it.
        content.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            content.topAnchor.constraint(equalTo: container.topAnchor),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        sheet.contentView = container
        sheet.setContentSize(content.fittingSize)
        if let window {
            // the panel waits for the sheet to be gone, not just asked to go
            window.beginSheet(sheet) { _ in
                _ = sheet   // keep the sheet alive until it is dismissed
                done(confirmed)
            }
        } else {
            sheet.title = String(localized: .commonNewArchive)
            sheet.center()
            optionsWindow = sheet
            sheet.makeKeyAndOrderFront(nil)
        }
    }
}
