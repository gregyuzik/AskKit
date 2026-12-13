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
/// work, and the log says which it was (category `ask`).
///
/// Apple's own `SpotlightSearchTool` reads the same index. On device this one
/// answered 73 of 102 questions right and Apple's 46 of 102, over the same 200
/// items (34 questions, 3 times each, 2026-12-13). English look-ups were even.
/// The rest were questions about dates, order and counts, and questions asked
/// in another language.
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
        self.parameters = AskSpotlightWords.parameters(kinds: items.kinds.map(\.name), fields: items.fields)
        items.index.prepare()
    }

    /// Searches, records the rows the model is about to read, and returns them
    /// a line each, with how many there are in all.
    @concurrent public func call(arguments: AskSpotlightQuery) async throws -> String {
        try await context.withToolCall(.searching(scope: nil)) { collector in
            let search = AskSpotlightSearch(arguments, kinds: items.kinds, fields: items.fields)
            let found: AskSpotlightFound
            do {
                found = try await search.run(in: items.index, within: items.limit)
            } catch let stopped as CancellationError {
                throw stopped
            } catch {
                found = .failed(AskTriage.tag(for: error))
            }
            Logger(subsystem: AskBrand.subsystem(nil), category: "ask").log(level: found.logLevel, "[spotlight] \(found.logLine, privacy: .public)")
            guard case .items(let hits, let byMeaning) = found else { return (found.words, report: nil) }

            var lines: [String] = []
            var rows: [Row] = []
            var gone = 0
            for hit in hits where rows.count < context.rowLimit {
                guard let row = await items.makeRow(hit.row) else {
                    gone += 1
                    continue
                }
                // The app's own title, since that is what a tile is found by.
                lines.append(AskSpotlightWords.line(hit.row, titled: row.displayTitle))
                rows.append(row)
            }
            // Before the model reads them: an answer's tiles and links resolve
            // only against recorded rows.
            await collector.record(rows: rows)
            let total = hits.count - gone
            return (
                AskSpotlightWords.result(lines, of: total, byMeaning: byMeaning),
                report: .reading(shown: rows.count, total: total, scope: nil)
            )
        }
    }
}

/// What the model fills in to search an app's Spotlight items. Also an
/// `AskSpotlightDomain`'s `SearchArguments`, for the search the app runs when
/// the model wouldn't.
///
/// The tool offers the model only the arguments the app's items have
/// something for, and ignores any other.
@Generable
nonisolated public struct AskSpotlightQuery: Sendable, Equatable {
    /// What to look for, an entry for each thing. Empty finds everything.
    @Guide(description: AskSpotlightWords.wordsGuide, .maximumCount(AskSpotlightWords.mostWords))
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

/// Every word of AskKit's the model reads from `search_items`.
nonisolated enum AskSpotlightWords {
    static let name = "search_items"
    static let mostWords = 8

    static func description(of things: String) -> String {
        "Searches the \(things). Call this before answering anything about them."
    }

    static let wordsGuide = "Titles, people, genres or subjects from the question, translated into English, one short entry each. Empty for everything."
    static let kindGuide = "The kind of thing asked about."
    static let addedGuide = "When it was added."
    static let orderGuide = "What comes first."
    static let sinceGuide = "Only things released in this year or later."
    static let beforeGuide = "Only things released before this year."

    /// The schema for items of these `kinds` and `fields`.
    ///
    /// The choices are required, each with one that means no choice: asked for
    /// as optional, the model left them out even where the question named one.
    static func parameters(kinds: [String], fields: Set<AskSpotlightField>) -> GenerationSchema {
        var properties = [GenerationSchema.Property(
            name: "words", description: wordsGuide, type: [String].self, guides: [.maximumCount(mostWords)]
        )]
        func choice(_ name: String, _ guide: String, _ choices: [String]) {
            properties.append(GenerationSchema.Property(name: name, description: guide, type: String.self, guides: [.anyOf(choices)]))
        }
        if kinds.count > 1 { choice("kind", kindGuide, [AskSpotlightSearch.anyKind] + kinds) }
        if fields.contains(.dateAdded) { choice("added", addedGuide, AskSpotlightSpan.allCases.map(\.rawValue)) }
        let orders = AskSpotlightOrder.allCases.filter { $0.field.map(fields.contains) ?? true }
        if orders.count > 1 { choice("order", orderGuide, orders.map(\.rawValue)) }
        if fields.contains(.releaseDate) {
            properties.append(GenerationSchema.Property(name: "releasedSince", description: sinceGuide, type: Int?.self))
            properties.append(GenerationSchema.Property(name: "releasedBefore", description: beforeGuide, type: Int?.self))
        }
        return GenerationSchema(type: AskSpotlightQuery.self, properties: properties)
    }

    /// One item, in English and the Gregorian calendar whatever the reader
    /// uses, as the arguments are.
    static func line(_ row: AskSpotlightRow, titled title: String) -> String {
        let parts = [
            title, row.kind, row.creator, row.released.map { String(AskSpotlightDates.year(of: $0)) }, row.genre,
            row.rating.map { "rated \($0.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))))" },
            row.added.map { "added \(AskSpotlightDates.day($0))" }
        ]
        return (parts.map { $0.map { AskPrompt.clamp($0, AskPrompt.shortClamp) } } + [row.summary.map { AskPrompt.clamp($0, AskPrompt.longClamp) }])
            .compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " | ")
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
