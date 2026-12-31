#if os(iOS) || os(macOS) || os(visionOS)

import AskActions
import AskCore
import Foundation
import Synchronization
import Testing

@testable import AskUI

/// **An action filled in by hand, while the app changes under the form**: a
/// thing deleted, an action that no longer fits, a chat closed midway, two taps.
@MainActor @Suite(.hangBackstop) struct AskActionFormTests {
    /// A few books, and what can be done with them.
    @MainActor
    private final class Books {
        var titles = ["dune": "Dune", "emma": "Emma", "hobbit": "The Hobbit"]
        var borrowers = ["emma": "Ana"]
        var theme = Theme.plain
        /// Whether the list still has its actions.
        var isPaidFor = true
        /// Whether the app takes its time over what it lists.
        let listing = Park()
        var isClosed = false

        nonisolated var book: AskNeed<String> {
            .thing("book").listed { @MainActor [self] in
                await listing.wait()
                return titles.keys.sorted().map { AskThing($0, titles[$0] ?? "") }
            }
        }

        nonisolated var lend: AskAction<(String, String), String> {
            AskAction(
                id: "lend", title: "Lend", systemImage: "book",
                needs: .all(book.refusing { @MainActor [self] in borrowers[$0].map { "\($0) has it." } }, .text("borrower", upTo: 20)),
                summary: { @MainActor [self] book, borrower in titles[book].map { "Lend \($0) to \(borrower)" } },
                refusal: { @MainActor [self] input in
                    if isClosed { return "The library is closed." }
                    return input?.1 == "nobody" ? "Say who." : nil
                },
                change: { _, _ in .changed("Lent.", undo: "") }, undo: { _ in .undone }
            )
        }

        nonisolated var delete: AskAction<[String], String> {
            AskAction(
                id: "delete", title: "Delete", systemImage: "trash",
                needs: .things("book", upTo: 2).listed { @MainActor [self] in titles.keys.sorted().map { AskThing($0, titles[$0] ?? "") } },
                change: { _ in .changed("Deleted.", undo: "") }, undo: { _ in .undone }
            )
        }

        nonisolated enum Theme: String, CaseIterable, Codable { case plain, night }

        nonisolated var pickTheme: AskAction<Theme, AskRewrite<Theme>> {
            AskAction(
                id: "theme", title: "Theme", systemImage: "paintpalette", needs: .choice("theme", Theme.allCases) { $0.rawValue },
                get: { @MainActor [self] in theme }, set: { @MainActor [self] in theme = $0 }, line: { "It is \($0.rawValue)." }
            )
        }

        nonisolated enum Season: String, CaseIterable, Codable { case spring, summer, winter }

        var seasons: [Season]?

        nonisolated var pickSeasons: AskAction<[Season]?, AskRewrite<[Season]?>> {
            AskAction(
                id: "seasons", title: "Seasons", systemImage: "leaf", needs: .optional(.choices("seasons", Season.allCases) { $0.rawValue }),
                get: { @MainActor [self] in seasons }, set: { @MainActor [self] in seasons = $0 }, line: { _ in "Set." }
            )
        }

        var notes = ["dune": "Sandy"]
        var shelves = ["dune": "attic", "emma": "gone"]

        /// Opens on the book's note, and refuses nothing.
        nonisolated var note: AskAction<(String, String), String> {
            AskAction(
                id: "note", title: "Note", systemImage: "note", needs: .all(book, .text("note")),
                change: { _, _ in .changed("Noted.", undo: "") }, undo: { _ in .undone }
            )
            .startingFrom { @MainActor [self] in notes[$0] }
        }

        /// The same for a note a book can do without.
        nonisolated var remark: AskAction<(String, String?), String> {
            AskAction(
                id: "remark", title: "Remark", systemImage: "note", needs: .all(book, .optional(.text("note"))),
                change: { _, _ in .changed("Noted.", undo: "") }, undo: { _ in .undone }
            )
            .startingFrom { @MainActor [self] in .some(notes[$0]) }
        }

        nonisolated enum Field: String, CaseIterable, Codable { case place, source }

        var fields = ["dune place": "Attic", "dune source": "A market", "emma place": "Hall"]
        /// Whether the app can read what is in a field.
        var isUnlocked = true

        /// One of a book's fields, which can be left empty.
        nonisolated var edit: AskAction<(String, Field, String?), String> {
            AskAction(
                id: "edit", title: "Edit", systemImage: "pencil",
                needs: .all(book, .choice("field", Field.allCases) { $0.rawValue }, .optional(.text("text"))),
                change: { _, _, _ in .changed("Written.", undo: "") }, undo: { _ in .undone }
            )
            .startingFrom { @MainActor [self] book, field in isUnlocked ? fields["\(book) \(field.rawValue)"] : nil }
        }

        /// The hours nobody rings, where some are set.
        var hours: AskHours?

