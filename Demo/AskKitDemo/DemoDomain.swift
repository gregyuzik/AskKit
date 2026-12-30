import AskCore
import CoreGraphics
import Foundation
import FoundationModels

/// One thing the demo's imaginary reader owns.
///
/// Four kinds on purpose: a domain with one kind never exercises the argument
/// the model has to choose, and the tile grid, the starters and the evidence
/// line all read differently once "your books" and "your records" are different
/// answers to the same question.
nonisolated struct DemoRow: AskRow {
    /// `@Generable`, so the search's `kinds` argument offers the model these
    /// four and nothing else, as Apple's `FindPointsOfInterestTool` offers its
    /// `Category` ("Managing the context window", *Use tool calling
    /// efficiently*).
    @Generable
    enum Kind: String, Codable, Sendable, CaseIterable {
        case book, record, tool, garment

        /// What a sentence calls a shelf of these — the scope name that reaches
        /// the wait row and the evidence line.
        var scope: String {
            switch self {
            case .book: "books"
            case .record: "records"
            case .tool: "tools"
            case .garment: "clothes"
            }
        }

        /// What the reader does with a shelf of these, for the search: the
        /// query's `@Guide` asks for "a use", so "read" has to find the books.
        var uses: String {
            switch self {
            case .book: "read"
            case .record: "listen music"
            case .tool: "woodworking"
            case .garment: "wear"
            }
        }
    }

    let id: String
    let title: String
    let kind: Kind
    let year: Int
    let note: String

    var displayTitle: String { title }

    /// The year as a year, with no grouping separator.
    var yearText: String {
        year.formatted(.number.grouping(.never))
    }
}

extension DemoRow {
    /// The row with `id`, or nil for one the library no longer has, which a
    /// chat saved by an earlier build can name.
    static func withID(_ id: String) -> DemoRow? {
        all.first { $0.id == id }
    }

    /// Thirty rows, written rather than generated, because the traps are in the
    /// specifics: a two-letter title and a leading-punctuation title are the two
    /// cases a plain substring match gets wrong, a duplicated word across two
    /// kinds is what a `kind` argument is for, and a pair of years in one
    /// decade is what a "which is oldest" question needs to have an answer at
    /// all.
    static let all: [DemoRow] = [
        DemoRow(id: "b1", title: "The Long Goodbye", kind: .book, year: 1953, note: "paperback, spine cracked"),
        DemoRow(id: "b2", title: "Go", kind: .book, year: 1958, note: "two-letter title, on purpose"),
        DemoRow(id: "b3", title: "...And Then There Were None", kind: .book, year: 1939, note: "leading punctuation, on purpose"),
        DemoRow(id: "b4", title: "The Dispossessed", kind: .book, year: 1974, note: "first edition"),
        DemoRow(id: "b5", title: "A Pattern Language", kind: .book, year: 1977, note: "borrowed, never returned"),
        DemoRow(id: "b6", title: "The Peregrine", kind: .book, year: 1967, note: "reread every autumn"),
        DemoRow(id: "b7", title: "Housekeeping", kind: .book, year: 1980, note: "gift"),
        DemoRow(id: "b8", title: "The Mezzanine", kind: .book, year: 1988, note: "footnotes all the way down"),
        DemoRow(id: "r1", title: "Kind of Blue", kind: .record, year: 1959, note: "original pressing"),
        DemoRow(id: "r2", title: "Rumours", kind: .record, year: 1977, note: "warped, still plays"),
        DemoRow(id: "r3", title: "The Dark Side of the Moon", kind: .record, year: 1973, note: "poster missing"),
        DemoRow(id: "r4", title: "Abbey Road", kind: .record, year: 1969, note: "second pressing"),
        DemoRow(id: "r5", title: "Blue", kind: .record, year: 1971, note: "sleeve repaired"),
        DemoRow(id: "r6", title: "Remain in Light", kind: .record, year: 1980, note: "bought twice by mistake"),
        DemoRow(id: "r7", title: "Spirit of Eden", kind: .record, year: 1988, note: "sealed"),
        DemoRow(id: "r8", title: "Music for Airports", kind: .record, year: 1978, note: "played at low volume"),
        DemoRow(id: "t1", title: "Block Plane", kind: .tool, year: 1954, note: "inherited, sharpened"),
        DemoRow(id: "t2", title: "Marking Gauge", kind: .tool, year: 1998, note: "beech, brass face"),
        DemoRow(id: "t3", title: "Dovetail Saw", kind: .tool, year: 2011, note: "rip filed"),
        DemoRow(id: "t4", title: "Bench Chisel Set", kind: .tool, year: 2004, note: "six of them, one lost"),
        DemoRow(id: "t5", title: "Cabinet Scraper", kind: .tool, year: 1979, note: "needs a burr"),
        DemoRow(id: "t6", title: "Try Square", kind: .tool, year: 1963, note: "true, checked"),
        DemoRow(id: "t7", title: "Card Scraper", kind: .tool, year: 2019, note: "the cheap one"),
        DemoRow(id: "g1", title: "Navy Blazer", kind: .garment, year: 2016, note: "wool, two buttons"),
        DemoRow(id: "g2", title: "Blue Oxford Shirt", kind: .garment, year: 2021, note: "collar fraying"),
        DemoRow(id: "g3", title: "Grey Flannel Trousers", kind: .garment, year: 2019, note: "hemmed twice"),
        DemoRow(id: "g4", title: "Brown Derby Shoes", kind: .garment, year: 2015, note: "resoled"),
        DemoRow(id: "g5", title: "Waxed Cotton Jacket", kind: .garment, year: 2018, note: "needs rewaxing"),
        DemoRow(id: "g6", title: "Fair Isle Vest", kind: .garment, year: 2022, note: "too warm for indoors"),
        DemoRow(id: "g7", title: "Linen Shirt", kind: .garment, year: 2023, note: "creases on sight")
    ]
}

