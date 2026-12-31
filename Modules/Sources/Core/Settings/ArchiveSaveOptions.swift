//
//  ArchiveSaveOptions.swift
//  Modules
//
//  What the save panel asks for when an archive is written — format,
//  compression, password, volumes, the codec settings — and what it remembers
//  between saves.
//

import Combine
import Foundation
import Swift7zip

extension CompressionOptions.Format {
    /// The format of a new archive, until one is picked: what a first save
    /// offers, and what a window calls an archive nobody has saved yet.
    public static let newArchive: CompressionOptions.Format = .zip
}

/// The save panel's options, and their memory.
///
/// Remembered the way 7-Zip does it: per format, so switching zip → 7z → zip
/// brings the zip settings back, and across launches. The password never is —
/// not between formats, not on disk — and neither is the volume size: both are
/// one-off choices that would otherwise follow the user into archives they
/// never meant to lock or split.
///
/// The save panel and Quick Compress each keep their own, in their own keys.
/// Whether Mac-specific data is left out is not among them: that is one switch
/// for every way of compressing, `Keys.excludeMacData`.
@MainActor
public final class ArchiveSaveOptions: ObservableObject {
    /// What the save panel offers. The raw value is the file's extension, and the
    /// key its settings are remembered under.
    public enum Format: String, Sendable, CaseIterable {
        case sevenZ = "7z"
        case zip
        /// A zip laid out for Java, see `JarPackaging`.
        case jar

        /// The format of a new archive, until one is picked.
        public static let newArchive: Format = .zip

        /// The format the writer writes for it.
        public var written: CompressionOptions.Format {
            switch self {
            case .sevenZ: .sevenZ
            case .zip, .jar: .zip
            }
        }
    }
    public typealias Method = CompressionOptions.Method
    public typealias Encryption = CompressionOptions.Encryption

    /// What is wrong with the password, for the panel to say.
    public enum PasswordProblem: Equatable, Sendable {
        /// The two fields differ.
        case mismatch
        /// A zip password can only be plain ASCII.
        case notASCII
        /// Longer than zip's AES takes.
        case tooLong
    }

    /// What the panel notes under the password.
    public enum PasswordNote: Equatable, Sendable {
        /// Something is wrong with the password; the save waits for it.
        case problem(PasswordProblem)
        /// ZipCrypto is easily broken.
        case zipCryptoIsWeak
        /// A zip lists its file names in the clear; 7z can encrypt them too.
        case zipNamesStayReadable
        /// Archive Utility and Windows Explorer open no encrypted 7z, whoever
        /// wrote it: the libarchive they read 7z with has no 7z AES (#463).
        case builtInToolsCannotOpen
    }

    /// Where a set of options is kept, and when.
    public enum Storage: Sendable {
        /// Remembered when a save goes ahead.
        case savePanel
        /// Remembered as it changes: Quick Compress has no Save button to wait for.
        case quickCompress

        var formatKey: String { self == .savePanel ? Keys.saveOptionsFormat : Keys.dropWindowFormat }
        func settingsKey(_ format: Format) -> String {
            self == .savePanel ? Keys.saveOptionsSettings(format.rawValue) : Keys.dropWindowSettings(format.rawValue)
        }
        /// Quick Compress kept one level for every format before this.
        var legacyLevelKey: String? { self == .savePanel ? nil : Keys.dropWindowLevel }
    }

    @Published public var format: Format {
        didSet {
            guard oldValue != format else { return }
            remembered[oldValue] = snapshot()
            apply(remembered[format] ?? Remembered())
            // The split size belongs to the save, like the password, and stays —
            // unless the new format does not offer it.
            if let size = volumeSize, !volumeSizes.contains(size) { volumeSize = nil }
            autosave()
        }
    }
    @Published public var level: UInt32 = 5 { didSet { autosave() } }
    /// `nil` is the format's own choice: Deflate for zip, LZMA2 for 7z.
    @Published public var method: Method? = nil {
        didSet {
            if oldValue != method { dropWhatTheMethodLacks() }
            autosave()
        }
    }
    @Published public var dictionarySize: UInt64? = nil { didSet { autosave() } }
    @Published public var wordSize: UInt32? = nil { didSet { autosave() } }
    /// 7z only. `nil` leaves it to the level, 0 writes no solid blocks, `.max`
    /// one block for everything.
    @Published public var solidBlockSize: UInt64? = nil { didSet { autosave() } }
    @Published public var password = ""
    @Published public var passwordConfirmation = ""
    /// Zip only; 7z always uses AES-256.
    @Published public var encryption: Encryption = .aes256 { didSet { autosave() } }
    /// 7z only; a zip always lists its names.
    @Published public var encryptFileNames = false { didSet { autosave() } }
    /// `nil` writes one file.
    @Published public var volumeSize: UInt64? = nil
    /// Jar only, and only for a new archive: see `JarPackaging`.
    @Published public var addsManifest = true { didSet { autosave() } }
    @Published public var leavesOutEnclosingFolder = true { didSet { autosave() } }

