// The 13-edit-with shot: MacPacker's right-click menu on a row, in the window
// it opened in. SandboxPilot's plan has no right click, so this launches
// MacPacker in the scenario's state, opens the menu as a person would, with a
// right click on the selected row, and captures the window with its shadow, as
// SandboxPilot shoots it; on macOS 27 the capture holds the open menu.
//
//   swift assets/screenshots/shoot_context_menu.swift <MacPacker.app> <out dir> [language …]
//
// The state is sandboxpilot.json's 13-edit-with scenario. Without languages it
// shoots every one the app has, in light and dark; SandboxPilot, running,
// switches the appearance. The terminal needs Accessibility (the click) and
// Screen Recording (screencapture), and nobody may use the Mac meanwhile: the
// shot needs MacPacker in front.

import AppKit
import ApplicationServices

let scenarioName = "13-edit-with"
let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    print("usage: swift shoot_context_menu.swift <MacPacker.app> <out dir> [language …]")
    exit(1)
}
let appURL = URL(fileURLWithPath: arguments[1])
let outDir = URL(fileURLWithPath: arguments[2])
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

// MARK: - The scenario

let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let plan = try JSONSerialization.jsonObject(with: Data(contentsOf: repo.appending(path: "sandboxpilot.json"))) as! [String: Any]
let assets = plan["testAssets"] as! [String: String]
let scenario = (plan["scenarios"] as! [[String: Any]]).first { $0["name"] as? String == scenarioName }!
let launchArguments = (scenario["arguments"] as! [String]).map { argument in
    assets.reduce(argument) { $0.replacingOccurrences(of: "{\($1.key)}", with: repo.appending(path: $1.value).path) }
}
let selected = launchArguments[launchArguments.firstIndex(of: "-SelectItem")! + 1]
let rowName = String(selected.split(separator: "/").last!)

let bundle = Bundle(url: appURL)!
let bundleId = bundle.bundleIdentifier!
let languages = arguments.count > 3 ? Array(arguments[3...]) : bundle.localizations.filter { $0 != "Base" }.sorted()

// MARK: - Helpers

func wait(_ seconds: Double = 20, until condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if condition() { return true }
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    return false
}

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func descendants(of element: AXUIElement, depth: Int = 0) -> [AXUIElement] {
    guard depth < 12, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] else { return [] }
    return children + children.flatMap { descendants(of: $0, depth: depth + 1) }
}

/// The name's frame in a selected row of the list, in screen points.
func selectedRowText(pid: pid_t) -> CGRect? {
    let app = AXUIElementCreateApplication(pid)
    for window in attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
        let outlines = descendants(of: window).filter { attribute($0, kAXRoleAttribute) as? String == kAXOutlineRole }
        for row in outlines.flatMap({ attribute($0, kAXSelectedRowsAttribute) as? [AXUIElement] ?? [] }) {
            for text in descendants(of: row) where attribute(text, kAXValueAttribute) as? String == rowName {
                var origin = CGPoint.zero, size = CGSize.zero
                guard let position = attribute(text, kAXPositionAttribute), let extent = attribute(text, kAXSizeAttribute) else { continue }
                AXValueGetValue(position as! AXValue, .cgPoint, &origin)
                AXValueGetValue(extent as! AXValue, .cgSize, &size)
                return CGRect(origin: origin, size: size)
            }
        }
    }
    return nil
}

/// The app's on-screen windows at a level: 0 for documents, 101 for menus.
func windows(pid: pid_t, layer: Int) -> [(id: CGWindowID, bounds: CGRect)] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.compactMap { info in
        guard info[kCGWindowOwnerPID as String] as? pid_t == pid, info[kCGWindowLayer as String] as? Int == layer,
              let id = info[kCGWindowNumber as String] as? CGWindowID,
              let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }),
              bounds.width > 20, bounds.height > 20 else { return nil }
        return (id, bounds)
    }
}

