//
//  CommandLineSyntax.swift
//  macpacker
//
//  MacPacker's short forms, rewritten into its long ones:
//
//      macpacker x archive.7z -oOut -pSecret -y       → extract … --output Out --password Secret --yes
//      macpacker x archive.7z docs/a.txt              → extract … --entry docs/a.txt
//      macpacker a -tzip -mx=9 backup.zip Documents   → create --format zip --level 9 …
//      macpacker l archive.rar, t archive.zip         → list, test
//      macpacker h file.iso                           → checksum
//
//  The syntax is MacPacker's own: 7-Zip's was the model, and it may part from
//  it. Values are glued to their switches (-oDIR, -pPW, -mx9), which
//  ArgumentParser does not read, so they are rewritten before parsing. What is
//  no short form is left for the parser to reject with a clear message.
//

import Foundation

enum CommandLineSyntax {
    /// The one-letter commands.
    static let commands: [String: String] = [
        "a": "create",
        "x": "extract",
        "e": "extract",   // without the paths; see `--flat`
        "l": "list",
        "t": "test",
        "d": "delete",
        "i": "formats",
        "h": "checksum",
    ]

    static func rewrite(_ args: [String]) -> [String] {
        guard let first = args.first else { return args }
        var out: [String] = []
        var rest = args[...]
        let shortForm = commands[first] != nil
        if let command = commands[first] {
            out.append(command)
            if first == "e" { out.append("--flat") }
            // x puts the entries straight into the output folder, extract makes
            // a folder where it needs one. A later --smart still wins.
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
            // In the short form a bare -p asks for the password, wherever it
            // is: `a -p backup.7z docs`. In the long form -p takes one, so only
            // a -p at the end, with nothing to take, asks.
            if arg == "-p", shortForm || offset == rest.count - 1 {
                out.append("--ask-password")
                continue
            }
            out.append(contentsOf: rewriteSwitch(arg))
        }
        return first == "x" ? [out[0]] + entriesAfterTheArchive(Array(out.dropFirst())) : out
    }

    /// extract's options that take the next argument as their value.
    private static let extractValueOptions: Set<String> = ["--output", "-o", "--entry", "-i", "--password", "-p", "--engine"]

    /// x reads what follows the archive as the entries to extract:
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

    /// One short switch into its long options; anything else unchanged.
    static func rewriteSwitch(_ arg: String) -> [String] {
        // long options and plain values are never short switches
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
