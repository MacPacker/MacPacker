//
//  Support.swift
//  macpacker
//
//  What every command shares: the exit codes, terminal output, the password
//  prompt, progress, and the Core services the commands run on.
//

import ArgumentParser
import Combine
import Core
import Foundation

// MARK: Exit codes

/// 7-Zip's exit codes, so a script written for `7z` reads MacPacker's alike.
enum ExitStatus {
    static let ok: Int32 = 0
    /// Done, but not everything: entries a test could not check.
    static let warning: Int32 = 1
    static let fatal: Int32 = 2
    static let usage: Int32 = 7
    static let cancelled: Int32 = 255
}

struct CLIFailure: Error {
    let message: String
    var code: Int32 = ExitStatus.fatal
}

// MARK: Terminal

enum Terminal {
    static var quiet = false
    static let stderrIsTTY = isatty(STDERR_FILENO) != 0
    static let stdinIsTTY = isatty(STDIN_FILENO) != 0

    static func info(_ text: String) {
        guard !quiet else { return }
        print(text)
    }

    static func error(_ text: String) {
        // what was printed before comes before the error, when both go to one pipe
        fflush(stdout)
        FileHandle.standardError.write(Data("macpacker: \(text)\n".utf8))
    }

    static func status(_ text: String) {
        FileHandle.standardError.write(Data(text.utf8))
    }

    static func json(_ value: Any) {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return }
        print(text)
    }
}

// MARK: Shared options

struct OutputOptions: ParsableArguments {
    @Flag(name: .shortAndLong, help: "Print nothing but errors.")
    var quiet = false

    @Flag(name: .customLong("no-progress"), help: "Do not show the progress line.")
    var noProgress = false

    @Flag(name: .customShort("y"), help: .hidden)
    var yesShort = false

    @Flag(name: .customLong("yes"), help: "Answer yes to every question (accepted for 7-Zip compatibility; MacPacker never overwrites).")
    var yes = false

    func apply() {
        Terminal.quiet = quiet
    }
}

struct PasswordOptions: ParsableArguments {
    @Option(name: .shortAndLong, help: ArgumentHelp(
        "The archive's password.",
        discussion: "Visible to other users in the process list: prefer --ask-password or MACPACKER_PASSWORD."))
    var password: String?

    @Flag(name: .customLong("ask-password"), help: "Ask for the password before starting.")
    var askPassword = false

    /// The password to use, if any: the option, then MACPACKER_PASSWORD, then a
    /// prompt when asked for one up front.
    func resolve(for name: String) throws -> String? {
        if let password { return password }
        if let env = ProcessInfo.processInfo.environment["MACPACKER_PASSWORD"], !env.isEmpty { return env }
        if askPassword {
            guard let typed = PasswordPrompt.read("Password for \(name): ") else {
                throw CLIFailure(message: "No password given", code: ExitStatus.cancelled)
            }
            return typed
        }
        return nil
    }
}

struct EngineOptions: ParsableArguments {
    @Option(name: .customLong("engine"), help: ArgumentHelp(
        "Engine to read with: 7zip, xad or swc. Default: MacPacker picks per format.",
        valueName: "engine"))
    var engine: String?

    func selector(_ services: ArchiveServices) throws -> ArchiveEngineSelectorProtocol {
        guard let engine else { return services.engineSelector }
        guard let type = ArchiveEngineType(configId: engine) else {
            throw CLIFailure(message: "Unknown engine '\(engine)'. Use 7zip, xad or swc.", code: ExitStatus.usage)
        }
        return PinnedEngineSelector(pinned: type, catalog: services.catalog, fallback: services.engineSelector)
    }
}

/// Uses one engine for every format it can read, and the usual pick for the rest.
struct PinnedEngineSelector: ArchiveEngineSelectorProtocol {
    let pinned: ArchiveEngineType
    let catalog: ArchiveTypeCatalog
    let fallback: ArchiveEngineSelectorProtocol

    private func supports(_ id: String) -> Bool {
        catalog.engineOptions(for: id).contains { $0.id == pinned.configId }
    }

    func engine(for id: String) -> ArchiveEngine? {
        supports(id) ? fallback.engine(for: pinned) : fallback.engine(for: id)
    }

    func engine(for type: ArchiveEngineType) -> ArchiveEngine { fallback.engine(for: type) }

    func engineType(for id: String) -> ArchiveEngineType? {
        supports(id) ? pinned : fallback.engineType(for: id)
    }
}

// MARK: Password prompt

enum PasswordPrompt {
    /// Whether the password given on the command line was wrong: Core then
    /// reports the prompt it could not show as cancelled.
    @MainActor static var rejected = false

    @MainActor static func describe(_ reason: String) -> String {
        rejected ? "Wrong password" : reason
    }

    /// Reads a password from the terminal without echo; nil without a terminal
    /// or when nothing was typed.
    static func read(_ prompt: String) -> String? {
        guard Terminal.stdinIsTTY else { return nil }
        guard let raw = getpass(prompt) else { return nil }
        let typed = String(cString: raw)
        return typed.isEmpty ? nil : typed
    }