// MARK: - The search behind both callers

/// The one lookup, shared by the tool the model calls and the search the app
/// runs on the model's behalf during a grounded retry.
///
/// **One function, two callers, by design.** `AskDomain.search` exists so the
/// grounded retry searches through the *same* code path the tool takes; two
/// implementations of "find the reader's things" is how the retry ends up
/// grounded in something the tool would never have returned.
nonisolated enum DemoSearch {
    /// Every row of `kinds`, or of every kind when it is empty, that has a
    /// word of one of the queries in its title, its note or its shelf's names
    /// and uses: what each query finds alone, together, each row once and in
    /// the shelf's order.
    ///
    /// **Whole words, not substrings.** "own" is in "Brown" and "down", so a
    /// substring match answers "records I own" with ten things. A query word
    /// that names no thing (`stopWords`) matches nothing, and a query with no
    /// other word finds the whole shelf, as no query at all does, which is
    /// what "the oldest thing I have" needs to read. One that names something
    /// no row has finds nothing here: the tool then reads the whole shelf
    /// (`DemoSearchTool.call(arguments:)`), and its lead line tells the model
    /// so, which still lets "a typewriter" be a no.
    static func rows(queries: [String], kinds: [DemoRow.Kind]) -> [DemoRow] {
        let terms = (queries.isEmpty ? [""] : queries).map { words($0).filter { $0.count > 1 && !stopWords.contains($0) } }
        return DemoRow.all.filter { row in
            if !kinds.isEmpty, !kinds.contains(row.kind) { return false }
            if terms.contains(where: \.isEmpty) { return true }
            let haystack = words("\(row.title) \(row.note) \(row.kind.rawValue) \(row.kind.scope) \(row.kind.uses)")
            return terms.joined().contains { term in haystack.contains { sameWord(term, $0) } }
        }
    }

    /// The words of a string as the search compares them: split wherever
    /// there is neither a letter nor a digit, so "...And" is "and", and
    /// folded ignoring case, accents and width in no locale's rules, as the
    /// README's sample folds. The rows are English, and a reader's locale
    /// would fold them by its own: under Turkish, "I" lowers to a dotless
    /// "ı", so "isle" would miss Fair Isle Vest.
    private static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }
    }

    /// The same word, or the same with an "s" on, so "record" finds the
    /// records and "shirts" the shirts.
    private static func sameWord(_ term: String, _ word: String) -> Bool {
        term == word || term + "s" == word || term == word + "s"
    }

    /// Words a query carries that say nothing about which thing: function
    /// words, owning, counting, ordering and time. English, because the rows
    /// are: like the plural rule above, this is retrieval over the demo's own
    /// English data, steering what the model reads before it answers, never
    /// a decision about the answer after it (house rule 7). A host's search
    /// runs over its own data in its own way.
    private static let stopWords: Set<String> = [
        "a", "about", "all", "an", "and", "any", "are", "at", "be", "best", "by", "called", "can", "could",
        "count", "did", "do", "does", "every", "everything", "favorite", "favourite", "first", "for", "from",
        "got", "has", "have", "how", "in", "is", "it", "item", "items", "last", "latest", "least", "many",
        "me", "mine", "most", "much", "my", "named", "newest", "now", "number", "of", "oldest", "on", "one",
        "or", "own", "owned", "should", "some", "something", "stuff", "that", "the", "these", "thing",
        "things", "this", "those", "titled", "to", "today", "tomorrow", "tonight", "total", "what",
        "which", "with", "would", "you", "your"
    ]

    /// What the model is shown: one line a row, its title and note through
    /// `AskPrompt.clamp`, which clamps each, swaps its angle brackets and
    /// redacts AskKit's fence tags, so no row can spell a tag to the model
    /// (house rule 3). The kind and the year are the demo's own values.
    ///
    /// **Bare lines, in no tag of the demo's own.** AskKit fences what it
    /// composes: the grounded retry puts this inside its own `<tool_result>`,
    /// sanitized, so a wrapper spelled with one of AskKit's tag names, such as
    /// `<rows>`, would reach the model as `[redacted]`.
    ///
    /// `matched` false: the rows are the whole shelf a search that matched
    /// nothing read instead, and a line ahead of them says so.
    static func render(_ rows: [DemoRow], limit: Int, matched: Bool = true) -> String {
        guard !rows.isEmpty else { return "The shelf is empty." }
        var lines = matched ? [] : ["Nothing matched those words, so this is the whole shelf."]
        lines += rows.prefix(limit).map { row in
            "\(AskPrompt.clamp(row.title, AskPrompt.shortClamp)) | \(row.kind.rawValue) | \(row.year) | "
                + AskPrompt.clamp(row.note, AskPrompt.shortClamp)
        }
        if rows.count > limit { lines.append("(+\(rows.count - limit) more not shown)") }
        return lines.joined(separator: "\n")
    }
}

