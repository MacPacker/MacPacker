//
//  BlockingWork.swift
//  Modules
//
//  Created by Claude on 09.07.26.
//

import Foundation

/// Moves a non-Sendable value (engine handles, closures over them) across
/// the GCD hop in `runBlocking`. Safe because the owning actor serializes
/// all use — only one thread ever touches the value at a time.
private struct UnsafeTransfer<T>: @unchecked Sendable {
    let value: T
}

/// Runs a long, synchronous (blocking) operation on a GCD queue instead of
/// a Swift-concurrency cooperative thread.
///
/// The cooperative pool does not replace threads that block: a minutes-long
/// C extraction call sitting on it starves every other task in the process —
/// actors stop running, progress polling freezes, cancellation never lands.
/// GCD's global queue adds threads for blocked work, but only up to
/// `kern.wq_max_constrained_threads`, 64 or 5 per core: anything that blocks
/// until something else here has run needs a thread of its own (#477).
func runBlocking<T>(_ body: @escaping () throws -> T) async throws -> T {
    let work = UnsafeTransfer(value: body)
    let boxed: UnsafeTransfer<T> = try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                continuation.resume(returning: UnsafeTransfer(value: try work.value()))
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
    return boxed.value
}

/// Runs `write` with the write end of a pipe while `read` takes in the other
/// end on a GCD thread of its own, both at once, as `tar | gzip` runs: what is
/// written never goes to disk. Blocks until both are done: call it through
/// `runBlocking`. `read`'s error comes first: a reader that fails closes its
/// end, and the writer only sees the pipe break.
func runPiped(write: (Int32) throws -> Void, read: @escaping (Int32) throws -> Void) throws {
    var ends: [Int32] = [0, 0]
    guard pipe(&ends) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    let (readEnd, writeEnd) = (ends[0], ends[1])
    // a reader that gave up fails the write, instead of quitting the app
    _ = fcntl(writeEnd, F_SETNOSIGPIPE, 1)
    let reading = UnsafeTransfer(value: read)
    let failure = PipeFailure()
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.global(qos: .userInitiated).async {
        // closed once read: a write still under way fails instead of waiting
        defer { close(readEnd); done.signal() }
        do { try reading.value(readEnd) } catch { failure.error = error }
    }
    var writeError: Error?
    do { try write(writeEnd) } catch { writeError = error }
    // closed once written: the reader's input ends
    close(writeEnd)
    done.wait()
    if let error = failure.error ?? writeError { throw error }
}

/// The reader's error in `runPiped`, handed over by the semaphore it signals.
private final class PipeFailure: @unchecked Sendable {
    var error: Error?
}
