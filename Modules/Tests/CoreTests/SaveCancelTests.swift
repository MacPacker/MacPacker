//
//  SaveCancelTests.swift
//  Modules
//
//  The status bar's Cancel stops a window's save (#228): a tarball, an iso or
//  an lrzip is written anew on every save, which takes a while on a big one.
//  Stopped, the archive is as it was and the changes are still to save.
//  Closing the window lets a save finish.
//

import Combine
import Foundation
import Testing
import Swift7zip
@testable import Core

extension AllCoreTests {

    @MainActor struct SaveCancelTests {

        /// A window on `format`'s archive of `files` noise files of `size`
        /// bytes each, with a file added and not saved yet.
        private func openWithAChange(
            _ format: CompressionOptions.Format, files: Int = 1, size: Int = 1_000, in dir: URL
        ) async throws -> (ArchiveState, URL) {
            let source = dir.appendingPathComponent("source")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            for n in 0..<files {
                try noise(bytes: size).write(to: source.appendingPathComponent("noise\(n).bin"))
            }
            let archive = dir.appendingPathComponent("archive." + format.rawValue)
            let writer = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            writer.defaults = isolatedDefaults()
            #expect(await writer.compress([source], to: archive) != nil, "\(writer.saveError ?? "")")

            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.defaults = isolatedDefaults()
            state.open(url: archive)
            try await state.openTask?.value
            let added = dir.appendingPathComponent("added.txt")
            try Data("added".utf8).write(to: added)
            #expect(await state.add(url: added).value)
            return (state, archive)
        }

        /// #251 G6, #228. Cancel clicked as the save starts: nothing is
        /// written, the change is still to save, and the window shows the
        /// archive as it did. Cancel used to be hidden during a save; before
        /// that, it emptied the window while the save went on.
        @Test func cancelAsASaveStartsWritesNothing() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, archive) = try await openWithAChange(.zip, in: dir)
            let before = try Data(contentsOf: archive)
            var emptied = 0
            let watch = state.$root.map { $0 == nil }.sink { empty in
                MainActor.assumeIsolated { if empty { emptied += 1 } }
            }

            let saving = try #require(state.save())
            #expect(state.isSaving)
            state.cancelCurrentOperation()
            await saving.value
            for _ in 0..<20 { await Task.yield() }
            watch.cancel()

            #expect(emptied == 0, "the window was emptied")
            #expect(state.url == archive)
            #expect(!state.isSaving && !state.isBusy)
            #expect(state.hasPendingChanges, "the change to save is gone")
            #expect(state.error == nil && state.saveError == nil, "cancelling is not an error")
            #expect(try Data(contentsOf: archive) == before, "the archive was written")
        }

        /// #228. Cancel clicked while the save writes: it stops there, and
        /// what it had written goes. The archive is as it was, beside it is
        /// nothing new, and the change is still to save — with each writer:
        /// 7-Zip updating a zip and a 7z in place, libarchive writing a tar,
        /// its compressor, and an iso, the lrzip program.
        @Test(arguments: [CompressionOptions.Format.zip, .sevenZ, .tar, .tarGz, .tarZst, .tarLrz, .iso])
        func cancelHalfwayThroughASaveLeavesTheArchiveAsItWas(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, archive) = try await openWithAChange(format, files: 6, size: 8 << 20, in: dir)
            let before = try Data(contentsOf: archive)
            let beside = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()

            let saving = try #require(state.save())
            // clicked once the writer says how far it got: it is writing
            var clicked = false
            let click = state.$progress.dropFirst().compactMap { $0 }.sink { _ in
                MainActor.assumeIsolated {
                    guard !clicked, state.isSaving else { return }
                    clicked = true
                    state.cancelCurrentOperation()
                }
            }
            await saving.value
            click.cancel()

            #expect(clicked, "the save never said how far it got")
            #expect(!state.isSaving && !state.isBusy)
            #expect(state.hasPendingChanges, "the change to save is gone")
            #expect(state.saveError == nil, "cancelling is not an error: \(state.saveError ?? "")")
            #expect(try Data(contentsOf: archive) == before, "the archive was changed")
            #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == beside,
                    "something was left beside the archive")
        }

        /// Closing the window while it saves doesn't stop the save: the
        /// changes are written, as the window was closed to keep them, and
        /// what was there stays. Closed as the save started, it used to write
        /// an empty archive over the file (#228).
        @Test func closingTheWindowLetsASaveFinish() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let (state, archive) = try await openWithAChange(.zip, in: dir)

            let saving = try #require(state.save())
            state.clean()
            await saving.value

            let names = Set(try systemEntries(archive))
            #expect(names.isSuperset(of: ["source/noise0.bin", "added.txt"]), "\(names.sorted())")
            // and then the window's state is gone, as for any close
            #expect(state.url == nil && state.root == nil && !state.hasPendingChanges)
        }

        /// Every compressor of a tarball stops when asked, and leaves no
        /// file behind: what Cancel relies on once the tar is written.
        @Test(arguments: [CompressionOptions.Format.tarGz, .tarBz2, .tarXz, .tarLz, .tarZst, .tarBr, .tarLz4])
        func everyCompressorStopsWhenAsked(_ format: CompressionOptions.Format) throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let tar = dir.appendingPathComponent("x.tar")
            try noise(bytes: 4 << 20).write(to: tar)
            let output = dir.appendingPathComponent("x." + format.rawValue)
            let error = #expect(throws: (any Error).self) {
                try ArchiveSaver.compress(
                    tar, to: output, as: format, level: 5, lrzipVersion: .v06, progress: { _, _ in false })
            }
            let stopped = switch error {
            case StreamCodecError.cancelled?, SevenZipError.cancelled?: true
            default: false
            }
            #expect(stopped, "not stopped: \(String(describing: error))")
            #expect(!FileManager.default.fileExists(atPath: output.path), "\(output.lastPathComponent) was left")
        }
    }
}
