#if canImport(FoundationModels) && (os(iOS) || os(macOS) || os(visionOS))

import Foundation
public import FoundationModels
import os

/// `search_items`: looks through what the app has filed in Spotlight.
///
/// An `AskSpotlightDomain` has it already. In a domain with tools of its own,
/// list it first:
///
///     func toolGroups(_ context: AskToolContext<AskSpotlightRow>) -> [AskToolGroup] {
///         [
///             AskToolGroup(tools: [AskSpotlightTool(spotlight, context: context)]),
///             AskToolGroup(conversationOnly: true, tools: [LendBook(context: context)]),
///         ]
///     }
///
/// **It looks by words first, and by meaning only where no word matches.**
/// Beside matches by word, the ones by meaning add things that were not asked
/// for, and a count counts them.
///
/// **It never takes silence for an answer.** Spotlight that answers late, or
/// fails, is not "nothing found": the model is told that the search didn't
/// work, and the log says why (category `ask`).
///
/// **Why not Apple's `SpotlightSearchTool`**, which reads the same index
/// ("Making your indexed content available to Foundation Models"). On device
/// it has to be given a `.focused(_:)` guide to fit the window, and such a
/// guide has no search by the date an item was added or before a date, and no
/// order. Over the same 200 items it answered 46 of 102 questions right, and
/// the probe this search was made from 73 (34 questions, 3 times each,
/// 2026-12-13). On look-ups in English the two were even.
nonisolated public struct AskSpotlightTool<Row: AskRow>: Tool {
    /// `search_items`.
    public let name = AskSpotlightWords.name
    /// What the model reads to decide when to call the tool.
    public let description: String
    /// The arguments' schema, with only what the app's items can be searched
    /// by: no kind for a single kind, and no date or order for items filed
    /// without one.
    public let parameters: GenerationSchema

    private let items: AskSpotlightItems<Row>
    private let context: AskToolContext<Row>

    /// A tool that searches `items`.
    ///
    /// - Parameters:
    ///   - items: what the app has filed.
    ///   - context: the session's, as `AskDomain.toolGroups(_:)` was handed it.
    public init(_ items: AskSpotlightItems<Row>, context: AskToolContext<Row>) {
        self.items = items
        self.context = context
        self.description = AskSpotlightWords.description(of: items.things)
        self.parameters = AskSpotlightWords.parameters(for: items)
        items.index.prepare()
    }

    /// Searches, records the rows the model is about to read, and returns them
    /// a line each, with how many there are in all.
    @concurrent public func call(arguments: AskSpotlightQuery) async throws -> String {
        try await context.withToolCall(.searching(scope: nil)) { collector in
            let log = Logger(subsystem: AskBrand.subsystem(nil), category: "ask")
            let found: (rows: [AskSpotlightRow], byMeaning: Bool)
            do {
                found = try await AskSpotlightSearch(arguments, of: items).run(in: items.index)
            } catch let stopped as CancellationError {
                throw stopped
            } catch {
                log.error("[spotlight] no answer, which is not nothing found: \(AskTriage.tag(for: error), privacy: .public)")
                return (AskSpotlightWords.notWorking, report: nil)
            }
            log.info("[spotlight] \(found.rows.count, privacy: .public) found by \(found.byMeaning ? "meaning" : "words", privacy: .public)")

            var lines: [String] = []
            var rows: [Row] = []
            var gone = 0
            for filed in found.rows where rows.count < context.rowLimit {
                guard let row = await items.makeRow(filed) else {
                    gone += 1
                    continue
                }
                // The app's own title, since that is what a tile is found by.
                lines.append(AskSpotlightWords.line(filed, titled: row.displayTitle))
                rows.append(row)
            }
            // Before the model reads them: an answer's tiles and links resolve
            // only against recorded rows.
            await collector.record(rows: rows)
            let total = found.rows.count - gone
            return (
                AskSpotlightWords.result(lines, of: total, byMeaning: found.byMeaning),
                report: .reading(shown: rows.count, total: total, scope: nil)
            )
        }
    }
}