        nonisolated var silence: AskAction<AskHours, String> {
            AskAction(
                id: "silence", title: "Silence", systemImage: "bell.slash", needs: .hours("hours"),
                change: { _ in .changed("Silent.", undo: "") }, undo: { _ in .undone }
            )
            .startingFrom { @MainActor [self] in hours }
            .suggesting { AskHours("22:00-07:00") }
        }

        var grades = ["dune": "Fine", "emma": "Loved", "hobbit": "Good"]

        /// A grade from a list of the book's own, or in the reader's words for
        /// one that has none.
        nonisolated var grade: AskAction<(String, String?), String> {
            AskAction(
                id: "grade", title: "Grade", systemImage: "checkmark.seal", needs: .all(book, .optional(.text("grade"))),
                change: { _, _ in .changed("Graded.", undo: "") }, undo: { _ in .undone }
            )
            .startingFrom { @MainActor [self] in grades[$0] }
            .offering("grade") { book in
                book == "hobbit" ? [] : ["Fine", book == "dune" ? "Good" : "Poor"].map { AskChoice($0, $0) }
            }
        }

        /// Opens on the shelf a book is on, which is a thing too.
        nonisolated var move: AskAction<(String, String), String> {
            AskAction(
                id: "move", title: "Move", systemImage: "books.vertical",
                needs: .all(book, .thing("shelf").listed { [AskThing("attic", "Attic"), AskThing("hall", "Hall")] }),
                change: { _, _ in .changed("Moved.", undo: "") }, undo: { _ in .undone }
            )
            .startingFrom { @MainActor [self] in shelves[$0] }
        }

        nonisolated var goal: AskAction<Int, String> {
            AskAction(id: "goal", title: "Goal", systemImage: "flag", needs: .number("goal", in: 1...100), change: { _ in .changed("Set.", undo: "") }, undo: { _ in .undone })
        }

        nonisolated var clear: AskAction<Void, String> {
            AskAction(id: "clear", title: "Clear", systemImage: "trash", needs: .nothing, change: { .changed("Cleared.", undo: "") }, undo: { _ in .undone })
        }

        nonisolated var quiet: AskAction<(AskHours, String?), String> {
            AskAction(
                id: "quiet", title: "Quiet Hours", systemImage: "moon",
                needs: .all(.hours("hours"), .optional(.text("note"))), change: { _, _ in .changed("Quiet.", undo: "") }, undo: { _ in .undone }
            )
        }

        /// One that needs a thing nothing lists.
        nonisolated var rate: AskAction<String, String> {
            AskAction(id: "rate", title: "Rate", systemImage: "star", needs: .thing("book"), change: { _ in .changed("Rated.", undo: "") }, undo: { _ in .undone })
        }

        var list: AskActionList {
            AskActionList {
                if isPaidFor { lend }
                delete
                pickTheme
                pickSeasons
                note
                remark
                grade
                move
                goal
                clear
                quiet
                rate
                edit
                silence
                stars
            }
        }

        nonisolated var stars: AskAction<(String, Int), String> {
            AskAction(
                id: "stars", title: "Stars", systemImage: "star", needs: .all(book, .number("stars", in: 1...5)),
                change: { _, _ in .changed("Rated.", undo: "") }, undo: { _ in .undone }
            )
        }
    }

    /// What was put on the thread.
    @MainActor
    private final class Cards {
        var cards: [(card: AskProposal, titles: [String])] = []
        /// Whether the chat takes the next one.
        var takes = true
        let park = Park()
    }

    private let books = Books()
    private let cards = Cards()

    private func form(_ id: String, saying values: [String: AskActionValue]? = nil) throws -> AskActionForm {
        AskActionForm(
            try #require(books.list[id]), saying: values.map { AskActionRequest(action: id, values: $0) }, from: { [books] in AskChatActions(books.list) },
            offer: { [cards] card, titles in
                await cards.park.wait()
                guard cards.takes else { return false }
                cards.cards.append((card, titles))
                return true
            }
        )
    }

    private func choose(_ id: String, in form: AskActionForm) {
        form.choose([AskThing(id, books.titles[id] ?? "")], for: form.needs[0])
    }

    /// A form on Dune for Sam, ready to go on.
    private func filled() async throws -> AskActionForm {
        let form = try form("lend")
        choose("dune", in: form)
        form.choose(.text("Sam"), for: "borrower")
        await form.settle()
        return form
    }

    // MARK: - From what was said in the chat

    /// A form for an action chosen in the thread opens on what the reader had
    /// said, with each thing by its name, and goes on once the rest is there.
    @Test func aFormOpensOnWhatWasSaid() async throws {
        let form = try form("lend", saying: ["book": .text("dune")])
        await form.settle()
        #expect(form.things["book"]?.map(\.title) == ["Dune"])
        #expect(!form.canGoOn)
        form.choose(.text("Sam"), for: "borrower")
        await form.settle()
        #expect(await form.goOn())
        #expect(cards.cards.map(\.card.title) == ["Lend Dune to Sam"] && cards.cards.first?.titles == ["Dune"])
    }

