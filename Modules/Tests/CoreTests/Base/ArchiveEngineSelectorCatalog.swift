//
//  ArchiveEngineSelectorCatalog.swift
//  Modules
//
//  The engines MacPacker starts with: each format's own, as the catalog says
//  — libarchive for a tar, lzlib for an lzip — with no Settings in the way.
//

import Foundation
@testable import Core

func catalogEngines(_ label: String = #function) -> ArchiveEngineSelector {
    _ = builtLrzip
    let catalog = ArchiveTypeCatalog()
    return ArchiveEngineSelector(
        catalog: catalog, configStore: ArchiveEngineConfigStore(catalog: catalog, defaults: isolatedDefaults(label)))
}
