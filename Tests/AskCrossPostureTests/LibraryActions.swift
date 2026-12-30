// docs/ACTIONS.md shows this file's code word for word, and
// scripts/check-readme-sample.py fails when its copy differs, so the two change
// together. Tests/AskReadmeApproachableTests links to it, to build it under the
// settings of Xcode's app template too.

import AppIntents
import AskActions
import AskActionsTesting
import SwiftUI
import Testing

/// What any app has: its own store, which knows nothing of actions.
@MainActor @Observable
final class Library {
    static let shared = Library()

    private(set) var titles = ["b1": "Dune", "b2": "Emma"]
    private(set) var borrowers: [String: String] = [:]
    private(set) var sortsByAuthor = false

    func setBorrower(_ borrower: String?, of book: String) { borrowers[book] = borrower }
    func setSortsByAuthor(_ isOn: Bool) { sortsByAuthor = isOn }
}

/// Which book was lent, and who had it before and since.
nonisolated struct Loan: Codable {
    let book: String
    let borrower: AskRewrite<String?>
}

nonisolated struct LibraryActions: Sendable {
    let library: Library

    var lend: AskAction<(String, String), Loan> {
        AskAction(
            id: "lend",
            title: String(localized: "Mark as Lent"),
            systemImage: "book.closed",
            needs: .all(.thing("book"), .text("borrower")),
            summary: { @MainActor book, borrower in
                library.titles[book].map { String(localized: "Lend \($0) to \(borrower)") }
            },
            refusal: { @MainActor input in
                guard let (book, _) = input, library.titles[book] == nil else { return nil }
                return String(localized: "That book isn't in your library.")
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
            lend
            sortByAuthor
            statistics
        }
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
        let actions = LibraryActions(library: .shared), request = actions.lend.request(book.id, borrower)
        if actions.lend.isConfirmedFirst, let summary = await actions.all.summary(of: request) {
            try await requestConfirmation(dialog: "\(summary)")
        }
        let done = try await actions.all.run(request, undoManager: undoManager)
        return .result(dialog: "\(done.line)")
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
                AskActionSample(actions.sortByAuthor.request(true)) { @MainActor in library.setSortsByAuthor(false) },
                AskActionSample(opening: actions.statistics.request())
            ],
            reading: { [AnyHashable(library.borrowers), AnyHashable(library.sortsByAuthor)] }
        )
        #expect(problems.isEmpty, "\(problems)")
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
    }
}
