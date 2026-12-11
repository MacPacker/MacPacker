//
//  Listing.swift
//  macpacker
//
//  The entries of an opened archive as rows, a 7z-like table, -slt-like
//  blocks or JSON.
//

import Core
import Foundation

@MainActor
enum Listing {
    struct Row {
        let path: String
        let item: ArchiveItem
    }

    /// Every entry below the top level, depth first, folders before their contents.
    static func entries(of state: ArchiveState, includeHidden: Bool) -> [Row] {
        guard let root = state.root else { return [] }
        var rows: [Row] = []
        func walk(_ node: ArchiveItem, prefix: String) {
            let children = (node.children ?? []).compactMap { state.entries[$0] }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            for child in children where includeHidden || !child.isHidden {
                let path = prefix.isEmpty ? child.name : prefix + "/" + child.name
                rows.append(Row(path: path, item: child))
                walk(child, prefix: path)
            }
        }
        walk(root, prefix: "")
        return rows
    }

    static func item(atPath path: String, in state: ArchiveState) -> ArchiveItem? {
        let names = path.split(separator: "/").map(String.init)
        return names.isEmpty ? nil : state.entry(atNamesFromTop: names)
    }

    static func kind(_ item: ArchiveItem) -> String {
        switch item.type {
        case .directory, .virtual: "folder"
        case .archive: "archive"
        default: "file"
        }
    }

    static func summary(of state: ArchiveState, url: URL, entries: [Row]) -> [String: Any] {
        var info: [String: Any] = ["archive": url.path]
        if let error = state.openError { info["error"] = error; return info }
        let files = entries.filter { !$0.item.isFolder }
        info["format"] = state.type?.name ?? state.ext ?? "unknown"
        if let compound = state.compositionType { info["compound"] = compound.name }
        if let engine = state.activeEngine { info["engine"] = engine.rawValue }
        info["files"] = files.count
        info["folders"] = entries.count - files.count
        let size = state.uncompressedSize ?? Int64(files.reduce(0) { $0 + max(0, $1.item.uncompressedSize) })
        info["size"] = size
        let packed = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        info["packedSize"] = packed
        info["encrypted"] = state.isEncrypted ?? false
        info["editable"] = state.canBeEdited
        if let encoding = state.nameEncoding { info["nameEncoding"] = encoding.rawValue }
        return info
    }

    static func print(_ rows: [Row], archive: URL, state: ArchiveState, json: Bool, details: Bool) throws {
        if let error = state.openError {
            throw CLIFailure(message: "\(archive.lastPathComponent): \(PasswordPrompt.describe(error))")
        }
        if json {
            var summary = summary(of: state, url: archive, entries: rows)
            summary["entries"] = rows.map { row -> [String: Any] in
                var entry: [String: Any] = ["path": row.path, "type": kind(row.item)]
                if row.item.uncompressedSize >= 0 { entry["size"] = row.item.uncompressedSize }
                if row.item.compressedSize >= 0 { entry["packedSize"] = row.item.compressedSize }
                if let date = row.item.modificationDate { entry["modified"] = Format.iso(date) }
                if let mode = row.item.posixPermissions { entry["mode"] = String(mode, radix: 8) }
                return entry
            }
            Terminal.json(summary)
            return
        }
        if details {
            for row in rows {
                Terminal.info("Path = \(row.path)")
                Terminal.info("Type = \(kind(row.item))")
                if row.item.uncompressedSize >= 0 { Terminal.info("Size = \(row.item.uncompressedSize)") }
                if row.item.compressedSize >= 0 { Terminal.info("Packed Size = \(row.item.compressedSize)") }
                if let date = row.item.modificationDate { Terminal.info("Modified = \(Format.date.string(from: date))") }
                if let mode = row.item.posixPermissions { Terminal.info("Mode = \(String(mode, radix: 8))") }
                Terminal.info("")
            }
            return
        }
        let s = summary(of: state, url: archive, entries: rows)
        Terminal.info("Archive: \(archive.lastPathComponent)  (\(s["format"] ?? "?")\((s["engine"] as? String).map { ", read with \($0)" } ?? ""))\n")
        Terminal.info("   Date      Time    Type         Size   Compressed  Name")
        Terminal.info("------------------- ------- ------------ ------------  ------------------------")
        var total: Int64 = 0
        var packed: Int64 = 0
        for row in rows {
            let item = row.item
            let date = item.modificationDate.map { Format.date.string(from: $0) } ?? "                   "
            let size = item.isFolder || item.uncompressedSize < 0 ? "" : "\(item.uncompressedSize)"
            let comp = item.isFolder || item.compressedSize < 0 ? "" : "\(item.compressedSize)"
            if !item.isFolder {
                total += Int64(max(0, item.uncompressedSize))
                packed += Int64(max(0, item.compressedSize))
            }
            Terminal.info("\(date) \(kind(item).padding(toLength: 7, withPad: " ", startingAt: 0)) \(pad(size, 12)) \(pad(comp, 12))  \(row.path)\(item.isFolder ? "/" : "")")
        }
        let files = rows.filter { !$0.item.isFolder }.count
        Terminal.info("------------------- ------- ------------ ------------  ------------------------")
        Terminal.info("                            \(pad("\(total)", 12)) \(pad(packed > 0 ? "\(packed)" : "", 12))  \(files) files, \(rows.count - files) folders")
    }

    private static func pad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text : String(repeating: " ", count: width - text.count) + text
    }
}