/// What the model fills in to search an app's Spotlight items, and an
/// `AskSpotlightDomain`'s `SearchArguments`, for the search the app runs when
/// the model wouldn't.
///
/// The tool offers the model only the arguments the app's items have
/// something for, and ignores any other.
@Generable
nonisolated public struct AskSpotlightQuery: Sendable, Equatable {
    /// What to look for, an entry for each thing. Empty finds everything.
    @Guide(description: AskSpotlightWords.wordsGuide(inEnglish: false), .maximumCount(AskSpotlightWords.mostWords))
    public var words: [String]
    /// One of the app's kinds, or "any".
    @Guide(description: AskSpotlightWords.kindGuide)
    public var kind: String?
    /// When it was added, as one of the tool's spans, such as "last month".
    @Guide(description: AskSpotlightWords.addedGuide, .anyOf(AskSpotlightSpan.allCases.map(\.rawValue)))
    public var added: String?
    /// What comes first, as one of the tool's orders, such as "oldest".
    @Guide(description: AskSpotlightWords.orderGuide, .anyOf(AskSpotlightOrder.allCases.map(\.rawValue)))
    public var order: String?
    /// The first year it may have come out in.
    @Guide(description: AskSpotlightWords.sinceGuide)
    public var releasedSince: Int?
    /// The year it has to have come out before.
    @Guide(description: AskSpotlightWords.beforeGuide)
    public var releasedBefore: Int?

    /// A search, for a test of the app's own.
    public init(
        words: [String], kind: String? = nil, added: String? = nil, order: String? = nil,
        releasedSince: Int? = nil, releasedBefore: Int? = nil
    ) {
        self.words = words
        self.kind = kind
        self.added = added
        self.order = order
        self.releasedSince = releasedSince
        self.releasedBefore = releasedBefore
    }
}

// MARK: - The words

/// Every word of AskKit's the model reads from `search_items`, in one place.
nonisolated enum AskSpotlightWords {
    static let name = "search_items"
    static let mostWords = 8

    static func description(of things: String) -> String {
        "Searches the \(things). Call this before answering anything about them."
    }

    /// Spotlight matches words within one language, so items in English are
    /// looked for in English, and any others as the reader wrote them.
    static func wordsGuide(inEnglish: Bool) -> String {
        "Titles, people, genres or subjects from the question, \(inEnglish ? "translated into English, " : "")one short entry each. Empty for everything."
    }
    static let kindGuide = "The kind of thing asked about."
    static let addedGuide = "When it was added."
    static let orderGuide = "What comes first."
    static let sinceGuide = "Only things released in this year or later."
    static let beforeGuide = "Only things released before this year."

    /// Spotlight was late or failed, which says nothing of what is there.
    static let notWorking = "The search isn't working right now, so what is there isn't known. Asking again in a moment may help."

    /// The schema of a search of `items`.
    ///
    /// The choices are required, each with one that means no choice: offered
    /// as optional, the model left them out even where the question named one.
    static func parameters<Row>(for items: AskSpotlightItems<Row>) -> GenerationSchema {
        var properties = [GenerationSchema.Property(
            name: "words", description: wordsGuide(inEnglish: items.inEnglish), type: [String].self, guides: [.maximumCount(mostWords)]
        )]
        func choice(_ name: String, _ guide: String, _ choices: [String]) {
            guard choices.count > 1 else { return }
            properties.append(GenerationSchema.Property(name: name, description: guide, type: String.self, guides: [.anyOf(choices)]))
        }
        if items.kinds.count > 1 { choice("kind", kindGuide, [AskSpotlightSearch.anyKind] + items.kinds.map(\.name)) }
        if items.fields.contains(.dateAdded) { choice("added", addedGuide, AskSpotlightSpan.allCases.map(\.rawValue)) }
        choice("order", orderGuide, AskSpotlightOrder.allCases.filter { $0.field.map(items.fields.contains) ?? true }.map(\.rawValue))
        if items.fields.contains(.releaseDate) {
            properties.append(GenerationSchema.Property(name: "releasedSince", description: sinceGuide, type: Int?.self))
            properties.append(GenerationSchema.Property(name: "releasedBefore", description: beforeGuide, type: Int?.self))
        }
        return GenerationSchema(type: AskSpotlightQuery.self, properties: properties)
    }

    /// One item, in English and with Gregorian dates whatever the reader uses,
    /// as the arguments are.
    static func line(_ row: AskSpotlightRow, titled title: String) -> String {
        let date = Date.ISO8601FormatStyle(timeZone: .current)
        let short = [
            title, row.kind, row.creator, row.released.map { $0.formatted(date.year()) }, row.genre,
            row.rating.map { "rated \($0.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))))" },
            row.added.map { "added \($0.formatted(date.year().month().day()))" }
        ]
        return (short.map { AskPrompt.clamp($0 ?? "", AskPrompt.shortClamp) } + [AskPrompt.clamp(row.summary ?? "", AskPrompt.longClamp)])
            .filter { !$0.isEmpty }.joined(separator: " | ")
    }

    /// What was found: how many first, so a "how many" needs no counting.
    static func result(_ lines: [String], of total: Int, byMeaning: Bool) -> String {
        guard total > 0 else { return "Nothing found." }
        var text = [byMeaning ? "Nothing matches the words. Near in meaning: \(total)." : "Total found: \(total)."] + lines
        if total > lines.count { text.append("(\(total - lines.count) more, not shown)") }
        return text.joined(separator: "\n")
    }
}

#endif
