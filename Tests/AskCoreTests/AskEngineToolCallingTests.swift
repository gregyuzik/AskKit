#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import FoundationModels
import Synchronization
import Testing
@testable import AskCore

/// **Retrieval before the answer, on device** (plan.md §2A, step 4): under
/// `.retrieval` and `.toolCall`, a request on a session that has read nothing
/// has to call a tool before it answers, and every on-device request there
/// may make at most `AskContinuation.onDeviceToolCallsPerRequest` calls. A
/// follow-up on a session that holds the thread's rows is held to no call,
/// its model deciding whether to call (`AskContinuation.threadFollowUpTools`),
/// and is asked again with a call when it calls nothing and its prose names
/// none of them. A
/// session that follows it (`AppleAskSession` built from
/// `AskToolCallingProfile`) answers grounded, so no first answer is thrown
/// away and no planner runs; one that doesn't, a host's own, and Private
/// Cloud Compute's run as before, the grounded retry included.
///
/// The fake's profile is this suite's model of the SDK's, built on the same
/// `AskToolCalling.mode`: what these prove is the tool calling the engine
/// asks for and what it does with the answer. `AppleAskSessionTests` proves
/// a real session gives that tool calling to its model, step by step.
extension AskEngineTests {
    /// An on-device engine whose session follows the tool calling a request
    /// asks, as one `AppleModelSeam` builds does, and seeds, as it does too.
    private func makeFollowingEngine(
        domain: FakeDomain = FakeDomain()
    ) -> (AskEngine<FakeDomain>, FakeSeam, FakeSession, FakeLogSink) {
        let (engine, seam, log) = makeEngine(
            domain: domain, states: [.down(.privateCloud, .notEntitled), .serving(.onDevice)]
        )
        let session = seam.session(for: .onDevice)
        session.followsToolCalling.withLock { $0 = true }
        session.seeds.withLock { $0 = true }
        return (engine, seam, session, log)
    }

    /// A reply whose model wants `calls` tool calls before it answers: none
    /// is a model that would answer from nothing.
    private func wanting(
        _ calls: Int, _ text: String, kind: AskQuestionKind? = nil, tiles: [String]? = nil
    ) -> FakeSession.Script {
        FakeSession.Script(snapshots: [.answering(text, kind: kind, tiles: tiles)], toolCallsAfter: calls)
    }

    /// The tool calling a request asked.
    private func asked(requiring: Bool, limit: Int? = AskContinuation.onDeviceToolCallsPerRequest) -> AskToolCalling {
        AskToolCalling(requiresToolCall: requiring, maximumToolCalls: limit)
    }

    /// The limit's routing line, for `calls` calls.
    private func limitLine(_ calls: Int) -> String {
        "onDevice made \(calls) tool calls, its limit for one request \(AskContinuation.onDeviceToolCallsPerRequest) — answering without its tools"
    }

    /// The routing line of a follow-up on the thread's rows, as it is asked.
    private func onThreadRowsLine(_ tools: AskContinuation.ThreadFollowUpTools = .allowed) -> String {
        "onDevice asks a follow-up on the thread's rows, its tools \(tools)"
    }
    /// The routing line of one asked again because it called nothing and
    /// named none of them.
    private var askedAgainLine: String {
        "onDevice's follow-up on the thread's rows called nothing and named none of them — asking again with a call"
    }

    // MARK: - The first request

    /// **A fresh session's first request calls a tool before it answers**:
    /// a model that would answer from nothing is held to a call, then
    /// allowed to answer, and the answer it writes is the turn's, grounded by
    /// the call. Nothing is thrown away: no `.restarted`, no discard, no
    /// planner, one generation.
    @Test func aFreshSessionsFirstRequestCallsAToolBeforeItAnswers() async throws {
        let (engine, _, session, log) = makeFollowingEngine()
        session.scripts([wanting(0, "Play **Rumours**.", kind: .pick, tiles: ["Rumours"])])
        let recording = await record(engine.ask("what should I play?"))
        let answer = try #require(recording.answer)
        #expect(answer.text == "Play **Rumours**.")
        #expect(answer.grounding == .toolCall)
        #expect(session.toolCallingAsked.withLock { $0 } == [asked(requiring: true)])
        #expect(session.toolCallingModes.withLock { $0 } == [[.required, .allowed]])
        #expect(recording.restarts.isEmpty)
        #expect(session.planCalls.withLock { $0 } == 0)
        #expect(session.prompts.withLock { $0 }.count == 1)
        #expect(log.discards.withLock { $0 }.isEmpty)
        #expect(recording.readsBackAsDrawn(on: .onDevice))
    }

