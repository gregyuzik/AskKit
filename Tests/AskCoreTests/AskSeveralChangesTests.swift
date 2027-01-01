#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import Synchronization
import Testing
@testable import AskCore

/// **One request can ask for a few changes**, where the app says so
/// (`AskChatActions.readsSeveral`): the turn is the first's, and it says which
/// come after it. Nobody asks for those but the screen, once that one is over.
/// What is several, `AskJoinedTitlesTests` has.
extension AskEngineTests {
    private typealias Forms = [Result<String, any Error>]

    private func makeSeveral(
        _ books: BookActions = BookActions(), _ forms: Forms = [], list: AskActionList? = nil, readsSeveral: Bool = true,
        reading: AskOrderReading = .always, answer: AskAnswer<FakeRow>? = nil, locale: Locale? = nil
    ) -> (engine: AskEngine<FakeDomain>, session: FakeSession, log: FakeLogSink) {
        var domain = FakeDomain()
        domain.deterministic = answer
        domain.chatActions = AskChatActions(list ?? books.titledActions, readsOrders: reading, readsTitles: true, readsSeveral: readsSeveral)
        let (engine, seam, log) = makeEngine(domain: domain, states: [.serving(.onDevice)], warmsBetweenTurns: false, locale: locale)
        let session = seam.session(for: .onDevice)
        session.seeds.withLock { $0 = true }
        session.script(grounded("Three of them."))
        session.forms.withLock { $0 = forms }
        return (engine, session, log)
    }

    /// What `recording` says comes after its turn.
    private func further(_ recording: TurnRecording) -> [AskFurtherChanges] {
        recording.events.compactMap { if case .furtherChanges(let further) = $0 { further } else { nil } }
    }

    private func outcomes(_ log: FakeLogSink) -> [AskPickReport.Outcome] { log.picks.withLock { $0 }.map(\.outcome) }

    private func ask(
        _ engine: AskEngine<FakeDomain>, change: String, before further: AskFurtherChanges? = nil
    ) async -> TurnRecording {
        await record(engine.ask(change: change, before: further, scope: nil, undoable: nil))
    }

    private static let emma = AskActionRequest(action: "return", values: ["book": .text("emma")])

    // MARK: - Two changes

    /// The first's card, and word of the second ahead of it, with no model asked
    /// for either.
    @Test func eachChangeIsAnOrderOfItsOwn() async {
        let books = BookActions(), (engine, session, log) = makeSeveral(books)
        let first = await record(engine.ask("Emma is back and rate Dune 4."))
        #expect(request(on: first) == Self.emma && first.answer?.proposal?.isFirstOfSeveral != true)
        #expect(further(first) == [AskFurtherChanges(next: ["rate Dune 4"])])
        let order = first.events.compactMap { event -> String? in
            switch event {
            case .furtherChanges: "changes"
            case .answer: "answer"
            default: nil
            }
        }
        #expect(order == ["changes", "answer"])

        let second = await ask(engine, change: "rate Dune 4")
        #expect(request(on: second)?.values == ["book": .text("dune"), "stars": .number(4)] && further(second).isEmpty)
        #expect(outcomes(log) == [.several(2), .order("return"), .order("rate")] && log.picks.withLock { $0 }.allSatisfy(\.isByTitle))
        #expect(log.picks.withLock { $0 }.first?.line == "[pick] order for 2 changes by its title in 0ms")
        #expect(session.formPrompts.withLock { $0 }.isEmpty && session.prompts.withLock { $0 }.isEmpty && books.done.isEmpty)
    }

    /// The thread has each under its own words, which the next request is read
    /// after.
    @Test func theRecordHasEachByItself() async {
        let (engine, session, _) = makeSeveral(BookActions(), [anOrder, picked("return", "The Hobbit")])
        _ = await record(engine.ask("Rate Dune 4 and Emma is back"))
        _ = await ask(engine, change: "Emma is back")
        _ = await record(engine.ask("And the other one too"))
        let prompt = session.formPrompts.withLock { $0 }.first
        #expect(prompt?.contains("emma is back") == true && prompt?.contains("Rate Dune 4 and") == false)
    }

