//
//  Tool.swift
//  MacPackerCommandLineTests
//
//  The built `macpacker`, run the way an agent or a script runs it: in a
//  folder of its own, with a home of its own, and no terminal.
//

import Foundation
import Testing

final class Tool {
    private final class Marker {}

    /// `swift test` builds the tool next to the test bundle.
    static let binary = Bundle(for: Marker.self).bundleURL.deletingLastPathComponent().appending(component: "macpacker")

    /// The archives every clone has: smoke.zip, .7z, .tar.gz, .tar.bz2 and
    /// .tar.lz4, each holding `folder/README.md` and `hello world.txt`.
    static let smoke = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "CoreTests/SmokeArchives", directoryHint: .isDirectory)

    static func smoke(_ ext: String) -> String { smoke.appending(component: "smoke.\(ext)").path }

    struct Result {
        let code: Int32
        let out: String
        let err: String
    }

    let root: URL
    /// Where it runs.
    let work: URL
    let home: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appending(component: "macpacker-tool-\(UUID().uuidString)", directoryHint: .isDirectory)
        work = root.appending(component: "work", directoryHint: .isDirectory)
        home = root.appending(component: "home", directoryHint: .isDirectory)
        for folder in [work, home] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    func url(_ path: String) -> URL { work.appending(path: path) }

    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: url(path).path) }

    func text(_ path: String) -> String? { try? String(contentsOf: url(path), encoding: .utf8) }

    @discardableResult
    func write(_ path: String, _ text: String) throws -> URL {
        let file = url(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        return file
    }

    /// The first bytes of a file: what kind of archive it really is.
    func magic(_ path: String) -> String {
        let data = (try? FileHandle(forReadingFrom: url(path)).read(upToCount: 4)) ?? Data()
        return data.map { String(format: "%02x", $0) }.joined()
    }

    static let zipMagic = "504b0304"
    static let sevenZipMagic = "377abcaf"

    func process(_ args: [String], env: [String: String] = [:]) -> Process {
        let process = Process()
        process.executableURL = Self.binary
        process.arguments = args
        process.currentDirectoryURL = work
        var environment = ProcessInfo.processInfo.environment
        environment["MACPACKER_PASSWORD"] = nil
        environment["HOME"] = home.path
        environment["CFFIXED_USER_HOME"] = home.path
        for (key, value) in env { environment[key] = value }
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        return process
    }

    @discardableResult
    func run(_ args: String..., env: [String: String] = [:]) throws -> Result {
        try run(args, env: env)
    }

    @discardableResult
    func run(_ args: [String], env: [String: String] = [:]) throws -> Result {
        try finish(process(args, env: env)) { try $0.run() }
    }

    /// Runs `process` with its output in files: a pipe that fills up stops it.
    func finish(_ process: Process, start: (Process) throws -> Void) throws -> Result {
        let id = UUID().uuidString
        let outURL = root.appending(component: "out-\(id)")
        let errURL = root.appending(component: "err-\(id)")
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        let out = try FileHandle(forWritingTo: outURL)
        let err = try FileHandle(forWritingTo: errURL)
        process.standardOutput = out
        process.standardError = err
        try start(process)
        process.waitUntilExit()
        try out.close()
        try err.close()
        return Result(
            code: process.terminationStatus,
            out: (try? String(contentsOf: outURL, encoding: .utf8)) ?? "",
            err: (try? String(contentsOf: errURL, encoding: .utf8)) ?? "")
    }

    /// Runs `args` with a terminal, through expect(1): each prompt waited for,
    /// then answered.
    func runWithTerminal(_ args: [String], answers: [(prompt: String, reply: String)]) throws -> Result {
        func quoted(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "$", with: "\\$") + "\""
        }
        var script = "set timeout 20\nspawn " + ([Self.binary.path] + args).map(quoted).joined(separator: " ") + "\n"
        for answer in answers {
            script += "expect -exact \(quoted(answer.prompt))\nsend -- \(quoted(answer.reply + "\r"))\n"
        }
        script += "expect eof\nlassign [wait] pid spawnid failed code\nexit $code\n"
        let process = process([])
        process.executableURL = URL(fileURLWithPath: "/usr/bin/expect")
        process.arguments = ["-c", script]
        return try finish(process) { try $0.run() }
    }
}
