//
//  JarPackagingTests.swift
//  Modules
//
//  A new archive saved as jar (#511): what lies at its root, its manifest, and
//  what the file on disk looks like to a tool that is not ours.
//

import Testing
import Foundation
import Swift7zip
@testable import Core

private let minimalManifest = Data("Manifest-Version: 1.0\r\n\r\n".utf8)

private func file(_ path: String) -> ArchiveUpdateItem {
    .addData(archivePath: path, data: Data(path.utf8))
}

private func folder(_ path: String) -> ArchiveUpdateItem {
    .addDirectory(archivePath: path)
}

private func paths(_ items: [ArchiveUpdateItem]) -> [String] {
    items.map { $0.addedPath ?? "?" }
}

private func data(at path: String, in items: [ArchiveUpdateItem]) -> Data? {
    for case .addData(path, let data, _, _) in items { return data }
    return nil
}

extension AllCoreTests {

    // MARK: - Layout and manifest

    struct JarPackagingTests {
        private let both = JarPackaging(addsManifest: true, leavesOutEnclosingFolder: true)

        @Test func aMissingManifestIsAddedInFront() {
            let items = both.apply(to: [folder("com"), file("com/Foo.class"), file("logo.png")])
            #expect(paths(items) == ["META-INF", "META-INF/MANIFEST.MF", "com", "com/Foo.class", "logo.png"])
            #expect(data(at: "META-INF/MANIFEST.MF", in: items) == minimalManifest)
        }

        /// Java finds the manifest whatever its case, so one in lower case is
        /// not joined by a second one.
        @Test(arguments: [("META-INF", "MANIFEST.MF"), ("meta-inf", "manifest.mf")])
        func anExistingManifestIsKeptAndMovedInFront(directory: String, name: String) {
            let manifest = "\(directory)/\(name)"
            let items = both.apply(to: [
                file("a.txt"), folder(directory), file("\(directory)/LICENSE"), file(manifest), file("z.txt"),
            ])
            #expect(paths(items) == [directory, manifest, "a.txt", "\(directory)/LICENSE", "z.txt"])
            #expect(data(at: manifest, in: items) == Data(manifest.utf8))
        }

        @Test func aManifestJoinsTheFolderAlreadyThere() {
            let items = both.apply(to: [file("a.txt"), folder("META-INF"), file("META-INF/LICENSE")])
            #expect(paths(items) == ["META-INF", "META-INF/MANIFEST.MF", "a.txt", "META-INF/LICENSE"])
        }

        @Test func aFileCalledMetaInfIsLeftAlone() {
            #expect(paths(both.apply(to: [file("a.txt"), file("META-INF")])) == ["a.txt", "META-INF"])
        }

        @Test func aLoneFolderIsLeftOut() {
            let items = both.apply(to: [
                folder("classes"), folder("classes/com"), file("classes/com/Foo.class"),
                folder("classes/META-INF"), file("classes/META-INF/MANIFEST.MF"),
            ])
            #expect(paths(items) == ["META-INF", "META-INF/MANIFEST.MF", "com", "com/Foo.class"])
            #expect(data(at: "META-INF/MANIFEST.MF", in: items) == Data("classes/META-INF/MANIFEST.MF".utf8))
        }

        /// Without them the classes would no longer be found under their names.
        @Test(arguments: ["com", "org", "io", "de"])
        func theFirstPartOfAPackageStays(name: String) {
            let items = both.apply(to: [folder(name), file("\(name)/Foo.class")])
            #expect(paths(items) == ["META-INF", "META-INF/MANIFEST.MF", name, "\(name)/Foo.class"])
        }

        @Test func aLoneMetaInfStays() {
            let items = both.apply(to: [folder("META-INF"), file("META-INF/MANIFEST.MF")])
            #expect(paths(items) == ["META-INF", "META-INF/MANIFEST.MF"])
        }

        @Test func twoTopLevelItemsStay() {
            let items = both.apply(to: [folder("classes"), file("classes/Foo.class"), file("a.txt")])
            #expect(paths(items) == ["META-INF", "META-INF/MANIFEST.MF", "classes", "classes/Foo.class", "a.txt"])
        }

        @Test func anEmptyFolderStays() {
            #expect(paths(both.apply(to: [folder("classes")])) == ["META-INF", "META-INF/MANIFEST.MF", "classes"])
        }

        @Test func macDataBesideTheFolderDoesNotMatter() {
            let items = both.apply(to: [file(".DS_Store"), folder("classes"), file("classes/Foo.class")])
            #expect(paths(items) == ["META-INF", "META-INF/MANIFEST.MF", "Foo.class"])
        }

