//
//  TranslocationTests.swift
//  Modules
//

import Foundation
import Testing
@testable import Core
@testable import Translocation

extension AllCoreTests {
    /// macOS runs an app MacPacker extracted from a hidden copy, unless the
    /// flag Finder sets is on it (#477, #500).
    struct TranslocationTests {
        private func inFolder(_ body: (URL) throws -> Void) throws {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            try body(dir)
        }

        private func quarantine(_ url: URL) -> String? {
            var buffer = [UInt8](repeating: 0, count: 1024)
            let length = getxattr(url.path, Translocation.attribute, &buffer, buffer.count, 0, 0)
            return length < 0 ? nil : String(decoding: buffer[..<length], as: UTF8.self)
        }

        private func runInPlace(_ url: URL) -> Bool {
            let descriptor = open(url.path, O_RDONLY)
            defer { close(descriptor) }
            return Translocation.runInPlace(descriptor)
        }

        @Test func onlyTheFlagIsAdded() {
            #expect(Translocation.runningInPlace("0086;6b3253c6;MacPacker;") == "0186;6b3253c6;MacPacker;")
            #expect(Translocation.runningInPlace("0186;0;MacPacker;1-2") == "0186;0;MacPacker;1-2")
            #expect(Translocation.runningInPlace("") == nil)
            #expect(Translocation.runningInPlace("not flags;0") == nil)
        }

        @Test func anAppStaysQuarantined() throws {
            try inFolder { dir in
                let value = "0086;6b3253c6;MacPacker;"
                #expect(setxattr(dir.path, Translocation.attribute, value, value.utf8.count, 0, 0) == 0)
                #expect(runInPlace(dir))
                #expect(quarantine(dir) == "0186;6b3253c6;MacPacker;")
            }
        }

        @Test func nothingElseIsTouched() throws {
            try inFolder { dir in
                #expect(runInPlace(dir))
                #expect(quarantine(dir) == nil, "an app without quarantine was given one")

                let file = dir.appendingPathComponent("a.txt")
                try Data().write(to: file)
                let value = "0086;0;MacPacker;"
                #expect(setxattr(file.path, Translocation.attribute, value, value.utf8.count, 0, 0) == 0)
                #expect(!runInPlace(file))
                #expect(quarantine(file) == value)
            }
        }

        /// Elsewhere, and inside a folder, an app came along with other files:
        /// there macOS goes on running it from a hidden copy, away from them.
        @Test func onlyAnAppPutIntoApplicationsRunsInPlace() throws {
            try inFolder { dir in
                let fm = FileManager.default
                let updater = "Applications/Tool.app/Contents/Frameworks/Sparkle.framework/Updater.app"
                for path in [updater, "Applications/Top.APP", "Applications/Set/Inside.app",
                             "Applications 2/Near.app", "Downloads/Other.app"] {
                    try fm.createDirectory(at: dir.appendingPathComponent(path), withIntermediateDirectories: true)
                }
                try Data().write(to: dir.appendingPathComponent("Applications/file.app"))
                for link in ["Applications/Link.app", "Applications/Tool.app/Link.app"] {
                    try fm.createSymbolicLink(at: dir.appendingPathComponent(link),
                                              withDestinationURL: dir.appendingPathComponent("Downloads/Other.app"))
                }
                let placed = ["Applications/Tool.app", "Applications/Top.APP", "Applications/Set",
                              "Applications/Set/Inside.app", "Applications/file.app", "Applications/Link.app", "Applications 2/Near.app",
                              "Downloads/Other.app"].map { dir.appendingPathComponent($0) }
                let found = ExtractedApps.installed(placed, into: [dir.appendingPathComponent("Applications")])
                let root = dir.resolvingSymlinksInPath().path + "/"
                #expect(found.map { $0.resolvingSymlinksInPath().path }
                    == ["Applications/Tool.app", updater, "Applications/Top.APP"].map { root + $0 })
            }
        }

