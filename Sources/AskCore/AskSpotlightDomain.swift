#if canImport(FoundationModels) && (os(iOS) || os(macOS) || os(visionOS))

public import FoundationModels

/// A domain over what the app has already filed in Spotlight, with nothing to
/// write but a brand and a description of the items:
///
///     nonisolated struct LibraryDomain: AskSpotlightDomain {
///         let spotlight = AskSpotlightItems("books the reader owns", kinds: ["book": "com.example.library.books"])
///         let brand = AskBrand(…)
///     }
///
/// It is an `AskDomain` with the tool, the instructions, the overview and the
/// grounded retry's search filled in. Write any of them yourself and yours is
/// used: `toolGroups(_:)`, say, to add tools of your own beside the search.
nonisolated public protocol AskSpotlightDomain: AskDomain where SearchArguments == AskSpotlightQuery {
    /// AskKit's own row, as Spotlight has the item, unless the app names its
    /// own (`typealias Row = Book`).
    associatedtype Row = AskSpotlightRow
    /// What the app has filed, and what the items carry.
    var spotlight: AskSpotlightItems<Row> { get }
}

nonisolated extension AskSpotlightDomain {
    /// One tool, the search of `spotlight`.
    public func makeTools(_ context: AskToolContext<Row>) -> [any Tool] {
        [AskSpotlightTool(spotlight, context: context)]
    }

    /// Answer about the items, from what the search returns.
    public func instructions(tier: AskTier, isConversation: Bool, answerLanguage: String?) -> String {
        """
        Answer questions about the \(spotlight.things). Call \(AskSpotlightWords.name) first, and name only titles it returns. \
        If it finds nothing, say there is nothing like that.
        """
    }

    /// Names the kinds, and English where the items are in it: the planner's
    /// schema is the same for every app, so it can say neither.
    public var searchPlanInstructions: String {
        var lines = ["Choose the search that would find what the question is about, among the \(spotlight.things)."]
        if spotlight.kinds.count > 1 {
            lines.append("A kind is one of: \(([AskSpotlightSearch.anyKind] + spotlight.kinds.map(\.name)).joined(separator: ", ")).")
        }
        if spotlight.inEnglish { lines.append("Write the words in English.") }
        return lines.joined(separator: " ")
    }

    /// The same search, through the same tool.
    public func search(_ arguments: AskSpotlightQuery, context: AskToolContext<Row>) async throws -> String {
        try await AskSpotlightTool(spotlight, context: context).call(arguments: arguments)
    }

    /// How many items there are, without any the app no longer has. Write your
    /// own to count them by kind, for `starters(overview:window:)`.
    ///
    /// Where Spotlight is late or fails, it is one: an empty overview would
    /// tell the reader there is nothing to ask about.
    public func overview() async -> AskOverview {
        let everything = AskSpotlightSearch(AskSpotlightQuery(words: []), of: spotlight)
        guard let found = try? await everything.run(in: spotlight.index),
              let present = try? await spotlight.present(among: found.rows) else {
            return AskOverview(scopes: [], total: 1)
        }
        return AskOverview(scopes: [], total: present.count)
    }
}

#endif
