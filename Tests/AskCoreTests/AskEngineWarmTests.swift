#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import FoundationModels
import Synchronization
import Testing
@testable import AskCore

/// **The warm** (house rule 6; the docs audit's items 1 and 2): a kept
/// conversation that can go on is warmed with its next follow-up's opening,
/// and nothing is built beside it. One that can't is replaced by a seeded
/// warm, built when the turn that needs it ends, when a thread is restored,
/// or as the draft begins, which the next question takes without seeding
/// again. A question never waits on a warm: it stops it, and a warm the
/// question overtook never lands.
extension AskEngineTests {
    private static let device: [AskTierState] = [.down(.privateCloud, .notEntitled), .serving(.onDevice)]
    private static let chips = ["Which is older?", "Any on vinyl?"]

    /// An on-device engine that warms between turns, whose session seeds,
    /// as `AppleAskSession` does.
    private func makeWarmingEngine(
        domain: FakeDomain = FakeDomain(),
        states: [AskTierState] = device,
        gate: AskGenerationGate? = nil,
        clock: TestClock? = nil
    ) -> (AskEngine<FakeDomain>, FakeSeam, FakeSession, FakeLogSink) {
        let (engine, seam, log) = makeEngine(
            domain: domain, states: states, gate: gate, clock: clock, warmsBetweenTurns: true
        )
        let session = seam.session(for: .onDevice)
        session.seeds.withLock { $0 = true }
        return (engine, seam, session, log)
    }

    /// The opening a follow-up's prompt has before its question, as the warm
    /// and the prompt both build it.
    private func opening(recap: String? = nil, _ titles: [String]) -> String {
        AskContinuation.followUpPromptOpening(recap: recap, lead: "", referentTitles: titles)
    }

    /// An on-device reply that runs away in its answer, stopped where its
    /// structure shows and kept with the follow-ups request's chips.
    private func runningAway(_ prose: String) -> FakeSession.Script {
        FakeSession.Script(snapshots: [.answering(prose + "」}ctrl46```json")], hangsAfterSnapshots: true, toolCallsAfter: 1)
    }

    /// A generation that draws `prose` and hangs, for a Stop or a deadline.
    private func drawsAndHangs(_ prose: String) -> FakeSession.Script {
        FakeSession.Script(snapshots: [.answering(prose)], hangsAfterSnapshots: true, toolCallsAfter: 1)
    }

    /// `question` asked and stopped by the reader after its first words.
    private func stoppedAfterItsFirstWords(
        _ engine: AskEngine<FakeDomain>, _ question: String
    ) async throws -> TurnRecording {
        var recording = TurnRecording()
        var events = engine.ask(question).makeAsyncIterator()
        while let event = try await events.next() {
            recording.events.append(event)
            if case .partial = event { break }
        }
        await engine.stop()
        do {
            while let event = try await events.next() { recording.events.append(event) }
        } catch {
            recording.error = error
        }
        return recording
    }

    /// Whether any answer `recording` emitted offers one of `chips`.
    private func offers(_ chips: [String], in recording: TurnRecording) -> Bool {
        recording.events.contains { event in
            guard case .answer(let answer) = event else { return false }
            return answer.followUps.contains { chips.contains($0) }
        }
    }

    // MARK: - A conversation that can go on: its session is warmed, nothing built

