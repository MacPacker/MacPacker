//
//  LrzipCodec.swift
//  Modules
//
//  lrzip, Con Kolivas's long-range compressor: what a .lrz file is. lrzip has
//  no library, and its code ends the process on any error, so MacPacker runs
//  lrzip's own programs — built from the vendored sources, shipped inside the
//  app — as processes of their own: a damaged file ends that process, never
//  MacPacker's. lrzip 0.7.3 reads every lrzip file but what `lrzip -l` wrote,
//  as LZO is left out for now (CLrzip/nolzo.c), and writes 0.7 ones; lrzip
//  0.660 writes the 0.6 files older lrzip versions read. The app sandbox they
//  run in is the app's.
//

import Foundation
import Swift7zip
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "engine")

enum LrzipCodec: FileCodec {
    /// The size lrzip stores in its header, after `LRZI` and the version:
    /// none when it wrote from a pipe, and in a locked file, where its byte 22
    /// says so, the salt stands there instead.
    static func unpackedSize(of source: URL) -> Int64? {
        guard let file = try? FileHandle(forReadingFrom: source) else { return nil }
        defer { try? file.close() }
        guard let header = try? file.read(upToCount: 24), header.count == 24,
              header.prefix(4) == Data("LRZI".utf8), header[header.startIndex + 22] == 0 else { return nil }
        let size = header.littleEndian64(at: 6)
        return size == 0 ? nil : Int64(clamping: size)
    }

    /// The vendored lrzip's, which a test checks against its source.
    static let version = "0.7.3"
    static let tarAliases: Set<String> = ["tlrz"]

    /// The lrzip program: in the app, beside its own executable; in the
    /// command-line tool, built into it (scripts/build-command-line-tool.sh) —
    /// first, so that a tool installed beside Homebrew's lrzip doesn't run
    /// that one. The Finder and Quick Look extensions have none. Tests point it
    /// at the one `swift build` made.
    nonisolated(unsafe) static var helper: URL? = EmbeddedSection.program("lrzip", section: "__mp_lrzip")
        ?? Bundle.main.url(forAuxiliaryExecutable: "lrzip")
    /// lrzip 0.660's program, beside it: it writes the files older lrzip
    /// versions read, and only writes, as it can't decompress on macOS
    /// (upstream 0a20786, first released in 0.7.2).
    nonisolated(unsafe) static var helper06: URL? = EmbeddedSection.program("lrzip06", section: "__mp_lrzip06")
        ?? Bundle.main.url(forAuxiliaryExecutable: "lrzip06")
    /// lrzip 0.660's, which a test checks against its source.
    static let version06 = "0.660"

    static func decode(_ source: URL, to destination: URL?, progress: StreamProgress? = nil) throws {
        if let destination {
            try run(helper, ["-d", "-f", "-o", destination.path, source.path],
                    reading: source, decoding: true, writing: destination, progress)
        } else {
            // lrzip keeps what it decodes in a file of its own, in TMPDIR, to
            // look back into: testing needs the space unpacking does
            try run(helper, ["-t", source.path], reading: source, decoding: true, writing: nil, progress)
        }
    }

    /// Writes an lrzip 0.6 file, the default.
    static func encode(_ source: URL, to destination: URL, level: Int, progress: StreamProgress? = nil) throws {
        try encode(source, to: destination, level: level, version: .v06, progress: progress)
    }

    /// Writes the file with the lrzip `version` names.
    static func encode(
        _ source: URL, to destination: URL, level: Int, version: CompressionOptions.LrzipVersion,
        progress: StreamProgress? = nil
    ) throws {
        // lrzip's levels are 1 to 9, as the save options' are
        let level = min(max(level, 1), 9)
        try run(version == .v06 ? helper06 : helper, ["-f", "-L", "\(level)", "-o", destination.path, source.path],
                reading: source, decoding: false, writing: destination, progress)
    }

    /// Runs the lrzip `program` with `arguments` to its end. Its progress, the percentage it
    /// prints as it goes, is reported as bytes of `input`; `progress` returning
    /// `false` ends it, and lrzip removes what it wrote. What it wrote to
    /// `output` is removed when it fails.
    private static func run(
        _ program: URL?, _ arguments: [String], reading input: URL, decoding: Bool, writing output: URL?,
        _ progress: StreamProgress?
    ) throws {
        guard let program else {
            log.error("An lrzip program is missing", context: ["decoding": "\(decoding)"])
            throw StreamCodecError.library("the lrzip program is missing")
        }
        let size = UInt64((try? input.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let process = Process()
        process.executableURL = program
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
            if !progress(size.scaled(UInt64(percent), of: 100), size) {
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
        // what `lrzip -l` wrote: nolzo.c says so
        if said.contains("has no LZO") { throw StreamCodecError.unsupportedMethod("LZO") }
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
