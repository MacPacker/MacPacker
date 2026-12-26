//
//  StringCatalogTests.swift
//  Modules
//
//  The packages have no string catalog of their own: they read the app's, the
//  one POEditor translates and the app, Finder and Quick Look all carry.
//

import Testing
import Foundation

extension AllCoreTests {

    struct StringCatalogTests {

        private let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()

        /// POEditor exports every language it has, in English where nobody has
        /// translated a string yet, and a Mac set to Spanish (Spain) takes such
        /// an `es` over a complete `es-MX`. So the catalogs hold the languages
        /// the Xcode project lists, no more and no fewer:
        /// `restore-manual-extraction-state.sh` drops the others.
        @Test(arguments: ["Localizable", "LeanBytes", "ServicesMenu"])
        func theCatalogHoldsTheProjectsLanguages(name: String) throws {
            let project = try String(contentsOf: repo.appending(path: "MacPacker.xcodeproj/project.pbxproj"), encoding: .utf8)
            let regions = try #require(project.firstMatch(of: /knownRegions = \(([^)]*)\)/)).1
            let listed = Set(regions.matches(of: /[\w-]+/).map { String($0.0) }).subtracting(["Base"])

            let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: repo.appending(path: "MacPacker/\(name).xcstrings"))) as? [String: Any]
            let strings = try #require(catalog?["strings"] as? [String: [String: Any]])
            // POEditor writes es-mx, pt-br and no, Xcode es-MX, pt-BR and nb
            let held = Set(strings.values.flatMap { ($0["localizations"] as? [String: Any] ?? [:]).keys }
                .map { Locale.canonicalLanguageIdentifier(from: $0) })
            #expect(held == listed, """
                \(name).xcstrings and the Xcode project disagree on \(held.symmetricDifference(listed).sorted()). \
                After a POEditor download, build the app or run scripts/restore-manual-extraction-state.sh.
                """)
        }

        /// Every string the packages show is read from the app's catalog by an
        /// id it has. A catalog of their own never reached the translators, and
        /// an id the app's lacks would read English in every language.
        @Test func thePackagesReadTheAppCatalog() throws {
            struct Catalog: Decodable { let strings: [String: AnyDecodable] }
            struct AnyDecodable: Decodable {}
            let ids = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: repo.appending(path: "MacPacker/Localizable.xcstrings"))).strings.keys

            var read = 0
            for module in ["Core", "ArchiveUI"] {
                let files = FileManager.default.enumerator(at: repo.appending(path: "Modules/Sources/\(module)"), includingPropertiesForKeys: nil)?
                    .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
                for file in files {
                    let code = try String(contentsOf: file, encoding: .utf8)
                    let byID = code.matches(of: /String\(localized: "(\w+)", defaultValue: "/)
                    #expect(code.matches(of: /localized: "/).count == byID.count,
                            "\(file.lastPathComponent) reads a string by its text, not from the app's catalog")
                    for match in byID {
                        #expect(ids.contains(String(match.1)), "\(match.1), in \(file.lastPathComponent), is not in the app's catalog")
                    }
                    read += byID.count
                }
            }
            #expect(read > 0, "no string found to check")
        }
    }
}
