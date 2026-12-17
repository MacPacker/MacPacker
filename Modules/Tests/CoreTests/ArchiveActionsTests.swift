//
//  ArchiveActionsTests.swift
//  Modules
//
//  The whole-archive actions Finder's menu and the command-line tool run.
//  Each opens its own state, and a state reads some archives through scratch
//  copies: a compound like .tar.gz through the tar it holds. An action cleans
//  its state when its job is over, so a batch does not pile them up, and
//  never takes anything the job wrote with them.
//

import Testing
import Foundation
@testable import Core

extension AllCoreTests {

    @MainActor struct ArchiveActionsTests {

        private func makeActions() -> ArchiveActions {
            var actions = ArchiveActions(
                services: ArchiveServices(defaults: isolatedDefaults()),
                progressCenter: ExtractionProgressCenter())
            actions.folderAccessProvider = { _ in true }
            return actions
        }

        private func scratch() -> Set<String> {
            Set((try? FileManager.default.contentsOfDirectory(atPath: CacheCleaner.launchFolder.path)) ?? [])
        }

        @Test func aBatchLeavesNoScratchAndALaterFailureKeepsWhatWasExtracted() async throws {
            let smoke = try #require(Bundle.module.url(forResource: "smoke", withExtension: "tar.gz", subdirectory: "SmokeArchives"))
            let work = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
            let out = work.appending(component: "out")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: work) }
            let broken = work.appending(component: "broken.zip")
            try Data("not an archive".utf8).write(to: broken)

            let before = scratch()
            let actions = makeActions()
            let first = await actions.extract(smoke, into: out, smart: true)
            let second = await actions.extract(broken, into: out, smart: true)

            #expect(first.outcome == .done)
            guard case .failed = second.outcome else {
                Issue.record("broken.zip was not refused: \(second.outcome)")
                return
            }
            #expect(FileManager.default.fileExists(atPath: out.appending(path: "smoke/hello world.txt").path))
            #expect(FileManager.default.fileExists(atPath: out.appending(path: "smoke/folder/README.md").path))
            #expect(scratch() == before, "scratch left behind: \(scratch().subtracting(before))")
        }
    }
}
