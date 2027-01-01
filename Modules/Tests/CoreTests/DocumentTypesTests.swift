//
//  DocumentTypesTests.swift
//  Modules
//
//  The file types the app says it opens, in its two Info.plists.
//

import Testing
import Foundation
import UniformTypeIdentifiers
@testable import Core
import Swift7zip

extension AllCoreTests {

    struct DocumentTypesTests {

        private static let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

        /// MacPacker reads no StuffIt X. `com.allume.stuffit-archive` has no
        /// extension of its own: .sit, .sea and .sitx all are one, so claiming
        /// it claimed .sitx too.
        @Test(arguments: ["MacPacker/Info.plist", "MacPacker/Info_Store.plist"])
        func sitxIsNotClaimed(plist: String) throws {
            let data = try Data(contentsOf: Self.repoRoot.appending(path: plist))
            let info = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            let sitx = try #require(UTType(filenameExtension: "sitx"))
            for type in info["CFBundleDocumentTypes"] as? [[String: Any]] ?? [] {
                for id in type["LSItemContentTypes"] as? [String] ?? [] {
                    // the ARJ entry's: every file is data
                    guard id != UTType.data.identifier, let claimed = UTType(id) else { continue }
                    #expect(!sitx.conforms(to: claimed), "\(id) (\(type["CFBundleTypeName"] ?? "")) claims .sitx")
                }
            }
        }

        /// sarensw/MacPacker#228. A file of every format MacPacker writes opens
        /// from Finder and shows in Quick Look: the app claims a type the catalog
        /// names for the file's last extension, macOS knows that type, from its
        /// own types or the app's, and Quick Look's extension takes it. Not yet
        /// in Quick Look: a dmg, and a tar.lrz, whose lrzip is a program of the
        /// app's.
        @Test(arguments: ["MacPacker/Info.plist", "MacPacker/Info_Store.plist"])
        func everyFormatWrittenIsATypeTheAppOpens(plist: String) throws {
            let info = try Self.plist(Self.repoRoot.appending(path: plist))
            let system = try Self.plist(URL(fileURLWithPath: "/System/Library/CoreServices/CoreTypes.bundle/Contents/Info.plist"))
            let extensionInfo = try Self.plist(Self.repoRoot.appending(path: "QuickLookExtension/Info.plist"))
            let attributes = (extensionInfo["NSExtension"] as? [String: Any])?["NSExtensionAttributes"] as? [String: Any]
            let quickLook = Set(attributes?["QLSupportedContentTypes"] as? [String] ?? [])
            let claimed = Set((info["CFBundleDocumentTypes"] as? [[String: Any]] ?? []).flatMap { $0["LSItemContentTypes"] as? [String] ?? [] })
            let known = Self.declared(in: system).union(Self.declared(in: info))
            let catalog = ArchiveTypeCatalog()

            for format in CompressionOptions.Format.allCases {
                let last = (format.rawValue as NSString).pathExtension.isEmpty ? format.rawValue : (format.rawValue as NSString).pathExtension
                let type = try #require(catalog.getType(where: { $0.extensions.contains(last) }), "no format for .\(last)")
                let ids = type.uti.filter(claimed.contains)
                #expect(!ids.isEmpty, "\(plist) claims none of \(type.uti), the types of a \(format.rawValue)")
                #expect(ids.contains { known.contains($0) || $0.hasPrefix("public.") || $0.hasPrefix("com.apple.") },
                        "neither macOS nor \(plist) declares \(ids), the types of a \(format.rawValue)")
                if format != .dmg && format != .tarLrz {
                    #expect(type.uti.contains(where: quickLook.contains), "Quick Look takes none of \(type.uti), the types of a \(format.rawValue)")
                }
            }
        }

        /// sarensw/MacPacker#228. Keka names a snappy tar `.tsz` or `.tsnz`: the
        /// app declares Keka's type for both, claims it, the catalog names it for
        /// the snappy tar, and Quick Look's extension takes it.
        @Test(arguments: ["MacPacker/Info.plist", "MacPacker/Info_Store.plist"])
        func kekasShortNamesForASnappyTarAreATypeTheAppOpens(plist: String) throws {
            let info = try Self.plist(Self.repoRoot.appending(path: plist))
            let extensionInfo = try Self.plist(Self.repoRoot.appending(path: "QuickLookExtension/Info.plist"))
            let attributes = (extensionInfo["NSExtension"] as? [String: Any])?["NSExtensionAttributes"] as? [String: Any]
            let quickLook = Set(attributes?["QLSupportedContentTypes"] as? [String] ?? [])
            let claimed = Set((info["CFBundleDocumentTypes"] as? [[String: Any]] ?? []).flatMap { $0["LSItemContentTypes"] as? [String] ?? [] })
            let declarations = ["UTExportedTypeDeclarations", "UTImportedTypeDeclarations"].flatMap { info[$0] as? [[String: Any]] ?? [] }
            let snappyTar = "com.google.snappy-tar-archive"
            for ext in ["tsz", "tsnz"] {
                let ids = declarations.filter {
                    (($0["UTTypeTagSpecification"] as? [String: Any])?["public.filename-extension"] as? [String] ?? []).contains(ext)
                }.compactMap { $0["UTTypeIdentifier"] as? String }
                #expect(ids == [snappyTar], "\(plist) declares \(ids) for .\(ext)")
                #expect(ArchiveTypeCatalog().allCompositions().first { $0.extensions.contains(ext) }?.uti == [snappyTar], "the catalog's type for .\(ext)")
            }
            #expect(claimed.contains(snappyTar), "\(plist) claims no \(snappyTar)")
            #expect(quickLook.contains(snappyTar), "Quick Look takes no \(snappyTar)")
        }

        private static func plist(_ url: URL) throws -> [String: Any] {
            try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        }

        private static func declared(in info: [String: Any]) -> Set<String> {
            Set(["UTExportedTypeDeclarations", "UTImportedTypeDeclarations"].flatMap {
                (info[$0] as? [[String: Any]] ?? []).compactMap { $0["UTTypeIdentifier"] as? String }
            })
        }
    }
}
