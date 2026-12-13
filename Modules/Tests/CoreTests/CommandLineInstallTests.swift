//
//  CommandLineInstallTests.swift
//  Modules
//
//  Settings ▸ CLI and `macpacker skill` put the tool and the agent skill
//  into folders that are the user's: on PATH, in an agent's settings. What is
//  there already and is not ours stays as it is.
//

import Testing
import Foundation
@testable import Core

extension AllCoreTests {

    struct CommandLineInstallTests {

        private func makeFolder() throws -> URL {
            let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        }

        private func text(_ url: URL) -> String? {
            try? String(contentsOf: url, encoding: .utf8)
        }

        // MARK: Skill

        @Test func theSkillGoesIntoItsOwnFolderMadeAsNeeded() throws {
            let home = try makeFolder()
            defer { try? FileManager.default.removeItem(at: home) }
            let skills = AgentSkillAgent.claude.skillsFolder(home: home)

            let file = try AgentSkill.install(Data("v1".utf8), into: skills)
            try AgentSkill.install(Data("v2".utf8), into: skills)

            #expect(file.path == home.appending(path: ".claude/skills/macpacker/SKILL.md").path)
            #expect(text(file) == "v2")
            #expect(AgentSkill.isInstalled(in: skills))
        }

        /// Most Macs match names without case: a project folder `MacPacker`
        /// in the skills folder is what `macpacker` would land in.
        @Test func aFolderOfTheSameNameHoldingMoreIsLeftAsItIs() throws {
            let skills = try makeFolder()
            defer { try? FileManager.default.removeItem(at: skills) }
            let project = skills.appending(component: "MacPacker")
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
            try Data("mine".utf8).write(to: project.appending(component: "notes.md"))
            try Data("theirs".utf8).write(to: project.appending(component: "SKILL.md"))

            #expect(throws: AgentSkill.Failure.self) { try AgentSkill.install(Data("skill".utf8), into: skills) }
            #expect(throws: AgentSkill.Failure.self) { try AgentSkill.uninstall(from: skills) }
            #expect(text(project.appending(component: "notes.md")) == "mine")
            #expect(text(project.appending(component: "SKILL.md")) == "theirs")
        }

        @Test func aFileOfTheSameNameIsLeftAsItIs() throws {
            let skills = try makeFolder()
            defer { try? FileManager.default.removeItem(at: skills) }
            let file = skills.appending(component: "macpacker")
            try Data("a file".utf8).write(to: file)

            #expect(throws: AgentSkill.Failure.self) { try AgentSkill.install(Data("skill".utf8), into: skills) }
            #expect(text(file) == "a file")
        }

        @Test func uninstallTakesTheSkillFolderOutAndOnlyThat() throws {
            let skills = try makeFolder()
            defer { try? FileManager.default.removeItem(at: skills) }
            let other = skills.appending(component: "other/SKILL.md")
            try FileManager.default.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("other skill".utf8).write(to: other)
            try AgentSkill.install(Data("skill".utf8), into: skills)
            // Finder leaves one in a folder it has shown
            try Data().write(to: skills.appending(path: "macpacker/.DS_Store"))

            #expect(try AgentSkill.uninstall(from: skills))
            #expect(!FileManager.default.fileExists(atPath: skills.appending(component: "macpacker").path))
            #expect(text(other) == "other skill")
            #expect(try !AgentSkill.uninstall(from: skills))
        }

        /// The panel opens on the nearest folder that exists: choosing it, or
        /// one above it, means the agent's folder, made as needed.
        @Test func aChosenFolderAboveTheAgentsMeansTheAgentsFolder() throws {
            let home = try makeFolder()
            defer { try? FileManager.default.removeItem(at: home) }
            let skills = AgentSkillAgent.cursor.skillsFolder(home: home)
            let chosen = [home, home.appending(component: ".cursor"), skills]
            for folder in chosen {
                let resolved = AgentSkill.skillsFolder(for: .cursor, chosen: folder, home: home)
                #expect(resolved?.standardizedFileURL.path == skills.resolvingSymlinksInPath().standardizedFileURL.path, "\(folder.path)")
            }
            for folder in [home.appending(component: "Documents"), home.appending(component: ".claude"),
                           skills.appending(component: "macpacker"), home.deletingLastPathComponent()] {
                #expect(AgentSkill.skillsFolder(for: .cursor, chosen: folder, home: home) == nil, "\(folder.path)")
            }
        }

