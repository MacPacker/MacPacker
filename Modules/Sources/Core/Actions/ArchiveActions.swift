//
//  ArchiveActions.swift
//  Core
//
//  The whole-archive actions — extract, extract to a folder, compress, test —
//  without a window. Finder's menu entries run them through the app, the
//  command-line tool runs them directly; both get the same behaviour because
//  both go through here. What differs is injected: how a password is asked
//  for, how access to a folder is got, and where progress is reported.
//

import Foundation
import Swift7zip
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "actions")

/// How an action ended.
public enum ArchiveActionOutcome: Equatable, Sendable {
    case done
    case cancelled
    case failed(String)

    init(_ state: ExtractionJob.State?) {
        switch state {
        case .done: self = .done
        case .cancelled: self = .cancelled
        case .failed(let reason): self = .failed(reason)
        case .running, nil: self = .failed("The job did not report an outcome")
        }
    }
}

/// What an extraction left behind.
public struct ArchiveExtractOutcome: Sendable {
    public let outcome: ArchiveActionOutcome
    /// What the extraction added to the destination. Extracting never writes
    /// over what is there, so this is empty when it failed or was cancelled.
    public let added: [URL]

    public init(outcome: ArchiveActionOutcome, added: [URL]) {
        self.outcome = outcome
        self.added = added
    }
}

/// What a test found.
public struct ArchiveTestOutcome: Sendable {
    public let outcome: ArchiveActionOutcome
    public let result: ArchiveTestResult?
}

/// The catalog and the engine selector, wired the way every MacPacker process
/// wants them. The app, the Quick Look extension and the command-line tool
/// each make one.
public struct ArchiveServices: Sendable {
    public let catalog: ArchiveTypeCatalog
    public let configStore: ArchiveEngineConfigStore
    public let engineSelector: ArchiveEngineSelectorProtocol

    /// - Parameter defaults: where the engine picks are read from. The app and
    ///   its extensions share `.macPackerShared`, the app group; a process
    ///   outside the group falls back to its own `.standard`.
    public init(defaults: UserDefaults = .macPackerShared) {
        let catalog = ArchiveTypeCatalog()
        let configStore = ArchiveEngineConfigStore(catalog: catalog, defaults: defaults)
        self.catalog = catalog
        self.configStore = configStore
        self.engineSelector = ArchiveEngineSelector(catalog: catalog, configStore: configStore)
    }
}

/// Runs the whole-archive actions. One instance per caller; it holds no state
/// between actions.
@MainActor
public struct ArchiveActions {
    public let catalog: ArchiveTypeCatalog
    public let engineSelector: ArchiveEngineSelectorProtocol
    /// Where the jobs are reported. The app's progress window shows `.shared`;
    /// the command-line tool passes its own and prints from it.
    public var progressCenter: ExtractionProgressCenter
    /// Asked for a password; `nil` back means the user cancelled.
    public var passwordProvider: ArchivePasswordUserProvider?
    /// Asked for access to the folder a file is in (the other volumes of a
    /// split). Without one, a process that needs no grant — not sandboxed —
    /// passes `{ _ in true }`.
    public var folderAccessProvider: ArchiveFolderAccessUserProvider?

    public init(
        catalog: ArchiveTypeCatalog,
        engineSelector: ArchiveEngineSelectorProtocol,
        progressCenter: ExtractionProgressCenter = .shared,
        passwordProvider: ArchivePasswordUserProvider? = nil,
        folderAccessProvider: ArchiveFolderAccessUserProvider? = nil
    ) {
        self.catalog = catalog
        self.engineSelector = engineSelector
        self.progressCenter = progressCenter
        self.passwordProvider = passwordProvider
        self.folderAccessProvider = folderAccessProvider
    }

    public init(services: ArchiveServices, progressCenter: ExtractionProgressCenter = .shared) {
        self.init(catalog: services.catalog, engineSelector: services.engineSelector, progressCenter: progressCenter)
    }

