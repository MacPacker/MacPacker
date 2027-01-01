//
//  IntegrityTests.swift
//  Modules
//
//  Testing an archive (#232): every entry has to decompress and match its
//  checksum, and nothing is written. A test that missed damage would be worse
//  than no test, so every way an archive can be damaged that the fixtures in
//  `damaged/` hold has to come out as damaged, naming what is — and every
//  archive that is whole has to come out as whole.
//

import Foundation
import Testing
import tb
@testable import Core

extension AllCoreTests {
    @Suite(.enabled(if: testArchivesAvailable))
    @MainActor struct IntegrityTests {

        /// `folder/name` in the test bundle.
        private func fixture(_ path: String) -> URL {
            let parts = path.split(separator: "/", maxSplits: 1)
            return Bundle.module.url(forResource: String(parts[0]), withExtension: nil, subdirectory: "TestArchives")!
                .appendingPathComponent(String(parts[1]))
        }

        /// Tests `url` the way the File menu and Finder's "Test Archive" do, and
        /// hands back the job it ended in.
        private func test(
            _ url: URL,
            engines: any ArchiveEngineSelectorProtocol = ArchiveEngineSelector7zip(),
            password: String? = nil
        ) async throws -> ExtractionJob {
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: engines)
            let center = ExtractionProgressCenter()
            state.progressCenter = center
            // Unsandboxed tests can already read the folder, so grant unconditionally.
            state.folderAccessProvider = { _ in true }
            state.passwordProvider = { _ in password }
            await state.test(url).value
            return try #require(center.jobs.first)
        }

        /// Every archive that is whole tests as whole, whatever its format. The
        /// compounds are tested as the compressed file around the tar.
        @Test(arguments: [
            "7z", "arj", "ar", "cab", "cpio", "lzh", "rar", "tar", "xar", "zip", "jar",
            "rpm", "exe", "dmg", "fat", "iso", "qcow2", "squashfs", "vdi", "vhd", "vhdx",
            "vmdk", "wim", "tar.bz2", "tar.gz", "tar.lzma", "tar.xz", "tar.Z", "tgz", "txz",
            "tar.zst", "tzst",
        ])
        func aWholeArchiveTestsWhole(ext: String) async throws {
            let job = try await test(fixture("defaultArchives/defaultArchive.\(ext)"))

            #expect(job.kind == .test)
            #expect(job.state == .done)
            #expect(job.testResult == ArchiveTestResult(damagedEntries: []))
        }

