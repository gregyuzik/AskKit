#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import FoundationModels
import Synchronization
import Testing
@testable import AskCore

/// **What kind of request it is comes first**, by a form with nothing else in
/// it: an order goes on to the pick, and a question to the session. And what an
/// order comes to where the pick has nothing for it, or nothing has the name in
/// it.
extension AskEngineTests {
    /// An engine over the long list, which is read twice, or the short one.
    ///
    /// - Parameter near: an action of the app's goes and looks, and one writes
    ///   down what it is told, so there are the kinds that are near to a question.
    private func makeKinds(
        _ forms: [Result<String, any Error>], isLong: Bool = true, near: Bool = false, checks: Bool = false, clock: TestClock = TestClock()
    ) -> (engine: AskEngine<FakeDomain>, session: FakeSession, log: FakeLogSink, seam: FakeSeam) {
        let books = BookActions()
        var domain = FakeDomain()
        domain.chatActions = AskChatActions(
            isLong ? books.manyActions : books.actions.list, uncovered: checks ? books.actions.uncovered : [], goesAndLooks: near, writesDown: near
        )
        let (engine, seam, log) = makeEngine(domain: domain, states: [.serving(.onDevice)], clock: clock, warmsBetweenTurns: false)
        let session = seam.session(for: .onDevice)
        session.seeds.withLock { $0 = true }
        session.script(grounded("Three of them."))
        session.forms.withLock { $0 = forms }
        return (engine, session, log, seam)
    }

    private func outcomes(_ log: FakeLogSink) -> [AskPickReport.Outcome] { log.picks.withLock { $0 }.map(\.outcome) }

    private func fields(_ session: FakeSession) -> [Set<String>] { session.formFields.withLock { $0 } }

    /// The fields of the forms.
    private nonisolated enum Form {
        static let kind: Set = ["kind"], pick: Set = ["action", "thing", "second"], part: Set = ["part"], again: Set = ["action", "thing"]
    }

    /// What a form can fail with: its cap, the guardrails, the network, a call
    /// cancelled from below, and nil for one that isn't whole.
    private nonisolated static let failures: [(any Error)?] = [
        AskTokenCapReached.fillCap, LanguageModelError.guardrailViolation(.init(debugDescription: "blocked")),
        URLError(.badServerResponse), CancellationError(), nil
    ]

    // MARK: - Each kind