    /// What was said is the reader's choice: what the app has now doesn't take
    /// its place.
    @Test func whatWasSaidStaysOverWhatIsThereNow() async throws {
        let form = try form("note", saying: ["book": .text("dune"), "note": .text("Read twice")])
        await form.settle()
        #expect(form.values["note"] == .text("Read twice"))
    }

    /// A thing that has gone since is left to choose.
    @Test func aThingGoneSinceItWasSaidIsLeftToChoose() async throws {
        books.titles["dune"] = nil
        let form = try form("lend", saying: ["book": .text("dune")])
        await form.settle()
        #expect(form.things["book", default: []].isEmpty && form.values["book"] == nil && !form.canGoOn)
    }

    // MARK: - The way through

    @Test func whatIsChosenIsOnTheCard() async throws {
        let form = try await filled()
        #expect(form.canGoOn)
        #expect(await form.goOn())
        let (card, titles) = try #require(cards.cards.first)
        #expect(card.title == "Lend Dune to Sam" && titles == ["Dune"])
        #expect(card.payload(as: AskActionRequest.self) == AskActionRequest(action: "lend", values: ["book": .text("dune"), "borrower": .text("Sam")]))
    }

    @Test func nothingGoesOnBeforeAllIsChosen() async throws {
        let form = try form("lend")
        // Not before the app has been asked, either.
        #expect(!form.canGoOn)
        await form.settle()
        #expect(!form.canGoOn)
        choose("dune", in: form)
        await form.settle()
        #expect(!form.canGoOn)
        #expect(await form.goOn() == false)
        form.choose(.text("Sam"), for: "borrower")
        await form.settle()
        #expect(form.canGoOn)
        form.choose(nil, for: "borrower")
        #expect(!form.canGoOn)
        #expect(cards.cards.isEmpty)
    }

    @Test func anActionThatNeedsNothingGoesStraightOn() async throws {
        let form = try form("clear")
        #expect(form.needs.isEmpty)
        await form.settle()
        #expect(await form.goOn())
        #expect(cards.cards.map(\.card.title) == ["Clear"])
    }

    /// What a control shows before it is touched is what goes on the card.
    @Test func aControlThatShowsAValueHasIt() async throws {
        let form = try form("quiet")
        await form.settle()
        let hours = try #require(form.values["hours"])
        #expect(form.canGoOn && form.values["note"] == nil)
        #expect(await form.goOn())
        #expect(cards.cards.first?.card.payload(as: AskActionRequest.self)?.values == ["hours": hours])
    }

    // MARK: - What is now

    @Test func aSettingOpensOnWhatItIsAndGoesOnOnlyToAnother() async throws {
        books.theme = .night
        let form = try form("theme")
        await form.settle()
        #expect(form.values["theme"] == .text("night") && !form.canGoOn)
        form.choose(.text("plain"), for: "theme")
        await form.settle()
        #expect(form.canGoOn)
        // What the reader chose stays, whatever the setting does meanwhile.
        books.theme = .plain
        await form.settle()
        #expect(form.values["theme"] == .text("plain") && !form.canGoOn)
    }

