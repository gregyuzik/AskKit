import Foundation
import Synchronization
import Testing

@testable import AskCore

@Suite(.hangBackstop) struct AskDeadlineTests {

    @Test func returnsTheValueWhenTheWorkWins() async throws {
        let value = try await AskDeadline.run(.seconds(5)) { "done" }
        #expect(value == "done")
    }

    @Test func returnsNilWhenTheDeadlineWins() async throws {
        // The work, here and below, waits past the time limit, so only the
        // deadline can win: work of five seconds could beat a timer a loaded
        // run kept from a thread for that long.
        let value = try await AskDeadline.run(.milliseconds(50)) { () -> String in
            try? await Task.sleep(for: .pastTheTimeLimit)
            return "too late"
        }
        #expect(value == nil)
    }

    @Test func aDeadlineNoTimerCanHoldIsNoDeadline() async throws {
        // A sleep traps on the first of these, and the second is past the
        // longest wait: the race sets no timer for either, and the work it
        // was given wins.
        for duration in [Duration.seconds(Int.max), .seconds(Int64(Int32.max) + 1)] {
            let value = try await AskDeadline.run(duration) { () -> String in
                try? await Task.sleep(for: .milliseconds(20))
                return "done"
            }
            #expect(value == "done", "\(duration)")
            #expect(AskDeadline.timerWait(duration) == nil)
        }
    }

    @Test func theLongestWaitSetsATimer() {
        // The edge of what a timer is set for, from either side.
        #expect(AskDeadline.timerWait(AskDeadline.longestWait) == AskDeadline.longestWait)
        #expect(AskDeadline.timerWait(AskDeadline.longestWait + .nanoseconds(1)) == nil)
        #expect(AskDeadline.timerWait(.nanoseconds(1)) == .nanoseconds(1))
    }

    @Test func aDeadlineAlreadyPastGivesUp() async throws {
        let value = try await AskDeadline.run(.seconds(-5)) { () -> String in
            try? await Task.sleep(for: .pastTheTimeLimit)
            return "too late"
        }
        #expect(value == nil)
        #expect(AskDeadline.timerWait(.seconds(-5)) == .zero)
        #expect(AskDeadline.timerWait(.zero) == .zero)
    }

