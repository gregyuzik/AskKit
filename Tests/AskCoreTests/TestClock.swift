import Synchronization

/// A clock a test moves by hand: an engine built on it ages its warm session
/// and counts its turn's deadline by it, so the deadline passes when the test
/// says and not when a loaded run gets round to it.
///
/// It starts at the continuous clock's now and stands there. A sleep returns
/// once `advance(by:)` has moved it to the instant slept until, at once when
/// it is there already, and throws `CancellationError` when its task is
/// cancelled first. Every sleeper is resumed exactly once, by whichever of
/// the three comes first, under the clock's own lock: `AskDeadline` cancels
/// the timer of every race the work won, and a sleeper left behind would hold
/// its task for good.
nonisolated final class TestClock: Clock, Sendable {
    typealias Instant = ContinuousClock.Instant

    private struct Sleeper {
        let until: Instant
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var now = ContinuousClock().now
        var sleepers: [Int: Sleeper] = [:]
        /// Sleeps cancelled before they were stored, so their arrival throws.
        var cancelledEarly: Set<Int> = []
        var nextID = 0
    }

    private let state = Mutex(State())

    var now: Instant { state.withLock { $0.now } }

    var minimumResolution: Duration { .zero }

    /// How many sleeps are waiting for the clock to move.
    var sleepers: Int { state.withLock { $0.sleepers.count } }

    func advance(by duration: Duration) {
        let due = state.withLock { state -> [CheckedContinuation<Void, any Error>] in
            state.now = state.now.advanced(by: duration)
            let now = state.now
            let due = state.sleepers.filter { $0.value.until <= now }
            for id in due.keys { state.sleepers[id] = nil }
            return due.values.map(\.continuation)
        }
        for sleeper in due { sleeper.resume() }
    }

    func sleep(until deadline: Instant, tolerance: Duration? = nil) async throws {
        let id = state.withLock { state in
            defer { state.nextID += 1 }
            return state.nextID
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                enum Arrival { case waits, due, cancelled }
                let arrival = state.withLock { state -> Arrival in
                    if state.cancelledEarly.remove(id) != nil { return .cancelled }
                    if state.now >= deadline { return .due }
                    state.sleepers[id] = Sleeper(until: deadline, continuation: continuation)
                    return .waits
                }
                switch arrival {
                case .waits: break
                case .due: continuation.resume()
                case .cancelled: continuation.resume(throwing: CancellationError())
                }
            }
        } onCancel: {
            let stored = state.withLock { state -> CheckedContinuation<Void, any Error>? in
                if let sleeper = state.sleepers.removeValue(forKey: id) { return sleeper.continuation }
                // Not stored yet, or already resumed: the first is caught as it
                // arrives, and the second leaves an id nothing will look for.
                state.cancelledEarly.insert(id)
                return nil
            }
            stored?.resume(throwing: CancellationError())
        }
    }
}
