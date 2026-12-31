#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import Synchronization
import Testing

@testable import AskCore

/// One standalone answer for a caller the system times, an App Intent: its
/// progress moves for as long as it takes, and it always ends, in an answer, a
/// failure or a stop.
///
/// **The pace runs on a clock of its own** (`TestClock`), apart from the
/// engine's, which stands still, so a test moves one second of waiting at a
/// time, no turn's deadline passes under it, and nothing here races the wall
/// clock.
@Suite(.hangBackstop) @MainActor struct AskPacedAnswerTests {

    private func makeEngine(
        domain: FakeDomain = FakeDomain(),
        states: [AskTierState] = [.serving(.onDevice)]
    ) -> (AskEngine<FakeDomain>, FakeSeam) {
        let seam = FakeSeam(status: AskModelStatus(), states: states, bridge: domain.bridge)
        return (AskEngine(domain: domain, seam: seam, log: FakeLogSink(), clock: .standing), seam)
    }

    private func grounded(_ text: String) -> FakeSession.Script {
        FakeSession.Script(snapshots: [.answering(text)], toolCallsAfter: 1)
    }

    /// Move `clock` a second, once the pace is waiting for one, and wait for
    /// `progress` to hear of it.
    private func waitASecond(_ clock: TestClock, _ progress: Progress) async throws {
        let before = progress.completedUnitCount
        await yieldUntil { clock.sleepers == 1 }
        clock.advance(by: .seconds(1))
        try await spin("the progress to move") { progress.completedUnitCount > before }
    }

    // MARK: - Progress

    /// The system ends an intent that has reported nothing for 30 seconds, and
    /// a turn can be silent for longer: a model reasoning, or a tool waiting
    /// on a slow server.
    @Test func progressMovesEverySecondOfASilentTurnAndNeverReachesTheEnd() async throws {
        let (engine, seam) = makeEngine()
        let session = seam.session(for: .onDevice)
        session.script(FakeSession.Script(hangs: true))
        let clock = TestClock()
        let progress = Progress()
        let siri = Task { try await engine.answerOnce("q", reporting: progress, on: AskClock(clock)) }
        defer { siri.cancel() }
        try await spin("the generation to start") { !session.prompts.withLock { $0.isEmpty } }
        for _ in 0..<120 {
            try await waitASecond(clock, progress)
            #expect(progress.completedUnitCount < progress.totalUnitCount)
        }
        #expect(progress.fractionCompleted > 0.5)
    }

    /// An hour in, a report is still further along than the last: whole units
    /// run out on a scale too coarse, and a report of the same number is none.
    @Test func everyLaterMomentReadsFurtherAlong() {
        var last: Int64 = 0
        for second in 1...3600 {
            let units = AskPace.units(after: .seconds(second), events: 0)
            #expect(units > last)
            last = units
        }
        #expect(last < AskPace.total)
        #expect(AskPace.units(after: .seconds(5), events: 1) > AskPace.units(after: .seconds(5), events: 0))
        #expect(AskPace.units(after: .zero, events: 0) == 0)
    }

    /// What the turn does moves it too, with no time passing.
    @Test func theTurnsOwnEventsMoveProgress() async throws {
        let (engine, seam) = makeEngine()
        var script = grounded("Answer.")
        script.holdsAfterSnapshots = true
        let session = seam.session(for: .onDevice)
        session.script(script)
        let progress = Progress()
        let siri = Task { try await engine.answerOnce("q", reporting: progress, on: AskClock(TestClock())) }
        defer { siri.cancel() }
        try await session.generationIsHeld()
        try await spin("the events to move the progress") { progress.completedUnitCount > 0 }
        #expect(progress.completedUnitCount < progress.totalUnitCount)
        session.releaseGeneration()
        #expect(try await valueOf(siri).text == "Answer.")
        #expect(progress.completedUnitCount == progress.totalUnitCount)
    }

    /// A long answer is dozens of snapshots, and prose that grows isn't a
    /// step: counted, they would run the progress to its end in a second.
    @Test func onlyTheFirstWordsCountAsAStep() async {
        let progress = Progress()
        let pace = AskPace(progress, clock: AskClock(TestClock()))
        await pace.hear(AskTurnEvent<FakeRow>.partial("One"))
        let afterTheFirst = progress.completedUnitCount
        #expect(afterTheFirst > 0)
        for length in 2..<60 {
            await pace.hear(AskTurnEvent<FakeRow>.partial(String(repeating: "word ", count: length)))
        }
        #expect(progress.completedUnitCount == afterTheFirst)
    }