    /// The provider Core asks whenever an archive wants a password. The given
    /// one is tried first; a repeat request means it was wrong, and then the
    /// terminal is asked — if there is one.
    static func provider(given: String?, interactive: Bool) -> ArchivePasswordUserProvider {
        return { request in
            if request.attempt == 1, let given { return given }
            guard interactive else {
                if request.attempt > 1 { await MainActor.run { rejected = true } }
                return nil
            }
            let again = request.attempt > 1 ? "Wrong password. " : ""
            return read("\(again)Password for \(request.url.lastPathComponent): ")
        }
    }
}

// MARK: Progress

/// Prints the running job of a progress center as one line on stderr.
@MainActor
final class ProgressLine {
    private var cancellable: AnyCancellable?
    private var lastLine = ""
    private let enabled: Bool

    init(center: ExtractionProgressCenter, enabled: Bool) {
        self.enabled = enabled && Terminal.stderrIsTTY && !Terminal.quiet
        guard self.enabled else { return }
        cancellable = center.$jobs.sink { [weak self] jobs in
            MainActor.assumeIsolated { self?.show(jobs.last { !$0.isFinished }) }
        }
    }

    private func show(_ job: ExtractionJob?) {
        guard let job else { clear(); return }
        let verb: String
        switch job.kind {
        case .extraction: verb = "Extracting"
        case .compression: verb = "Compressing"
        case .test: verb = "Testing"
        }
        var line = "\(verb) \(job.archiveName)"
        if let fraction = job.fractionCompleted {
            line += String(format: "  %3.0f%%", fraction * 100)
        }
        if job.completedBytes > 0 {
            line += "  " + Format.bytes(job.completedBytes)
        }
        guard line != lastLine else { return }
        lastLine = line
        Terminal.status("\r\u{1B}[K" + line)
    }

    func clear() {
        guard enabled, !lastLine.isEmpty else { return }
        lastLine = ""
        Terminal.status("\r\u{1B}[K")
    }
}

// MARK: Session

/// Core, set up for one command.
@MainActor
struct Session {
    let services: ArchiveServices
    let actions: ArchiveActions
    let center: ExtractionProgressCenter
    let progress: ProgressLine

    init(output: OutputOptions, engine: EngineOptions? = nil, password: String? = nil) throws {
        output.apply()
        // Outside the app group: the CLI's own defaults, so the app's settings
        // are not read, and nothing the CLI does changes them.
        let services = ArchiveServices(defaults: .standard)
        let center = ExtractionProgressCenter()
        var actions = ArchiveActions(
            catalog: services.catalog,
            engineSelector: try engine?.selector(services) ?? services.engineSelector,
            progressCenter: center
        )
        actions.passwordProvider = PasswordPrompt.provider(given: password, interactive: Terminal.stdinIsTTY)
        // not sandboxed: every path the user names can be read
        actions.folderAccessProvider = { _ in true }
        self.services = services
        self.actions = actions
        self.center = center
        self.progress = ProgressLine(center: center, enabled: !output.noProgress)
        Interrupt.cancelJobs(of: center)
    }

    /// Waits until every job of the progress center has ended.
    func waitForJobs() async {
        for await jobs in center.$jobs.values where !jobs.contains(where: { !$0.isFinished }) {
            break
        }
    }
}

// MARK: Formatting and parsing

enum Format {
    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    static let date: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    static func iso(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    /// "100m", "4g", "700M", "64k", "1048576", "10mb" → bytes.
    static func size(_ text: String) -> UInt64? {
        let lower = text.lowercased().replacingOccurrences(of: "b", with: "")
        let units: [Character: UInt64] = ["k": 1 << 10, "m": 1 << 20, "g": 1 << 30]
        if let last = lower.last, let unit = units[last] {
            return UInt64(lower.dropLast()).map { $0 * unit }
        }
        return UInt64(lower)
    }
}

extension URL {
    /// A path from the command line, relative to the working directory.
    init(commandLinePath path: String) {
        let expanded = (path as NSString).expandingTildeInPath
        self.init(fileURLWithPath: expanded, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true))
        self = self.absoluteURL.standardizedFileURL
    }
}

func requireExisting(_ url: URL) throws {
    guard FileManager.default.fileExists(atPath: url.path) else {
        throw CLIFailure(message: "\(url.path): no such file")
    }
}

func code(for outcome: ArchiveActionOutcome) -> Int32 {
    switch outcome {
    case .done: ExitStatus.ok
    case .cancelled: ExitStatus.cancelled
    case .failed: ExitStatus.fatal
    }
}

// MARK: Ctrl-C

/// Ctrl-C cancels the running jobs the way the progress window's Stop does,
/// so a half-written archive is removed rather than left behind. A second
/// Ctrl-C quits at once.
@MainActor
enum Interrupt {
    private static var source: DispatchSourceSignal?
    private static var count = 0

    static func cancelJobs(of center: ExtractionProgressCenter) {
        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated {
                count += 1
                if count > 1 { exit(ExitStatus.cancelled) }
                Terminal.status("\r\u{1B}[K")
                for job in center.jobs where !job.isFinished { center.requestCancel(job.id) }
            }
        }
        source.resume()
        Self.source = source
    }
}
