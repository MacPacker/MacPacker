//
//  AmigaDiskTests.swift
//  Modules
//
//  Amiga floppy images (.adf), also packed (.dms). The fixtures are built by
//  `TestArchives/amiga/make_amiga.py`.
//

import Testing
import Foundation
@testable import Core

private let amigaArchives = Bundle.module.url(
    forResource: "amiga", withExtension: nil, subdirectory: "TestArchives")

extension AllCoreTests {

    @Suite(.enabled(if: testArchivesAvailable))
    @MainActor struct AmigaDiskTests {

        private func open(_ file: String) async throws -> ArchiveState {
            let catalog = ArchiveTypeCatalog()
            let store = ArchiveEngineConfigStore(catalog: catalog, defaults: isolatedDefaults())
            store.isAutomatic = true
            let state = ArchiveState(
                catalog: catalog,
                engineSelector: ArchiveEngineSelector(catalog: catalog, configStore: store))
            state.open(url: try #require(amigaArchives).appendingPathComponent(file))
            try await state.openTask?.value
            return state
        }

        private func paths(_ state: ArchiveState, _ type: ArchiveItemType) -> [String] {
            state.entries.values.filter { $0.type == type }.compactMap(\.virtualPath).sorted()
        }

        /// XADMaster listed files twice and left out folders. Names are Latin-1.
        @Test func aDiskListsItsFilesAndFolders() async throws {
            let state = try await open("amiga.adf")

            #expect(state.openError == nil)
            #expect(state.type?.id == "adf")
            #expect(paths(state, .file) == ["Docs/Übung.txt", "Readme.txt", "empty.txt"])
            #expect(paths(state, .directory) == ["Docs"])
        }

        /// 12:34 on the disk is 12:34 here.
        @Test func aDiskHoldsLocalTime() async throws {
            let state = try await open("amiga.adf")
            let readme = try #require(state.entries.values.first { $0.name == "Readme.txt" })
            let date = try #require(readme.modificationDate)

            let parts = Calendar(identifier: .gregorian)
                .dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            #expect(parts == DateComponents(year: 1992, month: 1, day: 15, hour: 12, minute: 34, second: 56))
        }

        @Test func aDiskExtracts() async throws {
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: destination) }

            let extractor = ArchiveExtractor(archiveEngineSelector: ArchiveEngineSelectorXad(), passwordResolver: { _ in nil })
            try await extractor.extractAll(
                try #require(amigaArchives).appendingPathComponent("amiga.adf"), archiveTypeId: "adf", to: destination)

            for (file, text) in [("Readme.txt", "Hello Amiga\n"), ("Docs/Übung.txt", "Hello Amiga\n"), ("empty.txt", "")] {
                #expect(try String(contentsOf: destination.appendingPathComponent(file), encoding: .utf8) == text, "\(file)")
            }
        }

        /// The packed size is unknown, and must not show as `Int.max`.
        @Test func aDmsHoldsADiskThatOpens() async throws {
            let state = try await open("amiga.dms")

            #expect(state.type?.id == "dms")
            let disk = try #require(state.entries.values.first { $0.type == .file })
            #expect(disk.name == "amiga.adf")
            #expect(disk.uncompressedSize == 901_120)
            #expect(disk.compressedSize == -1)

            try await state.openAsync(item: disk)
            #expect((state.childItems ?? []).map(\.name).sorted() == ["Docs", "Readme.txt", "empty.txt"])
        }

        /// The disks of one DMS all had the same name.
        @Test func theDisksOfADmsHaveNamesOfTheirOwn() async throws {
            let state = try await open("twoDisks.dms")
            #expect(paths(state, .file) == ["twoDisks.1.adf", "twoDisks.adf"])
        }

        /// The message must not suggest 7-Zip, which can't read it either.
        @Test func aDiskWithoutAFileSystemSaysSo() async throws {
            let state = try await open("noFileSystem.adf")
            let message = try #require(state.openError)
            #expect("\(message)".contains("no readable file system"))
        }

        @Test func aDmsIsRecognizedByItsContent() throws {
            let detector = ArchiveTypeDetector(catalog: ArchiveTypeCatalog())
            let url = try #require(amigaArchives).appendingPathComponent("amiga.dms")
            #expect(detector.detectByMagicNumber(for: url)?.type.id == "dms")
        }
    }
}