    /// An attempt thrown away starts the turn over, and the progress goes on
    /// from where it was: a bar that falls back reads as broken.
    @Test func aRestartNeverMovesProgressBack() async {
        let progress = Progress()
        let pace = AskPace(progress, clock: AskClock(TestClock()))
        await pace.hear(AskTurnEvent<FakeRow>.partial("One"))
        let before = progress.completedUnitCount
        await pace.hear(AskTurnEvent<FakeRow>.restarted(.onDevice))
        #expect(progress.completedUnitCount > before)
    }

    /// A turn given up on can't always notice, and the events it had already
    /// sent are still read: none of them may move an intent that is over.
    @Test func nothingMovesTheProgressOfATurnThatIsOver() async {
        let stopped = Progress()
        let pace = AskPace(stopped, clock: AskClock(TestClock()))
        await pace.hear(AskTurnEvent<FakeRow>.tier(.onDevice))
        let before = stopped.completedUnitCount
        await pace.stop()
        await pace.hear(AskTurnEvent<FakeRow>.partial("Late."))
        #expect(stopped.completedUnitCount == before)

        let answered = Progress()
        let other = AskPace(answered, clock: AskClock(TestClock()))
        await other.finish()
        await other.hear(AskTurnEvent<FakeRow>.partial("Late."))
        #expect(answered.completedUnitCount == answered.totalUnitCount)
    }

