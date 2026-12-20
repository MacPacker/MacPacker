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

struct CommandFailure: Error {
    let message: String
    var code: Int32 = ExitStatus.fatal
}

// MARK: Console

enum Console {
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

    @Flag(name: .customLong("yes"), help: "Extract over what is there, as 7-Zip's -y: files are replaced, folders merged into.")
    var yes = false

    /// Extracting writes over what is there, as 7-Zip's -y has it; without,
    /// a taken name gets a free one.
    var writesOver: Bool { yes || yesShort }

    func apply() {
        Console.quiet = quiet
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
        try given ?? (askPassword ? PasswordPrompt.ask(for: name) : nil)
    }

    /// The password for a new archive: typed twice when asked for, as one typo
    /// would lock the archive for good.
    func resolveNew(for name: String) throws -> String? {
        try given ?? (askPassword ? PasswordPrompt.askNew(for: name) : nil)
    }

    private var given: String? {
        if let password { return password }
        if let env = ProcessInfo.processInfo.environment["MACPACKER_PASSWORD"], !env.isEmpty { return env }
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
            throw CommandFailure(message: "Unknown engine '\(engine)'. Use 7zip, xad or swc.", code: ExitStatus.usage)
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
    /// The longest password the prompt takes, in bytes. A longer one is
    /// refused rather than cut, as getpass(3) cuts at 128 without a word.
    static let limit = 1024

    /// Reads a password from the terminal without echo; nil when nothing was
    /// typed or there is no terminal. Not when input comes from elsewhere
    /// either: an agent's command or a script would wait on a prompt in the
    /// terminal it was started from.
    static func read(_ prompt: String) throws -> String? {
        guard Console.stdinIsTTY else { return nil }
        // one byte more than the limit, so that a password over it shows
        var buffer = [CChar](repeating: 0, count: limit + 2)
        guard let raw = readpassphrase(prompt, &buffer, buffer.count, RPP_REQUIRE_TTY) else { return nil }
        return try accept(String(cString: raw))
    }

    static func accept(_ typed: String) throws -> String? {
        guard typed.utf8.count <= limit else {
            throw CommandFailure(message: "The password is longer than \(limit) bytes.")
        }
        return typed.isEmpty ? nil : typed
    }

    static func ask(for name: String, interactive: Bool = Console.stdinIsTTY, read: (String) throws -> String? = read) throws -> String {
        guard interactive else {
            throw CommandFailure(message: "--ask-password needs a terminal: give the password with -p or MACPACKER_PASSWORD.")
        }
        guard let typed = try read("Password for \(name): ") else { throw cancelled }
        return typed
    }

    static func askNew(for name: String, interactive: Bool = Console.stdinIsTTY, read: (String) throws -> String? = read) throws -> String {
        let typed = try ask(for: name, interactive: interactive, read: read)
        guard let again = try read("Repeat the password: ") else { throw cancelled }
        guard typed == again else { throw CommandFailure(message: "The passwords do not match.") }
        return typed
    }

    private static var cancelled: CommandFailure { CommandFailure(message: "No password given", code: ExitStatus.cancelled) }
}

/// The password of the archive being worked on: the one given is tried first,
/// then the terminal is asked — if there is one. What went wrong is kept per
/// archive: one archive's wrong password is not the next one's.
@MainActor
final class PasswordTries {
    var given: String?
    let interactive: Bool
    /// What kept the archive from opening, when it was its password: Core
    /// reports a prompt it could not show as cancelled.
    private(set) var failure: String?

    init(given: String?, interactive: Bool) {
        self.given = given
        self.interactive = interactive
    }

    func reset() {
        failure = nil
    }

    var provider: ArchivePasswordUserProvider {
        { [self] request in await answer(request) }
    }

    private func answer(_ request: ArchivePasswordRequest) -> String? {
        if request.attempt == 1, let given { return given }
        guard interactive else {
            failure = given == nil && request.attempt == 1
                ? "password needed (give it with -p, --ask-password or MACPACKER_PASSWORD)"
                : "Wrong password"
            return nil
        }
        let again = request.attempt > 1 ? "Wrong password. " : ""
        do {
            return try PasswordPrompt.read("\(again)Password for \(request.url.lastPathComponent): ")
        } catch {
            failure = (error as? CommandFailure)?.message
            return nil
        }
    }

    /// `outcome`, or why the password kept it from being done.
    func explain(_ outcome: ArchiveActionOutcome) -> ArchiveActionOutcome {
        guard outcome != .done, let failure else { return outcome }
        return .failed(failure)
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
        self.enabled = enabled && Console.stderrIsTTY && !Console.quiet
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
        Console.status("\r\u{1B}[K" + line)
    }