    /// **Item 2, at a turn's end**: the kept session is warmed with the
    /// opening the next follow-up's prompt has, the referent's line, and
    /// nothing is built beside it.
    @Test func aKeptConversationIsWarmedWithItsNextFollowUpsOpening() async throws {
        let (engine, seam, session, _) = makeWarmingEngine()
        session.scripts([grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"]), grounded("Two.")])
        _ = await record(engine.ask("what should I play?"))
        await engine.settledWarm()
        let warmed = opening(["Rumours"])
        #expect(!warmed.isEmpty)
        #expect(session.prewarmCalls.withLock { $0 } == [warmed])
        #expect(seam.instructionsSeen.withLock { $0 }.count == 1, "nothing built beside it")
        #expect(await !engine.hasWarm)

        let next = await record(engine.ask("which is older?"))
        #expect(next.answer?.text == "Two.")
        let prompt = try #require(session.prompts.withLock { $0 }.last)
        #expect(prompt.hasPrefix(warmed), "byte for byte the prompt's opening")
        #expect(prompt == warmed + AskPrompt.fencedQuestion("which is older?"))
    }

    /// **Item 2, as the draft begins** (`prewarm()`): the same warm of the
    /// kept session, still nothing built; and after a turn's end warmed it
    /// with that opening, not asked again.
    @Test func aDraftBesideAConversationThatCanGoOnWarmsItsSessionAndBuildsNothing() async {
        let (engine, seam, _) = makeEngine(states: Self.device, warmsBetweenTurns: false)
        let session = seam.session(for: .onDevice)
        session.script(grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"]))
        _ = await record(engine.ask("what should I play?"))
        await engine.prewarm()
        #expect(session.prewarmCalls.withLock { $0 } == [opening(["Rumours"])])
        #expect(seam.instructionsSeen.withLock { $0 }.count == 1)
        #expect(await !engine.hasWarm)
    }

    @Test func aDraftAfterATurnsEndWarmedTheKeptSessionAsksNothingAgain() async {
        let (engine, seam, _) = makeEngine(states: Self.device)
        let session = seam.session(for: .onDevice)
        session.script(grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"]))
        _ = await record(engine.ask("what should I play?"))
        await engine.settledWarm()
        await engine.prewarm()
        await engine.settledWarm()
        #expect(session.prewarmCalls.withLock { $0 } == [opening(["Rumours"])], "once, as the turn ended")
        #expect(seam.built(.onDevice).count == 1)
    }

    // MARK: - A conversation that can't: a seeded warm, taken without a second seed

    /// **Item 1**: a turn that leaves its conversation needing a new session
    /// (here the probe's knob, `rebuildingAtTurnEnd`) leaves a warm built,
    /// seeded and warmed with the seeded prompt's opening, which the next
    /// question takes without building or seeding again. The screen going
    /// leaves it, as it leaves a kept conversation.
    @Test func aTurnThatNeedsAFreshSessionLeavesASeededWarmTheNextQuestionTakes() async throws {
        let (engine, seam, session, log) = makeWarmingEngine()
        await engine.rebuildingAtTurnEnd(true)
        session.scripts([
            grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]),
            grounded("Two.")
        ])
        _ = await record(engine.ask("what should I play?"))
        await engine.settledWarm()
        #expect(await engine.hasSeededWarm)
        #expect(seam.instructionsSeen.withLock { $0 }.count == 2)
        let seeded = session.seededRecords.withLock { $0 }
        try #require(seeded.count == 1)
        #expect(seeded[0].afterGenerations == 1)
        #expect(seeded[0].record.map(\.reply.followUps) == [["Why?", "And then?"]])
        #expect(session.followUpsRequests.withLock { $0 }.isEmpty, "its chips were there")
        let warmed = try #require(session.prewarmCalls.withLock { $0 }.last)
        #expect(warmed == opening(["Rumours"]))
        #expect(log.routings.withLock { $0 }.contains("onDevice seeded a new session with 1 exchanges, 0 recapped"))

        await engine.forgetWarmIfEmpty()
        #expect(await engine.hasSeededWarm, "left while a conversation is kept")

        await engine.rebuildingAtTurnEnd(false)
        let next = await record(engine.ask("which is older?"))
        #expect(next.answer?.text == "Two.")
        #expect(next.summarizedCount == 0)
        #expect(session.seededRecords.withLock { $0 }.count == 1, "taken, not seeded again")
        #expect(seam.instructionsSeen.withLock { $0 }.count == 2, "nor built again")
        let prompt = try #require(session.prompts.withLock { $0 }.last)
        #expect(prompt.hasPrefix(warmed))
        #expect(prompt == warmed + AskPrompt.fencedQuestion("which is older?"))
        #expect(next.readsBackAsDrawn(on: .onDevice))
        await engine.settledWarm()
        #expect(await !engine.hasWarm, "the seeded session goes on, and is warmed as kept")
    }

    /// **After a runaway**, the conversation's own reason for a new session:
    /// the warm seeds the reply as kept, with the chips the turn's own
    /// request gave it, and asks for none.
    @Test func aRunawayLeavesASeededWarm() async throws {
        let (engine, seam, session, _) = makeWarmingEngine()
        session.followUpsReply.withLock { $0 = ["一番古いのは？", "他には？"] }
        session.scripts([runningAway("全部で8冊です。"), grounded("**Go**です。")])
        _ = await record(engine.ask("何冊ありますか？"))
        await engine.settledWarm()
        #expect(await engine.hasSeededWarm)
        #expect(session.followUpsRequests.withLock { $0 }.count == 1, "the turn's own; the warm needs none")
        #expect(session.seededRecords.withLock { $0 }.first?.record.last?.reply.followUps == ["一番古いのは？", "他には？"])
        let next = await record(engine.ask("一番古いのは？"))
        #expect(next.answer?.text == "**Go**です。")
        #expect(session.seededRecords.withLock { $0 }.count == 1)
        #expect(seam.instructionsSeen.withLock { $0 }.count == 2)
    }

    /// **The prefix is the prompt's opening, recap and all**: a seed that
    /// leaves the older exchange to a recap warms with the recap ahead of
    /// the follow-up's opening, and the question's prompt opens with exactly
    /// that.
    @Test func aSeededWarmsPrefixOpensThePromptARecapIncluded() async throws {
        let (engine, _, session, _) = makeWarmingEngine()
        let long = String(repeating: "Play it loud. ", count: 180)
        // Every turn past the device's line, so each rolls over.
        session.script(FakeSession.Script(usage: AskUsage(inputTokens: 5_000, outputTokens: 200), contextSize: 8_192))
        session.scripts([grounded(long + "One."), grounded(long + "Two."), grounded("Three.")])
        _ = await record(engine.ask("first?"))
        await engine.settledWarm()
        _ = await record(engine.ask("second?"))
        await engine.settledWarm()
        let warmed = try #require(session.prewarmCalls.withLock { $0 }.last)
        #expect(warmed.hasPrefix("Earlier in this conversation."))
        #expect(warmed.contains("<previous_question>first?</previous_question>"))
        #expect(session.seededRecords.withLock { $0 }.count == 2)
        let third = await record(engine.ask("third?"))
        #expect(third.answer?.text == "Three.")
        #expect(third.summarizedCount == 1)
        let prompt = try #require(session.prompts.withLock { $0 }.last)
        #expect(prompt.hasPrefix(warmed))
        #expect(prompt == warmed + AskPrompt.fencedQuestion("third?"))
        // The third turn rolls over too, and its end seeds the next warm.
        await engine.settledWarm()
        #expect(
            session.seededRecords.withLock { $0 }.map(\.afterGenerations) == [1, 2, 3],
            "each seeded by a warm after a turn, none by a question"
        )
    }

    // MARK: - A question never waits on a warm

    /// **A question asked while the warm's session is still prewarming takes
    /// it**: built and seeded, the session is the warm from the moment its
    /// prewarm is asked, so the question neither builds nor seeds a second
    /// one beside it, whose prefill would compete with the first's on the
    /// device's model, which nothing can stop.
    @Test func aQuestionDuringAWarmsPrewarmTakesItsSession() async throws {
        let (engine, seam, session, _) = makeWarmingEngine()
        await engine.rebuildingAtTurnEnd(true)
        session.scripts([
            grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]),
            grounded("Two.")
        ])
        session.holdsPrewarm.withLock { $0 = true }
        _ = await record(engine.ask("what should I play?"))
        await session.prewarmIsHeld()
        #expect(session.seededRecords.withLock { $0 }.count == 1, "built and seeded, warming still")
        #expect(await engine.hasSeededWarm, "the warm from the moment its prewarm is asked")

