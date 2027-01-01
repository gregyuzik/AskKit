import Foundation

/// Race an async operation against a wall-clock deadline.
///
/// An expiry **abandons** the operation: it cancels it and returns without
/// waiting for it to stop. The work under these budgets, such as a provider
/// trickling bytes past its idle timeout or a model call that hangs, is
/// exactly the work that can't notice cancellation.
///
/// **Why not a task group**, the standard library's way to race two tasks: it
/// gives up only as fast as its children choose to. "The task group *always*,
/// automatically, waits for the completion of all the resulting tasks", and
/// `cancelAll()` "doesn't interrupt their execution automatically"
/// (`TaskGroup`, *Structured Concurrency*).
///
/// An abandoned Private Cloud Compute generation keeps spending quota on
/// Apple's side until it finishes. That is a known cost, documented rather
/// than fixed: the alternative is a caller held past its deadline.
nonisolated public enum AskDeadline {

    /// Run `operation`, giving up after `duration`, the length of time
    /// `AskDomain.turnDeadline` speaks.
    ///
    /// A deadline of zero or less sets its timer for no time. One further off
    /// than a timer can count (past about 68 years) sets no timer, and the
    /// operation runs as long as it takes.
    ///
    /// - Returns: the operation's value, or `nil` when the deadline won.
    /// - Throws: whatever `operation` throws, or `CancellationError` when the
    ///   *caller's* task was cancelled, so a caller can tell its own
    ///   cancellation from a deadline that passed.
    public static func run<T: Sendable>(
        _ duration: Duration,
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T? {
        // No timer for a deadline a sleep can't count: it traps on one.
        guard let wait = timerWait(duration) else { return try await race(operation, against: nil) }
        return try await race(operation) { try? await Task.sleep(for: wait) }
    }

    /// `operation` against `expiry`, which returns once the deadline has
    /// passed, or against nothing when there is none: its value, or `nil`
    /// when the expiry came first.
    private static func race<T: Sendable>(
        _ operation: @escaping @Sendable () async throws -> T,
        against expiry: (@Sendable () async -> Void)?
    ) async throws -> T? {
        // A one-shot relay: whichever racer reports first is the answer.
        // Only the first element is read, and a finished stream ignores every
        // later yield, so "first wins" needs no lock of its own.
        let (stream, relay) = AsyncThrowingStream<T?, any Error>.makeStream()

        let work = Task {
            do {
                relay.yield(try await operation())
                relay.finish()
            } catch {
                relay.finish(throwing: error)
            }
        }
        let timer = Task {
            guard let expiry else { return }
            await expiry()
            relay.yield(nil)
            relay.finish()
        }
        defer {
            work.cancel()
            timer.cancel()
        }

        var results = stream.makeAsyncIterator()
        let first = try await results.next()
        // A cancelled caller ends the iteration rather than throwing, which
        // would otherwise read as an expiry, and `nil` is what a caller
        // degrades on. So the cancellation check comes before the value is
        // trusted, not after.
        try Task.checkCancellation()
        return first ?? nil
    }

    /// The longest wait a deadline sets a timer for: about 68 years, far past
    /// any budget and well inside what a sleep can count. A `Duration` holds
    /// far more (`.seconds(Int.max)`), and a sleep traps on what it can't count.
    static let longestWait: Duration = .seconds(Int(Int32.max))

    /// The timer's wait for `duration`: none for zero or less, and no timer at
    /// all for one past `longestWait`.
    static func timerWait(_ duration: Duration) -> Duration? {
        guard duration > .zero else { return .zero }
        guard duration <= longestWait else { return nil }
        return duration
    }

    /// The same race against an instant on `clock`: what is left of a budget
    /// begun earlier, which is how `AskEngine` gives a whole turn one
    /// deadline. Nothing left, and nothing is started, since an operation
    /// begun only to be abandoned would go on running. Nor for a caller
    /// already cancelled, which throws `CancellationError` at once: a warm a
    /// question has stopped would otherwise still write its seed or send its
    /// request (`AskWarmer`).
    static func run<T: Sendable>(
        until deadline: ContinuousClock.Instant,
        on clock: AskClock,
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T? {
        try Task.checkCancellation()
        let remaining = deadline - clock.now()
        guard remaining > .zero else {
            try Task.checkCancellation()
            return nil
        }
        guard timerWait(remaining) != nil else { return try await race(operation, against: nil) }
        return try await race(operation) { try? await clock.sleep(deadline) }
    }

    /// The same, for work that can have little left to do when its deadline passes:
    /// it has until `later` where `isNearlyDone` says so then.
    static func run<T: Sendable>(
        until deadline: ContinuousClock.Instant,
        or later: ContinuousClock.Instant,
        where isNearlyDone: @escaping @Sendable () -> Bool,
        on clock: AskClock,
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T? {
        try Task.checkCancellation()
        guard deadline > clock.now() else { return nil }
        return try await race(operation) {
            try? await clock.sleep(deadline)
            if later > deadline, isNearlyDone() { try? await clock.sleep(later) }
        }
    }

    /// One of a session's own reads, such as its transcript's tool calls,
    /// its usage or its window, inside the turn's deadline: nil once the
    /// deadline has passed, or when the caller lets go.
    ///
    /// The session is the host's when its seam builds its own, and a read
    /// that never returns would otherwise hold the turn in flight past any
    /// deadline and any Stop, and every question after it.
    static func read<T: Sendable>(
        until deadline: ContinuousClock.Instant,
        on clock: AskClock,
        _ read: @escaping @Sendable () async -> T
    ) async -> T? {
        try? await run(until: deadline, on: clock, read)
    }
}

/// What a deadline is counted on: the continuous clock, or a test's, which
/// moves only when the test moves it (`AskEngine`'s internal initializer).
nonisolated package struct AskClock: Sendable {
    let now: @Sendable () -> ContinuousClock.Instant
    /// Returns once `now` has reached the instant, or throws when the task
    /// sleeping is cancelled first.
    let sleep: @Sendable (_ until: ContinuousClock.Instant) async throws -> Void

    package init<C: Clock>(_ clock: C) where C.Instant == ContinuousClock.Instant {
        now = { clock.now }
        sleep = { try await clock.sleep(until: $0, tolerance: nil) }
    }

    package static let continuous = AskClock(ContinuousClock())
}
