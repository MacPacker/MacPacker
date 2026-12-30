//
//  Translocation.swift
//  Modules
//
//  App Translocation: macOS runs a quarantined app from a random hidden copy,
//  where it can't update itself, until Finder has copied or moved it. The
//  sandbox quarantines everything MacPacker writes and lets it neither change
//  nor remove that, so MacPacker's direct build asks a helper outside the
//  sandbox (`TranslocationHelper`) to set the flag Finder sets, on an app put
//  into an Applications folder (`ExtractedApps`) (#477, #500).
//

import Foundation

/// What the helper does for the app.
@objc public protocol TranslocationHelping {
    /// Has macOS run `app`, an open app bundle, from where it is. It comes
    /// opened, not as a path: the helper reaches only what the app could open.
    func runInPlace(_ app: FileHandle, reply: @escaping @Sendable (Bool) -> Void)
}

public enum Translocation {
    static let attribute = "com.apple.quarantine"
    /// `QTN_FLAG_DO_NOT_TRANSLOCATE`, which Finder sets as well
    static let doNotTranslocate: UInt32 = 0x0100

    /// `value` with the flag that stops translocation, and the rest as it is:
    /// still quarantined, the app is still checked by Gatekeeper.
    static func runningInPlace(_ value: String) -> String? {
        var fields = value.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        guard let flags = UInt32(fields[0], radix: 16) else { return nil }
        fields[0] = String(format: "%04x", flags | doNotTranslocate)
        return fields.joined(separator: ";")
    }

    /// Whether the folder open as `descriptor` runs from where it is now. One
    /// without quarantine does already, and is not given any.
    public static func runInPlace(_ descriptor: Int32) -> Bool {
        var status = stat()
        guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFDIR else { return false }
        var buffer = [UInt8](repeating: 0, count: 1024)
        let length = fgetxattr(descriptor, attribute, &buffer, buffer.count, 0, 0)
        guard length >= 0 else { return errno == ENOATTR }
        guard let value = runningInPlace(String(decoding: buffer[..<length], as: UTF8.self)) else { return false }
        return fsetxattr(descriptor, attribute, value, value.utf8.count, 0, 0) == 0
    }
}
