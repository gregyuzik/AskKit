#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import FoundationModels
import Synchronization
import Testing
@testable import AskCore

/// **A request's tool calls are counted however it ends** (`AskTurnStats.toolCalls`,
/// the `[turn]` line and `AskDrawn.stats`, which an eval's step
/// reads): one the deadline cut, and one that failed, count the calls its
/// snapshots carried, as a finished one does. A step of fourteen calls that
/// failed at the deadline read 0.
extension AskEngineTests {
    /// Fourteen calls of a host's tool, which no collector hears of: only the
    /// session's own entries for the generation say they were made
    /// (`AskSession.newestToolEntries()`), as `AppleAskSession` keeps them
    /// from its response's snapshots.
    private static let fourteenCalls: [Transcript.Entry] = (1...14).map { index in
        .toolCalls(Transcript.ToolCalls([
            Transcript.ToolCall(id: "c\(index)", toolName: "host", arguments: GeneratedContent(properties: ["q": "\(index)"]))
        ]))
    }

    /// A Private Cloud Compute engine on `clock`, whose session keeps its
    /// newest generation's entries and whose transcript says nothing of the
    /// calls, as one the SDK rolled back would.
    private func makeCountingEngine(
        grounding: AskGroundingPolicy, clock: TestClock
    ) -> (AskEngine<FakeDomain>, FakeSession, FakeLogSink) {
        var domain = FakeDomain()
        domain.grounding = grounding
        domain.deadlineOverride.set(.seconds(30))
        let (engine, seam, log) = makeEngine(
            domain: domain, states: [.serving(.privateCloud), .down(.onDevice, .appleIntelligenceOff)], clock: clock
        )
        let session = seam.session(for: .privateCloud)
        session.keepsNewestEntries.withLock { $0 = true }
        session.transcriptHidesCalls.withLock { $0 = true }
        return (engine, session, log)
    }

    /// **Cut at the deadline, after the latch.** A turn that starts grounded
    /// (`.notRequired` here, an app's retrieval too) never reads the count to
    /// latch, and once the deadline has passed nothing is read of the
    /// session, so the count is what the snapshots carried as they came.
    @Test func aRequestTheDeadlineCutCountsTheCallsItsSnapshotsCarried() async throws {
        let clock = TestClock()
        let (engine, session, log) = makeCountingEngine(grounding: .notRequired, clock: clock)
        session.script(FakeSession.Script(
            snapshots: [.answering("You own fourteen")],
            hangsAfterSnapshots: true, hostToolCalls: 14, toolEntries: Self.fourteenCalls
        ))
        // The snapshot has been read, its count with it, before its prose
        // went out: the deadline passes there.
        let turn = AskDrawn<FakeRow>()
        let recording = await record(
            engine.ask("How many records do I own?", mode: .conversation, images: [], scope: nil, drawn: turn),
            advancing: clock, by: .seconds(30)
        )
        let answer = try #require(recording.answer)
        #expect(answer.isTruncated)
        #expect(answer.grounding == .toolCall)
        #expect(log.turns.withLock { $0 }.last?.toolCalls == 14)
        #expect(turn.stats?.toolCalls == 14)
    }

    /// **Failed.** A generation that throws after its calls still logs its
    /// stats, the calls among them: with none, an eval's step read the
    /// count of nothing.
    @Test func aRequestThatFailsCountsTheCallsItsSnapshotsCarried() async throws {
        let clock = TestClock()
        let (engine, session, log) = makeCountingEngine(grounding: .notRequired, clock: clock)
        session.script(FakeSession.Script(
            snapshots: [AskReplySnapshot()], error: AskError.couldNotAnswer,
            hostToolCalls: 14, toolEntries: Self.fourteenCalls
        ))
        let turn = AskDrawn<FakeRow>()
        let recording = await record(
            engine.ask("How many records do I own?", mode: .conversation, images: [], scope: nil, drawn: turn)
        )
        #expect(recording.answer == nil)
        #expect(recording.askError == .couldNotAnswer)
        #expect(log.turns.withLock { $0 }.last?.toolCalls == 14)
        #expect(turn.stats?.toolCalls == 14)
    }

    /// **A turn's stats are its own.** One asked apart from the thread, as an
    /// intent's is, can run and end while the thread's turn is in its refine
    /// pass, after that turn's own line went to the log: the last line logged
    /// is then the other turn's.
    @Test func aTurnThatRunsBesideAnotherKeepsItsOwnStats() async throws {
        let domain = FakeDomain()
        let refining = domain.refinementHold
        refining.arm(once: true)
        defer { refining.release() }
        let (engine, seam, log) = makeEngine(domain: domain)
        seam.session(for: .privateCloud).scripts([
            FakeSession.Script(snapshots: [.answering("The thread's.")], hostToolCalls: 3),
            FakeSession.Script(snapshots: [.answering("Siri's.")], hostToolCalls: 1)
        ])
        let turn = AskDrawn<FakeRow>()
        async let asked = record(engine.ask("q", mode: .conversation, images: [], scope: nil, drawn: turn))
        await refining.isReached()
        let beside = try await engine.answerOnce("beside it")
        #expect(beside.text == "Siri's.")
        refining.release()
        #expect(await asked.answer?.text == "The thread's.")
        #expect(log.turns.withLock { $0 }.map(\.toolCalls) == [3, 1])
        #expect(turn.stats?.toolCalls == 3)
    }
}

#endif
