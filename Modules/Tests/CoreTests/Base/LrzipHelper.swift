//
//  LrzipHelper.swift
//  Modules
//
//  The lrzip program `swift build` makes from the vendored source: the app
//  carries its own copy inside its bundle, a test run finds this one beside
//  the test bundle. Given to the lrzip engine once, on first use.
//

import Foundation
import Testing
@testable import Core

let builtLrzip: URL? = {
    var folder = Bundle.module.bundleURL
    for _ in 0..<6 {
        folder.deleteLastPathComponent()
        let candidate = folder.appendingPathComponent("lrzip")
        if FileManager.default.isExecutableFile(atPath: candidate.path) {
            LrzipCodec.helper = candidate
            return candidate
        }
    }
    return nil
}()

/// Runs the built lrzip program with `arguments`, its own settings only.
@discardableResult
func lrzip(_ arguments: [String], sourceLocation: SourceLocation = #_sourceLocation) throws -> String {
    let tool = try #require(builtLrzip, "no lrzip program beside the test bundle", sourceLocation: sourceLocation)
    let process = Process()
    process.executableURL = tool
    process.arguments = arguments
    process.environment = ["LRZIP": "NOCONFIG"]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    #expect(process.terminationStatus == 0, "lrzip \(arguments.joined(separator: " ")): \(output)",
            sourceLocation: sourceLocation)
    return output
}
