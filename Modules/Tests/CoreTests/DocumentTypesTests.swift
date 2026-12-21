//
//  DocumentTypesTests.swift
//  Modules
//
//  The file types the app says it opens, in its two Info.plists.
//

import Testing
import Foundation
import UniformTypeIdentifiers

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
    }
}
