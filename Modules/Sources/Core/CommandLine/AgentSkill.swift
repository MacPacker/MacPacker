//
//  AgentSkill.swift
//  Core
//
//  The agent skill that teaches AI agents the `macpacker` command: which
//  agents read skills from where, and putting the skill into a skills folder
//  or taking it out. Settings ▸ CLI and `macpacker skill` both go through
//  here; only how they get to a folder differs (the app asks with a panel).
//

import Foundation

/// An AI agent whose skills folder MacPacker knows.
public enum AgentSkillAgent: String, CaseIterable, Identifiable, Sendable {
    /// The shared folder of the open skills format; `npx skills -g` installs
    /// here. Codex reads it (its own `~/.codex/skills` is deprecated), and so
    /// do both parts of Grok Build, formerly Cursor, whose `~/.cursor/skills`
    /// only its desktop app reads.
    case general
    /// Reads only its own folder.
    case claude

    public var id: String { rawValue }

    /// The agent's name. The app shows its own translated words for `general`.
    public var name: String {
        switch self {
        case .general: "General agents"
        case .claude: "Claude Code"
        }
    }

    /// Where the agent reads skills from, relative to the home folder.
    public var skillsPath: String {
        switch self {
        case .general: ".agents/skills"
        case .claude: ".claude/skills"
        }
    }

    public func skillsFolder(home: URL) -> URL {
        home.appendingPathComponent(skillsPath, isDirectory: true)
    }

    /// Whether the agent is on this Mac: Claude Code makes ~/.claude when it
    /// first runs. The shared ~/.agents is no one agent's, so `general`
    /// always is.
    public func isInstalled(home: URL) -> Bool {
        self == .general
            || FileManager.default.fileExists(atPath: skillsFolder(home: home).deletingLastPathComponent().path)
    }
}

public enum AgentSkill {
    /// The skill's folder inside a skills folder.
    public static let name = "macpacker"
    static let fileName = "SKILL.md"

    /// The line every skill MacPacker writes holds (MacPackerSkill.md): a
    /// SKILL.md without it is the user's own. Keep it.
    public static let marker = "<!-- Installed by MacPacker, which updates and removes this file. -->"

    public enum Failure: LocalizedError, Equatable {
        /// What is called `macpacker` in the skills folder is not the skill:
        /// a file, a folder holding more than it, or a skill of the user's own.
        /// The name is matched without case on most Macs, so a project folder
        /// `MacPacker` counts.
        case notTheSkill(URL)

        public var errorDescription: String? {
            switch self {
            case .notTheSkill(let url): "\(url.path) is not MacPacker's skill"
            }
        }
    }

    public static func file(in skillsFolder: URL) -> URL {
        skillsFolder.appendingPathComponent(name, isDirectory: true).appendingPathComponent(fileName)
    }

    public static func isInstalled(in skillsFolder: URL) -> Bool {
        FileManager.default.fileExists(atPath: file(in: skillsFolder).path)
    }

    /// Writes `skill` as `skillsFolder/macpacker/SKILL.md`, making the folders
    /// that are missing. A `macpacker` there that holds anything but a skill
    /// MacPacker wrote is left as it is, and the install refused.
    @discardableResult
    public static func install(_ skill: Data, into skillsFolder: URL) throws -> URL {
        let folder = skillsFolder.appendingPathComponent(name, isDirectory: true)
        try requireOnlyOurSkill(in: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(fileName)
        try skill.write(to: target, options: .atomic)
        return target
    }

    /// Removes the skill from `skillsFolder`, but only while its folder holds
    /// a skill MacPacker wrote and nothing else: the file, then the folder once
    /// it is empty. Returns whether there was a skill to remove.
    @discardableResult
    public static func uninstall(from skillsFolder: URL) throws -> Bool {
        guard isInstalled(in: skillsFolder) else { return false }
        let folder = skillsFolder.appendingPathComponent(name, isDirectory: true)
        try requireOnlyOurSkill(in: folder)
        try FileManager.default.removeItem(at: folder.appendingPathComponent(fileName))
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(".DS_Store"))
        rmdir(folder.path)
        return true
    }

    /// The skills folder to install into for `agent`, given the folder the user
    /// chose in a panel that opened on it, or — while it does not exist yet — on
    /// the nearest folder above it: that folder itself, or one above it up to
    /// home, which then holds the path still to be made. Any other folder is
    /// not where the agent looks: `nil`.
    public static func skillsFolder(for agent: AgentSkillAgent, chosen: URL, home: URL) -> URL? {
        func components(_ url: URL) -> [String] { url.resolvingSymlinksInPath().standardizedFileURL.pathComponents }
        let expected = components(agent.skillsFolder(home: home))
        let picked = components(chosen)
        guard picked.count >= components(home).count,
              picked.count <= expected.count,
              Array(expected.prefix(picked.count)) == picked
        else { return nil }
        return agent.skillsFolder(home: home).resolvingSymlinksInPath().standardizedFileURL
    }

    /// Nothing at `folder`, or a folder holding a skill MacPacker wrote alone.
    private static func requireOnlyOurSkill(in folder: URL) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) else { return }
        guard isDirectory.boolValue else { throw Failure.notTheSkill(folder) }
        let contents = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        // Finder leaves a .DS_Store in a folder it has shown
        guard contents.allSatisfy({ $0 == fileName || $0 == ".DS_Store" }) else {
            throw Failure.notTheSkill(folder)
        }
        // a file, not a folder by that name, and ours, not the user's own skill
        guard !contents.contains(fileName)
                || (try? String(contentsOf: folder.appendingPathComponent(fileName), encoding: .utf8))?.contains(marker) == true else {
            throw Failure.notTheSkill(folder)
        }
    }
}
