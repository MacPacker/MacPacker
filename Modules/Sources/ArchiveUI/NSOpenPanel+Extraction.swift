//
//  NSOpenPanel+Extraction.swift
//  Modules
//
//  The panel that asks where to extract to, for the app and for Quick Look
//  alike. Each caller shows it its own way: a panel of its own in the archive
//  window, a sheet in Quick Look, a panel in front of Finder.
//

import AppKit

extension NSOpenPanel {
    /// Asks for the folder to extract into, a new one if need be.
    public static func extractionFolder() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "commonExtract", defaultValue: "Extract", bundle: .main)
        return panel
    }

    /// Shows ``extractionFolder()`` on its own and hands over the folder chosen.
    public static func chooseExtractionFolder(_ chosen: @escaping @MainActor (URL) -> Void) {
        let panel = extractionFolder()
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                chosen(url)
            }
        }
    }
}
