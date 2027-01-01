#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
@testable import AskCore

/// A few books and what can be done with them, for a chat that takes orders.
@MainActor
final class BookActions {
    nonisolated struct Book: Sendable {
        let id: String
        let title: String
        var year: String?
        var borrower: String?
    }

    nonisolated enum Theme: String, CaseIterable { case plain, night }

    var books: [Book]
    /// What was done, in order.
    var done: [String] = []
    /// Whether a lookup never comes back.
    let lookup = TestHold()

    init(_ books: [Book] = [
        Book(id: "dune", title: "Dune", year: "1965"), Book(id: "messiah", title: "Dune Messiah", year: "1969"),
        Book(id: "emma", title: "Emma", borrower: "Ana"), Book(id: "hobbit", title: "The Hobbit", borrower: "Leo")
    ]) {
        self.books = books
    }

    nonisolated private func find(_ words: AskThingWords) async -> [AskThing] {
        await lookup.pass()
        return words.matches(among: await shelf())
    }

    private func shelf() async -> [AskThing] { books.map { AskThing($0.id, $0.title, detail: $0.year) } }

    nonisolated private func action<Input: Sendable>(
        _ id: String, _ title: String, needs: AskNeed<Input>, _ summary: @escaping @Sendable (Input) -> String
    ) -> AskAction<Input, String> {
        AskAction(
            id: id, title: title, guide: title.lowercased(), systemImage: "book", needs: needs,
            summary: { summary($0) },
            change: { @MainActor [self] input in
                done.append(summary(input))
                return .changed("Done.", undo: summary(input))
            },
            undo: { @MainActor [self] (change: String) in
                guard let index = done.lastIndex(of: change) else { return .gone }
                done.remove(at: index)
                return .undone
            }
        )
    }

    nonisolated private var book: AskNeed<String> { .thing("book").found { [self] in await find($0) }.listed(by: shelf) }

    private nonisolated enum Shelf: String, CaseIterable { case art, fiction, poetry }

    nonisolated var actions: AskChatActions {
        let list = AskActionList {
            action("lend", "Mark as Lent", needs: .all(book.refusing { @MainActor [self] id in
                books.first { $0.id == id }?.borrower.map { "\($0) has it." }
            }, .text("borrower", upTo: 20).asking("Lend it to whom?"))) { "Lend \($0.0) to \($0.1)" }
            action("return", "Mark as Returned", needs: book.refusing { @MainActor [self] id in
                books.first { $0.id == id && $0.borrower == nil }.map { "\($0.title) isn't lent." }
            }) { "\($0) is back" }
            action("delete", "Delete Books", needs: .things("book", upTo: 3).found { [self] in await find($0) }.listed(by: shelf)) { "Delete \($0.joined(separator: ", "))" }
            action("rate", "Rate", needs: .all(book, .number("stars", in: 1...5))) { "Rate \($0.0) \($0.1)" }
            action("quiet", "Quiet Hours", needs: .hours("hours")) { "Quiet \($0.from) to \($0.until)" }
            action("remind", "Remind Me", needs: .length("length", in: .seconds(60) ... .seconds(86_400))) { "In \($0.components.seconds) s" }
            action("theme", "Change Theme", needs: .choice("theme", Theme.allCases) { $0.rawValue.capitalized }) { "Theme \($0.rawValue)" }
            action("shelves", "Show Shelves", needs: .choices("shelves", Shelf.allCases) { $0.rawValue.capitalized }) { "Show \($0.map(\.rawValue).joined(separator: ", "))" }
            action("clear", "Clear the History", needs: .nothing) { _ in "Clear it" }
        }
        return AskChatActions(list, uncovered: [
            AskUncoveredAction("sell", guide: "sell a book", line: "Selling is done in the shop."),
            AskUncoveredAction("print", guide: "print a label")
        ])
    }
}

nonisolated extension BookActions {
    /// The same in three sections, one of them with a few more that nobody asks
    /// for here: long enough for an order to be read twice.
    var manyActions: AskActionList {
        let all = actions.list.actions, loans = ["lend", "return"]
        return AskActionList {
            AskActionSection("Loans", guide: "lending books and getting them back") { all.filter { loans.contains($0.id) } }
            AskActionSection("Your Books") { all.filter { !loans.contains($0.id) } }
            AskActionSection("More") {
                for number in 1 ... AskChatActions.fewestToReadTwice {
                    AskAction(id: "more_\(number)", title: "More \(number)", systemImage: "book", needs: .nothing, opens: .page)
                }
            }
        }
    }

    /// Those, with two of one name: a book to tidy, and all there is where none
    /// is named.
    var tidyingActions: AskActionList {
        AskActionList {
            manyActions.actions
            AskActionSection("Shelves") {
                action("tidy", "Tidy a Book", needs: book) { "Tidy \($0)" }
                action("tidy_all", "Tidy Up", needs: .nothing) { _ in "Tidy up" }.known(as: "tidy", whenNothingIsNamed: true)
            }
        }
    }
}

/// The form ahead of a pick as the model writes it: what kind of request it is.
nonisolated func told(_ kind: AskPickWords.Kind) -> Result<String, any Error> { .success(#"{"kind":"\#(kind.rawValue)"}"#) }
nonisolated let anOrder = told(.wantsItDone), aQuestion = told(.asksSomething)

/// A pick as the model writes it. It says the kind too where no form ahead has
/// told an order: for what follows a question of the app's, and for a request to
/// go and look.
nonisolated func picked(_ action: String, _ thing: String = "", kind: String? = nil, second: String = "none") -> Result<String, any Error> {
    .success(#"{\#(field(kind))"action":"\#(action)","thing":"\#(thing)","second":"\#(second)"}"#)
}

nonisolated private func field(_ kind: String?) -> String { kind.map { #""kind":"\#($0)","# } ?? "" }

/// The two forms of a second reading as the model writes them: the part, by its
/// place, and the action in it. What an order is for if it is for neither
/// reading's action is written as the second.
nonisolated func part(_ number: Int, kind: String? = nil) -> Result<String, any Error> {
    .success(#"{\#(field(kind))"part":"part_\#(number)"}"#)
}

nonisolated func again(_ action: String, _ thing: String = "") -> Result<String, any Error> {
    .success(#"{"action":"\#(action)","thing":"\#(thing)"}"#)
}

/// The check of an order as the model writes it.
nonisolated func checked(_ action: String) -> Result<String, any Error> { .success(#"{"action":"\#(action)"}"#) }

/// A form of values as the model writes it.
nonisolated func filled(_ json: String) -> Result<String, any Error> { .success(json) }

#endif