    @Test func rethrowsWhatTheOperationThrew() async {
        await #expect(throws: AskError.self) {
            _ = try await AskDeadline.run(.seconds(5)) { () -> String in
                throw AskError.refused
            }
        }
    }

    @Test func aThrownErrorArrivesUnchanged() async throws {
        do {
            _ = try await AskDeadline.run(.seconds(5)) { () -> String in
                throw AskError.quotaReached(resetDate: nil)
            }
            Issue.record("expected a throw")
        } catch let error as AskError {
            #expect(error == .quotaReached(resetDate: nil))
        }
    }

    @Test func aCancelledCallerThrowsCancellationNotAnExpiry() async throws {
        // The distinction is deliberate: nil is what a caller degrades on, and
        // the reader leaving is not the same event as the ceiling.
        let task = Task { () -> String? in
            try await AskDeadline.run(.seconds(10)) { () -> String in
                try? await Task.sleep(for: .seconds(10))
                return "never"
            }
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func aSubSecondDurationIsHonoured() async throws {
        let value = try await AskDeadline.run(.milliseconds(50)) { () -> Int in
            try? await Task.sleep(for: .pastTheTimeLimit)
            return 1
        }
        #expect(value == nil)
    }

    @Test func theWorkIsCancelledWhenTheDeadlineWins() async throws {
        // The expiry ABANDONS: it cancels and returns without waiting. What is
        // pinned here is that the cancellation is delivered at all.
        //
        // Heard through a stream the abandoned body writes to, rather than
        // slept past: a fixed margin is a guess about how long a cancellation
        // takes to be delivered, and a busy machine, such as one running the
        // push gate's builds, outlasts the guess. The stream buffers, so a
        // body that hears its cancellation before this test waits is still
        // heard: a continuation stored by a child task the body could outrun
        // was resumed by nobody, and held the run for good. The wait ends if
        // the test is cancelled, so a body never cancelled fails this at the
        // suite's time limit rather than holding the run; the body finishes
        // the stream however its sleep ends, for one that ends some other way.
        //
        // **The body waits past the time limit, so only the cancellation ends
        // it.** One that could finish first raced the deadline on the wall
        // clock, and in a run that kept the timer from a thread for five
        // seconds the work won: no cancellation came, and the continuation it
        // was to resume was never resumed.
        let (cancellations, cancellation) = AsyncStream<Void>.makeStream()

        _ = try await AskDeadline.run(.milliseconds(50)) { () -> String in
            do {
                try await Task.sleep(for: .pastTheTimeLimit)
            } catch {
                cancellation.yield()
            }
            cancellation.finish()
            return "x"
        }
        var heard = false
        for await _ in cancellations {
            heard = true
            break
        }
        #expect(heard, "the abandoned body never heard its cancellation")
    }

    // MARK: - What makes this a race and not a task group
    //
    // Both cases pin a property the type exists FOR and that no other test
    // here checks: an expiry abandons rather than awaits, and the work runs
    // off the caller's actor.

    @Test func expiryDoesNotWaitForWorkThatCannotNoticeCancellation() async throws {
        // A task-group race awaits every child before it returns, so it gives up
        // only as fast as the work it bounds chooses to notice `cancelAll()` —
        // and the work under these budgets largely cannot. The work here waits
        // on a continuation, which no cancellation reaches, until the test lets
        // it go.
        //
        // **Asserted as an order, not a duration.** Timing the wall clock
        // around a blocking `usleep` would hold a thread of the cooperative
        // pool, which the deadline's own timer needs, so a small runner could
        // fail it with nothing wrong.
        let work = Latch()
        let finished = Mutex(false)
        // A deadline that waited for the work would wait for ever, so the
        // suite's time limit, which cancels this test, lets the work go: a
        // regression fails instead of hanging. A backstop of 30 s let it go
        // under a deadline that had passed long before, in a loaded run that
        // kept this test from the main actor for as long.
        let value = try await withTaskCancellationHandler {
            try await AskDeadline.run(.milliseconds(100)) { () async throws -> Int in
                await work.wait()
                finished.withLock { $0 = true }
                return 7
            }
        } onCancel: {
            work.open()
        }
        let workFinishedFirst = finished.withLock { $0 }
        work.open()
        #expect(value == nil)
        #expect(!workFinishedFirst, "the deadline waited on work that cannot be cancelled")
    }

    @MainActor
    @Test func theWorkRunsOffTheCallersActorEvenOnMain() async throws {
        // A turn's deadline is taken out from MainActor-isolated code, and the
        // work under it is a model round trip. Unstructured `Task {}` inherits
        // its enclosing context, so this is pinned rather than assumed: that
        // work must not land on the main thread. `pthread_main_np()`, because
        // `Thread.isMainThread` is banned from async contexts.
        let ranOffMain = try await AskDeadline.run(.seconds(5)) { pthread_main_np() == 0 }
        #expect(ranOffMain == true)
    }

    // MARK: - On the engine's clock

    // The race `AskEngine` runs, against an instant on its clock. On a
    // `TestClock` the deadline passes when the test moves it, so which racer
    // wins is the test's to say, at any load.

    @Test func onAClockThatStandsTheWorkWins() async throws {
        let clock = TestClock()
        let value = try await AskDeadline.run(until: clock.now + .nanoseconds(1), on: AskClock(clock)) { "done" }
        #expect(value == "done")
        #expect(clock.sleepers == 0, "the timer the work beat was left asleep")
    }

    @Test func theDeadlineWinsOnceTheClockReachesIt() async throws {
        let clock = TestClock()
        let started = Latch()
        let work = Latch()
        defer { work.open() }
        let deadline = clock.now + .seconds(1)
        let race = Task {
            try await AskDeadline.run(until: deadline, on: AskClock(clock)) { () -> String in
                started.open()
                await work.wait()
                return "too late"
            }
        }
        await started.wait()
        clock.advance(by: .seconds(1))
        #expect(try await race.value == nil)
    }

    @Test func anInstantNoTimerCanHoldIsNoDeadline() async throws {
        // As `aDeadlineNoTimerCanHoldIsNoDeadline`, for the race against an
        // instant: a sleep until one this far off traps, so no timer is set,
        // and the work it was given wins.
        let far = ContinuousClock().now + .seconds(Int.max)
        let value = try await AskDeadline.run(until: far, on: .continuous) { () -> String in
            try? await Task.sleep(for: .milliseconds(20))
            return "done"
        }
        #expect(value == "done")
    }

    @Test func aDeadlineTheClockHasReachedStartsNothing() async throws {
        let clock = TestClock()
        let ran = Mutex(false)
        let value = try await AskDeadline.run(until: clock.now, on: AskClock(clock)) { () -> String in
            ran.withLock { $0 = true }
            return "started"
        }
        #expect(value == nil)
        #expect(!ran.withLock { $0 })
    }

    /// A caller already cancelled starts nothing either: an operation begun
    /// only to be abandoned would go on running, as a seed or a request a
    /// stopped warm would otherwise still send.
    @Test func aCallerAlreadyCancelledStartsNothing() async throws {
        let clock = TestClock()
        let ran = Mutex(false)
        let gate = Latch()
        let race = Task {
            await gate.wait()
            return try await AskDeadline.run(until: clock.now + .seconds(1), on: AskClock(clock)) { () -> String in
                ran.withLock { $0 = true }
                return "started"
            }
        }
        race.cancel()
        gate.open()
        await #expect(throws: CancellationError.self) { try await race.value }
        #expect(!ran.withLock { $0 })
        #expect(clock.sleepers == 0)
    }

    @Test func aCancelledCallerOnAClockThrowsCancellationAndLeavesNoTimer() async throws {
        let clock = TestClock()
        let started = Latch()
        let work = Latch()
        defer { work.open() }
        let race = Task {
            try await AskDeadline.run(until: clock.now + .seconds(1), on: AskClock(clock)) { () -> String in
                started.open()
                await work.wait()
                return "never"
            }
        }
        await started.wait()
        race.cancel()
        await #expect(throws: CancellationError.self) { try await race.value }
        #expect(clock.sleepers == 0, "the cancelled race's timer was left asleep")
    }

    @Test func aTestClockWakesASleepOnlyAtItsInstant() async throws {
        let clock = TestClock()
        try await clock.sleep(until: clock.now)
        let woke = Latch()
        let sleep = Task {
            try await clock.sleep(until: clock.now + .seconds(1))
            woke.open()
        }
        while clock.sleepers == 0, !Task.isCancelled { await Task.yield() }
        clock.advance(by: .milliseconds(999))
        #expect(clock.sleepers == 1, "woken before its instant")
        clock.advance(by: .milliseconds(1))
        await woke.wait()
        try await sleep.value
    }
}

/// Something a task waits at until it is opened: before the wait, during it,
/// or after, and as often as anyone likes.
///
/// A continuation behind a lock, so no cancellation reaches the wait. That is
/// the point: it stands in for work that cannot notice being cancelled.
private nonisolated final class Latch: Sendable {
    private let state = Mutex<(isOpen: Bool, waiter: CheckedContinuation<Void, Never>?)>((false, nil))

    func wait() async {
        await withCheckedContinuation { continuation in
            let openAlready = state.withLock { state -> Bool in
                if state.isOpen { return true }
                state.waiter = continuation
                return false
            }
            if openAlready { continuation.resume() }
        }
    }

    func open() {
        let waiter = state.withLock { state -> CheckedContinuation<Void, Never>? in
            state.isOpen = true
            defer { state.waiter = nil }
            return state.waiter
        }
        waiter?.resume()
    }
}
