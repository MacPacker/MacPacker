//
//  ArchiveEngineSelectorPinned.swift
//  Modules
//
//  One engine for every format, as a user who picked it in Settings has it.
//

import Foundation
@testable import Core

struct ArchiveEngineSelectorPinned: ArchiveEngineSelectorProtocol {
    let type: ArchiveEngineType

    func engine(for id: String) -> (any Core.ArchiveEngine)? { type.makeEngine() }
    func engine(for type: Core.ArchiveEngineType) -> any Core.ArchiveEngine { type.makeEngine() }
    func engineType(for id: String) -> Core.ArchiveEngineType? { type }
}
