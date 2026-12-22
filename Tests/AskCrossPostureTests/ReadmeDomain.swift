// README.md's Adopt section shows this file's code word for word, and
// scripts/check-readme-sample.py fails when its copy differs, so the two change
// together. AskReadmeApproachableTests builds it too, under the approachable
// posture, through a symlink to this path (Package.swift).
#if canImport(FoundationModels) && !os(tvOS)

import AskCore
import Foundation
import FoundationModels

/// One book on the reader's shelf. Every type here is `nonisolated`, because
/// AskKit uses them off the main actor.
nonisolated struct Book: AskRow {
    let id: String
    let title: String
    let author: String

    var displayTitle: String { title }

    /// Stands in for the app's own store.
    static let shelf = [
        Book(id: "b1", title: "The Dispossessed", author: "Ursula K. Le Guin"),
        Book(id: "b2", title: "Housekeeping", author: "Marilynne Robinson"),
        Book(id: "b3", title: "A Pattern Language", author: "Christopher Alexander"),
        Book(id: "b4", title: "1984", author: "George Orwell")
    ]
}

/// The search's arguments: the model fills them in, or the app for the grounded retry.
/// A list, so a question about several books searches once, not once for each.
@Generable
nonisolated struct BookQuery: Sendable {
    @Guide(
        description: "Titles or authors from the question, one short, literal entry for each book to find.",
        .maximumCount(8)
    )
    var queries: [String]
}

/// The one lookup: the model's tool, and the grounded retry's search.
nonisolated struct SearchBooks: Tool {
    let name = "search_books"
    let description = """
        Search the reader's books by a title or an author. \
        Call this before answering anything about what they own.
        """

    let context: AskToolContext<Book>

    // `@concurrent`, or the lookup runs on its caller's actor.
    @concurrent func call(arguments: BookQuery) async throws -> String {
        // Notes the call, finishes it however the lookup ends, then reports what it read.
        await context.withToolCall(.searching(scope: nil)) { collector in
            // A one-letter word, such as "a" or "I", names nothing to look for.
            let asked = arguments.queries
                .map { Self.words($0).filter { $0.count > 1 } }
                .filter { !$0.isEmpty }
            // A book needs every word of one entry, so a question's "the" can't narrow it to one title.
            // The trade: "books by Le Guin" reads the whole shelf, which still names the author.
            let matches = Book.shelf.filter { book in
                let words = Self.words("\(book.title) \(book.author)")
                return asked.contains { $0.isSubset(of: words) }
            }
            // Nothing matched, as for "How many books do I own?": the whole shelf, to count.
            let found = matches.isEmpty ? Book.shelf : matches
            let shown = Array(found.prefix(context.rowLimit))
            // An answer's tiles resolve only against recorded rows.
            await collector.record(rows: shown)
            let reply = Self.render(shown, of: found.count, matched: !matches.isEmpty)
            return (reply, report: .reading(shown: shown.count, total: found.count, scope: nil))
        }
    }

    // Whole words of letters or digits, ignoring case and accents: "garcia marquez" finds
    // "García Márquez", "1984" is a word, and "le" isn't found inside "Alexander".
    private static func words(_ text: String) -> Set<String> {
        let words = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return Set(words.map {
            $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        })
    }

    // Every field clamped, so none can spell a tag to the model, and no fence of its own.
    private static func render(_ shown: [Book], of total: Int, matched: Bool) -> String {
        guard !shown.isEmpty else { return "The shelf is empty." }
        var lines = matched ? [] : ["No book matched, so this is the whole shelf."]
        lines += shown.map { book in
            [book.title, book.author]
                .map { AskPrompt.clamp($0, AskPrompt.shortClamp) }
                .joined(separator: " | ")
        }
        if total > shown.count { lines.append("(+\(total - shown.count) more not shown)") }
        return lines.joined(separator: "\n")
    }
}

