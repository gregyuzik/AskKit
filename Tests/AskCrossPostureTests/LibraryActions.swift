// docs/ACTIONS.md shows this file's code word for word, and
// scripts/check-readme-sample.py fails when its copy differs, so the two change
// together. Tests/AskReadmeApproachableTests links to it, to build it under the
// settings of Xcode's app template too.

import AppIntents
import AskActions
import AskActionsTesting
import AskCore
import AskIntents
import SwiftUI
import Testing

/// What any app has: its own store, which knows nothing of actions.
@MainActor @Observable
final class Library {
    static let shared = Library()

    private(set) var titles = ["b1": "Dune", "b2": "Emma"]
    private(set) var borrowers: [String: String] = [:]
    private(set) var holds: [String: Duration] = [:]
    private(set) var sortsByAuthor = false
    private(set) var details: [String: [BookField: String]] = ["b1": [.shelf: "By the door"]]
    private(set) var quietHours: AskHours?

    func setBorrower(_ borrower: String?, of book: String) { borrowers[book] = borrower }
    func setHold(_ length: Duration?, on book: String) { holds[book] = length }
    func setSortsByAuthor(_ isOn: Bool) { sortsByAuthor = isOn }
    func setTitle(_ title: String, of book: String) { titles[book] = title }
    func setDetail(_ field: BookField, of book: String, to text: String?) { details[book, default: [:]][field] = text }
    func setQuietHours(_ hours: AskHours?) { quietHours = hours }
}

/// Which book was lent, and who had it before and since.
nonisolated struct Loan: Codable {
    let book: String
    let borrower: AskRewrite<String?>
}

nonisolated struct LibraryActions: Sendable {
    let library: Library

    /// One of the library's books, which is what most of these need.
    var book: AskNeed<String> {
        .thing("book").found(among: books).refusing { @MainActor id in
            library.titles[id] == nil ? String(localized: "That book isn't in your library.") : nil
        }
    }

    var lend: AskAction<(String, String), Loan> {
        AskAction(
            id: "lend",
            title: String(localized: "Mark as Lent"),
            systemImage: "book.closed",
            needs: .all(book, .text("borrower").asking(String(localized: "Who is it going to?"))),
            summary: { @MainActor book, borrower in
                library.titles[book].map { String(localized: "Lend \($0) to \(borrower)") }
            },
            change: { @MainActor book, borrower in
                let loan = Loan(book: book, borrower: AskRewrite(before: library.borrowers[book], after: borrower))
                library.setBorrower(borrower, of: book)
                return .changed(String(localized: "Lent to \(borrower)."), undo: loan)
            },
            undo: { @MainActor (loan: Loan) in
                guard library.titles[loan.book] != nil else { return .gone }
                return loan.borrower.putBack(over: library.borrowers[loan.book]) { library.setBorrower($0, of: loan.book) }
            }
        )
    }

    var sortByAuthor: AskAction<Bool, AskRewrite<Bool>> {
        AskAction(
            id: "sortByAuthor",
            title: String(localized: "Sort by Author"),
            systemImage: "arrow.up.arrow.down",
            needs: .onOff(),
            get: { @MainActor in library.sortsByAuthor },
            set: { @MainActor in library.setSortsByAuthor($0) },
            line: { $0 ? String(localized: "Sorted by author.") : String(localized: "Sorted by title.") }
        )
    }

    var statistics: AskAction<Void, Never> {
        AskAction(
            id: "statistics", title: String(localized: "Show Statistics"), systemImage: "chart.bar",
            needs: .nothing, opens: .page
        )
    }

    var all: AskActionList {
        AskActionList {
            AskActionSection(String(localized: "Your Books")) {
                lend
                hold
                title
            }
            AskActionSection(String(localized: "The Library")) {
                sortByAuthor
                statistics
            }
        }
    }
}

/// Which book is held, and for how long before and since.
nonisolated struct Hold: Codable {
    let book: String
    let length: AskRewrite<Duration?>
}

