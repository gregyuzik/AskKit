#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import FoundationModels
import Synchronization
import Testing
@testable import AskCore

/// **A card that is up is the answer** in a conversation: no words of the
/// model's, whatever ended the request after it, and a record that says what
/// was offered and what became of it.
extension AskEngineTests {
    private static let lend = AskProposal(title: "Lend Rumours to Sam", actionLabel: "Lend")
    /// What the record says of `lend` while nobody has answered it.
    private static let waiting = "A card offered this: Lend Rumours to Sam (Lend). It has not been confirmed, so nothing has changed."

    private func makeDeviceEngine(
        domain: FakeDomain = FakeDomain(), clock: TestClock? = nil
    ) -> (AskEngine<FakeDomain>, FakeSession, FakeLogSink) {
        let (engine, seam, log) = makeEngine(domain: domain, states: [.serving(.onDevice)], clock: clock)
        let session = seam.session(for: .onDevice)
        session.seeds.withLock { $0 = true }
        return (engine, session, log)
    }

    /// A generation whose tool put `proposal` up, and which ended there.
    private func offers(_ proposal: AskProposal = lend) -> FakeSession.Script {
        FakeSession.Script(toolCallsAfter: 1, proposal: proposal)
    }

    // MARK: - The answer

    @Test func aCardIsTheWholeAnswer() async throws {
        var domain = FakeDomain()
        domain.basisText = "Picked from your records."
        domain.refinement = AskAnswer(text: "Refined.")
        let (engine, session, log) = makeDeviceEngine(domain: domain)
        session.script(offers())
        let recording = await record(engine.ask("Lend Rumours to Sam."))
        let answer = try #require(recording.answer)
        #expect(answer.proposal == Self.lend)
        #expect(answer.text.isEmpty && answer.questionKind == nil && answer.followUps.isEmpty && answer.basis == nil)
        #expect(!answer.isTruncated)
        #expect(answer.grounding == .toolCall)
        // What the card is about, by its own title, among what the turn read.
        #expect(answer.tiles.map(\.id) == ["Rumours"])
        #expect(answer.matches == FakeRow.six)
        #expect(recording.partials.isEmpty)
        #expect(log.turns.withLock { $0 }.map(\.toolCalls) == [1])
        #expect(log.discards.withLock { $0 }.isEmpty)
    }

    /// A card about nothing the turn read shows no tile, and neither does
    /// one of a domain that never asks for any.
    @Test func aCardThatNamesNoRowShowsNoTile() async throws {
        let (engine, session, _) = makeDeviceEngine()
        session.script(offers(AskProposal(title: "Daily Pick", actionLabel: "Turn On")))
        #expect(await record(engine.ask("Turn on the daily pick.")).answer?.tiles == [])

        var prose = FakeDomain()
        prose.replyShape = .prose
        let (plain, words, _) = makeDeviceEngine(domain: prose)
        words.script(offers())
        #expect(await record(plain.ask("Lend Rumours to Sam.")).answer?.tiles == [])
    }

    /// A host's own session can't end at a card and writes its sentence. It
    /// is let go of at its first snapshot, so none of that is drawn.
    @Test func aSessionThatGoesOnPastACardIsLetGo() async throws {
        let (engine, session, _) = makeDeviceEngine()
        var script = offers()
        script.snapshots = [.answering("Rumours is now lent to Sam.", tiles: ["Go"], followUps: ["Who else?"])]
        script.hangsAfterSnapshots = true
        session.script(script)
        let recording = await record(engine.ask("Lend Rumours to Sam."))
        #expect(recording.partials.isEmpty)
        #expect(recording.answer?.text == "" && recording.answer?.tiles.map(\.id) == ["Rumours"])
        #expect(recording.answer?.proposal == Self.lend)
    }

    /// A standalone turn has nowhere to show a card, so its model answers.
    @Test func aStandaloneTurnIsAnsweredInWords() async throws {
        let (engine, session, _) = makeDeviceEngine()
        var script = offers()
        script.snapshots = [.answering("Rumours isn't lent yet.")]
        session.script(script)
        #expect(try await engine.answerOnce("Lend Rumours to Sam.").text == "Rumours isn't lent yet.")
    }

    // MARK: - Cut short as the card goes up

    /// The deadline passes while another call of the card's step still runs:
    /// the card is whole, so nothing was cut short.
    @Test func theDeadlineKeepsACardThatIsUp() async throws {
        let clock = TestClock()
        var domain = FakeDomain()
        domain.deadline = .seconds(1)
        let (engine, session, _) = makeDeviceEngine(domain: domain, clock: clock)
        var script = offers()
        script.toolNeverReturns = true
        session.script(script)
        let recording = await record(engine.ask("Lend Rumours to Sam."), advancing: clock, by: .seconds(1)) {
            if case .activity = $0 { true } else { false }
        }
        #expect(recording.error == nil)
        #expect(recording.answer?.proposal == Self.lend && recording.answer?.isTruncated == false)
    }

