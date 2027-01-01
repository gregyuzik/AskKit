#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import Synchronization
import Testing
@testable import AskCore

/// **The answer to what the app asked needs no model where all of it is one value**,
/// and where a model has to read it, no card can have a value it doesn't say. What
/// such an answer is in each language, `AskAnswerReaderTests` has.
extension AskEngineTests {
    private nonisolated enum Mode: String, CaseIterable {
        case plain = "Plain", clear = "Clear the History"
    }

    /// A book to keep for a while, in so many copies, a switch, and a choice with the
    /// title of another action.
    nonisolated private static func keeping(_ books: BookActions) -> AskActionList {
        let length = AskNeed<Duration>.length("for", in: .seconds(3_600) ... .seconds(30 * 86_400)).asking("For how long?")
        return AskActionList {
            books.action("keep", "Keep", needs: .all(books.book, length, .number("copies", in: 1...9).asking("How many?"))) {
                "Keep \($0.0) for \($0.1.components.seconds) s, \($0.2)"
            }
            .titled { "Keep \($0)" }
            books.action("return", "Mark as Returned", needs: books.book) { "\($0) is back" }.titled { "\($0) is back" }
            books.action("mode", "Change Mode", needs: .all(books.book, .choice("mode", Mode.allCases) { $0.rawValue })) { "Mode \($0.1)" }
                .titled { "Change \($0)" }
            books.action("clear", "Clear the History", needs: .nothing) { _ in "Clear it" }
            books.action("loud", "Loud", needs: .all(books.book, .onOff("on"))) { "Loud \($0.1)" }.titled { "Read out \($0)" }
            books.action("lend", "Lend", needs: .all(books.book, .text("borrower", upTo: 20).asking("To whom?"))) { "Lend \($0.0) to \($0.1)" }
                .titled { "Lend \($0)" }
        }
    }

    /// An engine for those, whose on-device model fills in `forms`.
    private func makeAnswerEngine(
        _ forms: [Result<String, any Error>] = [], states: [AskTierState] = [.serving(.onDevice)], reading: AskOrderReading = .always,
        readsTitles: Bool = true, answer: AskAnswer<FakeRow>? = nil, clock: TestClock = TestClock(), books: BookActions? = nil
    ) -> (engine: AskEngine<FakeDomain>, session: FakeSession, log: FakeLogSink, seam: FakeSeam) {
        var domain = FakeDomain()
        domain.deterministic = answer
        domain.chatActions = AskChatActions(Self.keeping(books ?? BookActions()), readsOrders: reading, readsTitles: readsTitles)
        let (engine, seam, log) = makeEngine(domain: domain, states: states, clock: clock, warmsBetweenTurns: false)
        for tier in [AskTier.onDevice, .privateCloud] {
            seam.session(for: tier).seeds.withLock { $0 = true }
            seam.session(for: tier).script(grounded("Three of them."))
        }
        seam.session(for: .onDevice).forms.withLock { $0 = forms }
        return (engine, seam.session(for: .onDevice), log, seam)
    }

    private static func offers(
        _ values: [String: AskActionValue], action: String = "keep", saying prose: String? = nil
    ) throws -> FakeSession.Script {
        let card = try AskProposal(title: "Keep Dune", actionLabel: "Keep", payload: AskActionRequest(action: action, values: values))
        return FakeSession.Script(snapshots: prose.map { [.answering($0)] } ?? [], toolCallsAfter: 1, proposal: card)
    }

    // MARK: - Read by code

