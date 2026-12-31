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
        domain: FakeDomain = FakeDomain(), clock: TestClock = TestClock()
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
        (.handedOff(nil), "It was confirmed, and the app opened it. What was done there is not known."),
        (.cancelled, "It was confirmed, and the app opened it, but it was closed before it was finished, so nothing has changed."),
        (.declined, "It has not been confirmed, so nothing has changed."),
        (.failed("Sam moved away."), "It was confirmed, but it did not work."),
        (.performing, "It was confirmed. Whether it worked is not known yet."),
        (.undoing, "It was confirmed and done, and then undoing it was asked for. Whether that worked is not known yet."),
        (.undone("Back with you"), "It was confirmed and done, then undone, so nothing is changed now. Back with you."),
        (.undone(nil), "It was confirmed and done, then undone, so nothing is changed now.")
    ]

    /// What a hand-off opened may yet be finished, and it was no failure of the
    /// app's to do something.
    @Test func whatIsStillOpenIsToldAsOpened() {
        let add = AskProposal(kind: .handOff, title: "Add Rumours", actionLabel: "Add")
        #expect(add.told(.performing).hasSuffix("It was confirmed, and the app opened it. Whether it was finished is not known yet."))
    }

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

    /// What a seed says of `lend` once it is done.
    private static let done = "A card offered this: Lend Rumours to Sam (Lend). It was confirmed and is done. Lent to Sam."

    /// The reader's yes to `lend`, and what came of it.
    private func confirmTheCard(on engine: AskEngine<FakeDomain>) async {
        await engine.noteOutcome(.performing, of: Self.lend)
        await engine.noteOutcome(.confirmed("Lent to Sam"), of: Self.lend)
    }

    /// `question`'s turn, whose generation on `session` is held once it has
    /// drawn until the card's outcome has landed and `then` has run.
    private func ask(
        _ question: String, of engine: AskEngine<FakeDomain>, holding session: FakeSession,
        then: () async -> Void = {}
    ) async throws -> TurnRecording {
        let turn = Task { await record(engine.ask(question)) }
        try await session.generationIsHeld()
        await confirmTheCard(on: engine)
        await then()
        session.releaseGeneration()
        return await valueOf(turn)
    }

    /// A generation that has drawn "Two." and is held there.
    private func held() -> FakeSession.Script {
        var script = grounded("Two.")
        script.holdsAfterSnapshots = true
        return script
    }

    /// **An outcome that lands while the next question is being answered
    /// is kept**, whether that turn runs on a new session or on a kept one:
    /// what the turn writes back as it ends is the record as it found it. The
    /// session made for the question after it says the card is done.
    @Test(arguments: [1, 2]) func anOutcomeMidTurnReachesTheNextSeed(turnsASession: Int) async throws {
        var domain = FakeDomain()
        domain.maxTurnsOverride = turnsASession
        let (engine, session, _) = makeDeviceEngine(domain: domain)
        let isKept = turnsASession == 2
        session.scripts([offers()] + (isKept ? [grounded("Six.")] : []) + [held()])
        _ = await record(engine.ask("Lend Rumours to Sam."))
        if isKept { _ = await record(engine.ask("How many records do I own?")) }
        await engine.settledWarm()
        let seeds = session.seededRecords.withLock { $0 }.count
        #expect(session.seededRecords.withLock { $0 }.last?.record.first?.reply.answer == Self.waiting)

        #expect(try await ask("How many books?", of: engine, holding: session).answer?.text == "Two.")
        await engine.settledWarm()
        let seeded = session.seededRecords.withLock { $0 }
        #expect(seeded.count == seeds + 1, "the turn took the session it was warmed, and the next question's is new")
        #expect(seeded.last?.record.map(\.reply.answer) == [Self.done] + (isKept ? ["Six."] : []) + ["Two."])
    }

    /// **A session told the card was done doesn't go on once it is undone**:
    /// what its transcript says can't be taken back, so the next question
    /// starts a new one, warmed ahead of it, that says it was undone. Told the
    /// same again, it goes on. Also where the card is too old for the record,
    /// which keeps the newest three exchanges, while the session still tells
    /// of it.
    @Test(arguments: [1, 3]) func anUndoneCardStartsANewSession(questionsSince: Int) async throws {
        var domain = FakeDomain()
        domain.maxTurnsOverride = 10
        let (engine, session, _) = makeDeviceEngine(domain: domain)
        session.scripts([offers()] + (0...(questionsSince + 1)).map { grounded("\($0).") })
        _ = await record(engine.ask("Lend Rumours to Sam."))
        await confirmTheCard(on: engine)
        for question in 1...questionsSince { _ = await record(engine.ask("Question \(question)?")) }
        await engine.settledWarm()
        let seeds = session.seededRecords.withLock { $0 }.count
        #expect(session.seededRecords.withLock { $0 }.last?.record.map(\.reply.answer) == [Self.done])

        await engine.noteOutcome(.confirmed("Lent to Sam"), of: Self.lend)
        await engine.settledWarm()
        _ = await record(engine.ask("The same again?"))
        #expect(session.seededRecords.withLock { $0 }.count == seeds, "nothing changed, and the session went on")

        await engine.noteOutcome(.undoing, of: Self.lend)
        await engine.noteOutcome(.undone(nil), of: Self.lend)
        _ = await record(engine.ask("Is Rumours lent?"))
        let seeded = try #require(session.seededRecords.withLock { $0 }.last?.record.map(\.reply.answer))
        #expect(!seeded.contains(Self.done))
        let undone = "A card offered this: Lend Rumours to Sam (Lend). It was confirmed and done, then undone, so nothing is changed now."
        #expect(seeded.contains(undone) == (questionsSince == 1))
    }

    /// **A hand-down carries it too**: the thread's record, taken as the turn
    /// began, goes along to the next tier, and into what that tier's turn
    /// leaves, answered or stopped.
    @Test(arguments: [false, true]) func anOutcomeMidTurnGoesDownWithAHandDown(isStopped: Bool) async throws {
        var domain = FakeDomain()
        domain.maxTurnsOverride = 1
        let (engine, seam, _) = makeEngine(domain: domain)
        let (cloud, device) = (seam.session(for: .privateCloud), seam.session(for: .onDevice))
        for session in [cloud, device] { session.seeds.withLock { $0 = true } }
        cloud.scripts([offers(), FakeSession.Script(error: AskError.privateCloudUnreachable, holdsAfterSnapshots: true)])
        device.script(held())
        _ = await record(engine.ask("Lend Rumours to Sam."))

        let turn = Task { await record(engine.ask("How many books?")) }
        try await cloud.generationIsHeld()
        await confirmTheCard(on: engine)
        cloud.releaseGeneration()
        try await device.generationIsHeld()
        // The device alone serves from here, so the turn's end warms there.
        seam.set([.serving(.onDevice)])
        if isStopped { await engine.stop() }
        device.releaseGeneration()
        let recording = await valueOf(turn)
        #expect(recording.restarts == [.onDevice] && (recording.error is CancellationError) == isStopped)
        await engine.settledWarm()
        #expect(device.seededRecords.withLock { $0 }.map { $0.record.map(\.reply.answer) } == [[Self.done], [Self.done, "Two."]])
    }

    /// **A stopped turn keeps it**: what the thread said stays, with what
    /// became of its card and the words the reader saw.
    @Test func anOutcomeMidTurnOutlivesAStop() async throws {
        let (engine, session, _) = makeDeviceEngine()
        session.scripts([offers(), held()])
        _ = await record(engine.ask("Lend Rumours to Sam."))
        let stopped = try await ask("How many books?", of: engine, holding: session) { await engine.stop() }
        #expect(stopped.error is CancellationError)
        await engine.settledWarm()
        #expect(session.seededRecords.withLock { $0 }.last?.record.map(\.reply.answer) == [Self.done, "Two."])
    }

    /// **The card's own turn, before it has ended**: the card is on the
    /// reader's screen while the engine still reads the exchange for its
    /// record, which doesn't hold the card yet.
    @Test func anOutcomeAheadOfTheCardsOwnRecordIsKept() async throws {
        let domain = FakeDomain()
        let (engine, session, _) = makeDeviceEngine(domain: domain)
        session.script(offers())
        // Run once the answer is out, ahead of that read.
        domain.referentHook.set { session.newestEntriesHold.arm(once: true) }
        let turn = Task { await record(engine.ask("Lend Rumours to Sam.")) }
        await session.newestEntriesHold.isReached()
        await confirmTheCard(on: engine)
        session.newestEntriesHold.release()
        #expect(await valueOf(turn).answer?.proposal == Self.lend)
        await engine.settledWarm()
        #expect(session.seededRecords.withLock { $0 }.last?.record.map(\.reply.answer) == [Self.done])
    }

    /// Where the card's exchange has its tool calls, the output that offered
    /// it says what became of it, and goes on saying it once the exchange is
    /// an older one, whose rows are dropped.
    @Test func theToolsOutputSaysWhatBecameOfTheCard() async throws {
        let (engine, session, _) = makeDeviceEngine()
        session.keepsNewestEntries.withLock { $0 = true }
        var script = offers()
        script.toolEntries = AskCardExchangeTests.entries
        var another = offers(AskProposal(title: "Lend Go to Sam", actionLabel: "Lend"))
        another.toolEntries = AskCardExchangeTests.entries
        session.scripts([script, another])
        _ = await record(engine.ask("Lend Rumours to Sam."))
        await engine.noteOutcome(.performing, of: Self.lend)
        await engine.noteOutcome(.confirmed("Lent to Sam"), of: Self.lend)
        await engine.settledWarm()
        let told = "A card offered this: Lend Rumours to Sam (Lend). It was confirmed and is done. Lent to Sam."
        let second = AskOfferOutcome.second(.perform).text
        let newest = try #require(session.seededRecords.withLock { $0 }.last?.record.last)
        #expect(newest.card == told && AskCardExchangeTests.said(newest.toolEntries) == ["Rumours (1977)", told, second])

        _ = await record(engine.ask("Lend him Go too."))
        await engine.settledWarm()
        let seeded = try #require(session.seededRecords.withLock { $0 }.last?.record)
        #expect(seeded.map(\.card) == [told, Self.waiting.replacing("Rumours", with: "Go")])
        #expect(seeded.map { AskCardExchangeTests.said($0.toolEntries).count } == [1, 3])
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
        #expect(session.seededRecords.withLock { $0 }.last?.record.last?.reply.answer?.hasSuffix("What was done there is not known.") == true)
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
        let engine = AskEngine(domain: domain, seam: seam, log: FakeLogSink(), clock: .standing, warmsBetweenTurns: false)
        let first = await record(engine.ask("Add Rumours."))
        #expect(first.answer?.proposal?.title == "Add 0" && first.answer?.text == "")
        #expect(calling.modes.count == 2, "a step that searched, one that offered, and none to write")

        await engine.noteOutcome(.confirmed("Added"), of: try #require(first.answer?.proposal))
        calling.script([[ScriptedSearch.toolName]])
        let second = await record(engine.ask("How many records do I own?"))
        #expect(second.answer?.text == "Scripted." && second.answer?.proposal == nil)
        try #require(requests.transcripts.count == 4)
        let sent = Array(requests.transcripts[2])
        #expect(AskCardExchangeTests.said(sent).last == "A card offered this: Add 0 (Add). It was confirmed and is done. Added.")
        let kinds = sent.map { entry in
            switch entry {
            case .instructions: "instructions"
            case .prompt: "prompt"
            case .toolCalls: "calls"
            case .toolOutput: "output"
            case .response: "response"
            default: "?"
            }
        }
        #expect(kinds == ["instructions", "prompt", "calls", "output", "calls", "output", "prompt"], "and no reply the model never wrote")
    }
}

