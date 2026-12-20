//
//  XADMasterBuildTests.swift
//  Modules
//
//  XADMaster is built from source here, and must read archives as upstream's
//  own build does. Upstream compiles it with `char` unsigned; built with a
//  signed one, every byte comparison between `char` and `uint8_t` fails above
//  0x7F.
//

import Testing
import Foundation
@testable import Core

extension AllCoreTests {

    @Suite(.enabled(if: testArchivesAvailable))
    @MainActor struct XADMasterBuildTests {

        /// An empty entry with a bare name is a folder when the next entry is
        /// inside it. XADMaster compares the two names byte by byte: with a
        /// signed `char`, `Données` stayed an empty file beside a folder of the
        /// same name, while `Docs` passed.
        @Test func anEntryIsTheFolderTheNextOneIsIn() async throws {
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelectorXad())
            let folder = try #require(Bundle.module.url(forResource: "zip", withExtension: nil, subdirectory: "TestArchives"))
            state.open(url: folder.appendingPathComponent("folderEntriesWithoutSlash.zip"))
            try await state.openTask?.value

            #expect(state.openError == nil)
            let top = (state.root?.children ?? []).compactMap { state.entries[$0] }
            #expect(top.map(\.name).sorted() == ["Docs", "Données"])
            for item in top {
                #expect(item.isFolder, "\(item.name) is not a folder")
                let inside = (item.children ?? []).compactMap { state.entries[$0] }.map(\.name)
                #expect(inside.count == 1, "\(item.name) holds \(inside)")
            }
        }
    }
}