    /// A fresh state wired to this caller's providers.
    public func makeState(passwordProvider: ArchivePasswordUserProvider? = nil) -> ArchiveState {
        let state = ArchiveState(catalog: catalog, engineSelector: engineSelector)
        state.progressCenter = progressCenter
        state.folderAccessProvider = folderAccessProvider
        state.passwordProvider = passwordProvider ?? self.passwordProvider
        return state
    }

    // MARK: Open

    /// Opens `archive` the way a window does — split volumes resolved, a
    /// password asked for when the listing needs one — and returns the state
    /// holding its entries. `openError` says why when it could not be read.
    /// The caller cleans it (`clean()`) once done with it, as a window does
    /// when it closes.
    public func open(_ archive: URL) async -> ArchiveState {
        let state = makeState()
        state.open(url: archive)
        _ = try? await state.openTask?.value
        return state
    }

    // MARK: Extract

    /// Opens `archive`, extracts all of it into `destination` and waits for
    /// the job to end. Returns what the extraction added to `destination`.
    ///
    /// `smart` is the caller's: an entry that already created the folder it
    /// named passes `false`, so the extraction does not wrap a second one.
    ///
    /// "Added" is found by comparing the folder before and after rather than
    /// by predicting names, so it stays right however the extraction names
    /// what it creates.
    public func extract(_ archive: URL, into destination: URL, smart: Bool) async -> ArchiveExtractOutcome {
        // Cancel ends the action. Opening goes on without a password, as a
        // zip lists its names without one, and extracting would ask again.
        let prompt = PasswordPromptWatch()
        let asked = passwordProvider
        let state = makeState(passwordProvider: { @MainActor request in
            let password = await asked?(request)
            if password == nil { prompt.wasCancelled = true }
            return password
        })
        return await cleaning(state) {
            await extract(archive, into: destination, smart: smart, with: state, prompt: prompt)
        }
    }

    private func extract(_ archive: URL, into destination: URL, smart: Bool, with state: ArchiveState, prompt: PasswordPromptWatch) async -> ArchiveExtractOutcome {
        state.open(url: archive)
        _ = try? await state.openTask?.value
        if prompt.wasCancelled {
            return ArchiveExtractOutcome(outcome: .cancelled, added: [])
        }
        // a failed open throws nothing: its reason is in openError, and the
        // extraction would only fail on the empty state with a reason of its own
        if let reason = state.openError {
            log.error("Could not open \(archive.lastPathComponent)", context: ["error": reason])
            let job = progressCenter.begin(archiveName: archive.lastPathComponent, destination: destination, itemCount: 0, totalBytes: nil)
            progressCenter.finish(job, .failed(reason))
            return ArchiveExtractOutcome(outcome: .failed(reason), added: [])
        }

        let before = Set(Self.folderContents(destination))
        let jobsBefore = Set(progressCenter.jobs.map(\.id))

        // extract(to:) raises isBusy before it returns and lowers it once the
        // job ends — done, cancelled or failed
        state.extract(to: destination, smart: smart)
        for await busy in state.$isBusy.values where !busy {
            break
        }

        let job = progressCenter.jobs.last { !jobsBefore.contains($0.id) }
        let added = Self.folderContents(destination).filter { !before.contains($0) }
        return ArchiveExtractOutcome(outcome: ArchiveActionOutcome(job?.state), added: added)
    }

    /// Extracts `archive` into a new folder named after it in `target`. A
    /// folder that nothing was extracted into is removed again.
    /// - Returns: the folder, or `nil` when it could not be made or stayed empty.
    public func extractToFolder(_ archive: URL, in target: URL) async -> (folder: URL?, result: ArchiveExtractOutcome) {
        guard let folder = ExtractToFolder.makeFolder(for: archive, in: target, catalog: catalog, progressCenter: progressCenter) else {
            return (nil, ArchiveExtractOutcome(outcome: .failed("Could not create a folder in \(target.path)"), added: []))
        }
        // The folder it is named after has just been created, so wrapping a
        // second one inside would be the `Photos/Photos` nesting the smart
        // rule exists to avoid.
        let result = await extract(archive, into: folder, smart: false)
        // rmdir removes it only while it is empty
        if result.added.isEmpty && Sandbox.accessSync(url: folder, perform: { rmdir(folder.path) }) == 0 {
            return (nil, result)
        }
        return (folder, result)
    }