/// A card's exchange as a seed writes it (`AskExchange.telling(_:)`).
@Suite struct AskCardExchangeTests {
    /// A search, then a step that offered two cards.
    nonisolated static let entries: [Transcript.Entry] = [
        calls("s"), output("s", "Rumours (1977)"),
        calls("a", "b"), output("a", AskProposal.modelReceipt), output("b", AskOfferOutcome.second(.perform).text)
    ]

    nonisolated private static func calls(_ ids: String...) -> Transcript.Entry {
        .toolCalls(Transcript.ToolCalls(ids.map {
            Transcript.ToolCall(id: $0, toolName: "tool", arguments: GeneratedContent(properties: ["query": $0]))
        }))
    }

    nonisolated private static func output(_ id: String, _ text: String) -> Transcript.Entry {
        .toolOutput(Transcript.ToolOutput(id: id, toolName: "tool", segments: [.text(Transcript.TextSegment(content: text))]))
    }

    /// The text of each tool output among `entries`, in order.
    nonisolated static func said(_ entries: some Sequence<Transcript.Entry>) -> [String] {
        entries.compactMap { entry in
            guard case .toolOutput(let output) = entry else { return nil }
            return output.segments.map { if case .text(let text) = $0 { text.content } else { "?" } }.joined()
        }
    }