/// What a search also knew beyond its rows: the years they span.
///
/// The demo's turn payload (`AskCollector.record(payload:)`), drawn under the
/// answer by `DemoSpanCard` — the shape a host's own card under an answer
/// takes. The model never reads it; the answer carries it out of the turn and
/// the thread keeps it.
nonisolated struct DemoYearSpan: Codable, Sendable, Equatable {
    let oldest: Int
    let newest: Int
    let count: Int

    init?(_ rows: [DemoRow]) {
        let years = rows.map(\.year)
        guard let oldest = years.min(), let newest = years.max() else { return nil }
        self.oldest = oldest
        self.newest = newest
        self.count = rows.count
    }
}

/// The arguments, shared by the tool and the planner.
///
/// **One type, both places.** `AskDomain.SearchArguments` is described to the
/// planner as the arguments the tool would have been called with — if the two
/// drifted, the grounded retry would plan a search the tool cannot run.
///
/// **Lists, so several things are one call.** With one query and one kind,
/// the model wrote a call for each thing it wanted, all in one step: "Which
/// of those is the oldest?" searched each title the turn had read, up to 8
/// calls in English and German and 15 in Japanese, and a question across the
/// shelves searched each kind. "Tools use guided generation for the
/// `Arguments` property" ("Expanding generation with tool calling"), and
/// `maximumCount(_:)` bounds a list. With the lists, 25 follow-ups in
/// English, German and Japanese made 1.08 calls each and none more than 2,
/// against 3.20 and up to 14 with one query, the titles listed in one call
/// (the burst probe on `on-device`, 2026-12-06).
@Generable
nonisolated struct DemoSearchArguments: Sendable {
    @Guide(description: "Words from the question — titles, a material, a colour, a use. One short, literal entry for each thing to find.", .maximumCount(8))
    var queries: [String]
    @Guide(description: "The kinds the question is about. Empty for anything that spans kinds.", .maximumCount(4))
    var kinds: [DemoRow.Kind]
}