    /// A call beside the one that offered fails, or the tier goes out: the
    /// card stands, with no hand-down to ask the question again.
    @Test(arguments: [AskError.couldNotAnswer, .privateCloudUnreachable, .contextTooLarge, .stopped])
    func aFailureAfterACardKeepsIt(error: AskError) async throws {
        let (engine, seam, _) = makeEngine()
        var script = offers()
        script.error = error
        seam.session(for: .privateCloud).script(script)
        let recording = await record(engine.ask("Lend Rumours to Sam."))
        #expect(recording.error == nil)
        #expect(recording.answer?.proposal == Self.lend)
        #expect(recording.tiers == [.privateCloud] && recording.restarts.isEmpty)
    }

    /// The reader's Stop is a stop, with the card up or not: nothing is
    /// offered, and the next question's record holds nothing of it.
    @Test func theReadersStopTakesNoCard() async throws {
        let domain = FakeDomain()
        let (engine, session, _) = makeDeviceEngine(domain: domain)
        var script = offers()
        script.toolNeverReturns = true
        session.scripts([script, grounded("Two.")])
        let turn = Task { await record(engine.ask("Lend Rumours to Sam.")) }
        await yieldUntil { domain.bridge.openToolCalls.withLock { $0 } == 1 }
        await engine.stop()
        let stopped = await valueOf(turn)
        #expect(stopped.error is CancellationError && stopped.answer == nil)
        #expect(await record(engine.ask("How many?")).answer?.text == "Two.")
        #expect(session.seededRecords.withLock { $0 }.isEmpty)
    }

    // MARK: - What the model reads of it later

    /// The session rolled the card's exchange back, so the next question
    /// runs on a new one, seeded with it, and is answered as any other is.
    @Test func theNextQuestionIsAnsweredOnASeededSession() async throws {
        let (engine, session, _) = makeDeviceEngine()
        session.scripts([offers(), grounded("Two.", followUps: ["Which?", "Why?"])])
        _ = await record(engine.ask("Lend Rumours to Sam."))
        let next = await record(engine.ask("How many records do I own?"))
        #expect(next.answer?.text == "Two." && next.answer?.proposal == nil && next.answer?.followUps.count == 2)
        #expect(next.summarizedCount == 0)
        let seeded = try #require(session.seededRecords.withLock { $0 }.last?.record)
        #expect(seeded.map(\.reply.answer) == [Self.waiting])
        #expect(seeded.map(\.prompt) == [session.prompts.withLock { $0 }[0]])
        #expect(session.prompts.withLock { $0 }.last?.contains("<rows>Rumours</rows>") == true)
    }

    nonisolated static let outcomes: [(AskProposalOutcome, String)] = [
        (.confirmed("Lent to Sam"), "It was confirmed and is done. Lent to Sam."),
        (.confirmed(nil), "It was confirmed and is done."),
        (.handedOff(nil), "It was confirmed, and a form opened to finish it."),
        (.declined, "It has not been confirmed, so nothing has changed."),
        (.failed("Sam moved away."), "It was confirmed, but it did not work."),
        (.performing, "It was confirmed. Whether it worked is not known yet.")
    ]