    private func exchange(_ entries: [Transcript.Entry]) -> AskExchange {
        AskExchange(prompt: "p", toolEntries: entries, reply: AskReplySnapshot(answer: "Told."), shape: .full)
    }

    /// The receipt alone is replaced: what the tool read before it and what
    /// it added to it stay, and a hand-off's receipt is one too.
    @Test(arguments: [AskProposal.modelReceipt, AskProposal.handOffReceipt])
    func theReceiptGivesWayToWhatBecameOfTheCard(receipt: String) {
        let told = exchange([Self.calls("a"), Self.output("a", "\(receipt)\nSam has two others.")]).telling("Told.")
        #expect(told.card == "Told." && Self.said(told.toolEntries) == ["Told.\nSam has two others."])
        #expect(told.reply.answer == "Told.", "for a session that writes the reply")
        #expect(told.telling("Told.") == told)
    }

    /// With no receipt to replace, the reply goes on saying it: a thread read
    /// back from disk, and a tool that words its own.
    @Test func withNoReceiptTheReplySaysIt() {
        for bare in [exchange([]), exchange([Self.calls("a"), Self.output("a", "Jaws is not lent yet.")])] {
            #expect(bare.telling("Told.") == bare)
            #expect(AskTranscript.entries(seeding: [bare]).last.map { if case .response = $0 { true } else { false } } == true)
        }
    }