    /// Two values, one after the other, and no model asked for either. The app's own
    /// answer isn't asked either: it can't know that something was asked.
    @Test func twoValuesAreReadOneAfterTheOther() async {
        let (engine, session, log, _) = makeAnswerEngine()
        #expect(await record(engine.ask("Keep Dune")).answer?.text == "For how long?")
        let second = await record(engine.ask("for 2 hours"))
        #expect(second.answer?.text == "How many?" && second.answer?.asksBack == true)
        #expect(request(on: await record(engine.ask("three")))?.values == ["book": .text("dune"), "for": .length(.seconds(7_200)), "copies": .number(3)])
        #expect(session.formPrompts.withLock { $0 }.isEmpty && session.prompts.withLock { $0 }.isEmpty)
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.order("keep"), .skipped(.choice), .skipped(.choice)])
    }

    @Test func aSwitchAndAChoiceAreReadToo() async {
        let (engine, session, _, _) = makeAnswerEngine(answer: nil)
        #expect(await record(engine.ask("Read out Dune")).answer?.text == "On or off?")
        #expect(request(on: await record(engine.ask("No.")))?.values["on"] == .flag(false))
        // One that is an action's title too is the choice that was asked for.
        #expect(await record(engine.ask("Change Dune")).answer?.followUps == ["Plain", "Clear the History"])
        #expect(request(on: await record(engine.ask("clear the history")))?.values["mode"] == .text("Clear the History"))
        // Not asked for, it is the action.
        #expect(request(on: await record(engine.ask("clear the history")))?.action == "clear")
        #expect(session.formPrompts.withLock { $0 }.isEmpty)
    }

    /// With no tier to serve at all, and ahead of what the app would say itself.
    @Test func anAnswerNeedsNoModel() async {
        let (engine, _, _, seam) = makeAnswerEngine()
        _ = await record(engine.ask("Keep Dune"))
        seam.set([.down(.onDevice, .modelNotReady)])
        #expect(await record(engine.ask("2 hours")).answer?.text == "How many?")
        #expect(request(on: await record(engine.ask("3")))?.values["copies"] == .number(3))
    }

    /// A new request in an answer's place is that request: by its title, or read by
    /// the model as it ever was. What was asked isn't asked again.
    @Test func aNewRequestIsNoAnswer() async {
        let (engine, session, _, _) = makeAnswerEngine([picked("return", "Emma", kind: "order"), checked("return"), aQuestion])
        _ = await record(engine.ask("Keep Dune"))
        #expect(request(on: await record(engine.ask("Emma is back"))) == AskActionRequest(action: "return", values: ["book": .text("emma")]))
        #expect(session.formPrompts.withLock { $0 }.isEmpty)
        _ = await record(engine.ask("Keep Dune"))
        #expect(request(on: await record(engine.ask("I have Emma again")))?.action == "return")
        #expect(await record(engine.ask("2 hours")).answer?.text == "Three of them.")
        #expect(session.formPrompts.withLock { $0 }.count == 3)
    }

    /// A text can be any words, so a model reads it, and it isn't taken for a title.
    @Test func aTextIsTheModelsToRead() async {
        let (engine, session, _, _) = makeAnswerEngine([picked("answer", kind: "order"), filled(#"{"borrower":"Sam"}"#)])
        _ = await record(engine.ask("Lend Dune"))
        #expect(request(on: await record(engine.ask("Sam")))?.values["borrower"] == .text("Sam"))
        #expect(session.formPrompts.withLock { $0 }.count == 2)
    }

    /// The app's lookup for a thing is let go of as one for a title is, and the answer
    /// then goes the usual way.
    @Test func aLookupThatHangsHoldsNoAnswerUp() async {
        let clock = TestClock(), books = BookActions()
        let (engine, _, _, _) = makeAnswerEngine([anOrder, picked("return"), aQuestion], readsTitles: false, clock: clock, books: books)
        #expect(await record(engine.ask("It is back.")).answer?.text == AskOrderLines.which)
        books.lookup.arm()
        async let recording = record(engine.ask("Emma"))
        await books.lookup.isReached()
        clock.advance(by: AskTitleReader.limit)
        #expect(await recording.answer?.text == "Three of them.")
        books.lookup.release()
    }

    // MARK: - No model to read it

    /// Nothing can serve, or what serves can't be reached: it is asked again, and can
    /// then be answered.
    @Test(arguments: [nil, URLError(.notConnectedToInternet), AskTokenCapReached.fillCap] as [(any Error)?])
    func whatCantBeReadIsAskedAgain(failure: (any Error)?) async {
        let (engine, _, _, seam) = makeAnswerEngine()
        _ = await record(engine.ask("Keep Dune"))
        seam.set(failure == nil ? [.down(.onDevice, .modelNotReady)] : [.serving(.privateCloud), .down(.onDevice, .modelNotReady)])
        if let failure { seam.session(for: .privateCloud).script(.init(error: failure)) }
        let again = await record(engine.ask("as long as it takes"))
        #expect(again.error == nil && again.answer?.text == "For how long?" && again.answer?.asksBack == true)
        #expect(await record(engine.ask("2 hours")).answer?.text == "How many?")
    }

    /// A turn that answers nothing fails as it did, and so does one that a model
    /// refused.
    @Test func anythingElseFailsAsItDid() async {
        let (engine, _, _, seam) = makeAnswerEngine(states: [.down(.onDevice, .modelNotReady)])
        #expect(await record(engine.ask("as long as it takes")).askError == .modelUnavailable(.modelNotReady))
        seam.set([.serving(.onDevice)])
        _ = await record(engine.ask("Keep Dune"))
        seam.session(for: .onDevice).script(.init(error: AskError.refused))
        #expect(await record(engine.ask("as long as it takes")).askError == .refused)
    }

    // MARK: - A card of the chat's own model

    /// The order couldn't be read on the device, so the chat's model has the answer. A
    /// card with a length nobody said is never shown, whether it wrote a word or not.
    @Test(arguments: [nil, "Kept for eight hours."]) func aValueNobodySaidIsNeverOnACard(prose: String?) async throws {
        let eight: [String: AskActionValue] = ["book": .text("dune"), "for": .length(.seconds(28_800)), "copies": .number(1)]
        let (engine, session, _, _) = makeAnswerEngine([.failure(AskTokenCapReached.fillCap)])
        _ = await record(engine.ask("Keep Dune"))
        session.script(try Self.offers(eight, saying: prose))
        let again = await record(engine.ask("well, 2 hours will do"))
        #expect(again.answer?.proposal == nil && again.answer?.text == "For how long?" && again.error == nil)
        #expect(again.restarts.count == (again.partials.isEmpty ? 0 : 1))
        #expect(await record(engine.ask("2 hours")).answer?.text == "How many?")
    }

    @Test func aCardThatSaysWhatTheyDidStays() async throws {
        let two: [String: AskActionValue] = ["book": .text("dune"), "for": .length(.seconds(7_200)), "copies": .number(1)]
        for (values, action) in [(two, "keep"), (["book": .text("emma")], "return")] {
            let (engine, session, _, _) = makeAnswerEngine([.failure(AskTokenCapReached.fillCap)])
            _ = await record(engine.ask("Keep Dune"))
            session.script(try Self.offers(values, action: action))
            #expect(request(on: await record(engine.ask("well, 2 hours will do")))?.values == values)
        }
    }

    /// Nothing was asked, so a card is the model's own.
    @Test func aCardAfterNoQuestionIsNotHeldToOne() async throws {
        let (engine, session, _, _) = makeAnswerEngine([aQuestion])
        session.script(try Self.offers(["book": .text("dune"), "for": .length(.seconds(28_800))]))
        #expect(request(on: await record(engine.ask("well, 2 hours will do")))?.action == "keep")
    }

    // MARK: - Turned off

    /// With no order read and no title, nothing is ever asked, and every request is
    /// the session's, word for word.
    @Test func withNothingReadNothingChanges() async {
        let (engine, session, log, _) = makeAnswerEngine(reading: .never, readsTitles: false)
        for request in ["Keep Dune", "2 hours", "yes"] { #expect(await record(engine.ask(request)).answer?.text == "Three of them.") }
        #expect(session.prompts.withLock { $0 }.count == 3 && session.formPrompts.withLock { $0 }.isEmpty)
        #expect(log.picks.withLock { $0 }.map(\.outcome) == Array(repeating: .skipped(.language), count: 3))
    }
}

#endif
