import Testing

// **Every wait here lasts until what it waits for comes, with no deadline of
// its own.** Swift Testing starts every test in a target at once, so the time a
// wait takes is the run's, not the one call it waits on, and a run starved of
// CPU outgrows any deadline: a 15 s give-up recorded 144 to 167 issues a run
// on work still coming (#166), and a wait that gave up before a call reached
// its park left the test waiting on a park nothing let go. So a wait ends only
// when its condition holds or its test is cancelled, which is what the suites'
// time limit does to a test that runs past it: the one bound left, a backstop
// for a hang, which reports the wait it stopped (`stoppedWaiting(at:)`).
//
// Compiled into AskCoreTests and, through a link, AskUITests: edit this file,
// never the link.

/// Yield until `condition` holds: a park has its waiter, a warm is being
/// held, a turn has reached the point a test acts at.
///
/// **Yielding, not sleeping,** because the test acts the moment the condition
/// holds: a turn stopped mid-stream has to be stopped while it is mid-stream.
/// **Cancellable,** because a bare `while … { await Task.yield() }` whose
/// condition never comes true hangs the run: the suite's time limit cancels
/// the test, and a loop that never looks at cancellation spins on past it, the
/// process with it.
nonisolated func yieldUntil(sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async {
    while !condition() {
        guard !Task.isCancelled else { return stoppedWaiting(at: sourceLocation) }
        await Task.yield()
    }
}

/// Wait until `condition` holds, polling a millisecond apart so a wait holds
/// no core: a generation has started, a stopped one has been let go, an
/// actor's queue has its waiter.
///
/// It throws once its test is cancelled, so the test stops at the wait,
/// under the name of what it waited for, rather than going on past one that
/// never came. `aReaderLettingTheStreamGoStopsTheTurn`, on a gate at a load
/// average in the hundreds, went on past a bounded wait, cancelled a turn
/// whose generation hadn't started, and waited out a second bound for a count
/// that could no longer come.
nonisolated func spin(
    _ what: String,
    sourceLocation: SourceLocation = #_sourceLocation,
    until condition: @Sendable () async -> Bool
) async throws {
    while !(await condition()) {
        await Task.yield()
        do {
            try await Task.sleep(for: .milliseconds(1))
        } catch {
            stoppedWaiting(for: what, at: sourceLocation)
            throw error
        }
    }
}

/// `task`'s value, with no deadline of its own. A bare `await task.value`
/// outlasts its test's cancellation, so a task that never ends would hold the
/// run past the suite's time limit; here that limit cancels `task` too, which
/// ends a turn or a queued generation that hears it.
nonisolated func valueOf<Success: Sendable>(_ task: Task<Success, Never>) async -> Success {
    await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
}

/// `valueOf(_:)`, for a task that throws.
nonisolated func valueOf<Success: Sendable>(_ task: Task<Success, any Error>) async throws -> Success {
    try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
}

/// What a wait records when its test is cancelled first: where it waited,
/// which the time limit's own issue doesn't say.
nonisolated func stoppedWaiting(for what: String? = nil, at sourceLocation: SourceLocation) {
    let waited = what.map { " for \($0)" } ?? ""
    Issue.record(
        "Stopped waiting\(waited): the test was cancelled first, by its suite's time limit",
        sourceLocation: sourceLocation
    )
}

extension Trait where Self == TimeLimitTrait {
    /// The time limit of every suite in AskCoreTests and AskUITests: a
    /// backstop for a hang, set past the longest a passing test lasts, which
    /// here is the whole target's run.
    ///
    /// **A test here lasts as long as its run.** Swift Testing starts every
    /// test in a target at once, in parallel by default, and these suites
    /// take the package's default isolation, the main actor, so they share
    /// one executor and a limit counted per test counts the run: 3 s for
    /// AskUITests alone on an idle Mac, 56 to 58 s at four runs at once beside
    /// 120 busy processes, against the one minute this replaced.
    ///
    /// **A bound past the run, not `.serialized`.** Apple's "Limiting the
    /// running time of tests" sets a time limit "as an upper bound" for a test
    /// that "might stall indefinitely", and `.serialized` is for tests that
    /// share state, which these don't: it orders a suite's own tests and not
    /// "a test relative to its peers or to unrelated tests". Serialized, the
    /// 85 AskUI suites still overlapped on the main actor: AskUITests alone
    /// took 12.6 s idle rather than 3, and under the same harness, with other
    /// work on the Mac besides, a run took 101 s and one parameterized test,
    /// its cases now one at a time, 45 s. Five minutes is three times the
    /// longest loaded run measured.
    static var hangBackstop: Self { .timeLimit(.minutes(5)) }
}

extension Duration {
    /// A deadline no test outlives, past `hangBackstop`: for a test that
    /// isn't about the deadline, where the code it drives counts one on the
    /// wall clock and takes no other (the generation gate's watchdog, the
    /// store's read of the overview, `AskEval`). An engine takes a clock, so a
    /// test hands it a `TestClock` instead.
    ///
    /// **A test's own waits count against such a deadline.** Between a call
    /// and the test letting it go, the test waits its turn on the main actor
    /// behind every other test of the run, so under load a deadline sized for
    /// one call, 45 s for a turn or 90 s for a generation, passes while
    /// nothing is slow but the run.
    nonisolated static var pastTheTimeLimit: Duration { .seconds(3_600) }
}
