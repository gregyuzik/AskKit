#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import FoundationModels
import Synchronization
import Testing
@testable import AskCore

/// **Retrieval before the answer** (plan.md §2A, step 4): under `.retrieval`
/// and `.toolCall`, a request on a session that has read nothing has to call
/// a tool before it answers, on either tier, and every on-device request
/// there may make at most `AskContinuation.onDeviceToolCallsPerRequest`
/// calls. A follow-up on a session that holds the thread's rows is held to no
/// call, its model deciding whether to call, in Apple's default mode
/// (`.allowed`), and is asked again with a call when it calls nothing and its
/// prose names none of them. A session that follows it (`AppleAskSession`
/// built from `AskToolCallingProfile`) answers grounded, so no first answer
/// is thrown away and no planner runs; one that doesn't, a host's own, runs
/// as before, the grounded retry included.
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

    /// **A draft's warm doesn't loosen the first request**: the screen
    /// warms a thread that has said nothing as its draft begins
    /// (`prewarm()`), and the question takes that warm, unseeded, so its
    /// first request is still held to a call, as one on a session built at
    /// the question is. After New Chat too, whose draft warms again.
    @Test func aDraftsWarmLeavesTheFirstRequestHeldToACall() async throws {
        let (engine, _, session, _) = makeFollowingEngine()
        session.scripts([wanting(0, "Play **Rumours**.", kind: .pick, tiles: ["Rumours"]), wanting(0, "Play **Go**.")])
        await engine.prewarm()
        #expect(await engine.hasWarm)
        let first = await record(engine.ask("what should I play?"))
        await engine.reset()
        await engine.prewarm()
        #expect(await engine.hasWarm)
        let again = await record(engine.ask("what should I play?"))
        #expect(first.answer?.grounding == .toolCall)
        #expect(again.answer?.grounding == .toolCall)
        #expect(session.toolCallingAsked.withLock { $0 } == [asked(requiring: true), asked(requiring: true)])
        #expect(session.toolCallingModes.withLock { $0 } == [[.required, .allowed], [.required, .allowed]])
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

    /// **A domain that answers after the first calls gets one step of them**,
    /// on device alone: a model that would search on is stopped after its
    /// first step, on a follow-up too, and Private Cloud Compute's is not. The
    /// request names the tools that propose a change, in a conversation, the
    /// one place a session has them.
    @Test func aDomainThatAnswersAfterTheFirstCallsGetsOneStep() async throws {
        var domain = FakeDomain()
        domain.answersAfterFirstCalls = true
        let (engine, _, session, log) = makeFollowingEngine(domain: domain)
        session.scripts([
            wanting(22, "Play **Rumours**.", kind: .pick, tiles: ["Rumours"]),
            wanting(22, "**Go** is your book.")
        ])
        let first = await record(engine.ask("what should I play?"))
        let next = await record(engine.ask("and my books?"))
        #expect(first.answer?.grounding == .toolCall)
        #expect(next.answer?.text == "**Go** is your book.")
        #expect(session.toolCallingModes.withLock { $0 } == [[.required, .disallowed], [nil, .disallowed]])
        #expect(!log.routings.withLock { $0 }.contains { $0.contains("its limit for one request") })

        let (cloudEngine, seam, _) = makeEngine(domain: domain)
        let cloud = seam.session(for: .privateCloud)
        cloud.followsToolCalling.withLock { $0 = true }
        cloud.scripts([wanting(2, "Play **Rumours**.")])
        _ = await record(cloudEngine.ask("what should I play?"))
        #expect(cloud.toolCallingModes.withLock { $0 } == [[.required, .allowed, .allowed]])
        #expect(cloud.toolCallingAsked.withLock { $0 }.first?.toolsAfterFirstCalls == nil)

        domain.proposingNames = ["add_record"]
        for isStandalone in [false, true] {
            let (engine, _, session, _) = makeFollowingEngine(domain: domain)
            session.scripts([wanting(1, "Play **Rumours**.")])
            _ = await record(engine.ask("what should I play?", mode: isStandalone ? .standalone : .conversation))
            #expect(session.toolCallingAsked.withLock { $0 }.first?.toolsAfterFirstCalls == (isStandalone ? [] : ["add_record"]))
        }
    }

    // MARK: - Whose proposing tools

    /// An on-device engine whose domain answers after its first calls and
    /// has a tool that proposes a change, in a conversation alone.
    private func makeProposingEngine() -> (AskEngine<FakeDomain>, FakeDomain, FakeSession) {
        var domain = FakeDomain()
        domain.answersAfterFirstCalls = true
        domain.proposingNames = ["add_record"]
        let (engine, _, session, _) = makeFollowingEngine(domain: domain)
        return (engine, domain, session)
    }

    /// A generation whose one call reads for a change.
    private func readingForChange(_ text: String) -> FakeSession.Script {
        var script = wanting(1, text)
        script.readsForChange = true
        return script
    }

    /// **A Siri question leaves the chat its cards**: a session goes on to
    /// the proposing tools it was built with, whatever session the engine
    /// built since. The standalone one has none, so its read for a change
    /// ends its reading; the chat's next question, on the session it kept or
    /// on the one warmed for it, has to propose.
    @Test(arguments: [false, true]) func aStandaloneTurnLeavesTheChatsSessionItsProposingTools(isWarm: Bool) async throws {
        let (engine, _, session) = makeProposingEngine()
        if isWarm {
            await engine.prewarm()
            #expect(await engine.hasWarm)
        } else {
            session.script(wanting(1, "Play **Rumours**."))
            _ = await record(engine.ask("what should I play?"))
        }
        session.scripts([readingForChange("**Rumours** isn't lent."), readingForChange("**Rumours** can be lent.")])
        _ = try await engine.answerOnce("lend Rumours to Sam")
        _ = await record(engine.ask("lend it to Sam"))
        #expect(session.toolCallingAsked.withLock { $0 }.suffix(2).map(\.toolsAfterFirstCalls) == [[], ["add_record"]])
        #expect(session.toolCallingModes.withLock { $0 }.suffix(2) == [
            [.required, .disallowed], [isWarm ? .required : nil, .required, .disallowed]
        ])
    }

    /// **Side by side too**: a turn whose session is built, and that waits on
    /// the domain's overview while another builds one, asks for its own
    /// session's tools, not the newest's.
    @Test(arguments: [AskTurnMode.standalone, .conversation])
    func aTurnBesideAnotherAsksForItsOwnProposingTools(waiting mode: AskTurnMode) async throws {
        let (engine, domain, session) = makeProposingEngine()
        session.script(readingForChange("**Rumours** can be lent."))
        domain.overviewHold.arm(once: true)
        let waiting = Task { await record(engine.ask("lend Rumours to Sam", mode: mode)) }
        await domain.overviewHold.isReached()
        let beside = await record(engine.ask("lend Go to Sam", mode: mode == .standalone ? .conversation : .standalone))
        domain.overviewHold.release()
        #expect(await valueOf(waiting).answer != nil && beside.answer != nil)
        let ofTheChat: Set<String> = ["add_record"]
        #expect(session.toolCallingAsked.withLock { $0 }.map(\.toolsAfterFirstCalls)
            == (mode == .standalone ? [ofTheChat, []] : [[], ofTheChat]))
    }

    // MARK: - Follow-ups on a session that holds the thread's rows

    /// **A kept follow-up's model decides whether to call**, in Apple's
    /// default mode, within the request's limit. One about the rows the
    /// thread read calls nothing and is kept as grounded by the thread, in
    /// one generation; one that changes the subject searches, and is
    /// grounded by its call, with no re-ask.
    @Test func aKeptFollowUpsModelDecidesWhetherToCall() async throws {
        let (engine, _, session, _) = makeFollowingEngine()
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
        for recording in [first, older, books] { #expect(recording.readsBackAsDrawn(on: .onDevice)) }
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
        await engine.settledWarm()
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
        await engine.settledWarm()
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
        await engine.settledWarm()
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

    /// **Private Cloud Compute is held to a call with no limit**, its
    /// session built from the same profile, so its answer from nothing is
    /// grounded as it is written and no planner runs; a domain whose answers
    /// needn't rest on retrieval is asked nothing, and its requests run as
    /// before.
    @Test func privateCloudIsHeldToACallWithNoLimitAndNotRequiredIsAskedNothing() async throws {
        let (engine, seam, _) = makeEngine()
        let cloud = seam.session(for: .privateCloud)
        cloud.followsToolCalling.withLock { $0 = true }
        cloud.scripts([wanting(0, "Play **Rumours**.")])
        let recording = await record(engine.ask("what should I play?"))
        #expect(recording.answer?.text == "Play **Rumours**.")
        #expect(cloud.toolCallingAsked.withLock { $0 } == [asked(requiring: true, limit: nil)])
        #expect(cloud.toolCallingModes.withLock { $0 } == [[.required, .allowed]])
        #expect(cloud.planCalls.withLock { $0 } == 0)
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
