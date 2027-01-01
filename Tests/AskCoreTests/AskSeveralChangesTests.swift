#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import FoundationModels
import Synchronization
import Testing
@testable import AskCore

/// **One request can ask for a few changes**, where the app says so
/// (`AskChatActions.readsSeveral`): the turn is the first's, and it says which
/// come after it. Nobody asks for those but the screen, once that one is over.
extension AskEngineTests {
    private typealias Forms = [Result<String, any Error>]

    private func makeSeveral(
        _ forms: Forms, readsSeveral: Bool = true, isLong: Bool = false
    ) -> (engine: AskEngine<FakeDomain>, session: FakeSession, log: FakeLogSink) {
        var domain = FakeDomain()
        let books = BookActions()
        domain.chatActions = AskChatActions(isLong ? books.manyActions : books.actions.list, readsSeveral: readsSeveral)
        let (engine, seam, log) = makeEngine(domain: domain, states: [.serving(.onDevice)], warmsBetweenTurns: false)
        let session = seam.session(for: .onDevice)
        session.seeds.withLock { $0 = true }
        session.script(grounded("Three of them."))
        session.forms.withLock { $0 = forms }
        return (engine, session, log)
    }

    private func changes(_ changes: String...) -> Result<String, any Error> {
        let list = changes.map { "\"\($0)\"" }.joined(separator: ",")
        return filled(#"{"count":\#(changes.count),"changes":[\#(list)]}"#)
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

    private static let both = "Lend Dune to Sam and rate Emma five stars."
    private static let dune = AskActionRequest(action: "lend", values: ["book": .text("dune"), "borrower": .text("Sam")])
    private static let emma = AskActionRequest(action: "rate", values: ["book": .text("emma"), "stars": .number(5)])

    /// The forms of `both`, up to the card of its first.
    private func bothForms(_ second: String = "rate") -> Forms {
        [
            anOrder, picked("lend", "Dune", second: second), changes("Lend Dune to Sam.", "rate Emma five stars"),
            picked("lend", "Dune", kind: "order"), filled(#"{"borrower":"Sam"}"#)
        ]
    }

    // MARK: - Two changes

    /// The first's card, and word of the second ahead of it. Asked for, the second
    /// is read as any request, but for what kind it is and how many.
    @Test func eachChangeIsAnOrderOfItsOwn() async throws {
        let (engine, session, log) = makeSeveral(bothForms() + [picked("rate", "Emma", kind: "order", second: "lend"), filled(#"{"stars":5}"#)])
        let first = await record(engine.ask(Self.both))
        #expect(request(on: first) == Self.dune && first.answer?.proposal?.isFirstOfSeveral != true)
        #expect(further(first) == [AskFurtherChanges(next: ["rate Emma five stars"])])
        let order = first.events.compactMap { event -> String? in
            switch event {
            case .furtherChanges: "changes"
            case .answer: "answer"
            default: nil
            }
        }
        #expect(order == ["changes", "answer"])
        #expect(outcomes(log) == [.several(2), .order("lend")])

        let second = await ask(engine, change: "rate Emma five stars")
        #expect(request(on: second) == Self.emma && further(second).isEmpty)
        // Its own pick and its values: neither its kind nor its changes are read.
        #expect(session.formPrompts.withLock { $0 }.count == 7 && outcomes(log).last == .order("rate"))
        #expect(session.prompts.withLock { $0 }.isEmpty)
    }

    /// The first's forms are asked about it alone, and the changes about the
    /// whole.
    @Test func theFirstIsReadAlone() async throws {
        let (engine, session, _) = makeSeveral(bothForms())
        _ = await record(engine.ask(Self.both))
        let prompts = session.formPrompts.withLock { $0 }
        #expect(prompts.count == 5 && prompts.prefix(3).allSatisfy { $0.contains("rate Emma five stars") })
        #expect(prompts.dropFirst(3).allSatisfy { $0.contains("Lend Dune to Sam") && !$0.contains("Emma") })
    }

    /// Three come, and those past them are said to be left out.
    @Test func moreThanThreeAreLeftOut() async throws {
        let request = "Lend Dune to Sam, rate Emma five stars, Emma is back, clear the history and change the theme to night."
        let (engine, _, log) = makeSeveral([
            anOrder, picked("lend", "Dune", second: "rate"),
            changes("Lend Dune to Sam", "rate Emma five stars", "Emma is back", "clear the history", "change the theme to night"),
            picked("lend", "Dune", kind: "order"), filled(#"{"borrower":"Sam"}"#)
        ])
        #expect(further(await record(engine.ask(request))) == [
            AskFurtherChanges(next: ["rate Emma five stars", "Emma is back"], leftOut: ["clear the history", "change the theme to night"])
        ])
        #expect(outcomes(log).first == .several(5))
    }

    // MARK: - Nothing for the others

    /// Off, which it is for an app that says nothing of it, and for one that has
    /// no order read, a request is read as it was.
    @Test func itIsOffUnlessTheAppSaysSo() async throws {
        #expect(!AskChatActions(BookActions().actions.list).readsSeveral)
        let (engine, session, log) = makeSeveral(
            [anOrder, picked("lend", "Dune", second: "rate"), filled(#"{"borrower":"Sam"}"#)], readsSeveral: false
        )
        let recording = await record(engine.ask(Self.both))
        #expect(request(on: recording) == Self.dune && recording.answer?.proposal?.isFirstOfSeveral == true)
        #expect(further(recording).isEmpty && session.formPrompts.withLock { $0 }.count == 3)
        #expect(outcomes(log) == [.order("lend")])
    }

    /// An order for one change, and a question, wait for no form more.
    @Test(arguments: [
        ("Lend Dune to Sam.", [anOrder, picked("lend", "Dune"), filled(#"{"borrower":"Sam"}"#)], 3),
        ("Clear the history.", [anOrder, picked("clear")], 2),
        ("Who has Dune and Emma?", [aQuestion], 1)
    ])
    func whatAsksForOneWaitsForNothing(request: String, forms: [Result<String, any Error>], count: Int) async throws {
        let (engine, session, _) = makeSeveral(forms)
        #expect(further(await record(engine.ask(request))).isEmpty)
        #expect(session.formPrompts.withLock { $0 }.count == count)
    }

    /// Two things an action takes together are on its one card, whatever the pick
    /// says of a second.
    @Test func twoThingsOfOneActionAreOneCard() async throws {
        let (engine, session, _) = makeSeveral([anOrder, picked("delete", "Emma and The Hobbit", second: "delete"), filled(#"{"book":["Emma","The Hobbit"]}"#)])
        let recording = await record(engine.ask("Delete Emma and The Hobbit."))
        #expect(request(on: recording)?.values == ["book": .list(["emma", "hobbit"])] && further(recording).isEmpty)
        #expect(session.formPrompts.withLock { $0 }.count == 3)
    }

    /// Where it takes one, they come after one another: told by what the app
    /// finds, whether or not the pick says it twice.
    @Test(arguments: ["none", "return"]) func twoThingsOfAnActionForOneAreTwoCards(second: String) async throws {
        let (engine, _, _) = makeSeveral([
            anOrder, picked("return", "Emma", second: second), changes("Emma is back", "The Hobbit is back"), picked("return", "Emma", kind: "order")
        ])
        let recording = await record(engine.ask("Emma and The Hobbit are back."))
        #expect(request(on: recording)?.values == ["book": .text("emma")])
        #expect(further(recording) == [AskFurtherChanges(next: ["The Hobbit is back"])])
    }

    /// Where the pick has both for what the order is about, the form has a field for
    /// each and no count: that there are two is known.
    @Test func oneActionOnTwoThingsHasAFieldForEach() async throws {
        let (engine, session, log) = makeSeveral([
            anOrder, picked("return", "Emma and The Hobbit"), filled(#"{"request_1":"Emma is back","request_2":"The Hobbit is back."}"#),
            picked("return", "Emma", kind: "order")
        ])
        let recording = await record(engine.ask("Emma and The Hobbit are back."))
        #expect(request(on: recording)?.values == ["book": .text("emma")])
        #expect(further(recording) == [AskFurtherChanges(next: ["The Hobbit is back"])])
        #expect(outcomes(log).first == .several(2) && session.formPrompts.withLock { $0 }.count == 4)
    }

    /// "Lend Dune to Sam" alone is told for an order before it is picked. As one of
    /// several it isn't, and where the pick takes it for a question it is told now.
    @Test(arguments: [true, false]) func oneTakenForAQuestionIsToldAgain(isAnOrder: Bool) async throws {
        let (engine, session, _) = makeSeveral([
            anOrder, picked("lend", "Dune", second: "rate"), changes("Lend Dune to Sam.", "rate Emma five stars"),
            picked("none", "Dune", kind: "question"), isAnOrder ? anOrder : aQuestion, picked("lend", "Dune"), filled(#"{"borrower":"Sam"}"#)
        ])
        let recording = await record(engine.ask("Lend Dune to Sam and rate Emma five stars."))
        #expect(request(on: recording)?.values == (isAnOrder ? ["book": .text("dune"), "borrower": .text("Sam")] : nil))
        #expect(further(recording) == [AskFurtherChanges(next: ["rate Emma five stars"])])
        #expect(session.forms.withLock { $0?.count } == (isAnOrder ? 0 : 2))
    }

    /// Two things on one card, and another change: the first is the request itself,
    /// whichever way the model split it, so both are still on its card.
    @Test(arguments: [["Delete Emma", "delete The Hobbit", "clear the history"], ["Delete Emma and The Hobbit", "clear the history"], ["Delete Emma", "clear the history"]])
    func whatGoesOnOneCardStaysOnIt(written: [String]) async throws {
        let request = "Delete Emma and The Hobbit, and clear the history."
        let list = written.map { "\"\($0)\"" }.joined(separator: ",")
        let (engine, _, _) = makeSeveral([
            anOrder, picked("delete", "Emma and The Hobbit", second: "clear"), filled(#"{"count":2,"changes":[\#(list)]}"#),
            picked("delete", "Emma and The Hobbit", kind: "order", second: "clear"), filled(#"{"book":["Emma","The Hobbit"]}"#)
        ])
        let recording = await record(engine.ask(request))
        #expect(self.request(on: recording)?.values == ["book": .list(["emma", "hobbit"])])
        #expect(further(recording) == [AskFurtherChanges(next: ["clear the history"])])
    }

    /// A thing the order has no place for is another change, though the action
    /// takes several, or needs none at all.
    @Test(arguments: [
        ("Emma is back, and delete The Hobbit.", picked("delete", "The Hobbit"), ["Emma is back", "delete The Hobbit"]),
        ("Emma is back, and clear the history.", picked("clear"), ["Emma is back", "clear the history"])
    ])
    func aThingThatIsLeftOutIsAnotherChange(request: String, pick: Result<String, any Error>, written: [String]) async throws {
        let (engine, _, _) = makeSeveral([anOrder, pick, changes(written[0], written[1]), picked("return", "Emma", kind: "order")])
        let recording = await record(engine.ask(request))
        #expect(self.request(on: recording)?.values == ["book": .text("emma")])
        #expect(further(recording) == [AskFurtherChanges(next: [written[1]])])
    }

    /// A name that is one of the app's too is the value it was said for, where the
    /// action takes a text.
    @Test func aNameTheActionTakesIsNotAnotherChange() async throws {
        var domain = FakeDomain()
        let people = [AskThing("sam", "Sam")]
        domain.chatActions = AskChatActions(AskActionList {
            BookActions().actions.list.actions
            AskAction(
                id: "show", title: "Show Borrower", systemImage: "person", needs: AskNeed<String>.thing("person").found { _ in people }, opens: .page
            )
        }, readsSeveral: true)
        let (engine, seam, _) = makeEngine(domain: domain, states: [.serving(.onDevice)], warmsBetweenTurns: false)
        let session = seam.session(for: .onDevice)
        session.forms.withLock { $0 = [anOrder, picked("lend", "Dune"), filled(#"{"borrower":"Sam"}"#)] }
        #expect(request(on: await record(engine.ask("Lend Dune to Sam."))) == Self.dune)
        #expect(session.formPrompts.withLock { $0 }.count == 3)
    }

    /// The same action twice, for a second thing that goes on the one card, or for a
    /// text that has two things in it, is one order.
    @Test(arguments: [
        ("Delete Emma and also The Hobbit.", picked("delete", "Emma", second: "delete"), #"{"book":["Emma","The Hobbit"]}"#),
        ("Lend Dune to Ana and then to Leo.", picked("lend", "Dune", second: "lend"), #"{"borrower":"Ana and then to Leo"}"#)
    ])
    func twiceIsOnceWhereOneCardHasBoth(request: String, pick: Result<String, any Error>, values: String) async throws {
        let (engine, session, _) = makeSeveral([anOrder, pick, filled(values)])
        let recording = await record(engine.ask(request))
        #expect(further(recording).isEmpty && recording.answer?.proposal?.isFirstOfSeveral != true && self.request(on: recording) != nil)
        #expect(session.formPrompts.withLock { $0 }.count == 3)
    }

    /// Two readings that differ can each have one of two changes. Where it is one,
    /// the reader chooses as they would have.
    @Test(arguments: [true, false]) func twoReadingsThatDifferAreAReasonToAsk(isTwo: Bool) async throws {
        let written = isTwo ? ["clear the history", "remove the theme"] : ["Clear the history and remove the theme"]
        let list = written.map { "\"\($0)\"" }.joined(separator: ",")
        let (engine, session, log) = makeSeveral(
            [anOrder, picked("clear"), part(3), again("more_1"), filled(#"{"changes":[\#(list)]}"#)]
                + (isTwo ? [picked("clear", kind: "order"), part(2), again("clear")] : [again("more_2")]), isLong: true
        )
        let recording = await record(engine.ask("Clear the history and remove the theme."))
        #expect(further(recording) == (isTwo ? [AskFurtherChanges(next: ["remove the theme"])] : []))
        #expect((recording.answer?.choices == nil) == isTwo && outcomes(log).first == (isTwo ? .several(2) : .unsure(["clear", "more_1", "more_2"])))
        #expect(session.formPrompts.withLock { $0 }.count == (isTwo ? 8 : 6))
    }

    /// One title that holds another names one thing.
    @Test func aTitleInsideAnotherIsOneThing() async throws {
        let (engine, session, _) = makeSeveral([anOrder, picked("lend", "Dune Messiah"), filled(#"{"borrower":"Sam"}"#)])
        #expect(further(await record(engine.ask("Lend Dune Messiah to Sam."))).isEmpty)
        #expect(session.formPrompts.withLock { $0 }.count == 3)
    }

    // MARK: - What the model writes of them

    /// One change, one said twice, one that nobody asked for, none, and a form
    /// that fails: the request is read as it always was.
    @Test(arguments: [
        filled(#"{"changes":["Lend Dune to Sam and rate Emma five stars"]}"#), filled(#"{"changes":["Lend Dune to Sam","lend dune to Sam."]}"#),
        filled(#"{"changes":["Lend Dune to Sam","Buy a boat tomorrow morning"]}"#), filled(#"{"changes":[]}"#), filled("{}"),
        .failure(AskTokenCapReached.fillCap), .failure(URLError(.badServerResponse))
    ] as [Result<String, any Error>])
    func whatIsNotSeveralIsReadAsItWas(written: Result<String, any Error>) async throws {
        let (engine, _, log) = makeSeveral([anOrder, picked("lend", "Dune", second: "rate"), written, filled(#"{"borrower":"Sam"}"#)])
        let recording = await record(engine.ask(Self.both))
        #expect(request(on: recording) == Self.dune && recording.answer?.proposal?.isFirstOfSeveral == true)
        #expect(further(recording).isEmpty && outcomes(log) == [.order("lend")])
    }

    /// In a script that sets no words apart, and with a verb in another form.
    @Test(arguments: [
        ("デューンをサムに貸してエマに星5つを付けて", ["デューンをサムに貸す", "エマに星5つを付ける"]),
        ("Verleihe Dune an Sam und bewerte Emma mit fünf Sternen", ["Dune an Sam verleihen", "Emma mit fünf Sternen bewerten"])
    ])
    func aChangeIsSaidInTheReadersWords(request: String, written: [String]) {
        #expect(AskChangesForm().read(written, of: request) == .several(written))
        #expect(AskChangesForm().read([written[0], "買い物をする", "Buy milk"], of: request) == .unclear)
    }

    /// One that has nothing of a thing the request names was lost on the way, and
    /// one about two things, where an order is for one, was never taken apart. A
    /// title that is an everyday word is missed only where it is written as one.
    @Test(arguments: [
        ("Emma is back and lend Go", ["Emma is back", "lend it"], false, false),
        ("Emma and Go are back", ["Emma and Go are back", "Emma is back"], false, true),
        ("Emma and Go are back", ["Emma is back", "Go is back"], true, true),
        ("Go ahead, Emma is back and clear it", ["Emma is back", "clear it"], true, false),
        // A long title is no cover for what nobody said.
        ("And Then There Were None and Go are back", ["What is And Then There Were None about", "Go is back"], false, true)
    ])
    func eachThingIsInAChangeOfItsOwn(request: String, written: [String], isRight: Bool, titled: Bool) {
        let things = AskMatching.named(in: request, among: [AskThing("none", "And Then There Were None"), AskThing("emma", "Emma"), AskThing("go", "Go")])
        let form = AskChangesForm(named: AskOrderDesk.NamedThings(things: things, single: things))
        #expect(form.read(written, of: request) == (isRight ? .several(written) : .unclear))
        // In the order they were asked for, whichever the model wrote first.
        if isRight { #expect(form.read(written.reversed(), of: request) == .several(titled ? written : written.reversed())) }
    }

    // MARK: - One that isn't a card

    /// A change about something that isn't there, or that is no order, has its say
    /// in its turn, and the next is still to come.
    @Test func oneThatCantBeDoneStillHasTheNextAfterIt() async throws {
        let (engine, _, _) = makeSeveral([
            anOrder, picked("lend", "Ulysses", second: "rate"), changes("Lend Ulysses to Sam", "rate Emma five stars"),
            picked("lend", "Ulysses", kind: "order"), filled(#"{"borrower":"Sam"}"#)
        ])
        let recording = await record(engine.ask("Lend Ulysses to Sam and rate Emma five stars."))
        #expect(recording.answer?.proposal == nil && recording.answer?.text.contains("Ulysses") == true)
        #expect(recording.answer?.asksBack == false && further(recording) == [AskFurtherChanges(next: ["rate Emma five stars"])])
    }

    @Test func oneThatIsAQuestionIsTheSessions() async throws {
        let (engine, _, log) = makeSeveral([picked("none", kind: "question"), aQuestion])
        let recording = await ask(engine, change: "how many are lent", before: AskFurtherChanges(next: ["Emma is back"]))
        #expect(recording.answer?.text == "Three of them." && outcomes(log) == [.question])
    }

    /// "Rate Emma, and note that the cover is torn": written out alone, the second
    /// has lost what it is about, and there is no cover among the books. It is about
    /// the one before, where the name nothing has is a part of the text, and not
    /// where they asked for something by it.
    @Test(arguments: [
        ("note that the cover is torn", picked("note", "cover", kind: "order"), #"{"note":"the cover is torn"}"#, true),
        ("lend Ulysses to Sam", picked("lend", "Ulysses", kind: "order"), #"{"borrower":"Sam"}"#, false)
    ])
    func whatLostItsThingIsAboutTheOneBefore(change: String, pick: Result<String, any Error>, values: String, isAboutEmma: Bool) async throws {
        var domain = FakeDomain()
        let books = BookActions()
        domain.chatActions = AskChatActions(AskActionList {
            books.actions.list.actions
            books.action("note", "Add a Note", needs: .all(books.book, .text("note", upTo: 200))) { "Note on \($0.0): \($0.1)" }
        }, readsSeveral: true)
        let (engine, seam, _) = makeEngine(domain: domain, states: [.serving(.onDevice)], warmsBetweenTurns: false)
        seam.session(for: .onDevice).forms.withLock {
            $0 = [
                anOrder, picked("rate", "Emma", second: "note"), changes("Rate Emma five stars", change), picked("rate", "Emma", kind: "order"),
                filled(#"{"stars":5}"#), pick, filled(values)
            ]
        }
        #expect(request(on: await record(engine.ask("Rate Emma five stars and \(change)"))) == Self.emma)
        let second = await ask(engine, change: change)
        #expect(request(on: second)?.values == (isAboutEmma ? ["book": .text("emma"), "note": .text("the cover is torn")] : nil))
        #expect((second.answer?.text.contains("Ulysses") == true) != isAboutEmma)
    }

    /// One that lacks something asks for it, and the next comes after the answer:
    /// the turn that is the answer says so again.
    @Test func whatIsAskedForIsAnsweredFirst() async throws {
        let (engine, _, _) = makeSeveral([
            anOrder, picked("rate", "Emma", second: "return"), changes("Rate Emma", "The Hobbit is back"),
            picked("rate", "Emma", kind: "order"), filled("{}"), filled("{}")
        ])
        let waiting = AskFurtherChanges(next: ["The Hobbit is back"])
        let asked = await record(engine.ask("Rate Emma, and The Hobbit is back."))
        #expect(asked.answer?.asksBack == true && asked.answer?.followUps.count == 5 && further(asked) == [waiting])
        let card = await record(engine.ask("4"))
        #expect(request(on: card)?.values == ["book": .text("emma"), "stars": .number(4)])
        #expect(further(card) == [waiting])
    }

    /// Something else drops what was asked, and the changes that waited for it:
    /// its turn says nothing of them.
    @Test func somethingElseDropsThoseToCome() async throws {
        let (engine, _, _) = makeSeveral([
            anOrder, picked("rate", "Emma", second: "return"), changes("Rate Emma", "The Hobbit is back"),
            picked("rate", "Emma", kind: "order"), filled("{}"), picked("none", kind: "question")
        ])
        _ = await record(engine.ask("Rate Emma, and The Hobbit is back."))
        let other = await record(engine.ask("What is lent?"))
        #expect(other.answer?.text == "Three of them." && further(other).isEmpty)
    }

    /// "None of these" of the choice that one change came to asks the session that
    /// change, with the next still after it. So does the whole sent again, which
    /// was no answer to it either.
    @Test(arguments: [AskOrderLines.none(of: 2), "Four for Emma, and The Hobbit is back."])
    func noneOfTheseGoesOnToo(reply: String) async throws {
        let (engine, session, _) = makeSeveral([
            anOrder, picked("rate", "Emma", second: "return"), changes("Four for Emma", "The Hobbit is back"),
            picked("rate", "Emma", kind: "order"), part(1), again("return", "Emma")
        ], isLong: true)
        let asked = await record(engine.ask("Four for Emma, and The Hobbit is back."))
        #expect(asked.answer?.choices?.count == 2)
        let declined = await record(engine.ask(reply))
        #expect(declined.answer?.text == "Three of them." && further(declined) == [AskFurtherChanges(next: ["The Hobbit is back"])])
        #expect(session.prompts.withLock { $0 }.last?.contains("Four for Emma") == true)
    }

    // MARK: - Stop

    /// Stopped while the changes are written out, or as the first is read, nothing
    /// is answered, and the request can be sent again.
    @Test(arguments: [2, 3]) func stopBetweenThePartsStopsTheTurn(forms: Int) async throws {
        let (engine, session, _) = makeSeveral(bothForms())
        session.formHold.arm()
        async let stopped = record(engine.ask(Self.both))
        await session.formHold.isReached()
        for _ in 0..<forms {
            session.formHold.release(holdingTheNext: true)
            await session.formHold.isReached()
        }
        await engine.stop()
        let recording = await stopped
        #expect(recording.answer == nil && recording.error is CancellationError)
        #expect(further(recording).count == (forms == 2 ? 0 : 1))
        session.formHold.release()
        session.forms.withLock { $0 = bothForms() }
        #expect(request(on: await record(engine.ask(Self.both))) == Self.dune)
    }
}

#endif
