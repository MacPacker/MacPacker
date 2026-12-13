//
//  Skill.swift
//  macpacker
//
//  `macpacker skill install`: writes the agent skill that teaches AI agents
//  this command into their skills folders. The tool is not sandboxed, so it
//  needs no folder grants — the app's Settings ▸ AI & CLI does the same with
//  a panel per folder.
//

import ArgumentParser
import Core
import Foundation

struct Skill: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Install the macpacker skill for AI agents (Claude Code, Codex, Cursor, …).",
        subcommands: [Install.self, Uninstall.self, Show.self],
        defaultSubcommand: Show.self)

    static var text: Data {
        get throws {
            guard let data = EmbeddedSection.data(segment: "__TEXT", section: "__mp_skill") else {
                throw CLIFailure(message: "This build carries no skill.")
            }
            return data
        }
    }

    static func folders(agents: [String], path: String?) throws -> [(name: String, folder: URL)] {
        if let path { return [("custom", URL(commandLinePath: path))] }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let wanted = agents.isEmpty ? ["detected"] : agents.map { $0.lowercased() }
        let known = Set(AgentSkillAgent.allCases.map(\.id) + ["all", "detected"])
        if let unknown = wanted.first(where: { !known.contains($0) }) {
            throw CLIFailure(message: "Unknown agent '\(unknown)'. Use \(AgentSkillAgent.allCases.map(\.id).joined(separator: ", ")) or all.", code: ExitStatus.usage)
        }
        return AgentSkillAgent.allCases.compactMap { agent in
            let folder = agent.skillsFolder(home: home)
            // "detected": every agent whose folder (or its parent, ~/.cursor
            // and the like) is there; the shared ~/.agents always
            let detected = agent == .general
                || FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().path)
            let chosen = wanted.contains("all") || wanted.contains(agent.id) || (wanted.contains("detected") && detected)
            return chosen ? (agent.name, folder) : nil
        }
    }

    struct Install: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Write the skill into the agents' skills folders (default: every agent found on this Mac).")
        @Option(name: .customLong("agent"), help: ArgumentHelp("general, claude, codex, cursor or all. Repeatable.", valueName: "agent"))
        var agents: [String] = []
        @Option(help: ArgumentHelp("Any other skills folder.", valueName: "folder")) var path: String?

        func run() throws {
            let text = try Skill.text
            for (name, folder) in try Skill.folders(agents: agents, path: path) {
                let file = try AgentSkill.install(text, into: folder)
                print("\(name): \(file.path)")
            }
        }
    }

    struct Uninstall: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Remove the skill from the agents' skills folders (default: all).")
        @Option(name: .customLong("agent"), help: ArgumentHelp("general, claude, codex, cursor or all. Repeatable.", valueName: "agent"))
        var agents: [String] = ["all"]
        @Option(help: ArgumentHelp("Any other skills folder.", valueName: "folder")) var path: String?

        func run() throws {
            for (name, folder) in try Skill.folders(agents: agents, path: path) {
                if try AgentSkill.uninstall(from: folder) {
                    print("\(name): removed \(folder.appendingPathComponent(AgentSkill.name).path)")
                }
            }
        }
    }

    struct Show: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Print the skill (SKILL.md).")
        func run() throws {
            FileHandle.standardOutput.write(try Skill.text)
        }
    }
}