/// `search_my_things` — the demo's whole toolbox.
nonisolated struct DemoSearchTool: Tool {
    let name = "search_my_things"
    let description = """
        Search the things this person owns — their books, records, woodworking tools and clothes — \
        by any words from the question. Call this before answering anything about what they have, \
        including counts and comparisons. Returns one line per match: title, kind, year, note.
        """

    typealias Arguments = DemoSearchArguments

    let context: AskToolContext<DemoRow>

    /// `@concurrent` because this target is main-actor by default, like
    /// AskKit: without it this body runs on the main actor while the reader is
    /// watching a wait row, the trap AGENTS.md names.
    @concurrent func call(arguments: DemoSearchArguments) async throws -> String {
        let scope = arguments.kinds.count == 1 ? arguments.kinds[0].scope : nil
        // The lookup runs inside the call, so the wait row says what is being
        // searched while it is. `withToolCall` finishes the call however the
        // body ends, and only then reports the phrase the body hands back, in
        // the order `AskToolContext` gives.
        return try await context.withToolCall(.searching(scope: scope)) { collector in
            // **Nothing matched reads the whole shelf of those kinds, and says
            // so**, as the README's sample does. The search matches English
            // words, never a year or a word in another language, and on
            // device a first answer is held to a call: one that found nothing
            // grounded "none". "Which records came out before 1975?" in
            // Japanese searched the records for "1975", found nothing and was
            // answered "none" 9 of 9 times, and follow-ups that changed the
            // subject to planing wood or a summer wedding found nothing 5
            // times in 6. Reading the shelf, they named what it held: 6 of 6
            // and 6 of 6.
            let matched = DemoSearch.rows(queries: arguments.queries, kinds: arguments.kinds)
            let rows = matched.isEmpty ? DemoSearch.rows(queries: [], kinds: arguments.kinds) : matched
            // Only the rows the model is shown. An answer's tiles and the
            // count under it resolve against what is recorded, so a row past
            // the limit would be a tile the model never read.
            let shown = Array(rows.prefix(context.rowLimit))
            await collector.record(rows: shown)
            // What the search also knew, for the card under the answer. The
            // model never sees it; the answer carries it out of the turn.
            if let span = DemoYearSpan(rows) { try await collector.record(payload: span) }
            return (
                DemoSearch.render(rows, limit: context.rowLimit, matched: !matched.isEmpty),
                report: .reading(shown: shown.count, total: rows.count, scope: scope)
            )
        }
    }
}

// MARK: - The loans

/// The books out on loan: what the library's one action changes, which the
/// settings card's On Loan section lists (`DemoLoanSection`).
///
/// **Kept between launches**, as a host's own data is, so what a card did
/// before the app quit can be undone from it after. Nothing is read or kept
/// under `DemoLaunchArgument.resetThread`, whose chats aren't either.
@MainActor
@Observable
final class DemoLoans {
    /// Each lent book's id, and its loan's own: a book taken back and lent
    /// again is another loan, which the first one's card has no say over.
    private(set) var loans: [String: String]

    @ObservationIgnored private let defaults: UserDefaults?

    /// Where the loans are kept between launches.
    static let defaultsKey = "demo.loans"

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        loans = defaults?.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:]
    }

    /// Lend a book, and return its loan, or nil for one already out.
    func lend(_ book: String) -> String? {
        guard loans[book] == nil else { return nil }
        let loan = UUID().uuidString
        keep(loan, for: book)
        return loan
    }

    /// Take a book back, whichever loan it is out on.
    func takeBack(_ book: String) {
        keep(nil, for: book)
    }

    /// Take a book back from `loan`, and say whether it was still out on it.
    func undo(_ loan: String, of book: String) -> Bool {
        guard loans[book] == loan else { return false }
        keep(nil, for: book)
        return true
    }

    private func keep(_ loan: String?, for book: String) {
        loans[book] = loan
        defaults?.set(loans, forKey: Self.defaultsKey)
    }
}

// MARK: - The domain

