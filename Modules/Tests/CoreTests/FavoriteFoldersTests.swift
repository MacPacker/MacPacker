//
//  FavoriteFoldersTests.swift
//  Modules
//

import Foundation
import Testing
@testable import Core

extension AllCoreTests {
    struct FavoriteFoldersTests {
        private func favorites(_ paths: [String]? = nil) -> FavoriteFolders {
            FavoriteFolders(paths: paths, home: URL(fileURLWithPath: "/Users/test", isDirectory: true),
                            downloads: URL(fileURLWithPath: "/Users/test/Downloads", isDirectory: true))
        }

        @Test func firstRunUsesTheSuppliedHome() {
            #expect(favorites().paths == [
                "/Users/test/Desktop", "/Users/test/Downloads", "/Users/test/Documents"
            ])
            #expect(FavoriteFolders(paths: nil, home: nil, downloads: nil).paths.isEmpty)
        }

        @Test func pathsRoundTripEvenAfterRemovingEveryFolder() {
            var list = favorites([])
            list.add(URL(fileURLWithPath: "/Volumes/A B/#1", isDirectory: false))
            list.add(URL(fileURLWithPath: "/Volumes/A B/#1/", isDirectory: true))
            #expect(list.paths == ["/Volumes/A B/#1"])
            #expect(favorites(list.paths) == list)
            list.remove(list.urls[0])
            #expect(favorites(list.paths).urls.isEmpty)
        }

        @Test func standardFoldersHaveAFixedOrderEvenWithAnEmptySidebar() {
            let list = favorites([])
            #expect(list.standardURLs.map(\.path) == [
                "/Users/test", "/Users/test/Desktop", "/Users/test/Documents", "/Users/test/Downloads",
                "/Users/test/Pictures", "/Users/test/Movies", "/Users/test/Music"
            ])
            #expect(list.urls.isEmpty)
            #expect(favorites().otherURLs.isEmpty)
        }

        @Test func standardFoldersUseTheSuppliedDownloadsEvenWithoutAHome() {
            let downloads = URL(fileURLWithPath: "/Volumes/A/../Inbox", isDirectory: false)
            let list = FavoriteFolders(paths: ["/Volumes/Inbox/"], home: nil, downloads: downloads)
            #expect(list.standardURLs.map(\.path) == ["/Volumes/Inbox"])
            #expect(list.standardURLs.allSatisfy { $0.hasDirectoryPath })
            #expect(list.contains(downloads))
            #expect(list.otherURLs.isEmpty)
            #expect(FavoriteFolders(paths: [], home: nil, downloads: nil).standardURLs.isEmpty)
        }

        @Test func otherFoldersFollowSidebarReordering() {
            var list = favorites(["/B", "/Users/test/Music", "/A", "/Users/test/Movies", "/Users/test/Music/Albums"])
            #expect(list.otherURLs.map(\.path) == ["/B", "/A", "/Users/test/Music/Albums"])
            list.move(list.urls[0], before: 5)
            #expect(list.otherURLs.map(\.path) == ["/A", "/Users/test/Music/Albums", "/B"])
        }

        @Test func removingADirectoryWithoutATrailingSlashPreservesTheOtherRows() {
            var list = favorites(["/B", "/Users/test/Desktop/", "/A"])
            let desktop = URL(fileURLWithPath: "/Users/test/Desktop", isDirectory: false)
            #expect(list.contains(desktop))
            list.remove(desktop)
            #expect(!list.contains(desktop))
            #expect(list.paths == ["/B", "/A"])
            list.add(desktop)
            list.add(desktop)
            #expect(list.paths == ["/B", "/A", "/Users/test/Desktop"])
        }

        @Test func restoringKeepsTheFirstOccurrence() {
            #expect(favorites(["/A", "/B", "/A/", "relative"]).paths == ["/A", "/B"])
        }

        @Test func aDropMovesBeforeTheProposedRowInEitherDirection() {
            var list = favorites(["/A", "/B", "/C"])
            let first = list.urls[0]
            list.move(first, before: 3)
            #expect(list.paths == ["/B", "/C", "/A"])
            list.move(first, before: 1)
            #expect(list.paths == ["/B", "/A", "/C"])
            list.move(first, before: 2)
            list.move(first, before: 4)
            #expect(list.paths == ["/B", "/A", "/C"])
        }

        @Test func onlyAPlainFolderCanBeAFavorite() throws {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: dir) }
            let folder = dir.appendingPathComponent("Exports", isDirectory: true)
            let app = dir.appendingPathComponent("Tool.app", isDirectory: true)
            let file = dir.appendingPathComponent("Archive.zip")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
            try Data().write(to: file)

            #expect(FavoriteFolders.accepts(folder))
            // Finder drops an app as a directory; extracting into it would break its signature.
            #expect(!FavoriteFolders.accepts(app))
            #expect(!FavoriteFolders.accepts(file))
            #expect(!FavoriteFolders.accepts(dir.appendingPathComponent("Gone", isDirectory: true)))
        }

        /// An app that MacPacker puts there can't update itself (#477).
        @Test func applicationsIsNoFavorite() {
            var list = favorites(["/A", "/Applications", "/Users/test/Applications/"])
            #expect(list.paths == ["/A"])
            list.add(URL(fileURLWithPath: "/Applications", isDirectory: false))
            #expect(list.paths == ["/A"])
            // a tool's own folder in there takes plug-ins and the like
            list.add(URL(fileURLWithPath: "/Applications/Tool/Plug-ins", isDirectory: true))
            #expect(list.paths == ["/A", "/Applications/Tool/Plug-ins"])
        }

        /// The direct build's helper has apps run from where they are put (#500).
        @Test func applicationsIsAFavoriteWhereAppsRunInPlace() {
            let home = URL(fileURLWithPath: "/Users/test", isDirectory: true)
            let list = { FavoriteFolders(paths: $0, home: home, downloads: nil, takesApplications: true) }
            #expect(list(nil).paths == ["/Users/test/Desktop", "/Users/test/Documents", "/Applications"])
            #expect(list([]).standardURLs.map(\.path).contains("/Applications"))
            let saved = list(["/Applications", "/Users/test/Applications"])
            #expect(saved.paths == ["/Applications", "/Users/test/Applications"])
            #expect(!saved.isApplications(URL(fileURLWithPath: "/Applications", isDirectory: true)))
        }

        @Test func anUnmountedVolumeKeepsItsPlace() {
            let list = favorites(["/A", "/Volumes/Backup", "/C"])
            #expect(list.missing { $0.path != "/Volumes/Backup" } == [list.urls[1]])
            #expect(list.missing { _ in true }.isEmpty)
            #expect(list.paths == ["/A", "/Volumes/Backup", "/C"])
        }
    }
}
