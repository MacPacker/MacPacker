//
//  SevenZipSyntax.swift
//  macpacker
//
//  Lets the 7-Zip forms people already type work as they are:
//
//      7z x archive.7z -oOut -pSecret -y        → macpacker extract … --output Out --password Secret --yes
//      7z x archive.7z docs/a.txt                → macpacker extract … archive.7z --entry docs/a.txt
//      7z a -tzip -mx=9 backup.zip Documents     → macpacker create --format zip --level 9 …
//      7z l archive.rar / 7z t archive.zip       → macpacker list / test
//
//  7-Zip glues values to its switches (-oDIR, -pPW, -mx9), which no regular
//  parser reads, so they are rewritten before parsing. Only the switches with
//  a MacPacker meaning are mapped; anything else is left for the parser to
//  reject with a clear message.
//

import Foundation

enum SevenZipSyntax {
    /// 7-Zip's one-letter commands.
    static let commands: [String: String] = [
        "a": "create",
        "x": "extract",
        "e": "extract",   // 7z e drops the paths; see `--flat`
        "l": "list",
        "t": "test",
        "d": "delete",
        "i": "formats",   // 7z i lists the supported formats
    ]

    static func rewrite(_ args: [String]) -> [String] {
        guard let first = args.first else { return args }
        var out: [String] = []
        var rest = args[...]
        let sevenZipForm = commands[first] != nil
        if let command = commands[first] {
            out.append(command)
            if first == "e" { out.append("--flat") }
            // 7z x puts the entries straight into the output folder; so does
            // MacPacker's x. A later --smart still wins.
            if first == "x" { out.append("--no-smart") }
            rest = args.dropFirst()
        }
        var afterDoubleDash = false
        for (offset, arg) in rest.enumerated() {
            if afterDoubleDash || arg == "--" {
                afterDoubleDash = true
                out.append(arg)
                continue
            }
            // 7z's bare -p asks for the password; MacPacker's -p takes one. In
            // 7z's form it is 7z's, wherever it is: `7z a -p backup.7z docs`.
            // In MacPacker's, a bare -p at the end can only mean the first.
            if arg == "-p", sevenZipForm || offset == rest.count - 1 {
                out.append("--ask-password")
                continue
            }
            out.append(contentsOf: rewriteSwitch(arg))
        }
        return first == "x" ? [out[0]] + entriesAfterTheArchive(Array(out.dropFirst())) : out
    }

    /// extract's options that take the next argument as their value.
    private static let extractValueOptions: Set<String> = ["--output", "-o", "--entry", "-i", "--password", "-p", "--engine"]

    /// 7z x reads what follows the archive as entries to extract:
    /// `x a.zip docs/a.txt` extracts docs/a.txt alone.
    static func entriesAfterTheArchive(_ args: [String]) -> [String] {
        var out: [String] = []
        var archiveSeen = false, valueNext = false, afterDoubleDash = false
        for arg in args {
            if afterDoubleDash || arg == "--" {
                afterDoubleDash = true
            } else if valueNext {
                valueNext = false
            } else if arg.hasPrefix("-") {
                valueNext = extractValueOptions.contains(arg)
            } else {
                if archiveSeen { out.append("--entry") }
                archiveSeen = true
            }
            out.append(arg)
        }
        return out
    }

    /// One 7-Zip switch into MacPacker options; anything else unchanged.
    static func rewriteSwitch(_ arg: String) -> [String] {
        // long options and plain values are never 7-Zip switches
        guard arg.hasPrefix("-"), !arg.hasPrefix("--"), arg.count > 1 else { return [arg] }
        let body = String(arg.dropFirst())

        switch body {
        case "y": return ["--yes"]
        case "r": return []                  // MacPacker always recurses into folders
        case "bd": return ["--no-progress"]
        case "slt": return ["--details"]
        case "mhe=on", "mhe": return ["--encrypt-names"]
        case "ms=on": return ["--solid"]
        case "ms=off": return ["--no-solid"]
        default: break
        }
        // glued values: -oDIR -pPW -tFMT -vSIZE
        if body.count > 1, let switchChar = body.first {
            let value = String(body.dropFirst())
            switch switchChar {
            case "o": return ["--output", value]
            case "p": return ["--password", value]
            case "t": return ["--format", value]
            case "v": return ["--volume-size", value]
            default: break
            }
        }
        // -mx9, -mx=9, -mm=LZMA2, -mem=AES256, -md=64m
        if body.hasPrefix("m") {
            let setting = body.dropFirst()
            let parts = setting.split(separator: "=", maxSplits: 1).map(String.init)
            let key = parts.first?.lowercased() ?? ""
            let value = parts.count > 1 ? parts[1] : nil
            if key.hasPrefix("x"), value == nil, key.count > 1 {
                return ["--level", String(key.dropFirst())]
            }
            switch (key, value) {
            case ("x", let level?): return ["--level", level]
            case ("m", let method?), ("0", let method?): return ["--method", method.lowercased()]
            case ("em", let encryption?): return ["--encryption", encryption.lowercased()]
            case ("d", let size?): return ["--dictionary", size]
            case ("fb", let size?): return ["--word-size", size]
            default: break
            }
        }
        return [arg]
    }
}
