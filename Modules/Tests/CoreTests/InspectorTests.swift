//
//  InspectorTests.swift
//  Modules
//
//  What the inspector of an archive window shows (#478): the selection's
//  info, and its checksums, read at once when small, on Calculate when not.
//  The expected checksums come from `crc32`, `md5 -q` and `shasum` on the
//  files the smoke archives hold.
//

import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Core

extension AllCoreTests {
    @MainActor struct InspectorTests {

        private let smoke = Bundle.module.url(forResource: "SmokeArchives", withExtension: nil)!

        /// `SmokeArchives/content/hello world.txt`
        private static let hello = FileChecksums(values: [
            .crc32: "7d14dddd",
            .md5: "8ddd8be4b179a529afa5f2ffae4b9858",
            .sha1: "a0b65939670bc2c010f4d5d6a0b3e4e4590fb92b",
            .sha256: "03ba204e50d126e4674c005e04d82e84c21366780af1f43bd54a37816b6ab340",
            .sha512: "830445e86a0cfafac4e1531002356f384847a11a7456fb8ccb81ab36e37bff28"
                + "f34fa2c5bfdd347e964c5c5df0fc305de6394368219307b2ceeb0ec84b7c2b31",
        ])

        /// `SmokeArchives/smoke.zip` itself
        private static let smokeZip = FileChecksums(values: [
            .crc32: "5f39ab8c",
            .md5: "fe257a9e318398eff77948fa33654411",
            .sha1: "800f6d27e6d428050899d122efed89d1c406a4b7",
            .sha256: "023e706659ea8e4687dbfe36ed396f94e10f148298f2553df785518786be94c6",
            .sha512: "cca9d5ffe03d3085d3bf40dc0c5c8c7d1dc2bf9aa1e17e645e1ac0c4e27b098e"
                + "69d8ae12f8db053f5d2f481e9cc09a8181031abd97d4adc6cb067212bd78abcd",
        ])

        private func open(_ url: URL) async throws -> ArchiveState {
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.open(url: url)
            try await state.openTask?.value
            return state
        }

        private func entry(_ name: String, in state: ArchiveState) throws -> ArchiveItem {
            try #require(state.entries.values.first { $0.name == name })
        }

        /// The folders unpacked into so far in this launch.
        private func unpackedFolders() -> Set<String> {
            Set((try? FileManager.default.contentsOfDirectory(atPath: CacheCleaner.launchFolder.path)) ?? [])
        }

        // MARK: Info

        @Test("With nothing selected the inspector describes the archive and its file")
        func archiveInfo() async throws {
            let url = smoke.appending(component: "smoke.zip")
            let state = try await open(url)
            let file = try await ArchiveFile.at(url)

            let info = try #require(state.inspectorInfo(file: file))
            #expect(info.name == "smoke.zip")
            #expect(info.location == [smoke.path])
            #expect(info.size == 450)
            #expect(file.size == 595)
            #expect(info.packedSize == 595)
            #expect(info.kind == file.kind)
            #expect(info.modified == file.modified)
            #expect(info.itemCount == 3)
            #expect(info.permissions == nil)
        }

        /// The 7z one: a zip's dates are local time, which moves with the Mac's time zone.
        @Test("A file selected: its kind, where it is, sizes, date and permissions")
        func fileInfo() async throws {
            let state = try await open(smoke.appending(component: "smoke.7z"))
            let readme = try entry("README.md", in: state)
            state.selectedItems = [readme]

            let info = try #require(state.inspectorInfo(file: nil))
            #expect(info.name == "README.md")
            // the system's name for the type, as Finder writes it
            #expect(info.kind?.first?.isUppercase == true)
            #expect(info.location == ["smoke.7z", "folder"])
            #expect(info.size == 437)
            #expect(info.packedSize == Int64(readme.compressedSize))
            #expect(info.modified == Date(timeIntervalSince1970: 1_764_547_200)) // 2025-12-01 00:00 UTC
            #expect(info.permissions.map { $0 & 0o777 } == 0o644)
            #expect(info.itemCount == nil)
        }