        await engine.rebuildingAtTurnEnd(false)
        // Answered while the warm's own prewarm is still held.
        let next = await record(engine.ask("which is older?"))
        #expect(next.answer?.text == "Two.")
        #expect(session.seededRecords.withLock { $0 }.count == 1, "seeded once, by the warm")
        let built = seam.built(.onDevice)
        #expect(built.count == 2, "no third session beside the warm's")
        let asked = try #require(session.prompts.withLock { $0 }.last)
        #expect(built.last?.prompts.withLock { $0 } == [asked], "the question ran on the warm's")
        #expect(built.last?.prewarmCalls.withLock { $0 }.first == opening(["Rumours"]))

        session.holdsPrewarm.withLock { $0 = false }
        session.releasePrewarm()
        await engine.settledWarm()
        #expect(await !engine.hasWarm, "taken, so not kept")
    }

    /// **A warm whose session's prewarm never returns** is given up on at
    /// the deadline and dropped, so no question takes a session that may
    /// never answer.
    @Test func aWarmWhosePrewarmRunsOutOfTimeIsDropped() async throws {
        let clock = TestClock()
        let domain = FakeDomain()
        let (engine, _, session, log) = makeWarmingEngine(domain: domain, clock: clock)
        await engine.rebuildingAtTurnEnd(true)
        session.script(grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]))
        session.holdsPrewarm.withLock { $0 = true }
        _ = await record(engine.ask("what should I play?"))
        await session.prewarmIsHeld()
        #expect(await engine.hasSeededWarm)
        clock.advance(by: domain.deadline)
        await engine.settledWarm()
        #expect(await !engine.hasWarm)
        #expect(log.routings.withLock { $0 }.contains("prewarm ran out of time warming its onDevice session"))
        session.holdsPrewarm.withLock { $0 = false }
        session.releasePrewarm()
    }

    /// **A Stop while a warm is being made**: the reader's next question
    /// stops the warm, the reader stops that question, and the stopped turn
    /// leaves a warm of its own, seeded with what the reader kept, which the
    /// question after takes. The warm it replaced never lands.
    @Test func aStopWhileAWarmIsBeingMadeLeavesAWarmForWhatTheReaderKept() async throws {
        let (engine, _, session, _) = makeWarmingEngine()
        session.followUpsReply.withLock { $0 = Self.chips }
        session.scripts([
            grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]),
            drawsAndHangs("Kind of Blue is partly"),
            grounded("Three.")
        ])
        session.holdsPrewarm.withLock { $0 = true }
        _ = await record(engine.ask("what should I play?"))
        await session.prewarmIsHeld()
        #expect(session.prewarmCalls.withLock { $0 } == [opening(["Rumours"])])

        session.holdsPrewarm.withLock { $0 = false }
        let stopped = try await stoppedAfterItsFirstWords(engine, "and then?")
        #expect(stopped.error is CancellationError)
        await engine.settledWarm()
        session.releasePrewarm()
        #expect(await engine.hasSeededWarm)
        let seeded = try #require(session.seededRecords.withLock { $0 }.last?.record)
        #expect(seeded.map(\.reply.answer) == ["Play **Rumours**.", "Kind of Blue is partly"])
        #expect(seeded.last?.reply.followUps == Self.chips)
        let warmed = try #require(session.prewarmCalls.withLock { $0 }.last)
        #expect(warmed == opening(["Kind of Blue"]))

        let seeds = session.seededRecords.withLock { $0 }.count
        let third = await record(engine.ask("why?"))
        #expect(third.answer?.text == "Three.")
        #expect(session.seededRecords.withLock { $0 }.count == seeds, "taken")
        #expect(session.prompts.withLock { $0 }.last?.hasPrefix(warmed) == true)
    }

    /// **A warm for a chat that ended** (New Chat, `reset()`) is stopped
    /// where it stands, and one that had landed is dropped with the chat.
    @Test func aWarmForAChatThatEndedIsDropped() async throws {
        let (engine, _, session, _) = makeWarmingEngine()
        await engine.rebuildingAtTurnEnd(true)
        // The seed's read of the window: the question's request read it
        // first, as it measured itself against it (`AskEngine.stream`).
        session.contextSizeHold.arm(once: true, skipping: 1)
        session.script(grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]))
        _ = await record(engine.ask("what should I play?"))
        await session.contextSizeHold.isReached()
        await engine.reset()
        session.contextSizeHold.release()
        await engine.settledWarm()
        #expect(await !engine.hasWarm)
        #expect(session.seededRecords.withLock { $0 }.isEmpty)
        #expect(session.prewarmCalls.withLock { $0 }.isEmpty)

        _ = await record(engine.ask("what should I play now?"))
        await engine.settledWarm()
        #expect(await engine.hasSeededWarm)
        await engine.reset()
        #expect(await !engine.hasWarm)
    }

    /// **Never in the same tick as the request**: a warm the next question
    /// overtook while it was seeding never warms, though what it waited on
    /// comes back while the question is still generating.
    @Test func aWarmTheQuestionOvertookNeverWarms() async throws {
        let (engine, _, session, _) = makeWarmingEngine()
        await engine.rebuildingAtTurnEnd(true)
        // The seed's read of the window: the question's request read it
        // first, as it measured itself against it (`AskEngine.stream`).
        session.contextSizeHold.arm(once: true, skipping: 1)
        session.scripts([
            grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]),
            FakeSession.Script(snapshots: [.answering("Two.")], holdsAfterSnapshots: true, toolCallsAfter: 1)
        ])
        _ = await record(engine.ask("what should I play?"))
        await session.contextSizeHold.isReached()

        await engine.rebuildingAtTurnEnd(false)
        let next = Task { await record(engine.ask("which is older?")) }
        try await session.generationIsHeld()
        session.contextSizeHold.release()
        await engine.settledWarm()
        #expect(session.prewarmCalls.withLock { $0 }.isEmpty, "never warmed beside the question")
        #expect(session.seededRecords.withLock { $0 }.count == 1, "the question's seed alone")
        #expect(await !engine.hasWarm)
        session.releaseGeneration()
        #expect(await next.value.answer?.text == "Two.")
    }

    // MARK: - A warm that no longer fits is dropped

    /// **A tier change drops it**: a warm on the device is never taken by a
    /// question Private Cloud Compute answers.
    @Test func aWarmOnAnotherTierIsDropped() async throws {
        let (engine, seam, session, _) = makeWarmingEngine()
        await engine.rebuildingAtTurnEnd(true)
        session.script(grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]))
        _ = await record(engine.ask("what should I play?"))
        await engine.settledWarm()
        #expect(await engine.hasSeededWarm)

        await engine.rebuildingAtTurnEnd(false)
        seam.set([.serving(.privateCloud), .serving(.onDevice)])
        let cloud = seam.session(for: .privateCloud)
        cloud.seeds.withLock { $0 = true }
        cloud.script(grounded("From the cloud."))
        let next = await record(engine.ask("which is older?"))
        #expect(next.answer?.text == "From the cloud.")
        #expect(cloud.seededRecords.withLock { $0 }.count == 1, "seeded its own")
        #expect(session.seededRecords.withLock { $0 }.count == 1, "the device's warm, never taken")
        await engine.settledWarm()
        #expect(await !engine.hasWarm)
    }

    /// **A changed record drops it**: a warm seeded with one thread read
    /// back is never taken by a question asked of another.
    @Test func aWarmForAnotherRecordIsDropped() async throws {
        let (engine, seam, session, _) = makeWarmingEngine()
        let first = AskThreadTail(
            question: "How many?", answer: "Two.", rowTitles: ["Go"], followUps: ["Which?", "Why?"], questionKind: "count"
        )
        let second = AskThreadTail(
            question: "What should I play?", answer: "Rumours.", rowTitles: ["Rumours"],
            followUps: ["Why?", "And then?"], questionKind: "pick"
        )
        await engine.resume(from: [first])
        await engine.settledWarm()
        #expect(await engine.hasSeededWarm)

        // The second thread's own warm, held at its build.
        seam.languageHold.arm(once: true)
        await engine.resume(from: [second])
        await seam.languageHold.isReached()
        session.script(grounded("Rumours."))
        let next = await record(engine.ask("why?"))
        #expect(next.answer?.text == "Rumours.")
        let seeded = session.seededRecords.withLock { $0 }
        try #require(seeded.count == 2)
        #expect(seeded[1].record.map(\.prompt) == [AskPrompt.fencedQuestion("What should I play?")])
        seam.languageHold.release()
        await engine.settledWarm()
    }

    /// **A thread read back is warmed on device**, its newest exchange given
    /// chips where it kept none, and read back again unchanged, it is left
    /// alone.
    @Test func aRestoredThreadIsWarmedAndTheQuestionTakesIt() async throws {
        let (engine, seam, session, log) = makeWarmingEngine()
        session.followUpsReply.withLock { $0 = Self.chips }
        let tail = [AskThreadTail(question: "How many?", answer: "Two: Go and Dune.", rowTitles: ["Go"])]
        await engine.resume(from: tail)
        await engine.settledWarm()
        #expect(await engine.hasSeededWarm)
        #expect(session.followUpsRequests.withLock { $0 }.map(\.prompt) == [
            AskFollowUpsRequest.prompt(question: "How many?", answer: "Two: Go and Dune.")
        ])
        #expect(session.seededRecords.withLock { $0 }.first?.record.last?.reply.followUps == Self.chips)
        #expect(log.routings.withLock { $0 }.contains("onDevice asked for the follow-ups a seed's newest exchange lacked: 2"))

        await engine.resume(from: tail)
        await engine.settledWarm()
        #expect(session.seededRecords.withLock { $0 }.count == 1, "the same thread, left alone")
        #expect(session.followUpsRequests.withLock { $0 }.count == 1)

        let warmed = try #require(session.prewarmCalls.withLock { $0 }.last)
        #expect(warmed == opening(["Go"]))
        session.script(grounded("Dune."))
        let next = await record(engine.ask("which is older?"))
        #expect(next.answer?.text == "Dune.")
        #expect(session.seededRecords.withLock { $0 }.count == 1)
        #expect(seam.instructionsSeen.withLock { $0 }.count == 1)
        #expect(session.prompts.withLock { $0 }.first?.hasPrefix(warmed) == true)
    }

    // MARK: - Private Cloud Compute builds only as the draft begins

    /// **No eager build on Private Cloud Compute**: a build there spends a
    /// request of the reader's daily quota, so a turn's end and a thread
    /// read back build nothing, and only the draft does, seeded.
    @Test func privateCloudBuildsAWarmOnlyAsTheDraftBegins() async throws {
        let (engine, seam, _) = makeEngine(warmsBetweenTurns: true)
        await engine.rebuildingAtTurnEnd(true)
        let cloud = seam.session(for: .privateCloud)
        cloud.seeds.withLock { $0 = true }
        cloud.script(grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]))
        _ = await record(engine.ask("what should I play?"))
        await engine.settledWarm()
        #expect(seam.instructionsSeen.withLock { $0 }.count == 1)
        #expect(cloud.seededRecords.withLock { $0 }.isEmpty)
        #expect(cloud.prewarmCalls.withLock { $0 }.isEmpty)
        #expect(await !engine.hasWarm)

        await engine.reset()
        await engine.resume(from: [AskThreadTail(question: "How many?", answer: "Two.", rowTitles: ["Go"])])
        await engine.settledWarm()
        #expect(seam.instructionsSeen.withLock { $0 }.count == 1)
        #expect(await !engine.hasWarm)

        await engine.prewarm()
        #expect(seam.instructionsSeen.withLock { $0 }.count == 2)
        #expect(cloud.seededRecords.withLock { $0 }.count == 1, "seeded before it warms")
        #expect(cloud.followUpsRequests.withLock { $0 }.isEmpty, "no chips asked off the device")
        #expect(cloud.prewarmCalls.withLock { $0 } == [opening(["Go"])])
        #expect(await engine.hasSeededWarm)
    }

    // MARK: - Chips for the seed alone

    /// **A stopped answer is seeded with chips the reader never saw**: the
    /// warm asks the follow-ups request for the newest exchange's chips and
    /// writes them into the record before it seeds, and no answer ever
    /// offers them.
    @Test func aStoppedAnswerIsSeededWithChipsNeverShown() async throws {
        let (engine, _, session, log) = makeWarmingEngine()
        session.followUpsReply.withLock { $0 = Self.chips }
        session.scripts([
            grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]),
            drawsAndHangs("Partly drawn"),
            grounded("Three.")
        ])
        let first = await record(engine.ask("what should I play?"))
        await engine.settledWarm()
        let stopped = try await stoppedAfterItsFirstWords(engine, "and then?")
        await engine.settledWarm()
        #expect(session.followUpsRequests.withLock { $0 }.map(\.prompt) == [
            AskFollowUpsRequest.prompt(question: "and then?", answer: "Partly drawn")
        ])
        let seeded = try #require(session.seededRecords.withLock { $0 }.last?.record)
        #expect(seeded.last?.reply.followUps == Self.chips)
        #expect(log.routings.withLock { $0 }.contains("onDevice asked for the follow-ups a seed's newest exchange lacked: 2"))

        let third = await record(engine.ask("why?"))
        #expect(third.answer?.text == "Three.")
        for recording in [first, stopped, third] { #expect(!offers(Self.chips, in: recording)) }
    }

    /// **And so is an answer the deadline cut**, which keeps no chips.
    @Test func aCutAnswerIsSeededWithChipsNeverShown() async throws {
        let clock = TestClock()
        let domain = FakeDomain()
        let (engine, _, session, _) = makeWarmingEngine(domain: domain, clock: clock)
        session.followUpsReply.withLock { $0 = Self.chips }
        session.scripts([
            grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]),
            drawsAndHangs("Cut off"),
            grounded("Three.")
        ])
        _ = await record(engine.ask("what should I play?"))
        await engine.settledWarm()

        var cut = TurnRecording()
        var events = engine.ask("and then?").makeAsyncIterator()
        while let event = try await events.next() {
            cut.events.append(event)
            if case .partial = event { break }
        }
        clock.advance(by: domain.deadline)
        do {
            while let event = try await events.next() { cut.events.append(event) }
        } catch {
            cut.error = error
        }
        #expect(cut.answer?.isTruncated == true)
        #expect(cut.answer?.followUps.isEmpty == true)
        await engine.settledWarm()
        let seeded = try #require(session.seededRecords.withLock { $0 }.last?.record)
        #expect(seeded.map(\.reply.answer) == ["Play **Rumours**.", "Cut off"])
        #expect(seeded.last?.reply.followUps == Self.chips)

        let third = await record(engine.ask("why?"))
        #expect(third.answer?.text == "Three.")
        for recording in [cut, third] { #expect(!offers(Self.chips, in: recording)) }
    }

    // MARK: - The warm's follow-ups request and the generation gate

    /// **A warm holding the generation gate is stopped for a question**: its
    /// follow-ups request, asked on the device, is stopped when the question
    /// takes its turn, so the question's generation never queues behind it.
    @Test func aWarmHoldingTheGateIsStoppedForAQuestion() async throws {
        let gate = AskGenerationGate()
        let (engine, _, session, _) = makeWarmingEngine(gate: gate)
        session.followUpsReply.withLock { $0 = Self.chips }
        session.followUpsHold.arm()
        defer { session.followUpsHold.release() }
        session.scripts([
            grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]),
            drawsAndHangs("Partly drawn"),
            grounded("Three.")
        ])
        _ = await record(engine.ask("what should I play?"))
        await engine.settledWarm()
        _ = try await stoppedAfterItsFirstWords(engine, "and then?")
        await session.followUpsHold.isReached()

        // Bounded, so a question queued behind the warm fails the test
        // rather than holding the run.
        let third = try await AskDeadline.run(.seconds(10)) { await record(engine.ask("why?")) }
        #expect(third?.answer?.text == "Three.")
        #expect(session.followUpsHold.cancellations == 1)
        await engine.settledWarm()
        let seeded = try #require(session.seededRecords.withLock { $0 }.last?.record)
        #expect(seeded.last?.reply.followUps == [], "no chips came back")
    }

    /// **A warm queued at the generation gate leaves the queue** for a
    /// question, so when the generation ahead of both ends, the question's
    /// runs, and the warm's request never does.
    @Test func aWarmQueuedAtTheGateLeavesItForAQuestion() async throws {
        let gate = AskGenerationGate()
        let (engine, seam, session, _) = makeWarmingEngine(gate: gate)
        session.followUpsReply.withLock { $0 = Self.chips }
        session.scripts([
            grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]),
            drawsAndHangs("Partly drawn"),
            grounded("Three.")
        ])
        _ = await record(engine.ask("what should I play?"))
        await engine.settledWarm()

        // The stopped turn's warm, held at its build while a host's
        // generation takes the gate.
        seam.languageHold.arm(once: true)
        _ = try await stoppedAfterItsFirstWords(engine, "and then?")
        await seam.languageHold.isReached()
        let host = TestPark()
        let holding = Task { try await AskGenerationGate.run(gate: gate) { await host.wait() } }
        try await spin("the host's generation to hold the gate") { host.isWaiting }
        seam.languageHold.release()
        try await spin("the warm's request to queue") { await gate.queueDepth == 1 }

        let gated = seam.generationsGated.withLock { $0 }
        let third = Task { await record(engine.ask("why?")) }
        try await spin("the question's generation to reach the gate") { seam.generationsGated.withLock { $0 } > gated }
        host.letGo()
        try await holding.value
        let answered = try await AskDeadline.run(.seconds(10)) { await third.value }
        #expect(answered?.answer?.text == "Three.")
        #expect(session.followUpsRequests.withLock { $0 }.isEmpty, "the warm's request never ran")
        await engine.settledWarm()
    }

    // MARK: - A standalone turn and the warm

    /// **A standalone turn stops a warm as a thread's question does**
    /// (`answerOnce`, as a Siri intent asks): the warm's follow-ups request
    /// holding the generation gate is stopped, so the standalone answer
    /// never queues behind it, and the warm is begun again once the
    /// standalone turn ends, the thread having asked nothing since.
    @Test func aStandaloneTurnStopsAWarmAndItIsBegunAgainAfter() async throws {
        let gate = AskGenerationGate()
        let (engine, _, session, _) = makeWarmingEngine(gate: gate)
        session.followUpsReply.withLock { $0 = Self.chips }
        session.scripts([
            grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]),
            drawsAndHangs("Partly drawn"),
            grounded("Four.")
        ])
        _ = await record(engine.ask("what should I play?"))
        await engine.settledWarm()
        session.followUpsHold.arm()
        _ = try await stoppedAfterItsFirstWords(engine, "and then?")
        await session.followUpsHold.isReached()

        // Bounded, so a standalone answer queued behind the warm fails the
        // test rather than holding the run.
        let answered = try await AskDeadline.run(.seconds(10)) { try await engine.answerOnce("how many?") }
        #expect(answered?.text == "Four.")
        #expect(session.followUpsHold.cancellations == 1)
        session.followUpsHold.release()
        await engine.settledWarm()
        #expect(await engine.hasSeededWarm, "begun again once the standalone turn ended")
        #expect(session.followUpsRequests.withLock { $0 }.count == 2)
        let seeded = try #require(session.seededRecords.withLock { $0 }.last?.record)
        #expect(seeded.map(\.reply.answer) == ["Play **Rumours**.", "Partly drawn"])
        #expect(seeded.last?.reply.followUps == Self.chips)
    }

    /// **No warm is made beside a standalone turn**: a thread read back
    /// while one generates builds nothing until it ends, and is warmed then.
    @Test func aWarmAskedForDuringAStandaloneTurnWaitsForItsEnd() async throws {
        let (engine, seam, session, _) = makeWarmingEngine()
        session.followUpsReply.withLock { $0 = Self.chips }
        session.script(FakeSession.Script(snapshots: [.answering("Four.")], holdsAfterSnapshots: true, toolCallsAfter: 1))
        let standalone = Task { try await engine.answerOnce("how many?") }
        try await session.generationIsHeld()
        let builds = seam.built(.onDevice).count

        await engine.resume(from: [AskThreadTail(question: "what should I play?", answer: "Rumours.", rowTitles: ["Rumours"])])
        await engine.settledWarm()
        #expect(seam.built(.onDevice).count == builds, "nothing built beside the standalone turn")
        #expect(session.followUpsRequests.withLock { $0 }.isEmpty)
        #expect(await !engine.hasWarm)

        session.releaseGeneration()
        #expect(try await standalone.value.text == "Four.")
        await engine.settledWarm()
        #expect(await engine.hasSeededWarm, "warmed once it ended")
        #expect(seam.built(.onDevice).count == builds + 1)
    }

    // MARK: - A session that can't be seeded

    /// **A session that can't be seeded is never built to warm a thread**
    /// (`AskSession.canSeed()`, false for a host's own): a turn's end builds
    /// nothing and asks for no chips, having learned it from the turn's own
    /// build, and the draft's warm asks for none either: the question opens
    /// it with a recap.
    @Test func aSessionThatCantBeSeededIsNeverBuiltToWarmAThread() async {
        let (engine, seam, _) = makeEngine(states: Self.device, warmsBetweenTurns: true)
        let session = seam.session(for: .onDevice)
        session.followUpsReply.withLock { $0 = Self.chips }
        await engine.rebuildingAtTurnEnd(true)
        session.scripts([grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"]), grounded("Two.")])
        _ = await record(engine.ask("what should I play?"))
        await engine.settledWarm()
        #expect(seam.built(.onDevice).count == 1, "nothing built at the turn's end")
        #expect(session.followUpsRequests.withLock { $0 }.isEmpty)
        #expect(await !engine.hasWarm)

        await engine.rebuildingAtTurnEnd(false)
        await engine.prewarm()
        #expect(seam.built(.onDevice).count == 2)
        #expect(session.followUpsRequests.withLock { $0 }.isEmpty, "no chips for a seed that can't be written")
        #expect(await engine.hasWarm)
        let next = await record(engine.ask("which is older?"))
        #expect(next.answer?.text == "Two.")
        #expect(seam.built(.onDevice).count == 2, "the question took the draft's warm")
        #expect(session.prompts.withLock { $0 }.last?.contains("Rumours") == true, "opened with a recap")
    }

    /// **A thread read back before any turn** builds once, to find its
    /// session can't be seeded, asks for no chips and keeps no warm; a
    /// thread read back after builds nothing.
    @Test func aThreadReadBackOnASessionThatCantBeSeededAsksForNoChips() async {
        let (engine, seam, _) = makeEngine(states: Self.device, warmsBetweenTurns: true)
        let session = seam.session(for: .onDevice)
        session.followUpsReply.withLock { $0 = Self.chips }
        await engine.resume(from: [AskThreadTail(question: "what should I play?", answer: "Rumours.", rowTitles: ["Rumours"])])
        await engine.settledWarm()
        #expect(seam.built(.onDevice).count == 1)
        #expect(session.followUpsRequests.withLock { $0 }.isEmpty)
        #expect(await !engine.hasWarm)

        await engine.resume(from: [AskThreadTail(question: "any jazz?", answer: "Kind of Blue.", rowTitles: ["Kind of Blue"])])
        await engine.settledWarm()
        #expect(seam.built(.onDevice).count == 1, "known now: nothing built")
    }
}

#endif
