//
//  BuildScriptTests.swift
//  MacPackerCommandLineTests
//
//  scripts/build-command-line-tool.sh, run with stand-ins for the tools that build, sign
//  or touch a keychain: what it asks of `security` is logged, and nothing
//  reaches the real one.
//

import Foundation
import Testing

struct BuildScriptTests {

    static let script = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "scripts/build-command-line-tool.sh")

    /// Signing makes a keychain of its own and deletes only that one (Codex
    /// review of #499: it deleted `tool.keychain` first, whoever's it was).
    @Test func signingDeletesOnlyTheKeychainItMade() throws {
        let root = FileManager.default.temporaryDirectory.appending(component: "build-tool-\(UUID().uuidString)")
        let stubs = root.appending(component: "stubs"), built = root.appending(component: "built")
        let log = root.appending(component: "security.log")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: stubs, withIntermediateDirectories: true)
        for (name, body) in [
            // `swift build` makes the two lrzip programs and a tool that prints its
            // version and, as the build's check asks, lists the file it wrote;
            // --show-bin-path says where
            "swift": #"case "$*" in *--show-bin-path*) echo "$STUB_BUILT";; *) mkdir -p "$STUB_BUILT"; printf '#!/bin/sh\n' > "$STUB_BUILT/lrzip"; printf '#!/bin/sh\n' > "$STUB_BUILT/lrzip06"; printf '#!/bin/sh\n[ "$1" = list ] && echo " a.txt"\necho 0.0.0-dev\n' > "$STUB_BUILT/macpacker"; chmod +x "$STUB_BUILT"/*;; esac"#,
            "lipo": "echo 'x86_64 arm64'",
            "codesign": "exit 0",
            "security": #"""
                echo "$*" >> "$STUB_LOG"
                case "$1" in
                  find-identity) echo '  1) ABC123 "Developer ID Application: Test (TEAM)"' ;;
                  list-keychains) [ $# -eq 3 ] && echo '    "/Users/test/Library/Keychains/login.keychain-db"' ;;
                esac
                exit 0
                """#,
        ] {
            let file = stubs.appending(component: name)
            try Data("#!/bin/sh\n\(body)\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [Self.script.path, root.appending(component: "out").path]
        // nothing inherited: no notarizing, and the stand-ins first on PATH
        process.environment = [
            "PATH": "\(stubs.path):/usr/bin:/bin", "HOME": root.path,
            "STUB_BUILT": built.path, "STUB_LOG": log.path,
            "DEVELOPER_ID_P12_BASE64": Data("p12".utf8).base64EncodedString(),
            "DEVELOPER_ID_PASSWORD": "p12-password", "KEYCHAIN_PASSWORD": "keychain-password",
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)

        let calls = try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
        let created = calls.filter { $0.first == "create-keychain" }.compactMap(\.last)
        let deleted = calls.indices.filter { calls[$0].first == "delete-keychain" }
        #expect(created.count == 1)
        // a path of its own, in the folder the run works in and removes again
        #expect(created.allSatisfy {
            $0.hasPrefix("/") && !FileManager.default.fileExists(atPath: URL(fileURLWithPath: $0).deletingLastPathComponent().path)
        }, "\(created)")
        #expect(deleted.map { calls[$0].last } == created)
        #expect(deleted.allSatisfy { $0 > calls.firstIndex { $0.first == "create-keychain" } ?? .max })
    }
}
