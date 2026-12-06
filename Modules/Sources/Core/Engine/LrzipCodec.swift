//
//  LrzipCodec.swift
//  Modules
//
//  lrzip, Con Kolivas's long-range compressor: what a .lrz file is. lrzip has
//  no library, and its code ends the process on any error, so MacPacker runs
//  lrzip's own program — built from the vendored source, shipped inside the
//  app — as a process of its own: a damaged file ends that process, never
//  MacPacker's. The app sandbox it runs in is the app's.
//

import Foundation
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "engine")

enum LrzipCodec: FileCodec {
    /// The vendored lrzip's, which a test checks against its source.
    static let version = "0.7.3"
    static let tarAliases: Set<String> = ["tlrz"]

    /// The lrzip program: in the app, beside its own executable. The Finder
    /// and Quick Look extensions have none. Tests point it at the one
    /// `swift build` made.
    nonisolated(unsafe) static var helper: URL? = Bundle.main.url(forAuxiliaryExecutable: "lrzip")

    static func decode(_ source: URL, to destination: URL?, progress: StreamProgress? = nil) throws {
        if let destination {
            try run(["-d", "-f", "-o", destination.path, source.path], decoding: source, writing: destination, progress)
        } else {
            // lrzip keeps what it decodes in a file of its own, in TMPDIR, to
            // look back into: testing needs the space unpacking does
            try run(["-t", source.path], decoding: source, writing: nil, progress)
        }
    }

    static func encode(_ source: URL, to destination: URL, level: Int, progress: StreamProgress? = nil) throws {
        // lrzip's levels are 1 to 9, as the save options' are
        let level = min(max(level, 1), 9)
        try run(["-f", "-L", "\(level)", "-o", destination.path, source.path], encoding: source, writing: destination, progress)
    }

    private static func run(
        _ arguments: [String], decoding input: URL, writing output: URL?, _ progress: StreamProgress?
    ) throws {
        try run(arguments, reading: input, decoding: true, writing: output, progress)
    }

    private static func run(
        _ arguments: [String], encoding input: URL, writing output: URL?, _ progress: StreamProgress?
    ) throws {
        try run(arguments, reading: input, decoding: false, writing: output, progress)
    }

    /// Runs lrzip with `arguments` to its end. Its progress, the percentage it
    /// prints as it goes, is reported as bytes of `input`; `progress` returning
    /// `false` ends it, and lrzip removes what it wrote. What it wrote to
    /// `output` is removed when it fails.
    private static func run(
        _ arguments: [String], reading input: URL, decoding: Bool, writing output: URL?, _ progress: StreamProgress?
    ) throws {
        guard let helper else {
            log.error("The lrzip helper is missing")
            throw StreamCodecError.library("the lrzip helper is missing")
        }
        let size = UInt64((try? input.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let process = Process()
        process.executableURL = helper
        process.arguments = arguments
        // its defaults, not a lrzip.conf it finds in a home folder
        process.environment = ["LRZIP": "NOCONFIG", "TMPDIR": FileManager.default.temporaryDirectory.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        try process.run()

        // what it said last, for the log and to tell damage apart
        var said = ""
        var stopped = false
        let reader = pipe.fileHandleForReading
        while case let data = reader.availableData, !data.isEmpty {
            let text = String(decoding: data, as: UTF8.self)
            said = String((said + text).suffix(4000))
            guard !stopped, let progress, let percent = lastPercent(in: text) else { continue }
            if !progress(size * UInt64(percent) / 100, size) {
                stopped = true
                process.terminate()
            }
        }
        process.waitUntilExit()
        if process.terminationStatus == 0 && !stopped { return }

        if let output { try? FileManager.default.removeItem(at: output) }
        if stopped { throw StreamCodecError.cancelled }
        let lines = said.split(whereSeparator: { $0 == "\n" || $0 == "\r" })
        log.notice("lrzip failed", context: [
            "file": input.lastPathComponent, "status": "\(process.terminationStatus)",
            "said": lines.suffix(3).joined(separator: " | ")
        ])
        // what lrzip says, as its strerror and its own messages put it
        if said.contains("No space left") { throw CocoaError(.fileWriteOutOfSpace) }
        // a crash, not the file
        if process.terminationReason == .uncaughtSignal || !decoding {
            throw StreamCodecError.library(String(lines.last ?? "lrzip ended with \(process.terminationStatus)"))
        }
        // asked for on stdin, which is empty
        if said.contains("passphrase") { throw StreamCodecError.locked }
        if said.contains("MD5 CHECK FAILED") || said.contains("Stored:") { throw StreamCodecError.damaged(.checksum) }
        if said.contains("Partial read") || said.contains("Failed to read") { throw StreamCodecError.damaged(.endsEarly) }
        throw StreamCodecError.damaged(.other)
    }

    /// The percentage the last line in `text` begins with: `Total: 42%` as it
    /// compresses, ` 42%  1.00 / 2.00 MB` as it decompresses.
    private static func lastPercent(in text: String) -> Int? {
        let line = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).last { $0.contains("%") }
        return line?.firstMatch(of: /(\d{1,3})%/).flatMap { Int($0.1) }.map { min($0, 100) }
    }
}
