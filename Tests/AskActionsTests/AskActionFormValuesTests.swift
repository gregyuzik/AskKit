import AskActions
import Foundation
import Testing

/// What a list and a form of the app's actions read of them: their sections,
/// the things to choose from, and what each would change as it is now.
struct AskActionFormValuesTests {
    private let shelf = Shelf()

    // MARK: - Sections

    @Test func aSectionHoldsItsActionsWhereItWasListed() {
        let list = AskActionList {
            AskActionSection("Loans") { shelf.lend }
            shelf.pickTheme
            AskActionSection("Books") {
                if true { shelf.rate }
            }
            AskActionSection("Loans") { shelf.statistics }
        }
        #expect(list.sections.map(\.title) == ["Loans", nil, "Books"])
        #expect(list.sections.map { $0.actions.map(\.id) } == [["lend", "statistics"], ["theme"], ["rate"]])
        // The order they were listed in is still the list's own.
        #expect(list.actions.map(\.id) == ["lend", "theme", "rate", "statistics"])
        #expect(shelf.actions.sections.map(\.title) == [nil])
        #expect(AskActionList {}.sections.isEmpty)
    }

    @Test func anActionStaysInTheInnerSection() {
        let section = AskActionSection("Outer") {
            AskActionSection("Inner") { shelf.lend }
            shelf.rate
        }
        #expect(section.actions.map(\.section) == ["Inner", "Outer"])
    }

    // MARK: - The things to choose from

    @Test func aListedThingIsListedAndNoOther() async {
        let listed = AskNeed<String>.thing("book").listed { [AskThing("dune", "Dune"), AskThing("emma", "Emma")] }
        #expect(listed.parts.first?.canBeListed == true)
        #expect(await listed.parts.first?.things().map(\.id) == ["dune", "emma"])
        let several = AskNeed<[String]>.things("book", upTo: 3).listed { [AskThing("dune", "Dune")] }
        #expect(await several.parts.first?.things().map(\.id) == ["dune"])
        // Through what is put round it.
        let inAll = AskNeed<(String?, String)>.all(.optional(listed), .text("note"))
        #expect(await inAll.parts.first?.things().count == 2)
        #expect(inAll.parts.last?.canBeListed == false)
        #expect(await AskNeed<String>.thing("book").parts.first?.things().isEmpty == true)
    }

    @Test func aNeedTakesWhatIsOfItsKind() throws {
        let stars = try #require(AskNeed<Int>.number("stars", in: 1...5).parts.first)
        #expect(stars.takes(.number(5)) && !stars.takes(.number(6)) && !stars.takes(.text("5")))
        let theme = try #require(AskNeed<Shelf.Theme>.choice("theme", Shelf.Theme.allCases) { $0.rawValue }.parts.first)
        #expect(theme.takes(.text("night")) && !theme.takes(.text("day")))
        let note = try #require(AskNeed<String>.text("note", upTo: 4).parts.first)
        #expect(note.takes(.text("Four")) && !note.takes(.text("Five!")))
    }

    /// Through what is put round it, and kept as other text is.
    @Test func textCanBeHeldToOneLine() throws {
        let needs = AskNeed<(String, String?)>.all(.line("name", upTo: 4).asking("What name?"), .optional(.line("author")))
        #expect(needs.parts.map(\.isOneLine) == [true, true])
        #expect(needs.parts.map(\.kind) == [.text(upTo: 4), .text(upTo: 500)])
        let name = try #require(needs.parts.first), text = try #require(AskNeed<String>.text("name", upTo: 4).asking("What name?").parts.first)
        #expect(name.takes(.text("Four")) && !name.takes(.text("Five!")))
        #expect(name != text)
    }

    // MARK: - Several of a list

    private enum Season: String, CaseIterable, Codable { case spring, summer, autumn, winter }

    private static func seasons(_ choices: [Season] = Season.allCases) -> AskNeed<[Season]> { .choices("seasons", choices) { $0.rawValue.capitalized } }

    private static func sort(_ needs: AskNeed<[Season]>) -> AskAction<[Season], Never> {
        AskAction(id: "seasons", title: "Seasons", systemImage: "leaf", needs: needs, opens: .page)
    }

