//
//  Lz4EngineTests.swift
//  Modules
//
//  The LZ4 engine: LZ4's own library, picked in Settings ▸ Formats for LZ4
//  files beside SWCompression, which stays their default. It reads what
//  SWCompression reads, and tests what SWCompression can't.
//

import Foundation
import Testing
@testable import Core

/// A window on `archive`, its LZ4 read by `engine`, as picked in Settings.
@MainActor
private func window(on archive: URL, engine: ArchiveEngineType) async throws -> ArchiveState {
    let catalog = ArchiveTypeCatalog()
    let store = ArchiveEngineConfigStore(catalog: catalog, defaults: isolatedDefaults("lz4-\(engine.configId)-\(UUID())"))
    store.isAutomatic = false
    store.setSelectedEngine(engine, for: "lz4")
    let state = ArchiveState(catalog: catalog, engineSelector: ArchiveEngineSelector(catalog: catalog, configStore: store))
    state.defaults = isolatedDefaults()
    state.folderAccessProvider = { _ in true }
    state.open(url: archive)
    try await state.openTask?.value
    #expect(state.error == nil, "\(archive.lastPathComponent): \(state.error ?? "")")
    return state
}

/// What `engine` decodes `file` to: the one file an LZ4 file holds.
private func decoded(_ file: URL, by engine: ArchiveEngineType, in dir: URL) async throws -> Data {
    let reader = engine.makeEngine()
    let items = try await reader.loadArchive(url: file, passwordResolver: { _ in nil }).items.values
    let folder = dir.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let result = try await reader.extract(items: Array(items), from: file, to: folder, passwordResolver: { _ in nil })
    return try Data(contentsOf: try #require(result.urlsByItemID.values.first))
}

extension AllCoreTests {
    @MainActor struct Lz4EngineTests {
        private let smoke = Bundle.module.url(forResource: "SmokeArchives", withExtension: nil)!
            .appendingPathComponent("smoke.tar.lz4")

        /// Settings offer the LZ4 engine for LZ4 files; SWCompression stays the
        /// default. Picked, it is what a window gets for an .lz4, and for the
        /// stream around a .tar.lz4.
        @Test func lz4FilesOfferTheLz4Engine() {
            let catalog = ArchiveTypeCatalog()
            let store = ArchiveEngineConfigStore(catalog: catalog, defaults: isolatedDefaults())
            #expect(store.engineOptions(for: "lz4").map(\.id) == ["swc", "lz4"])
            #expect(catalog.defaultEngine(for: "lz4") == .swc)
            store.isAutomatic = false
            store.setSelectedEngine(.lz4, for: "lz4")
            #expect(ArchiveEngineSelector(catalog: catalog, configStore: store).engineType(for: "lz4") == .lz4)
        }

        /// Picked, the LZ4 engine opens an .lz4 to the one file inside, and
        /// decodes it to the bytes SWCompression does. A tar.lz4 named plain
        /// .lz4 is one file to MacPacker.
        @Test func thePickedLz4EngineReadsAnLz4File() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let file = dir.appendingPathComponent("smoke.lz4")
            try FileManager.default.copyItem(at: smoke, to: file)
            let ours = try await window(on: file, engine: .lz4)
            #expect(ours.activeEngine == .lz4)
            #expect(ours.childItems?.map(\.name) == ["smoke"])
            let theirs = try await window(on: file, engine: .swc)
            #expect(theirs.activeEngine == .swc)

            let bytes = try await decoded(file, by: .lz4, in: dir)
            #expect(bytes.count > 0)
            #expect(try await bytes == decoded(file, by: .swc, in: dir))
        }

        /// With the LZ4 engine picked, a tar.lz4 opens to what its tar holds.
        @Test func aTarLz4OpensWithThePickedLz4Engine() async throws {
            let state = try await window(on: smoke, engine: .lz4)
            #expect(state.childItems?.map(\.name).sorted() == ["folder", "hello world.txt"])
        }

        /// The lz4 command line's tarballs, `.tar.lz4` and `.tlz4`: with the
        /// LZ4 engine picked they open to what they open to with SWCompression,
        /// their LZ4 decodes to the same bytes, and they test whole.
        @Test(.enabled(if: testArchivesAvailable), arguments: ["defaultArchive.tar.lz4", "defaultArchive.tlz4"])
        func theLz4EngineReadsTheFixtures(_ name: String) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let archive = Bundle.module.url(forResource: "defaultArchives", withExtension: nil, subdirectory: "TestArchives")!
                .appendingPathComponent(name)
            let ours = try await window(on: archive, engine: .lz4)
            let theirs = try await window(on: archive, engine: .swc)
            #expect(ours.entries.count > 1)
            #expect(ours.entries.values.compactMap(\.virtualPath).sorted()
                    == theirs.entries.values.compactMap(\.virtualPath).sorted())

            #expect(try await decoded(archive, by: .lz4, in: dir) == decoded(archive, by: .swc, in: dir))

            let result = try await ArchiveEngineType.lz4.makeEngine().test(archive, passwordResolver: { _ in nil }, onProgress: nil)
            #expect(result.damagedEntries.isEmpty && result.archiveDamage == nil, "\(result)")
        }

        /// A damaged LZ4 file says how: the checksum of its content, which the
        /// lz4 command line writes last, no longer matches, or the end is cut
        /// off. A byte changed inside is damage either way.
        @Test(arguments: [("checksum", ArchiveDamage.checksum), ("cut", .endsEarly), ("changed", nil)])
        func aDamagedLz4FileSaysSo(_ damage: String, as expected: ArchiveDamage?) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            var bytes = try Data(contentsOf: smoke)
            switch damage {
            case "checksum": bytes[bytes.count - 1] ^= 0xFF
            case "cut": bytes.removeLast(bytes.count / 3)
            default: bytes[bytes.count / 2] ^= 0xFF
            }
            let archive = dir.appendingPathComponent("smoke.tar.lz4")
            try bytes.write(to: archive)

            let result = try await ArchiveEngineType.lz4.makeEngine().test(archive, passwordResolver: { _ in nil }, onProgress: nil)
            #expect(result.damagedEntries == ["smoke.tar"])
            if let expected { #expect(result.archiveDamage == expected) }
        }
    }
}