    /// The same ones are the same, whichever was tapped first, and none is an
    /// answer where the action can do without.
    @Test func severalOfAListAreAddedAndTakenOut() async throws {
        books.seasons = [.summer, .winter]
        let form = try form("seasons")
        let need = form.needs[0]
        guard case .choices(let choices) = need.kind else { return #expect(Bool(false)) }
        await form.settle()
        #expect(form.chosenIDs(for: need) == ["summer", "winter"] && !form.canGoOn)
        form.toggle(choices[1], of: choices, for: need)
        await form.settle()
        #expect(form.chosenIDs(for: need) == ["winter"] && form.canGoOn)
        form.toggle(choices[1], of: choices, for: need)
        await form.settle()
        #expect(form.values["seasons"] == .list(["summer", "winter"]) && !form.canGoOn)
        form.toggle(choices[1], of: choices, for: need)
        form.toggle(choices[2], of: choices, for: need)
        await form.settle()
        #expect(form.values["seasons"] == nil && form.canGoOn)
        #expect(await form.goOn())
        #expect(cards.cards.first?.card.payload(as: AskActionRequest.self)?.values.isEmpty == true)
    }

    /// The note on screen is Dune's until the app has been asked for Emma's, so
    /// it isn't Emma's to be given.
    @Test func anotherThingWaitsForWhatIsNowOfIt() async throws {
        let form = try form("note")
        choose("dune", in: form)
        await form.settle()
        form.choose(.text("Sandier"), for: "note")
        form.choose(.text("Sandy"), for: "note")
        choose("emma", in: form)
        #expect(!form.canGoOn)
        await form.settle()
        #expect(form.values["note"] == .text("Sandy") && form.canGoOn, "The reader's own words stay.")

        let untouched = try self.form("note")
        choose("dune", in: untouched)
        await untouched.settle()
        #expect(untouched.values["note"] == .text("Sandy"))
        choose("emma", in: untouched)
        #expect(!untouched.canGoOn)
        await untouched.settle()
        #expect(untouched.values["note"] == nil && !untouched.canGoOn)
    }

    /// With nothing there and nothing written, there is nothing to go on with. A
    /// note too long to show is something there, and a form that shows none of it
    /// is no order to clear it.
    @Test(arguments: [("dune", nil, true), ("emma", nil, false), ("hobbit", nil, false), ("emma", "New", true), ("dune", "Sandy", false)] as [(String, String?, Bool)])
    func nothingThereAndNothingWrittenChangesNothing(id: String, written: String?, goesOn: Bool) async throws {
        books.notes["hobbit"] = String(repeating: "a", count: 501)
        let form = try form("remark")
        choose(id, in: form)
        await form.settle()
        form.choose(written.map(AskActionValue.text), for: "note")
        await form.settle()
        #expect(form.canGoOn == goesOn)
    }

    @Test func whatCantBeShownIsClearedOnlyByTheReader() async throws {
        books.notes["hobbit"] = String(repeating: "a", count: 501)
        let form = try form("remark")
        choose("hobbit", in: form)
        await form.settle()
        form.choose(.text("New"), for: "note")
        form.choose(nil, for: "note")
        await form.settle()
        #expect(form.canGoOn)
    }

    // MARK: - What two choices say

    private func choose(_ field: Books.Field, in form: AskActionForm) { form.choose(.text(field.rawValue), for: "field") }

    /// Which field it is says what is there as much as which book does.
    @Test func aFormFollowsBothChoicesItStartsFrom() async throws {
        let form = try form("edit")
        choose("dune", in: form)
        await form.settle()
        #expect(form.values["text"] == nil && !form.canGoOn)
        for (field, text) in [(Books.Field.place, "Attic"), (.source, "A market")] {
            choose(field, in: form)
            #expect(!form.canGoOn, "What it says is the last field's.")
            await form.settle()
            #expect(form.values["text"] == .text(text) && !form.canGoOn)
        }
        choose("emma", in: form)
        await form.settle()
        #expect(form.values["text"] == nil && !form.canGoOn, "Nothing is there, and nothing was cleared.")
        choose(.place, in: form)
        await form.settle()
        #expect(form.values["text"] == .text("Hall"))
    }

    @Test func whatWasWrittenStaysWhenAnEarlierChoiceChanges() async throws {
        let form = try form("edit")
        choose("dune", in: form)
        choose(.place, in: form)
        await form.settle()
        form.choose(.text("Cellar"), for: "text")
        choose(.source, in: form)
        await form.settle()
        #expect(form.values["text"] == .text("Cellar") && form.canGoOn)
    }

    /// Cleared for one field, it isn't cleared for the next.
    @Test func whatWasClearedIsClearedOfThatFieldAlone() async throws {
        let form = try form("edit")
        choose("dune", in: form)
        choose(.place, in: form)
        await form.settle()
        form.choose(nil, for: "text")
        await form.settle()
        #expect(form.canGoOn)
        choose(.source, in: form)
        await form.settle()
        #expect(form.values["text"] == .text("A market") && !form.canGoOn)
    }

    /// A field the app can't read opens empty, and that is no order to clear it.
    @Test func whatCouldntBeReadIsntCleared() async throws {
        books.isUnlocked = false
        let form = try form("edit")
        choose("dune", in: form)
        choose(.place, in: form)
        await form.settle()
        #expect(form.values["text"] == nil && !form.canGoOn)
        form.choose(.text("Cellar"), for: "text")
        await form.settle()
        #expect(form.canGoOn)
    }

    // MARK: - What the app suggests

    /// A suggestion can be gone on with as it stands, and what is in force
    /// can't.
    @Test func aSuggestionIsAChoiceAsItStands() async throws {
        let form = try form("silence")
        await form.settle()
        #expect(form.values["hours"] == .text("22:00-07:00") && form.canGoOn)
        #expect(await form.goOn())
        #expect(cards.cards.first?.card.payload(as: AskActionRequest.self)?.values == ["hours": .text("22:00-07:00")])

        books.hours = AskHours("23:00-06:00")
        let set = try self.form("silence")
        await set.settle()
        #expect(set.values["hours"] == .text("23:00-06:00") && !set.canGoOn)
    }

    /// No number of stars is the one meant until the reader says so.
    @Test func aNumberToStepToOpensOnNone() async throws {
        let form = try form("stars")
        choose("dune", in: form)
        await form.settle()
        #expect(form.values["stars"] == nil && !form.canGoOn)
        form.choose(.number(1), for: "stars")
        await form.settle()
        #expect(form.canGoOn)
    }

    /// Up from none is the lowest, and an end has no way past it.
    @Test(arguments: [(nil, true, 1), (nil, false, nil), (1, false, nil), (1, true, 2), (5, true, nil), (5, false, 4)] as [(Double?, Bool, Double?)])
    func aStepStaysWithinTheRange(from number: Double?, up: Bool, to next: Double?) {
        #expect(AskNeedControl.next(after: number, up: up, in: 1...5) == next)
    }

    /// What the action starts from can be a thing, which the form shows by its
    /// name, and one that is no more is nothing chosen.
    @Test func aThingThatIsNowIsCalledByItsName() async throws {
        let form = try form("move")
        choose("dune", in: form)
        await form.settle()
        #expect(form.values["shelf"] == .text("attic") && form.things["shelf"]?.map(\.title) == ["Attic"])
        #expect(!form.canGoOn, "It is there already.")
        form.choose([AskThing("hall", "Hall")], for: form.needs[1])
        await form.settle()
        #expect(form.canGoOn)

        let gone = try self.form("move")
        choose("emma", in: gone)
        await gone.settle()
        #expect(gone.values["shelf"] == nil && !gone.canGoOn)
    }

    // MARK: - What is offered for the thing chosen

    private func offered(in form: AskActionForm) -> [String]? {
        if case .choice(let choices) = form.kind(of: form.needs[1]) { choices.map(\.id) } else { nil }
    }

    /// What was chosen of one thing's list isn't carried to another's that
    /// hasn't got it.
    @Test func aTextIsChosenFromWhatTheThingHas() async throws {
        let form = try form("grade")
        await form.settle()
        #expect(offered(in: form) == nil)
        choose("dune", in: form)
        await form.settle()
        #expect(offered(in: form) == ["Fine", "Good"] && form.values["grade"] == .text("Fine") && !form.canGoOn)
        form.choose(.text("Good"), for: "grade")
        await form.settle()
        #expect(form.canGoOn)

        choose("emma", in: form)
        await form.settle()
        #expect(offered(in: form) == ["Fine", "Poor", "Loved"], "What it is now stays to be kept.")
        #expect(form.values["grade"] == .text("Loved") && !form.canGoOn)
        form.choose(nil, for: "grade")
        await form.settle()
        #expect(form.values["grade"] == nil && form.canGoOn)
    }

    @Test func aThingWithNothingToOfferIsWrittenOf() async throws {
        let form = try form("grade")
        choose("dune", in: form)
        await form.settle()
        form.choose(.text("Good"), for: "grade")
        choose("hobbit", in: form)
        await form.settle()
        #expect(offered(in: form) == nil && form.values["grade"] == .text("Good"))
        form.choose(.text("Read to bits"), for: "grade")
        await form.settle()
        #expect(form.canGoOn)
    }

    // MARK: - What the app refuses

    /// What a number can be is the form's to say, and the app isn't asked about
    /// one it can't.
    @Test func aNumberOutOfRangeIsNoRefusalOfTheApps() async throws {
        let form = try form("goal")
        form.choose(.number(500), for: "goal")
        await form.settle()
        #expect(form.refusals.isEmpty && form.refusal == nil && !form.canGoOn)
    }

    /// A number to type isn't there until it is typed, and what is no number is
    /// refused in place of clearing the one there was.
    @Test func aNumberToTypeOpensOnNone() async throws {
        let form = try form("goal")
        await form.settle()
        #expect(form.values["goal"] == nil && !form.canGoOn)
        #expect([" ", "12", "a few"].map(AskNumberText.value) == [nil, .number(12), .text("a few")])
        form.choose(AskNumberText.value(of: "a few"), for: "goal")
        await form.settle()
        #expect(!form.canGoOn)
        form.choose(AskNumberText.value(of: "12"), for: "goal")
        await form.settle()
        #expect(form.canGoOn)
    }

    @Test(arguments: [1.23456, 0.1 + 0.2, -20, 1_500_000.5, 0.000_001])
    func aNumberIsWrittenAsItIs(number: Double) {
        #expect(AskNumberText.number(in: AskNumberText.text(number)) == number)
    }

    @Test func aRefusalIsSaidWhereItIsAndGoesWithTheNextChoice() async throws {
        let form = try form("lend")
        choose("emma", in: form)
        form.choose(.text("Sam"), for: "borrower")
        await form.settle()
        #expect(form.refusals == ["book": "Ana has it."] && form.refusal == nil && !form.canGoOn)
        choose("dune", in: form)
        #expect(form.refusals.isEmpty)
        await form.settle()
        #expect(form.canGoOn)
        form.choose(.text("nobody"), for: "borrower")
        await form.settle()
        #expect(form.refusal == "Say who." && form.refusals.isEmpty && !form.canGoOn)
    }

    @Test func whatCantBeDoneNowIsNoValuesFault() async throws {
        books.isClosed = true
        let form = try await filled()
        #expect(form.refusal == "The library is closed." && form.refusals.isEmpty && !form.canGoOn)
    }

    @Test func theThingsItCantBeDoneToComeLastAndSayWhy() async throws {
        let form = try form("lend")
        let candidates = await form.candidates(for: form.needs[0])
        #expect(candidates.map(\.id) == ["dune", "hobbit", "emma"])
        #expect(candidates.map(\.refusal) == [nil, nil, "Ana has it."])
    }

    // MARK: - What changes while the form is open

    @Test func aThingDeletedWhileTheFormIsOpenIsSaidAndLetGo() async throws {
        let form = try await filled()
        books.titles["dune"] = nil
        #expect(await form.goOn() == false)
        #expect(form.refusals["book"]?.contains("Dune") == true)
        #expect(form.values["book"] == nil && form.values["borrower"] == .text("Sam"))
        #expect(cards.cards.isEmpty)
        // It stays said until another is chosen, and then goes on.
        await form.settle()
        #expect(form.refusals["book"]?.contains("Dune") == true && !form.canGoOn)
        choose("hobbit", in: form)
        await form.settle()
        #expect(form.refusals.isEmpty)
        #expect(await form.goOn())
    }

    @Test func oneOfSeveralDeletedLeavesTheRest() async throws {
        let form = try form("delete")
        form.toggle(AskThing("dune", "Dune"), for: form.needs[0])
        form.toggle(AskThing("emma", "Emma"), for: form.needs[0])
        await form.settle()
        books.titles["emma"] = nil
        #expect(await form.goOn() == false)
        #expect(form.values["book"] == .list(["dune"]))
        await form.settle()
        #expect(await form.goOn())
        #expect(cards.cards.first?.titles == ["Dune"])
    }

    /// What is refused between the last look and the tap is the card's own check.
    @Test func anActionThatNoLongerFitsSaysSoInTheForm() async throws {
        let form = try await filled()
        books.borrowers["dune"] = "Leo"
        #expect(form.canGoOn)
        #expect(await form.goOn() == false)
        #expect(form.refusal == "Leo has it." && cards.cards.isEmpty)
    }

    @Test func anActionGoneFromTheListSaysSoInTheForm() async throws {
        let form = try await filled()
        books.isPaidFor = false
        #expect(await form.goOn() == false)
        let gone = await AskActionList {}.refusal(of: AskActionRequest(action: "lend"))
        #expect(form.refusal == gone?.line && form.refusal != nil && cards.cards.isEmpty)
    }

    // MARK: - Two taps, and a form that is left

    @Test func twoTapsMakeOneCard() async throws {
        let form = try await filled()
        cards.park.parks.withLock { $0 = true }
        async let first = form.goOn()
        await cards.park.isParked()
        #expect(await form.goOn() == false)
        cards.park.release()
        #expect(await first)
        #expect(await form.goOn() == false)
        #expect(cards.cards.count == 1)
    }

    @Test func aFormLeftMidwayMakesNone() async throws {
        let form = try await filled()
        books.listing.parks.withLock { $0 = true }
        async let going = form.goOn()
        await books.listing.isParked()
        form.leave()
        books.listing.release()
        #expect(await going == false)
        #expect(cards.cards.isEmpty)
        // Come back to, it goes on as before.
        #expect(form.canGoOn)
        #expect(await form.goOn())
    }

    /// The tap on a thing that is all an action needs is the way on, and Back
    /// is the way off it, though the app has yet to answer.
    @Test func aTapThatLeadsOnIsLeftByGoingBack() async throws {
        let form = try form("clear")
        cards.park.parks.withLock { $0 = true }
        async let going = form.goOn(settlingFirst: true)
        await cards.park.isParked()
        #expect(await form.goOn(settlingFirst: true) == false, "A second tap does nothing.")
        form.leave()
        cards.park.release()
        #expect(await going == false, "The card is there, and the reader isn't.")
    }

    /// Going back is leaving, and a stack built again on the pages it had isn't.
    @Test func goingBackInTheListLeavesTheForm() async throws {
        let form = try await filled(), visit = AskActionsVisit()
        visit.turn(to: form)
        visit.path = [.form(form)]
        cards.park.parks.withLock { $0 = true }
        async let going = form.goOn()
        await cards.park.isParked()
        visit.path = [.form(form)]
        #expect(form.isGoingOn)
        visit.path = []
        #expect(!form.isGoingOn)
        cards.park.release()
        #expect(await going == false)
    }

    /// The chat closed under it: the form is still there to be tapped again.
    @Test func aCardTheChatDidntTakeCanBeAskedForAgain() async throws {
        let form = try await filled()
        cards.takes = false
        #expect(await form.goOn() == false)
        #expect(form.canGoOn)
        cards.takes = true
        #expect(await form.goOn())
        #expect(cards.cards.count == 1)
    }

    // MARK: - What the list shows

    @Test func anActionOnThingsNobodyListsIsntOffered() {
        #expect(AskChatActions(books.list).choosable(opens: true).map(\.id) == ["lend", "delete", "theme", "seasons", "note", "remark", "grade", "move", "goal", "clear", "quiet", "edit", "silence", "stars"])
    }

    @Test func onlyOneThingIsChosenByATap() throws {
        #expect(try form("lend").onlyThing == nil)
        #expect(try form("delete").onlyThing == nil)
        #expect(try form("clear").onlyThing == nil)
        let rate = AskAction<String, String>(id: "rate", title: "Rate", systemImage: "star", needs: books.book, change: { _ in .changed("", undo: "") }, undo: { _ in .undone })
        #expect(AskActionForm(rate.erased, from: { nil }, offer: { _, _ in true }).onlyThing?.name == "book")
    }
}

/// **The card a form ends in, on the chat**: what `offer(_:about:)` does to the
/// turn in flight, and what a chat that ends does to it.
@MainActor @Suite(.hangBackstop) struct AskOfferedCardTests {
    private static let card = AskProposal(title: "Lend Dune to Sam", actionLabel: "Lend")

