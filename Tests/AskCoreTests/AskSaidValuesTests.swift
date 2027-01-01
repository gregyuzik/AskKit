#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import FoundationModels
import Synchronization
import Testing
@testable import AskCore

/// What counts as said of a value, with the forms the model fills in written
/// out: a text that is a value and not the sentence round it, one of a list that
/// was asked for, and a value taken away only where they asked for that.
@Suite(.hangBackstop) struct AskSaidValuesTests {
    private nonisolated enum Layout: String, CaseIterable { case grid, list }
    private nonisolated enum Mood: String, CaseIterable { case calm, loud, odd }

    private nonisolated static func action<Input: Sendable>(_ id: String, _ needs: AskNeed<Input>) -> AskAction<Input, Never> {
        AskAction(id: id, title: id.capitalized, guide: "\(id) a book", systemImage: "book", needs: needs, opens: .page)
    }

    private nonisolated static let book = AskNeed<String>.thing("book").found { words in
        words.matches(among: [AskThing("dune", "Dune"), AskThing("emma", "Emma")])
    }

    private nonisolated static let price = AskNeed<Int?>.optional(.number("price", in: 1...100), clearsWhenLeftOut: true)
    private nonisolated static let shop = AskNeed<String?>.optional(.line("shop", naming: "shop"), clearsWhenLeftOut: true)

    /// Dune has three stars and a shop now, and Emma nothing.
    private nonisolated static let actions = AskChatActions(AskActionList {
        action("lend", .all(book, .line("borrower", naming: "person").asking("To whom?")))
        action("rename", .all(book, .line("title", upTo: 100)))
        action("note", .all(book, .text("note")))
        action("stars", .all(book, .optional(.number("stars", in: 1...5), clearsWhenLeftOut: true)))
        action("rate", .all(book, .optional(.number("stars", in: 1...5))))
        action("place", .all(book, .optional(.line("place", naming: "place"), clearsWhenLeftOut: true).asking("Where is it?")))
        action("moods", .all(book, .optional(.choices("moods", Mood.allCases) { $0.rawValue.capitalized }, clearsWhenLeftOut: true)))
        action("bought", .all(book, .number("price", in: 1...100), .optional(.line("shop", naming: "shop"), clearsWhenLeftOut: true)))
            .startingFrom { id in id == "dune" ? (9, "Hansen's") : nil }
        action("paid", .all(book, .number("price", in: 1...100), .optional(.line("shop", naming: "shop"), clearsWhenLeftOut: true)))
        action("receipt", .all(book, price, shop)).startingFrom { _ in (9, "Hansen's") }
        action("receipt_shop_first", .all(book, shop, price)).startingFrom { _ in ("Hansen's", 9) }
        action("reminder", .all(book, .onOff("on"), .optional(.line("words"), clearsWhenLeftOut: true))).startingFrom { _ in (true, "Bring it back") }
        action("gift", .all(book, .line("borrower", naming: "person"), .optional(.choice("layout", Layout.allCases) { $0.rawValue.capitalized })))
        action("library", .optional(.choice("layout", Layout.allCases) { $0.rawValue.capitalized }))
        action("theme", .choice("layout", Layout.allCases) { $0.rawValue.capitalized })
        action("tag", .all(book, .choices("moods", Mood.allCases) { $0.rawValue.capitalized }))
    })

    private let clock = TestClock()

    /// A desk whose forms come to `forms`, in order, and then fail.
    private func desk(_ forms: [String], _ actions: AskChatActions = Self.actions) -> (desk: AskOrderDesk, session: FakeSession, seam: FakeSeam) {
        let seam = FakeSeam(status: AskModelStatus(), states: [.serving(.onDevice)]), session = seam.session(for: .onDevice)
        session.forms.withLock { $0 = forms.map { .success($0) } }
        let desk = AskOrderDesk(
            actions: actions, filler: AskFormFiller(seam: seam, clock: AskClock(clock)), log: FakeLogSink(),
            locale: Locale(identifier: "en_US"), deadline: clock.now + .seconds(45)
        )
        return (desk, session, seam)
    }

    private func take(_ id: String, _ thing: String, _ request: String, _ forms: [String]) async throws -> (step: AskOrderStep, forms: Int) {
        let (desk, session, _) = desk(forms)
        let step = try await desk.take(AskPick(kind: .order(id), thing: thing, isFirstOfSeveral: false), for: id, of: request)
        return (step, session.formPrompts.withLock { $0 }.count)
    }

