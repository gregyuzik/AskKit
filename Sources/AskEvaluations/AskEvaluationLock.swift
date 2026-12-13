#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import Darwin
public import Foundation
import Synchronization

/// One question at a time on this Mac, whichever process asks it.
///
/// The Mac has one on-device model, and it serves one request at a time. Two
/// test runs asking at once each wait for the other, so their seconds are
/// wrong, and a question can run out of time that would have been answered.
/// `AskGenerationGate` keeps order inside one process. This lock keeps it
/// between processes, with a file that each of them locks.
///
/// `AskEvaluation` takes it around each sample. Take it yourself around any
/// other code of yours that asks the on-device model from a test:
///
///     try await AskEvaluationLock.shared.withLock { … }
///
/// It is the lock `lockf(1)` takes, so a script can wait for it too:
///
///     lockf -k ~/Library/Caches/ask-live-eval.lock some-command
///
/// **Don't put `lockf` in front of an evaluation.** The command would hold the
/// file until it ends, and the evaluation inside it would wait for the file.
nonisolated public struct AskEvaluationLock: Sendable {
    /// The file that is locked. It is made when it isn't there, and it is
    /// left there: a waiting process holds it open.
    public let file: URL

    /// A lock on `file`.
    public init(file: URL) {
        self.file = file
    }

    /// The lock every evaluation on this Mac shares,
    /// `~/Library/Caches/ask-live-eval.lock`.
    ///
    /// A simulator's processes share it too. A sandboxed test host has a
    /// caches folder of its own, so there it keeps order with nobody else: run
    /// an evaluation with `swift test`, or in a test bundle with no host app.
    public static let shared = AskEvaluationLock(file: sharedFolder.appending(path: "ask-live-eval.lock"))

    private static var sharedFolder: URL {
        // In a simulator `cachesDirectory` is the simulated device's own.
        if let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"] {
            return URL(filePath: home, directoryHint: .isDirectory).appending(path: "Library/Caches")
        }
        return .cachesDirectory
    }

    /// Runs `body` once this process has the lock, and gives it back after.
    ///
    /// Waits its turn behind whoever asked first, for as long as that takes.
    /// Cancelling the task ends the wait.
    ///
    /// - Parameter onWait: called once, when somebody else has the lock and
    ///   the wait begins.
    public func withLock<T>(
        onWait: () -> Void = {},
        _ body: () async throws -> T
    ) async throws -> T {
        let held: Held
        if let free = try Held(locking: file, waits: false) {
            held = free
        } else {
            onWait()
            held = try await Waiter().wait(for: file)
        }
        defer { held.release() }
        return try await body()
    }

    /// The file, open and locked.
    private struct Held {
        let descriptor: CInt

        /// Opens and locks `file`. Nil when somebody else has it and `waits`
        /// is false.
        init?(locking file: URL, waits: Bool) throws {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            while true {
                // `unsafe`: the two calls read the path as a C string, which
                // lives as long as each call.
                let opened = unsafe open(file.path(percentEncoded: false), O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
                guard opened >= 0 else { throw Self.failure(errno) }
                while flock(opened, LOCK_EX | (waits ? 0 : LOCK_NB)) != 0 {
                    let code = errno
                    if code == EINTR { continue }
                    close(opened)
                    if code == EWOULDBLOCK { return nil }
                    throw Self.failure(code)
                }
                if Self.isStill(file, openAs: opened) {
                    descriptor = opened
                    return
                }
                // `lockf` without `-k` deletes the file as it ends, so what
                // was waited for is no longer the file others lock.
                close(opened)
            }
        }

        func release() {
            // Closing the file gives the lock back.
            close(descriptor)
        }

        private static func isStill(_ file: URL, openAs descriptor: CInt) -> Bool {
            var opened = stat()
            var named = stat()
            // `unsafe`: each call fills the structure it is handed before it
            // returns, and keeps no pointer to it.
            guard unsafe fstat(descriptor, &opened) == 0,
                  unsafe stat(file.path(percentEncoded: false), &named) == 0 else { return false }
            return opened.st_ino == named.st_ino && opened.st_dev == named.st_dev
        }

        private static func failure(_ code: CInt) -> any Error {
            POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    /// One wait for the lock, on a thread of its own: the wait is a system
    /// call that blocks, and a pool thread it blocked would be one fewer for
    /// the turn that has the lock.
    ///
    /// Blocking keeps its place in the queue too. The system wakes a process
    /// that waits inside the call as soon as the file is free, so a caller
    /// that only looked now and then would come after every `lockf`.
    private final class Waiter: Sendable {
        private enum State {
            case idle
            case waiting(CheckedContinuation<Held, any Error>)
            case over
        }

        private let state = Mutex(State.idle)

        func wait(for file: URL) async throws -> Held {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let isOver = state.withLock { state in
                        if case .over = state { return true }
                        state = .waiting(continuation)
                        return false
                    }
                    guard !isOver else { return continuation.resume(throwing: CancellationError()) }
                    Thread.detachNewThread {
                        let outcome = Result { try Held(locking: file, waits: true) }
                        guard let continuation = self.end() else {
                            // Cancelled while it waited: the lock came too late.
                            if case .success(let held?) = outcome { held.release() }
                            return
                        }
                        switch outcome {
                        case .success(let held?): continuation.resume(returning: held)
                        case .success(nil): continuation.resume(throwing: CancellationError())
                        case .failure(let error): continuation.resume(throwing: error)
                        }
                    }
                }
            } onCancel: {
                end()?.resume(throwing: CancellationError())
            }
        }

        /// The caller still waiting, if any, who is told once.
        private func end() -> CheckedContinuation<Held, any Error>? {
            state.withLock { state in
                defer { state = .over }
                if case .waiting(let continuation) = state { return continuation }
                return nil
            }
        }
    }
}

#endif
