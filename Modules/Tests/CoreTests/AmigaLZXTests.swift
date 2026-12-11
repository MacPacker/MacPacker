//
//  AmigaLZXTests.swift
//  Modules
//
//  .lzx is the Amiga archiver's format. 7-Zip knows LZX only as a codec
//  inside CAB, CHM and WIM, never as an archive, and its failure ("No
//  suitable archive format found") is not one the automatic fallback acts on:
//  with 7-Zip as the default, no .lzx opened at all.
//

import Testing
import Foundation
@testable import Core

extension AllCoreTests {

    @Suite(.enabled(if: testArchivesAvailable))
    @MainActor struct AmigaLZXTests {

        @Test(arguments: [
            ("lzx_test_attrib_cmt.lzx", 16),
            ("lzx_test_calusinski.lzx", 768),
            ("lzx_test_titov.lzx", 768),
            ("lzx_test_unpatched.lzx", 768),
        ])
        func opensWithTheDefaultEngines(file: String, files: Int) async throws {
            let catalog = ArchiveTypeCatalog()
            let store = ArchiveEngineConfigStore(catalog: catalog, defaults: isolatedDefaults())
            store.isAutomatic = true
            let state = ArchiveState(
                catalog: catalog,
                engineSelector: ArchiveEngineSelector(catalog: catalog, configStore: store))
            let folder = try #require(Bundle.module.url(forResource: "lzx", withExtension: nil, subdirectory: "TestArchives"))

            state.open(url: folder.appendingPathComponent(file))
            try await state.openTask?.value

            #expect(state.openError == nil)
            #expect(state.entries.values.filter { $0.type == .file }.count == files)
        }
    }
}
