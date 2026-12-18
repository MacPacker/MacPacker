//
//  SidebarSettingsView.swift
//  MacPacker
//

import AppKit
import Core
import SwiftUI

struct SidebarSettingsView: View {
    @AppStorage(Keys.showFavoritesSidebar) private var showSidebar = false
    @ObservedObject private var favorites = Favorites.shared
    @State private var selection: Set<URL> = []

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 12) {
            GridRow {
                Text(.settingsSidebarShow)
                    .frame(width: 200, alignment: .trailing)
                    .gridColumnAlignment(.trailing)
                Toggle(isOn: $showSidebar) { Text(.settingsSidebarShow) }
                    .labelsHidden()
            }

            Divider()

            GridRow {
                Text(.settingsSidebarStandardFolders)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(favorites.folders.standardURLs, id: \.self) { folder in
                        Toggle(isOn: Binding(
                            get: { favorites.folders.contains(folder) },
                            set: { enabled in
                                if enabled { favorites.folders.add(folder) }
                                else { favorites.folders.remove(folder) }
                            }
                        )) {
                            folderLabel(folder)
                        }
                    }
                }
            }

            GridRow {
                Text(.settingsSidebarOtherFolders)
                VStack(alignment: .leading, spacing: 6) {
                    otherFolders
                    Text(.settingsSidebarOrderHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 320, alignment: .leading)
            }
        }
        .toggleStyle(.checkbox)
        .padding()
    }

    private var otherFolders: some View {
        let folders = favorites.folders.otherURLs
        return VStack(spacing: 0) {
            List(folders, id: \.self, selection: $selection) { folder in
                folderLabel(folder)
            }
            .listStyle(.plain)
            .frame(height: 110)
            .onChange(of: folders) { _, folders in
                selection.formIntersection(folders)
            }

            Divider()
            HStack(spacing: 0) {
                Button {
                    favorites.chooseFolders(allowsMultipleSelection: true)
                } label: {
                    Label(.archiveSidebarAddFolder, systemImage: "plus")
                        .frame(width: 30, height: 24)
                        .contentShape(Rectangle())
                }
                .help(.archiveSidebarAddFolder)
                Divider()
                Button {
                    for folder in selection { favorites.folders.remove(folder) }
                    selection.removeAll()
                } label: {
                    Label(.archiveSidebarRemove, systemImage: "minus")
                        .frame(width: 30, height: 24)
                        .contentShape(Rectangle())
                }
                .help(.archiveSidebarRemove)
                .disabled(selection.isEmpty)
                Spacer()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .frame(height: 24)
        }
        .border(.separator)
    }

    private func folderLabel(_ folder: URL) -> some View {
        HStack(spacing: 6) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: folder.path))
                .resizable()
                .frame(width: 18, height: 18)
            Text(verbatim: FileManager.default.displayName(atPath: folder.path))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .help(folder.path)
    }
}

#Preview {
    SidebarSettingsView()
}