    @Test func aChosenCardIsATurnOfItsOwn() async throws {
        let store = makeStore(asker: ScriptedAsker())
        let turn = try #require(await store.offer(Self.card, about: ["Dune"]))
        #expect(store.turns.count == 1 && turn.question == Self.card.title && turn.origin == .action)
        #expect(turn.answer?.proposal == Self.card && store.proposalPhase(for: turn) == .awaiting)
        #expect(!store.isThinking)
    }

    @Test func aChosenCardIsReadBackAsItWas() async throws {
        let folder = temporaryLocation("askkit-ui-offer")
        let files = { HeldFiles(thread: folder.appending(path: "thread.json"), archive: folder.appending(path: "archive")) }
        var domain = UIDomain()
        domain.persistenceMode = .thread
        let store = makeStore(domain: domain, asker: ScriptedAsker(), files: files())
        _ = await store.offer(Self.card, about: ["Dune"])
        await store.flushPersistence()
        let relaunched = makeStore(domain: domain, asker: ScriptedAsker(), files: files())
        await relaunched.restoreIfNeeded()
        let turn = try #require(relaunched.turns.last)
        #expect(turn.question == Self.card.title && turn.answer?.proposal == Self.card)
        #expect(relaunched.proposalPhase(for: turn) == .awaiting)
    }

