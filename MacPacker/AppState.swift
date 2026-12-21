//
//  AppState.swift
//  MacPacker
//
//  Created by Stephan Arenswald on 22.04.26.
//

import Core
import SwiftUI
import tb
#if !STORE
import Sparkle
#endif

private let log = tb.Logger(subsystem: "app.MacPacker", category: "lifecycle")

final class AppState: ObservableObject {
#if !STORE
    let updaterController: SPUStandardUpdaterController?
    /// Not in a preview, and not when a launch parameter switched them off.
    private let allowsUpdateChecks: Bool
#endif
    
    let catalog: ArchiveTypeCatalog
    let engineSelector: ArchiveEngineSelectorProtocol
    let archiveEngineConfigStore: ArchiveEngineConfigStore
    
    @Published var selectedSettingsTab: SettingsViewTab = .general

    /// The engine settings the QuickLook extension reads too, so a pick made
    /// here shows up in the preview. Only the app migrates the older, app-local
    /// settings into the shared store.
    private static func makeServices() -> ArchiveServices {
        ArchiveEngineConfigStore.migrateToSharedDefaults()
        return ArchiveServices(defaults: .macPackerShared)
    }

#if !STORE
    init(updaterController: SPUStandardUpdaterController? = nil, allowsUpdateChecks: Bool = false) {
        let services = AppState.makeServices()
        self.catalog = services.catalog
        self.archiveEngineConfigStore = services.configStore
        self.engineSelector = services.engineSelector

        self.updaterController = updaterController
        self.allowsUpdateChecks = allowsUpdateChecks
        log.notice("AppState ready (catalog + engine selector initialised)")
    }

    /// Starts the update checks; a second call does nothing. Not done at
    /// launch: only an app in use checks for updates, see
    /// `Launch.checksForUpdates`.
    func startUpdateChecks() {
        guard allowsUpdateChecks else { return }
        updaterController?.startUpdater()
    }
#else
    init() {
        let services = AppState.makeServices()
        self.catalog = services.catalog
        self.archiveEngineConfigStore = services.configStore
        self.engineSelector = services.engineSelector
        log.notice("AppState ready (catalog + engine selector initialised)")
    }
#endif
}
