#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import FoundationModels
import Synchronization
import Testing
@testable import AskCore

/// **A request's tool calls are counted however it ends** (`AskTurnStats.toolCalls`,
/// the `[turn]` line and `AskEngine.lastTurnStats`, which an eval's step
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
        var recording = TurnRecording()
        do {
            for try await event in engine.ask("How many records do I own?") {
                recording.events.append(event)
                // The snapshot has been read, its count with it, before its
                // prose went out: now the deadline passes.
                if case .partial = event { clock.advance(by: .seconds(30)) }
            }
        } catch {
            recording.error = error
        }
        let answer = try #require(recording.answer)
        #expect(answer.isTruncated)
        #expect(answer.grounding == .toolCall)
        #expect(log.turns.withLock { $0 }.last?.toolCalls == 14)
        #expect(await engine.lastTurnStats?.toolCalls == 14)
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
        let recording = await record(engine.ask("How many records do I own?"))
        #expect(recording.answer == nil)
        #expect(recording.askError == .couldNotAnswer)
        #expect(log.turns.withLock { $0 }.last?.toolCalls == 14)
        #expect(await engine.lastTurnStats?.toolCalls == 14)
    }
}

#endif
