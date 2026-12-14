//
//  TerminalSettingsView.swift
//  MacPacker
//
//  Settings ▸ CLI: installs the `macpacker` command-line tool and the
//  agent skill that teaches AI agents to use it.
//

import Core
import SwiftUI

struct TerminalSettingsView: View {
    /// Where the tool is: the folder this MacPacker installed it into, or one
    /// with a copy it does not remember installing
    @State private var toolFolder: URL? = CLIInstaller.installedFolder ?? CLIInstaller.foundFolder
    @State private var toolVersion: String? = CLIInstaller.installedVersion
    @State private var homebrewTool: URL? = CommandLineTool.homebrewInstall()
    @State private var skillFolders: [String: URL] = Self.installedSkillFolders()
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 8) {
            row(Text(.terminalCommandLineTool)) {
                if let homebrewTool {
                    // Homebrew's to update and remove: an install of ours
                    // would only get in its way
                    status(Text(.terminalInstalledWithHomebrew(shown(homebrewTool))))
                    note(Text(.terminalHomebrewHint))
                } else {
                    HStack {
                        if toolFolder == nil {
                            Button { run { try await CLIInstaller.install(reusingLocation: false) } } label: {
                                Text(.terminalInstall)
                            }
                        } else {
                            Button { run { try await CLIInstaller.install(startingIn: toolFolder) } } label: {
                                Text(.terminalUpdate)
                            }
                            Button { run { try CLIInstaller.uninstall(startingIn: toolFolder) } } label: {
                                Text(.terminalUninstall)
                            }
                        }
                        if isWorking { ProgressView().controlSize(.small) }
                    }
                    status(toolFolder.map { folder in
                        Text(.terminalInstalledIn(shown(folder.appendingPathComponent(CLIInstaller.toolName))))
                    })
                    if let toolVersion, toolVersion != CLIInstaller.appVersion {
                        note(Text(.terminalUpdateAvailable(toolVersion, CLIInstaller.appVersion)))
                    }
                }
            }

            Divider()

            row(Text(.terminalAgentSkill)) {
                ForEach(AgentSkillAgent.allCases) { agent in
                    agentRow(agent)
                }
                HStack {
                    let custom = skillFolders["custom"]
                    Button { run { try SkillInstaller.install(for: nil) } } label: {
                        Text(custom == nil ? .terminalChooseCustomFolder : .terminalReinstallCustom)
                    }
                    if custom != nil {
                        Button { run { try SkillInstaller.uninstall(for: nil) } } label: { Text(.terminalUninstall) }
                    }
                }
                .padding(.top, 4)
                status(skillFolders["custom"].map { Text(.terminalInstalledIn(shown($0.appendingPathComponent(AgentSkill.name)))) },
                       hideWhenMissing: true)
                note(Text(.terminalSkillHint))
            }

            if let errorMessage {
                Divider()
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // one install at a time: a second panel would open over the first
        .disabled(isWorking)
        .padding()
        // brew and the agents install outside the app
        .onAppear(perform: refresh)
    }

    // MARK: Layout, as on the Extensions tab

    // the label on the baseline of the first line beside it: an agent's
    // name, a status or the buttons' titles
    private func row<Content: View>(_ label: Text, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline) {
            label.frame(width: 160, alignment: .trailing)
            VStack(alignment: .leading, spacing: 4) { content() }
                .frame(width: 400, alignment: .leading)
        }
    }

    @ViewBuilder
    private func status(_ installed: Text?, hideWhenMissing: Bool = false) -> some View {
        if installed != nil || !hideWhenMissing {
        // the dot sits on the text's baseline, so the row's label lines up too
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Circle()
                .frame(width: 6, height: 6)
                .foregroundStyle(installed == nil ? Color.secondary : Color.green)
            (installed ?? Text(.terminalNotInstalled))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        }
    }

    /// `~/.claude/skills/macpacker`, as the agents' folders read.
    private func shown(_ url: URL) -> String {
        CommandLineTool.displayPath(url, home: FileManager.realHome)
    }

    private func note(_ text: Text) -> some View {
        text.font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Every agent MacPacker knows; one that is not on this Mac is greyed out,
    /// as it has no folder to put the skill in.
    private func agentRow(_ agent: AgentSkillAgent) -> some View {
        let skillFolder = skillFolders[agent.rawValue]
        let onThisMac = agent.isInstalled
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: agent.displayName).fontWeight(.medium)
                    .foregroundStyle(onThisMac ? Color.primary : Color.secondary)
                Text(verbatim: skillFolder.map { shown($0.appendingPathComponent(AgentSkill.name)) } ?? agent.displayPath)
                    .font(.subheadline)
                    .foregroundStyle(skillFolder == nil ? Color.secondary : Color.green)
                    .textSelection(.enabled)
            }
            Spacer()
            if skillFolder == nil {
                Button { run { try SkillInstaller.install(for: agent) } } label: { Text(.terminalInstall) }
            } else {
                Button { run { try SkillInstaller.install(for: agent) } } label: { Text(.terminalReinstall) }
                Button { run { try SkillInstaller.uninstall(for: agent) } } label: { Text(.terminalUninstall) }
            }
        }
        .disabled(!onThisMac)
        .padding(.vertical, 3)
    }

    private static func installedSkillFolders() -> [String: URL] {
        var folders: [String: URL] = [:]
        for agent in AgentSkillAgent.allCases {
            folders[agent.rawValue] = SkillInstaller.installedFolder(for: agent)
        }
        folders["custom"] = SkillInstaller.installedFolder(for: nil)
        return folders
    }

    // MARK: Actions

    private func refresh() {
        toolFolder = CLIInstaller.installedFolder ?? CLIInstaller.foundFolder
        toolVersion = CLIInstaller.installedVersion
        homebrewTool = CommandLineTool.homebrewInstall()
        skillFolders = Self.installedSkillFolders()
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        errorMessage = nil
        isWorking = true
        Task { @MainActor in
            defer {
                isWorking = false
                refresh()
            }
            do {
                try await action()
            } catch let failure as CLIInstaller.Failure {
                errorMessage = failure.errorDescription
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