    // MARK: - A text

    /// The sentence it was said in, its thing's name, or the whole request is no
    /// borrower: what it is is asked.
    @Test(arguments: [
        ("Chloé has Dune right now", "Chloé has Dune right now"), ("Dune is with Chloé, note that", "Dune is with Chloé"), ("Lend Dune", "Dune"),
        ("Lend Dune", "dune"), ("Leo has it", "Leo has it.")
    ])
    func aSentenceIsNoName(request: String, text: String) async throws {
        let thing = request.contains("Dune") ? "Dune" : "Emma"
        let (step, _) = try await take("lend", thing, request, [#"{"borrower":"\#(text)"}"#])
        #expect(step.question?.text == "To whom?" && step.values == nil)
    }

    /// A name said beside the thing's is a value, with that in it or without.
    @Test(arguments: [
        ("lend", "Chloé has Dune right now", #"{"borrower":"Chloé"}"#, "Chloé"),
        ("rename", "Rename Dune to Dune Messiah", #"{"title":"Dune Messiah"}"#, "Dune Messiah"),
        ("rename", "Dune is really called The Dune Book", #"{"title":"The Dune Book"}"#, "The Dune Book"),
        // A note can have the book's name in it, and be all they wrote.
        ("note", "Dune was a gift from my sister", #"{"note":"Dune was a gift from my sister"}"#, "Dune was a gift from my sister")
    ])
    func whatIsSaidBesideTheNameIsAValue(id: String, request: String, form: String, text: String) async throws {
        let values = try await take(id, "Dune", request, [form]).step.values
        #expect(values?.filter { $0.key != "book" }.map(\.value) == [.text(text)])
    }

    /// But not the name alone.
    @Test func aNameIsNoNote() async throws {
        #expect(try await take("note", "Dune", "Write a note on Dune", [#"{"note":"Dune"}"#]).step.question?.need?.name == "note")
    }

    /// Asked for it, they can answer in a sentence, which is theirs to put right
    /// on the card.
    @Test func anAnswerIsTakenAsItIs() async throws {
        let (desk, _, _) = desk(["{}", "{}"])
        let question = try #require(
            try await desk.take(AskPick(kind: .order("lend"), thing: "Dune", isFirstOfSeveral: false), for: "lend", of: "Lend Dune").question)
        #expect(try await desk.take("Dune is for Ana", naming: "", for: question).values?["borrower"] == .text("Dune is for Ana"))
    }

    /// A text that names a kind of thing is asked for as one, and the rest as
    /// before, to the letter.
    @Test func aKindIsInTheWords() {
        func guide(_ need: AskNeed<String>) -> String? { need.parts.first.map(AskPickWords.guide(for:)) }
        #expect(guide(.line("borrower", naming: "person")) == "The person (borrower), as they named it. Only if they say it.")
        #expect(guide(.line("shop", naming: "shop")) == "The shop, as they named it. Only if they say it.")
        #expect(guide(.line("borrower")) == "The borrower, in their words. Only if they say it.")
        #expect(guide(.text("borrower")) == "The borrower, in their words. Only if they say it.")
    }

    // MARK: - One of a list

    /// Said by its title it is taken, with no more forms. Otherwise one more, of
    /// nothing else, has to have it too, and where that fails it wasn't said.
    @Test(arguments: [
        ("Show the library as a list", [#"{"layout":"list"}"#], AskActionValue.text("list"), 1),
        ("Show the library in rows", [#"{"layout":"list"}"#, #"{"action":"list"}"#], .text("list"), 2),
        ("Show the library", [#"{"layout":"grid"}"#, #"{"action":"none"}"#], nil, 2),
        ("Show the library", [#"{"layout":"grid"}"#, #"{"action":"list"}"#], nil, 2), ("Show the library", [#"{"layout":"grid"}"#], nil, 2),
        ("Show the library", ["{}"], nil, 1)
    ] as [(String, [String], AskActionValue?, Int)])
    func oneOfAListIsToldTwice(request: String, forms: [String], value: AskActionValue?, count: Int) async throws {
        let (step, asked) = try await take("library", "", request, forms)
        #expect(step.values == value.map { ["layout": $0] } ?? [:] && asked == count)
    }

    /// One that the action can't do without is told so too, and asked for with
    /// what there is to choose where it wasn't said. Only where the second form
    /// can't be made does the first stand, for the card to show.
    @Test(arguments: [
        ("Show books as a list", [#"{"layout":"list"}"#], AskActionValue.text("list"), 1),
        ("Show books in rows", [#"{"layout":"list"}"#, #"{"action":"list"}"#], .text("list"), 2),
        ("Can I change the layout?", [#"{"layout":"grid"}"#, #"{"action":"none"}"#], nil, 2),
        ("Can I change the layout?", [#"{"layout":"grid"}"#, #"{"action":"list"}"#], nil, 2),
        ("Show books in rows", [#"{"layout":"list"}"#], .text("list"), 2), ("Can I change the layout?", ["{}"], nil, 1)
    ] as [(String, [String], AskActionValue?, Int)])
    func oneThatIsNeededIsToldTwice(request: String, forms: [String], value: AskActionValue?, count: Int) async throws {
        let (step, asked) = try await take("theme", "", request, forms)
        #expect(step.values == value.map { ["layout": $0] } && asked == count)
        if value == nil { #expect(step.question?.choices.map(\.title) == ["Grid", "List"]) }
    }

    /// Asked for it, whatever they answer is taken for it, by one form.
    @Test func theAnswerToWhichIsToldOnce() async throws {
        let (desk, session, _) = desk([#"{"layout":"grid"}"#, #"{"action":"none"}"#, #"{"layout":"list"}"#])
        let question = try #require(
            try await desk.take(AskPick(kind: .order("theme"), thing: "", isFirstOfSeveral: false), for: "theme", of: "Can I change the layout?").question)
        #expect(try await desk.take("the one in rows", naming: "", for: question).values == ["layout": .text("list")])
        #expect(session.formPrompts.withLock { $0 }.count == 3)
    }

    /// Several that are needed are told as several that can be left out.
    @Test(arguments: [
        ("Tag Emma for a party", [#"{"moods":["loud"]}"#, #"{"action":"loud"}"#], AskActionValue.list(["loud"]), 2),
        ("Tag Emma", [#"{"moods":["loud"]}"#, #"{"action":"none"}"#], nil, 2), ("Tag Emma", [#"{"moods":["calm","loud","odd"]}"#], nil, 1)
    ] as [(String, [String], AskActionValue?, Int)])
    func severalThatAreNeededAreToldTwice(request: String, forms: [String], value: AskActionValue?, count: Int) async throws {
        let (step, asked) = try await take("tag", "Emma", request, forms)
        #expect(step.values?["moods"] == value && asked == count && (step.question?.need?.name == "moods") == (value == nil))
    }

    /// Of several too, and all of the list is what a form writes of none.
    @Test(arguments: [
        ("Emma is for loud and odd evenings", [#"{"moods":["loud","odd"]}"#], AskActionValue.list(["loud", "odd"]), 1),
        ("Emma is for a party", [#"{"moods":["loud"]}"#, #"{"action":"loud"}"#], .list(["loud"]), 2),
        ("Change the moods of Emma", [#"{"moods":["calm","loud","odd"]}"#, #"{"action":"change"}"#], nil, 2)
    ] as [(String, [String], AskActionValue?, Int)])
    func severalOfAListAreToldTwice(request: String, forms: [String], value: AskActionValue?, count: Int) async throws {
        let (step, asked) = try await take("moods", "Emma", request, forms)
        #expect(step.values?["moods"] == value && asked == count)
        if value == nil { #expect(step.question?.need?.name == "moods") }
    }

    /// Said in the answer to a question, in other words than its title, it is
    /// told from that answer too.
    @Test func itCanBeSaidInAnAnswer() async throws {
        let (desk, session, _) = desk(["{}", #"{"borrower":"Ana","layout":"list"}"#, #"{"action":"list"}"#])
        let question = try #require(
            try await desk.take(AskPick(kind: .order("gift"), thing: "Dune", isFirstOfSeveral: false), for: "gift", of: "Lend Dune").question)
        let step = try await desk.take("Ana, in rows", naming: "", for: question)
        #expect(step.values == ["book": .text("dune"), "borrower": .text("Ana"), "layout": .text("list")])
        #expect(session.formPrompts.withLock { $0.last?.contains("Ana, in rows") } == true)
    }

    /// The words of that form name what there is to choose, and none of it first.
    @Test func theSecondFormIsOfNothingElse() async throws {
        let (desk, _, seam) = desk([#"{"layout":"grid"}"#, #"{"action":"none"}"#])
        _ = try await desk.take(AskPick(kind: .order("library"), thing: "", isFirstOfSeveral: false), for: "library", of: "Show the library")
        let words = seam.instructionsSeen.withLock { $0.last ?? "" }
        #expect(words.hasSuffix("""
        The person asks the app for this: library a book.

        Say which layout they ask for.

        none: they don't say which layout
        grid: Grid
        list: List
        """))
    }

    // MARK: - Taken away when it is left out

    /// What was said is its value. With none said it is left out where they want
    /// it taken away, and asked for where they don't, or where that can't be told.
    @Test(arguments: [
        ("Give Dune 4 stars", [#"{"stars":4}"#], ["book": .text("dune"), "stars": .number(4)], 1),
        ("Take the stars off Dune", [#"{"stars":1}"#, #"{"action":"take_away"}"#], ["book": .text("dune")], 2),
        ("Change the stars of Dune", [#"{"stars":1}"#, #"{"action":"change"}"#], nil, 2), ("Change the stars of Dune", ["{}"], nil, 2)
    ] as [(String, [String], [String: AskActionValue]?, Int)])
    func aValueIsTakenAwayOnlyWhereTheySaySo(request: String, forms: [String], values: [String: AskActionValue]?, count: Int) async throws {
        let (step, asked) = try await take("stars", "Dune", request, forms)
        #expect(step.values == values && asked == count)
        #expect((step.question?.need?.name == "stars") == (values == nil))
    }

    /// One that is only left out is as it was: a card without it, by one form.
    @Test func aValueThatIsLeftOutIsNotAskedFor() async throws {
        let (step, asked) = try await take("rate", "Dune", "Rate Dune", ["{}"])
        #expect(step.values == ["book": .text("dune")] && asked == 1)
    }

    /// Asked for it, "none, take it away" is an answer, and no text.
    @Test(arguments: [("take_away", AskActionValue?.none), ("change", .text("nowhere any more"))]) func itCanBeTheAnswer(way: String, value: AskActionValue?) async throws {
        let (desk, session, _) = desk(["{}", #"{"action":"change"}"#, "{}", #"{"action":"\#(way)"}"#])
        let question = try #require(
            try await desk.take(AskPick(kind: .order("place"), thing: "Dune", isFirstOfSeveral: false), for: "place", of: "Correct where Dune is").question)
        #expect(question.text == "Where is it?")
        let values = try #require(try await desk.take("nowhere any more", naming: "", for: question).values)
        #expect(values["book"] == .text("dune") && values["place"] == value)
        #expect(session.formPrompts.withLock { $0 }.count == 4)
    }

    /// Where they said something else of the thing, what is there stays, and
    /// with nothing there, there is nothing to ask or to take away. An app that
    /// doesn't say what is there has it asked for.
    @Test(arguments: [
        ("bought", "Dune", [#"{"price":12}"#, #"{"action":"change"}"#], AskActionValue.text("Hansen's"), 2),
        ("bought", "Dune", [#"{"price":12}"#, #"{"action":"take_away"}"#], nil, 2), ("bought", "Emma", [#"{"price":12}"#], nil, 1),
        ("paid", "Dune", [#"{"price":12}"#, #"{"action":"change"}"#], nil, 2)
    ] as [(String, String, [String], AskActionValue?, Int)])
    func whatIsThereStays(id: String, thing: String, forms: [String], shop: AskActionValue?, count: Int) async throws {
        let (step, asked) = try await take(id, thing, "\(thing) was 12", forms)
        #expect(asked == count)
        guard id == "bought" else {
            #expect(step.question?.need?.name == "shop")
            return
        }
        #expect(step.values?["price"] == .number(12) && step.values?["shop"] == shop && step.question == nil)
    }

    /// One of two to take away says something of the thing, so the other stays,
    /// whichever the action has first.
    @Test(arguments: [("receipt", ["take_away", "change"]), ("receipt_shop_first", ["change", "take_away"])])
    func takingOneAwayLeavesTheOther(id: String, ways: [String]) async throws {
        let (step, asked) = try await take(id, "Dune", "Take the price off Dune", ["{}"] + ways.map { #"{"action":"\#($0)"}"# })
        #expect(step.values == ["book": .text("dune"), "shop": .text("Hansen's")] && step.question == nil && asked == 3)
    }

    /// A switch that is so already is no reason to leave there what is to go.
    @Test func whatIsToGoIsAChangeBesideASwitch() async throws {
        let forms = [#"{"on":"on"}"#, #"{"action":"turn_on"}"#, #"{"action":"take_away"}"#]
        let (step, asked) = try await take("reminder", "Dune", "Keep the reminder for Dune on but without its words", forms)
        #expect(step.values == ["book": .text("dune"), "on": .flag(true)] && asked == 3)
    }

    @Test func theWayIsReadBesideTheAction() async throws {
        let (desk, _, seam) = desk(["{}", #"{"action":"take_away"}"#])
        _ = try await desk.take(AskPick(kind: .order("stars"), thing: "Dune", isFirstOfSeveral: false), for: "stars", of: "Take the stars off Dune")
        let words = seam.instructionsSeen.withLock { $0.last ?? "" }
        #expect(words.hasSuffix("""
        The person asks the app for this: stars a book.

        Say what they want of the stars.

        change: they want to set, add, change or correct it
        take_away: they want it removed, cleared, emptied or forgotten, so that there is none
        """))
    }

    /// A card's own title says what it leaves out, and no form is run for it. Where
    /// it says nothing of a value, what is there stays, and a title with no more
    /// than its thing has the value asked for.
    @Test(arguments: [
        ("Dune, stars: none", ["book": .text("dune")]), ("Dune: paid 12", ["book": .text("dune"), "price": .number(12), "shop": .text("Hansen's")]),
        ("Emma: paid 12", ["book": .text("emma"), "price": .number(12)]), ("Rate Dune", nil)
    ] as [(String, [String: AskActionValue]?)])
    func aTitleSaysWhatItLeavesOut(title: String, values: [String: AskActionValue]?) async throws {
        let stars = AskNeed<Int?>.optional(.number("stars", in: 1...5), clearsWhenLeftOut: true)
        let list = AskActionList {
            AskAction<(String, Int?), Never>(
                id: "stars", title: "Stars", systemImage: "star", needs: .all(Self.book, stars),
                summary: { "\($0.capitalized), stars: \($1.map(String.init) ?? "none")" }, opens: .page
            ).titled { "Rate \($0)" }.startingFrom { _ in 3 }
            AskAction<(String, Int, String?), Never>(
                id: "bought", title: "Bought", systemImage: "cart",
                needs: .all(Self.book, .number("price", in: 1...100), .optional(.line("shop", naming: "shop"), clearsWhenLeftOut: true)),
                summary: { id, price, _ in "\(id.capitalized): paid \(price)" }, opens: .page
            ).startingFrom { id in id == "dune" ? (9, "Hansen's") : nil }
        }
        let (desk, session, _) = desk([], AskChatActions(list, readsTitles: true))
        let titled = try #require(await AskTitleReader(desk: desk, request: title)?.order())
        let step = try await desk.take(titled)
        #expect(step.values == values && (step.question?.need?.name == "stars") == (values == nil))
        #expect(session.formPrompts.withLock { $0 }.isEmpty)
    }

    /// An app that doesn't say what is there has a value asked for that the title
    /// has no word of.
    @Test func aTitleTakesNothingAwayUnsaid() async throws {
        let list = AskActionList {
            AskAction<(String, Int, String?), Never>(
                id: "bought", title: "Bought", systemImage: "cart", needs: .all(Self.book, .number("price", in: 1...100), Self.shop),
                summary: { id, price, _ in "\(id.capitalized): paid \(price)" }, opens: .page
            )
        }
        let (desk, session, _) = desk([], AskChatActions(list, readsTitles: true))
        let titled = try #require(await AskTitleReader(desk: desk, request: "Dune: paid 12")?.order())
        #expect(try await desk.take(titled).question?.need?.name == "shop" && session.formPrompts.withLock { $0 }.isEmpty)
    }

    /// The form to fill in is the same whichever it is.
    @Test func aFormIsTheSameEitherWay() {
        let left = AskNeed<Int?>.optional(.number("stars", in: 1...5)), cleared = AskNeed<Int?>.optional(.number("stars", in: 1...5), clearsWhenLeftOut: true)
        #expect(left.parts.map(\.kind) == cleared.parts.map(\.kind) && cleared.parts.allSatisfy(\.isOptional))
        #expect(left.parts != cleared.parts && left.parts == AskNeed<Int?>.optional(.number("stars", in: 1...5), clearsWhenLeftOut: false).parts)
    }
}

#endif