        @Test("A folder selected: what it holds, all the way down")
        func folderInfo() async throws {
            let state = try await open(smoke.appending(component: "smoke.zip"))
            state.selectedItems = [try entry("folder", in: state)]

            let info = try #require(state.inspectorInfo(file: nil))
            #expect(info.kind == "Folder")
            #expect(info.location == ["smoke.zip"])
            #expect(info.size == 437)
            #expect(info.itemCount == 1)
        }

        /// Finder says "Application", in the user's language: not "Folder", as
        /// its entry in the archive is one.
        @Test("An app selected: an application, with what it holds")
        func appInfo() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let contents = dir.appending(path: "Probe.app/Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try Data("plist".utf8).write(to: contents.appending(component: "Info.plist"))
            try run("/usr/bin/zip", ["-r", "probe.zip", "Probe.app"], cwd: dir)
            let state = try await open(dir.appending(component: "probe.zip"))
            state.selectedItems = [try entry("Probe.app", in: state)]

            let info = try #require(state.inspectorInfo(file: nil))
            #expect(info.kind?.lowercased() == UTType.applicationBundle.localizedDescription?.lowercased())
            #expect(info.kind?.first?.isUppercase == true)
            #expect(info.itemCount == 2)
        }

        @Test("Several selected: counted, their sizes added up")
        func severalInfo() async throws {
            let state = try await open(smoke.appending(component: "smoke.zip"))
            state.selectedItems = [try entry("folder", in: state), try entry("hello world.txt", in: state)]

            let info = try #require(state.inspectorInfo(file: nil))
            #expect(info.name == nil)
            #expect(info.kind == nil)
            #expect(info.location == ["smoke.zip"])
            #expect(info.size == 450)
            #expect(info.itemCount == 2)
        }

        @Test("The ratio is the packed size's part of the size, unknown for an empty file")
        func ratio() {
            #expect(InspectorInfo(size: 200, packedSize: 50).ratio == 0.25)
            #expect(InspectorInfo(size: 0, packedSize: 0).ratio == nil)
            #expect(InspectorInfo(size: 200).ratio == nil)
        }

        // MARK: Checksums

        @Test("A small file is unpacked and read at once, and what was unpacked is gone again")
        func smallFileReadAtOnce() async throws {
            let state = try await open(smoke.appending(component: "smoke.zip"))
            state.selectedItems = [try entry("hello world.txt", in: state)]
            let before = unpackedFolders()
            let checksums = InspectorChecksums(state: state)

            await checksums.show(InspectorChecksums.subject(in: state))?.value

            #expect(checksums.status == .done(Self.hello))
            #expect(unpackedFolders() == before)
        }

        @Test("The same file again shows what was read before, without reading it again")
        func readOnce() async throws {
            let state = try await open(smoke.appending(component: "smoke.zip"))
            let hello = try entry("hello world.txt", in: state)
            let checksums = InspectorChecksums(state: state)
            await checksums.show(.item(hello))?.value

            let other = checksums.show(.item(try entry("README.md", in: state)))
            #expect(checksums.show(.item(hello)) == nil)
            #expect(checksums.status == .done(Self.hello))
            await other?.value
        }

        @Test("A file over the limit waits for Calculate, then is read")
        func bigFileWaits() async throws {
            let state = try await open(smoke.appending(component: "smoke.zip"))
            let checksums = InspectorChecksums(state: state, automaticLimit: 12)

            await checksums.show(.item(try entry("hello world.txt", in: state)))?.value
            #expect(checksums.status == .waiting)

            await checksums.calculate()?.value
            #expect(checksums.status == .done(Self.hello))
        }

        @Test("With nothing selected, the archive's own file is read, past the limit on Calculate")
        func archiveFileRead() async throws {
            let state = try await open(smoke.appending(component: "smoke.zip"))
            let checksums = InspectorChecksums(state: state, automaticLimit: 594)

            let subject = try #require(InspectorChecksums.subject(in: state))
            await checksums.show(subject)?.value
            #expect(checksums.status == .waiting)
            await checksums.calculate()?.value
            #expect(checksums.status == .done(Self.smokeZip))
        }