nonisolated extension LibraryActions {
    var hold: AskAction<(String, Duration), Hold> {
        AskAction(
            id: "hold",
            title: String(localized: "Put on Hold"),
            systemImage: "hourglass",
            needs: .all(book, .length("for", in: .seconds(86_400)...(.seconds(30 * 86_400)))),
            button: { _, length in
                String(localized: "Hold for \(length.formatted(.units(allowed: [.days, .hours], width: .wide)))")
            },
            consequence: { @MainActor book, _ in
                library.borrowers[book].map { String(localized: "\($0) has it now.") }
            },
            change: { @MainActor book, length in
                let hold = Hold(book: book, length: AskRewrite(before: library.holds[book], after: length))
                library.setHold(length, on: book)
                return .changed(String(localized: "On hold."), undo: hold)
            },
            undo: { @MainActor (hold: Hold) in
                hold.length.putBack(over: library.holds[hold.book]) { library.setHold($0, on: hold.book) }
            }
        )
    }
}

/// Which book was given another title, and what it was before and since.
nonisolated struct Retitling: Codable {
    let book: String
    let title: AskRewrite<String>
}

nonisolated extension LibraryActions {
    /// Named for the field it fills in, as the app's own form names it.
    var title: AskAction<(String, String), Retitling> {
        AskAction(
            id: "title",
            title: String(localized: "Title"),
            guide: "change the title of a book",
            systemImage: "character.cursor.ibeam",
            needs: .all(book, .line("title")),
            summary: { @MainActor book, title in
                library.titles[book].map { String(localized: "Rename \($0) to \(title)") }
            },
            button: { _, _ in String(localized: "Change Title") },
            change: { @MainActor book, title in
                guard let before = library.titles[book] else { throw AskActionFailure() }
                library.setTitle(title, of: book)
                return .changed(String(localized: "Renamed."), undo: Retitling(book: book, title: AskRewrite(before: before, after: title)))
            },
            undo: { @MainActor (change: Retitling) in
                guard let title = library.titles[change.book] else { return .gone }
                return change.title.putBack(over: title) { library.setTitle($0, of: change.book) }
            }
        )
        .startingFrom { @MainActor book in library.titles[book] }
    }
}

nonisolated enum BookField: String, CaseIterable, Codable {
    case shelf, source

    var title: String {
        switch self {
        case .shelf: String(localized: "Where it is kept")
        case .source: String(localized: "Where it came from")
        }
    }
}

/// Which of a book's details was written, and what it said before and since.
nonisolated struct DetailEdit: Codable {
    let book: String
    let field: BookField
    let text: AskRewrite<String?>
}

nonisolated extension LibraryActions {
    var detail: AskAction<(String, BookField, String?), DetailEdit> {
        AskAction(
            id: "detail",
            title: String(localized: "Edit Details"),
            systemImage: "pencil",
            needs: .all(book, .choice("field", BookField.allCases) { $0.title }, .optional(.line("text"))),
            change: { @MainActor book, field, text in
                let edit = DetailEdit(book: book, field: field, text: AskRewrite(before: library.details[book]?[field], after: text))
                library.setDetail(field, of: book, to: text)
                return .changed(String(localized: "Saved."), undo: edit)
            },
            undo: { @MainActor (edit: DetailEdit) in
                edit.text.putBack(over: library.details[edit.book]?[edit.field]) { library.setDetail(edit.field, of: edit.book, to: $0) }
            }
        )
        .startingFrom { @MainActor book, field in library.details[book]?[field] }
    }

    var quietHours: AskAction<AskHours, AskRewrite<AskHours?>> {
        AskAction(
            id: "quietHours",
            title: String(localized: "Set Quiet Hours"),
            systemImage: "moon",
            needs: .hours("hours"),
            change: { @MainActor hours in
                let before = library.quietHours
                library.setQuietHours(hours)
                return .changed(String(localized: "Quiet hours are on."), undo: AskRewrite(before: before, after: hours))
            },
            undo: { @MainActor (hours: AskRewrite<AskHours?>) in hours.putBack(over: library.quietHours) { library.setQuietHours($0) } }
        )
        .startingFrom { @MainActor in library.quietHours }
        .suggesting { AskHours("22:00-07:00") }
    }

    /// Says how things are, and has nothing to undo.
    var countLoans: AskAction<Void, Never?> {
        AskAction(
            id: "countLoans", title: String(localized: "Count What Is Lent"), systemImage: "number", needs: .nothing,
            change: { @MainActor in .unchanged(String(localized: "\(library.borrowers.count) lent.")) }, undo: { _ in .gone }
        )
    }
}

