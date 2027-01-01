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
        readsTitles: Bool = true, readsSeveral: Bool = false, answer: AskAnswer<FakeRow>? = nil, clock: TestClock = TestClock(),
        books: BookActions? = nil, list: AskActionList? = nil, locale: String? = nil
    ) -> (engine: AskEngine<FakeDomain>, session: FakeSession, log: FakeLogSink, seam: FakeSeam) {
        var domain = FakeDomain()
        domain.deterministic = answer
        domain.chatActions = AskChatActions(
            list ?? Self.keeping(books ?? BookActions()), readsOrders: reading, readsTitles: readsTitles, readsSeveral: readsSeveral
        )
        let (engine, seam, log) = makeEngine(
            domain: domain, states: states, clock: clock, warmsBetweenTurns: false, locale: locale.map(Locale.init(identifier:))
        )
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
        let (engine, session, _, _) = makeAnswerEngine([picked("return", "Emma", kind: "order"), aQuestion])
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

    // MARK: - Where no order is read

    /// A title for each kind of value, with what is asked in its place.
    nonisolated private static func oneOfEach(_ books: BookActions) -> AskActionList {
        func action<Input: Sendable>(_ word: String, _ need: AskNeed<Input>) -> AskAction<(String, Input), String> {
            books.action(word.lowercased(), word, needs: .all(books.book, need.asking("\(word)?"))) { "\(word): \($0.0), \($0.1)" }.titled { "\(word) \($0)" }
        }
        let shelves = AskTitleReaderTests.things(["Sci-Fi", "Poetry"])
        return AskActionList {
            action("Keep", .length("value", in: .seconds(3_600) ... .seconds(30 * 86_400)))
            action("Hold", .length("value", oneOf: [.seconds(3_600), .seconds(7_200)]))
            action("Count", .number("value", in: 1...9))
            action("Book", .day("value"))
            action("Ring", .time("value"))
            action("Hush", .hours("value"))
            action("Read", .onOff("value"))
            action("Change", .choice("value", Mode.allCases) { $0.rawValue })
            action("Tag", .choices("value", Mode.allCases) { $0.rawValue })
            action("Shelve", AskNeed<String>.thing("value").found { $0.matches(among: shelves) })
            action("Lend", .text("value", upTo: 20))
            action("Price", AskNeed<Int?>.optional(.number("value", in: 1...9), clearsWhenLeftOut: true))
            books.action("sign", "Sign", needs: .all(books.book, .length("for", in: .seconds(3_600) ... .seconds(86_400)), .line("name"))) { "\($0)" }
                .titled { "Sign \($0)" }
            books.action("return", "Mark as Returned", needs: books.book) { "\($0) is back" }.titled { "\($0) is back" }
        }
    }

    /// Each kind of value is asked for and read by code alone, in every language, with
    /// a model and without one. What is near to an answer is the chat's model's, and
    /// without one it is asked again.
    @Test(arguments: AskAnswerReaderTests.wordings, [true, false])
    func whatCodeCanReadIsAskedInEveryLanguage(_ wording: AskAnswerReaderTests.Wording, hasAModel: Bool) async {
        let two = AskActionValue.length(.seconds(7_200))
        let cases: [(word: String, near: [String], replies: [String], value: AskActionValue)] = [
            ("Keep", wording.notTwoHours + [wording.twoHours[0] + "?", wording.request], wording.twoHours, two),
            ("Hold", [wording.notTwoHours[0]], [wording.twoHours[0]], two),
            ("Count", ["4?", "400", wording.twoHours[0]], ["4", wording.four], .number(4)),
            ("Book", wording.notSaturday, [wording.march3], .text("2031-03-03")),
            ("Ring", [wording.night, wording.nine[0] + "?"], wording.nine, .text("21:00")),
            ("Hush", [wording.nine[0]], [wording.night], .text("22:00-07:00")),
            ("Read", [wording.on[0] + "?", wording.request], wording.on, .flag(true)),
            ("Read", ["4"], wording.off, .flag(false)),
            ("Change", ["not plain", "Plain?"], ["plain", "Plain."], .text("Plain")),
            ("Tag", ["not plain"], ["plain"], .list(["Plain"])),
            ("Shelve", ["Sci-Fi?", "the Poetry one"], ["sci-fi"], .text("b0"))
        ]
        for (word, near, replies, value) in cases {
            let states = [hasAModel ? AskTierState.serving(.onDevice) : .down(.onDevice, .modelNotReady)]
            let (engine, session, log, _) = makeAnswerEngine(states: states, reading: .never, list: Self.oneOfEach(BookActions()), locale: wording.locale)
            for reply in replies {
                let asked = await record(engine.ask("\(word) Dune"))
                #expect(asked.answer?.text == "\(word)?" && asked.answer?.asksBack == true && asked.tiers.isEmpty)
                #expect(request(on: await record(engine.ask(reply)))?.values == ["book": .text("dune"), "value": value], "“\(reply)” to “\(word)?”")
            }
            #expect(session.prompts.withLock { $0 }.isEmpty && log.picks.withLock { $0 }.map(\.isByTitle) == replies.flatMap { _ in [true, false] })
            for reply in near {
                _ = await record(engine.ask("\(word) Dune"))
                let recording = await record(engine.ask(reply))
                #expect(recording.error == nil && recording.answer?.text == (hasAModel ? "Three of them." : "\(word)?"), "“\(reply)” to “\(word)?”")
                #expect(session.prompts.withLock { $0 }.last?.contains(reply) == (hasAModel ? true : nil))
            }
            #expect(session.formPrompts.withLock { $0 }.isEmpty)
        }
    }

    /// The chat's model has the thread and the answer, and its card has to say what
    /// that does.
    @Test(arguments: AskAnswerReaderTests.wordings) func aCardSaysWhatTheAnswerDoesInEveryLanguage(_ wording: AskAnswerReaderTests.Wording) async throws {
        let (engine, session, _, _) = makeAnswerEngine(reading: .never, list: Self.oneOfEach(BookActions()), locale: wording.locale)
        let two: [String: AskActionValue] = ["book": .text("dune"), "value": .length(.seconds(7_200))]
        for (values, isSaid) in [(two.merging(["value": .length(.seconds(14_400))]) { $1 }, false), (two, true)] {
            _ = await record(engine.ask("Keep Dune"))
            session.script(try Self.offers(values))
            let recording = await record(engine.ask(wording.twoHours[0] + " xyz"))
            #expect(request(on: recording)?.values == (isSaid ? two : nil))
            #expect(recording.error == nil && (isSaid || recording.answer?.text == "Keep?"))
        }
        // Asked again, it can be answered.
        session.script(try Self.offers(two.merging(["value": .length(.seconds(14_400))]) { $1 }))
        _ = await record(engine.ask("Keep Dune"))
        _ = await record(engine.ask(wording.twoHours[0] + " xyz"))
        #expect(request(on: await record(engine.ask(wording.twoHours[0])))?.values == two)
        #expect(session.formPrompts.withLock { $0 }.isEmpty)
    }

    /// Two values in a row, and a request of its own in place of one: a title, one that
    /// asks among them, or the chat's.
    @Test(arguments: [true, false]) func aNewRequestTakesTheAnswersPlace(hasAModel: Bool) async {
        let states = [hasAModel ? AskTierState.serving(.onDevice) : .down(.onDevice, .modelNotReady)]
        let (engine, session, _, _) = makeAnswerEngine(states: states, reading: .in("ja"), locale: "fr_FR")
        _ = await record(engine.ask("Keep Dune"))
        #expect(request(on: await record(engine.ask("Emma is back")))?.action == "return")
        _ = await record(engine.ask("Keep Dune"))
        #expect(await record(engine.ask("Keep Emma")).answer?.text == "For how long?")
        #expect(await record(engine.ask("pendant 2 heures")).answer?.text == "How many?")
        #expect(request(on: await record(engine.ask("trois")))?.values == ["book": .text("emma"), "for": .length(.seconds(7_200)), "copies": .number(3)])
        #expect(session.prompts.withLock { $0 }.isEmpty)
        // A question ends it, where somebody can answer that.
        _ = await record(engine.ask("Keep Dune"))
        #expect(await record(engine.ask("Qu’est-ce qui est prêté ?")).answer?.text == (hasAModel ? "Three of them." : "For how long?"))
        #expect(await record(engine.ask("2 heures")).answer?.text == (hasAModel ? "Three of them." : "How many?"))
        #expect(session.formPrompts.withLock { $0 }.isEmpty)
    }

    /// A text can be any words, and what can be taken away is answered with "none" too:
    /// a title that needs either by the end is the chat's from the start.
    @Test(arguments: ["Lend Dune", "Sign Dune", "Price Dune"]) func whatCodeCantReadIsNotAsked(request: String) async {
        let (engine, session, log, seam) = makeAnswerEngine(reading: .never, list: Self.oneOfEach(BookActions()), locale: "fr_FR")
        #expect(await record(engine.ask(request)).answer?.text == "Three of them.")
        #expect(session.prompts.withLock { $0 }.count == 1 && log.picks.withLock { $0 }.map(\.outcome) == [.skipped(.language)])
        seam.set([.down(.onDevice, .modelNotReady)])
        #expect(await record(engine.ask(request)).askError == .modelUnavailable(.modelNotReady))
    }

    /// The app's own answer to such a title is still the app's.
    @Test func theAppsOwnAnswerComesFirst() async {
        let (engine, _, _, _) = makeAnswerEngine(reading: .never, answer: AskAnswer(text: "From the app."))
        #expect(await record(engine.ask("Keep Dune")).answer?.text == "From the app.")
    }

    /// Several changes: the first is asked about, and the next waits for its card. One
    /// that needs a text leaves all of them to the chat.
    @Test(arguments: ["Keep Dune et keep Emma", "Keep Dune et Emma"]) func severalAreAskedAboutOneByOne(both: String) async {
        func further(_ recording: TurnRecording) -> [AskFurtherChanges] {
            recording.events.compactMap { if case .furtherChanges(let further) = $0 { further } else { nil } }
        }
        let (engine, session, log, seam) = makeAnswerEngine(
            states: [.down(.onDevice, .modelNotReady)], reading: .never, readsSeveral: true, list: Self.oneOfEach(BookActions()), locale: "fr_FR"
        )
        let first = await record(engine.ask(both)), next = further(first).first?.next ?? []
        #expect(first.answer?.text == "Keep?" && next.map { $0.lowercased() } == ["keep emma"])
        let card = await record(engine.ask("2 heures"))
        #expect(request(on: card)?.values["book"] == .text("dune") && further(card).first?.next == next)
        #expect(await record(engine.ask(change: next.first ?? "", before: nil, scope: nil, undoable: nil)).answer?.text == "Keep?")
        #expect(request(on: await record(engine.ask("1 heure")))?.values == ["book": .text("emma"), "value": .length(.seconds(3_600))])
        #expect(log.picks.withLock { $0 }.map(\.outcome) == [.several(2), .order("keep"), .skipped(.choice), .order("keep"), .skipped(.choice)])
        seam.set([.serving(.onDevice)])
        #expect(further(await record(engine.ask("Keep Dune et lend Emma"))).isEmpty)
        #expect(session.prompts.withLock { $0 }.count == 1 && session.formPrompts.withLock { $0 }.isEmpty)
    }

    // MARK: - Turned off

    /// Where orders are read a title that asks still needs the model that reads them.
    @Test func whereOrdersAreReadNothingIsAskedWithoutAModel() async {
        let (engine, _, _, _) = makeAnswerEngine(states: [.down(.onDevice, .modelNotReady)])
        #expect(await record(engine.ask("Keep Dune")).askError == .modelUnavailable(.modelNotReady))
    }

    /// The chat's model is told of what was asked in the words it always was: those it
    /// gets where orders are read and this is no answer.
    @Test func noPromptSaysAnythingElse() async {
        func prompts(_ reading: AskOrderReading) async -> (session: [String], forms: Int) {
            let (engine, session, _, _) = makeAnswerEngine([aQuestion], reading: reading, locale: "en_US")
            _ = await record(engine.ask("Keep Dune"))
            #expect(await record(engine.ask("What is lent?")).answer?.text == "Three of them.")
            return (session.prompts.withLock { $0 }, session.formPrompts.withLock { $0 }.count)
        }
        let (unread, read) = (await prompts(.never), await prompts(.always))
        #expect(unread.session == read.session && unread.session.count == 1 && (unread.forms, read.forms) == (0, 1))
    }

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
