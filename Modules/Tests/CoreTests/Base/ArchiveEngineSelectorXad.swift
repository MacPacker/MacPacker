//
//  ArchiveEngineSelectorXad.swift
//  Modules
//
//  Created by Stephan Arenswald on 11.12.25.
//

import Testing
import Foundation
@testable import Core

struct ArchiveEngineSelectorXad: ArchiveEngineSelectorProtocol {
    private let engine: ArchiveXadEngine

    init(preferredLanguages: [String] = Locale.preferredLanguages) {
        engine = ArchiveXadEngine(preferredLanguages: preferredLanguages)
    }
    
    func engine(for id: String) -> (any Core.ArchiveEngine)? {
        return engine
    }
    
    func engine(for type: Core.ArchiveEngineType) -> any Core.ArchiveEngine {
        return engine
    }
    
    func engineType(for id: String) -> Core.ArchiveEngineType? {
        return .xad
    }
}