/// Everything about Ask that is this app's rather than AskKit's.
nonisolated struct LibraryDomain: AskDomain {
    typealias Row = Book
    typealias SearchArguments = BookQuery

    let brand = AskBrand(
        title: "Ask My Library",
        appDirectory: "MyLibrary",
        logSubsystem: "com.example.mylibrary",
        help: "Gets answers about your books",
        firstScreenHeadline: "Ask about your books",
        firstScreenSentence: "Find, count and compare what is on your shelves.",
        nothingToAskCopy: "Add a book to start asking.",
        disclosureSentence: "Questions are answered on this device.",
        scopeCaveat: "Ask reads only your library. It can't search the web, and it can be wrong."
    )

    func overview() async -> AskOverview {
        let books = AskOverview.Scope(id: "books", name: "books", count: Book.shelf.count)
        return AskOverview(scopes: [books], total: Book.shelf.count)
    }

    func makeTools(_ context: AskToolContext<Book>) -> [any Tool] {
        [SearchBooks(context: context)]
    }

    func instructions(tier: AskTier, isConversation: Bool, answerLanguage: String?) -> String {
        // In English, naming no language: AskKit adds Apple's sentences for the locale
        // and the language.
        """
        Answer questions about the books one person owns. \
        Call search_books first, and name only titles it returns.
        """
    }

    func search(_ arguments: BookQuery, context: AskToolContext<Book>) async throws -> String {
        try await SearchBooks(context: context).call(arguments: arguments)
    }

    // Optional. Without it the first screen has its copy and the composer, and no chips.
    func starters(overview: AskOverview, window: Int) -> [AskStarter] {
        [
            AskStarter(text: "How many books do I own?"),
            AskStarter(text: "Which of my books is by Ursula K. Le Guin?")
        ]
    }
}

#endif

// Steps 2 to 4, where AskUI draws: iOS, macOS and visionOS. A block of its own,
// so its imports are a host file's: AskCore as well as AskUI, which doesn't
// re-export it.
#if canImport(FoundationModels) && (os(iOS) || os(macOS) || os(visionOS))

import AskCore
import AskUI
import SwiftUI

/// The one Ask, owned by the app and not by a view, so the thread outlives every view.
@MainActor
final class LibraryAsk {
    let store: AskConversationStore<LibraryDomain>

    init() {
        let domain = LibraryDomain()
        // `.declared` only if the entitlements file holds Private Cloud Compute's.
        let seam = AppleModelSeam.make(privateCloudCompute: .undeclared)
        let engine = AskEngine(domain: domain, seam: seam)
        store = AskConversationStore(engine: engine)
    }
}

/// The screen in a navigation stack, titled with the brand's title.
struct AskTab: View {
    let ask: LibraryAsk

    var body: some View {
        NavigationStack {
            AskScreen(store: ask.store)
                .navigationTitle(ask.store.brand.title)
        }
    }
}

#endif

#if canImport(FoundationModels) && !os(tvOS)

// MARK: - The test, which README.md doesn't show

import Testing