nonisolated extension LibraryActions {
    /// The books there are, for the chat to list and to find one among.
    @MainActor func books() async -> [AskThing] {
        library.titles.map { AskThing($0.key, $0.value) }.sorted { $0.title < $1.title }
    }

    /// What the chat can do, what readers ask of it that it can't, and what its
    /// model answers from the domain's tools.
    var forChat: AskChatActions {
        AskChatActions(all, uncovered: [
            AskUncoveredAction("sell", guide: "sell a book or give it away"),
            AskUncoveredAction("buy", guide: "buy a new book", line: String(localized: "New books are in the Shop.")),
            .answeredInChat("find", guide: "show, list, count or suggest some of their books, to read here in the chat")
        ])
    }
}

nonisolated extension LibraryActions {
    @MainActor func people() async -> [AskThing] {
        Set(library.borrowers.values).sorted().map { AskThing($0, $0) }
    }

    /// "Show Dune", "show Ana" and "show them all": one verb.
    var toShow: AskActionList {
        AskActionList {
            AskAction(
                id: "showBook", title: String(localized: "Show Book"), guide: "show a book or somebody who has one",
                systemImage: "book", needs: book, opens: .page
            )
            .known(as: "show")
            .openingOneItem()
            AskAction(
                id: "showBorrower", title: String(localized: "Show Borrower"),
                systemImage: "person", needs: AskNeed<String>.thing("person").found(among: people), opens: .page
            )
            .known(as: "show")
            AskAction(
                id: "showLent", title: String(localized: "Show Everything Lent"), guide: "show every book that is lent",
                systemImage: "tray.full", needs: .nothing, opens: .page
            )
            .known(as: "show", whenNothingIsNamed: true)
        }
    }
}

nonisolated extension LibraryActions {
    /// All of it to choose from, and less of it in words.
    var withFewerWords: AskChatActions {
        AskChatActions(
            all,
            inWords: AskActionList {
                AskActionSection(String(localized: "Your Books"), guide: "lending a book and keeping one aside") {
                    lend
                    hold.known(as: "keep_aside")
                }
                AskActionSection(String(localized: "The Library")) { statistics }
            },
            uncovered: forChat.uncovered
        )
    }
}

nonisolated extension LibraryActions {
    /// The list to choose from, and no request read for an order.
    var toChooseFrom: AskChatActions { AskChatActions(all, readsOrders: .never) }

    /// The same list, and requests read in the languages they were read well in.
    var forMeasuredLanguages: AskChatActions {
        AskChatActions(all, uncovered: forChat.uncovered, readsOrders: .in("en", "de", "ja"))
    }
}

nonisolated extension LibraryActions {
    /// What a reader types word for word as the app has it is a card at once.
    var inTheAppsWords: AskChatActions {
        AskChatActions(
            AskActionList {
                lend.titled { String(localized: "Lend \($0)") }
                hold
                    .titled { String(localized: "Put \($0) on hold") }
                    .titled { String(localized: "Reserve \($0)") }
                    .titled { String(localized: "Put \($0) on hold for \($1)") }
                sortByAuthor.titled(on: String(localized: "Sort by author"), off: String(localized: "Sort by title"))
                statistics
            },
            readsTitles: true
        )
    }
}

nonisolated extension LibraryActions {
    /// "Put Dune on hold and lend Emma" is two cards, one after the other.
    var severalAtOnce: AskChatActions {
        AskChatActions(inTheAppsWords.list, uncovered: forChat.uncovered, readsTitles: true, readsSeveral: true)
    }
}

struct LendButton: View {
    let book: String
    let borrower: String
    let actions: LibraryActions

    @State private var failure: String?
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        Button(actions.lend.title, systemImage: actions.lend.systemImage) {
            Task.immediate { await lend() }
        }
        .alert(failure ?? "", isPresented: Binding { failure != nil } set: { _ in failure = nil }) {}
    }

    private func lend() async {
        do {
            try await actions.all.run(actions.lend.request(book, borrower), undoManager: undoManager)
        } catch {
            failure = error.line
        }
    }
}

