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
/// `AskEvaluation` takes it around its samples, and lets others in once a
/// minute. Take it yourself around any other code of yours that asks the
/// on-device model from a test:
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
    public static let shared = AskEvaluationLock(
        file: sharedFolder(in: ProcessInfo.processInfo.environment).appending(path: "ask-live-eval.lock")
    )

    static func sharedFolder(in environment: [String: String]) -> URL {
        // In a simulator `cachesDirectory` is the simulated device's own.
        if let home = environment["SIMULATOR_HOST_HOME"] { return caches(in: home) }
        #if os(macOS)
        // The account's home, which a sandboxed process can't reach.
        // `cachesDirectory` follows `CFFIXED_USER_HOME`, and a script can set
        // that to give each test process a home of its own: the lock would be
        // in a folder nobody else looks in.
        //
        // Sound: the entry is read at once, for the one `shared` a process
        // makes, and its strings are copied.
        if environment["APP_SANDBOX_CONTAINER_ID"] == nil, let account = unsafe getpwuid(getuid()) {
            return caches(in: unsafe String(cString: account.pointee.pw_dir))
        }
        #endif
        return .cachesDirectory
    }

    private static func caches(in home: String) -> URL {
        URL(filePath: home, directoryHint: .isDirectory).appending(path: "Library/Caches")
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
        let held = try await take(onWait: onWait)
        defer { held.release() }
        return try await body()
    }

    /// The lock, once this process has it, for the caller to give back.
    fileprivate func take(onWait: () -> Void) async throws -> Held {
        if let free = try Held(locking: file, waits: false) { return free }
        onWait()
        return try await Waiter().wait(for: file)
    }

    /// The file, open and locked.
    fileprivate struct Held {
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

/// A run's turns with the lock: kept from one sample to the next, until others
/// have waited a minute.
///
/// Letting go after every sample would put a run at the back of the queue each
/// time. Behind a script that holds the lock for a whole run of its own, that is
/// minutes for every question.
nonisolated final class AskLockTurns: Sendable {
    private struct State {
        /// Whether there is a run, whose end gives back what is kept.
        var isRunning = false
        /// The lock between two samples, and until when it may be kept.
        var kept: (lock: AskEvaluationLock.Held, until: ContinuousClock.Instant)?
        /// The run's own samples that wait for the file. Apple's framework
        /// puts one after another; a caller that puts several through at once
        /// (`AskEvaluation.subject(from:)`) has them wait for each other.
        var waiting = 0
    }

    private let length: Duration
    private let state = Mutex(State())

    init(length: Duration = .seconds(60)) {
        self.length = length
    }

    /// A run begins. Until it ends, the lock is kept between samples.
    func begin() {
        state.withLock { $0.isRunning = true }
    }

    /// The run is over, and others can have the lock.
    func end() {
        let kept = state.withLock { state in
            defer { (state.isRunning, state.kept) = (false, nil) }
            return state.kept
        }
        kept?.lock.release()
    }

    /// Runs `body` under `lock`, as `AskEvaluationLock.withLock` does, with the
    /// one the last sample kept if it did.
    func withLock<T>(
        _ lock: AskEvaluationLock, onWait: () -> Void, _ body: () async throws -> T
    ) async throws -> T {
        // Taken out while it is used, so a sample asked at the same time as
        // this one waits for the file like anybody else.
        let kept = state.withLock { state in
            defer { state.kept = nil }
            if state.kept == nil { state.waiting += 1 }
            return state.kept
        }
        let held: AskEvaluationLock.Held
        if let kept {
            held = kept.lock
        } else {
            defer { state.withLock { $0.waiting -= 1 } }
            held = try await lock.take(onWait: onWait)
        }
        let until = kept?.until ?? .now + length
        defer {
            let isKept = state.withLock { state in
                // Not while one of the run's own samples waits for the file:
                // the run ends after that sample, so nothing would give the
                // lock back.
                guard state.isRunning, state.kept == nil, state.waiting == 0, .now < until else { return false }
                state.kept = (held, until)
                return true
            }
            if !isKept {
                held.release()
                // Whoever waits for the file is woken now, and isn't handed
                // it. The next sample asks for it half a millisecond later,
                // and on a busy Mac that came first 4 times in 60.
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        return try await body()
    }
}

#endif