    private let defaults: UserDefaults
    private let storage: Storage
    private var remembered: [Format: Remembered] = [:]
    /// Set while a format's settings are taken over, which changes one property
    /// after the other: storing each step would store half of one format.
    private var applying = false

    public init(defaults: UserDefaults = .standard, storage: Storage = .savePanel) {
        self.defaults = defaults
        self.storage = storage
        let decoder = JSONDecoder()
        let legacyLevel = storage.legacyLevelKey.flatMap { defaults.object(forKey: $0) as? Int }
        for format in Format.allCases {
            if let data = defaults.data(forKey: storage.settingsKey(format)),
               let stored = try? decoder.decode(Remembered.self, from: data) {
                remembered[format] = stored
            } else if let legacyLevel {
                remembered[format] = Remembered(level: UInt32(clamping: legacyLevel))
            }
        }
        let format = defaults.string(forKey: storage.formatKey).flatMap(Format.init(rawValue:)) ?? .newArchive
        self.format = format
        apply(remembered[format] ?? Remembered())
    }

    // MARK: What the current format and method offer

    public var levels: [UInt32] { CompressionOptions.levels }
    /// Java reads Deflate and Store only.
    public var methods: [Method] { format == .jar ? [.deflate] : CompressionOptions.methods(for: format.written) }
    public var dictionarySizes: [UInt64] { CompressionOptions.dictionarySizes(for: format.written, method: method) }
    public var wordSizes: [UInt32] { CompressionOptions.wordSizes(for: format.written, method: method) }
    /// Java opens no encrypted jar.
    public var takesPassword: Bool { format != .jar }
    public var encryptions: [Encryption] { takesPassword ? CompressionOptions.encryptions(for: format.written) : [] }
    public var canEncryptFileNames: Bool { CompressionOptions.canEncryptFileNames(format.written) }
    public var hasSolidBlocks: Bool { CompressionOptions.hasSolidBlocks(format.written) }
    public var solidBlockSizes: [UInt64] { CompressionOptions.solidBlockSizes }
    /// Nor one split into volumes.
    public var volumeSizes: [UInt64] { format == .jar ? [] : CompressionOptions.volumeSizes }

    /// At Store nothing is compressed, so method, dictionary, word size and solid
    /// blocks do nothing.
    public var compresses: Bool { level != 0 }

    // MARK: Checks

    public var passwordProblem: PasswordProblem? {
        // typed for another format, it stays for that one
        guard takesPassword else { return nil }
        if password.isEmpty && passwordConfirmation.isEmpty { return nil }
        if password != passwordConfirmation { return .mismatch }
        guard format == .zip,
              !CompressionOptions.isValidZipPassword(password, encryption: encryption) else { return nil }
        let ascii = password.unicodeScalars.allSatisfy { (0x20...0x7F).contains($0.value) }
        return ascii ? .tooLong : .notASCII
    }

    /// The note under the password, if any. A problem comes first.
    public var passwordNote: PasswordNote? {
        if let passwordProblem { return .problem(passwordProblem) }
        guard !password.isEmpty else { return nil }
        switch format {
        case .zip: return encryption == .zipCrypto ? .zipCryptoIsWeak : .zipNamesStayReadable
        case .sevenZ: return .builtInToolsCannotOpen
        case .jar: return nil
        }
    }

    public var canSave: Bool { passwordProblem == nil }

