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

    /// An on-device reply the token cap ended with every field written: its
    /// answer kept as finished, and its conversation needing a new session,
    /// which the turn's end warms (`AskConversation.needsFreshSession`).
    private func capped(
        _ text: String, kind: AskQuestionKind? = nil, tiles: [String]? = nil, followUps: [String]? = nil
    ) -> FakeSession.Script {
        FakeSession.Script(
            snapshots: [.answering(text, kind: kind, tiles: tiles, followUps: followUps, reachedTokenCap: true)],
            toolCallsAfter: 1
        )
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
    /// (here the token cap) leaves a warm built,
    /// seeded and warmed with the seeded prompt's opening, which the next
    /// question takes without building or seeding again. The screen going
    /// leaves it, as it leaves a kept conversation.
    @Test func aTurnThatNeedsAFreshSessionLeavesASeededWarmTheNextQuestionTakes() async throws {
        let (engine, seam, session, log) = makeWarmingEngine()
        session.scripts([
            capped("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]),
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
        session.scripts([
            capped("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]),
            grounded("Two.")
        ])
        session.holdsPrewarm.withLock { $0 = true }
        _ = await record(engine.ask("what should I play?"))
        await session.prewarmIsHeld()
        #expect(session.seededRecords.withLock { $0 }.count == 1, "built and seeded, warming still")
        #expect(await engine.hasSeededWarm, "the warm from the moment its prewarm is asked")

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
        session.script(capped("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]))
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
        #expect(seeded.last?.reply.followUps == [], "seeded as the reader was shown it")
        #expect(session.followUpsRequests.withLock { $0 }.isEmpty)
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
        // The seed's read of the window: the question's request read it
        // first, as it measured itself against it (`AskEngine.stream`).
        session.contextSizeHold.arm(once: true, skipping: 1)
        session.script(capped("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]))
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
        // The seed's read of the window: the question's request read it
        // first, as it measured itself against it (`AskEngine.stream`).
        session.contextSizeHold.arm(once: true, skipping: 1)
        session.scripts([
            capped("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]),
            FakeSession.Script(snapshots: [.answering("Two.")], holdsAfterSnapshots: true, toolCallsAfter: 1)
        ])
        _ = await record(engine.ask("what should I play?"))
        await session.contextSizeHold.isReached()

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
        session.script(capped("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "And then?"]))
        _ = await record(engine.ask("what should I play?"))
        await engine.settledWarm()
        #expect(await engine.hasSeededWarm)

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

    /// **A thread read back is warmed on device**, seeded with the record as
    /// it was saved, and read back again unchanged, it is left alone.
    @Test func aRestoredThreadIsWarmedAndTheQuestionTakesIt() async throws {
        let (engine, seam, session, _) = makeWarmingEngine()
        let tail = [AskThreadTail(question: "How many?", answer: "Two: Go and Dune.", rowTitles: ["Go"])]
        await engine.resume(from: tail)
        await engine.settledWarm()
        #expect(await engine.hasSeededWarm)
        #expect(session.followUpsRequests.withLock { $0 }.isEmpty, "a warm runs no generation")
        #expect(session.seededRecords.withLock { $0 }.first?.record.last?.reply.followUps == [])

        await engine.resume(from: tail)
        await engine.settledWarm()
        #expect(session.seededRecords.withLock { $0 }.count == 1, "the same thread, left alone")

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
        #expect(cloud.prewarmCalls.withLock { $0 } == [opening(["Go"])])
        #expect(await engine.hasSeededWarm)
    }

    // MARK: - A session that refuses the seed

    /// **A session that refuses the seed keeps no warm between turns**
    /// (`AskSession.seed(_:)`, false for a host's own): the refusal is the
    /// answer, and the session a turn's end built is let go. The draft's warm
    /// is kept unseeded, and the question opens it with a recap rather than
    /// seed it again.
    @Test func aSessionThatRefusesTheSeedKeepsNoWarmBetweenTurns() async {
        let (engine, seam, _) = makeEngine(states: Self.device, warmsBetweenTurns: true)
        let session = seam.session(for: .onDevice)
        session.scripts([capped("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: Self.chips), grounded("Two.")])
        _ = await record(engine.ask("what should I play?"))
        await engine.settledWarm()
        #expect(seam.built(.onDevice).count == 2, "built at the turn's end, refused and let go")
        #expect(await !engine.hasWarm)

        await engine.prewarm()
        #expect(seam.built(.onDevice).count == 3)
        #expect(await engine.hasWarm)
        let next = await record(engine.ask("which is older?"))
        #expect(next.answer?.text == "Two.")
        #expect(seam.built(.onDevice).count == 3, "the question took the draft's warm")
        #expect(session.seededRecords.withLock { $0 }.count == 2, "never offered the record twice")
        #expect(session.prompts.withLock { $0 }.last?.contains("Rumours") == true, "opened with a recap")
    }
}

#endif