        @Test func withBothOffOnlyTheOrderChanges() {
            let off = JarPackaging(addsManifest: false, leavesOutEnclosingFolder: false)
            #expect(paths(off.apply(to: [folder("classes"), file("classes/Foo.class")])) == ["classes", "classes/Foo.class"])
            #expect(paths(off.apply(to: [file("a.txt"), folder("META-INF"), file("META-INF/MANIFEST.MF")]))
                    == ["META-INF", "META-INF/MANIFEST.MF", "a.txt"])
        }
    }

    // MARK: - Written to disk

    @MainActor struct JarSaveTests {

        private func makeState() -> ArchiveState {
            ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
        }

        private func jarOptions() -> ArchiveSaveOptions {
            let options = ArchiveSaveOptions(defaults: isolatedDefaults())
            options.format = .jar
            return options
        }

        /// `classes` with a class, a Finder tag on it and a `.DS_Store`.
        private func makeClasses(in dir: URL, manifest: Data? = nil) throws -> URL {
            let classes = dir.appendingPathComponent("classes")
            let package = classes.appendingPathComponent("com/example")
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            let foo = package.appendingPathComponent("Foo.class")
            try sampleText(bytes: 5_000).write(to: foo)
            _ = try run("/usr/bin/xattr", ["-w", "com.example.note", "x", foo.path])
            try Data("junk".utf8).write(to: classes.appendingPathComponent(".DS_Store"))
            if let manifest {
                let metaInf = classes.appendingPathComponent("META-INF")
                try FileManager.default.createDirectory(at: metaInf, withIntermediateDirectories: true)
                try manifest.write(to: metaInf.appendingPathComponent("MANIFEST.MF"))
            }
            return classes
        }

        @Test func aNewJarHasItsManifestFirstAndTheClassesAtItsRoot() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let options = jarOptions()
            let state = makeState()
            state.create()
            #expect(await state.add(url: try makeClasses(in: dir)).value)

            let jar = dir.appendingPathComponent("x.jar")
            await state.save(to: jar, options: options.compressionOptions, jar: options.jarPackaging)?.value

            #expect(state.saveError == nil, "\(state.saveError ?? "")")
            #expect(try systemZipEntries(jar) == [
                "META-INF/", "META-INF/MANIFEST.MF", "com/", "com/example/", "com/example/Foo.class",
            ])
            #expect(try run("/usr/bin/unzip", ["-p", jar.path, "META-INF/MANIFEST.MF"]) == "Manifest-Version: 1.0\r\n\r\n")
            _ = try run("/usr/bin/unzip", ["-t", jar.path])
        }

        @Test func aNewJarKeepsTheManifestItIsGiven() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let manifest = "Manifest-Version: 1.0\nMain-Class: com.example.Foo\n\n"
            let options = jarOptions()
            let state = makeState()
            state.create()
            #expect(await state.add(url: try makeClasses(in: dir, manifest: Data(manifest.utf8))).value)

            let jar = dir.appendingPathComponent("x.jar")
            await state.save(to: jar, options: options.compressionOptions, jar: options.jarPackaging)?.value

            let entries = try systemZipEntries(jar)
            #expect(entries.prefix(2) == ["META-INF/", "META-INF/MANIFEST.MF"])
            #expect(entries.filter { $0.uppercased().hasSuffix("MANIFEST.MF") }.count == 1)
            #expect(try run("/usr/bin/unzip", ["-p", jar.path, "META-INF/MANIFEST.MF"]) == manifest)
        }

        /// The way of Finder's Compress To….
        @Test func compressingToAJarPacksItTheSameWay() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let options = jarOptions()
            let actions = ArchiveActions(
                services: ArchiveServices(defaults: isolatedDefaults()), progressCenter: ExtractionProgressCenter())
            let jar = dir.appendingPathComponent("x.jar")
            let (outcome, written) = await actions.compressArchive(
                [try makeClasses(in: dir)], to: jar, options: options.compressionOptions, jar: options.jarPackaging)

            #expect(outcome == .done)
            #expect(try systemZipEntries(written) == [
                "META-INF/", "META-INF/MANIFEST.MF", "com/", "com/example/", "com/example/Foo.class",
            ])
        }

        /// A Save As takes the archive as it is laid out.
        @Test func saveAsOfAnArchiveKeepsItsLayout() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("x.zip")
            try SevenZipArchive.writeArchive(
                destination: source, items: [folder("classes"), file("classes/Foo.class")], options: .init(format: .zip))
            let options = jarOptions()
            let state = makeState()
            state.open(url: source)
            try await state.openTask?.value

            let jar = dir.appendingPathComponent("x.jar")
            await state.save(to: jar, options: options.compressionOptions, jar: options.jarPackaging)?.value

            #expect(state.saveError == nil, "\(state.saveError ?? "")")
            #expect(try systemZipEntries(jar) == ["classes/", "classes/Foo.class"])
        }

        /// Without a password the writer would copy the locked entries as they
        /// are, into a jar no Java opens.
        @Test func anEncryptedZipIsNotSavedAsAJar() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("locked.zip")
            try SevenZipArchive.writeArchive(
                destination: source, items: [file("a.txt")], options: .init(format: .zip, password: "secret"))
            let options = jarOptions()
            let state = makeState()
            state.open(url: source)
            try await state.openTask?.value

            let jar = dir.appendingPathComponent("x.jar")
            await state.save(to: jar, options: options.compressionOptions, jar: options.jarPackaging)?.value

            #expect(state.saveError != nil)
            #expect(!FileManager.default.fileExists(atPath: jar.path))
        }
    }
}
