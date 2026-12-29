//
//  ArchiveEngineSelector.swift
//  Modules
//
//  Created by Stephan Arenswald on 25.11.25.
//

import Foundation
import Swift7zip
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "engine")

public enum ArchiveEngineType: String, CaseIterable, Identifiable, Sendable, Codable {
    case xad = "XAD (The Unarchiver)"
    case `7zip` = "7-Zip"
    case swc = "SWCompression"
    case brotli = "Brotli"
    case zstd = "Zstandard"
    case lzlib = "lzlib"
    case libarchive = "libarchive"
    case lrzip = "lrzip"
    case lz4 = "LZ4"
    case snappy = "Snappy"
    
    public var id: Self { self }
}

extension ArchiveEngineType {
    public init?(configId: String) {
        switch configId.lowercased() {
        case "xad":  self = .xad
        case "7zip": self = .`7zip`
        case "swc":  self = .swc
        case "brotli": self = .brotli
        case "zstd": self = .zstd
        case "lzlib": self = .lzlib
        case "libarchive": self = .libarchive
        case "lrzip": self = .lrzip
        case "lz4": self = .lz4
        case "snappy": self = .snappy
        default:     return nil
        }
    }

    /// The catalog `EngineDto.id` for this engine.
    public var configId: String {
        switch self {
        case .xad:  "xad"
        case .`7zip`: "7zip"
        case .swc:  "swc"
        case .brotli: "brotli"
        case .zstd: "zstd"
        case .lzlib: "lzlib"
        case .libarchive: "libarchive"
        case .lrzip: "lrzip"
        case .lz4: "lz4"
        case .snappy: "snappy"
        }
    }

    /// Version of the underlying library, for display in the engine info popover.
    ///
    /// Every value is kept honest by `EngineVersionTests`.
    public var libraryVersion: String {
        switch self {
        case .`7zip`:
            // Compiled in from the vendored 7-Zip sources.
            SevenZipArchive.libraryVersion
        case .xad:
            // CFBundleVersion of the XADMaster submodule's Info.plist, which is
            // compiled in now rather than embedded as a framework.
            // EngineVersionTests fails if this drifts from the submodule.
            "3.10 (libxad 13.0, modified)"
        case .swc:
            // ponytail: hardcoded. SWCompression exposes no version at runtime --
            // its _SWC_VERSION is internal and lives in the `swcomp` executable
            // target, which the library target excludes. EngineVersionTests fails
            // if this drifts from the pin in the workspace Package.resolved; bump
            // it there and here together.
            "4.9.1"
        case .brotli:
            BrotliCodec.version
        case .zstd:
            ZstdCodec.version
        case .lzlib:
            LzipCodec.version
        case .libarchive:
            Libarchive.version
        case .lrzip:
            // the vendored lrzip's, which its helper program is built from
            LrzipCodec.version
        case .lz4:
            Lz4Codec.version
        case .snappy:
            // the one snappy's build writes down: it has no function for it
            SnappyCodec.version
        }
    }
}

extension ArchiveEngineType {
    /// A new instance of this engine.
    public func makeEngine() -> ArchiveEngine {
        switch self {
        case .xad:      ArchiveXadEngine()
        case .swc:      ArchiveSwcEngine()
        case .`7zip`:   Archive7ZipEngine()
        case .brotli:   ArchiveStreamEngine<BrotliCodec>()
        case .zstd:     ArchiveStreamEngine<ZstdCodec>()
        case .lzlib:    ArchiveStreamEngine<LzipCodec>()
        case .libarchive: ArchiveLibarchiveEngine()
        case .lrzip:    ArchiveStreamEngine<LrzipCodec>()
        case .lz4:      ArchiveStreamEngine<Lz4Codec>()
        case .snappy:   ArchiveStreamEngine<SnappyCodec>()
        }
    }
}

public protocol ArchiveEngineSelectorProtocol: Sendable {
    func engine(for id: String) -> ArchiveEngine?
    func engine(for type: ArchiveEngineType) -> ArchiveEngine
    func engineType(for id: String) -> ArchiveEngineType?

    /// Whether the loader may try another engine when the selected one cannot
    /// read an archive at all.
    ///
    /// Only true in automatic mode. When the user has picked engines themselves,
    /// the pick is an instruction: the selected engine is the engine that runs,
    /// and whatever it cannot do is reported rather than routed around.
    var allowsEngineFallback: Bool { get }
}

public extension ArchiveEngineSelectorProtocol {
    /// Defaults to off, so a selector that pins one engine — every test double
    /// does — stays strict without having to say so.
    var allowsEngineFallback: Bool { false }
}

public struct ArchiveEngineSelector: ArchiveEngineSelectorProtocol {
    private let archiveEngineConfigStore: ArchiveEngineConfigStore
    
    public init(catalog: ArchiveTypeCatalog, configStore: ArchiveEngineConfigStore) {
        archiveEngineConfigStore = configStore
    }

    /// Only when MacPacker is choosing the engine. If the user picked it, the
    /// pick stands and its limits are reported instead of worked around.
    public var allowsEngineFallback: Bool {
        archiveEngineConfigStore.isAutomatic
    }

    public func engine(for id: String) -> ArchiveEngine? {
        if let engineId = archiveEngineConfigStore.selectedEngine(for: id) {
            log.debug("Using engine: \(engineId)")
            return engineId.makeEngine()
        }
        
        return nil
    }
    
    public func engine(for type: ArchiveEngineType) -> ArchiveEngine {
        type.makeEngine()
    }
    
    public func engineType(for id: String) -> ArchiveEngineType? {
        if let engineId = archiveEngineConfigStore.selectedEngine(for: id) {
            log.debug("Using engine: \(engineId)")
            return engineId
        }
        
        return nil
    }
}