    /// **Under `.toolCall` too**: its first answer is grounded by the call it
    /// was held to, where an answer from nothing would fail the turn.
    @Test func underToolCallTheFirstRequestCallsAToolToo() async throws {
        var domain = FakeDomain()
        domain.grounding = .toolCall
        let (engine, _, session, _) = makeFollowingEngine(domain: domain)
        session.scripts([wanting(0, "Two.")])
        let recording = await record(engine.ask("how many?"))
        #expect(recording.answer?.text == "Two.")
        #expect(recording.askError == nil)
        #expect(session.toolCallingAsked.withLock { $0 } == [asked(requiring: true)])
        #expect(recording.readsBackAsDrawn(on: .onDevice))
    }

    // MARK: - The limit

    /// **The limit turns a request's tools off at its third call, and the
    /// next request starts over**: a model that would search 22 times is
    /// stopped at 3 on its first ask, and at 3 again on a follow-up on the
    /// thread's rows, which it is free to search on; each time the routing
    /// log says so.
    @Test func theLimitStopsEachRequestAtThreeCalls() async throws {
        let (engine, _, session, log) = makeFollowingEngine()
        session.scripts([
            wanting(22, "Play **Rumours**.", kind: .pick, tiles: ["Rumours"]),
            wanting(22, "**Go** is your book.")
        ])
        let first = await record(engine.ask("what should I play?"))
        let next = await record(engine.ask("and my books?"))
        #expect(first.answer?.text == "Play **Rumours**.")
        #expect(next.answer?.text == "**Go** is your book.")
        #expect(session.toolCallingAsked.withLock { $0 } == [asked(requiring: true), asked(requiring: false)])
        #expect(session.toolCallingModes.withLock { $0 } == [
            [.required, .allowed, .allowed, .disallowed],
            [nil, nil, nil, .disallowed]
        ])
        #expect(log.routings.withLock { $0 }.filter { $0 == limitLine(3) }.count == 2)
        for recording in [first, next] { #expect(recording.readsBackAsDrawn(on: .onDevice)) }
    }

    /// **Under the limit, nothing is said**: a request that makes one call
    /// and answers logs no limit.
    @Test func aRequestUnderTheLimitLogsNoLimit() async throws {
        let (engine, _, session, log) = makeFollowingEngine()
        session.scripts([wanting(1, "Two.")])
        _ = await record(engine.ask("how many?"))
        #expect(session.toolCallingModes.withLock { $0 } == [[.required, .allowed]])
        #expect(!log.routings.withLock { $0 }.contains { $0.contains("its limit for one request") })
    }

    // MARK: - Follow-ups on a session that holds the thread's rows

    /// **By default, a kept follow-up's model decides whether to call**
    /// (`AskContinuation.threadFollowUpTools`, `.allowed`): held to no call,
    /// within the request's limit. One about the rows the thread read calls
    /// nothing and is kept as grounded by the thread, in one generation; one
    /// that changes the subject searches, and is grounded by its call, with
    /// no re-ask. The routing log says each was asked so, and what it did.
    @Test func byDefaultAKeptFollowUpsModelDecidesWhetherToCall() async throws {
        var domain = FakeDomain()
        domain.toolNames = ["search_my_things"]
        let (engine, _, session, log) = makeFollowingEngine(domain: domain)
        session.scripts([
            wanting(1, "Play **Rumours**.", kind: .pick, tiles: ["Rumours"]),
            wanting(0, "**Rumours** is older."),
            wanting(1, "**Go** is your book.")
        ])
        let first = await record(engine.ask("what should I play?"))
        let older = await record(engine.ask("which of those is oldest?"))
        let books = await record(engine.ask("and my books?"))
        #expect(older.answer?.text == "**Rumours** is older.")
        #expect(older.answer?.grounding == .followUp)
        #expect(books.answer?.text == "**Go** is your book.")
        #expect(books.answer?.grounding == .toolCall)
        #expect(session.toolCallingAsked.withLock { $0 } == [
            asked(requiring: true), asked(requiring: false), asked(requiring: false)
        ])
        #expect(session.toolCallingModes.withLock { $0 } == [[.required, .allowed], [nil], [nil, nil]])
        #expect(session.prompts.withLock { $0 }.count == 3)
        #expect(older.restarts.isEmpty && books.restarts.isEmpty)
        let routings = log.routings.withLock { $0 }
        #expect(routings.filter { $0 == onThreadRowsLine() }.count == 2)
        #expect(routings.contains("onDevice follow-up on the thread's rows, its tools allowed: tool calls=0 cache=unreported"))
        #expect(routings.contains("onDevice follow-up on the thread's rows, its tools allowed: tool calls=1 cache=unreported"))
        #expect(!routings.contains { $0.contains("as text") })
        for recording in [first, older, books] { #expect(recording.readsBackAsDrawn(on: .onDevice)) }
    }

    /// **A follow-up on the thread's rows logs its request's cache hit rate**,
    /// the cached input over the whole, and **a call to one of the session's
    /// own tools that it wrote into its prose as text**, which it cuts
    /// nothing of. A tool's name with no `{` or `(` after it is no call.
    @Test func aFollowUpOnTheThreadsRowsLogsItsCacheAndACallWrittenAsText() async throws {
        var domain = FakeDomain()
        domain.toolNames = ["search_my_things", "count_things"]
        let (engine, _, session, log) = makeFollowingEngine(domain: domain)
        // The session reports the newest response's usage from its standing
        // script, set before each follow-up.
        func reporting(input: Int, cached: Int) {
            session.script(FakeSession.Script(usage: AskUsage(inputTokens: input, cachedTokens: cached, outputTokens: 40)))
        }
        session.scripts([
            wanting(1, "Play **Rumours**.", kind: .pick, tiles: ["Rumours"]),
            wanting(0, #"**Rumours** is older. search_my_things {"query":"older"}"#),
            wanting(0, "**Rumours** came up in count_things, not search_my_things.")
        ])
        _ = await record(engine.ask("what should I play?"))
        reporting(input: 2_000, cached: 1_800)
        let next = await record(engine.ask("which of those is oldest?"))
        #expect(next.answer?.text.hasPrefix("**Rumours** is older.") == true)
        var routings = log.routings.withLock { $0 }
        #expect(routings.contains("onDevice follow-up on the thread's rows, its tools allowed: tool calls=0 cache=1800 of 2000 (90%)"))
        #expect(routings.contains("onDevice follow-up on the thread's rows wrote a call to search_my_things as text"))
        reporting(input: 2_400, cached: 0)
        _ = await record(engine.ask("and the newest?"))
        routings = log.routings.withLock { $0 }
        #expect(routings.contains("onDevice follow-up on the thread's rows, its tools allowed: tool calls=0 cache=0 of 2400 (0%)"))
        #expect(routings.filter { $0.contains("as text") }.count == 1)
    }

    /// **With the switch at `.disallowed`, a kept follow-up answers from the
    /// thread's rows, its tools off**: a model that would search five times
    /// makes no call, its answer names a row the thread read, and it is kept
    /// as grounded by the thread, in one generation.
    @Test func disallowedAKeptFollowUpAnswersFromTheThreadsRowsItsToolsOff() async throws {
        let (engine, _, session, log) = makeFollowingEngine()
        await engine.answeringThreadFollowUps(with: .disallowed)
        session.scripts([
            wanting(1, "Play **Rumours**.", kind: .pick, tiles: ["Rumours"]),
            wanting(5, "**Rumours** is older.")
        ])
        let first = await record(engine.ask("what should I play?"))
        let next = await record(engine.ask("which of those is oldest?"))
        #expect(next.answer?.text == "**Rumours** is older.")
        #expect(next.answer?.grounding == .followUp)
        #expect(session.toolCallingAsked.withLock { $0 } == [asked(requiring: true), asked(requiring: false, limit: 0)])
        #expect(session.toolCallingModes.withLock { $0 } == [[.required, .allowed], [.disallowed]])
        #expect(session.prompts.withLock { $0 }.count == 2)
        #expect(next.restarts.isEmpty)
        #expect(log.routings.withLock { $0 }.filter { $0 == onThreadRowsLine(.disallowed) }.count == 1)
        #expect(!log.routings.withLock { $0 }.contains { $0.contains("its limit for one request") })
        for recording in [first, next] { #expect(recording.readsBackAsDrawn(on: .onDevice)) }
    }

    /// **A kept follow-up that names none of the thread's rows is asked
    /// again, once, with a call**: "and my books?" after a question about
    /// records reads something new. The answer from the thread is thrown away
    /// unseen, the same session is asked again held to a call, and that
    /// answer is the turn's, grounded by the call; no planner runs.
    @Test func aKeptFollowUpThatNamesNoRowIsAskedAgainWithACall() async throws {
        let (engine, _, session, log) = makeFollowingEngine()
        session.scripts([
            wanting(1, "Play **Rumours**.", kind: .pick, tiles: ["Rumours"]),
            wanting(0, "You have no books."),
            wanting(0, "**Go** is your book.")
        ])
        _ = await record(engine.ask("what should I play?"))
        let next = await record(engine.ask("and my books?"))
        let answer = try #require(next.answer)
        #expect(answer.text == "**Go** is your book.")
        #expect(answer.grounding == .toolCall)
        #expect(!next.partials.contains("You have no books."), "the thrown-away answer never drew")
        #expect(next.restarts == [.onDevice])
        #expect(session.toolCallingAsked.withLock { $0 } == [
            asked(requiring: true), asked(requiring: false), asked(requiring: true)
        ])
        #expect(session.toolCallingModes.withLock { $0 }.last == [.required, .allowed])
        #expect(session.prompts.withLock { $0 }.suffix(2).allSatisfy { $0 == session.prompts.withLock { $0 }.last })
        #expect(session.planCalls.withLock { $0 } == 0)
        #expect(log.discards.withLock { $0 }.map(\.reason) == [.ungrounded])
        #expect(log.routings.withLock { $0 }.contains(askedAgainLine))
        #expect(next.readsBackAsDrawn(on: .onDevice))
    }

    /// **Under `.toolCall` too**: the re-ask is a call, which the policy
    /// keeps, where the answer from the thread alone would fail the turn.
    @Test func underToolCallAKeptFollowUpThatNamesNoRowIsAskedAgain() async throws {
        var domain = FakeDomain()
        domain.grounding = .toolCall
        let (engine, _, session, _) = makeFollowingEngine(domain: domain)
        session.scripts([
            wanting(1, "Play **Rumours**.", kind: .pick, tiles: ["Rumours"]),
            wanting(0, "You have no books."),
            wanting(0, "**Go** is your book.")
        ])
        _ = await record(engine.ask("what should I play?"))
        let next = await record(engine.ask("and my books?"))
        #expect(next.askError == nil)
        #expect(next.answer?.text == "**Go** is your book.")
        #expect(session.toolCallingAsked.withLock { $0 }.last == asked(requiring: true))
    }

    /// **A session that doesn't hold a request to a call is asked again once,
    /// then fails as a kept follow-up always has**: its model answers the
    /// re-ask as it chooses, and one that names nothing again is the turn's
    /// ungrounded failure, with coaching.
    @Test func aSessionThatDoesntFollowItIsAskedAgainOnceThenFails() async throws {
        let (engine, _, session, log) = makeFollowingEngine()
        session.scripts([
            wanting(1, "Play **Rumours**.", kind: .pick, tiles: ["Rumours"]),
            wanting(0, "You have no books."),
            wanting(0, "Still no books.")
        ])
        _ = await record(engine.ask("what should I play?"))
        session.followsToolCalling.withLock { $0 = false }
        let next = await record(engine.ask("and my books?"))
        #expect(next.askError == .ungrounded)
        #expect(session.toolCallingAsked.withLock { $0 } == [
            asked(requiring: true), asked(requiring: false), asked(requiring: true)
        ])
        #expect(log.discards.withLock { $0 }.map(\.reason) == [.ungrounded, .ungrounded])
        #expect(session.planCalls.withLock { $0 } == 0)
    }

    /// **A conversation the app retrieved for keeps its tools**: its rows
    /// came as prompt text from the grounded retry, so its follow-ups are
    /// grounded by that and are asked only the limit, as before.
    @Test func aConversationTheAppRetrievedForKeepsItsTools() async throws {
        let (engine, _, session, log) = makeFollowingEngine()
        session.followsToolCalling.withLock { $0 = false }
        session.scripts([
            wanting(0, "From nothing."),
            wanting(0, "Play **Rumours**.", kind: .pick, tiles: ["Rumours"]),
            wanting(0, "**Rumours** is older.")
        ])
        _ = await record(engine.ask("what should I play?"))
        let next = await record(engine.ask("which is older?"))
        #expect(next.answer?.grounding == .appRetrieved)
        #expect(session.toolCallingAsked.withLock { $0 }.last == asked(requiring: false))
        #expect(!log.routings.withLock { $0 }.contains { $0.contains("follow-up on the thread's rows") })
    }

    // MARK: - Seeded sessions

    /// **A seed that carries the thread's rows answers from them**: the rows
    /// the thread read ground a follow-up that names one, as on a kept
    /// conversation, so the seeded session's first request is held to no
    /// call, and one that makes none is kept as grounded by the thread. Here
    /// the first answer reached the token cap, so the next question is
    /// seeded with the record.
    @Test func aSeedThatCarriesTheThreadsRowsAnswersFromThem() async throws {
        let (engine, _, session, _) = makeFollowingEngine()
        session.scripts([
            FakeSession.Script(
                snapshots: [.answering(
                    "Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Which?", "And th"],
                    reachedTokenCap: true
                )],
                toolCallsAfter: 1
            ),
            wanting(0, "**Rumours** is older.")
        ])
        let first = await record(engine.ask("what should I play?"))
        let next = await record(engine.ask("which is older?"))
        #expect(session.seededRecords.withLock { $0 }.count == 1)
        #expect(session.toolCallingAsked.withLock { $0 } == [asked(requiring: true), asked(requiring: false)])
        #expect(session.toolCallingModes.withLock { $0 }.last == [nil])
        #expect(next.answer?.text == "**Rumours** is older.")
        #expect(next.answer?.grounding == .followUp)
        for recording in [first, next] { #expect(recording.readsBackAsDrawn(on: .onDevice)) }
    }

    /// **A seed's answer from the thread that names none of its rows is
    /// asked again with a call, not planned for**: the re-ask runs on the
    /// seeded session, held to a call, and no planner runs and no row goes
    /// into a prompt as text.
    @Test func aSeedsAnswerThatNamesNoRowIsAskedAgainWithACall() async throws {
        let (engine, _, session, log) = makeFollowingEngine()
        session.scripts([
            FakeSession.Script(
                snapshots: [.answering(
                    "Play **Rumours**.", kind: .pick, tiles: ["Rumours"], followUps: ["Which?", "And th"],
                    reachedTokenCap: true
                )],
                toolCallsAfter: 1
            ),
            wanting(0, "None of your books."),
            wanting(0, "**Go** is your book.")
        ])
        _ = await record(engine.ask("what should I play?"))
        let next = await record(engine.ask("and my books?"))
        #expect(session.seededRecords.withLock { $0 }.count == 1)
        #expect(next.answer?.text == "**Go** is your book.")
        #expect(next.answer?.grounding == .toolCall)
        #expect(session.toolCallingAsked.withLock { $0 } == [
            asked(requiring: true), asked(requiring: false), asked(requiring: true)
        ])
        #expect(session.planCalls.withLock { $0 } == 0)
        #expect(next.restarts == [.onDevice])
        #expect(log.discards.withLock { $0 }.map(\.reason) == [.ungrounded])
        #expect(log.routings.withLock { $0 }.contains(askedAgainLine))
        #expect(next.readsBackAsDrawn(on: .onDevice))
    }

    /// **A seed with no rows, after a relaunch, asks a call**: a thread read
    /// back from disk carries its words and no rows, so the record grounds
    /// nothing, and the seeded session's first request is held to a call
    /// before it answers, as a fresh session's is.
    @Test func aSeedWithNoRowsAfterARelaunchAsksACall() async throws {
        let (engine, _, session, log) = makeFollowingEngine()
        await engine.resume(from: [AskThreadTail(question: "What should I play?", answer: "Play **Rumours**.", rowTitles: ["Rumours"])])
        session.scripts([wanting(0, "**Rumours** is older.")])
        let next = await record(engine.ask("which is older?"))
        #expect(session.seededRecords.withLock { $0 }.count == 1)
        #expect(session.toolCallingAsked.withLock { $0 } == [asked(requiring: true)])
        #expect(session.toolCallingModes.withLock { $0 } == [[.required, .allowed]])
        #expect(next.answer?.text == "**Rumours** is older.")
        #expect(next.answer?.grounding == .toolCall)
        #expect(next.restarts.isEmpty && session.planCalls.withLock { $0 } == 0)
        #expect(log.discards.withLock { $0 }.isEmpty)
        #expect(next.readsBackAsDrawn(on: .onDevice))
    }

    // MARK: - Where it doesn't apply

    /// **A session that doesn't follow the tool calling gets the grounded
    /// retry, as before**: a host's own, or one built without the profile
    /// (no tool, or a model that calls none). Its first request is asked a
    /// call it doesn't make, its answer from nothing is thrown away, the
    /// planner plans, and the re-ask, which carries the app's rows, is asked
    /// no call.
    @Test func aSessionThatDoesntFollowItGetsTheGroundedRetry() async throws {
        let (engine, _, session, log) = makeFollowingEngine()
        session.followsToolCalling.withLock { $0 = false }
        session.scripts([wanting(0, "From nothing."), wanting(0, "Play **Rumours**.", kind: .pick, tiles: ["Rumours"])])
        let recording = await record(engine.ask("what should I play?"))
        #expect(recording.answer?.text == "Play **Rumours**.")
        #expect(recording.answer?.grounding == .appRetrieved)
        #expect(recording.restarts == [.onDevice])
        #expect(session.planCalls.withLock { $0 } == 1)
        #expect(log.discards.withLock { $0 }.map(\.reason) == [.ungrounded])
        #expect(session.toolCallingAsked.withLock { $0 } == [asked(requiring: true), asked(requiring: false)])
        #expect(session.toolCallingModes.withLock { $0 }.isEmpty)
        #expect(recording.readsBackAsDrawn(on: .onDevice))
    }

    /// **A host's session written before requests streams as it did**:
    /// `AskSession.stream(_:)`'s default passes the words on and asks the
    /// model nothing of its tools, so the fake hears no request at all, and
    /// the grounded retry runs.
    @Test func aHostsSessionWrittenBeforeRequestsStreamsAsBefore() async throws {
        let (engine, seam, session, _) = makeFollowingEngine()
        seam.buildsShapelessSessions.withLock { $0 = true }
        session.scripts([wanting(0, "From nothing."), wanting(0, "Play **Rumours**.")])
        let recording = await record(engine.ask("what should I play?"))
        #expect(recording.answer?.text == "Play **Rumours**.")
        #expect(session.toolCallingAsked.withLock { $0 }.isEmpty)
        #expect(session.planCalls.withLock { $0 } == 1)
        #expect(recording.readsBackAsDrawn(on: .onDevice))
    }

    /// **Private Cloud Compute is asked nothing of its tools**, and neither
    /// is a domain whose answers needn't rest on retrieval: their requests
    /// run as before, and Private Cloud Compute's answer from nothing still
    /// gets the grounded retry.
    @Test func privateCloudAndNotRequiredAreAskedNothing() async throws {
        let (engine, seam, _) = makeEngine()
        let cloud = seam.session(for: .privateCloud)
        cloud.followsToolCalling.withLock { $0 = true }
        cloud.scripts([wanting(0, "From nothing."), wanting(0, "Play **Rumours**.")])
        let recording = await record(engine.ask("what should I play?"))
        #expect(recording.answer?.text == "Play **Rumours**.")
        #expect(cloud.toolCallingAsked.withLock { $0 } == [AskToolCalling(), AskToolCalling()])
        #expect(cloud.planCalls.withLock { $0 } == 1)
        #expect(recording.readsBackAsDrawn(on: .privateCloud))

        var domain = FakeDomain()
        domain.grounding = .notRequired
        let (open, _, device, _) = makeFollowingEngine(domain: domain)
        device.scripts([wanting(0, "Hello.")])
        let greeting = await record(open.ask("hi"))
        #expect(greeting.answer?.text == "Hello.")
        #expect(device.toolCallingAsked.withLock { $0 } == [AskToolCalling()])
        #expect(device.toolCallingModes.withLock { $0 } == [[nil]])
        #expect(greeting.readsBackAsDrawn(on: .onDevice))
    }
}

#endif