    /// What the writer is given, or `nil` while the password has a problem: no
    /// archive is locked behind a password nobody confirmed. Settings the format
    /// or level has no use for are left out rather than passed along to be
    /// refused.
    public var compressionOptions: CompressionOptions? {
        guard canSave else { return nil }
        return CompressionOptions(
            format: format.written,
            level: level,
            method: compresses ? method : nil,
            solidMode: compresses && hasSolidBlocks && solidBlockSize == 0 ? false : nil,
            password: takesPassword && !password.isEmpty ? password : nil,
            encryption: format == .zip ? encryption : nil,
            encryptFileNames: canEncryptFileNames && encryptFileNames,
            dictionarySize: compresses ? dictionarySize : nil,
            wordSize: compresses ? wordSize : nil,
            solidBlockSize: compresses && hasSolidBlocks && (solidBlockSize ?? 0) > 0 ? solidBlockSize : nil,
            volumeSize: volumeSizes.isEmpty ? nil : volumeSize,
            // nothing a Mac adds belongs in a jar
            excludeMacData: format == .jar || defaults.bool(forKey: Keys.excludeMacData))
    }

    /// How the archive is laid out when it is saved as jar, `nil` for the others.
    public var jarPackaging: JarPackaging? {
        guard format == .jar else { return nil }
        return JarPackaging(addsManifest: addsManifest, leavesOutEnclosingFolder: leavesOutEnclosingFolder)
    }

    /// What the start page's drop area writes: the format picked there, defaults
    /// for the rest. It shows no other option, so no password or volume size set
    /// for Quick Compress may reach it. Mac-specific data stays out when the
    /// one switch for every way of compressing says so.
    public var startPageOptions: CompressionOptions {
        .init(format: format.written, excludeMacData: defaults.bool(forKey: Keys.excludeMacData))
    }

    // MARK: Memory

    /// Stores the settings for the next save — every format's, and the format
    /// itself. Called when a save goes ahead.
    public func remember() {
        remembered[format] = snapshot()
        let encoder = JSONEncoder()
        for (format, settings) in remembered {
            if let data = try? encoder.encode(settings) {
                defaults.set(data, forKey: storage.settingsKey(format))
            }
        }
        defaults.set(format.rawValue, forKey: storage.formatKey)
    }

    private func autosave() {
        guard storage == .quickCompress, !applying else { return }
        remember()
    }

    /// The settings 7-Zip keeps per format. Methods and ciphers are stored by
    /// name, so one that stops being offered reads back as "not set" instead of
    /// failing the whole record.
    struct Remembered: Codable, Equatable {
        var level: UInt32 = 5
        var method: String?
        var dictionarySize: UInt64?
        var wordSize: UInt32?
        var solidBlockSize: UInt64?
        var encryption: String?
        var encryptFileNames = false
        /// Optional: settings stored by an earlier version have neither.
        var addsManifest: Bool?
        var leavesOutEnclosingFolder: Bool?
    }

    private func snapshot() -> Remembered {
        Remembered(level: level, method: method?.rawValue, dictionarySize: dictionarySize,
                   wordSize: wordSize, solidBlockSize: solidBlockSize,
                   encryption: encryption.rawValue, encryptFileNames: encryptFileNames,
                   addsManifest: addsManifest, leavesOutEnclosingFolder: leavesOutEnclosingFolder)
    }

    /// Takes over `settings`, dropping whatever the current format does not offer.
    private func apply(_ settings: Remembered) {
        applying = true
        defer { applying = false }
        level = levels.contains(settings.level) ? settings.level : 5
        method = settings.method.flatMap(Method.init(rawValue:)).flatMap { methods.contains($0) ? $0 : nil }
        dictionarySize = settings.dictionarySize.flatMap { dictionarySizes.contains($0) ? $0 : nil }
        wordSize = settings.wordSize.flatMap { wordSizes.contains($0) ? $0 : nil }
        solidBlockSize = hasSolidBlocks
            ? settings.solidBlockSize.flatMap { $0 == 0 || solidBlockSizes.contains($0) ? $0 : nil }
            : nil
        encryption = settings.encryption.flatMap(Encryption.init(rawValue:)) ?? .aes256
        encryptFileNames = canEncryptFileNames && settings.encryptFileNames
        addsManifest = settings.addsManifest ?? true
        leavesOutEnclosingFolder = settings.leavesOutEnclosingFolder ?? true
    }

    /// A change of method can leave a dictionary or word size the new one does
    /// not offer.
    private func dropWhatTheMethodLacks() {
        if let size = dictionarySize, !dictionarySizes.contains(size) { dictionarySize = nil }
        if let size = wordSize, !wordSizes.contains(size) { wordSize = nil }
    }
}
