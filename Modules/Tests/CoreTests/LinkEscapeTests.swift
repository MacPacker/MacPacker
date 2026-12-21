//
//  LinkEscapeTests.swift
//  Modules
//
//  Created by Stephan Arenswald on 11.12.26.
//

import Foundation
import Testing
@testable import Core

// MARK: - Nothing is written through a link the archive made

extension AllCoreTests {
    /// An archive can hold a symbolic link and, after it, an entry beneath that
    /// link: "up" pointing at "../..", then "up/escaped.txt". Written as they
    /// came, the link was made first and the entry then went where it points,
    /// out of the destination (GHSA-mrgw-82h4-942g). Each fixture in `links/` is
    /// one way there; `TestArchives/links/make_links.sh` describes them.
    ///
    /// Every fixture is extracted the way the app extracts an archive, into a
    /// `destination` folder of its own, beside a `victim.txt` that the links of
    /// some fixtures point at. Whatever then sits beside the two, or where
    /// `escapeAbsolute.tar`'s link points, got out, and so did a change to
    /// `victim.txt`.
    @Suite(.enabled(if: testArchivesAvailable))
    struct LinkEscapeTests {
        enum Outcome: Sendable {
            /// The extraction stops with an error that names this entry.
            case refuses(String)
            /// The extraction goes ahead, and the entry of this name replaces
            /// the link: a file of its own in the destination.
            case replaces(String)
        }

        static let fixtures: [(String, Outcome)] = [
            ("escapeAbsolute.tar", .refuses("lnk/MacPacker-linkEscape.txt")),
            ("escapeRelative.tar", .refuses("up/escaped.txt")),
            ("escapeFolder.tar", .refuses("up/escaped")),
            ("overLink.tar", .replaces("escaped.txt")),
            ("sidecarEscape.tar", .refuses("up/._escaped.txt")),
            ("sidecarOverLink.tar", .replaces("._escaped.txt")),
        ]

        /// Where `escapeAbsolute.tar` writes, through its link to /tmp.
        static let absoluteEscape = "/tmp/MacPacker-linkEscape.txt"

        @Test(arguments: fixtures)
        func sevenZipWritesNothingThroughALink(fixture: String, outcome: Outcome) async throws {
            try await extract(fixture, with: ArchiveEngineSelector7zip()) { failure, destination in
                switch outcome {
                case .refuses(let entry):
                    let message = try #require(failure).localizedDescription
                    #expect(message.contains(entry), "\(message)")
                case .replaces(let name):
                    #expect(failure == nil, "\(String(describing: failure))")
                    var status = stat()
                    #expect(lstat(destination.appending(path: name).path, &status) == 0)
                    #expect(status.st_mode & S_IFMT == S_IFREG)
                }
            }
        }

        /// XADMaster makes a link that leads out of the folder only once every
        /// entry is in, so nothing can be written through it. This holds it to
        /// that.
        @Test(arguments: fixtures.map(\.0))
        func xadWritesNothingThroughALink(fixture: String) async throws {
            try await extract(fixture, with: ArchiveEngineSelectorXad()) { _, _ in }
        }

        /// Extracts `fixture` into a `destination` folder in a folder of its own,
        /// expects nothing outside it afterwards, and hands `check` what the
        /// extraction threw and the destination.
        private func extract(
            _ fixture: String,
            with selector: some ArchiveEngineSelectorProtocol,
            check: (Error?, URL) throws -> Void
        ) async throws {
            let fm = FileManager.default
            let parent = fm.temporaryDirectory.appending(component: UUID().uuidString)
            let destination = parent.appending(component: "destination")
            let victim = parent.appending(component: "victim.txt")
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            try Data("untouched\n".utf8).write(to: victim)
            try? fm.removeItem(atPath: Self.absoluteEscape)
            defer {
                try? fm.removeItem(at: parent)
                try? fm.removeItem(atPath: Self.absoluteEscape)
            }

            let links = try #require(Bundle.module.url(forResource: "links", withExtension: nil, subdirectory: "TestArchives"))
            let extractor = ArchiveExtractor(archiveEngineSelector: selector, passwordResolver: { _ in nil })
            var failure: Error?
            do {
                try await extractor.extractAll(links.appending(component: fixture), archiveTypeId: "tar", to: destination)
            } catch {
                failure = error
            }

            #expect(try names(in: parent) == ["destination", "victim.txt"])
            #expect(try String(contentsOf: victim, encoding: .utf8) == "untouched\n")
            // attributesOfItem is lstat: a link left there counts too
            #expect((try? fm.attributesOfItem(atPath: Self.absoluteEscape)) == nil)
            try check(failure, destination)
        }

        /// The names in `folder`, by `readdir`: Foundation's listings leave out
        /// every name that starts with "._".
        private func names(in folder: URL) throws -> [String] {
            let stream = try #require(opendir(folder.path))
            defer { closedir(stream) }
            var names: [String] = []
            while let entry = readdir(stream) {
                let name = withUnsafeBytes(of: entry.pointee.d_name) {
                    String(decoding: $0.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
                }
                if name != "." && name != ".." { names.append(name) }
            }
            return names.sorted()
        }
    }
}
