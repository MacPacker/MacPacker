//
//  LrzipHelper.swift
//  Modules
//
//  The lrzip programs `swift build` makes from the vendored sources: the app
//  carries its own copies inside its bundle, a test run finds these beside the
//  test bundle. Given to the lrzip engine once, on first use: 0.7.3, which
//  reads every lrzip file and writes 0.7 ones, and 0.660, which writes the 0.6
//  files older lrzip versions read.
//

import Foundation
import Testing
import Swift7zip
@testable import Core

let builtLrzip: URL? = {
    LrzipCodec.helper06 = builtProgram("lrzip06")
    LrzipCodec.helper = builtProgram("lrzip")
    return LrzipCodec.helper
}()

let builtLrzip06: URL? = {
    _ = builtLrzip
    return LrzipCodec.helper06
}()

private func builtProgram(_ name: String) -> URL? {
    var folder = Bundle.module.bundleURL
    for _ in 0..<6 {
        folder.deleteLastPathComponent()
        let candidate = folder.appendingPathComponent(name)
        if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
    }
    return nil
}

/// Runs a built lrzip program with `arguments`, its own settings only: 0.7.3,
/// or the one of `version`. Expects it to succeed, unless told it fails.
@discardableResult
func lrzip(
    _ arguments: [String], version: CompressionOptions.LrzipVersion = .v07, fails: Bool = false,
    sourceLocation: SourceLocation = #_sourceLocation
) throws -> String {
    let tool = try #require(version == .v07 ? builtLrzip : builtLrzip06,
                            "no lrzip \(version.rawValue) program beside the test bundle", sourceLocation: sourceLocation)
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
    #expect((process.terminationStatus == 0) != fails, "lrzip \(arguments.joined(separator: " ")): \(output)",
            sourceLocation: sourceLocation)
    return output
}

/// The lrzip version `file`'s header says wrote it: `0.6` or `0.7`.
func lrzipVersion(of file: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    let head = try handle.read(upToCount: 6) ?? Data()
    try #require(head.count == 6 && head.prefix(4) == Data("LRZI".utf8), "\(file.lastPathComponent) is no lrzip file")
    return "\(head[4]).\(head[5])"
}