/// The README's domain, asked what the engine asks of it. Its wiring is compiled
/// here and not built: `AppleModelSeam.make` asks the system for its models,
/// which no test does.
@Suite(.timeLimit(.minutes(1))) struct ReadmeDomainTests {
    @MainActor
    @Test func theReadmesDomainAnswersWhatTheEngineAsksOfIt() async throws {
        let domain = LibraryDomain()
        let overview = await domain.overview()
        #expect(overview.total == 4)
        #expect(domain.starters(overview: overview, window: 3).count == 2)
        let instructions = domain.instructions(tier: .onDevice, isConversation: true, answerLanguage: "French")
        #expect(instructions.contains("search_books"))
        // No language sentence of the domain's own: AskKit opens the
        // instructions with Apple's.
        #expect(instructions == domain.instructions(tier: .onDevice, isConversation: true, answerLanguage: nil))
        #expect(!instructions.contains("French"))

        // The search the grounded retry runs, through the context the engine
        // builds for it: what it read lands in the collector, and what the
        // model is shown is clamped, with no fence of the tool's own.
        let collector = AskCollector<Book>()
        let context = AskToolContext(
            collector: collector, relay: AskActivityRelay(),
            rowLimit: 12, tier: .onDevice, isConversation: true
        )
        let reply = try await domain.search(BookQuery(queries: ["pattern"]), context: context)
        #expect(reply == "A Pattern Language | Christopher Alexander")
        #expect(await collector.rows == [Book.shelf[2]])
        #expect(await collector.toolCallCount == 1)

        // The words match whatever their case and accents.
        #expect(try await domain.search(BookQuery(queries: ["GUÍN"]), context: context) == "The Dispossessed | Ursula K. Le Guin")
    }

    /// The search an adopter copies, asked what its starters ask. A book
    /// matches only when its title and author hold every word of two letters
    /// or more of one entry, so a question's "the" or "le" doesn't narrow it to The
    /// Dispossessed or Le Guin, in English or in French. A question no book
    /// holds every word of, such as "How many books do I own?", reads the
    /// whole shelf and says so, so the answer can count it rather than call
    /// the shelf empty. A word matches only a whole word of a title or an
    /// author, so neither "K" nor "Le" is found inside "Housekeeping" or
    /// "Alexander"; a one-letter word, such as the "A" of "A Pattern
    /// Language", matches nothing; and digits make a word, so "1984" finds it.
    @MainActor
    @Test func theReadmesSearchListsTheShelfWhenNoWordNarrowsIt() async throws {
        let domain = LibraryDomain()
        let collector = AskCollector<Book>()
        let context = AskToolContext(
            collector: collector, relay: AskActivityRelay(),
            rowLimit: 12, tier: .onDevice, isConversation: true
        )
        let shelf = """
            No book matched, so this is the whole shelf.
            The Dispossessed | Ursula K. Le Guin
            Housekeeping | Marilynne Robinson
            A Pattern Language | Christopher Alexander
            1984 | George Orwell
            """
        #expect(try await domain.search(BookQuery(queries: ["How many books do I own?"]), context: context) == shelf)
        #expect(await collector.rows == Book.shelf)
        #expect(try await domain.search(BookQuery(queries: [""]), context: context) == shelf)
        #expect(try await domain.search(BookQuery(queries: ["xyzzy"]), context: context) == shelf)
        #expect(try await domain.search(BookQuery(queries: ["a"]), context: context) == shelf)
        #expect(try await domain.search(BookQuery(queries: ["How many of the books do I own?"]), context: context) == shelf)
        #expect(try await domain.search(BookQuery(queries: ["What's the oldest book?"]), context: context) == shelf)
        #expect(try await domain.search(BookQuery(queries: ["Quel est le livre le plus ancien ?"]), context: context) == shelf)
        // The trade: words beside an author's name read the whole shelf too,
        // which still names the author.
        #expect(try await domain.search(BookQuery(queries: ["books by Le Guin"]), context: context) == shelf)

        let author = AskCollector<Book>()
        let authorContext = AskToolContext(
            collector: author, relay: AskActivityRelay(),
            rowLimit: 12, tier: .onDevice, isConversation: true
        )
        #expect(try await domain.search(BookQuery(queries: ["Ursula K. Le Guin"]), context: authorContext) == "The Dispossessed | Ursula K. Le Guin")
        #expect(await author.rows == [Book.shelf[0]])
        // A title or an author still narrows, a title's own "The" included.
        for query in ["Le Guin", "Dispossessed", "the dispossessed"] {
            #expect(try await domain.search(BookQuery(queries: [query]), context: context) == "The Dispossessed | Ursula K. Le Guin")
        }
        #expect(try await domain.search(BookQuery(queries: ["1984"]), context: context) == "1984 | George Orwell")

        // The whole shelf under a limit shows the limit's worth, says how
        // many more, and records only what it shows.
        let capped = AskCollector<Book>()
        let cappedContext = AskToolContext(
            collector: capped, relay: AskActivityRelay(),
            rowLimit: 1, tier: .onDevice, isConversation: true
        )
        let some = try await domain.search(BookQuery(queries: ["anything by Dickens"]), context: cappedContext)
        #expect(some == "No book matched, so this is the whole shelf.\nThe Dispossessed | Ursula K. Le Guin\n(+3 more not shown)")
        #expect(await capped.rows == [Book.shelf[0]])
    }

    /// Several books in one call. With one query, a model asked about several
    /// things wrote a call for each, all in one step (the burst probe on
    /// `on-device`, 2026-12-06); the list lets it write one. How many calls the
    /// model writes only a run on the device shows: this pins what one call
    /// with several entries finds. Each entry finds its own books, each book
    /// is read once, in the shelf's order, and an entry that finds nothing
    /// takes nothing from the others.
    @MainActor
    @Test func theReadmesSearchFindsSeveralBooksInOneCall() async throws {
        let domain = LibraryDomain()
        let collector = AskCollector<Book>()
        let context = AskToolContext(
            collector: collector, relay: AskActivityRelay(),
            rowLimit: 12, tier: .onDevice, isConversation: true
        )
        let reply = try await SearchBooks(context: context).call(
            arguments: BookQuery(queries: ["Le Guin", "a pattern language", "The Dispossessed"])
        )
        #expect(reply == "The Dispossessed | Ursula K. Le Guin\nA Pattern Language | Christopher Alexander")
        #expect(await collector.rows == [Book.shelf[0], Book.shelf[2]])
        #expect(await collector.toolCallCount == 1)

        #expect(try await domain.search(BookQuery(queries: ["1984", "a typewriter"]), context: context) == "1984 | George Orwell")
        // No entry that narrows reads the whole shelf, as one query that doesn't.
        let shelf = try await domain.search(BookQuery(queries: []), context: context)
        #expect(shelf.hasPrefix("No book matched, so this is the whole shelf.\n"))
        #expect(try await domain.search(BookQuery(queries: ["I", "books by Le Guin"]), context: context) == shelf)
    }
}

#endif
