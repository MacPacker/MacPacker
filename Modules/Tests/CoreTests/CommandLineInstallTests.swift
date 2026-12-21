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

        /// A skill MacPacker wrote: it carries the marker.
        private func skill(_ text: String) -> Data { Data("\(AgentSkill.marker)\n\(text)".utf8) }

        /// A copy of the tool, as far as Settings can tell: what every build holds.
        private let tool = Data("#!/bin/sh\n# \(CommandLineTool.versionSection)\necho tool\n".utf8)

        // MARK: Skill

        @Test func theSkillGoesIntoItsOwnFolderMadeAsNeeded() throws {
            let home = try makeFolder()
            defer { try? FileManager.default.removeItem(at: home) }
            let skills = AgentSkillAgent.claude.skillsFolder(home: home)

            let file = try AgentSkill.install(skill("v1"), into: skills)
            try AgentSkill.install(skill("v2"), into: skills)

            #expect(file.path == home.appending(path: ".claude/skills/macpacker/SKILL.md").path)
            #expect(try Data(contentsOf: file) == skill("v2"))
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

        /// A folder called SKILL.md, or a skill of the user's own called
        /// `macpacker`, is theirs: neither replaced nor removed (Codex review
        /// of #499: uninstall deleted the folder with all it held).
        @Test func aSkillThatIsNotOursIsLeftAsItIs() throws {
            let folderNamedSkill = try makeFolder(), usersOwn = try makeFolder()
            defer { for folder in [folderNamedSkill, usersOwn] { try? FileManager.default.removeItem(at: folder) } }
            let notes = folderNamedSkill.appending(path: "macpacker/SKILL.md/notes.md")
            try FileManager.default.createDirectory(at: notes.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("mine".utf8).write(to: notes)
            let theirs = usersOwn.appending(path: "macpacker/SKILL.md")
            try FileManager.default.createDirectory(at: theirs.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("---\nname: macpacker\n---\nMy own notes on it.\n".utf8).write(to: theirs)

            for skills in [folderNamedSkill, usersOwn] {
                #expect(throws: AgentSkill.Failure.self) { try AgentSkill.uninstall(from: skills) }
                #expect(throws: AgentSkill.Failure.self) { try AgentSkill.install(Data("skill".utf8), into: skills) }
            }
            #expect(text(notes) == "mine")
            #expect(text(theirs) == "---\nname: macpacker\n---\nMy own notes on it.\n")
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
            try AgentSkill.install(skill("skill"), into: skills)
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
            let skills = AgentSkillAgent.claude.skillsFolder(home: home)
            let chosen = [home, home.appending(component: ".claude"), skills]
            for folder in chosen {
                let resolved = AgentSkill.skillsFolder(for: .claude, chosen: folder, home: home)
                #expect(resolved?.standardizedFileURL.path == skills.resolvingSymlinksInPath().standardizedFileURL.path, "\(folder.path)")
            }
            for folder in [home.appending(component: "Documents"), home.appending(component: ".agents"),
                           skills.appending(component: "macpacker"), home.deletingLastPathComponent()] {
                #expect(AgentSkill.skillsFolder(for: .claude, chosen: folder, home: home) == nil, "\(folder.path)")
            }
        }

        /// Settings shows a `macpacker` it did not install itself, as long as it
        /// is ours to replace: not Homebrew's link, not a folder of that name.
        @Test func anExistingCopyIsFound() throws {
            let empty = try makeFolder(), homebrews = try makeFolder(), project = try makeFolder(), ours = try makeFolder()
            defer { for folder in [empty, homebrews, project, ours] { try? FileManager.default.removeItem(at: folder) } }
            try FileManager.default.createSymbolicLink(atPath: homebrews.appending(component: "macpacker").path,
                                                       withDestinationPath: "../Cellar/macpacker/1.4.0/bin/macpacker")
            try FileManager.default.createDirectory(at: project.appending(component: "macpacker"), withIntermediateDirectories: true)
            #expect(CommandLineTool.existingCopy(in: [empty, homebrews, project]) == nil)

            try Data("tool".utf8).write(to: ours.appending(component: "macpacker"))
            #expect(CommandLineTool.existingCopy(in: [empty, homebrews, project, ours])?.path == ours.appending(component: "macpacker").path)
        }

        /// Settings shows paths under the home folder with `~`, and only those:
        /// a sibling home whose name starts the same is not under it.
        @Test func pathsUnderHomeAreShownWithATilde() {
            let home = URL(fileURLWithPath: "/Users/admin")
            let shown = ["/Users/admin/.claude/skills/macpacker", "/Users/admin2/.claude/skills", "/opt/homebrew/bin/macpacker"]
                .map { CommandLineTool.displayPath(URL(fileURLWithPath: $0), home: home) }
            #expect(shown == ["~/.claude/skills/macpacker", "/Users/admin2/.claude/skills", "/opt/homebrew/bin/macpacker"])
        }

        /// Codex and Grok Build (formerly Cursor) read the shared folder; a
        /// folder of their own would be Codex's deprecated one or one only
        /// Grok Build's desktop app reads.
        @Test func theAgentsAreTheFoldersTheyRead() {
            #expect(AgentSkillAgent.allCases.map(\.skillsPath) == [".agents/skills", ".claude/skills"])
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
            try tool.write(to: installed)

            #expect(try CommandLineTool.place(download, in: folder) == installed)
            #expect(text(installed) == "#!/bin/sh\necho new\n")
            let mode = try FileManager.default.attributesOfItem(atPath: installed.path)[.posixPermissions] as? NSNumber
            #expect(mode?.intValue == 0o755)
        }

        /// A file of the user's by the tool's name is theirs: neither replaced
        /// nor removed (Codex review of #499).
        @Test func aScriptNamedLikeTheToolIsLeftAsItIs() throws {
            let folder = try makeFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let download = folder.appending(component: "download")
            try tool.write(to: download)
            let script = folder.appending(component: "macpacker")
            try Data("#!/bin/sh\nopen -a MacPacker \"$@\"\n".utf8).write(to: script)

            #expect(throws: CommandLineTool.Failure.notTheTool(script)) { try CommandLineTool.place(download, in: folder) }
            #expect(throws: CommandLineTool.Failure.notTheTool(script)) { try CommandLineTool.remove(from: folder) }
            #expect(text(script) == "#!/bin/sh\nopen -a MacPacker \"$@\"\n")
        }

        /// The new copy takes the old one's place only once it is complete: a
        /// copy that fails leaves the old tool working (Codex review of #499).
        @Test func aFailedUpdateKeepsTheOldTool() throws {
            let folder = try makeFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let installed = folder.appending(component: "macpacker")
            try tool.write(to: installed)

            #expect(throws: (any Error).self) { try CommandLineTool.place(folder.appending(component: "gone"), in: folder) }
            #expect(try Data(contentsOf: installed) == tool)
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["macpacker"])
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

        /// Homebrew's links, as a formula and as a cask makes them.
        static let homebrewTargets = ["../Cellar/macpacker/1.4.0/bin/macpacker",
                                      "/opt/homebrew/Caskroom/macpacker-command-line-tool/1.5.0/macpacker"]

        @Test(arguments: homebrewTargets)
        func homebrewsLinkIsHomebrews(target: String) throws {
            let folder = try makeFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let download = folder.appending(component: "download")
            try Data("tool".utf8).write(to: download)
            let link = folder.appending(component: "macpacker")
            try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: target)

            #expect(throws: CommandLineTool.Failure.homebrew(link)) { try CommandLineTool.place(download, in: folder) }
            #expect(throws: CommandLineTool.Failure.homebrew(link)) { try CommandLineTool.remove(from: folder) }
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == target)
        }

        /// Settings looks for Homebrew's `macpacker` in Homebrew's places: a
        /// copy of our own there, or a link of the user's, is not it.
        @Test(arguments: homebrewTargets)
        func homebrewsInstallIsFound(target: String) throws {
            let ours = try makeFolder(), homebrews = try makeFolder()
            defer { try? FileManager.default.removeItem(at: ours); try? FileManager.default.removeItem(at: homebrews) }
            for prefix in [ours, homebrews] {
                try FileManager.default.createDirectory(at: prefix.appending(component: "bin"), withIntermediateDirectories: true)
            }
            try Data("tool".utf8).write(to: ours.appending(path: "bin/macpacker"))
            #expect(CommandLineTool.homebrewInstall(prefixes: [ours, homebrews]) == nil)

            let link = homebrews.appending(path: "bin/macpacker")
            try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/Users/me/tools/macpacker")
            #expect(CommandLineTool.homebrewInstall(prefixes: [ours, homebrews]) == nil)

            try FileManager.default.removeItem(at: link)
            try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: target)
            #expect(CommandLineTool.homebrewInstall(prefixes: [ours, homebrews])?.path == link.path)
        }

        /// A link of the user's own is replaced by the tool; what it pointed
        /// at stays as it was.
        @Test func anotherLinkIsReplacedNotFollowed() throws {
            let folder = try makeFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let download = folder.appending(component: "download")
            try tool.write(to: download)
            let elsewhere = folder.appending(component: "elsewhere")
            try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
            try Data("kept".utf8).write(to: elsewhere.appending(component: "file"))
            let link = folder.appending(component: "macpacker")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: elsewhere)

            try CommandLineTool.place(download, in: folder)

            #expect(try Data(contentsOf: link) == tool)
            #expect(text(elsewhere.appending(component: "file")) == "kept")
            #expect(try CommandLineTool.remove(from: folder))
            #expect(try !CommandLineTool.remove(from: folder))
        }

        /// The newest release may not have the tool: it comes some minutes after
        /// the app, and not at all when the beta's run fails half-way, as
        /// v1.4.0-beta.3's and beta.4's did.
        @Test func theNewestReleaseThatHasTheToolIsAsked() {
            let zip = "macpacker-command-line-tool.zip", checksum = "macpacker-command-line-tool.zip.sha256"
            func newest(_ releases: (tag: String, files: [String])...) -> String? {
                let listed = releases.map { ["tag_name": $0.tag, "assets": $0.files.map { ["name": $0] }] as [String: Any] }
                return (try? JSONSerialization.data(withJSONObject: listed)).flatMap(CommandLineTool.newestTag)
            }
            let before = (tag: "v1.5.0-beta.9", files: ["MacPacker_v1.5.0-beta.9.zip", zip, checksum])
            #expect(newest(("v1.5.0-beta.10", ["MacPacker_v1.5.0-beta.10.zip", zip, checksum]), before) == "v1.5.0-beta.10")
            #expect(newest(("v1.5.0-beta.10", ["MacPacker_v1.5.0-beta.10.zip"]), before) == "v1.5.0-beta.9")
            // without its checksum it is not installed
            #expect(newest(("v1.5.0-beta.10", ["MacPacker_v1.5.0-beta.10.zip", zip]), before) == "v1.5.0-beta.9")
            #expect(newest(("v1.4.0", ["MacPacker_v1.4.0.zip"])) == nil)
            #expect(newest() == nil)
            #expect(CommandLineTool.newestTag(in: Data(#"{"message":"API rate limit exceeded"}"#.utf8)) == nil)
        }

        @Test func theToolComesFromMacPackersRepository() {
            // its home: the old one answers with a redirect
            #expect(CommandLineTool.downloadURL(tag: "v1.4.1-beta.2").absoluteString
                    == "https://github.com/MacPacker/MacPacker/releases/download/v1.4.1-beta.2/macpacker-command-line-tool.zip")
            #expect(CommandLineTool.newestReleaseQuery.absoluteString
                    == "https://api.github.com/repos/MacPacker/MacPacker/releases?per_page=10")
        }
    }
}
