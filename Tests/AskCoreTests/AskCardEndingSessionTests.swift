#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import FoundationModels
import Synchronization
import Testing
@_spi(AskKitInternal) @testable import AskCore

/// `offer`, as a host's proposing tool is: it offers a card, or fails.
nonisolated struct CardOffer: Tool {
    static let toolName = "offer"
    let name = Self.toolName
    let description = "Offers to add a record."
    let context: AskToolContext<FakeRow>
    /// Whether a call throws instead of offering.
    var fails = false
    /// Where a call waits before it offers, when a test asks.
    var hold: TestHold?
    /// Called once a call has offered.
    var offered: (@Sendable () async -> Void)?

    func call(arguments: ScriptedSearch.Arguments) async throws -> String {
        await hold?.pass()
        let said = await context.offer {
            if fails { throw AskProposalFailure() }
            return AskProposal(title: "Add \(arguments.query)", actionLabel: "Add")
        }
        await offered?()
        return said
    }
}

/// **A request ends at the step that puts a card up** (`AskToolCallBudget`),
/// on a session built as the seam builds one, over a scripted model: the
/// model is never asked for the words after it.
@Suite(.hangBackstop) struct AskCardEndingSessionTests {
    private let context = AskToolContext<FakeRow>(
        collector: AskCollector(), relay: AskActivityRelay(), rowLimit: 8, tier: .onDevice, isConversation: true
    )

    /// A session whose model calls the tools of `steps`, a step at a time,
    /// then answers.
    private func makeSession(
        _ steps: [[String]], offer: CardOffer? = nil, runs: ToolRuns = ToolRuns()
    ) -> (session: AppleAskSession, inner: LanguageModelSession, calling: ToolCallingRecorder) {
        let calling = ToolCallingRecorder(steps: steps)
        let model = ScriptedModel(responses: [], calling: calling)
        let (inner, toolCalls) = AppleAskSession.makeLanguageModelSession(
            model: model, tools: [ScriptedSearch(runs: runs), offer ?? CardOffer(context: context)], instructions: "Answer."
        )
        let session = AppleAskSession(
            session: AppleModelSeam.revertingOnFailure(inner), toolCalls: toolCalls,
            contextSize: 4096, answerCap: nil, planCap: nil
        ) { instructions in LanguageModelSession(model: model, instructions: instructions) }
        return (session, inner, calling)
    }

    private func request(_ prompt: String, endsAtCard: Bool = true) -> AskGenerationRequest {
        var request = AskGenerationRequest(prompt: prompt, temperature: 0, includeSchemaInPrompt: true)
        request.requiresToolCall = true
        request.endsAtCard = endsAtCard
        return request
    }

    private func snapshots(_ session: AppleAskSession, _ request: AskGenerationRequest) async throws -> [AskReplySnapshot] {
        var snapshots: [AskReplySnapshot] = []
        for try await snapshot in session.stream(request) { snapshots.append(snapshot) }
        return snapshots
    }

    /// What each of `entries`' calls is to, and each output says, in order.
    private func told(_ entries: [Transcript.Entry]?) -> [String] {
        (entries ?? []).flatMap { entry -> [String] in
            switch entry {
            case .toolCalls(let calls): calls.map { "call \($0.toolName)" }
            case .toolOutput(let output): ["output of \(output.toolName)"]
            default: ["?"]
            }
        }
    }

    /// The first step offers: the stream ends there, with no words and no
    /// error, and the model is sent no second step.
    @Test func aCardFromTheFirstStepEndsTheRequest() async throws {
        let (session, inner, calling) = makeSession([[CardOffer.toolName]])
        #expect(try await snapshots(session, request("Add Rumours.")).isEmpty)
        #expect(calling.modes.count == 1, "no step after the one that offered")
        #expect(await context.collector.turnProposal?.title == "Add 0")
        #expect(told(await session.newestToolEntries()) == ["call offer", "output of offer"])
        // Rolled back, as any request that throws is: the next question is
        // asked on a session seeded with the exchange as the reader saw it.
        #expect(inner.transcript.allSatisfy { if case .instructions = $0 { true } else { false } })
    }

    /// A search first: the request goes on to the step that offers, and the
    /// entries hold both steps, in order.
    @Test func aCardAfterASearchEndsTheRequestThere() async throws {
        let (session, _, calling) = makeSession([[ScriptedSearch.toolName], [CardOffer.toolName], [ScriptedSearch.toolName]])
        #expect(try await snapshots(session, request("Lend Rumours.")).isEmpty)
        #expect(calling.modes.count == 2)
        #expect(told(await session.newestToolEntries()) == [
            "call search", "output of search", "call offer", "output of offer"
        ])
    }

    /// A step's calls all finish before the request ends: its other card is
    /// heard of, and so are the rows its search read.
    @Test func aStepThatOffersFinishesItsOtherCallsFirst() async throws {
        let runs = ToolRuns()
        let (session, _, calling) = makeSession(
            [[CardOffer.toolName, ScriptedSearch.toolName, CardOffer.toolName]], runs: runs
        )
        #expect(try await snapshots(session, request("Add both.")).isEmpty)
        #expect(calling.modes.count == 1)
        #expect(runs.count == 1)
        #expect(told(await session.newestToolEntries()) == [
            "call offer", "call search", "call offer", "output of offer", "output of search", "output of offer"
        ])
        #expect(await context.collector.turnProposal?.isFirstOfSeveral == true)
    }

    /// An offer that made no card leaves the request to the model, which
    /// answers.
    @Test func anOfferWithNoCardIsAnswered() async throws {
        let (session, _, calling) = makeSession(
            [[CardOffer.toolName]], offer: CardOffer(context: context, fails: true)
        )
        #expect(try await snapshots(session, request("Add Rumours.")).last?.answer == "Scripted.")
        #expect(calling.modes.count == 2)
    }

    /// A request that doesn't ask to end at a card, as a standalone turn's
    /// and a refine pass's don't, goes on past one.
    @Test func aRequestNotAskedToEndGoesOn() async throws {
        let (session, _, calling) = makeSession([[CardOffer.toolName]])
        #expect(try await snapshots(session, request("Add Rumours.", endsAtCard: false)).last?.answer == "Scripted.")
        #expect(calling.modes.count == 2)
        #expect(await context.collector.turnProposal != nil)
        #expect(told(await session.newestToolEntries()) == ["call offer", "output of offer"])
    }

    /// The next request on the same session starts with no card of its own,
    /// so it is answered.
    @Test func theNextRequestIsAnswered() async throws {
        let (session, _, calling) = makeSession([[CardOffer.toolName]])
        #expect(try await snapshots(session, request("Add Rumours.")).isEmpty)
        calling.reset()
        await context.collector.beginTurn()
        var plain = AskGenerationRequest(prompt: "Thanks.", temperature: 0, includeSchemaInPrompt: true)
        plain.endsAtCard = true
        // The scripted model calls again, and the card it makes ends this one
        // too: what ended the first isn't held against the second.
        #expect(try await snapshots(session, plain).isEmpty)
        #expect(calling.modes.count == 1)
        #expect(await context.collector.turnProposal != nil)
    }
}

#endif