    @Test func aFailedTurnNeverReachesTheEnd() async {
        let (engine, _) = makeEngine(states: [.down(.onDevice, .appleIntelligenceOff)])
        let progress = Progress()
        await #expect(throws: AskError.modelUnavailable(.appleIntelligenceOff)) {
            try await engine.answerOnce("q", reporting: progress, on: AskClock(TestClock()))
        }
        #expect(progress.completedUnitCount < progress.totalUnitCount)
    }

    // MARK: - What comes before the question

    /// Nothing to ask, so nothing is done: no step of the app's, which may go
    /// to the network, no read of the models and no question.
    @Test(arguments: ["", "  \n ", "\u{200E}\u{E0041}"])
    func aBlankQuestionFailsAtOnce(question: String) async {
        let (engine, seam) = makeEngine()
        let prepared = CallCount()
        let progress = Progress()
        await #expect(throws: AskError.couldNotAnswer) {
            try await engine.answerOnce(question, reporting: progress, after: { prepared.record() }, on: AskClock(TestClock()))
        }
        #expect(prepared.recorded == 0)
        #expect(seam.refreshes.withLock { $0 } == 0)
        #expect(seam.session(for: .onDevice).prompts.withLock { $0 }.isEmpty)
        #expect(progress.completedUnitCount == 0)
    }

    /// A process Siri launched cold has read no tier, so a domain that asks
    /// its status what can serve (`AskDomain.deterministicAnswer(for:)`) would
    /// answer as though nothing could.
    @Test func theStatusIsReadAndTheAppsStepRunBeforeTheQuestion() async throws {
        let domain = FakeDomain()
        let (engine, seam) = makeEngine(domain: domain)
        seam.session(for: .onDevice).script(grounded("Answer."))
        domain.deterministicHold.arm()
        let prepared = CallCount()
        let siri = Task {
            try await engine.answerOnce("q", reporting: Progress(), after: { prepared.record() }, on: AskClock(TestClock()))
        }
        defer { siri.cancel() }
        await domain.deterministicHold.isReached()
        #expect(prepared.recorded == 1)
        #expect(seam.refreshes.withLock { $0 } == 1)
        domain.deterministicHold.release()
        #expect(try await valueOf(siri).text == "Answer.")
    }

    /// The progress keeps the system from ending an intent that hangs, so
    /// nothing before the question may hang it: past the turn's own length the
    /// question is asked without waiting for either.
    @Test(arguments: [true, false])
    func aStepThatNeverReturnsHoldsTheQuestionNoLongerThanATurn(appsStep: Bool) async throws {
        let (engine, seam) = makeEngine()
        seam.session(for: .onDevice).script(grounded("Answer."))
        let hold = appsStep ? TestHold() : seam.refreshHold
        hold.arm()
        defer { hold.release() }
        let clock = TestClock()
        let siri = Task {
            try await engine.answerOnce(
                "q", reporting: Progress(), after: { if appsStep { await hold.pass() } }, on: AskClock(clock)
            )
        }
        defer { siri.cancel() }
        await hold.isReached()
        #expect(seam.session(for: .onDevice).prompts.withLock { $0 }.isEmpty)
        // The pace's sleep and the wait's: both are waiting before it moves.
        await yieldUntil { clock.sleepers == 2 }
        clock.advance(by: engine.domain.turnDeadline)
        #expect(try await valueOf(siri).text == "Answer.")
    }

    // MARK: - The limit

    /// The failure comes at the limit, though the turn it gives up on can't
    /// notice it was stopped.
    @Test func aTurnPastTheLimitFailsWithoutBeingWaitedFor() async throws {
        let (engine, seam) = makeEngine()
        let session = seam.session(for: .onDevice)
        var script = grounded("Too late.")
        script.holdsAfterSnapshots = true
        session.script(script)
        let clock = TestClock()
        let progress = Progress()
        let siri = Task {
            try await engine.answerOnce("q", reporting: progress, within: .seconds(20), on: AskClock(clock))
        }
        defer { siri.cancel() }
        try await session.generationIsHeld()
        defer { session.releaseGeneration() }
        clock.advance(by: .seconds(20))
        await #expect(throws: AskError.couldNotAnswer) { try await valueOf(siri) }
        #expect(progress.completedUnitCount < progress.totalUnitCount)
        // And nothing is left counting: no second goes on being reported.
        await yieldUntil { clock.sleepers == 0 }
    }

    /// The limit is what the person waits, so it counts the app's step too.
    @Test func theLimitCountsTheStepBeforeTheQuestion() async throws {
        let (engine, seam) = makeEngine()
        let hold = TestHold()
        hold.arm()
        defer { hold.release() }
        let clock = TestClock()
        let siri = Task {
            try await engine.answerOnce(
                "q", reporting: Progress(), within: .seconds(20), after: { await hold.pass() }, on: AskClock(clock)
            )
        }
        defer { siri.cancel() }
        await hold.isReached()
        // The pace's sleep, the step's wait and the limit's.
        await yieldUntil { clock.sleepers == 3 }
        clock.advance(by: .seconds(20))
        await #expect(throws: AskError.couldNotAnswer) { try await valueOf(siri) }
        #expect(seam.session(for: .onDevice).prompts.withLock { $0 }.isEmpty)
    }

    @Test func anAnswerInsideTheLimitIsTheAnswer() async throws {
        let (engine, seam) = makeEngine()
        seam.session(for: .onDevice).script(grounded("In time."))
        let answer = try await engine.answerOnce(
            "q", reporting: Progress(), within: .seconds(20), on: AskClock(TestClock())
        )
        #expect(answer.text == "In time.")
    }

    // MARK: - Stops

    @Test(arguments: [nil, Duration.seconds(20)])
    func aStopStaysAStop(limit: Duration?) async throws {
        let (engine, seam) = makeEngine()
        let session = seam.session(for: .onDevice)
        session.script(FakeSession.Script(hangs: true))
        let progress = Progress()
        let siri = Task {
            try await engine.answerOnce("q", reporting: progress, within: limit, on: AskClock(TestClock()))
        }
        try await spin("the generation to start") { !session.prompts.withLock { $0.isEmpty } }
        siri.cancel()
        let result = await siri.result
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(progress.completedUnitCount < progress.totalUnitCount)
        try await spin("the generation to be let go") { session.generationsCancelled.withLock { $0 } >= 1 }
    }

    /// The framework's own stop isn't the person's: told as a stop, Siri would
    /// say the person had cancelled.
    @Test func aStopFromBelowIsAnAnswerThatCouldNotBeGiven() async {
        let (engine, seam) = makeEngine()
        seam.session(for: .onDevice).script(FakeSession.Script(error: CancellationError()))
        await #expect(throws: AskError.couldNotAnswer) {
            try await engine.answerOnce("q", reporting: Progress(), on: AskClock(TestClock()))
        }
    }
}

#endif