    /// It is newer than the turn in flight, which stops where it stands.
    @Test func aChosenCardStopsTheTurnInFlight() async throws {
        let store = makeStore(asker: ScriptedAsker(.init(events: [.tier(.onDevice), .partial("Half")], hangs: true)))
        store.ask("What do I own?")
        await eventually { store.turns.last?.text == "Half" }
        let turn = try #require(await store.offer(Self.card, about: ["Dune"]))
        #expect(store.turns.count == 2 && store.turns.first?.stopped == true)
        #expect(store.turns.last?.id == turn.id)
    }

    @Test func aChatThatEndsMidwayHasNoCard() async {
        let asker = SlowOffers()
        let store = makeStore(asker: asker)
        async let offered = store.offer(Self.card, about: ["Dune"])
        await asker.park.isParked()
        store.startOver()
        asker.park.release()
        #expect(await offered == nil)
        #expect(store.turns.isEmpty)
        // And the next one lands.
        #expect(await store.offer(Self.card, about: ["Dune"]) != nil)
    }

    /// An engine that takes its time over a card.
    private nonisolated final class SlowOffers: AskAnswering, Sendable {
        let park: Park = {
            let park = Park()
            park.parks.withLock { $0 = true }
            return park
        }()

        func ask(_ question: String, mode: AskTurnMode, images: [AskImageAttachment], scope: String?) -> AsyncThrowingStream<AskTurnEvent<UIRow>, any Error> {
            AsyncThrowingStream { $0.finish() }
        }

        func offer(_ card: AskProposal, about titles: [String], for question: String) -> AsyncThrowingStream<AskTurnEvent<UIRow>, any Error> {
            AsyncThrowingStream { continuation in
                Task {
                    await park.wait()
                    continuation.yield(.answer(AskAnswer(text: "", proposal: card)))
                    continuation.finish()
                }
            }
        }

        @MainActor var status: AskModelStatus { WordsOnlyAsker().status }
        var hasKeptConversation: Bool { get async { false } }
        func stop() async {}
        func reset() async {}
        func prewarm() async {}
        func refreshStatus() async {}
    }
}

/// **When a reply leads to the list**: the chat can't do what was asked, or has
/// no model, in an app with something to choose from.
@MainActor @Suite(.hangBackstop) struct AskActionsOfferTests {
    private static let clear = AskAction<Void, String>(
        id: "clear", title: "Clear", systemImage: "trash", needs: .nothing, change: { .changed("Cleared.", undo: "") }, undo: { _ in .undone }
    )
    private static let open = AskAction<Void, Never>(id: "open", title: "Open", systemImage: "book", needs: .nothing, opens: .page)