    /// A question is the session's after that one form, on how to do something
    /// like on anything else, and so is a kind nobody knows.
    @Test(arguments: [
        (told(.asksSomething), AskPickReport.Outcome.question), (told(.asksHow), .howTo), (filled(#"{"kind":"order"}"#), .question)
    ])
    func aQuestionIsToldByTheFirstForm(form: Result<String, any Error>, outcome: AskPickReport.Outcome) async throws {
        let (engine, session, log, seam) = makeKinds([form, picked("rate", "Emma")])
        let recording = await record(engine.ask("Can I rate a book?"))
        #expect(recording.answer?.text == "Three of them." && recording.answer?.proposal == nil && recording.error == nil)
        #expect(outcomes(log) == [outcome] && fields(session) == [Form.kind])
        // With none of the app's actions beside it to find one among.
        let instructions = try #require(seam.instructionsSeen.withLock { $0 }.first { $0.contains("asks_how: ") })
        #expect(!instructions.contains("rate: "))
    }

    /// An order goes on to the pick, which isn't asked for the kind again.
    @Test func anOrderIsToldByTheFirstForm() async throws {
        let (engine, session, log, _) = makeKinds([anOrder, picked("return", "Emma")], isLong: false)
        #expect(request(on: await record(engine.ask("Emma is back.")))?.values == ["book": .text("emma")])
        #expect(outcomes(log) == [.order("return")] && fields(session) == [Form.kind, Form.pick])
    }

    // MARK: - Near to a question

    /// A request to go and look, and a report to write down, are kinds only where
    /// one of the actions does that. An app that says neither has the same words
    /// it would have without them.
    @Test func whatIsNearToAQuestionIsAKindOnlyWhereTheAppSaysSo() {
        let list = BookActions().actions.list, plain = AskPickWords.kindInstructions(for: AskChatActions(list))
        func kinds(_ actions: AskChatActions) -> [String] { AskPickWords.Kind.all(in: actions).map(\.rawValue) }
        #expect(kinds(AskChatActions(list)) == ["wants_it_done", "asks_how", "asks_something"])
        #expect(kinds(AskChatActions(list, goesAndLooks: true)) == ["wants_it_done", "wants_a_check", "asks_how", "asks_something"])
        #expect(kinds(AskChatActions(list, writesDown: true)) == ["wants_it_done", "asks_how", "asks_something", "tells_it"])
        #expect(AskPickWords.kindInstructions(for: AskChatActions(list, writesDown: true)).hasPrefix(plain + "\ntells_it: "))
    }

    /// Either is an order once the pick has it for one too, and the session's
    /// where that says it is a question.
    @Test(arguments: [AskPickWords.Kind.wantsACheck, .tellsIt], [true, false])
    func whatIsNearToAQuestionIsToldTwice(kind: AskPickWords.Kind, isOrder: Bool) async throws {
        let (engine, session, log, _) = makeKinds(
            [told(kind), picked("return", "Emma", kind: isOrder ? "order" : "question"), part(1), again("return", "Emma")], near: true
        )
        let recording = await record(engine.ask("See whether Emma is back."))
        #expect(request(on: recording)?.action == (isOrder ? "return" : nil))
        #expect(recording.answer?.text == (isOrder ? "" : "Three of them."))
        #expect(outcomes(log) == [isOrder ? .order("return") : .question])
        #expect(fields(session) == [Form.kind, Form.pick.union(Form.kind)] + (isOrder ? [Form.part, Form.again] : []))
    }

    /// Where its pick failed, the other reading tells it the second time: a
    /// question gets no choice.
    @Test(arguments: [AskPickWords.Kind.wantsACheck, .tellsIt], [true, false])
    func whatIsNearToAQuestionIsToldTwiceWithoutThePickToo(kind: AskPickWords.Kind, isOrder: Bool) async throws {
        let (engine, session, log, _) = makeKinds(
            [told(kind), .failure(URLError(.badServerResponse)), part(1, kind: isOrder ? "order" : "question"), again("return", "Emma")],
            near: true
        )
        let answer = try #require(await record(engine.ask("See whether Emma is back.")).answer)
        #expect(answer.choices?.map(\.title) == (isOrder ? ["Mark as Returned: Emma"] : nil))
        #expect(answer.text == (isOrder ? AskOrderLines.didYouMeanThis : "Three of them."))
        #expect(fields(session)[2] == Form.part.union(Form.kind))
        if case .failed = outcomes(log).first { #expect(!isOrder) } else { #expect(outcomes(log) == [.unsure(["return"])]) }
    }

    // MARK: - The form fails

    /// Nothing says then that it is an order: it is the session's, and nothing
    /// more is read.
    @Test(arguments: failures) func aKindThatCantBeToldIsTheSessions(failure: (any Error)?) async throws {
        let (engine, session, log, _) = makeKinds([failure.map { .failure($0) } ?? filled("{}"), part(1), again("return", "Emma")])
        let recording = await record(engine.ask("Emma is back."))
        #expect(recording.answer?.text == "Three of them." && recording.error == nil)
        #expect(session.formPrompts.withLock { $0 }.count == 1)
        guard case .failed(let tag) = outcomes(log).first else { Issue.record("not a failure"); return }
        if let failure { #expect(tag == AskTriage.tag(for: failure)) }
    }

    @Test func aSlowKindIsLetGoOf() async throws {
        let clock = TestClock()
        let (engine, session, log, _) = makeKinds([anOrder, picked("clear")], clock: clock)
        session.formHold.arm()
        async let recording = record(engine.ask("Clear the history."))
        await session.formHold.isReached()
        clock.advance(by: AskFormFiller.limit)
        #expect(await recording.answer?.text == "Three of them.")
        #expect(log.picks.withLock { $0 } == [AskPickReport(outcome: .failed("timedOut"), duration: AskFormFiller.limit)])
        #expect(session.formHold.cancellations == 1 && session.formPrompts.withLock { $0 }.count == 1)
    }

    // MARK: - After a question of the app's

    /// An answer can read as either kind, so no form goes ahead of it, and both
    /// readings tell the kind with the rest.
    @Test func whatFollowsAQuestionOfTheAppsIsToldByThePick() async throws {
        let (engine, session, log, _) = makeKinds([
            anOrder, picked("return"), part(1), again("return"), picked("clear", kind: "order"), part(1, kind: "question"), again("none")
        ])
        #expect(await record(engine.ask("It is back.")).answer?.text == AskOrderLines.which)
        // One that the second has for a question is still the first's.
        #expect(await record(engine.ask("Clear it all.")).answer?.followUps == ["Clear the History", AskOrderLines.none(of: 1)])
        #expect(outcomes(log) == [.order("return"), .unsure(["clear"])])
        let asked = fields(session).dropFirst(4)
        #expect(asked.prefix(2) == [Form.pick.union(Form.kind), Form.part.union(Form.kind)] && !asked.contains(Form.kind))
    }

    // MARK: - The second reading alone

    /// An order the pick has for nothing in its list, or couldn't be made of, is
    /// what the second has it for, to choose: one reading isn't sure.
    @Test(arguments: [picked("none"), filled("{}")] + failures.compactMap { $0.map { .failure($0) } })
    func whereThePickHasNothingTheSecondIsOffered(first: Result<String, any Error>) async throws {
        let (engine, session, log, _) = makeKinds([anOrder, first, part(1), again("return", "Emma"), checked("return")], checks: true)
        let recording = await record(engine.ask("Emma is back."))
        #expect(recording.error == nil && recording.answer?.proposal == nil)
        #expect(recording.answer?.text == AskOrderLines.didYouMeanThis && recording.answer?.choices?.map(\.title) == ["Mark as Returned: Emma"])
        #expect(outcomes(log) == [.unsure(["return"])])
        #expect(fields(session) == [Form.kind, Form.pick, Form.part, Form.again, ["action"]])
    }

    /// With nothing there either, or only what the app can't do, it is what the
    /// first made of it.
    @Test(arguments: [
        [part(1), again("none")], [part(1), again("undo")], [part(1), again("sell", "Emma")], [part(1), again("return", "Emma"), checked("sell")],
        [.failure(URLError(.badServerResponse))]
    ])
    func whereTheSecondHasNothingEitherTheFirstStands(second: [Result<String, any Error>]) async throws {
        let failure = AskTokenCapReached.fillCap
        for (first, outcome) in [(picked("none"), AskPickReport.Outcome.uncovered(nil)), (.failure(failure), .failed(AskTriage.tag(for: failure)))] {
            let (engine, _, log, _) = makeKinds([anOrder, first] + second, checks: true)
            let answer = try #require(await record(engine.ask("Sell Emma.")).answer)
            #expect(answer.choices == nil && answer.proposal == nil)
            #expect((answer.leadsToActions == true) == (outcome == .uncovered(nil)))
            #expect(outcomes(log) == [outcome])
        }
    }

    /// A report that fits nothing is a remark, and the session's: with a list
    /// read once, or where the second reading has nothing for it either. One for
    /// what the app said it can't do is told so.
    @Test(arguments: [
        ([picked("none", "Emma", kind: "order"), part(1), again("none")], false, AskPickReport.Outcome.question),
        ([picked("none", "Emma", kind: "order"), part(1), again("sell", "Emma")], false, .question),
        ([picked("none", "Emma", kind: "order"), .failure(URLError(.badServerResponse))], false, .question),
        ([picked("sell", "Emma", kind: "order")], true, .uncovered("sell"))
    ] as [([Result<String, any Error>], Bool, AskPickReport.Outcome)])
    func aReportThatFitsNothingIsTheSessions(forms: [Result<String, any Error>], isTold: Bool, outcome: AskPickReport.Outcome) async throws {
        let (engine, _, log, _) = makeKinds([told(.tellsIt)] + forms, near: true, checks: true)
        let answer = try #require(await record(engine.ask("Emma never gets old.")).answer)
        #expect(answer.text == (isTold ? "Selling is done in the shop." : "Three of them.") && (answer.leadsToActions == true) == isTold)
        #expect(outcomes(log) == [outcome])
    }

    /// Out of time, the pick had its turn, and the reader waits for no more.
    @Test func aPickOutOfTimeHasNoSecond() async throws {
        let clock = TestClock()
        let (engine, session, log, _) = makeKinds([anOrder, picked("clear"), part(2), again("clear")], clock: clock)
        session.formHold.arm()
        async let recording = record(engine.ask("Clear the history."))
        await session.formHold.isReached()
        session.formHold.release(holdingTheNext: true)
        await session.formHold.isReached()
        clock.advance(by: AskFormFiller.limit)
        #expect(await recording.answer?.text == "Three of them.")
        #expect(outcomes(log) == [.failed("timedOut")] && session.formPrompts.withLock { $0 }.count == 2)
        session.formHold.release()
    }

    // MARK: - Nothing has the name

    /// Both readings have one action and nothing is called what they wrote, so
    /// it may have been for something else: that, and the same action for a
    /// thing to be chosen. Either leads on.
    @Test(arguments: [0, 1]) func whereNothingHasTheNameTheOtherIsOfferedToo(chosen: Int) async throws {
        let (engine, _, log, _) = makeKinds([anOrder, picked("return", "Ulysses"), part(1), again("return", "Ulysses"), again("clear")])
        let answer = try #require(await record(engine.ask("Ulysses is done with.")).answer)
        #expect(answer.text == AskOrderLines.didYouMean && answer.choices?.map(\.title) == ["Clear the History", "Mark as Returned"])
        #expect(outcomes(log) == [.unsure(["clear", "return"])])
        let titles = try #require(answer.choices?.map(\.title))
        let next = await record(engine.ask(titles[chosen]))
        if chosen == 0 {
            #expect(request(on: next)?.action == "clear")
        } else {
            // Which one, and not once more that there is no Ulysses.
            #expect(next.answer?.text == AskOrderLines.which && next.answer?.form == AskActionRequest(action: "return", values: [:]))
        }
    }

    /// With nothing else it can be for, or only what needs a thing and finds
    /// none either or can't be done now, it says that nothing is called that.
    @Test(arguments: [again("none"), again("rate", "Ulysses"), again("lend", "Emma"), .failure(URLError(.badServerResponse))])
    func whereNothingElseFitsItSaysSo(other: Result<String, any Error>) async throws {
        let (engine, _, log, _) = makeKinds([anOrder, picked("return", "Ulysses"), part(1), again("return", "Ulysses"), other])
        #expect(await record(engine.ask("Ulysses is back.")).answer?.text == AskOrderLines.notFound("Ulysses"))
        #expect(outcomes(log) == [.order("return")])
    }

    // MARK: - The log

    @Test func aQuestionOfHowToSaysSoInTheLog() {
        #expect(AskPickReport(outcome: .howTo, duration: .milliseconds(300)).line == "[pick] question of how to in 300ms")
    }
}

#endif
