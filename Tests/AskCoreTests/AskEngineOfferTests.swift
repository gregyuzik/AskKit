#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import Synchronization
import Testing
@testable import AskCore

/// **A card the reader chose from the list of what the chat can do**: a turn
/// with no model in it, which the thread remembers as any other card.
extension AskEngineTests {
    private static let lend = AskProposal(title: "Lend Dune to Sam", actionLabel: "Lend")

    @Test func aChosenCardIsATurnWithNoModel() async throws {
        // Off, since the end of a turn warms a session for the next question.
        let (engine, seam, _) = makeEngine(states: [.serving(.onDevice)], warmsBetweenTurns: false)
        let recording = await record(engine.offer(Self.lend, about: ["Dune"], for: "Lend Dune to Sam"))
        #expect(recording.answer?.proposal == Self.lend && recording.answer?.text == "")
        #expect(recording.error == nil && recording.tiers.isEmpty)
        #expect(seam.built(.onDevice).isEmpty)
        #expect(seam.generationsGated.withLock { $0 } == 0)
    }

    /// The way that works for everybody.
    @Test func aChosenCardNeedsNoModel() async {
        let (engine, _, _) = makeEngine(states: [])
        let recording = await record(engine.offer(Self.lend, about: ["Dune"], for: "Lend Dune to Sam"))
        #expect(recording.answer?.proposal == Self.lend && recording.error == nil)
    }

    /// The next question's session is told what was offered and what the reader
    /// made of it.
    @Test func theNextQuestionKnowsOfAChosenCard() async throws {
        let (engine, seam, _) = makeEngine(states: [.serving(.onDevice)])
        let session = seam.session(for: .onDevice)
        session.seeds.withLock { $0 = true }
        session.script(grounded("Sam has it."))
        _ = await record(engine.offer(Self.lend, about: ["Dune"], for: "Lend Dune to Sam"))
        await engine.noteOutcome(.performing, of: Self.lend)
        await engine.noteOutcome(.confirmed("Lent to Sam"), of: Self.lend)
        _ = await record(engine.ask("Who has it?"))
        let told = session.seededRecords.withLock { $0 }.last?.record.map { "\($0)" }.joined() ?? ""
        #expect(told.contains("Lend Dune to Sam") && told.contains("Lent to Sam"))
    }
}

extension AskContinuationTests {
    /// Read back from disk, a card the reader chose for themselves has no tier,
    /// and is told to the model as it was before the launch.
    @Test func aChosenCardEntersARestoredTail() {
        let card = AskProposal(title: "Lend Dune to Sam", actionLabel: "Lend")
        let entries: [AskThreadEntry<FakeRow>] = [
            AskThreadEntry(question: "Hello", text: "Hello.", answer: AskAnswer(text: "Hello.")),
            AskThreadEntry(
                question: card.title, text: "", answer: AskAnswer(text: "", proposal: card), proposalOutcome: .confirmed("Lent to Sam")
            )
        ]
        #expect(AskContinuation.tail(from: entries) { _ in [] }.map(\.question) == [card.title])
    }
}

#endif