    @Test func anAppWithNothingToChooseFromOffersNoList() {
        #expect(!makeStore(asker: ScriptedAsker()).offersActions(opens: true))
        var domain = UIDomain()
        domain.chatActions = AskChatActions(AskActionList { Self.open })
        // What opens something needs a host that opens it.
        #expect(makeStore(domain: domain, asker: ScriptedAsker()).offersActions(opens: true))
        #expect(!makeStore(domain: domain, asker: ScriptedAsker()).offersActions(opens: false))
        domain.chatActions = AskChatActions(AskActionList { Self.clear })
        #expect(makeStore(domain: domain, asker: ScriptedAsker()).offersActions(opens: false))
        // The list is there whether or not a request in words is read.
        domain.chatActions = AskChatActions(AskActionList { Self.clear }, readsOrders: .never)
        #expect(makeStore(domain: domain, asker: ScriptedAsker()).offersActions(opens: false))
    }

    @Test func noModelLeadsToTheListAndAnyOtherFailureDoesnt() async {
        let store = makeStore(asker: ScriptedAsker(.init(error: AskError.modelUnavailable(.deviceNotEligible))))
        #expect(!store.leadsToActions)
        store.ask("Lend Dune to Sam")
        await settle(store)
        #expect(store.leadsToActions)
        let other = makeStore(asker: ScriptedAsker(.init(error: AskError.privateCloudUnreachable)))
        other.ask("Lend Dune to Sam")
        await settle(other)
        #expect(!other.leadsToActions)
    }

