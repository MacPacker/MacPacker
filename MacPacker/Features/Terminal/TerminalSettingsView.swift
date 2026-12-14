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
    @State private var installedBy: String? = CLIInstaller.installedByVersion
    @State private var homebrewTool: URL? = CommandLineTool.homebrewInstall()
    @State private var skillFolders: [AgentSkillAgent: URL] = Self.installedSkillFolders()
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 8) {
            row(Text(.terminalCommandLineTool)) {
                HStack {
                    if homebrewTool != nil {
                        // Homebrew's to update and remove: an install of ours
                        // would only get in its way
                        Text(.terminalManagedByHomebrew).foregroundStyle(.secondary)
                    } else if toolFolder == nil {
                        Button { run { try await CLIInstaller.install(reusingLocation: false) } } label: {
                            Text(.terminalInstall)
                        }
                    } else {
                        let update = Button { run { try await CLIInstaller.install(startingIn: toolFolder) } } label: {
                            Text(.terminalUpdate)
                        }
                        // MacPacker was updated since it installed the tool:
                        // the button says so, not a sentence
                        if let installedBy, installedBy != CLIInstaller.appVersion {
                            update.buttonStyle(.borderedProminent)
                        } else {
                            update
                        }
                        Button { run { try CLIInstaller.uninstall(startingIn: toolFolder) } } label: {
                            Text(.terminalUninstall)
                        }
                    }
                    if isWorking { ProgressView().controlSize(.small) }
                }
                if let tool = homebrewTool ?? toolFolder?.appendingPathComponent(CLIInstaller.toolName) {
                    pathBox(tool)
                }
            }

            Divider()

            row(Text(.terminalAgentSkill)) {
                ForEach(AgentSkillAgent.allCases) { agent in
                    agentRow(agent)
                }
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
    // name or the buttons' titles
    private func row<Content: View>(_ label: Text, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline) {
            label.frame(width: 160, alignment: .trailing)
            VStack(alignment: .leading, spacing: 4) { content() }
                .frame(width: 400, alignment: .leading)
        }
    }

    /// What is installed where, as Helm shows its tool: the path alone,
    /// monospaced in a box, `~/` for the home folder.
    private func pathBox(_ url: URL) -> some View {
        Text(verbatim: CommandLineTool.displayPath(url, home: FileManager.realHome))
            .font(.system(.subheadline, design: .monospaced))
            .textSelection(.enabled)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
    }

    /// Every agent MacPacker knows; one that is not on this Mac is greyed out,
    /// as it has no folder to put the skill in. Until the skill is installed,
    /// the row shows the folder it goes in.
    private func agentRow(_ agent: AgentSkillAgent) -> some View {
        let skillFolder = skillFolders[agent]
        let onThisMac = agent.isInstalled
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: agent.displayName).fontWeight(.medium)
                    .foregroundStyle(onThisMac ? Color.primary : Color.secondary)
                if let skillFolder {
                    pathBox(skillFolder.appendingPathComponent(AgentSkill.name))
                } else {
                    Text(verbatim: agent.displayPath)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if skillFolder == nil {
                Button { run { try SkillInstaller.install(for: agent) } } label: { Text(.terminalInstall) }
            } else {
                Button { run { try SkillInstaller.install(for: agent) } } label: { Text(.terminalUpdate) }
                Button { run { try SkillInstaller.uninstall(for: agent) } } label: { Text(.terminalUninstall) }
            }
        }
        .disabled(!onThisMac)
        .padding(.vertical, 3)
    }

    private static func installedSkillFolders() -> [AgentSkillAgent: URL] {
        Dictionary(uniqueKeysWithValues: AgentSkillAgent.allCases.compactMap { agent in
            SkillInstaller.installedFolder(for: agent).map { (agent, $0) }
        })
    }

    // MARK: Actions

    private func refresh() {
        toolFolder = CLIInstaller.installedFolder ?? CLIInstaller.foundFolder
        installedBy = CLIInstaller.installedByVersion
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