func capture(_ window: CGWindowID, to url: URL) -> CGImage? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    process.arguments = ["-x", "-l", "\(window)", url.path]
    try? process.run()
    process.waitUntilExit()
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

/// SandboxPilot switches the app it connected to, in place.
func setAppearance(_ appearance: String) -> Bool {
    var request = URLRequest(url: URL(string: "http://127.0.0.1:8099/mcp")!)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
    request.httpBody = try! JSONSerialization.data(withJSONObject: [
        "jsonrpc": "2.0", "id": 1, "method": "tools/call",
        "params": ["name": "set_appearance", "arguments": ["appearance": appearance, "bundleId": bundleId]],
    ])
    var reply = ""
    URLSession.shared.dataTask(with: request) { data, _, _ in
        reply = data.flatMap { String(data: $0, encoding: .utf8) } ?? "-"
    }.resume()
    _ = wait(10) { !reply.isEmpty }
    return reply.contains("Set appearance")
}

func post(_ type: CGEventType, at point: CGPoint, button: CGMouseButton = .right) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button)?.post(tap: .cghidEventTap)
}

func key(_ code: CGKeyCode) {
    for down in [true, false] {
        CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)?.post(tap: .cghidEventTap)
    }
}

func quitRunningInstances() {
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleId) { app.terminate() }
    if !wait(10, until: { NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty }) {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).forEach { $0.forceTerminate() }
        _ = wait(5) { NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty }
    }
}

// MARK: - One shot

func shoot(language: String, dark: Bool) -> Bool {
    let label = "\(dark ? "dark" : "light")-\(language)"
    quitRunningInstances()
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    configuration.activates = true
    configuration.arguments = launchArguments + ["-AppleLanguages", "(\(language))"]
    var launched: NSRunningApplication?
    NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { app, error in
        launched = app
        if let error { print("\(label): launch failed: \(error)") }
    }
    guard wait(until: { launched != nil }), let app = launched else { return false }
    let pid = app.processIdentifier
    defer { key(53); app.terminate() }   // Escape closes the menu

    guard wait(until: { selectedRowText(pid: pid) != nil }) else {
        print("\(label): \(rowName) never showed selected"); return false
    }
    // once the app has connected to SandboxPilot
    guard wait(15, until: { setAppearance(dark ? "dark" : "light") }) else {
        print("\(label): SandboxPilot did not switch the appearance"); return false
    }
    // the folders open and the list settles
    RunLoop.current.run(until: Date().addingTimeInterval(1))
    if NSWorkspace.shared.frontmostApplication?.processIdentifier != pid { app.activate() }
    guard wait(5, until: { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }) else {
        print("\(label): MacPacker did not come to the front"); return false
    }
    guard let text = selectedRowText(pid: pid), let window = windows(pid: pid, layer: 0).max(by: { $0.bounds.width < $1.bounds.width }) else {
        return false
    }
    let click = CGPoint(x: text.minX + min(text.width / 2, 40), y: text.midY)
    post(.mouseMoved, at: click)
    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    post(.rightMouseDown, at: click)
    post(.rightMouseUp, at: click)
    guard wait(5, until: { !windows(pid: pid, layer: 101).isEmpty }) else {
        print("\(label): no menu opened"); return false
    }
    // the menu fades in
    RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    let url = outDir.appending(path: "MacPacker-\(scenarioName)-menu-\(label).png")
    guard capture(window.id, to: url) != nil else {
        print("\(label): capture failed"); return false
    }
    print("\(label): \(url.path)")
    return true
}

var failed: [String] = []
for language in languages {
    for dark in [false, true] where !shoot(language: language, dark: dark) {
        failed.append("\(dark ? "dark" : "light")-\(language)")
    }
}
quitRunningInstances()
print(failed.isEmpty ? "All shots taken." : "Failed: \(failed.joined(separator: ", "))")
exit(failed.isEmpty ? 0 : 1)
