#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import FoundationModels
import Synchronization
import Testing
@testable import AskCore

/// **The engine owns the conversation** (plan.md §2B): every exchange the
/// reader saw enters its record, and a session it can't go on from is
/// replaced by one it builds and seeds with that record
/// (`AskSession.seed(_:)`), the referent straight before the question. A
/// healthy session goes on untouched, and a host's session that doesn't
/// seed opens with a recap, as before.
extension AskEngineTests {
    /// An on-device engine whose session seeds, as `AppleAskSession` does.
    private func makeSeedingEngine(
        domain: FakeDomain = FakeDomain()
    ) -> (AskEngine<FakeDomain>, FakeSeam, FakeSession, FakeLogSink) {
        let (engine, seam, log) = makeEngine(
            domain: domain, states: [.down(.privateCloud, .notEntitled), .serving(.onDevice)]
        )
        let session = seam.session(for: .onDevice)
        session.seeds.withLock { $0 = true }
        return (engine, seam, session, log)
    }

    /// A grounded on-device reply that runs away in its answer: stopped
    /// where its structure shows, and kept, finished, with the follow-ups a
    /// request of their own gives (`AskRunaway`, `AskFollowUpsRequest`).
    private func runsAway(_ prose: String) -> FakeSession.Script {
        FakeSession.Script(snapshots: [.answering(prose + "」}ctrl46```json")], hangsAfterSnapshots: true, toolCallsAfter: 1)
    }

    /// The reply `answer` showed, as the record writes it.
    private func shown(
        _ answer: String, kind: AskQuestionKind = .other, tiles: [String] = [], followUps: [String] = []
    ) -> AskReplySnapshot {
        AskReplySnapshot(answer: answer, questionKind: kind.rawValue, showsEveryMatch: false, tiles: tiles, followUps: followUps)
    }

    // MARK: - A healthy session

    /// **A healthy session goes on untouched**: no seed, no new session, and
    /// a follow-up's prompt.
    @Test func aHealthySessionGoesOnUntouched() async throws {
        let (engine, seam, session, _) = makeSeedingEngine()
        session.scripts([grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"]), grounded("Two.")])
        _ = await record(engine.ask("what should I play?"))
        let next = await record(engine.ask("which is older?"))
        #expect(next.answer?.text == "Two.")
        #expect(session.seededRecords.withLock { $0 }.isEmpty)
        #expect(seam.instructionsSeen.withLock { $0 }.count == 1)
        #expect(session.prompts.withLock { $0 }.last?.hasPrefix("The answer you just gave was about these") == true)
    }

    // MARK: - Every other continuation: seed, then a follow-up's prompt

    /// **After a runaway, the next question is asked on a new session seeded
    /// with the record** (#145, #159): the reply as the reader was shown it,
    /// every field written, the follow-ups request's chips included, and
    /// none of the runaway; then a follow-up's prompt, the referent straight
    /// before the question, and no recap. The turn after it goes on on the
    /// seeded session.
    @Test func afterARunawayTheNextQuestionIsSeeded() async throws {
        let (engine, seam, session, log) = makeSeedingEngine()
        session.followUpsReply.withLock { $0 = ["一番古いのは？", "他には？"] }
        session.scripts([runsAway("全部で8冊です。"), grounded("**Go**です。"), grounded("三。")])
        let first = await record(engine.ask("何冊ありますか？"))
        #expect(first.answer?.followUps == ["一番古いのは？", "他には？"])
        let second = await record(engine.ask("一番古いのは？"))
        #expect(second.answer?.text == "**Go**です。")
        #expect(second.summarizedCount == 0)
        let seeded = session.seededRecords.withLock { $0 }
        try #require(seeded.count == 1)
        let prompts = session.prompts.withLock { $0 }
        #expect(seeded[0].afterGenerations == 1)
        #expect(seeded[0].record == [AskExchange(
            prompt: prompts[0], reply: shown("全部で8冊です。", followUps: ["一番古いのは？", "他には？"]), shape: .full
        )])
        #expect(!seeded[0].record.contains { ($0.reply.answer ?? "").contains("ctrl") }, "never the runaway")
        #expect(prompts[1] == AskContinuation.followUpPrompt(question: "一番古いのは？", referentTitles: []))
        #expect(log.routings.withLock { $0 }.contains("onDevice seeded a new session with 1 exchanges, 0 recapped"))
        let third = await record(engine.ask("いつの本？"))
        #expect(third.answer?.text == "三。")
        #expect(session.seededRecords.withLock { $0 }.count == 1, "the seeded session goes on")
        #expect(seam.instructionsSeen.withLock { $0 }.count == 2)
        for recording in [first, second, third] { #expect(recording.readsBackAsDrawn(on: .onDevice)) }
    }

