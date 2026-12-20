//
//  SkillInstaller.swift
//  MacPacker
//
//  Puts the bundled agent skill (MacPackerSkill.md) into an AI agent's skills
//  folder as `<skills>/macpacker/SKILL.md`, so Claude Code and the agents
//  reading the shared `~/.agents/skills` (Codex, Grok Build, …) know the
//  `macpacker` command.
//
//  One row per agent, each with the folder that agent reads, so nobody has to
//  know where it lives. Sandboxed like the tool's install: the folder panel opens
//  right on that folder, the click is the grant, a bookmark keeps it. Any
//  other folder is `macpacker skill install --path`'s.
//

import AppKit
import Core
import Foundation
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "commandline")

/// An agent whose skills folder MacPacker knows, as Settings shows it.
extension AgentSkillAgent {
    var displayName: String {
        self == .general ? String(localized: .commandLineAgentGeneral) : name
    }

    var skillsFolder: URL { skillsFolder(home: FileManager.realHome) }
    var displayPath: String { "~/" + skillsPath }
    var isInstalled: Bool { isInstalled(home: FileManager.realHome) }
}

@MainActor
enum SkillInstaller {
    static var bundledSkill: URL? {
        Bundle.main.url(forResource: "MacPackerSkill", withExtension: "md")
    }

    private static func bookmarkKey(_ agent: AgentSkillAgent) -> String {
        "agentSkillFolderBookmark." + agent.rawValue
    }

    /// The skills folder the skill was installed into for `agent`, if it is
    /// still there.
    static func installedFolder(for agent: AgentSkillAgent) -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey(agent)) else { return nil }
        var stale = false
        guard let folder = try? URL(resolvingBookmarkData: data, options: .withSecurityScope,
                                    relativeTo: nil, bookmarkDataIsStale: &stale), !stale
        else { return nil }
        let accessed = folder.startAccessingSecurityScopedResource()
        defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
        return AgentSkill.isInstalled(in: folder) ? folder : nil
    }

    static func install(for agent: AgentSkillAgent) throws {
        guard let source = bundledSkill, let skill = try? Data(contentsOf: source) else {
            throw CommandLineInstaller.Failure.install("MacPackerSkill.md is missing")
        }
        // the grant: the remembered folder, or the one chosen, which may be
        // above the skills folder while that does not exist yet
        let granted = try installedFolder(for: agent) ?? chooseFolder(for: agent)
        let accessed = granted.startAccessingSecurityScopedResource()
        defer { if accessed { granted.stopAccessingSecurityScopedResource() } }
        guard let folder = AgentSkill.skillsFolder(for: agent, chosen: granted, home: FileManager.realHome) else {
            throw CommandLineInstaller.Failure.install(String(localized: .commandLineAgentSkillsFolder(agent.displayName, agent.displayPath)))
        }
        do {
            try AgentSkill.install(skill, into: folder)
        } catch {
            throw CommandLineInstaller.Failure.install(error.localizedDescription)
        }
        // made while the grant above it is held: it carries the grant on
        if let data = try? folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: bookmarkKey(agent))
        }
        log.notice("Installed the agent skill", context: ["agent": agent.rawValue, "folder": folder.path])
    }

    static func uninstall(for agent: AgentSkillAgent) throws {
        guard let folder = installedFolder(for: agent) else { return }
        let accessed = folder.startAccessingSecurityScopedResource()
        defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
        do {
            try AgentSkill.uninstall(from: folder)
        } catch {
            throw CommandLineInstaller.Failure.remove(error.localizedDescription)
        }
        UserDefaults.standard.removeObject(forKey: bookmarkKey(agent))
        log.notice("Removed the agent skill", context: ["agent": agent.rawValue, "folder": folder.path])
    }

    /// Opens right on the agent's skills folder, so the click is a
    /// confirmation. A skills folder that does not exist yet opens on the
    /// nearest folder above it — the agent's own, as Settings offers only the
    /// agents on this Mac — and the install makes the rest.
    private static func chooseFolder(for agent: AgentSkillAgent) throws -> URL {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.showsHiddenFiles = true
        panel.prompt = String(localized: .commandLineInstallHere)
        var start = agent.skillsFolder
        while !FileManager.default.fileExists(atPath: start.path), start.path != "/" {
            start = start.deletingLastPathComponent()
        }
        panel.directoryURL = start
        panel.message = String(localized: .commandLineAgentSkillsFolder(agent.displayName, agent.displayPath))
        guard panel.runModal() == .OK, let chosen = panel.url else { throw CommandLineInstaller.Failure.cancelled }
        return chosen
    }
}
