#if canImport(FoundationModels) && !os(tvOS)

package import Foundation

extension AskEngine {
    /// `answerOnce(_:)` for a caller the system times, as it does an App
    /// Intent: `progress` moves at least once a second until this returns, and
    /// this always returns.
    ///
    /// `progress` is complete only with the answer. Once this has returned or
    /// thrown, nothing the turn still does moves it.
    ///
    /// - Parameters:
    ///   - progress: What the system watches. This sets its unit counts.
    ///   - limit: How long to wait for the answer, with the status and
    ///     `prepare` counted. Past it this throws `AskError.couldNotAnswer`
    ///     without waiting for the turn, which is stopped. With none, the turn
    ///     has `AskDomain.turnDeadline`.
    ///   - prepare: Run before the question, beside the read of the models.
    ///     One that takes as long as a turn may is left behind.
    /// - Throws: What `answerOnce(_:)` throws.
    @concurrent
    nonisolated package func answerOnce(
        _ question: String,
        reporting progress: Progress,
        within limit: Duration? = nil,
        after prepare: @escaping @Sendable () async -> Void = {},
        on clock: AskClock = .continuous
    ) async throws -> AskAnswer<Domain.Row> {
        // The engine's own test of a question with nothing in it, made before
        // `prepare`, which may go to the network.
        guard !AskPrompt.clampQuestion(AskPrompt.droppingInvisibles(question)).isEmpty else {
            throw AskError.couldNotAnswer
        }
        let started = clock.now()
        let pace = AskPace(progress, clock: clock)
        async let _: Void = pace.keepMoving()
        do {
            let turn = { @Sendable in
                try await self.prepareToAnswer(prepare, until: started + self.domain.turnDeadline, on: clock)
                return try await self.answerOnce(question, pacing: pace)
            }
            let answer = if let limit {
                try await AskDeadline.run(until: started + limit, on: clock, turn)
            } else {
                try await turn()
            }
            guard let answer else { throw AskError.couldNotAnswer }
            await pace.finish()
            return answer
        } catch {
            await pace.stop()
            // A stop from below, the framework's own, isn't the caller's.
            throw error is CancellationError && !Task.isCancelled ? AskError.couldNotAnswer : error
        }
    }

    /// Read the models and run the app's step, side by side.
    ///
    /// **The models first of all**: a process the system launched for this one
    /// question has read none, so a domain that looks at its status to answer
    /// without a model (`AskDomain.deterministicAnswer(for:)`) would find that
    /// nothing can serve.
    ///
    /// **Neither is waited for past `deadline`.** Both can wait on a network,
    /// and moving progress keeps the system from ending a wait that never
    /// would.
    @concurrent
    nonisolated private func prepareToAnswer(
        _ prepare: @escaping @Sendable () async -> Void,
        until deadline: ContinuousClock.Instant,
        on clock: AskClock
    ) async throws {
        _ = try await AskDeadline.run(until: deadline, on: clock) {
            async let status: Void = self.refreshStatus()
            async let prepared: Void = prepare()
            _ = await (status, prepared)
        }
    }

    @concurrent
    nonisolated private func answerOnce(_ question: String, pacing pace: AskPace) async throws -> AskAnswer<Domain.Row> {
        var answer: AskAnswer<Domain.Row>?
        for try await event in ask(question, mode: .standalone) {
            await pace.hear(event)
            if case .answer(let value) = event { answer = value }
        }
        // A cancelled caller ends the stream rather than failing it.
        try Task.checkCancellation()
        guard let answer else { throw AskError.couldNotAnswer }
        return answer
    }
}

/// Moves a `Progress` through a turn nobody knows the length of.
///
/// The system ends an App Intent 30 seconds after the last progress it
/// reported, and a turn can go that long without a word, so time moves it as
/// well as the turn's events: each second, and each event, covers part of what
/// is left. It slows as it goes, it never stands still, and it never reaches
/// the end, which is the answer's to reach.
actor AskPace {
    /// Fine enough that an hour in, one more second is still whole units: a
    /// report of the same count is no report.
    static let total: Int64 = 10_000_000

    private let progress: Progress
    private let clock: AskClock
    private let started: ContinuousClock.Instant
    private var events = 0
    private var hasWords = false
    private var isOver = false

    init(_ progress: Progress, clock: AskClock) {
        self.progress = progress
        self.clock = clock
        started = clock.now()
        progress.totalUnitCount = Self.total
        progress.completedUnitCount = 0
    }

    /// Report once a second, until the task running this is cancelled.
    func keepMoving() async {
        while (try? await clock.sleep(clock.now() + .seconds(1))) != nil { report() }
    }

    /// Report an event of the turn's. Prose counts once, at its first words: a
    /// long answer is dozens of snapshots, and each would count as a step.
    func hear<Row>(_ event: AskTurnEvent<Row>) {
        if case .partial = event {
            guard !hasWords else { return }
            hasWords = true
        }
        events += 1
        report()
    }

    func finish() {
        isOver = true
        progress.completedUnitCount = Self.total
    }

    /// Leave the progress where it is. A turn given up on can't always notice,
    /// and what it goes on to say moves nothing.
    func stop() { isOver = true }

    private func report() {
        guard !isOver else { return }
        progress.completedUnitCount = Self.units(after: clock.now() - started, events: events)
    }

    /// How far along a turn reads once it has run for `time` and said `events`
    /// things: half way at 15 seconds, an event counting for two of them.
    static func units(after time: Duration, events: Int) -> Int64 {
        let seconds = time / .seconds(1) + Double(events) * 2
        return Int64(Double(total) * seconds / (seconds + 15))
    }
}

#endif