    /// **After the cap, too**: a reply the cap cut in its follow-ups keeps
    /// its finished fields, and the record writes them as shown.
    @Test func afterTheCapTheNextQuestionIsSeeded() async throws {
        let (engine, _, session, _) = makeSeedingEngine()
        session.scripts([
            FakeSession.Script(
                snapshots: [.answering(
                    "Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Which?", "And th"],
                    reachedTokenCap: true
                )],
                toolCallsAfter: 1
            ),
            grounded("Two.")
        ])
        _ = await record(engine.ask("what should I play?"))
        let next = await record(engine.ask("which is older?"))
        #expect(next.summarizedCount == 0)
        let record = try #require(session.seededRecords.withLock { $0 }.first?.record)
        #expect(record.map(\.reply) == [shown("Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Which?"])])
        #expect(session.prompts.withLock { $0 }.last?.contains("<rows>Rumours</rows>") == true)
        #expect(next.readsBackAsDrawn(on: .onDevice))
    }

    /// **After the reader's Stop**, the stopped turn enters the record as
    /// they kept it: its prompt as sent and the words drawn, every other
    /// field empty, which they were never shown.
    @Test func afterAStopTheNextQuestionIsSeededWithWhatTheReaderKept() async throws {
        let (engine, _, session, _) = makeSeedingEngine()
        session.scripts([
            grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"]),
            FakeSession.Script(snapshots: [.answering("Partly drawn")], hangsAfterSnapshots: true, toolCallsAfter: 1),
            grounded("Three.")
        ])
        _ = await record(engine.ask("what should I play?"))
        var events = engine.ask("and then?").makeAsyncIterator()
        while let event = try await events.next() {
            if case .partial = event { break }
        }
        await engine.stop()
        while (try? await events.next()) != nil {}
        let third = await record(engine.ask("why?"))
        #expect(third.answer?.text == "Three.")
        let record = try #require(session.seededRecords.withLock { $0 }.first?.record)
        try #require(record.count == 2)
        #expect(record[1].prompt == session.prompts.withLock { $0 }[1])
        #expect(record[1].reply == shown("Partly drawn"))
        #expect(third.summarizedCount == 0)
    }

    /// **After a failed follow-up**, the next question is seeded with what
    /// the thread said before it.
    @Test func afterAFailureTheNextQuestionIsSeeded() async throws {
        let (engine, _, session, _) = makeSeedingEngine()
        session.scripts([
            grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"]),
            FakeSession.Script(error: AskError.couldNotAnswer),
            grounded("Three.")
        ])
        _ = await record(engine.ask("what should I play?"))
        #expect(await record(engine.ask("and then?")).error != nil)
        let third = await record(engine.ask("why?"))
        #expect(third.answer?.text == "Three.")
        #expect(session.seededRecords.withLock { $0 }.map { $0.record.map(\.reply) } == [[
            shown("Play **Rumours**.", kind: .pick, tiles: ["Rumours"])
        ]])
        #expect(third.readsBackAsDrawn(on: .onDevice))
    }

    /// **After the deadline**, the answer it cut enters the record as far as
    /// it was drawn, and the next question is seeded with it.
    @Test(.racesTheClock) func afterTheDeadlineTheNextQuestionIsSeededWithTheCutAnswer() async throws {
        let domain = FakeDomain()
        let (engine, _, session, _) = makeSeedingEngine(domain: domain)
        session.scripts([
            grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"]),
            FakeSession.Script(snapshots: [.answering("Cut off")], hangsAfterSnapshots: true, toolCallsAfter: 1),
            grounded("Three.")
        ])
        _ = await record(engine.ask("what should I play?"))
        domain.deadlineOverride.set(.milliseconds(300))
        let cut = await record(engine.ask("and then?"))
        #expect(cut.answer?.isTruncated == true)
        domain.deadlineOverride.set(nil)
        _ = await record(engine.ask("why?"))
        let record = try #require(session.seededRecords.withLock { $0 }.first?.record)
        #expect(record.map(\.reply.answer) == ["Play **Rumours**.", "Cut off"])
        #expect(record.last?.reply == shown("Cut off"))
    }

    /// **After a hand-down**, the fallback's session is seeded with the
    /// record the other tier's session said, rather than told a recap.
    @Test func afterAHandDownTheFallbacksSessionIsSeeded() async throws {
        let (engine, seam, _) = makeEngine()
        let cloud = seam.session(for: .privateCloud)
        let device = seam.session(for: .onDevice)
        device.seeds.withLock { $0 = true }
        cloud.scripts([
            grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"]),
            FakeSession.Script(error: AskError.privateCloudUnreachable, toolCallsAfter: 1)
        ])
        device.script(grounded("Two."))
        _ = await record(engine.ask("what should I play?"))
        let second = await record(engine.ask("which is older?"))
        #expect(second.answer?.text == "Two.")
        #expect(second.summarizedCount == 0)
        let record = try #require(device.seededRecords.withLock { $0 }.first?.record)
        #expect(record == [AskExchange(
            prompt: cloud.prompts.withLock { $0 }[0], reply: shown("Play **Rumours**.", kind: .pick, tiles: ["Rumours"]),
            shape: .full
        )])
        #expect(second.readsBackAsDrawn(on: .onDevice))
    }

    /// **After a rollover, the newest exchanges that fit the window are
    /// seeded, and the older ones recapped** (`AskContinuation.seeding`):
    /// two long answers don't fit an on-device seed together, so the newer
    /// is seeded and the older told as a recap ahead of the follow-up's
    /// prompt, which reports `.summarized`.
    @Test func aRolloverSeedsTheNewestExchangesThatFitAndRecapsTheRest() async throws {
        let (engine, _, session, _) = makeSeedingEngine()
        let long = String(repeating: "Play it loud. ", count: 180)
        // Every turn past the device's line, so each rolls over.
        session.script(FakeSession.Script(usage: AskUsage(inputTokens: 5_000, outputTokens: 200), contextSize: 8_192))
        session.scripts([grounded(long + "One."), grounded(long + "Two."), grounded("Three.")])
        _ = await record(engine.ask("first?"))
        await engine.settledWarm()
        let second = await record(engine.ask("second?"))
        await engine.settledWarm()
        #expect(second.summarizedCount == 0)
        let third = await record(engine.ask("third?"))
        await engine.settledWarm()
        #expect(third.answer?.text == "Three.")
        #expect(third.summarizedCount == 1)
        // Seeded by each turn's end's warm, the next question taking it.
        let seeded = session.seededRecords.withLock { $0 }
        try #require(seeded.map(\.afterGenerations) == [1, 2, 3])
        let prompts = session.prompts.withLock { $0 }
        #expect(seeded[1].record.map(\.prompt) == [prompts[1]], "the newest exchange alone fits")
        #expect(prompts[2].hasPrefix("Earlier in this conversation."))
        #expect(prompts[2].contains("<previous_question>first?</previous_question>"))
        #expect(!prompts[2].contains("<previous_question>second?</previous_question>"))
        #expect(prompts[2].hasSuffix(AskContinuation.followUpPrompt(question: "third?", referentTitles: [])))
        #expect(third.readsBackAsDrawn(on: .onDevice))
    }

    /// **After a relaunch, the record read back from disk is seeded**, its
    /// questions and prose with no rows: the thread's tool entries went with
    /// its process.
    @Test func afterARelaunchTheThreadReadBackIsSeededWithNoRows() async throws {
        let (engine, _, session, _) = makeSeedingEngine()
        session.toolEntries.withLock { $0 = [Self.calls] }
        session.script(grounded("Dune."))
        await engine.resume(from: [AskThreadTail(question: "How many?", answer: "Two.", rowTitles: ["Dune"])])
        let next = await record(engine.ask("Which is older?"))
        #expect(next.answer?.text == "Dune.")
        #expect(next.summarizedCount == 0)
        #expect(session.seededRecords.withLock { $0 }.map(\.record) == [[AskExchange(
            prompt: AskPrompt.fencedQuestion("How many?"), reply: shown("Two.", tiles: ["Dune"]), shape: .full
        )]])
        #expect(session.prompts.withLock { $0 }.first?.contains("<rows>Dune</rows>") == true)
    }

    /// **A thread read back seeds its real kind and chips** (item 7): each
    /// restored exchange's reply as the reader was shown it, a count's with
    /// no tiles, and, on device with an answer language, its prompt ended
    /// with the language as every live prompt is. The record keeps the
    /// prompt as read back, so the next seed ends it once, not twice.
    @Test func aRestoredThreadSeedsItsKindAndChipsAndEndsItsPrompts() async throws {
        let (engine, seam, session, _) = makeSeedingEngine()
        seam.language.withLock { $0 = "Korean" }
        session.scripts([grounded("Dune."), runsAway("Go."), grounded("Rumours.")])
        await engine.resume(from: [
            AskThreadTail(
                question: "How many?", answer: "Two: Go and Dune.", rowTitles: ["Go", "Dune"],
                followUps: ["Which is oldest?", "Any on vinyl?"], questionKind: "count"
            ),
            AskThreadTail(
                question: "What should I play?", answer: "Play Rumours.", rowTitles: ["Rumours"],
                followUps: ["Why?", "Another?"], questionKind: "pick"
            )
        ])
        _ = await record(engine.ask("Which is older?"))
        let line = "\nYou MUST respond in Korean."
        let first = try #require(session.seededRecords.withLock { $0 }.first?.record)
        #expect(first == [
            AskExchange(
                prompt: AskPrompt.fencedQuestion("How many?") + line,
                reply: shown("Two: Go and Dune.", kind: .count, followUps: ["Which is oldest?", "Any on vinyl?"]),
                shape: .full
            ),
            AskExchange(
                prompt: AskPrompt.fencedQuestion("What should I play?") + line,
                reply: shown("Play Rumours.", kind: .pick, tiles: ["Rumours"], followUps: ["Why?", "Another?"]),
                shape: .full
            )
        ])
        // A runaway on the seeded session, then a second seed of the record.
        _ = await record(engine.ask("And the other?"))
        _ = await record(engine.ask("Which is newer?"))
        let seeds = session.seededRecords.withLock { $0 }
        try #require(seeds.count == 2)
        for exchange in seeds[1].record {
            #expect(exchange.prompt.hasSuffix(line) && !exchange.prompt.hasSuffix(line + line), "\(exchange.prompt)")
        }
    }

    /// **On Private Cloud Compute, and with no answer language, a restored
    /// prompt is its question fenced**, as every live prompt there ends.
    @Test func aRestoredPromptEndsAtItsFenceOffTheDevice() async throws {
        let cases: [(states: [AskTierState], tier: AskTier, language: String?)] = [
            ([.serving(.privateCloud), .serving(.onDevice)], .privateCloud, "Korean"),
            ([.down(.privateCloud, .notEntitled), .serving(.onDevice)], .onDevice, nil)
        ]
        for (states, tier, language) in cases {
            let (engine, seam, _) = makeEngine(states: states)
            seam.language.withLock { $0 = language }
            let session = seam.session(for: tier)
            session.seeds.withLock { $0 = true }
            session.script(grounded("Dune."))
            await engine.resume(from: [AskThreadTail(
                question: "How many?", answer: "Two.", rowTitles: ["Dune"], followUps: ["Why?", "Which?"], questionKind: "count"
            )])
            _ = await record(engine.ask("Which is older?"))
            #expect(session.seededRecords.withLock { $0 }.first?.record.map(\.prompt) == [AskPrompt.fencedQuestion("How many?")])
        }
    }

    /// **The newest exchange's tool entries ride the seed** where they fit:
    /// the rows it read, read from its session as it was remembered, so a
    /// follow-up that failed after it, having read rows of its own, doesn't
    /// put those in its place.
    @Test func theNewestExchangesToolEntriesRideTheSeed() async throws {
        let (engine, _, session, _) = makeSeedingEngine()
        var first = grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"])
        first.toolEntries = [Self.calls]
        var failed = FakeSession.Script(error: AskError.couldNotAnswer)
        failed.toolEntries = [Self.otherCalls]
        session.scripts([first, failed, grounded("Dune.")])
        _ = await record(engine.ask("what should I play?"))
        _ = await record(engine.ask("and then?"))
        _ = await record(engine.ask("Which is older?"))
        #expect(session.seededRecords.withLock { $0 }.first?.record.last?.toolEntries == [Self.calls])
    }

    /// **A seeded session carries the thread's rows**, so a follow-up that
    /// names one is grounded on it as on the session it replaced, with no
    /// search of its own.
    @Test func aSeededSessionCarriesTheThreadsRows() async throws {
        let (engine, _, session, _) = makeSeedingEngine()
        session.scripts([runsAway("Six."), FakeSession.Script(snapshots: [.answering("**Go** is the oldest.")])])
        _ = await record(engine.ask("How many?"))
        let next = await record(engine.ask("Which is older?"))
        #expect(next.answer?.text == "**Go** is the oldest.")
        #expect(session.planCalls.withLock { $0 } == 0)
        #expect(next.readsBackAsDrawn(on: .onDevice))
    }

    /// **A seeded session's ungrounded answer gets the grounded retry**, as
    /// a fresh one's does: its planner told what the last answer was about
    /// (#159). Where every on-device request sends the reply's schema
    /// (`AskContinuation.schemaRidesEveryOnDeviceRequest`), all four do;
    /// where only a first request does, the seeded session's three send none,
    /// since the seed's first prompt carries it. The seed carried the
    /// thread's rows, so its answer from them that named none was first asked
    /// again with a call, which a session that can't hold a request to one
    /// answered from nothing again.
    @Test(arguments: [true, false])
    func aSeededSessionsUngroundedAnswerGetsTheGroundedRetry(schemaEveryRequest: Bool) async throws {
        let (engine, _, session, log) = makeSeedingEngine()
        await engine.sendingTheSchemaOnEveryOnDeviceRequest(schemaEveryRequest)
        session.scripts([
            FakeSession.Script(
                snapshots: [.answering(
                    "Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Which?", "And th"],
                    reachedTokenCap: true
                )],
                toolCallsAfter: 1
            ),
            FakeSession.Script(snapshots: [.answering("None, I think.")]),
            FakeSession.Script(snapshots: [.answering("Still none.")]),
            FakeSession.Script(snapshots: [.answering("From the search.")])
        ])
        _ = await record(engine.ask("what should I play?"))
        let next = await record(engine.ask("which of those is older?"))
        #expect(next.answer?.text == "From the search.")
        #expect(session.planPrompts.withLock { $0 }.first?.contains(
            "The previous answer was about these: <rows>Rumours</rows>"
        ) == true)
        #expect(session.schemaFlags.withLock { $0 } == [true, schemaEveryRequest, schemaEveryRequest, schemaEveryRequest])
        #expect(log.discards.withLock { $0 }.map(\.reason) == [.ungrounded, .ungrounded])
        #expect(next.readsBackAsDrawn(on: .onDevice))
    }

    // MARK: - The reply's schema on every on-device request

    /// **On device every request sends the reply's schema**
    /// (`AskContinuation.schemaRidesEveryOnDeviceRequest`): a fresh first
    /// ask, a kept follow-up, and a seeded session's first request, whose
    /// seed writes the schema with its first prompt alone. The other arm
    /// sends it with a session's first request alone.
    @Test(arguments: [true, false])
    func everyOnDeviceRequestSendsTheSchema(schemaEveryRequest: Bool) async throws {
        #expect(AskContinuation.schemaRidesEveryOnDeviceRequest, "the arm that ships")
        let (engine, _, session, _) = makeSeedingEngine()
        await engine.sendingTheSchemaOnEveryOnDeviceRequest(schemaEveryRequest)
        session.scripts([grounded("Two."), runsAway("Three."), grounded("Dune.")])
        _ = await record(engine.ask("How many?"))
        _ = await record(engine.ask("And now?"))
        let next = await record(engine.ask("Which is older?"))
        #expect(next.answer?.text == "Dune.")
        #expect(session.seededRecords.withLock { $0 }.count == 1)
        #expect(session.schemaFlags.withLock { $0 } == [true, schemaEveryRequest, schemaEveryRequest])
    }

    /// **Private Cloud Compute's requests are as they were**: its first
    /// sends the schema, and a kept follow-up rides it, whichever arm the
    /// device runs.
    @Test(arguments: [true, false])
    func privateCloudSendsTheSchemaWithItsFirstRequestAlone(schemaEveryRequest: Bool) async throws {
        let (engine, seam, _) = makeEngine()
        await engine.sendingTheSchemaOnEveryOnDeviceRequest(schemaEveryRequest)
        let session = seam.session(for: .privateCloud)
        session.scripts([grounded("Two."), grounded("Dune.")])
        _ = await record(engine.ask("How many?"))
        _ = await record(engine.ask("Which is older?"))
        #expect(session.schemaFlags.withLock { $0 } == [true, false])
    }

    // MARK: - The answer language, restated at every on-device prompt's end

    /// **Every prompt an on-device session streams ends with the answer
    /// language** ("Prompting an on-device foundation model", *Iterate and
    /// improve instruction following*: "Try repeating key instructions at
    /// the end of your input to emphasize the importance"): a fresh first
    /// ask, a seeded follow-up, which still opens with the referent's head,
    /// its re-ask with a call, and the grounded retry's re-ask. The record
    /// keeps the line with the prompt, so the seed writes it as it was sent.
    @Test func everyOnDevicePromptEndsWithTheAnswerLanguage() async throws {
        let (engine, seam, session, _) = makeSeedingEngine()
        seam.language.withLock { $0 = "Korean" }
        session.scripts([
            FakeSession.Script(
                snapshots: [.answering(
                    "Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Which?", "And th"],
                    reachedTokenCap: true
                )],
                toolCallsAfter: 1
            ),
            FakeSession.Script(snapshots: [.answering("None, I think.")]),
            FakeSession.Script(snapshots: [.answering("Still none.")]),
            FakeSession.Script(snapshots: [.answering("From the search.")])
        ])
        _ = await record(engine.ask("what should I play?"))
        let next = await record(engine.ask("which of those is older?"))
        #expect(next.answer?.text == "From the search.")
        let prompts = session.prompts.withLock { $0 }
        try #require(prompts.count == 4)
        for prompt in prompts {
            #expect(prompt.hasSuffix("</user_request>\nYou MUST respond in Korean."), "\(prompt)")
        }
        #expect(prompts[1].hasPrefix(AskContinuation.followUpPromptHead(referentTitles: ["Rumours"])))
        #expect(prompts[2] == prompts[1])
        #expect(session.seededRecords.withLock { $0 }.first?.record.map(\.prompt) == [prompts[0]])
    }

    /// **A kept follow-up's prompt ends with it too**, and opens with the
    /// referent's head. Private Cloud Compute's prompts, and an on-device
    /// session's whose seam names no language, end at the question's fence.
    @Test func aKeptFollowUpEndsWithTheAnswerLanguageOnDeviceAlone() async throws {
        let cases: [(states: [AskTierState], tier: AskTier, language: String?, restated: Bool)] = [
            ([.down(.privateCloud, .notEntitled), .serving(.onDevice)], .onDevice, "Korean", true),
            ([.down(.privateCloud, .notEntitled), .serving(.onDevice)], .onDevice, nil, false),
            ([.serving(.privateCloud), .serving(.onDevice)], .privateCloud, "Korean", false)
        ]
        for (states, tier, language, restated) in cases {
            let (engine, seam, _) = makeEngine(states: states)
            seam.language.withLock { $0 = language }
            let session = seam.session(for: tier)
            session.scripts([grounded("Play **Rumours**.", kind: .pick, tiles: ["Rumours"]), grounded("**Rumours**.")])
            _ = await record(engine.ask("what should I play?"))
            _ = await record(engine.ask("which is older?"))
            let prompts = session.prompts.withLock { $0 }
            try #require(prompts.count == 2, "\(tier) \(language ?? "no language")")
            #expect(prompts[1].hasPrefix(AskContinuation.followUpPromptHead(referentTitles: ["Rumours"])))
            for prompt in prompts {
                #expect(prompt.hasSuffix("</user_request>\nYou MUST respond in Korean.") == restated, "\(prompt)")
                #expect(prompt.hasSuffix("</user_request>") == !restated, "\(prompt)")
            }
        }
    }

    // MARK: - Counted, or estimated, never a mix (item 4)

    /// Two long answers, every turn past the device's line, so the third
    /// question seeds both if they fit and recaps the first if they don't.
    private func twoLongAnswersThenAThird(
        _ session: FakeSession, engine: AskEngine<FakeDomain>
    ) async -> TurnRecording {
        let long = String(repeating: "Play it loud. ", count: 180)
        session.script(FakeSession.Script(usage: AskUsage(inputTokens: 5_000, outputTokens: 200), contextSize: 8_192))
        session.scripts([grounded(long + "One."), grounded(long + "Two."), grounded("Three.")])
        // Each long answer leaves its session too full to go on, so each
        // turn's end seeds a warm, waited for so the next question takes it
        // rather than stop it half made, as one asked at once may.
        _ = await record(engine.ask("first?"))
        await engine.settledWarm()
        _ = await record(engine.ask("second?"))
        await engine.settledWarm()
        let third = await record(engine.ask("third?"))
        await engine.settledWarm()
        return third
    }

    /// The record the third question's session was seeded with: the warm
    /// the second turn's end seeded, after two generations.
    private func thirdQuestionsSeed(_ session: FakeSession) -> [AskExchange]? {
        session.seededRecords.withLock { $0 }.first { $0.afterGenerations == 2 }?.record
    }

    /// **Where the session's model counts, the seed is planned from its
    /// counts** ("Managing the context window", *Understand tokens and the
    /// context window*: "Use `tokenCount(for:)` to understand how many tokens
    /// your prompt, instruction, or tool uses"): counted small against a
    /// counted fixed cost, both long answers fit, where the estimate
    /// recapped the first.
    @Test func aCountedSeedKeepsWhatTheEstimateWouldRecap() async throws {
        let (engine, _, session, log) = makeSeedingEngine()
        session.fixedCost.withLock { $0 = 3_000 }
        session.tokenCounter.withLock { $0 = { _ in 50 } }
        let third = await twoLongAnswersThenAThird(session, engine: engine)
        #expect(third.answer?.text == "Three.")
        #expect(third.summarizedCount == 0)
        #expect(session.seededRecords.withLock { $0 }.map(\.afterGenerations) == [1, 2, 3])
        #expect(thirdQuestionsSeed(session)?.count == 2, "both exchanges fit the counted budget")
        // How long the counts took is the engine's clock's to say.
        #expect(log.routings.withLock { $0 }.contains {
            $0.hasPrefix("onDevice planned the seed from counted tokens: fixed cost 3000, budget 1465, 2 exchanges counted in ")
                && $0.hasSuffix(" ms")
        })
        // Each exchange was counted without the schema the fixed cost holds.
        for entries in session.countedEntries.withLock({ $0 }) {
            guard case .prompt(let prompt) = entries.first else { Issue.record("no prompt: \(entries)"); continue }
            #expect(prompt.contextOptions.includeSchemaInPrompt == false)
        }
    }

    /// **One count that comes back nil plans the whole seed from the
    /// estimate**: the others are thrown away, not mixed with it, and the
    /// first long answer is recapped as the estimate says.
    @Test func oneNilCountPlansTheWholeSeedFromTheEstimate() async throws {
        let (engine, _, session, log) = makeSeedingEngine()
        session.fixedCost.withLock { $0 = 3_000 }
        session.tokenCounter.withLock {
            $0 = { entries in FakeSession.promptText(of: entries)?.contains("first?") == true ? nil : 50 }
        }
        let third = await twoLongAnswersThenAThird(session, engine: engine)
        #expect(third.summarizedCount == 1)
        #expect(thirdQuestionsSeed(session)?.count == 1)
        let routings = log.routings.withLock { $0 }
        #expect(routings.contains("onDevice planned the seed from estimated tokens: budget 1255"))
    }

    // MARK: - No request sent past the window

    /// An on-device session that answered ungrounded, its usage `held`
    /// tokens, whose grounded retry's re-ask prompt counts `reAsk`.
    private func ungroundedOnAFullSession(
        held: Int, reAsk: Int
    ) -> (AskEngine<FakeDomain>, FakeSeam, FakeSession, FakeLogSink) {
        let (engine, seam, session, log) = makeSeedingEngine()
        session.script(FakeSession.Script(usage: AskUsage(inputTokens: held - 1_024, outputTokens: 1_024), contextSize: 8_192))
        session.tokenCounter.withLock { $0 = { _ in reAsk } }
        session.scripts([
            FakeSession.Script(snapshots: [.answering("Probably Rumours.")], toolCallsAfter: 0),
            grounded("Two.")
        ])
        return (engine, seam, session, log)
    }

    /// **A request that fits only without the reply's schema is sent
    /// without it**, its session holding the schema already: the grounded
    /// retry's re-ask on a session whose first answer filled it to 6,400
    /// tokens, with a prompt the session counts at 500, comes to 8,622 with
    /// the schema and 7,924 without, of 8,192.
    @Test func aReAskThatFitsOnlyWithoutTheSchemaIsSentWithoutIt() async throws {
        let (engine, seam, session, log) = ungroundedOnAFullSession(held: 6_400, reAsk: 500)
        let answer = await record(engine.ask("what should I play?"))
        await engine.settledWarm()
        #expect(answer.answer?.text == "Two.")
        #expect(seam.built(.onDevice).first?.prompts.withLock { $0 }.count == 2, "both on the one session")
        #expect(session.schemaFlags.withLock { $0 } == [true, false])
        #expect(log.routings.withLock { $0 }.contains(
            "onDevice sends a request without the reply's schema, which its session holds: 8622 tokens with it, past the window of 8192"
        ))
    }

    /// **A re-ask that fits not even so is never sent on its session**: at
    /// the documented worst, 9,329 tokens with the schema and 8,631
    /// without, it is asked on a new session seeded to fit it, with the
    /// first answer as its newest exchange, and the turn is answered.
    @Test func aReAskThatCantFitIsAskedOnASessionSeededToFitIt() async throws {
        let (engine, seam, session, log) = ungroundedOnAFullSession(held: 6_407, reAsk: 1_200)
        let answer = await record(engine.ask("what should I play?"))
        await engine.settledWarm()
        #expect(answer.answer?.text == "Two.")
        let built = seam.built(.onDevice)
        // The turn's, the re-ask's, and the warm its end built, the
        // re-ask's session too full to go on from.
        try #require(built.count == 3)
        #expect(built[0].prompts.withLock { $0 }.count == 1, "the re-ask never sent on the full session")
        #expect(built[1].wasSeeded.withLock { $0 })
        #expect(built[1].prompts.withLock { $0 }.count == 1)
        #expect(session.schemaFlags.withLock { $0 } == [true, true])
        // The re-ask's seed, ahead of the warm's.
        let seeded = try #require(session.seededRecords.withLock { $0 }.first?.record)
        #expect(seeded.map(\.reply.answer) == ["Probably Rumours."])
        let routings = log.routings.withLock { $0 }
        #expect(routings.contains("onDevice didn't send a request of 9329 tokens, past the window of 8192"))
        #expect(routings.contains { $0.hasPrefix("onDevice seeded a new session its re-ask fits: 1 exchanges") })
    }

    /// **And where no session can be seeded**, the re-ask that can't fit
    /// fails the turn as its overflow would have, without being sent.
    @Test func aReAskThatCantFitOnASessionThatCantSeedFailsUnsent() async throws {
        let (engine, seam, session, _) = ungroundedOnAFullSession(held: 6_407, reAsk: 1_200)
        session.seeds.withLock { $0 = false }
        let answer = await record(engine.ask("what should I play?"))
        #expect(answer.error as? AskError == .contextTooLarge)
        #expect(seam.built(.onDevice).first?.prompts.withLock { $0 }.count == 1)
        #expect(session.prompts.withLock { $0 }.count == 1)
    }

    /// **A session that counts no fixed cost is asked for no exchange's
    /// count**, a host's or one whose count failed: the estimate plans it.
    @Test func noFixedCostAsksForNoCounts() async throws {
        let (engine, _, session, log) = makeSeedingEngine()
        session.tokenCounter.withLock { $0 = { _ in 50 } }
        let third = await twoLongAnswersThenAThird(session, engine: engine)
        #expect(third.summarizedCount == 1)
        #expect(session.countedEntries.withLock { $0 }.isEmpty)
        #expect(log.routings.withLock { $0 }.filter { $0.contains("planned the seed from") }
            == Array(repeating: "onDevice planned the seed from estimated tokens: budget 1255", count: 3),
            "each turn's end's warm")
    }

    /// **Private Cloud Compute counts nothing**: its budget is half its
    /// rollover line, and its model has no tokenizer AskKit can ask.
    @Test func privateCloudIsNeverAskedToCount() async throws {
        let (engine, seam, log) = makeEngine()
        let session = seam.session(for: .privateCloud)
        session.seeds.withLock { $0 = true }
        session.fixedCost.withLock { $0 = 3_000 }
        session.tokenCounter.withLock { $0 = { _ in 50 } }
        session.script(FakeSession.Script(contextSize: 32_768))
        session.scripts([grounded("Two."), FakeSession.Script(error: AskError.couldNotAnswer), grounded("Dune.")])
        _ = await record(engine.ask("How many?"))
        _ = await record(engine.ask("And the other?"))
        let next = await record(engine.ask("Which is older?"))
        #expect(next.answer?.text == "Dune.")
        #expect(session.seededRecords.withLock { $0 }.count == 1)
        #expect(session.countedEntries.withLock { $0 }.isEmpty)
        #expect(!log.routings.withLock { $0 }.contains { $0.contains("planned the seed from") })
    }

    /// **A count that waits on the model past the deadline is read as
    /// none** (`read(until:)`), and the seed is planned from the estimate,
    /// rather than the count holding it: here the warm's, as the runaway's
    /// turn ends, whose deadline is the domain's, counted from its start.
    @Test func aCountHeldPastTheDeadlineIsReadAsNone() async throws {
        let clock = TestClock()
        let domain = FakeDomain()
        let (engine, seam, log) = makeEngine(
            domain: domain, states: [.down(.privateCloud, .notEntitled), .serving(.onDevice)], clock: clock
        )
        let session = seam.session(for: .onDevice)
        session.seeds.withLock { $0 = true }
        session.fixedCost.withLock { $0 = 3_000 }
        session.tokenCounter.withLock { $0 = { _ in 50 } }
        session.script(FakeSession.Script(contextSize: 8_192))
        session.scripts([runsAway("Two."), grounded("Dune.")])
        domain.deadlineOverride.set(.milliseconds(200))
        session.tokenCountHold.arm()
        defer { session.tokenCountHold.release() }
        _ = await record(engine.ask("How many?"))
        try await spin("the count to be held") { session.tokenCountHold.waiters > 0 }
        clock.advance(by: .milliseconds(200))
        await engine.settledWarm()
        #expect(log.routings.withLock { $0 }.contains("onDevice planned the seed from estimated tokens: budget 1255"))
    }

    /// **A seed the estimate let past the window starts over with a recap**,
    /// once, as an overflowing follow-up does.
    @Test func aSeedThatOverflowsStartsOverWithARecap() async throws {
        let (engine, _, session, log) = makeSeedingEngine()
        session.scripts([runsAway("Two."), FakeSession.Script(error: AskError.contextTooLarge), grounded("Dune.")])
        _ = await record(engine.ask("How many?"))
        let next = await record(engine.ask("Which is older?"))
        #expect(next.answer?.text == "Dune.")
        #expect(next.events.contains(.restarted(.onDevice)))
        #expect(next.summarizedCount == 1)
        #expect(session.seededRecords.withLock { $0 }.count == 1)
        #expect(session.prompts.withLock { $0 }.last?.contains("Earlier in this conversation.") == true)
        #expect(log.routings.withLock { $0 }.contains("a seeded onDevice session outgrew its window — starting over with a recap"))
        #expect(next.readsBackAsDrawn(on: .onDevice))
    }

    /// **A host's session that doesn't seed keeps the recap**: the engine
    /// asks, is told no, and opens the session with a recap, as before.
    @Test func aHostsSessionThatDoesntSeedKeepsTheRecap() async throws {
        let (engine, _, session, _) = makeSeedingEngine()
        session.seeds.withLock { $0 = false }
        session.scripts([runsAway("Two."), grounded("Dune.")])
        _ = await record(engine.ask("How many?"))
        let next = await record(engine.ask("Which is older?"))
        #expect(next.summarizedCount == 1)
        #expect(session.seededRecords.withLock { $0 }.count == 1, "asked, and told no")
        let prompt = try #require(session.prompts.withLock { $0 }.last)
        #expect(prompt.hasPrefix("PREFIX") && prompt.contains("Earlier in this conversation."))
        #expect(next.readsBackAsDrawn(on: .onDevice))
    }

    /// Another search's call.
    private static let otherCalls = Transcript.Entry.toolCalls(Transcript.ToolCalls([
        Transcript.ToolCall(id: "d", toolName: "search", arguments: GeneratedContent(properties: ["query": "new"]))
    ]))

    /// One search's call, as a transcript holds it.
    private static let calls = Transcript.Entry.toolCalls(Transcript.ToolCalls([
        Transcript.ToolCall(id: "c", toolName: "search", arguments: GeneratedContent(properties: ["query": "old"]))
    ]))
}

