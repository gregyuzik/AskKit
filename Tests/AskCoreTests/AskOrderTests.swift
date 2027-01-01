#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import FoundationModels
import Synchronization
import Testing
@testable import AskCore

/// An order's way to its card, with the forms the model fills in written out:
/// what is known is offered, and what isn't is said or asked.
@Suite(.hangBackstop) struct AskOrderTests {
    private let books = BookActions()
    /// It stands still, so a form never runs out of its few seconds, however
    /// busy the machine.
    private let clock = TestClock()

    private func desk(_ forms: [String] = [], locale: String = "en_US", on books: BookActions? = nil) -> AskOrderDesk {
        let seam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)])
        seam.session(for: .onDevice).forms.withLock { $0 = forms.map { .success($0) } }
        return AskOrderDesk(
            actions: (books ?? self.books).actions, filler: AskFormFiller(seam: seam, clock: AskClock(clock)), log: FakeLogSink(),
            locale: Locale(identifier: locale), deadline: clock.now + .seconds(45)
        )
    }

    private func take(_ id: String?, _ thing: String = "", _ request: String, forms: [String] = [], locale: String = "en_US") async throws -> AskOrderStep {
        try await desk(forms, locale: locale).take(AskPick(kind: .order(id), thing: thing, isFirstOfSeveral: false), for: id, of: request)
    }

    // MARK: - The thing

    @Test(arguments: [("Emma", "emma"), ("emma", "emma"), ("the book Emma", "emma"), ("hobbit", "hobbit"), ("", "hobbit")])
    func aThingIsFoundByItsWords(words: String, id: String) async throws {
        let step = try await take("return", words, words.isEmpty ? "The Hobbit is back" : "\(words) is back")
        #expect(step.values == ["book": .text(id)])
    }

    /// A name they wrote is the only one looked for. One the model put in its
    /// place, or a thing the last card was about, isn't theirs.
    @Test(arguments: [
        ("Ulysses", "Lend Ulysses to Emma", [String]()), ("Der kleine Hobbit", "The Hobbit is back", ["hobbit"]), ("Emma", "It is back", ["emma"]),
        ("dune", "dune", ["dune"]), ("messiah dune", "messiah dune", ["messiah"]), ("une", "une", []),
        // The last card's, in place of the one they went on to.
        ("Emma", "And The Hobbit too", ["hobbit"]), ("Emma", "and dune messiah too", ["messiah"]), ("The Hobbit", "And Emma too", ["emma"]),
        // A title that is an everyday word is one only as a title is written.
        ("The Hobbit", "emma it, please", ["hobbit"]), ("The Hobbit", "Emma it, please", ["hobbit"])
    ])
    func wordsMatchTheirOwnThingAlone(name: String, request: String, ids: [String]) {
        let things = books.books.map { AskThing($0.id, $0.title) }
        #expect(AskThingWords(name, in: request).matches(among: things).map(\.id) == ids)
    }

    @Test func aNameNothingHasIsSaid() async throws {
        #expect(try await take("return", "Ulysses", "Ulysses is back").said?.contains("Ulysses") == true)
    }

    /// A name they never wrote is the model's own, and isn't said to them.
    @Test func aMadeUpNameIsAskedFor() async throws {
        let question = try #require(try await take("return", "travel bag", "It is back").question)
        #expect(question.need?.name == "book" && question.text == AskOrderLines.which)
    }

    @Test func noNameIsAsked() async throws {
        let question = try #require(try await take("return", "", "It is back").question)
        #expect(question.need?.name == "book" && question.choices.isEmpty)
    }

    @Test func aNameTwoHaveIsTheReadersToChoose() async throws {
        books.books = [.init(id: "a", title: "Dune", year: "1965"), .init(id: "b", title: "Dune", year: "2003"), .init(id: "c", title: "Dune", year: "2003")]
        let desk = desk([#"{"borrower":"Sam"}"#])
        let step = try await desk.take(AskPick(kind: .order("lend"), thing: "Dune", isFirstOfSeveral: false), for: "lend", of: "Lend Dune to Sam")
        let question = try #require(step.question)
        #expect(question.choices.map(\.title) == ["Dune (1965)", "Dune (2003)", "Dune (2003) 2"])
        // The rest of what they said is read once one is chosen.
        #expect(try await desk.take(try #require(question.choice("Dune (2003)")), for: question).values == ["book": .text("b"), "borrower": .text("Sam")])
    }

    /// So it is where they name the one they mean, and each other thing they
    /// asked for is looked for in the request, which named it.
    @Test func theOthersAreStillTheRequests() async throws {
        books.books = [.init(id: "one", title: "Potter One"), .init(id: "two", title: "Potter Two"), .init(id: "emma", title: "Emma")]
        let desk = desk([#"{"book":["Potter","Emma"]}"#])
        let pick = AskPick(kind: .order("delete"), thing: "Potter", isFirstOfSeveral: false)
        let question = try #require(try await desk.take(pick, for: "delete", of: "Delete Potter and Emma").question)
        #expect(question.choices.map(\.title) == ["Potter One", "Potter Two"])
        #expect(try await desk.take("Potter Two", naming: "Potter Two", for: question).values == ["book": .list(["two", "emma"])])
    }

    /// Nothing finds the shelf by words, and the note can go without one.
    @Test func aThingTheActionCanDoWithoutIsNotLookedForInTheNote() async throws {
        let actions = AskChatActions(AskActionList {
            AskAction(
                id: "note", title: "Add a Note", systemImage: "note.text",
                needs: .all(.optional(AskNeed<String>.thing("shelf")), AskNeed<String>.text("note", upTo: 40)), opens: .page
            )
        })
        let seam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)])
        seam.session(for: .onDevice).forms.withLock { $0 = [filled(#"{"note":"buy milk"}"#)] }
        let desk = AskOrderDesk(
            actions: actions, filler: AskFormFiller(seam: seam, clock: AskClock(clock)), log: FakeLogSink(), locale: nil, deadline: clock.now + .seconds(45)
        )
        let step = try await desk.take(AskPick(kind: .order("note"), thing: "milk", isFirstOfSeveral: false), for: "note", of: "Add a note: buy milk")
        #expect(step.values == ["note": .text("buy milk")])
    }

    /// "Is back" is about the one that was lent, where two have the name.
    @Test func whatTheActionRefusesIsNoChoice() async throws {
        books.books = [.init(id: "a", title: "Dune"), .init(id: "b", title: "Dune", borrower: "Ana")]
        #expect(try await take("return", "Dune", "Dune is back").values == ["book": .text("b")])
    }

    @Test func aRefusalIsSaidInPlaceOfACard() async throws {
        #expect(try await take("return", "Dune", "Dune is back").said == "Dune isn't lent.")
        // Known from the thing alone, and before a form is filled in.
        #expect(try await take("lend", "Emma", "Lend Emma to Sam").said == "Ana has it.")
    }

    @Test func manyFitAndFiveAreShown() async throws {
        books.books = (1...7).map { .init(id: "\($0)", title: "Dune \($0)", borrower: "Ana") }
        let question = try #require(try await take("return", "Dune", "Dune is back").question)
        #expect(question.choices.count == 5 && question.text == AskOrderLines.whichOfMany)
    }

    @Test func severalThingsAreOneCardWhereTheActionTakesThem() async throws {
        let step = try await take("delete", "Emma and Dune Messiah", "Delete Emma and Dune Messiah", forms: [#"{"book":["Emma","Dune Messiah"]}"#])
        #expect(step.values == ["book": .list(["emma", "messiah"])])
    }

    @Test func oneOfSeveralThatIsntThereIsSaid() async throws {
        #expect(try await take("delete", "", "Delete Emma and Ulysses", forms: [#"{"book":["Emma","Ulysses"]}"#]).said?.contains("Ulysses") == true)
    }

    /// The form that lists several sees the request alone, and makes one up
    /// for "it", which the pick knew.
    @Test(arguments: [#"{"book":["library"]}"#, #"{"book":[]}"#, "{}"])
    func severalThingsAreThePicksWhereTheFormHasNone(form: String) async throws {
        #expect(try await take("delete", "Dune Messiah", "Delete it", forms: [form]).values == ["book": .list(["messiah"])])
    }

    /// Nor is the verb a name, where the pick knew what "it" is. One the pick
    /// has no thing for either is said to be missing.
    @Test func aVerbIsNoName() async throws {
        #expect(try await take("delete", "Dune Messiah", "Delete it", forms: [#"{"book":["Delete"]}"#]).values == ["book": .list(["messiah"])])
        #expect(try await take("delete", "Ulysses", "Delete Ulysses", forms: [#"{"book":["Ulysses"]}"#]).said?.contains("Ulysses") == true)
    }

    /// Several named in answer to "which one" are all meant, though the pick has
    /// one field for them. Two of one title still have to be told apart.
    @Test func severalNamedInAnAnswerAreAllMeant() async throws {
        let desk = desk(["{}"])
        let question = try #require(try await desk.take(AskPick(kind: .order("delete"), thing: "", isFirstOfSeveral: false), for: "delete", of: "Delete some books").question)
        #expect(try await desk.take("Emma and The Hobbit", naming: "Emma and The Hobbit", for: question).values == ["book": .list(["emma", "hobbit"])])

        books.books += [.init(id: "emma2", title: "Emma")]
        #expect(try await desk.take("Emma", naming: "Emma", for: question).question?.choices.count == 2)
    }

    /// An action that needs two things, with one named: the other is asked for,
    /// and the one named is not looked for among those.
    @Test(arguments: [#"{"shelf":[]}"#, "{}"]) func aThingNamedOnceIsOneThing(form: String) async throws {
        let step = try await shelving([form]).take(
            AskPick(kind: .order("move"), thing: "Dune", isFirstOfSeveral: false), for: "move", of: "Put Dune on a shelf"
        )
        #expect(step.question?.need?.name == "shelf" && step.question?.order?.values == ["book": .text("dune")])
    }

    /// The first thing has to be told apart, and the second, which they named
    /// too, is still known once it has been.
    @Test func whatElseWasNamedOutlivesAQuestion() async throws {
        books.books += [.init(id: "emma2", title: "Emma")]
        let desk = shelving([#"{"books":["Emma"],"shelf":"Attic"}"#])
        let question = try #require(try await desk.take(
            AskPick(kind: .order("box"), thing: "Emma", isFirstOfSeveral: false), for: "box", of: "Box up Emma from the attic"
        ).question)
        #expect(question.need?.name == "books" && question.choices.count == 2)
        #expect(try await desk.take(question.choices[1], for: question).values == ["books": .list(["emma2"]), "shelf": .text("attic")])
    }

    /// The desk of an app with shelves, each of whose actions needs two things.
    private func shelving(_ forms: [String]) -> AskOrderDesk {
        let books = books
        let find: AskAnyNeed.Find = { @MainActor words in words.matches(among: books.books.map { AskThing($0.id, $0.title) }) }
        let shelf = AskNeed<String>.thing("shelf").found { $0.matches(among: [AskThing("attic", "Attic"), AskThing("hall", "Hall")]) }
        let actions = AskChatActions(AskActionList {
            AskAction(
                id: "move", title: "Move", systemImage: "book", needs: .all(AskNeed<String>.thing("book").found(by: find), shelf),
                summary: { "\($0.0) to \($0.1)" }, opens: .page
            )
            AskAction(
                id: "box", title: "Box Up", systemImage: "book",
                needs: .all(AskNeed<[String]>.things("book", named: "books", upTo: 3).found(by: find), .optional(shelf)),
                summary: { "\($0.0) from \($0.1 ?? "anywhere")" }, opens: .page
            )
        })
        let seam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)])
        seam.session(for: .onDevice).forms.withLock { $0 = forms.map { .success($0) } }
        return AskOrderDesk(
            actions: actions, filler: AskFormFiller(seam: seam, clock: AskClock(clock)), log: FakeLogSink(), locale: nil, deadline: clock.now + .seconds(45)
        )
    }

    /// Two titles that differ by an accent are each their own choice.
    @Test func aChoiceIsTheOneItsTitleSays() async throws {
        books.books = [.init(id: "a", title: "Resume", borrower: "Ana"), .init(id: "b", title: "Résumé", borrower: "Leo")]
        let question = try #require(try await take("return", "resume", "resume is back").question)
        #expect(question.choices.map(\.title) == ["Resume", "Résumé"])
        #expect(question.choices.map { question.choice($0.title)?.value } == [.text("a"), .text("b")])
        #expect(question.choice("resume") == nil, "Either of them.")
    }

    // MARK: - The values

    @Test func valuesComeFromOneForm() async throws {
        #expect(try await take("lend", "Dune", "Lend Dune to Sam", forms: [#"{"borrower":"Sam"}"#]).question?.choices.map(\.title) == nil)
        #expect(try await take("lend", "Dune Messiah", "Lend Dune Messiah to Sam", forms: [#"{"borrower":"Sam"}"#]).values
            == ["book": .text("messiah"), "borrower": .text("Sam")])
        #expect(try await take("theme", "", "Go dark", forms: [#"{"theme":"night"}"#]).values == ["theme": .text("night")])
        #expect(try await take("rate", "Emma", "Give Emma 4 stars", forms: [#"{"stars":4}"#]).values?["stars"] == .number(4))
    }

    /// Several of a list come in its order, each once, and what it doesn't have
    /// is passed over.
    @Test func severalOfAListComeFromTheForm() async throws {
        #expect(try await take("shelves", "", "Show poems and art", forms: [#"{"shelves":["poetry","art","poetry"]}"#]).values == ["shelves": .list(["art", "poetry"])])
        #expect(try await take("shelves", "", "Show art and maps", forms: [#"{"shelves":["maps","art"]}"#]).values == ["shelves": .list(["art"])])
        let desk = desk(["{}"])
        let question = try #require(try await desk.take(AskPick(kind: .order("shelves"), thing: "", isFirstOfSeveral: false), for: "shelves", of: "Show shelves").question)
        #expect(question.choices.map(\.title) == ["Art", "Fiction", "Poetry"])
        #expect(try await desk.take(question.choices[1], for: question).values == ["shelves": .list(["fiction"])])
    }

    /// A name nobody said is made up, and is asked for.
    @Test func aTextTheReaderDidntSayIsAskedFor() async throws {
        let question = try #require(try await take("lend", "Dune Messiah", "Lend Dune Messiah", forms: [#"{"borrower":"John"}"#]).question)
        #expect(question.text == "Lend it to whom?")
    }

    /// So is a number: "I want to rate Emma" gives none, and a model that has a
    /// field for one fills it in.
    @Test(arguments: [
        ("I want to rate Emma", "en_US", nil), ("Give Emma 4 stars", "en_US", 4), ("Give Emma four stars", "en_US", 4),
        ("Gib Emma vier Sterne", "de_DE", 4),
        // Read in the device's language and in English, as times are.
        ("Gib Emma vier Sterne", "en_US", nil), ("Emmaに星４つ", "ja_JP", 4), ("Emmaに星四つ", "ja_JP", 4),
        ("Give Emma 14 stars", "en_US", nil), ("أعط Emma ٤ نجوم", "ar", 4)
    ] as [(String, String, Double?)])
    func aNumberTheReaderDidntSayIsAskedFor(request: String, locale: String, number: Double?) async throws {
        let step = try await take("rate", "Emma", request, forms: [#"{"stars":4}"#], locale: locale)
        #expect(step.values?["stars"] == number.map { .number($0) })
        if number == nil { #expect(step.question?.need?.name == "stars") }
    }

    /// A number is the one they wrote, however its thousands are parted, and
    /// whatever its sign.
    @Test(arguments: [
        ("Set it to 1,500", "en_US", 1500), ("Set it to 1,500,000", "en_US", 1_500_000), ("Setz es auf 1.500", "de_DE", 1500),
        ("Mets 1\u{202F}500", "fr_FR", 1500), ("Set it to 1.5", "en_US", 1.5), ("Setz es auf 1,5", "de_DE", 1.5), ("Set it to -5", "en_US", -5)
    ])
    func aNumberTheyWroteIsReadAsTheyWroteIt(said: String, locale: String, number: Double) throws {
        let need = try #require(AskAction(
            id: "goal", title: "Goal", systemImage: "flag", needs: AskNeed<Double>.number("goal", in: -10...2_000_000), opens: .page
        ).needs.first)
        let reader = AskValueReader(locale: Locale(identifier: locale), now: .now, said: said)
        #expect(reader.value(of: need, in: try GeneratedContent(json: #"{"goal":\#(number)}"#)) == .value(.number(number)))
        #expect(reader.value(of: need, in: try GeneratedContent(json: #"{"goal":7}"#)) == .notSaid)
    }

    /// A day filled in with less than they said of it is theirs, with its year.
    /// One with a year of something else's is still the last one or the next.
    @Test(arguments: [
        ("I bought it on May 12 2024", "may 12", "en_US", ["2024-05-12"]), ("am 12. Mai 2024 gekauft", "12. Mai", "de_DE", ["2024-05-12"]),
        ("2024年5月12日に買った", "5月12日", "ja_JP", ["2024-05-12"]), ("the 2019 pressing, bought May 12", "May 12", "en_US", ["2026-05-12", "2027-05-12"])
    ])
    func aDayKeepsTheYearTheyWrote(said: String, words: String, locale: String, days: [String]) throws {
        let need = try #require(AskAction(id: "bought", title: "Bought", systemImage: "cart", needs: AskNeed<AskDay>.day("day"), opens: .page).needs.first)
        let june = try #require(AskTimeWordsTests.date("2026-06-01T16:00:00Z"))
        let reader = AskValueReader(locale: Locale(identifier: locale), now: june, said: said)
        let value = reader.value(of: need, in: try GeneratedContent(json: #"{"day":"\#(words)"}"#))
        if days.count == 1 {
            #expect(value == .value(.text(days[0])))
        } else {
            guard case .unclear(let choices) = value else { Issue.record("\(value)"); return }
            #expect(choices.map(\.value) == days.map { .text($0) })
        }
    }

    /// Asked for, it is what they say, in whatever words.
    @Test func aNumberAskedForIsTakenAtTheModelsWord() async throws {
        let desk = desk([#"{"stars":4}"#, #"{"stars":5}"#])
        let pick = AskPick(kind: .order("rate"), thing: "Emma", isFirstOfSeveral: false)
        let question = try #require(try await desk.take(pick, for: "rate", of: "I want to rate Emma").question)
        #expect(try await desk.take("top marks", naming: "", for: question).values?["stars"] == .number(5))
    }

    @Test func aNumberOutOfRangeIsAskedForAgain() async throws {
        let question = try #require(try await take("rate", "Emma", "Give Emma 9 stars", forms: [#"{"stars":9}"#]).question)
        #expect(question.need?.name == "stars" && question.choices.map(\.title) == ["1", "2", "3", "4", "5"])
    }

    /// Where that is all there is to know, no form is run for it.
    @Test func hoursAndLengthsAreReadByCode() async throws {
        #expect(try await take("quiet", "", "Be quiet from 22:00 to 07:00").values == ["hours": .text("22:00-07:00")])
        #expect(try await take("remind", "", "Remind me in half an hour").values == ["length": .number(1800)])
        #expect(try await take("remind", "", "Erinnere mich in zwei Stunden", locale: "de_DE").values == ["length": .number(7200)])
    }

    /// A form tells which was meant where the request can mean more than one, or
    /// has more orders than this. Its words aren't the reader's: theirs are read.
    @Test func whatCodeIsntSureOfHasAForm() async throws {
        #expect(try await take("remind", "", "Remind me in two or three hours", forms: [#"{"length":"three hours"}"#]).values == ["length": .number(10_800)])
        let desk = desk([#"{"length":"two hours"}"#], locale: "de_DE")
        let pick = AskPick(kind: .order("remind"), thing: "", isFirstOfSeveral: true)
        #expect(try await desk.take(pick, for: "remind", of: "Erinnere mich in zwei Stunden").values == ["length": .number(7200)])
    }

    @Test func aFormThatFailsLeavesTheValuesToAsk() async throws {
        let question = try #require(try await take("rate", "Emma", "Give Emma 4 stars").question)
        #expect(question.need?.name == "stars")
    }

    @Test func anAnswerInWordsIsReadByCodeWhereItCanBe() async throws {
        let desk = desk(["{}"])
        let question = try #require(try await desk.take(AskPick(kind: .order("remind"), thing: "", isFirstOfSeveral: false), for: "remind", of: "Remind me").question)
        #expect(question.text == AskOrderLines.question(for: try #require(question.need)))
        #expect(try await desk.take("in 20 minutes", naming: "", for: question).values == ["length": .number(1200)])
    }

    // MARK: - On or off

    /// A switch, and one that is a thing's, each of them on or off now.
    private static func switches(areOn isOn: Bool) -> AskChatActions {
        let pick = AskSetting(id: "daily_pick", title: "Daily Pick", guide: "one a day", isOn: { isOn }, set: { _ in }).action
        let star = AskAction(
            id: "star", title: "Star", systemImage: "star", needs: .all(AskNeed<String>.thing("book").found { $0.matches(among: [AskThing("dune", "Dune")]) }, .onOff()),
            opens: .page
        ).startingFrom { _ in isOn }
        return AskChatActions(AskActionList { pick; star })
    }

    private func switchDesk(areOn isOn: Bool = false, _ seam: FakeSeam, _ actions: AskChatActions? = nil) -> AskOrderDesk {
        AskOrderDesk(
            actions: actions ?? Self.switches(areOn: isOn), filler: AskFormFiller(seam: seam, clock: AskClock(clock)), log: FakeLogSink(),
            locale: Locale(identifier: "en_US"), deadline: clock.now + .seconds(45)
        )
    }

    /// The card has what was read from the request, whichever way it is now,
    /// and one that is so already says so and which way that is.
    @Test(arguments: [true, false], [true, false]) func aSwitchIsTurnedTheWayThatWasAsked(isOn: Bool, wanted: Bool) async throws {
        for (id, thing, title) in [("daily_pick", "", "Daily Pick"), ("star", "Dune", "Star")] {
            let seam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)])
            seam.session(for: .onDevice).forms.withLock { $0 = [filled(#"{"on":"\#(wanted ? "on" : "off")"}"#), checked(wanted ? AskPickWords.turnOn : AskPickWords.turnOff)] }
            let step = try await switchDesk(areOn: isOn, seam).take(AskPick(kind: .order(id), thing: thing, isFirstOfSeveral: false), for: id, of: "Switch it")
            #expect(step.values?["on"] == (isOn == wanted ? nil : .flag(wanted)))
            #expect(step.said == (isOn == wanted ? "“\(title)” is already \(wanted ? "on" : "off")." : nil))
        }
    }

    /// Which way is read twice, since a form writes one way as readily where it
    /// has it wrong. Where the readings differ both are offered, and nothing is
    /// said of how it is now.
    @Test(arguments: [true, false], [true, false]) func aSwitchReadBothWaysIsTheReadersToChoose(isOn: Bool, first: Bool) async throws {
        for (id, thing) in [("daily_pick", ""), ("star", "Dune")] {
            let seam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)])
            seam.session(for: .onDevice).forms.withLock {
                $0 = [filled(#"{"on":"\#(first ? "on" : "off")"}"#), checked(first ? AskPickWords.turnOff : AskPickWords.turnOn)]
            }
            let desk = switchDesk(areOn: isOn, seam)
            let question = try #require(try await desk.take(AskPick(kind: .order(id), thing: thing, isFirstOfSeveral: false), for: id, of: "Switch it").question)
            #expect(question.need?.name == "on" && question.text == "On or off?" && question.choices.map(\.title) == ["Turn On", "Turn Off"])
            // The one chosen is the one done, with no reading more.
            let prompts = seam.session(for: .onDevice).formPrompts.withLock { $0.count }
            #expect(prompts == 2)
            let step = try await desk.take(question.choices[isOn ? 1 : 0], for: question)
            #expect(step.values?["on"] == .flag(!isOn))
            #expect(seam.session(for: .onDevice).formPrompts.withLock { $0.count } == prompts)
        }
    }

    /// What it reads the second time: the setting, in the app's own words, and
    /// the two ways.
    @Test func theWayIsReadBesideTheSetting() async throws {
        let seam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)])
        seam.session(for: .onDevice).forms.withLock { $0 = [filled(#"{"on":"on"}"#), checked(AskPickWords.turnOn)] }
        let step = try await switchDesk(areOn: false, seam).take(
            AskPick(kind: .order("daily_pick"), thing: "", isFirstOfSeveral: false), for: "daily_pick", of: "I want a pick a day")
        #expect(step.values == ["on": .flag(true)])
        let instructions = try #require(seam.instructionsSeen.withLock { $0 }.last)
        #expect(instructions.contains("one a day (Daily Pick)") && instructions.contains("\nturn_on: ") && instructions.contains("\nturn_off: "))
        #expect(seam.session(for: .onDevice).formPrompts.withLock { Set($0).count } == 1)
    }

    /// One that couldn't be read again says nothing against the first, and one
    /// that wasn't read at all is asked for without another.
    @Test func aWayThatCouldntBeReadAgainStands() async throws {
        for failed: Result<String, any Error> in [.failure(CocoaError(.fileNoSuchFile)), .success("{}")] {
            let seam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)])
            seam.session(for: .onDevice).forms.withLock { $0 = [filled(#"{"on":"on"}"#), failed] }
            let step = try await switchDesk(areOn: false, seam).take(
                AskPick(kind: .order("daily_pick"), thing: "", isFirstOfSeveral: false), for: "daily_pick", of: "Switch it")
            #expect(step.values == ["on": .flag(true)])
        }
        let seam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)])
        seam.session(for: .onDevice).forms.withLock { $0 = [filled("{}"), checked(AskPickWords.turnOn)] }
        let step = try await switchDesk(areOn: false, seam).take(
            AskPick(kind: .order("daily_pick"), thing: "", isFirstOfSeveral: false), for: "daily_pick", of: "Switch it")
        #expect(step.question?.need?.name == "on" && seam.session(for: .onDevice).formPrompts.withLock { $0.count } == 1)
    }

    /// Asked for it in so many words, what they answer isn't asked about again.
    @Test func anAnswerToOnOrOffIsReadOnce() async throws {
        let seam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)])
        seam.session(for: .onDevice).forms.withLock {
            $0 = [filled(#"{"on":"on"}"#), checked(AskPickWords.turnOff), filled(#"{"on":"off"}"#), checked(AskPickWords.turnOn)]
        }
        let desk = switchDesk(areOn: true, seam)
        let question = try #require(try await desk.take(
            AskPick(kind: .order("daily_pick"), thing: "", isFirstOfSeveral: false), for: "daily_pick", of: "Switch it").question)
        #expect(try await desk.take("off, please", naming: "", for: question).values == ["on": .flag(false)])
        #expect(seam.session(for: .onDevice).formPrompts.withLock { $0.count } == 3)
    }

    /// Two ways in one action are told apart by nothing in the second reading,
    /// so they aren't read again.
    @Test func twoSwitchesInOneActionAreReadOnce() async throws {
        let alerts = AskAction(
            id: "alerts", title: "Alerts", systemImage: "bell", needs: .all(.onOff("mail"), .onOff("push")), opens: .page)
        let seam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)])
        seam.session(for: .onDevice).forms.withLock { $0 = [filled(#"{"mail":"on","push":"off"}"#), checked(AskPickWords.turnOff)] }
        let desk = switchDesk(seam, AskChatActions(AskActionList { alerts }))
        let step = try await desk.take(AskPick(kind: .order("alerts"), thing: "", isFirstOfSeveral: false), for: "alerts", of: "Mail and no push")
        #expect(step.values == ["mail": .flag(true), "push": .flag(false)])
    }

    private nonisolated enum Alert: String, CaseIterable, Codable { case due, overdue }

    /// Which of a book's alerts it is about is no change, so it doesn't keep the
    /// chat from saying that the alert is on already.
    @Test(arguments: [true, false]) func aSwitchTwoChoicesSayIsAlreadyOn(isOn: Bool) async throws {
        let alert = AskAction(
            id: "alert", title: "Alert", systemImage: "bell",
            needs: .all(
                AskNeed<String>.thing("book").found { $0.matches(among: [AskThing("dune", "Dune")]) },
                .choice("alert", Alert.allCases) { $0.rawValue }, .onOff()
            ),
            opens: .page
        ).startingFrom { (_: String, _: Alert) in isOn }
        let seam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)])
        seam.session(for: .onDevice).forms.withLock { $0 = [filled(#"{"alert":"overdue","on":"on"}"#)] }
        let step = try await switchDesk(seam, AskChatActions(AskActionList { alert })).take(
            AskPick(kind: .order("alert"), thing: "Dune", isFirstOfSeveral: false), for: "alert", of: "Turn on the overdue alert for Dune")
        #expect(step.said == (isOn ? "“Alert” is already on." : nil))
        #expect((step.values == nil) == isOn)
    }

    // MARK: - What can't be done

    @Test func whatIsntCoveredSaysSo() async throws {
        #expect(try await take("sell", "Dune", "Sell Dune").said == "Selling is done in the shop.")
        for id in ["print", nil] {
            let line = try #require(try await take(id, "Dune", "Print a label for Dune").said)
            #expect(line.contains("Mark as Lent") && line.contains("Rate"))
        }
        // Only what can't be done at all leads to the list of what can.
        #expect(try await take("sell", "Dune", "Sell Dune").leadsToActions)
        #expect(try await take(nil, "", "Fly").leadsToActions)
        #expect(try await !take("undo", "", "Undo that").leadsToActions)
    }

    // MARK: - Undo in words

    /// "Undo that" is a card for the newest change and "undo everything" one
    /// for them all, each named as its own card names it. Nothing is undone
    /// before the reader says yes to it.
    @Test(arguments: [("undo", 1), ("undo_all", 2)])
    func anUndoIsACardThatNamesTheChanges(id: String, count: Int) async throws {
        let changes = [AskProposal(title: "Lend Dune", actionLabel: "Lend"), AskProposal(title: "Rate Emma", actionLabel: "Rate")]
        var desk = desk()
        desk.undoable = changes
        let card = try #require(try await desk.take(AskPick(kind: .order(id), thing: "", isFirstOfSeveral: false), for: id, of: "Undo").card)
        #expect(card.undoes == changes.prefix(count).map(\.id))
        #expect(card.detail == changes.prefix(count).map(\.title).joined(separator: "\n"))
        #expect(card.kind == .perform && card.payload(as: AskActionRequest.self) == nil)
        #expect(books.done.isEmpty)
    }

    /// Nothing left to undo is said. So is where Undo is, to whoever didn't say
    /// what can be undone.
    @Test func anUndoOfNothingSaysSo() async throws {
        var desk = desk()
        for id in ["undo", "undo_all"] {
            let pick = AskPick(kind: .order(id), thing: "", isFirstOfSeveral: false)
            desk.undoable = nil
            #expect(try await desk.take(pick, for: id, of: "Undo that").said == AskOrderLines.undo)
            desk.undoable = []
            #expect(try await desk.take(pick, for: id, of: "Undo that").said == AskOrderLines.nothingToUndo)
        }
    }

    /// No card of an app's own is one for undoing others.
    @Test func noOtherCardUndoesAny() throws {
        #expect(AskProposal(title: "Lend Dune", actionLabel: "Lend").undoes.isEmpty)
        let lookalike = try AskProposal(title: "Lend Dune", actionLabel: "Lend", payload: ["undoes": [UUID()]])
        #expect(lookalike.undoes.isEmpty)
    }

    @Test func theFirstOfSeveralOrdersSaysItIsOne() async throws {
        let step = try await desk().take(AskPick(kind: .order("clear"), thing: "", isFirstOfSeveral: true), for: "clear", of: "Clear it and go dark")
        #expect(step.card?.isFirstOfSeveral == true)
    }

    // MARK: - The list

    @Test func anActionNothingCanFindAThingForIsLeftOut() async throws {
        let list = AskActionList {
            AskAction(id: "open", title: "Open", systemImage: "book", needs: AskNeed<String>.thing("book"), opens: .page)
            AskAction(id: "none", title: "Statistics", systemImage: "chart.bar", needs: .nothing, opens: .page)
        }
        let actions = AskChatActions(list)
        #expect(actions.offerable.map(\.id) == ["none"])
        // The same for the list to choose from, where nothing lists it either.
        #expect(actions.choosable(opens: true).map(\.id) == ["none"])
        // Both, and an id the pick keeps for itself.
        #expect(actions.mistakes.count == 3)
        #expect(books.actions.mistakes.isEmpty)
        // With no words read, that nothing finds it by them is no mistake.
        #expect(AskChatActions(list, readsOrders: .never).mistakes.count == 2)
    }

    /// One nobody uses would leave the reading off without a word.
    @Test func aLanguageThatIsNoneIsAMistake() {
        let list = books.actions.list
        #expect(AskChatActions(list, readsOrders: .in("en", "de-AT", "pt-BR", "zh-Hant", "no")).mistakes.isEmpty)
        #expect(AskChatActions(list, readsOrders: .in("ja", "jp")).mistakes == ["readsOrders names jp, which is no language Foundation knows"])
        for alone in [AskChatActions(list, readsSeveral: true), AskChatActions(list, readsOrders: .never, readsTitles: true, readsSeveral: true)] {
            #expect(alone.mistakes == ["readsSeveral does nothing without readsTitles, or where no order is read (readsOrders)"])
        }
        #expect(AskChatActions(list, readsTitles: true, readsSeveral: true).mistakes.isEmpty)
    }

    // MARK: - What the pick wrote

    @Test func aQuestionIsOneWhateverActionFollows() throws {
        #expect(try read(picked("rate", "Emma", kind: "question")).kind == .question)
        #expect(try read(picked("none")).kind == .order(nil))
        #expect(try read(picked("rate", " Emma ")) == AskPick(kind: .order("rate"), thing: "Emma", isFirstOfSeveral: false))
    }

    /// An answer to what the app asked is one whatever kind it was taken for,
    /// and nothing is where the app asked nothing.
    @Test func anAnswerIsOneOnlyToAQuestion() throws {
        #expect(try read(picked("answer", "the first", kind: "question"), asked: "Which?").kind == .answer)
        #expect(try read(picked("answer", "the first", kind: "question")).kind == .question)
    }

    /// A question says so in its first field, and the pick is read no further.
    /// Asked something, the reader may be answering it, which the second says.
    @Test func aQuestionIsReadNoFurther() throws {
        func isEnough(_ written: String, asked: String? = nil) throws -> Bool {
            try AskPicker(actions: books.actions, asked: asked).form().isEnough(GeneratedContent(json: written))
        }
        #expect(try isEnough(#"{"kind":"question"}"#))
        #expect(try !isEnough(#"{"kind":"order"}"#))
        #expect(try !isEnough(#"{"kind":"question","action":"ans"}"#, asked: "Which?"))
        #expect(try !isEnough(#"{"kind":"question","action":"answer","thing":"Emma"}"#, asked: "Which?"))
        #expect(try isEnough(#"{"kind":"question","action":"none","thing":""}"#, asked: "Which?"))
        #expect(try read(.success(#"{"kind":"question"}"#)).kind == .question)
    }

    /// The same action twice is one order: "delete Jaws and Dune".
    @Test(arguments: [("none", false), ("rate", false), ("lend", true)])
    func aSecondActionIsAnotherOne(second: String, isFirst: Bool) throws {
        #expect(try read(picked("rate", second: second)).isFirstOfSeveral == isFirst)
    }

    /// "Undo it all" comes back as the last change and then every one, and is
    /// every one.
    @Test(arguments: [("undo_all", "undo_all", false), ("none", "undo", false), ("lend", "undo", true)])
    func undoingTheLastAndAllIsAll(second: String, id: String, isFirst: Bool) throws {
        let pick = try read(picked("undo", second: second))
        #expect(pick.kind == .order(id) && pick.isFirstOfSeveral == isFirst)
    }

    private func read(_ form: Result<String, any Error>, asked: String? = nil) throws -> AskPick {
        try AskPicker(actions: books.actions, asked: asked).read(GeneratedContent(json: form.get()))
    }

    /// The pick opens with the reader's locale, as the session does, and the
    /// same for every request.
    @Test func thePickNamesTheReadersLocale() {
        func instructions(_ locale: String) -> String {
            AskPicker(actions: books.actions, asked: nil, locale: Locale(identifier: locale)).instructions
        }
        #expect(instructions("de_DE").hasPrefix("The person's locale is de_DE.\n"))
        #expect(!instructions("en_US").contains("locale"))
    }

    /// Each action is told by its English guide and then by its title, which is
    /// in the reader's language, and by the title alone without a guide.
    @Test func anActionsLineEndsWithItsTitle() {
        let title = "Als verliehen markieren"
        let actions = AskChatActions(AskActionList {
            AskAction(id: "lend", title: title, guide: "mark a book as lent", systemImage: "book", needs: .nothing, summary: { title }, opens: .page)
            AskAction(id: "give", title: title, systemImage: "book", needs: .nothing, summary: { title }, opens: .page)
        })
        let lines = AskPicker(actions: actions, asked: nil).instructions.split(separator: "\n")
        #expect(lines.contains("lend: mark a book as lent (Als verliehen markieren)") && lines.contains("give: Als verliehen markieren"))
    }

    /// The forms themselves are ones the framework takes.
    @Test func everyFormIsASchema() throws {
        #expect(throws: Never.self) { try AskPicker(actions: books.actions, asked: "Which?").form() }
        for action in books.actions.offerable where !action.needs.isEmpty {
            #expect(throws: Never.self) { try AskValueForm(action: action, needs: action.needs).form() }
        }
    }
}

nonisolated extension AskOrderQuestion {
    /// The value it asks for, and the order that needs it.
    var need: AskAnyNeed? { if case .value(let need, _) = subject { need } else { nil } }
    var order: AskOrder? { if case .value(_, let order) = subject { order } else { nil } }
}

nonisolated extension AskOrderStep {
    var card: AskProposal? { if case .card(let card, _) = self { card } else { nil } }
    var values: [String: AskActionValue]? { card?.payload(as: AskActionRequest.self)?.values }
    var question: AskOrderQuestion? { if case .asks(let question) = self { question } else { nil } }
    var leadsToActions: Bool { if case .cannot = self { true } else { false } }
    var said: String? {
        switch self {
        case .says(let line), .cannot(let line): line
        case .unfound(let name): AskOrderLines.notFound(name)
        default: nil
        }
    }
}

#endif