        @Test func theAgentsAreTheFoldersTheyRead() {
            #expect(AgentSkillAgent.allCases.map(\.skillsPath) == [".agents/skills", ".claude/skills", ".codex/skills", ".cursor/skills"])
        }

        /// An agent is on this Mac once its own folder is, skills folder or
        /// not; the shared folder of `general` always counts.
        @Test func anAgentIsInstalledWhenItsFolderIsThere() throws {
            let home = try makeFolder()
            defer { try? FileManager.default.removeItem(at: home) }
            try FileManager.default.createDirectory(at: home.appending(component: ".claude"), withIntermediateDirectories: true)

            #expect(AgentSkillAgent.allCases.filter { $0.isInstalled(home: home) } == [.general, .claude])
        }

        // MARK: Tool

        @Test func theToolReplacesAnEarlierCopyAndRuns() throws {
            let folder = try makeFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let download = folder.appending(component: "download")
            try Data("#!/bin/sh\necho new\n".utf8).write(to: download)
            let installed = folder.appending(component: "macpacker")
            try Data("old".utf8).write(to: installed)

            #expect(try CommandLineTool.place(download, in: folder) == installed)
            #expect(text(installed) == "#!/bin/sh\necho new\n")
            let mode = try FileManager.default.attributesOfItem(atPath: installed.path)[.posixPermissions] as? NSNumber
            #expect(mode?.intValue == 0o755)
        }

        @Test func aFolderNamedLikeTheToolIsLeftAsItIs() throws {
            let folder = try makeFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let download = folder.appending(component: "download")
            try Data("tool".utf8).write(to: download)
            let project = folder.appending(component: "macpacker")
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
            try Data("mine".utf8).write(to: project.appending(component: "README.md"))

            #expect(throws: CommandLineTool.Failure.folder(project)) { try CommandLineTool.place(download, in: folder) }
            #expect(throws: CommandLineTool.Failure.folder(project)) { try CommandLineTool.remove(from: folder) }
            #expect(text(project.appending(component: "README.md")) == "mine")
        }

        @Test func homebrewsLinkIsHomebrews() throws {
            let folder = try makeFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let download = folder.appending(component: "download")
            try Data("tool".utf8).write(to: download)
            let link = folder.appending(component: "macpacker")
            try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "../Cellar/macpacker/1.4.0/bin/macpacker")

            #expect(throws: CommandLineTool.Failure.homebrew(link)) { try CommandLineTool.place(download, in: folder) }
            #expect(throws: CommandLineTool.Failure.homebrew(link)) { try CommandLineTool.remove(from: folder) }
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == "../Cellar/macpacker/1.4.0/bin/macpacker")
        }

        /// A link of the user's own is replaced by the tool; what it pointed
        /// at stays as it was.
        @Test func anotherLinkIsReplacedNotFollowed() throws {
            let folder = try makeFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let download = folder.appending(component: "download")
            try Data("tool".utf8).write(to: download)
            let elsewhere = folder.appending(component: "elsewhere")
            try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
            try Data("kept".utf8).write(to: elsewhere.appending(component: "file"))
            let link = folder.appending(component: "macpacker")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: elsewhere)

            try CommandLineTool.place(download, in: folder)

            #expect(text(link) == "tool")
            #expect(text(elsewhere.appending(component: "file")) == "kept")
            #expect(try CommandLineTool.remove(from: folder))
            #expect(try !CommandLineTool.remove(from: folder))
        }

        @Test func theNewestReleaseIsTheFirstGitHubLists() {
            let answer = Data(#"[{"tag_name":"v1.4.1-beta.2","prerelease":true,"draft":false},{"tag_name":"v1.4.0"}]"#.utf8)
            #expect(CommandLineTool.newestTag(in: answer) == "v1.4.1-beta.2")
            #expect(CommandLineTool.newestTag(in: Data("[]".utf8)) == nil)
            #expect(CommandLineTool.newestTag(in: Data(#"{"message":"API rate limit exceeded"}"#.utf8)) == nil)
            #expect(CommandLineTool.downloadURL(tag: "v1.4.1-beta.2").absoluteString
                    == "https://github.com/sarensw/MacPacker/releases/download/v1.4.1-beta.2/macpacker-cli.zip")
        }
    }
}
