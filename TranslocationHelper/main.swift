//
//  main.swift
//  TranslocationHelper
//
//  Runs outside the sandbox, in MacPacker's direct build only: the App Store
//  takes no such helper. An XPC service inside the app's bundle, it can be
//  reached by that app alone, and does this one thing for it.
//

import Foundation
import Translocation

private final class Helper: NSObject, NSXPCListenerDelegate, TranslocationHelping {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: TranslocationHelping.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func runInPlace(_ app: FileHandle, reply: @escaping @Sendable (Bool) -> Void) {
        reply(Translocation.runInPlace(app.fileDescriptor))
    }
}

private let helper = Helper()
private let listener = NSXPCListener.service()
listener.delegate = helper
listener.resume()
