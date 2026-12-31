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

    @Test func anActionOnNoThingStartsFromWhatTheAppSays() async throws {
        let quiet = AskAction<AskHours, Never>(id: "quiet", title: "Quiet Hours", systemImage: "moon", needs: .hours("hours"), opens: .page)
        let hours = AskHours(from: try #require(AskClockTime(hour: 22, minute: 0)), until: try #require(AskClockTime(hour: 7, minute: 0)))
        let list = AskActionList { quiet.startingFrom { hours } }
        #expect(await list.valuesNow(for: AskActionRequest(action: "quiet")) == ["hours": .text(hours.description)])
    }
}