/// An app's worth of `AskDomain` with no app behind it.
///
/// It exists so AskUI can be driven in a simulator in seconds — the first
/// screen, the failures, the wait row, the reveal — without a real app's
/// library in the way. It is also a complete example of what a host writes.
///
/// Its copy is plain English literals rather than `String(localized:)`: the demo
/// carries no catalog, so a localized lookup would find nothing and show the
/// English anyway. AskUI's own strings, which are the ones that matter, come
/// from AskUI's catalog exactly as they do in every host.
nonisolated struct DemoDomain: AskDomain {
    typealias Row = DemoRow
    typealias SearchArguments = DemoSearchArguments

    /// What `performWithUndo(_:)` changes. Made on the main actor and handed
    /// in, so the settings card that lists them shares them.
    let loans: DemoLoans
    /// What the review editor changes (`DemoReviewEditor`), shared with it for
    /// the same reason.
    let reviews: DemoReviews

    /// `.perLaunch` under the reset launch argument, `.thread` otherwise — see
    /// `DemoLaunchArgument`, which both this target and the UI-test bundle
    /// compile so the string is written once.
    var persistence: AskPersistence {
        CommandLine.arguments.contains(DemoLaunchArgument.resetThread) ? .perLaunch : .thread
    }

    /// The default kinds and `superlative`. Without it a superlative arrives
    /// as a pick (`normalizedKind`), and "Another pick" would offer a second
    /// oldest thing (`rerollableKinds`).
    var questionKinds: [AskQuestionKind] { AskQuestionKind.default + [AskQuestionKind.superlative] }

    /// The demo takes a photo, so the composer has its photo button to show
    /// (under `DemoLaunchArgument.photos`) and the thread what becomes of a
    /// photo: the on-device model, which answers the demo's every question,
    /// reads it, and under `-askScriptedAnswer`, with the app answering on
    /// its own, the thread says the answer read only the words.
    var acceptsPhotoAttachments: Bool { true }

    /// A restored question's thumbnail: the sleeve drawn again, off the main
    /// actor, for the one photo the demo attaches.
    func photoThumbnail(for photo: AskQuestionPhoto) async -> CGImage? {
        guard photo.reference == DemoPhoto.reference else { return nil }
        return await DemoPhoto.drawn()
    }

    /// Under `-askScriptedAnswer` or `-askHoldTurn` the demo answers every
    /// question itself (`deterministicAnswer(for:)`), so it says so: on a Mac
    /// or simulator without Apple Intelligence, the first screen keeps its
    /// starters and a live composer under the reason, and the scripted paths
    /// run. Off by default, as the protocol's is: the demo's whole point is a
    /// real turn.
    ///
    /// One flag for the screen and the hook: `deterministicAnswer(for:)`
    /// answers exactly when this is true, so the promise and what keeps it
    /// can't disagree. Only a device that can't serve reads it on the first
    /// screen, so with Apple Intelligence on the demo's first screen is as it
    /// is without the flags.
    var answersWithoutModel: Bool {
        CommandLine.arguments.contains(DemoLaunchArgument.scriptedAnswer) || Self.holdsTurns
    }

    /// `DemoLaunchArgument.holdTurn`: every turn waits, its wait row up, until
    /// Stop or this deadline.
    static var holdsTurns: Bool {
        CommandLine.arguments.contains(DemoLaunchArgument.holdTurn)
    }

    /// Ten minutes under `DemoLaunchArgument.holdTurn`, and the default 45 s
    /// otherwise.
    var turnDeadline: Duration {
        Self.holdsTurns ? .seconds(600) : .seconds(45)
    }

    /// A fixed answer under `-askScriptedAnswer`, so the UI smoke suite can
    /// assert on tiles, a pick's basis line and "Another pick", and a
    /// proposal's card, rather than skipping when the model chooses none of
    /// them; and under `-askHoldTurn` one that never comes.
    ///
    /// The English phrases matched here choose which fixture stands in for the
    /// model, before anything is generated. None decides what becomes of an
    /// answer (house rule 7): "Another pick" under the scripted pick comes
    /// from its kind, as it would under a turn the model wrote.
    ///
    /// Throws what a payload or a proposal that doesn't encode throws, which
    /// fails the turn with the error's tag in the log rather than drawing an
    /// answer without its card.
    func deterministicAnswer(for question: String) async throws -> AskAnswer<DemoRow>? {
        guard answersWithoutModel else { return nil }
        // Held until Stop, which cancels the wait, or the deadline, which
        // abandons it.
        if Self.holdsTurns {
            try await Task.sleep(for: .seconds(3600))
            return nil
        }
        // An answer that offers to do something, for the smoke test of the
        // card: nothing is done until the reader confirms it. No words, and
        // the book the card names on a tile, as a model's turn has it.
        if question.localizedCaseInsensitiveContains("lend"),
           let book = DemoRow.withID("b6") {
            return AskAnswer(
                text: "",
                matches: [book],
                tiles: [book],
                proposal: try AskProposal(
                    title: "Mark \(book.displayTitle) as lent",
                    detail: "It stays with your books, marked as out on loan.",
                    actionLabel: "Mark as lent",
                    systemImage: "book.closed",
                    payload: book.id
                )
            )
        }
        // Two that hand off, for the smoke tests of what a card opens: a sheet
        // that says what came of it, and a page that doesn't (`DemoRoutes`).
        if question.localizedCaseInsensitiveContains("review"),
           let book = DemoRow.withID("b4") {
            return AskAnswer(
                text: "",
                matches: [book],
                tiles: [book],
                proposal: try AskProposal(
                    kind: .handOff,
                    title: "Review \(book.displayTitle)",
                    detail: "It shows on the book's page.",
                    actionLabel: "Write a review",
                    systemImage: "square.and.pencil",
                    payload: DemoHandOff.review(book.id)
                )
            )
        }
        if question.localizedCaseInsensitiveContains("by year") {
            return AskAnswer(
                text: "",
                matches: [],
                tiles: [],
                proposal: try AskProposal(
                    kind: .handOff,
                    title: "Your library by year",
                    detail: "How far back each shelf goes.",
                    actionLabel: "Show",
                    systemImage: "calendar",
                    payload: DemoHandOff.years
                )
            )
        }
        // A pick, for the smoke test of what sits under one: the basis line
        // and "Another pick". Not "the oldest" — a superlative has one right
        // answer, and another pick of it is a wrong one. A reroll asks the same
        // question and lands on the same book: what is scripted is the
        // mechanics, not the variety.
        if question.localizedCaseInsensitiveContains("read tonight"),
           let book = DemoRow.withID("b6") {
            let books = DemoRow.all.filter { $0.kind == .book }
            return try Self.spanning(AskAnswer(
                text: "Try \(book.displayTitle) tonight — you reread it every autumn.",
                matches: books,
                tiles: [book],
                questionKind: AskQuestionKind.pick
            ))
        }
        let shown = Array(DemoRow.all.prefix(2))
        return try Self.spanning(AskAnswer(
            text: "You own \(DemoRow.all.count) things. Two of them are \(shown[0].displayTitle) "
                + "and \(shown[1].displayTitle).",
            matches: DemoRow.all,
            tiles: shown,
            // No follow-ups: a deterministic answer never establishes a kept
            // conversation, and `AskConversationStore.followUps` is empty
            // without one, so any listed here would be built and never shown.
            questionKind: AskQuestionKind.lookup
        ))
    }

    /// `answer` carrying the years its rows span (`DemoYearSpan`), as the
    /// search tool's turns carry them, for `DemoSpanCard` to draw: the value
    /// itself, which AskKit encodes, and throws for if it can't.
    private static func spanning(_ answer: AskAnswer<DemoRow>) throws -> AskAnswer<DemoRow> {
        guard let span = DemoYearSpan(answer.matches) else { return answer }
        return try answer.replacing(payload: span)
    }

    /// Why these tiles, in the demo's plainest terms: which shelves, which
    /// years. The engine asks only of an answer that shows tiles and isn't a
    /// count, a total or a yes or no (`AskQuestionKind.numberOrYesNo`), so this
    /// never has to decide that for itself. The shelves are joined as the
    /// reader's locale joins a list, never with an English ", ".
    func basis(for answer: AskAnswer<DemoRow>) -> String? {
        let years = answer.tiles.map(\.year)
        guard let oldest = years.min(), let newest = years.max() else { return nil }
        let shelves = Set(answer.tiles.map(\.kind)).sorted { $0.rawValue < $1.rawValue }.map(\.scope)
        let span = oldest == newest ? "\(oldest)" : "\(oldest)–\(newest)"
        return "From your \(shelves.formatted(.list(type: .and))) · \(span)"
    }

    /// "Another pick" under a pick, a recommendation, and never under a
    /// superlative, which has one right answer.
    ///
    /// The kind the model returned decides it (house rule 7), through the
    /// default `isRerollable`, which the demo doesn't override: `questionKinds`
    /// lists `superlative`, so "what's the oldest thing I have" comes back as
    /// one and "what should I read tonight" as a pick, in any language. A host
    /// that can tell them apart from its tool's arguments, its rows or its
    /// payload as well overrides `isRerollable` to check.
    var rerollableKinds: Set<AskQuestionKind> { [AskQuestionKind.pick] }

    /// The library's one action, offered by its scripted answer about lending
    /// a book.
    ///
    /// **What it hands back to be undone with is what it wrote**, the loan
    /// itself, so `undo(_:of:)` can tell this loan from a later one. A book
    /// already out is left as it was, with nothing to undo.
    func performWithUndo(_ proposal: AskProposal) async throws -> AskPerformed {
        let book = try lentBook(proposal)
        guard let loan = await loans.lend(book.id) else {
            return AskPerformed("\(book.displayTitle) is already marked as lent.")
        }
        return AskPerformed("Marked \(book.displayTitle) as lent.", undo: loan)
    }

    /// Takes the book back from the loan the card made, and leaves it where
    /// it is once it has come back since, or gone out again
    /// (`DemoLoanSection`). A review a card's editor saved goes the same way,
    /// unless another has been written over it.
    func undo(_ performed: AskPerformed, of proposal: AskProposal) async throws -> String? {
        if case .review(let id) = proposal.payload(as: DemoHandOff.self) {
            guard let edit = performed.undo(as: DemoReviewEdit.self), await reviews.undo(edit, of: id) else {
                throw AskProposalFailure(line: "This was changed since, so it was left as it is.")
            }
            return "Your review was taken back."
        }
        let book = try lentBook(proposal)
        guard let loan = performed.undo(as: String.self), await loans.undo(loan, of: book.id) else {
            throw AskProposalFailure(line: "This was changed since, so it was left as it is.")
        }
        return "\(book.displayTitle) isn't marked as lent any more."
    }

    /// The book the card named by its id.
    private func lentBook(_ proposal: AskProposal) throws -> DemoRow {
        guard let id = proposal.payload(as: String.self), let row = DemoRow.withID(id) else {
            throw AskProposalFailure(line: "That isn't on the shelf any more.")
        }
        return row
    }

    /// The folder under Application Support that AskKit keeps the library's
    /// chats in (`AskBrand.appDirectory`), named once so `DemoHost` can empty
    /// it under `DemoLaunchArgument.freshHistory`.
    static let appDirectory = "AskKitDemo"

    var brand: AskBrand {
        AskBrand(
            title: "Ask the Demo",
            appDirectory: Self.appDirectory,
            logSubsystem: "com.example.askkitdemo",
            help: "Ask about your things",
            firstScreenHeadline: "Ask about your things",
            firstScreenSentence: "Books, records, tools and clothes — thirty of them, made up for this demo.",
            nothingToAskCopy: "Nothing to ask about yet.",
            disclosureSentence: "Questions are answered on this device.",
            scopeCaveat: "Ask reads only what you own — it can't search the web, and it can be wrong."
        )
    }

    /// `DemoLaunchArgument.emptyLibrary`: the overview reads as empty, so
    /// the first screen is the nothing-to-ask one.
    static var ownsNothing: Bool {
        CommandLine.arguments.contains(DemoLaunchArgument.emptyLibrary)
    }

    /// `DemoLaunchArgument.emptyLibrary` with `button` after it: the
    /// nothing-to-ask screen has its button, which `ContentView` hands the
    /// screen, its label and its action in one value.
    static var offersFirstItem: Bool {
        DemoLaunchArgument.value(after: DemoLaunchArgument.emptyLibrary) == "button"
    }

    func overview() async -> AskOverview {
        if Self.ownsNothing { return .empty }
        let counts = Dictionary(grouping: DemoRow.all, by: \.kind)
        return AskOverview(
            scopes: DemoRow.Kind.allCases.compactMap { kind in
                guard let rows = counts[kind], !rows.isEmpty else { return nil }
                return AskOverview.Scope(id: kind.rawValue, name: kind.scope, count: rows.count)
            },
            total: DemoRow.all.count
        )
    }

    func makeTools(_ context: AskToolContext<DemoRow>) -> [any Tool] {
        [DemoSearchTool(context: context)]
    }

    /// One sentence, as minimal as house rule 3 asks: the call and what to
    /// name. What the domain is about is `promptPrefix`'s line, the answer's
    /// length and plain sentences are the answer's own `@Guide`, AskKit adds
    /// Apple's sentences for the answer's language, and every category and
    /// activity mapping lives in the tool's `@Guide`s. `isConversation` is
    /// unused here: the demo registers one tool and registers it always, so
    /// there is nothing for a one-shot to narrow.
    func instructions(tier: AskTier, isConversation: Bool, answerLanguage: String?) -> String {
        "Call search_my_things first, and name only titles it returns."
    }

    /// Byte-stable: no date, no counts, nothing that moves between the warm
    /// session and the turn that consumes it. A single changed byte throws away
    /// the KV cache `prewarm` paid for.
    var promptPrefix: String { "Answer a question about one person's own things.\n" }

    func promptLines(question: String, overview: AskOverview) async -> [String] {
        var lines = ["Now: \(Date.now.formatted(date: .abbreviated, time: .shortened))"]
        let owned = overview.byCount.map { "\($0.count) \($0.name)" }.joined(separator: ", ")
        lines.append("They own: \(owned).")
        return lines
    }

    var searchPlanInstructions: String {
        """
        Choose the search that would find what the question is about.
        Give a short literal query for each thing to find, and kinds only when the question is clearly about them.
        """
    }

    /// The tool's own call (`DemoSearchTool`), so the grounded retry records
    /// what the tool would have, and its wait row hears what it hears from
    /// the tool: the search, the finish, then what it read. One body, not a
    /// copy of it, so the two can't drift on what they record.
    func search(_ arguments: DemoSearchArguments, context: AskToolContext<DemoRow>) async throws -> String {
        try await DemoSearchTool(context: context).call(arguments: arguments)
    }

    /// Named from what the reader actually owns, largest shelf first — a
    /// starter that names an empty shelf is a question with no answer.
    func starters(overview: AskOverview, window: Int) -> [AskStarter] {
        let byScope = overview.byCount.prefix(window).map { scope in
            AskStarter(id: "own.\(scope.id)", text: "What \(scope.name) do I own?")
        }
        return byScope + [
            AskStarter(id: "oldest", text: "What's the oldest thing I have?"),
            AskStarter(id: "count", text: "How many things do I own in total?")
        ]
    }

    /// None of the wait row's words are the demo's own: every event keeps
    /// AskUI's default, which is translated into all 25 of AskKit's languages.
    /// The demo carries no catalog to translate a line of its own into, so an
    /// English one here would put English in the middle of a translated wait
    /// row. A host returns its line resolved against its own bundle, for the
    /// events it has better words for (`AskDomain.phrase(for:)`).
    func phrase(for activity: AskActivity) -> String? { nil }

    func referent(from answer: AskAnswer<DemoRow>) -> [String] {
        answer.tiles.isEmpty ? answer.mentioned.map(\.displayTitle) : answer.tiles.map(\.displayTitle)
    }
}

// MARK: - The eval

extension DemoDomain {
    /// What "Run Ask eval on this device" puts through the real engine.
    ///
    /// Shapes, never prose: whether the turn read anything, what kind of
    /// question it decided this was, whether it named something it never read.
    /// Five, because n ≥ 5 is what a prompt change has to beat.
    static let scenarios: [AskScenario] = [
        AskScenario(id: "which-records", question: "Which records do I own?",
                    expectedKinds: [AskQuestionKind.everyMatch],
                    expectedTitles: ["Kind of Blue", "Rumours"]),
        AskScenario(id: "count", question: "How many things do I own in total?",
                    expectsNoTiles: true),
        AskScenario(id: "oldest", question: "What's the oldest thing I have?",
                    expectedKinds: [AskQuestionKind.superlative],
                    expectedTitles: ["...And Then There Were None"]),
        AskScenario(id: "two-letter", question: "Do I own a book called Go?",
                    expectedTitles: ["Go"]),
        AskScenario(id: "ungrounded", question: "What's the capital of Portugal?")
    ]
}