        /// An archive extracted into the home folder can leave such a link, which
        /// must not make Downloads an Applications folder.
        @Test func aLinkIsNoApplicationsFolder() throws {
            try inFolder { dir in
                let app = dir.appendingPathComponent("Downloads/Tool.app", isDirectory: true)
                try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
                let link = dir.appendingPathComponent("Applications")
                try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app.deletingLastPathComponent())
                #expect(ExtractedApps.installed([app, link.appendingPathComponent("Tool.app")], into: [link]).isEmpty)
            }
        }

        /// In the sandbox too, not the container's.
        @Test func applicationsIsTheMacsAndTheUsers() {
            #expect(ExtractedApps.applicationsFolders.map(\.path) == ["/Applications", NSHomeDirectory() + "/Applications"])
        }

        /// All of an archive, selected entries, and an item dragged out.
        @MainActor @Test func extractingHandsOverTheAppsWhereTheyAre() async throws {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let source = dir.appendingPathComponent("in/Tool.app/Contents", isDirectory: true)
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            try Data("x".utf8).write(to: source.appendingPathComponent("Info.plist"))
            let archive = dir.appendingPathComponent("Tool.zip")
            let zip = Process()
            zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            zip.arguments = ["-c", "-k", dir.appendingPathComponent("in").path, archive.path]
            try zip.run()
            zip.waitUntilExit()

            let handed = Handed()
            let out = dir.appendingPathComponent("out", isDirectory: true)
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            // a second folder: beside the first the app would be "Tool.app 2", no app
            let other = dir.appendingPathComponent("other", isDirectory: true)
            try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
            let extractor = ArchiveExtractor(
                archiveEngineSelector: ArchiveEngineSelector7zip(),
                passwordResolver: { _ in nil },
                runInPlace: { handed.add($0) },
                applicationsFolders: [out, other]
            )
            let placed = try await extractor.extractAll(archive, archiveTypeId: "zip", to: out)
            #expect(handed.all.map(\.path) == placed.map(\.path))
            #expect(handed.all.map(\.lastPathComponent) == ["Tool.app"])

            // the selected app, then the same as a file promise
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: ArchiveEngineSelector7zip())
            state.open(url: archive)
            try await state.openTask?.value
            let app = try #require(state.entries.values.first { $0.name == "Tool.app" })
            let batches = try ArchiveBatchResolver().resolveBatches(
                for: [app], in: state.entries, using: ArchiveEngineSelector7zip())
            let selected = try await extractor.extract(batches: batches, to: other)
            #expect(selected.placed.count == 1)
            #expect(handed.all.dropFirst().map(\.path) == selected.placed.map(\.path))
            let promised = out.appendingPathComponent("Promised.app")
            _ = try await extractor.extract(batch: try #require(batches.first), as: promised)
            #expect(handed.all.last?.path == promised.path)
            #expect(handed.all.count == 3)

            // and into no Applications folder
            let elsewhere = dir.appendingPathComponent("elsewhere", isDirectory: true)
            try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
            try await extractor.extractAll(archive, archiveTypeId: "zip", to: elsewhere)
            #expect(handed.all.count == 3)

            // The folder smart extraction makes for an app and the files beside
            // it: made here for all of an archive, by the caller for all of its
            // entries selected. Named after `Tool.app.zip` it looks like an app.
            for name in ["Set", "Wrapped.app"] {
                try await extractor.extractAll(archive, archiveTypeId: "zip", to: out, containerName: name)
                let made = out.appendingPathComponent("Selected " + name, isDirectory: true)
                try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
                _ = try await extractor.extract(batches: batches, to: made)
            }
            #expect(handed.all.count == 3, "an app beside other files was handed over")
        }

        private final class Handed: @unchecked Sendable {
            private let lock = NSLock()
            private var urls: [URL] = []
            var all: [URL] { lock.withLock { urls } }
            func add(_ new: [URL]) { lock.withLock { urls += new } }
        }
    }
}