    @Test func anAnswerLeadsToItOnlyWhereItSaysSo() async {
        var cannot = AskAnswer<UIRow>.of("That can't be done in this chat.")
        cannot.leadsToActions = true
        let asker = ScriptedAsker(.init(events: [.answer(cannot)]))
        let store = makeStore(asker: asker)
        store.ask("Sell Dune")
        await settle(store)
        #expect(store.leadsToActions)
        asker.script(.init(events: [.tier(.onDevice), .answer(.of("Three of them."))]))
        store.ask("What do I own?")
        await settle(store)
        #expect(!store.leadsToActions)
    }
}

/// How a length of time is chosen as a number and a unit, and how a list is
/// searched.
struct AskActionControlTests {
    private let day: ClosedRange<Duration> = .seconds(60) ... .seconds(86_400)

    @Test func theUnitsAreThoseTheRangeHolds() {
        #expect(AskLengthUnit.offered(in: day) == [.minutes, .hours, .days])
        #expect(AskLengthUnit.offered(in: .seconds(900) ... .seconds(2_700)) == [.minutes])
        #expect(AskLengthUnit.offered(in: .seconds(1) ... .seconds(30)) == [.seconds])
        // Unless it takes the smaller one to say what is chosen.
        #expect(AskLengthUnit.offered(in: day, with: .seconds(90)) == [.seconds, .minutes, .hours, .days])
        #expect(AskLengthUnit.minutes.amounts(in: .seconds(90) ... .seconds(200)) == 2...3)
        #expect(AskLengthUnit.hours.amounts(in: .seconds(60) ... .seconds(3_599)) == nil)
    }

    @Test func aLengthIsShownInTheLargestUnitItIsWholeIn() {
        #expect(AskLengthUnit.of(.seconds(7_200), in: day) == .hours)
        #expect(AskLengthUnit.of(.seconds(5_400), in: day) == .minutes)
        #expect(AskLengthUnit.of(.seconds(61), in: day) == .seconds)
    }

    @Test func aPickerListsTwoDigitsAndWhatIsChosen() {
        #expect(AskLengthUnit.minutes.listed(in: day, with: 5) == Array(1...99))
        #expect(AskLengthUnit.minutes.listed(in: day, with: 240) == Array(1...99) + [240])
        #expect(AskLengthUnit.hours.listed(in: day, with: 5) == Array(1...24))
    }

    @Test func aPickerOpensOnALengthInItsRange() {
        #expect(AskLengthUnit.opensOn(day) == .seconds(3_600))
        #expect(AskLengthUnit.opensOn(.seconds(900) ... .seconds(2_700)) == .seconds(900))
        #expect(AskLengthUnit.opensOn(.seconds(86_400) ... .seconds(604_800)) == .seconds(86_400))
    }

    @Test func aSearchFindsEveryWordInAnyOrder() {
        #expect(AskActionSearch.finds("", in: ["Mark as Lent"]))
        #expect(AskActionSearch.finds("lent mark", in: ["Mark as Lent", nil]))
        #expect(AskActionSearch.finds("loans lent", in: ["Mark as Lent", "Loans"]))
        #expect(AskActionSearch.finds("cafe", in: ["Café"]))
        #expect(!AskActionSearch.finds("lent book", in: ["Mark as Lent"]))
    }
}

#endif