    /// Without its rows, the exchange keeps the one call that offered the
    /// card, and a seed writes it wherever it stands, with no reply.
    @Test func withoutItsRowsItKeepsTheCardsCall() {
        let told = exchange(Self.entries).telling("Told.")
        let bare = told.withoutRows
        #expect(bare.toolEntries.count == 2 && Self.said(bare.toolEntries) == ["Told."])
        #expect(bare.toolEntries.first.map { if case .toolCalls(let calls) = $0 { calls.map(\.id) } else { [] } } == ["a"])
        #expect(bare.withoutRows == bare)
        #expect(exchange(Self.entries).withoutRows.toolEntries.isEmpty)

        let seeded = AskTranscript.entries(seeding: [bare, exchange([])])
        #expect(Self.said(seeded) == ["Told."])
        #expect(seeded.count == 5, "prompt, call, output, prompt, reply")
        #expect(AskContinuation.estimatedTokens(bare, withToolEntries: true)
            < AskContinuation.estimatedTokens(told, withToolEntries: true))
    }

    /// A plan costs the card's exchange as it will be written, and keeps its
    /// call where the rows don't fit, and in an older exchange.
    @Test func aPlanKeepsTheCardsCall() {
        func recorded(_ question: String) -> AskRecordedExchange {
            AskRecordedExchange(
                tail: AskThreadTail(question: question, answer: "Told.", rowTitles: []),
                exchange: exchange(Self.entries).telling("Told.")
            )
        }
        let record = [recorded("q1"), recorded("q2")]
        let candidates = AskContinuation.candidates(seeding: record)
        #expect(candidates.map { Self.said($0.toolEntries).count } == [3, 1, 1])
        let whole = AskContinuation.seeding(record, budget: nil)
        #expect(whole.seeded.map { Self.said($0.exchange.toolEntries).count } == [1, 3])
        let bare = AskContinuation.seeding(record, budget: AskContinuation.estimatedTokens(candidates[1], withToolEntries: true))
        #expect(bare.seeded.map { Self.said($0.exchange.toolEntries) } == [["Told."]])
        #expect(bare.recapped.map(\.question) == ["q1"])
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
            session: session, toolCalls: toolCalls,
            contextSize: 8192, answerCap: nil, planCap: nil
        ) { LanguageModelSession(model: model, instructions: $0) }, tier: tier)
    }
}

#endif
