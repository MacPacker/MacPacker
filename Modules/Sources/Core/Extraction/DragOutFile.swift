//
//  DragOutFile.swift
//  Modules
//

import Foundation
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "extraction")

/// An app dragged out of the archive, unpacked from the moment the drag
/// begins, for the drop to copy as a file (#477).
///
/// Any other row dragged out is a file promise: MacPacker unpacks it after the
/// drop and puts it where Finder says. What the sandbox lets MacPacker write
/// carries a quarantine that has macOS run an app from a random hidden copy
/// (App Translocation), which breaks the app's own updates. For a drop Finder
/// lifts that, but only for a file it copies or moves itself. So an app goes as the
/// file itself. Finder turns down a drag whose file isn't there when the drag
/// reaches it: an empty folder of the app's name is there from the start, and
/// a coordinated write on it, which Finder's copy waits for, holds until the
/// app has taken its place.
@MainActor
public final class DragOutFile {
    /// The app once unpacked: the file the drag carries.
    public let url: URL
    let cancelFlag = ExtractionCancelFlag()
    let progress = ProgressRelay()
    var work: Task<Void, Never>?
    /// Throws away the app and what the engine left of it.
    var discard: (@MainActor () async -> Void)?
    private var outcome: ExtractionJob.State?
    private let center: ExtractionProgressCenter
    private let archiveName: String

    init(url: URL, center: ExtractionProgressCenter, archiveName: String) {
        self.url = url
        self.center = center
        self.archiveName = archiveName
    }

    /// The drag is over. Dropped nowhere, the unpacking stops, and what it
    /// unpacked goes: every drag of the app unpacks it. Dropped while the app
    /// is still unpacked, the progress window shows it, as it does for a
    /// promise: no window during the drag, where it would be in the way.
    public func dragEnded(dropped: Bool) {
        log.info("App drag ended", context: ["dropped": "\(dropped)", "unpacking": "\(outcome == nil)"])
        guard dropped else {
            cancelFlag.cancel()
            work?.cancel()
            Task { [work, discard] in
                // the engine has stopped writing
                await work?.value
                await discard?()
            }
            return
        }
        switch outcome {
        case .done?, .cancelled?, .running?:
            return
        case .failed(let message)?:
            let id = center.begin(archiveName: archiveName, destination: nil, itemCount: 1, totalBytes: nil)
            center.finish(id, .failed(message))
        case nil:
            let id = center.begin(archiveName: archiveName, destination: nil, itemCount: 1, totalBytes: nil)
            progress.start(id, center: center)
            center.setOnCancel(id) { [cancelFlag, work] in
                cancelFlag.cancel()
                work?.cancel()
            }
        }
    }

    /// The unpacking is over.
    func finished(_ state: ExtractionJob.State) {
        log.info("App unpacked for the drag", context: ["outcome": "\(state)", "dropped": "\(progress.job != nil)"])
        outcome = state
        if let id = progress.job { center.finish(id, state) }
    }
}

/// The engine's byte progress, for the progress window once the drop gives it
/// a job: before, it is only kept.
final class ProgressRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var current: UUID?
    private var last: (completed: Int64, total: Int64)?
    private let throttle = ProgressThrottle()

    var job: UUID? { lock.withLock { current } }

    @MainActor func start(_ id: UUID, center: ExtractionProgressCenter) {
        let last = lock.withLock {
            current = id
            return self.last
        }
        if let last { center.reportEngineProgress(id, completed: last.completed, total: last.total) }
    }

    func callback(center: ExtractionProgressCenter, cancelFlag: ExtractionCancelFlag) -> ArchiveExtractionProgress {
        { [self] completed, total in
            let now = Date()
            let id = lock.withLock {
                last = (completed, total)
                return current
            }
            if let id, throttle.shouldEmit(at: now) {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        center.reportEngineProgress(id, completed: completed, total: total, at: now)
                    }
                }
            }
            return !cancelFlag.isCancelled
        }
    }
}

/// A coordinated write on `url`, held from `init` to `release()`: a reader
/// that coordinates, as Finder's copy does, waits for it.
final class CoordinatedWrite: @unchecked Sendable {
    /// For `releaseAll(inside:)`.
    nonisolated(unsafe) private static var unreleased: [ObjectIdentifier: CoordinatedWrite] = [:]
    private static let lock = NSLock()
    private let url: URL
    private let done = DispatchSemaphore(value: 0)

    /// Lets go of every hold inside `folder`, for the folder to be removed:
    /// the removal coordinates too, and would wait for them (#477). What is
    /// held goes first, so a reader waiting for it, Finder's copy, finds
    /// nothing rather than an app not all there.
    static func releaseAll(inside folder: URL) {
        let inside = lock.withLock { unreleased.values.filter { $0.url.path.hasPrefix(folder.path + "/") } }
        for hold in inside {
            try? FileManager.default.removeItem(at: hold.url)
            hold.release()
        }
    }

    init(_ url: URL) {
        self.url = url
        let held = DispatchSemaphore(value: 0)
        // ponytail: a thread of its own, blocked until release, so a hundred
        // apps dragged at once are a hundred threads. On the global queue they
        // took every thread `runBlocking` has, and the unpacking got none
        // (#477). A file presenter that delays readers would need no thread.
        let thread = Thread { [done] in
            var error: NSError?
            NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &error) { _ in
                held.signal()
                done.wait()
            }
            // never held: init need not wait
            if error != nil { held.signal() }
        }
        thread.name = "CoordinatedWrite"
        thread.qualityOfService = .userInitiated
        thread.start()
        // ponytail: a new folder of our own has no other coordinator, so this
        // is at once; the timeout only keeps a broken coordinator from hanging
        _ = held.wait(timeout: .now() + 2)
        Self.lock.withLock { Self.unreleased[ObjectIdentifier(self)] = self }
    }

    func release() {
        guard Self.lock.withLock({ Self.unreleased.removeValue(forKey: ObjectIdentifier(self)) }) != nil else { return }
        done.signal()
    }
}
