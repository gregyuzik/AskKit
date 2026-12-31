@testable import AskActions
import Foundation
import Testing

/// A shelf of books to try actions on: what is on it is all there is to
/// compare.
@MainActor
final class Shelf {
    struct Book: Equatable {
        var name: String
        var borrower: String?
        var rating: Int?
    }

    var books: [String: Book] = ["dune": Book(name: "Dune"), "emma": Book(name: "Emma")]
    /// Who has "dune" and who has "emma".
    var borrowers: [String?] { [books["dune"]?.borrower, books["emma"]?.borrower] }
    var theme = Theme.plain
    /// Whether the next save goes wrong.
    var isFull = false
    var isClosed = false

    nonisolated enum Theme: String, CaseIterable, Codable {
        case plain, night
    }

    nonisolated struct Loan: Codable, Equatable {
        let book: String
        let borrower: String
    }

    nonisolated struct Full: Error {}

    // MARK: Its actions

    nonisolated var lend: AskAction<(String, String), Loan> {
        AskAction(
            id: "lend",
            title: "Mark as Lent",
            detail: "It stays with your books.",
            guide: "mark a book as lent out",
            systemImage: "book.closed",
            needs: .all(.thing("book"), .text("borrower", upTo: 20)),
            summary: { @MainActor [self] book, borrower in books[book].map { "Lend \($0.name) to \(borrower)" } },
            refusal: { @MainActor [self] input in
                if isClosed { return "The shelf is closed." }
                guard let (book, _) = input else { return nil }
                return books[book] == nil ? "That book isn't here." : nil
            },
            change: { @MainActor [self] book, borrower in
                guard !isFull else { throw Full() }
                guard books[book]?.borrower == nil else { return .unchanged("It's lent already.") }
                books[book]?.borrower = borrower
                return .changed("Lent.", undo: Loan(book: book, borrower: borrower))
            },
            undo: { @MainActor [self] (loan: Loan) in
                guard let book = books[loan.book] else { return .gone }
                guard book.borrower == loan.borrower else { return .changedSince }
                guard !isFull else { throw Full() }
                books[loan.book]?.borrower = nil
                return .undone
            }
        )
    }

    nonisolated var pickTheme: AskAction<Theme, AskRewrite<Theme>> {
        AskAction(
            id: "theme", title: "Change Theme", systemImage: "paintpalette",
            needs: .choice("theme", Theme.allCases) { $0.rawValue.capitalized },
            get: { @MainActor [self] in theme },
            set: { @MainActor [self] in if !isFull { theme = $0 } },
            line: { "The theme is \($0.rawValue)." }
        )
    }

    /// Opens an editor, whose save can be undone.
    nonisolated var rate: AskAction<String, AskRewrite<Int?>> {
        AskAction(
            id: "rate", title: "Rate", systemImage: "star", needs: .thing("book"), opens: .sheet,
            undo: { @MainActor [self] (rating: AskRewrite<Int?>) in
                guard let dune = books["dune"] else { return .gone }
                return rating.putBack(over: dune.rating) { books["dune"]?.rating = $0 }
            }
        )
    }

    nonisolated var statistics: AskAction<Void, Never> {
        AskAction(id: "statistics", title: "Show Statistics", systemImage: "chart.bar", needs: .nothing, opens: .page)
    }

    nonisolated var actions: AskActionList {
        AskActionList {
            lend
            pickTheme
            rate
            statistics
        }
    }
}

/// What undos came to, in the order they were told of.
@MainActor
final class Outcomes {
    var all: [AskUndoOutcome] = []
}

/// Waits for what an undo manager set going, which it doesn't wait for.
@MainActor
func settled(_ isSo: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    for _ in 0..<10_000 where !isSo() { await Task.yield() }
    #expect(isSo(), sourceLocation: sourceLocation)
}

/// `value` as a chat or a file keeps it, read back.
func kept<Value: Codable>(_ value: Value) throws -> Value {
    try JSONDecoder().decode(Value.self, from: JSONEncoder().encode(value))
}