        /// Each format #228 added a library for tests whole on the engine that
        /// opens it — libarchive a tar, a compressed file's own library the
        /// stream around a tarball — as the exported logs name it. An iso is
        /// tested by 7-Zip, which finds an image cut short that libarchive reads
        /// as whole.
        @Test(arguments: [
            ("defaultArchives/defaultArchive.tar", "libarchive"),
            ("defaultArchives/defaultArchive.iso", "7zip"),
            ("defaultArchives/defaultArchive.tar.zst", "zstd"),
            ("defaultArchives/defaultArchive.tzst", "zstd"),
            ("compressed/hello world.txt.zst", "zstd"),
            ("defaultArchives/defaultArchive.tar.br", "brotli"),
            ("defaultArchives/defaultArchive.tbr", "brotli"),
            ("defaultArchives/defaultArchive.tar.lz", "lzlib"),
            ("defaultArchives/defaultArchive.tlz", "lzlib"),
            ("defaultArchives/defaultArchive.tar.lz4", "lz4"),
            ("defaultArchives/defaultArchive.tlz4", "lz4"),
            ("defaultArchives/defaultArchive.tar.lrz", "lrzip"),
            ("defaultArchives/defaultArchive.tlrz", "lrzip"),
            ("compressed/hello world.txt.lrz", "lrzip"),
            ("defaultArchives/defaultArchive.wim", "7zip"),
        ])
        func aNewFormatTestsWholeOnTheEngineThatOpensIt(_ path: String, engine: String) async throws {
            _ = builtLrzip
            let since = Date()
            let file = fixture(path)
            let job = try await test(file, engines: catalogEngines())

            #expect(job.state == .done)
            #expect(job.testResult == ArchiveTestResult(damagedEntries: []))
            let logs = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).ndjson")
            defer { try? FileManager.default.removeItem(at: logs) }
            try tb.exportRecentLogs(since: since, to: logs)
            let messages = try String(contentsOf: logs, encoding: .utf8).split(separator: "\n")
                .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                .compactMap { $0["message"] as? String }
                .filter { $0.hasPrefix("Testing archive") && $0.contains(file.lastPathComponent) }
            #expect(messages.contains { $0.contains("\"engine\":\"\(engine)\"") }, "\(messages)")
        }

        /// A dmg MacPacker writes tests whole.
        @Test func aDmgMacPackerWroteTestsWhole() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let file = dir.appendingPathComponent("a.txt")
            try "a\n".write(to: file, atomically: true, encoding: .utf8)
            let dmg = dir.appendingPathComponent("written.dmg")
            let writer = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            writer.defaults = isolatedDefaults()
            #expect(await writer.compress([file], to: dmg) != nil, "\(writer.saveError ?? "")")

            let job = try await test(dmg, engines: catalogEngines())
            #expect(job.state == .done)
            #expect(job.testResult == ArchiveTestResult(damagedEntries: []))
        }

        /// A copy of a fixture cut short or with a byte changed tests as damaged,
        /// and says how where it can tell: libarchive a tar, Zstandard, Brotli and
        /// lzlib their streams. An iso is cut through its files: cut in half, it
        /// loses only the padding after them, which 7-Zip's command line flags
        /// from the size the image declares, and MacPacker's 7-Zip engine not.
        @Test(arguments: [
            ("defaultArchives/defaultArchive.tar", "cut", ArchiveDamage?.some(.endsEarly)),
            ("defaultArchives/defaultArchive.tar", "header", .other),
            ("defaultArchives/defaultArchive.iso", "files", nil),
            ("defaultArchives/defaultArchive.tar.zst", "cut", .endsEarly),
            ("defaultArchives/defaultArchive.tar.zst", "checksum", .checksum),
            ("compressed/hello world.txt.zst", "checksum", .checksum),
            ("defaultArchives/defaultArchive.tar.br", "cut", .endsEarly),
            ("defaultArchives/defaultArchive.tar.lz", "cut", .endsEarly),
            ("defaultArchives/defaultArchive.tar.lz", "checksum", .checksum),
            ("defaultArchives/defaultArchive.tar.lrz", "cut", nil),
        ] as [(String, String, ArchiveDamage?)])
        func aDamagedCopyTestsDamagedOnTheEngineThatOpensIt(_ path: String, damage: String, as expected: ArchiveDamage?) async throws {
            _ = builtLrzip
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let original = fixture(path)
            var bytes = try Data(contentsOf: original)
            switch damage {
            case "cut": bytes.removeLast(bytes.count / 2)
            // its files lie past the first 64 KiB and end before 120 KiB
            case "files": bytes = bytes.prefix(100 << 10)
            // the first header's checksum field
            case "header": bytes[150] ^= 0x01
            // zstd's and lzip's checksums come last but for lzip's sizes
            default: bytes[bytes.count - (path.hasSuffix(".lz") ? 20 : 1)] ^= 0xFF
            }
            let copy = dir.appendingPathComponent(original.lastPathComponent)
            try bytes.write(to: copy)

            let job = try await test(copy, engines: catalogEngines())
            guard case .failed = job.state else {
                Issue.record("\(path), \(damage): ended \(job.state), not failed")
                return
            }
            #expect(job.testResult?.isIntact == false, "\(String(describing: job.testResult))")
            if let expected { #expect(job.testResult?.archiveDamage == expected, "\(String(describing: job.testResult))") }
        }

        /// A Nextcloud download warns of a headers error, and holds nothing that
        /// is wrong: 7-Zip tests it OK, and a warning is not damage.
        @Test func aWarningIsNotDamage() async throws {
            let job = try await test(fixture("zip/zipstreamer64.zip"))

            #expect(job.state == .done)
            #expect(job.testResult?.isIntact == true)
        }

        /// A file compressed with a method 7-Zip can't decode is neither whole
        /// nor damaged: the test says it can't be checked, and checks the file
        /// beside it as usual.
        @Test func aFileWithAnUnsupportedMethodCantBeChecked() async throws {
            let job = try await test(fixture("zip/unsupportedMethod.zip"))

            #expect(job.testResult == ArchiveTestResult(damagedEntries: [], uncheckedEntries: ["sound.wav"]))
            #expect(job.hasOutcomeToShow)
        }

        /// What is damaged is named, and only that: an archive with one damaged
        /// entry has others that are fine. An archive cut short says so itself,
        /// also where every entry that is left reads, and so does one whose own
        /// checksum no longer matches, of which 7-Zip only warns; each says
        /// which, so that the verdict can say why. In an encrypted archive, what
        /// fails after an entry decrypted and matched is damaged: the password
        /// was right, and asking again can't help.
        @Test(arguments: [
            ("damaged/crc.zip", ["folder/README.md"], nil),
            ("damaged/crc.7z", ["folder/NestedArchive.zip"], nil),
            ("damaged/crc.tar.gz", ["crc.tar"], nil),
            ("damaged/truncated.zip", ["folder/NestedArchive.zip"], .endsEarly),
            ("damaged/noCentralDirectory.zip", [], .endsEarly),
            ("damaged/crc.dmg", [], .checksum),
            ("damaged/tocChecksum.xar", [], .checksum),
            ("damaged/crcEncrypted.7z", ["folder/README.md", "hello world.txt"], nil),
        ] as [(String, [String], ArchiveDamage?)])
        func damageIsFoundAndNamed(arg: (String, [String], ArchiveDamage?)) async throws {
            let job = try await test(fixture(arg.0), password: "password")

            #expect(job.testResult == ArchiveTestResult(damagedEntries: arg.1, archiveDamage: arg.2))
            guard case .failed = job.state else {
                Issue.record("\(arg.0) ended \(job.state), not failed")
                return
            }
            #expect(job.hasOutcomeToShow)
        }

        /// Why an archive is damaged is in the logs a user exports from Settings
        /// to send us.
        @Test func whyAnArchiveIsDamagedIsInTheExportedLogs() async throws {
            let since = Date()
            _ = try await test(fixture("damaged/noCentralDirectory.zip"))

            let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).ndjson")
            defer { try? FileManager.default.removeItem(at: file) }
            try tb.exportRecentLogs(since: since, to: file)
            let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")

            #expect(lines.contains { $0.contains("noCentralDirectory.zip") && $0.contains("endsEarly") })
            #expect(lines.contains { $0.contains("noCentralDirectory.zip") && $0.contains("unexpectedEnd") })
        }

        /// A compound is tested as the compressed file it is, and nothing is
        /// decompressed to disk on the way: opening it would write the tar to a
        /// temp folder first.
        @Test func aCompoundIsTestedWithoutWritingTheTar() async throws {
            let temp = try #require(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first)
                .appendingPathComponent("ta", isDirectory: true)
            let before = (try? FileManager.default.contentsOfDirectory(atPath: temp.path)) ?? []

            let job = try await test(fixture("defaultArchives/defaultArchive.tar.gz"))

            #expect(job.state == .done)
            #expect(((try? FileManager.default.contentsOfDirectory(atPath: temp.path)) ?? []) == before)
        }

        /// Any part of a split set tests the whole set, through its first volume.
        @Test(arguments: ["zip/split_pk.zip", "zip/split_7zz.zip.003"])
        func anyPartOfASplitTestsTheWholeSet(part: String) async throws {
            let job = try await test(fixture(part))

            #expect(job.state == .done)
            #expect(job.testResult?.isIntact == true)
        }

        /// An encrypted archive is decrypted to be tested, with the password it
        /// is asked for; the name of an encrypted header too.
        @Test(arguments: ["password/zip_aes256.zip", "password/7z_aes256.7z", "password/7z_encrypted_header.7z"])
        func anEncryptedArchiveTestsWithItsPassword(path: String) async throws {
            let job = try await test(fixture(path), password: "password")

            #expect(job.state == .done)
            #expect(job.testResult?.isIntact == true)
        }

        /// A wrong password is asked again, not taken for damage: nothing has
        /// decrypted yet to prove it right, the folder stored before the files
        /// without encryption no more than anything else.
        @Test func aWrongPasswordIsAskedAgain() async throws {
            let result = try await Archive7ZipEngine().test(
                fixture("password/7z_aes256.7z"),
                passwordResolver: { $0.attempt == 1 ? "wrong" : "password" },
                onProgress: nil)

            #expect(result.isIntact)
        }

        /// Without the password there is nothing to decode, so there is no
        /// verdict either: a cancelled prompt is a cancelled test.
        @Test func aCancelledPasswordPromptCancelsTheTest() async throws {
            let job = try await test(fixture("password/7z_aes256.7z"), password: nil)

            #expect(job.state == .cancelled)
            #expect(job.testResult == nil)
            #expect(!job.hasOutcomeToShow)
        }

        /// The progress callback stops a test as it stops an extraction.
        @Test func aTestStopsWhenProgressSaysSo() async throws {
            await #expect(throws: CancellationError.self) {
                _ = try await Archive7ZipEngine().test(
                    fixture("defaultArchives/defaultArchive.zip"),
                    passwordResolver: { _ in nil },
                    onProgress: { _, _ in false })
            }
        }

        /// A format no engine can test says so about the format: which engine
        /// reads it is nothing a user picked or needs to know. Only XAD reads
        /// StuffIt, and the catalog declares `test` for 7-Zip alone.
        @Test func aFormatNoEngineCanTestSaysSo() async throws {
            let job = try await test(fixture("stuffit/testfile.stuffit7_dlx.macx1.sit"))

            #expect(job.state == .failed("Testing isn't supported for this format."))
            #expect(job.testResult == nil)
        }

        /// With the engines chosen in Settings, a test runs on the engine chosen
        /// for the format or not at all, and says so: here XAD for zip, which
        /// can't test, nor read a split set, and libarchive, left as the iso's
        /// engine, which can't tell an image cut short from a whole one. Only an
        /// engine MacPacker picked gives way to one that can test, as the iso
        /// does on 7-Zip in `aNewFormatTestsWholeOnTheEngineThatOpensIt`.
        @Test(arguments: [
            ("damaged/crc.zip", "zip", "xad", "ZIP Archive"),
            ("zip/split_pk.zip", "zip", "xad", "ZIP Archive"),
            ("defaultArchives/defaultArchive.iso", "iso", nil, "ISO Disk Image"),
        ])
        func anEngineChosenInSettingsThatCantTestSaysSo(arg: (String, String, String?, String)) async throws {
            let catalog = ArchiveTypeCatalog()
            let store = ArchiveEngineConfigStore(catalog: catalog, defaults: isolatedDefaults())
            store.isAutomatic = false
            if let engine = arg.2.flatMap(ArchiveEngineType.init(configId:)) {
                store.setSelectedEngine(engine, for: arg.1)
            }

            let job = try await test(
                fixture(arg.0),
                engines: ArchiveEngineSelector(catalog: catalog, configStore: store))

            #expect(job.state == .failed("The engine selected for \(arg.3) in Settings can't test it."))
            #expect(job.testResult == nil)
        }

        /// An engine chosen in Settings that can test is the one that does,
        /// though the format's own would too: 7-Zip for a tar, which libarchive
        /// tests otherwise.
        @Test func anEngineChosenInSettingsTests() async throws {
            let catalog = ArchiveTypeCatalog()
            let store = ArchiveEngineConfigStore(catalog: catalog, defaults: isolatedDefaults())
            store.isAutomatic = false
            store.setSelectedEngine(.`7zip`, for: "tar")
            let since = Date()
            let file = fixture("defaultArchives/defaultArchive.tar")

            let job = try await test(file, engines: ArchiveEngineSelector(catalog: catalog, configStore: store))

            #expect(job.testResult == ArchiveTestResult(damagedEntries: []))
            let logs = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).ndjson")
            defer { try? FileManager.default.removeItem(at: logs) }
            try tb.exportRecentLogs(since: since, to: logs)
            let tested = try String(contentsOf: logs, encoding: .utf8).split(separator: "\n")
                .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                .compactMap { $0["message"] as? String }
                .filter { $0.hasPrefix("Testing archive") && $0.contains(file.lastPathComponent) }
            #expect(tested.contains { $0.contains("\"engine\":\"7zip\"") }, "\(tested)")
        }

        /// The toolbar tests the archive the window opened, under that
        /// archive's name, also while the window shows a nested archive.
        @Test func theVerdictNamesTheArchiveTested() async throws {
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            let center = ExtractionProgressCenter()
            state.progressCenter = center
            state.open(url: fixture("defaultArchives/defaultArchive.zip"))
            try await state.openTask?.value
            let folder = try #require(state.root?.children?.compactMap { state.entries[$0] }.first { $0.type == .directory })
            try await state.openAsync(item: folder)
            try await state.openAsync(item: try #require(state.childItems?.first { $0.name == "NestedArchive.zip" }))
            #expect(state.name == "NestedArchive.zip")

            await state.test(try #require(state.url)).value

            #expect(center.jobs.first?.archiveName == "defaultArchive.zip")
        }
    }
}