    // MARK: Compress

    /// Writes `items` into a new archive at `destination` through the same
    /// add/save path the archive window uses. Without `options`, the format
    /// follows the destination's extension and the rest the settings.
    public func compress(_ items: [URL], to destination: URL, options: CompressionOptions? = nil) async -> ArchiveActionOutcome {
        await compressArchive(items, to: destination, options: options).outcome
    }

    /// `compress`, and the archive it wrote: the first volume when it was
    /// split, as the save reopened it.
    public func compressArchive(_ items: [URL], to destination: URL, options: CompressionOptions? = nil) async -> (outcome: ArchiveActionOutcome, archive: URL) {
        log.notice("Compressing \(items.count) item(s) to \(destination.lastPathComponent)")
        let state = makeState()
        return await cleaning(state) {
            let jobsBefore = Set(progressCenter.jobs.map(\.id))
            let written = await state.compress(items, to: destination, options: options, showingProgress: true)
            let archive = state.url ?? destination
            if written { return (.done, archive) }
            let job = progressCenter.jobs.last { !jobsBefore.contains($0.id) }
            if case .failed(let reason)? = job?.state, !reason.isEmpty { return (.failed(reason), archive) }
            if let error = state.error { return (.failed(error), archive) }
            return (job?.state == .cancelled ? .cancelled : .failed("The archive was not written"), archive)
        }
    }

    /// One archive per item, each next to its source in `target`, named after
    /// it and never over an existing file.
    public func compressEach(_ items: [URL], in target: URL, ext: String = "zip", options: CompressionOptions? = nil) async -> [(item: URL, archive: URL, outcome: ArchiveActionOutcome)] {
        var results: [(URL, URL, ArchiveActionOutcome)] = []
        for item in items {
            let dest = CompressDestination.unique(
                named: CompressDestination.name(files: [item], target: target, ext: ext), in: target)
            results.append((item, dest, await compress([item], to: dest, options: options)))
        }
        return results
    }

    /// What is inside `folder`, without the folder itself, as one archive.
    public func compressContents(of folder: URL, to destination: URL, options: CompressionOptions? = nil) async -> ArchiveActionOutcome {
        let contents: [URL]
        do {
            contents = try Sandbox.accessSync(url: folder) {
                try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
        guard !contents.isEmpty else { return .failed("\(folder.lastPathComponent) is empty") }
        return await compress(contents, to: destination, options: options)
    }

    // MARK: Test

    /// Tests `url`: every entry has to decompress and match its checksum, and
    /// nothing is written.
    public func test(_ url: URL) async -> ArchiveTestOutcome {
        let state = makeState()
        return await cleaning(state) {
            let jobsBefore = Set(progressCenter.jobs.map(\.id))
            await state.test(url).value
            let job = progressCenter.jobs.last { !jobsBefore.contains($0.id) }
            return ArchiveTestOutcome(outcome: ArchiveActionOutcome(job?.state), result: job?.testResult)
        }
    }

    // MARK: Helpers

    /// Runs `work` on `state`, then cleans the state once its job is over —
    /// done, failed or cancelled — and comes back when that is done. What goes
    /// are the state's own scratch copies (a compound's inner tar, an archive
    /// inside unpacked to be read), never what the job wrote: an extraction
    /// moves its files out of its staging folder only when it succeeds, and a
    /// save replaces the archive only then.
    private func cleaning<Result>(_ state: ArchiveState, _ work: () async -> Result) async -> Result {
        let result = await work()
        state.clean()
        await state.cleanTask?.value
        return result
    }

    private static func folderContents(_ folder: URL) -> [URL] {
        // a folder granted on an earlier launch is listed through its stored grant
        Sandbox.accessSync(url: folder) {
            (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        }
    }
}

/// Whether a password prompt was cancelled.
@MainActor
private final class PasswordPromptWatch {
    var wasCancelled = false
}