    /// Kept in the list's order, so the same ones are the same request.
    @Test func severalOfAListAreKeptInItsOrder() throws {
        let action = Self.sort(Self.seasons())
        guard case .choices(let choices) = action.needs.first?.kind else { return #expect(Bool(false)) }
        #expect(choices.map(\.id) == ["spring", "summer", "autumn", "winter"] && choices.first?.title == "Spring")
        let request = action.request([.winter, .spring])
        #expect(request.values == ["seasons": .list(["spring", "winter"])])
        #expect(action.input(of: request) == [.spring, .winter])
        #expect(action.input(of: AskActionRequest(action: "seasons", values: ["seasons": .list(["winter", "summer"])])) == [.summer, .winter])
    }

    @Test(arguments: [.list([]), .list(["spring", "monsoon"]), .list(["spring", "spring"]), .text("spring")] as [AskActionValue])
    func whatIsntSeveralOfTheListIsRefused(value: AskActionValue) throws {
        let action = Self.sort(Self.seasons())
        #expect(try #require(action.needs.first).takes(value) == false)
        #expect(action.input(of: AskActionRequest(action: "seasons", values: ["seasons": value])) == nil)
    }

    /// One the list no longer has isn't dropped on the way to the card.
    @Test func oneTheListDoesntHaveIsRefusedAndNotLeftOut() {
        let action = Self.sort(Self.seasons([.spring, .summer]))
        #expect(action.input(of: action.request([.winter, .spring])) == nil)
    }

    @Test func noneOfAListIsLeftOut() {
        let needs = AskNeed<[Season]?>.optional(Self.seasons())
        let action = AskAction<[Season]?, Never>(id: "seasons", title: "Seasons", systemImage: "leaf", needs: needs, opens: .page)
        #expect(action.request(nil).values.isEmpty)
        #expect(action.input(of: action.request(nil)) == .some(nil))
        #expect(action.input(of: action.request([.summer])) == [.summer])
    }

    // MARK: - What would change

    @Test func aSettingStartsFromWhatItIs() async {
        shelf.theme = .night
        #expect(await shelf.actions.valuesNow(for: AskActionRequest(action: "theme")) == ["theme": .text("night")])
    }

    @Test func anActionStartsFromWhatTheAppSays() async {
        shelf.books["emma"]?.borrower = "Ana"
        let list = AskActionList {
            shelf.lend.startingFrom { @MainActor [shelf] book in shelf.books[book]?.borrower }
        }
        #expect(await list.valuesNow(for: AskActionRequest(action: "lend", values: ["book": .text("emma")])) == ["borrower": .text("Ana")])
        // Nothing there yet, no book chosen, and a book that is gone.
        #expect(await list.valuesNow(for: AskActionRequest(action: "lend", values: ["book": .text("dune")])).isEmpty)
        #expect(await list.valuesNow(for: AskActionRequest(action: "lend")).isEmpty)
        #expect(await list.valuesNow(for: AskActionRequest(action: "lend", values: ["book": .text("ulysses")])).isEmpty)
        #expect(await list.valuesNow(for: AskActionRequest(action: "gone")).isEmpty)
        #expect(await shelf.actions.valuesNow(for: AskActionRequest(action: "lend", values: ["book": .text("emma")])).isEmpty)
    }

    /// What a book has can be more than a form takes: a name kept before there
    /// was a limit.
    @Test func whatDoesntFitIsPassedOver() async {
        let list = AskActionList {
            shelf.lend.startingFrom { _ in String(repeating: "a", count: 21) }
        }
        #expect(await list.valuesNow(for: AskActionRequest(action: "lend", values: ["book": .text("dune")])).isEmpty)
    }

    // MARK: - What a text is chosen from

    @Test func aTextIsOfferedWhatTheFirstValueHas() async {
        let list = AskActionList {
            shelf.lend.offering("borrower") { book in
                book == "dune" ? [AskChoice("ana", "Ana"), AskChoice(String(repeating: "a", count: 21), "Too long to take")] : []
            }
        }
        #expect(list.mistakes.isEmpty)
        #expect(await list.choicesNow(for: AskActionRequest(action: "lend", values: ["book": .text("dune")])) == ["borrower": [AskChoice("ana", "Ana")]])
        // None for this one, none chosen, and an action that offers nothing.
        #expect(await list.choicesNow(for: AskActionRequest(action: "lend", values: ["book": .text("emma")])).isEmpty)
        #expect(await list.choicesNow(for: AskActionRequest(action: "lend")).isEmpty)
        #expect(await shelf.actions.choicesNow(for: AskActionRequest(action: "lend", values: ["book": .text("dune")])).isEmpty)
        #expect(await list.choicesNow(for: AskActionRequest(action: "gone")).isEmpty)
    }

    @Test func choicesForWhatIsNoTextOfTheActionsAreAMistake() {
        let list = AskActionList {
            shelf.lend.offering("book") { (_: String) in [] }.offering("lender") { (_: String) in [] }
        }
        #expect(list.mistakes == ["book", "lender"].map { "lend offers choices for \($0), and needs no text of that name" })
    }

    @Test func threeValuesStartFromTwo() async {
        let action = AskAction<(String, Int, String?), Never>(
            id: "review", title: "Review", systemImage: "star",
            needs: .all(.thing("book"), .number("stars", in: 1...5), .optional(.text("note"))), opens: .sheet
        )
        let request = AskActionRequest(action: "review", values: ["book": .text("dune")])
        let both = AskActionList { action.startingFrom { (_: String) in (4, "Long.") as (Int, String?)? } }
        #expect(await both.valuesNow(for: request) == ["stars": .number(4), "note": .text("Long.")])
        let one = AskActionList { action.startingFrom { (_: String) in (4, nil) as (Int, String?)? } }
        #expect(await one.valuesNow(for: request) == ["stars": .number(4)])
        let none = AskActionList { action.startingFrom { (_: String) in nil as (Int, String?)? } }
        #expect(await none.valuesNow(for: request).isEmpty)
    }

    /// A thing, and which of its fields: nothing is read before both are chosen.
    @Test func aThirdValueStartsFromTheTwoBeforeIt() async {
        let action = AskAction<(String, Shelf.Theme, String?), Never>(
            id: "edit", title: "Edit", systemImage: "pencil",
            needs: .all(.thing("book"), .choice("field", Shelf.Theme.allCases) { $0.rawValue }, .optional(.text("text", upTo: 9))), opens: .sheet
        )
        let list = AskActionList {
            action
                .startingFrom { book, field in field == .plain ? "\(book) now" : nil }
                .suggesting { (book: String, field: Shelf.Theme) in "\(book) \(field.rawValue)" }
        }
        func values(_ values: [String: AskActionValue]) async -> [[String: AskActionValue]] {
            let request = AskActionRequest(action: "edit", values: values)
            return [await list.valuesNow(for: request), await list.valuesSuggested(for: request)]
        }
        #expect(await values(["book": .text("dune")]) == [[:], [:]])
        #expect(await values(["field": .text("plain")]) == [[:], [:]])
        #expect(await values(["book": .text("dune"), "field": .text("plain")]) == [["text": .text("dune now")], [:]])
        #expect(await values(["book": .text("dc"), "field": .text("night")]) == [[:], ["text": .text("dc night")]])
        #expect(await values(["book": .text("dune"), "field": .text("night")]) == [[:], [:]], "It is longer than the action takes.")
        #expect(list["edit"]?.startsAfter == ["book", "field"])
    }

    /// Whichever of the two is said first.
    @Test func aSuggestionIsMadeWhereNothingIsThere() async {
        for lend in [
            shelf.lend.suggesting { _ in "Ben" }.startingFrom { @MainActor [shelf] in shelf.books[$0]?.borrower },
            shelf.lend.startingFrom { @MainActor [shelf] in shelf.books[$0]?.borrower }.suggesting { _ in "Ben" }
        ] {
            shelf.books["emma"]?.borrower = "Ana"
            let list = AskActionList { lend }
            #expect(await list.valuesSuggested(for: AskActionRequest(action: "lend", values: ["book": .text("dune")])) == ["borrower": .text("Ben")])
            #expect(await list.valuesSuggested(for: AskActionRequest(action: "lend", values: ["book": .text("emma")])).isEmpty)
        }
        let alone = AskActionList { shelf.lend.suggesting { _ in "Ben" } }
        #expect(await alone.valuesSuggested(for: AskActionRequest(action: "lend", values: ["book": .text("dune")])) == ["borrower": .text("Ben")])
        #expect(await alone.valuesNow(for: AskActionRequest(action: "lend", values: ["book": .text("dune")])).isEmpty)
        #expect(await alone.valuesSuggested(for: AskActionRequest(action: "gone")).isEmpty)
    }

    @Test func anActionOnNoThingStartsFromWhatTheAppSays() async throws {
        let quiet = AskAction<AskHours, Never>(id: "quiet", title: "Quiet Hours", systemImage: "moon", needs: .hours("hours"), opens: .page)
        let hours = AskHours(from: try #require(AskClockTime(hour: 22, minute: 0)), until: try #require(AskClockTime(hour: 7, minute: 0)))
        let list = AskActionList { quiet.startingFrom { hours } }
        #expect(await list.valuesNow(for: AskActionRequest(action: "quiet")) == ["hours": .text(hours.description)])
    }
}