struct LendBookIntent: UndoableIntent {
    static let title: LocalizedStringResource = "Lend a Book"
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Book") var book: BookEntity
    @Parameter(title: "Borrower") var borrower: String

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let actions = LibraryActions(library: .shared)
        let done = try await run(actions.lend.request(book.id, borrower), of: actions.all)
        return .result(dialog: "\(done.line)")
    }
}

struct LendBooksIntent: UndoableIntent {
    static let title: LocalizedStringResource = "Lend Books"
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Books") var books: [BookEntity]
    @Parameter(title: "Borrower") var borrower: String

    @MainActor func perform() async throws -> some IntentResult {
        let actions = LibraryActions(library: .shared)
        try await run(books.map { actions.lend.request($0.id, borrower) }, of: actions.all)
        return .result()
    }
}

struct LibraryScene: Scene {
    var body: some Scene {
        WindowGroup {
            LendButton(book: "b1", borrower: "Ana", actions: LibraryActions(library: .shared))
                .askUndoesIntents()
        }
    }
}

/// The app's own entity, which its other intents take too.
nonisolated struct BookEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Book"
    static let defaultQuery = BookEntityQuery()

    let id: String
    var title = ""
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

nonisolated struct BookEntityQuery: EntityQuery {
    @MainActor func entities(for identifiers: [String]) async throws -> [BookEntity] {
        identifiers.compactMap { id in Library.shared.titles[id].map { BookEntity(id: id, title: $0) } }
    }
}

@MainActor @Suite struct LibraryActionTests {
    @Test func everyActionCanBeTakenBack() async {
        let library = Library(), actions = LibraryActions(library: library)
        let problems = await actions.all.problems(
            with: [
                AskActionSample(actions.lend.request("b1", "Ana")) { @MainActor in library.setBorrower("Ben", of: "b1") },
                AskActionSample(actions.hold.request("b1", .seconds(7 * 86_400))) { @MainActor in library.setHold(nil, on: "b1") },
                AskActionSample(actions.title.request("b1", "Arrakis")) { @MainActor in library.setTitle("Dune", of: "b1") },
                AskActionSample(actions.sortByAuthor.request(true)) { @MainActor in library.setSortsByAuthor(false) },
                AskActionSample(opening: actions.statistics.request())
            ],
            reading: {
                [AnyHashable(library.borrowers), AnyHashable(library.holds), AnyHashable(library.titles), AnyHashable(library.sortsByAuthor)]
            }
        )
        #expect(problems.isEmpty, "\(problems)")
    }

    /// What the chat finds a book by, and what it has to say of its actions:
    /// none that nothing finds a thing for, and no id twice.
    @Test func aBookIsFoundByItsWords() async {
        let actions = LibraryActions(library: Library()), need = actions.lend.needs.first
        #expect(await need?.things(for: AskThingWords("dune", in: "Lend dune to Ana")) == [AskThing("b1", "Dune")])
        #expect(await need?.things(for: AskThingWords("Ulysses", in: "Lend Ulysses to Emma")) == [])
        #expect(need?.canBeFound == true && actions.lend.needs.last?.question == "Who is it going to?")
        #expect(actions.forChat.uncovered.map(\.id) == ["sell", "buy", "find"])
        #expect(actions.forChat.uncovered.map(\.isAnsweredInChat) == [false, false, true])
        #expect(actions.forChat.list.actions.count == 5 && actions.forChat.uncovered.first?.line == nil)
    }

    /// Actions of one name are each on the list, and what each is about tells
    /// them apart.
    @Test func oneVerbIsSeveralActions() async {
        let library = Library(), show = LibraryActions(library: library).toShow
        library.setBorrower("Ana", of: "b1")
        #expect(show.mistakes.isEmpty && show.actions.map(\.id) == ["showBook", "showBorrower", "showLent"])
        #expect(Set(show.actions.map(\.name)) == ["show"])
        #expect(await show["showBorrower"]?.needs.first?.things(for: AskThingWords("Ana", in: "Show Ana")).map(\.title) == ["Ana"])
    }

    /// The list is the same whoever's requests are read.
    @Test func theListComesFirst() {
        let actions = LibraryActions(library: Library())
        #expect(actions.forChat.readsOrders == .always && actions.toChooseFrom.readsOrders == .never)
        #expect(actions.forMeasuredLanguages.readsOrders == .in("en", "de", "ja"))
        #expect(actions.toChooseFrom.list.actions.map(\.id) == actions.forMeasuredLanguages.list.actions.map(\.id))
    }

