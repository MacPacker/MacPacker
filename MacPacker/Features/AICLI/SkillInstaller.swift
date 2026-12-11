//
//  SkillInstaller.swift
//  MacPacker
//
//  Puts the bundled agent skill (MacPackerSkill.md) into an AI agent's skills
//  folder as `<skills>/macpacker/SKILL.md`, so Claude Code, Codex, Cursor and
//  agents reading the shared `~/.agents/skills` know the `macpacker` command.
//
//  One row per agent, each with the folder that agent reads, so nobody has to
//  know where it lives. Sandboxed like the CLI install: the folder panel opens
//  right on that folder, the click is the grant, a bookmark keeps it.
//

import AppKit
import Foundation
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "cli")

/// An agent whose skills folder MacPacker knows.
enum SkillAgent: String, CaseIterable, Identifiable {
    /// The shared folder of the open skills format; `npx skills -g` installs here.
    case general
    case claude
    case codex
    case cursor

    var id: String { rawValue }

    var name: String {
        switch self {
        case .general: String(localized: .aiCliAgentGeneral)
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .cursor: "Cursor"
        }
    }

    /// Relative to the real home.
    var skillsPath: String {
        switch self {
        case .general: ".agents/skills"
        case .claude: ".claude/skills"
        case .codex: ".codex/skills"
        case .cursor: ".cursor/skills"
        }
    }

    var skillsFolder: URL { FileManager.realHome.appendingPathComponent(skillsPath, isDirectory: true) }
    var displayPath: String { "~/" + skillsPath }
    var exists: Bool { FileManager.default.fileExists(atPath: skillsFolder.path) }
}

@MainActor
enum SkillInstaller {
    static let skillName = "macpacker"

    static var bundledSkill: URL? {
        Bundle.main.url(forResource: "MacPackerSkill", withExtension: "md")
    }

    private static func bookmarkKey(_ agent: SkillAgent?) -> String {
        "agentSkillFolderBookmark." + (agent?.rawValue ?? "custom")
    }

    /// The skills folder the skill was installed into for `agent` (nil: the
    /// custom folder), if it is still there.
    static func installedFolder(for agent: SkillAgent?) -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey(agent)) else { return nil }
        var stale = false
        guard let folder = try? URL(resolvingBookmarkData: data, options: .withSecurityScope,
                                    relativeTo: nil, bookmarkDataIsStale: &stale), !stale
        else { return nil }
        let accessed = folder.startAccessingSecurityScopedResource()
        defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
        let skill = folder.appendingPathComponent(skillName).appendingPathComponent("SKILL.md")
        return FileManager.default.fileExists(atPath: skill.path) ? folder : nil
    }

    /// Installs for `agent`, or into a folder the user picks when nil.
    static func install(for agent: SkillAgent?) throws {
        guard let source = bundledSkill else { throw CLIInstaller.Failure.unpack("MacPackerSkill.md is missing") }
        let folder = try installedFolder(for: agent) ?? chooseFolder(for: agent)
        let accessed = folder.startAccessingSecurityScopedResource()
        defer { if accessed { folder.stopAccessingSecurityScopedResource() } }

        let skillFolder = folder.appendingPathComponent(skillName, isDirectory: true)
        let destination = skillFolder.appendingPathComponent("SKILL.md")
        do {
            try FileManager.default.createDirectory(at: skillFolder, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: source, to: destination)
        } catch {
            throw CLIInstaller.Failure.place(error.localizedDescription)
        }
        if let data = try? folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: bookmarkKey(agent))
        }
        log.notice("Installed the agent skill", context: ["agent": agent?.rawValue ?? "custom", "folder": folder.path])
    }

    static func uninstall(for agent: SkillAgent?) throws {
        guard let folder = installedFolder(for: agent) else { return }
        let accessed = folder.startAccessingSecurityScopedResource()
        defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
        try FileManager.default.removeItem(at: folder.appendingPathComponent(skillName, isDirectory: true))
        UserDefaults.standard.removeObject(forKey: bookmarkKey(agent))
        log.notice("Removed the agent skill", context: ["agent": agent?.rawValue ?? "custom", "folder": folder.path])
    }

    /// Opens right on the agent's skills folder, so the click is a
    /// confirmation. A folder that does not exist yet opens on its parent
    /// (or home), where the panel can create it.
    private static func chooseFolder(for agent: SkillAgent?) throws -> URL {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.showsHiddenFiles = true
        panel.prompt = String(localized: .aiCliInstallHere)
        if let agent {
            var start = agent.skillsFolder
            while !FileManager.default.fileExists(atPath: start.path), start.path != "/" {
                start = start.deletingLastPathComponent()
            }
            panel.directoryURL = start
            panel.message = agent.exists
                ? String(localized: .aiCliConfirmSkillsFolder(agent.name, agent.displayPath))
                : String(localized: .aiCliCreateSkillsFolder(agent.displayPath))
        } else {
            panel.directoryURL = FileManager.realHome
            panel.message = String(localized: .aiCliChooseSkillsFolder)
        }
        guard panel.runModal() == .OK, let chosen = panel.url else { throw CLIInstaller.Failure.cancelled }
        return chosen
    }
}