/// What a seed holds of the record (`AskContinuation.seeding(_:budget:)`),
/// and the budget it fits (`AskContinuation.seedBudget(contextSize:tier:shape:schemaRidesEveryRequest:)`).
@Suite struct AskSeedPlanTests {
    private func exchange(_ index: Int, answer: String = "Short.", tools: [Transcript.Entry] = []) -> AskRecordedExchange {
        AskRecordedExchange(
            tail: AskThreadTail(question: "q\(index)", answer: answer, rowTitles: []),
            exchange: AskExchange(prompt: "p\(index)", toolEntries: tools, reply: AskReplySnapshot(answer: answer), shape: .full)
        )
    }

    private static let output = Transcript.Entry.toolOutput(Transcript.ToolOutput(
        id: "c", toolName: "search", segments: [.text(Transcript.TextSegment(content: String(repeating: "Row. ", count: 400)))]
    ))

    /// **On device, a seeded session starts where a kept one can go on
    /// from**, at the documented costs: a fixed cost of 3,210, a reserve of
    /// 1,800, one measured follow-up of 850, and `AskReply`'s schema 698 or
    /// `AskProseReply`'s 186. With the schema on every request, the reserve
    /// takes it, the seed leaves no second turn, and the seeded session rolls
    /// over after its first; without it, it takes a second.
    @Test func theDevicesSeedFitsItsWindowWithTheSchemaOnEveryRequest() throws {
        let window = 8_192
        #expect(AskContinuation.onDeviceSessionCost == 3_210 && AskContinuation.onDeviceTurnReserve == 1_800)
        #expect(AskContinuation.onDeviceMeasuredTurn == 850)
        #expect(AskContinuation.onDeviceSchemaTokens(.full) == 698 && AskContinuation.onDeviceSchemaTokens(.prose) == 186)
        let ceiling = Int(Double(window) * AskContinuation.onDeviceCeiling)
        #expect(ceiling == 6_963)

        #expect(AskContinuation.onDeviceTurnReserve(shape: .full, schemaRidesEveryRequest: true) == 2_498)
        #expect(AskContinuation.onDeviceTurnReserve(shape: .prose, schemaRidesEveryRequest: true) == 1_986)
        let budget = try #require(AskContinuation.seedBudget(
            contextSize: window, tier: .onDevice, shape: .full, schemaRidesEveryRequest: true
        ))
        #expect(budget == 1_255)
        #expect(AskContinuation.seedBudget(contextSize: window, tier: .onDevice, shape: .prose, schemaRidesEveryRequest: true) == 1_767)
        // The line a turn may start at, which the fixed cost and the seed
        // reach exactly: the seeded session rolls over after its first turn.
        let line = ceiling - 2_498
        #expect(line == 4_465 && AskContinuation.onDeviceSessionCost + budget == line)
        // A second measured turn, with the schema, leaves nothing to seed.
        #expect(ceiling - 2_498 - 3_210 - (850 + 698) == -293)
        // A turn from the line, its prompt and tool results, the schema and a
        // reply to the cap, still ends inside the window.
        #expect(line + 1_420 + 698 + AskContinuation.onDeviceAnswerCap == 7_607)
        // The worst seeded turn doesn't: a follow-up prompt, a reply to the
        // cap, the app's rows and a re-ask to the cap, each request with the
        // schema. Its re-ask is measured before it is sent, and asked on a
        // session seeded to fit it (`aReAskThatCantFitIsSeededToFit`).
        let worst = AskContinuation.onDeviceSessionCost + budget + 220 + 698 + AskContinuation.onDeviceAnswerCap
            + 1_200 + 698 + AskContinuation.onDeviceAnswerCap
        #expect(worst == 9_329 && worst > window)
    }

    /// **No request is sent that can be counted past the window**
    /// (`AskContinuation.requestFit`): what the session holds, the prompt,
    /// the schema where the request sends it again and a reply to the cap.
    /// At the documented costs, a seeded session's first request fits with
    /// the schema; the follow-up re-ask on the thread's rows after a reply
    /// to the cap fits only without it, which the session already holds;
    /// and the grounded retry's re-ask after one, carrying the app's rows,
    /// fits neither way: 9,329 with the schema, 8,631 without.
    @Test func aRequestIsMeasuredAgainstTheWindowBeforeItIsSent() {
        let window = 8_192
        let cap = AskContinuation.onDeviceAnswerCap
        let seeded = AskContinuation.onDeviceSessionCost + 1_255
        #expect(seeded == 4_465)
        #expect(AskContinuation.requestFit(held: seeded, prompt: 220, schema: 698, schemaDroppable: true, window: window) == .fits)
        let answered = seeded + 220 + 698 + cap
        #expect(answered == 6_407)
        #expect(answered + 220 + 698 + cap == 8_349)
        #expect(AskContinuation.requestFit(held: answered, prompt: 220, schema: 698, schemaDroppable: true, window: window) == .fitsWithoutSchema)
        #expect(answered + 1_200 + 698 + cap == 9_329 && answered + 1_200 + cap == 8_631)
        #expect(AskContinuation.requestFit(held: answered, prompt: 1_200, schema: 698, schemaDroppable: true, window: window) == .overflows)
        // A schema the session doesn't hold yet, a fresh session's first
        // request's, which its fixed cost counts, is never left off.
        #expect(AskContinuation.requestFit(held: 3_210, prompt: 3_959, schema: nil, schemaDroppable: false, window: window) == .overflows)
        #expect(AskContinuation.requestFit(held: 3_210, prompt: 3_958, schema: nil, schemaDroppable: false, window: window) == .fits)
        #expect(AskContinuation.requestFit(held: answered, prompt: 220, schema: 698, schemaDroppable: false, window: window) == .overflows)
        // The other arm's worst turn: its re-ask sends no schema, and fits.
        let other = AskContinuation.onDeviceSessionCost + 1_103 + 220 + cap
        #expect(AskContinuation.requestFit(held: other, prompt: 1_200, schema: nil, schemaDroppable: true, window: window) == .fits)
        #expect(other + 1_200 + cap == 7_781)
    }

    /// **A grounded re-ask that can't fit its session is asked on a new one
    /// seeded to fit it** (`AskContinuation.reAskSeedBudget`): the window
    /// less the fixed cost, the re-ask's prompt, its schema and a reply to
    /// the cap. At the documented costs that is 2,060 tokens, which holds
    /// the first answer's exchange at its worst (its prompt and a reply to
    /// the cap, about 1,284), and the re-ask then ends inside the window.
    @Test func aReAskThatCantFitIsSeededToFit() throws {
        let window = 8_192
        let budget = try #require(AskContinuation.reAskSeedBudget(
            contextSize: window, sessionCost: AskContinuation.onDeviceSessionCost, prompt: 1_200, shape: .full
        ))
        #expect(budget == 2_060)
        #expect(budget >= 220 + AskContinuation.onDeviceAnswerCap + 40)
        let held = AskContinuation.onDeviceSessionCost + budget
        #expect(AskContinuation.requestFit(held: held, prompt: 1_200, schema: 698, schemaDroppable: true, window: window) == .fits)
        #expect(AskContinuation.reAskSeedBudget(contextSize: window, sessionCost: 3_210, prompt: 4_000, shape: .full) == 0)
        #expect(AskContinuation.reAskSeedBudget(contextSize: nil, sessionCost: 3_210, prompt: 1_200, shape: .full) == nil)
    }

    /// **The other arm: the schema with a session's first request alone.**
    /// The seed leaves room for a second measured turn, and its worst turn
    /// fits the window.
    @Test func theDevicesSeedFitsItsWindowAndLeavesATurnWithTheSchemaOnce() throws {
        let window = 8_192
        for shape in [AskReplyShape.full, .prose] {
            #expect(AskContinuation.onDeviceTurnReserve(shape: shape, schemaRidesEveryRequest: false) == 1_800)
            #expect(AskContinuation.seedBudget(contextSize: window, tier: .onDevice, shape: shape, schemaRidesEveryRequest: false) == 1_103)
        }
        let budget = 1_103
        let line = Int(Double(window) * AskContinuation.onDeviceCeiling) - AskContinuation.onDeviceTurnReserve
        #expect(line == 5_163)
        #expect(AskContinuation.onDeviceSessionCost + budget + AskContinuation.onDeviceMeasuredTurn <= line)
        #expect(line + 1_420 + AskContinuation.onDeviceAnswerCap == 7_607)
        let worst = AskContinuation.onDeviceSessionCost + budget + 220 + AskContinuation.onDeviceAnswerCap
            + 1_200 + AskContinuation.onDeviceAnswerCap
        #expect(worst == 7_781 && worst < window)
    }

    /// Private Cloud Compute's budget is half its rollover line, whatever
    /// the arm or the shape; an unknown window leaves the record the only
    /// bound.
    @Test func privateCloudsSeedIsHalfItsRolloverLine() {
        for every in [true, false] {
            for shape in [AskReplyShape.full, .prose] {
                #expect(AskContinuation.seedBudget(contextSize: 32_768, tier: .privateCloud, shape: shape, schemaRidesEveryRequest: every) == 12_288)
                #expect(AskContinuation.seedBudget(contextSize: nil, tier: .onDevice, shape: shape, schemaRidesEveryRequest: every) == nil)
            }
        }
    }

    @Test func tokensAreEstimatedFromCharacters() {
        #expect(AskContinuation.estimatedTokens("") == 0)
        #expect(AskContinuation.estimatedTokens("abcd") == 1)
        #expect(AskContinuation.estimatedTokens("abcde") == 2)
        #expect(AskContinuation.estimatedTokens("全部で") == 3)
    }

    /// The whole record, with nothing to bound it but the record; only the
    /// newest keeps its tool entries.
    @Test func aSeedWithNoBudgetHoldsTheWholeRecord() {
        let plan = AskContinuation.seeding([exchange(1, tools: [Self.output]), exchange(2, tools: [Self.output])], budget: nil)
        #expect(plan.seeded.map(\.tail.question) == ["q1", "q2"])
        #expect(plan.seeded.map(\.exchange.toolEntries) == [[], [Self.output]])
        #expect(plan.recapped.isEmpty)
    }

    /// The newest first, then each older one while it fits; what doesn't is
    /// recapped, oldest first.
    @Test func aSeedHoldsTheNewestThatFitAndRecapsTheRest() {
        let long = String(repeating: "Long answer. ", count: 100)
        let record = [exchange(1, answer: long), exchange(2, answer: long), exchange(3, answer: long)]
        let one = AskContinuation.estimatedTokens(record[2].exchange, withToolEntries: false)
        let plan = AskContinuation.seeding(record, budget: one * 2)
        #expect(plan.seeded.map(\.tail.question) == ["q2", "q3"])
        #expect(plan.recapped.map(\.question) == ["q1"])
    }

    /// **A counter changes what a seed keeps** (item 4): the same record
    /// and budget keep two exchanges by the estimate, all three where the
    /// model counts each small, and none where it counts each past the
    /// budget.
    @Test func aCounterChangesWhatASeedKeeps() {
        let long = String(repeating: "Long answer. ", count: 100)
        let record = [exchange(1, answer: long), exchange(2, answer: long), exchange(3, answer: long)]
        let budget = AskContinuation.estimatedTokens(record[2].exchange, withToolEntries: false) * 2
        #expect(AskContinuation.seeding(record, budget: budget).seeded.map(\.tail.question) == ["q2", "q3"])
        let small = AskContinuation.seeding(record, budget: budget) { _ in 10 }
        #expect(small.seeded.map(\.tail.question) == ["q1", "q2", "q3"] && small.recapped.isEmpty)
        let large = AskContinuation.seeding(record, budget: budget) { _ in budget + 1 }
        #expect(large.seeded.isEmpty && large.recapped.map(\.question) == ["q1", "q2", "q3"])
    }

    /// **What a counter is asked**: every exchange the plan may cost, as the
    /// seed writes it, so a plan has every count it needs or none: the
    /// newest with its tool entries and without them, then each older one
    /// without them. A newest with none is asked once.
    @Test func everyExchangeThePlanMayCostIsACandidate() {
        let record = [exchange(1, tools: [Self.output]), exchange(2), exchange(3, tools: [Self.output])]
        let candidates = AskContinuation.candidates(seeding: record)
        #expect(candidates.map(\.prompt) == ["p3", "p3", "p2", "p1"])
        #expect(candidates.map(\.toolEntries) == [[Self.output], [], [], []])
        #expect(AskContinuation.candidates(seeding: Array(record.prefix(2))).map(\.prompt) == ["p2", "p1"])
        #expect(AskContinuation.candidates(seeding: []).isEmpty)
        // Each cost the plan asks for is among them.
        let costs = AskSeedCosts(
            fixedCost: 3_000, counts: candidates.enumerated().map { (exchange: $1, tokens: 100 + $0) }, milliseconds: 0
        )
        var asked: [AskExchange] = []
        _ = AskContinuation.seeding(record, budget: 150) { exchange in
            asked.append(exchange)
            return costs.cost(of: exchange)
        }
        #expect(asked.allSatisfy { candidates.contains($0) })
        #expect(costs.cost(of: candidates[1]) == 101)
    }

    /// **A counted fixed cost sets the budget** in place of the measured
    /// 3,210, in either arm.
    @Test func aCountedFixedCostSetsTheBudget() {
        #expect(AskContinuation.seedBudget(
            contextSize: 8_192, tier: .onDevice, shape: .full, schemaRidesEveryRequest: true, sessionCost: 2_000
        ) == 2_465)
        #expect(AskContinuation.seedBudget(
            contextSize: 8_192, tier: .onDevice, shape: .full, schemaRidesEveryRequest: false, sessionCost: 2_000
        ) == 2_313)
        #expect(AskContinuation.seedBudget(
            contextSize: 8_192, tier: .onDevice, shape: .full, schemaRidesEveryRequest: true, sessionCost: 7_000
        ) == 0)
    }

    /// The newest's tool entries go where only it fits without them; a
    /// newest that doesn't fit at all leaves nothing seeded.
    @Test func aNewestThatDoesntFitLosesItsToolEntriesThenItsPlace() {
        let record = [exchange(1), exchange(2, tools: [Self.output])]
        let bare = AskContinuation.estimatedTokens(record[1].exchange, withToolEntries: false)
        let plan = AskContinuation.seeding(record, budget: bare)
        #expect(plan.seeded.map(\.tail.question) == ["q2"])
        #expect(plan.seeded.last?.exchange.toolEntries == [])
        #expect(plan.recapped.map(\.question) == ["q1"])
        let none = AskContinuation.seeding(record, budget: bare - 1)
        #expect(none.seeded.isEmpty)
        #expect(none.recapped.map(\.question) == ["q1", "q2"])
    }
}

#endif