    /// What the list in the chat shows, and what a form in it starts from.
    @Test func theActionsAreAListToChooseFrom() async {
        let library = Library(), actions = LibraryActions(library: library)
        #expect(actions.all.sections.map(\.title) == ["Your Books", "The Library"])
        #expect(await actions.lend.needs.first?.things() == [AskThing("b1", "Dune"), AskThing("b2", "Emma")])
        #expect(await actions.all.valuesNow(for: AskActionRequest(action: "title", values: ["book": .text("b1")])) == ["title": .text("Dune")])
        #expect(await actions.all.button(of: actions.title.request("b1", "Arrakis")) == "Change Title")
    }

    /// A form starts from what the book and the field say together, and from the
    /// night where no hours are set.
    @Test func aFormStartsFromTwoChoicesOrASuggestion() async throws {
        let library = Library(), actions = LibraryActions(library: library), anHour = try #require(AskHours("00:00-01:00"))
        let list = AskActionList { actions.detail; actions.quietHours; actions.countLoans }
        let shelf = AskActionRequest(action: "detail", values: ["book": .text("b1"), "field": .text("shelf")])
        #expect(await list.valuesNow(for: shelf) == ["text": .text("By the door")])
        #expect(await list.valuesNow(for: AskActionRequest(action: "detail", values: ["book": .text("b1")])).isEmpty)
        #expect(await list.valuesNow(for: AskActionRequest(action: "quietHours")).isEmpty)
        #expect(await list.valuesSuggested(for: AskActionRequest(action: "quietHours")) == ["hours": .text("22:00-07:00")])

        let problems = await list.problems(
            with: [
                AskActionSample(actions.detail.request("b1", .shelf, "In the hall")) { @MainActor in library.setDetail(.shelf, of: "b1", to: nil) },
                AskActionSample(actions.quietHours.request(anHour)) { @MainActor in library.setQuietHours(nil) },
                AskActionSample(changingNothing: actions.countLoans.request())
            ],
            reading: { [AnyHashable(library.details), AnyHashable(library.quietHours), AnyHashable(library.borrowers)] }
        )
        #expect(problems.isEmpty, "\(problems)")
    }

    @Test func aCardSaysWhatWasAskedFor() async {
        let library = Library(), actions = LibraryActions(library: library)
        library.setBorrower("Ana", of: "b1")
        let week = actions.hold.request("b1", .seconds(7 * 86_400))
        #expect(await actions.all.button(of: week)?.isEmpty == false)
        #expect(await actions.all.consequence(of: week) == "Ana has it now.")
        #expect(await actions.hold.refusal(knowing: "b1") == nil)
        #expect(await actions.hold.refusal(knowing: "b3")?.line == "That book isn't in your library.")
    }

    /// Run as the system runs it, but with no undo manager: only the system
    /// hands an intent one.
    @Test func anIntentRunsAnAction() async throws {
        let intent = LendBookIntent()
        intent.book = BookEntity(id: "b2")
        intent.borrower = "Ana"
        _ = try await intent.perform()
        #expect(Library.shared.borrowers["b2"] == "Ana")
        intent.book = BookEntity(id: "b3")
        let failure = await #expect(throws: AskActionFailure.self) { try await intent.perform() }
        #expect(failure?.line == "That book isn't in your library.")
        #expect(AskIntentUndo.shared.isWaiting)

        // Several at once are one undo, in the window that comes next.
        let several = LendBooksIntent()
        several.books = [BookEntity(id: "b1")]
        several.borrower = "Ben"
        _ = try await several.perform()
        let window = UndoManager()
        AskIntentUndo.shared.handOver(to: window) { _ in }
        #expect(!AskIntentUndo.shared.isWaiting)
        for book in ["b1", "b2"] {
            window.undo()
            for _ in 0..<10_000 where Library.shared.borrowers[book] != nil { await Task.yield() }
            #expect(Library.shared.borrowers[book] == nil)
        }
        #expect(!window.canUndo)
        _ = LendButton(book: "b1", borrower: "Ana", actions: LibraryActions(library: .shared)).askUndoesIntents { _ in }
    }
}
