#if canImport(FoundationModels) && !os(tvOS)

import Testing
@testable import AskCore

/// **One generation, with no engine and no thread behind it**: what it hands
/// back says all the engine has to know, what became of its session included.
@Suite(.hangBackstop) struct AskGenerationTests {
    private typealias Stream = AsyncThrowingStream<AskTurnEvent<FakeRow>, any Error>

    /// What one generation of `script` on device gave its turn, or threw, and
    /// what the reader's stream carried. Its turn's deadline is on a clock
    /// that stands still: with no engine, whose actor a generation runs on in
    /// an app, each of its steps waits its turn on the main actor behind the
    /// rest of the run, which outlasted 45 s of the wall clock under load.
    private func generate(
        _ script: FakeSession.Script, domain: FakeDomain = FakeDomain()
    ) async throws -> (result: Result<AskGenerated<FakeRow>, any Error>, recording: TurnRecording, stats: AskTurnStats?) {
        let seam = FakeSeam(status: AskModelStatus(), bridge: domain.bridge)
        let log = FakeLogSink()
        let clock = AskClock.standing
        let setup = AskEngineSetup(domain: domain, seam: seam, log: log, clock: clock)
        let maker = AskSessionMaker(
            setup: setup, checks: AskDomainChecks(AskDomainMistakeLog(osLog: AskOSLogSink(subsystem: "AskKit.tests"), log: log))
        )
        seam.session(for: .onDevice).script(script)
        let started = clock.now()
        let deadline = started + domain.turnDeadline
        let open = try #require(try await maker.make(for: .onDevice, isConversation: true, deadline: deadline))
        let (stream, continuation) = Stream.makeStream()
        let turn = AskEngineTurn<FakeRow>(
            question: "what should I play?", mode: .conversation, images: [], scope: nil, chat: 0,
            started: started, deadline: deadline, drawn: AskDrawn(), continuation: continuation
        )
        let generation = AskGeneration(
            setup: setup, turn: turn, open: open, prompt: AskWrittenPrompt(sent: "sent", recorded: "recorded")
        )
        let result: Result<AskGenerated<FakeRow>, any Error>
        do { result = .success(try await generation.run()) } catch { result = .failure(error) }
        continuation.finish()
        return (result, await record(stream), turn.drawn.stats)
    }

    /// **What became of its session is in the result**: one that finished
    /// goes on, one that reached the cap ends at its answer, with the runaway
    /// on it, and one the engine stopped lost its exchange to the rollback.
    /// Each is the whole answer the reader's stream ended on.
    @Test func theResultSaysWhatItsSessionIsStillGoodFor() async throws {
        let prose = "Play **Rumours**."
        let cases: [(FakeSession.Script, AskGenerated<FakeRow>.Session)] = [
            (.init(snapshots: [.answering(prose)], toolCallsAfter: 1), .goesOn),
            (.init(snapshots: [.answering(prose, followUps: ["Why?"], reachedTokenCap: true)], toolCallsAfter: 1), .endsAtTheAnswer),
            (.init(snapshots: [.answering(prose + "」}ctrl46```json")], hangsAfterSnapshots: true, toolCallsAfter: 1), .isLost)
        ]
        for (script, session) in cases {
            let (result, recording, stats) = try await generate(script)
            let generated = try result.get()
            #expect(generated.session == session)
            #expect(generated.answer.text == prose && generated.answer.grounding == .toolCall)
            #expect(recording.answer == generated.answer && recording.afterAnswer.isEmpty)
            #expect(stats?.toolCalls == 1)
        }
    }

    /// **An answer nothing grounded is thrown, never drawn** (house rule 2),
    /// with the reply it was stopped at where the engine stopped it: what the
    /// grounded retry seeds its re-ask with, handed on in the error and not
    /// left in the engine.
    @Test func anUngroundedAnswerIsThrownWithTheReplyItWasStoppedAt() async throws {
        let (finished, drewNothing, stats) = try await generate(.init(snapshots: [.answering("Unread.")]))
        let ungrounded = try #require(throws: AskUngroundedAnswer.self) { try finished.get() }
        #expect(ungrounded.stopped == nil)
        #expect(drewNothing.partials.isEmpty && drewNothing.answer == nil)
        #expect(stats?.grounding == .nothing)

        let (stopped, _, _) = try await generate(
            .init(snapshots: [.answering("Unread.」}ctrl46```json")], hangsAfterSnapshots: true)
        )
        let cut = try #require(throws: AskUngroundedAnswer.self) { try stopped.get() }
        #expect(cut.stopped?.answer == "Unread.")
    }
}

#endif
