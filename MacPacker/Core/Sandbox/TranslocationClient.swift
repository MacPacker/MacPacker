//
//  TranslocationClient.swift
//  MacPacker
//

#if !STORE
import Core
import Foundation
import tb
import Translocation

private let log = tb.Logger(subsystem: "app.MacPacker", category: "translocation")

/// The app's side of `TranslocationHelper`.
enum TranslocationClient {
    static func install() {
        ExtractedApps.runInPlace = { runInPlace($0) }
    }

    /// Waits for the helper, so that the extraction is done once its apps can
    /// be opened. An app it fails for is there all the same: macOS runs it from
    /// a hidden copy, as it does without the helper.
    private static func runInPlace(_ apps: [URL]) {
        let connection = NSXPCConnection(serviceName: "\(Bundle.main.bundleIdentifier ?? "").TranslocationHelper")
        connection.remoteObjectInterface = NSXPCInterface(with: TranslocationHelping.self)
        connection.resume()
        defer { connection.invalidate() }
        let helper = connection.synchronousRemoteObjectProxyWithErrorHandler { log.error($0) } as? TranslocationHelping
        for app in apps {
            let descriptor = open(app.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard descriptor >= 0 else {
                log.error("Could not open the extracted app", context: ["app": app.lastPathComponent, "errno": "\(errno)"])
                continue
            }
            helper?.runInPlace(FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)) { done in
                log.info("Extracted app", context: ["app": app.lastPathComponent, "runsInPlace": "\(done)"])
            }
        }
    }
}
#endif