    /// Three come, and those past them are said to be left out.
    @Test func moreThanThreeAreLeftOut() async {
        let (engine, _, log) = makeSeveral()
        #expect(further(await record(engine.ask("Rate Dune 4, rate Emma 5, Emma is back, The Hobbit is back and clear the history"))) == [
            AskFurtherChanges(next: ["rate Emma 5", "Emma is back"], leftOut: ["The Hobbit is back", "clear the history"])
        ])
        #expect(outcomes(log) == [.several(5), .order("rate")])
    }

    /// The reader's own language joins them, whatever this process runs in.
    @Test func theReadersLanguageJoinsThem() async {
        let (engine, _, log) = makeSeveral(locale: Locale(identifier: "de_DE"))
        #expect(further(await record(engine.ask("Emma is back und clear the history"))) == [AskFurtherChanges(next: ["clear the history"])])
        #expect(outcomes(log).first == .several(2))
    }

    // MARK: - Nothing for the others

    /// Off, which it is for an app that says nothing of it, a request is read as it
    /// was.
    @Test func itIsOffUnlessTheAppSaysSo() async {
        #expect(!AskChatActions(BookActions().titledActions, readsTitles: true).readsSeveral)
        let both = "Emma is back and clear the history"
        let (engine, session, log) = makeSeveral(BookActions(), [anOrder, picked("return", "Emma", second: "clear")], readsSeveral: false)
        let recording = await record(engine.ask(both))
        #expect(request(on: recording) == Self.emma && recording.answer?.proposal?.isFirstOfSeveral == true)
        #expect(further(recording).isEmpty && session.formPrompts.withLock { $0 }.count == 2 && outcomes(log) == [.order("return")])

        let (silent, _, skips) = makeSeveral(readsSeveral: false, reading: .never)
        #expect(further(await record(silent.ask(both))).isEmpty && outcomes(skips) == [.skipped(.language)])
    }

    /// Where no order is read a request is still taken apart, where code can read all
    /// that its parts ask for. Where one would ask for a text, now or once the one
    /// before it is done, the chat has all of it, in the reader's words.
    @Test(arguments: [AskOrderReading.never, .in("ja")]) func whereNoOrderIsReadNoneMayAskForAText(reading: AskOrderReading) async {
        let locale = Locale(identifier: "en_US")
        let (engine, session, log) = makeSeveral(reading: reading, locale: locale)
        let first = await record(engine.ask("Emma is back and rate Dune 4"))
        #expect(request(on: first) == Self.emma && further(first) == [AskFurtherChanges(next: ["rate Dune 4"])])
        let second = await ask(engine, change: "rate Dune 4")
        #expect(request(on: second)?.values == ["book": .text("dune"), "stars": .number(4)])
        #expect(outcomes(log) == [.several(2), .order("return"), .order("rate")])
        #expect(session.formPrompts.withLock { $0 }.isEmpty && session.prompts.withLock { $0 }.isEmpty)
        // One that can't be done says so.
        #expect(further(await record(engine.ask("Emma is back and Dune is back"))) == [AskFurtherChanges(next: ["Dune is back"])])

        for (both, next) in [("Emma is back and rate Emma", "rate Emma"), ("Rate Dune and Emma is back", "Emma is back"), ("Rate Dune and Emma", "Rate Emma")] {
            #expect(further(await record(engine.ask(both))) == [AskFurtherChanges(next: [next])], "“\(both)”")
        }
        for whole in ["Emma is back and lend Dune", "Lend Dune and Emma is back", "Emma is back and lend Emma", "Lend Dune and The Hobbit"] {
            let (engine, session, log) = makeSeveral(reading: reading, locale: locale)
            let recording = await record(engine.ask(whole))
            #expect(recording.answer?.text == "Three of them." && further(recording).isEmpty && outcomes(log) == [.skipped(.language)])
            #expect(session.prompts.withLock { $0 }.first?.contains(whole) == true && session.formPrompts.withLock { $0 }.isEmpty)
        }
    }

    /// Every form is asked as it is where this is off, to the letter, and as many
    /// of them: for one order, for a question, and for two changes of which one is
    /// no title.
    @Test(arguments: [
        ("Put Dune down as lent to Sam", [anOrder, picked("lend", "Dune"), filled(#"{"borrower":"Sam"}"#)]),
        ("Who has Dune and Emma?", [aQuestion]),
        ("Simon and Garfunkel, before and after", [aQuestion]),
        ("Lend Dune to Sam and rate Emma 5", [anOrder, picked("lend", "Dune", second: "rate"), filled(#"{"borrower":"Sam"}"#)]),
        ("Emma is back and the history can go", [anOrder, picked("return", "Emma", second: "clear")])
    ] as [(String, [Result<String, any Error>])])
    func noFormIsAskedAnyOtherWay(request: String, forms: [Result<String, any Error>]) async {
        func asked(_ readsSeveral: Bool) async -> (recording: TurnRecording, prompts: [String], fields: [Set<String>], sessions: [String]) {
            let (engine, session, _) = makeSeveral(BookActions(), forms, readsSeveral: readsSeveral)
            let recording = await record(engine.ask(request))
            return (recording, session.formPrompts.withLock { $0 }, session.formFields.withLock { $0 }, session.prompts.withLock { $0 })
        }
        let on = await asked(true), off = await asked(false)
        #expect(on.prompts == off.prompts && on.prompts.count == forms.count)
        #expect(on.fields == off.fields && on.sessions == off.sessions)
        #expect(further(on.recording).isEmpty && self.request(on: on.recording) == self.request(on: off.recording))
        let (answer, other) = (on.recording.answer, off.recording.answer)
        #expect(answer?.text == other?.text && answer?.proposal?.isFirstOfSeveral == other?.proposal?.isFirstOfSeveral)
    }

    /// Nor does a pick have another word in it: what each form says is made of
    /// the actions alone.
    @Test func noFormSaysAnythingElse() {
        let list = BookActions().titledActions
        let (on, off) = (AskChatActions(list, readsTitles: true, readsSeveral: true), AskChatActions(list, readsTitles: true))
        #expect(AskPickWords.kindInstructions(for: on) == AskPickWords.kindInstructions(for: off))
        for afterAsking in [false, true] {
            #expect(AskPickWords.pickInstructions(for: on, afterAsking: afterAsking) == AskPickWords.pickInstructions(for: off, afterAsking: afterAsking))
        }
        #expect(AskPickWords.partInstructions(for: on.parts()) == AskPickWords.partInstructions(for: off.parts()))
    }

    // MARK: - One that can't be done, or isn't clear

    @Test func oneThatCantBeDoneSaysSoAndTheNextIsStillToCome() async {
        let (engine, session, _) = makeSeveral()
        let recording = await record(engine.ask("Dune is back and Emma is back"))
        #expect(recording.answer?.proposal == nil && recording.answer?.text == "Dune isn't lent." && recording.answer?.asksBack == false)
        #expect(further(recording) == [AskFurtherChanges(next: ["Emma is back"])])
        #expect(session.formPrompts.withLock { $0 }.isEmpty)
    }

    /// The second can't be done before the first is, and is told so only at its
    /// turn: by then it can.
    @Test func oneThatTakesTheOtherFirstIsReadAtItsTurn() async {
        let books = BookActions(), (engine, _, _) = makeSeveral(books)
        #expect(request(on: await record(engine.ask("Emma is back and lend Emma"))) == Self.emma)
        #expect(await ask(engine, change: "lend Emma").answer?.text == "Ana has it.")
        books.books[2].borrower = nil
        #expect(await ask(engine, change: "lend Emma").answer?.text == "Lend it to whom?")
    }

    /// One whose thing went in the meantime is read as any request is then.
    @Test func whatIsNoTitleAnyMoreIsTheModels() async {
        let books = BookActions(), (engine, session, _) = makeSeveral(books, [anOrder, picked("return", "Emma")])
        books.books.removeAll { $0.id == "emma" }
        let recording = await ask(engine, change: "Emma is back", before: AskFurtherChanges(next: ["clear the history"]))
        #expect(recording.answer?.proposal == nil && session.formPrompts.withLock { $0 }.count == 2)
    }

    /// The first is what the app's own answer is asked about where it leaves
    /// something to ask, and the others come after that answer.
    @Test func theAppsOwnAnswerIsForTheFirst() async {
        let (engine, _, _) = makeSeveral(answer: AskAnswer(text: "From the app."))
        let recording = await record(engine.ask("Rate Emma and Emma is back"))
        #expect(recording.answer?.text == "From the app." && further(recording) == [AskFurtherChanges(next: ["Emma is back"])])
    }

    /// One that lacks something asks for it, and the next comes after the answer:
    /// the turn that is the answer says so again.
    @Test func whatIsAskedForIsAnsweredFirst() async {
        let (engine, _, _) = makeSeveral()
        let waiting = AskFurtherChanges(next: ["Emma is back"])
        let asked = await record(engine.ask("Rate Emma and Emma is back"))
        #expect(asked.answer?.asksBack == true && asked.answer?.followUps.count == 5 && further(asked) == [waiting])
        let card = await record(engine.ask("4"))
        #expect(request(on: card)?.values == ["book": .text("emma"), "stars": .number(4)] && further(card) == [waiting])
    }

    /// Something else drops what was asked, and the changes that waited for it:
    /// its turn says nothing of them. So do a few changes more, which are their own.
    @Test func somethingElseDropsThoseToCome() async {
        let (engine, _, _) = makeSeveral(BookActions(), [picked("none", kind: "question")])
        _ = await record(engine.ask("Rate Emma and Emma is back"))
        let other = await record(engine.ask("What is lent?"))
        #expect(other.answer?.text == "Three of them." && further(other).isEmpty)

        _ = await record(engine.ask("Rate Emma and Emma is back"))
        let again = await record(engine.ask("The Hobbit is back and clear the history"))
        #expect(request(on: again)?.values == ["book": .text("hobbit")] && further(again) == [AskFurtherChanges(next: ["clear the history"])])
    }

    /// Any words can be the text the app asked for, two titles too.
    @Test func whatAnswersWithATextIsNotTakenApart() async {
        let (engine, _, _) = makeSeveral(BookActions(), [picked("answer", kind: "order"), filled("{}")])
        _ = await record(engine.ask("Lend Dune"))
        let recording = await record(engine.ask("Rate Emma, rate Dune"))
        #expect(further(recording).isEmpty && request(on: recording)?.values["borrower"] == .text("Rate Emma, rate Dune"))
    }

    /// "None of these" of the choice that one change came to asks the session that
    /// change, with the next still after it.
    @Test func noneOfTheseGoesOnToo() async {
        let books = BookActions()
        let (engine, session, _) = makeSeveral(
            books, [anOrder, picked("rate", "Emma"), part(1), again("return", "Emma")], list: books.manyActions
        )
        let waiting = AskFurtherChanges(next: ["The Hobbit is back"])
        let asked = await ask(engine, change: "Four for Emma", before: waiting)
        #expect(asked.answer?.choices?.count == 2)
        let declined = await record(engine.ask(AskOrderLines.none(of: 2)))
        #expect(declined.answer?.text == "Three of them." && further(declined) == [waiting])
        #expect(session.prompts.withLock { $0 }.last?.contains("Four for Emma") == true)
    }

    // MARK: - Stop

    /// Stopped while the app still looks for what it names, nothing is answered,
    /// and the request can be sent again.
    @Test func stopWhileItIsReadStopsTheTurn() async {
        let books = BookActions(), (engine, _, log) = makeSeveral(books), both = "Emma is back and clear the history"
        books.lookup.arm()
        async let stopped = record(engine.ask(both))
        await books.lookup.isReached()
        await engine.stop()
        books.lookup.release()
        let recording = await stopped
        #expect(recording.answer == nil && recording.error is CancellationError && further(recording).isEmpty)
        #expect(outcomes(log).isEmpty)
        let again = await record(engine.ask(both))
        #expect(request(on: again) == Self.emma && further(again).count == 1)
    }
}

#endif
