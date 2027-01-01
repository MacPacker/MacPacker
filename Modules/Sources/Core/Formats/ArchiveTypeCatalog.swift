//
//  ArchiveTypeCatalog.swift
//  MacPacker
//
//  Created by Stephan Arenswald on 01.11.25.
//
// References:
// - https://en.wikipedia.org/wiki/List_of_file_signatures
// - https://gist.github.com/rmorey/b8d1b848086bdce026a9f57732a3b858
// - https://www.digipres.org/formats/mime-types/
// - /System/Library/CoreServices/CoreTypes.bundle/Contents/Info.plist

import Swift7zip
import UniformTypeIdentifiers
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "archive")

public final class ArchiveTypeCatalog: ArchiveTypeCatalogProtocol, Sendable {
    private let formatById: [String: ArchiveTypeDto]
    private let engineOptionsByFormat: [String: [EngineDto]]
    private let defaultEngineByFormat: [String: ArchiveEngineType]
    
    private let catalog: CatalogDto?
    
    public init() {
        do {
            let data = try Self.catalogData()
            let catalog = try JSONDecoder().decode(CatalogDto.self, from: data)
            self.catalog = catalog
            
            var formatById: [String: ArchiveTypeDto] = [:]
            var engineOptionsByFormat: [String: [EngineDto]] = [:]
            var defaultEngineByFormat: [String: ArchiveEngineType] = [:]
            
            for format in catalog.formats {
                formatById[format.id] = format

                engineOptionsByFormat[format.id] = format.engines
                
                if let def = format.engines.first(where: { $0.default == true }) {
                    defaultEngineByFormat[format.id] = ArchiveEngineType(configId: def.id)
                } else if let first = format.engines.first {
                    defaultEngineByFormat[format.id] = ArchiveEngineType(configId: first.id)
                }
            }

            self.formatById = formatById
            self.engineOptionsByFormat = engineOptionsByFormat
            self.defaultEngineByFormat = defaultEngineByFormat
        } catch {
            log.error(error)
            self.catalog = nil
            self.formatById = [:]
            self.engineOptionsByFormat = [:]
            self.defaultEngineByFormat = [:]
        }
    }
    
    /// The catalog's JSON. The command-line tool is a single file with the
    /// catalog linked into it (section `__TEXT,__mp_catalog`), so it needs no
    /// resource bundle beside it; everything else reads the bundled resource.
    static func catalogData() throws -> Data {
        if let embedded = EmbeddedSection.data(segment: "__TEXT", section: "__mp_catalog") {
            return embedded
        }
        guard let url = Bundle.module.url(forResource: "Catalog", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    }

    public func getAllTypes() -> [ArchiveTypeDto] {
        guard let catalog else { return [] }
        return catalog.formats
    }
    
    public func getType(for id: String) -> ArchiveTypeDto? {
        guard let catalog else { return nil }
        return catalog.formats.first(where: { $0.id == id })
    }
    
    public func getType(where: (ArchiveTypeDto) -> Bool) -> ArchiveTypeDto? {
        guard let catalog else { return nil }
        return catalog.formats.first(where: `where`)
    }
    
    public func allCompositions() -> [CompositionTypeDto] {
        guard let catalog else { return [] }
        return catalog.compounds
    }

    public func allSplits() -> [SplitTypeDto] {
        guard let catalog else { return [] }
        return catalog.splits
    }
    
    public func allFormatIds() -> [String] {
        return Array(formatById.keys)
    }
    
    public func engineOptions(for formatId: String) -> [EngineDto] {
        return engineOptionsByFormat[formatId] ?? []
    }
    
    public func defaultEngine(for formatId: String) -> ArchiveEngineType? {
        return defaultEngineByFormat[formatId]
    }

    // MARK: - What the writer writes

    // The writer names a format as files of it are called — `zip`, `7z`,
    // `tar.gz` — so the catalog's format for one is the one that lists that name
    // as an extension, and for a tarball the compound that does.

    /// The catalog's format for an archive written as `format`: for a tarball,
    /// the tar inside, as a window shows one.
    public func type(writtenAs format: CompressionOptions.Format) -> ArchiveTypeDto? {
        getType(where: { $0.extensions.contains(format.rawValue) })
            ?? compound(listing: format.rawValue).flatMap { $0.components.first.flatMap(getType(for:)) }
    }

    /// The format a file with the extension `ext` is written in: the writer's
    /// for the catalog's format of that extension — a `jar` is a zip. `nil` when
    /// the catalog has no format for it, or the writer none for that format.
    public func writtenFormat(forExtension ext: String) -> CompressionOptions.Format? {
        guard let type = getType(where: { $0.extensions.contains(ext.lowercased()) }) else { return nil }
        return writtenFormat(of: type)
    }

    /// The format the writer writes `type` in; `nil` when it writes none, as
    /// for a variant: written as the format it varies, it would lose what
    /// makes it the variant, a bootable iso its boot record.
    public func writtenFormat(of type: ArchiveTypeDto) -> CompressionOptions.Format? {
        guard type.variantOf == nil else { return nil }
        return CompressionOptions.Format.allCases.first { type.extensions.contains($0.rawValue) }
    }

    /// The format a file called `name` is written in: the writer's for the
    /// catalog's format of its extension — a `jar` is a zip, a `tgz` a tar.gz.
    /// `nil` when the catalog has no format for it, or the writer none for that
    /// format.
    public func writtenFormat(forName name: String) -> CompressionOptions.Format? {
        let lowered = name.lowercased()
        let formats = CompressionOptions.Format.allCases
        if let compound = allCompositions().first(where: { $0.extensions.contains { lowered.hasSuffix("." + $0) } }) {
            return formats.first { compound.extensions.contains($0.rawValue) }
        }
        let ext = (lowered as NSString).pathExtension
        guard let type = getType(where: { $0.extensions.contains(ext) }) else { return nil }
        return formats.first { type.extensions.contains($0.rawValue) }
    }

    /// The format an archive of `type` is written in when it is saved as it
    /// is — inside `composition`, a tarball. `nil` for one nothing writes.
    public func writtenFormat(of type: ArchiveTypeDto, in composition: CompositionTypeDto?) -> CompressionOptions.Format? {
        let formats = CompressionOptions.Format.allCases
        if let composition { return formats.first { composition.extensions.contains($0.rawValue) } }
        return formats.first { type.extensions.contains($0.rawValue) }
    }

    private func compound(listing ext: String) -> CompositionTypeDto? {
        allCompositions().first { $0.extensions.contains(ext) }
    }
}