        @Test("A folder or several entries have none")
        func nothingToRead() async throws {
            let state = try await open(smoke.appending(component: "smoke.zip"))
            let folder = try entry("folder", in: state)
            state.selectedItems = [folder]
            #expect(InspectorChecksums.subject(in: state) == nil)
            state.selectedItems = [folder, try entry("hello world.txt", in: state)]
            #expect(InspectorChecksums.subject(in: state) == nil)

            let checksums = InspectorChecksums(state: state)
            checksums.show(nil)
            #expect(checksums.status == .none)
        }

        @Test("Compare with Clipboard tells which checksum the text is, for the file it was clicked for")
        func compareWithClipboard() async throws {
            let state = try await open(smoke.appending(component: "smoke.zip"))
            let checksums = InspectorChecksums(state: state, automaticLimit: 12)
            let hello = try entry("hello world.txt", in: state)

            await checksums.show(.item(hello))?.value
            checksums.compare(with: try #require(Self.hello.values[.md5]))
            #expect(checksums.verdict == nil, "nothing to compare with before Calculate")

            await checksums.calculate()?.value
            checksums.compare(with: "SHA256 (hello world.txt) = " + (try #require(Self.hello.values[.sha256])))
            #expect(checksums.verdict == .matches(.sha256))
            checksums.compare(with: try #require(Self.smokeZip.values[.md5]))
            #expect(checksums.verdict == .noMatch)
            checksums.compare(with: "hello")
            #expect(checksums.verdict == .nothingToCompare)

            await checksums.show(.item(try entry("README.md", in: state)))?.value
            #expect(checksums.verdict == nil, "another file is compared anew")
            checksums.show(.item(hello))
            #expect(checksums.verdict == nil)
        }

        @Test("Compare with Clipboard holds a list's line for the file that shows, not another file's")
        func compareWithListLines() async throws {
            let state = try await open(smoke.appending(component: "smoke.zip"))
            let checksums = InspectorChecksums(state: state)
            let wrong = String(repeating: "0", count: 64)

            await checksums.show(.item(try entry("hello world.txt", in: state)))?.value
            checksums.compare(with: "\(wrong)  hello world.txt\n\(try #require(Self.hello.values[.sha256]))  README.md")
            #expect(checksums.verdict == .noMatch)

            await checksums.show(try #require(InspectorChecksums.subject(in: state)))?.value
            checksums.compare(with: "\(wrong)  smoke.zip\n\(try #require(Self.smokeZip.values[.sha256]))  other.zip")
            #expect(checksums.verdict == .noMatch)
        }

        @Test("Stopped while unpacking: nothing shows, and what was unpacked is gone")
        func stopped() async throws {
            let state = try await open(smoke.appending(component: "smoke.zip"))
            let before = unpackedFolders()
            let checksums = InspectorChecksums(state: state)

            let work = checksums.show(.item(try entry("hello world.txt", in: state)))
            checksums.stop()
            await work?.value

            #expect(checksums.status == .none)
            #expect(unpackedFolders() == before)
        }

        @Test("An encrypted file isn't read unasked; Calculate asks for its password", .enabled(if: testArchivesAvailable))
        func encryptedFile() async throws {
            let url = try #require(Bundle.module.url(
                forResource: "zip_aes256", withExtension: "zip", subdirectory: "TestArchives/password"))
            let state = try await open(url)
            let asked = Asked()
            state.passwordProvider = { _ in await asked.answer() }
            let checksums = InspectorChecksums(state: state)

            await checksums.show(.item(try entry("hello world.txt", in: state)))?.value
            #expect(checksums.status == .waiting)
            #expect(await asked.count == 0)

            await checksums.calculate()?.value
            #expect(checksums.status == .done(Self.hello))
            #expect(await asked.count == 1)
        }
    }
}

/// Answers each password prompt with the fixtures' password, and counts them.
private actor Asked {
    private(set) var count = 0
    func answer() -> String? {
        count += 1
        return "password"
    }
}