    /// What became of the card reaches the record, and the warm made before
    /// it is replaced by one that says so.
    @Test(arguments: outcomes) func theRecordSaysWhatBecameOfTheCard(outcome: AskProposalOutcome, says: String) async throws {
        let (engine, session, _) = makeDeviceEngine()
        session.scripts([offers(), grounded("Two.")])
        _ = await record(engine.ask("Lend Rumours to Sam."))
        await engine.settledWarm()
        #expect(session.seededRecords.withLock { $0 }.last?.record.last?.reply.answer == Self.waiting)

        await engine.noteOutcome(outcome, of: Self.lend)
        await engine.settledWarm()
        #expect(await engine.hasSeededWarm)
        _ = await record(engine.ask("How many records do I own?"))
        #expect(session.seededRecords.withLock { $0 }.last?.record.last?.reply.answer
            == "A card offered this: Lend Rumours to Sam (Lend). \(says)")
    }

    /// A card the engine's record doesn't hold changes nothing.
    @Test func anOutcomeOfAnotherCardIsIgnored() async throws {
        let (engine, session, _) = makeDeviceEngine()
        session.script(offers())
        _ = await record(engine.ask("Lend Rumours to Sam."))
        await engine.settledWarm()
        let seeds = session.seededRecords.withLock { $0 }.count
        await engine.noteOutcome(.declined, of: AskProposal(title: "Lend Go", actionLabel: "Lend"))
        await engine.settledWarm()
        #expect(session.seededRecords.withLock { $0 }.count == seeds)
    }

    /// A thread read back tells its cards as the thread kept them, and one
    /// the reader answers then is told again.
    @Test func aThreadReadBackSaysWhatBecameOfItsCards() async throws {
        func entry(_ answer: AskAnswer<FakeRow>, _ outcome: AskProposalOutcome? = nil) -> AskThreadEntry<FakeRow> {
            AskThreadEntry(question: "q", text: answer.text, answer: answer, tier: .onDevice, proposalOutcome: outcome)
        }
        let tail = AskContinuation.tail(from: [
            // Saved before a card was the whole answer: it keeps its sentence.
            entry(AskAnswer(text: "Go isn't lent yet.", proposal: AskProposal(title: "Lend Go", actionLabel: "Lend")), .declined),
            entry(AskAnswer(text: "", proposal: AskProposal(title: "Daily Pick", actionLabel: "Turn On")), .confirmed("Turned On")),
            entry(AskAnswer(text: "", matches: FakeRow.six, proposal: Self.lend))
        ]) { _ in ["Rumours"] }
        #expect(tail.map(\.answer) == [
            "Go isn't lent yet.", "A card offered this: Daily Pick (Turn On). It was confirmed and is done. Turned On.", Self.waiting
        ])
        #expect(tail.last?.rowTitles == ["Rumours"])

        let (engine, session, _) = makeDeviceEngine()
        await engine.resume(from: tail)
        await engine.noteOutcome(.handedOff(nil), of: Self.lend)
        session.script(grounded("Two."))
        _ = await record(engine.ask("How many records do I own?"))
        #expect(session.seededRecords.withLock { $0 }.last?.record.last?.reply.answer?.hasSuffix("a form opened to finish it.") == true)
    }

    // MARK: - Over a real session

    /// The engine's and the session's halves together, over a scripted model:
    /// a search, then a card, then the next question, which the model is sent
    /// with the card's exchange whole.
    @Test func aCardOverARealSessionEndsTheTurnAndTheNextGoesOn() async throws {
        var domain = FakeDomain()
        domain.toolNames = ["search", "offer"]
        let calling = ToolCallingRecorder(steps: [[ScriptedSearch.toolName], [CardOffer.toolName]])
        let requests = TranscriptRecorder()
        let seam = ScriptedSeam(
            model: ScriptedModel(responses: [], calling: calling, requests: requests), bridge: domain.bridge,
            status: AskModelStatus()
        )
        let engine = AskEngine(domain: domain, seam: seam, log: FakeLogSink(), clock: .continuous, warmsBetweenTurns: false)
        let first = await record(engine.ask("Add Rumours."))
        #expect(first.answer?.proposal?.title == "Add 0" && first.answer?.text == "")
        #expect(calling.modes.count == 2, "a step that searched, one that offered, and none to write")

        calling.script([[ScriptedSearch.toolName]])
        let second = await record(engine.ask("How many records do I own?"))
        #expect(second.answer?.text == "Scripted." && second.answer?.proposal == nil)
        try #require(requests.transcripts.count == 4)
        let kinds = requests.transcripts[2].map { entry in
            switch entry {
            case .instructions: "instructions"
            case .prompt: "prompt"
            case .toolCalls: "calls"
            case .toolOutput: "output"
            case .response: "response"
            default: "?"
            }
        }
        #expect(kinds == ["instructions", "prompt", "calls", "output", "calls", "output", "response", "prompt"])
    }
}

/// A seam whose on-device sessions are `AppleAskSession`s over `model`, built
/// as `AppleModelSeam` builds its own, with a search and a card to offer.
nonisolated private struct ScriptedSeam: AskModelSeam {
    let model: ScriptedModel
    let bridge: CollectorBridge
    let status: AskModelStatus

    func tierStates() async -> [AskTierState] { [AskTierState(tier: .onDevice, speaksLanguage: true)] }
    func noteTransportFailure(on tier: AskTier) async {}
    func refreshStatus() async {}
    func withGeneration<T: Sendable>(
        onDevice: Bool, _ body: nonisolated(nonsending) @Sendable () async throws -> T
    ) async throws -> T { try await body() }

    func makeSession(tier: AskTier, tools: [any Tool], instructions: String) async throws -> AskSessionBox? {
        guard let collector = bridge.collector.withLock({ $0 }) else { return nil }
        let context = AskToolContext(
            collector: collector, relay: AskActivityRelay(), rowLimit: 8, tier: tier, isConversation: true
        )
        let (session, toolCalls) = AppleAskSession.makeLanguageModelSession(
            model: model, tools: [ScriptedSearch(), CardOffer(context: context)], instructions: instructions
        )
        return AskSessionBox(session: AppleAskSession(
            session: AppleModelSeam.revertingOnFailure(session), toolCalls: toolCalls,
            contextSize: 8192, answerCap: nil, planCap: nil
        ) { LanguageModelSession(model: model, instructions: $0) }, tier: tier)
    }
}

#endif