    func clear() {
        guard enabled, !lastLine.isEmpty else { return }
        lastLine = ""
        Console.status("\r\u{1B}[K")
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
    let passwords: PasswordTries
    let results: Results

    init(output: OutputOptions, engine: EngineOptions? = nil, password: String? = nil, json: Bool = false) throws {
        output.apply()
        // Outside the app group: the tool's own defaults, so the app's settings
        // are not read, and nothing the tool does changes them.
        let services = ArchiveServices(defaults: .standard)
        let center = ExtractionProgressCenter()
        var actions = ArchiveActions(
            catalog: services.catalog,
            engineSelector: try engine?.selector(services) ?? services.engineSelector,
            progressCenter: center
        )
        // an agent's command has no terminal: it learns at once that the
        // password is missing, rather than waiting on a prompt nobody sees
        let passwords = PasswordTries(given: password, interactive: Console.stdinIsTTY)
        actions.passwordProvider = passwords.provider
        // not sandboxed: every path the user names can be read
        actions.folderAccessProvider = { _ in true }
        self.services = services
        self.actions = actions
        self.center = center
        self.progress = ProgressLine(center: center, enabled: !output.noProgress)
        self.passwords = passwords
        self.results = Results(json: json)
        Interrupt.handle(jobsOf: center)
    }

    /// Before each archive of a batch: none after Ctrl-C, and none with the
    /// last one's password trouble.
    func next() throws {
        try Interrupt.check()
        passwords.reset()
    }

}

/// How it went for each archive of a command that writes: a line as each
/// ends, or with --json an object per archive, printed once the command is
/// done, as `test --json` has them.
@MainActor
final class Results {
    private let json: Bool
    private var objects: [[String: Any]] = []

    init(json: Bool) {
        self.json = json
    }

    /// "<verb> <name> → <detail>", or what went wrong; with --json, the
    /// archive's object, with `fields` for what it wrote or removed.
    func report(_ outcome: ArchiveActionOutcome, verb: String, url: URL, detail: [String], fields: [String: Any] = [:]) {
        let shown = detail.isEmpty ? "" : " → " + detail.prefix(5).joined(separator: ", ") + (detail.count > 5 ? ", …" : "")
        add(outcome, url: url, line: "\(verb) \(url.lastPathComponent)\(shown)", fields: fields)
    }

    func add(_ outcome: ArchiveActionOutcome, url: URL, line: String, fields: [String: Any] = [:]) {
        let name = url.lastPathComponent + ": "
        switch (outcome, json) {
        case (.done, false):
            Console.info(line)
        case (.done, true):
            objects.append(["archive": url.path, "result": "ok"].merging(fields) { $1 })
        case (.cancelled, false):
            Console.error(name + "cancelled")
        case (.cancelled, true):
            objects.append(["archive": url.path, "result": "cancelled"])
        case (.failed(let reason), false):
            Console.error(reason.hasPrefix(name) ? reason : name + reason)
        case (.failed(let reason), true):
            objects.append(["archive": url.path, "result": "error", "error": reason.hasPrefix(name) ? String(reason.dropFirst(name.count)) : reason])
        }
    }

    /// For a command on one archive that throws when it fails: as before a
    /// line, or with --json the archive's object, and the command ends with
    /// its code. A command-line error is no archive's: it stays a line.
    func fail(_ url: URL, _ error: Error) throws -> Never {
        let failure = error as? CommandFailure ?? CommandFailure(message: error.localizedDescription)
        guard json, failure.code != ExitStatus.usage else { throw error }
        add(failure.code == ExitStatus.cancelled ? .cancelled : .failed(failure.message), url: url, line: "")
        print()
        throw CommandFailure(message: "", code: failure.code)
    }

    /// The objects, with --json.
    func print() {
        if json { Console.json(objects) }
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
            // a number too big for its unit is refused, not wrapped or trapped
            guard let number = UInt64(lower.dropLast()) else { return nil }
            let (bytes, overflow) = number.multipliedReportingOverflow(by: unit)
            return overflow ? nil : bytes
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
        throw CommandFailure(message: "\(url.path): no such file")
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

/// Ctrl-C stops the running jobs the way the progress window's Stop does, so
/// a half-written archive or extraction is removed rather than left behind,
/// and what is left of a batch is not started. With no job running there is
/// nothing to take back, and it quits at once; so does a third Ctrl-C, as in
/// 7-Zip, for a job that does not stop.
@MainActor
enum Interrupt {
    private static var source: DispatchSourceSignal?
    private(set) static var requested = false
    private static var count: UInt = 0

    static func handle(jobsOf center: ExtractionProgressCenter) {
        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        source.setEventHandler { [source] in
            MainActor.assumeIsolated {
                // several presses in a row arrive as one event
                count += source.data
                let running = center.jobs.filter { !$0.isFinished }
                if running.isEmpty || count >= 3 { quit() }
                requested = true
                Console.status("\r\u{1B}[K")
                for job in running { center.requestCancel(job.id) }
            }
        }
        source.resume()
        Self.source = source
    }

    static func check() throws {
        // the archive that was stopped said so already
        if requested { throw CommandFailure(message: "", code: ExitStatus.cancelled) }
    }

    private static func quit() -> Never {
        Console.status("\r\u{1B}[K")
        Console.error("cancelled")
        try? FileManager.default.removeItem(at: CacheCleaner.launchFolder)
        exit(ExitStatus.cancelled)
    }
}
