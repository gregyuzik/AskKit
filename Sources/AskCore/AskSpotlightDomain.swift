#if canImport(FoundationModels) && (os(iOS) || os(macOS) || os(visionOS))

public import FoundationModels

/// A domain over what the app has already filed in Spotlight, with nothing to
/// write but a brand and a description of the items:
///
///     nonisolated struct LibraryDomain: AskSpotlightDomain {
///         let brand = AskBrand(…)
///         let spotlight = AskSpotlightItems("books the reader owns", kinds: ["book": "com.example.library.books"])
///     }
///
/// It is an `AskDomain` with the tool, the instructions, the overview and the
/// grounded retry's search filled in. Write any of them yourself and yours is
/// used: `toolGroups(_:)` to add tools of your own beside the search, say.
nonisolated public protocol AskSpotlightDomain: AskDomain where SearchArguments == AskSpotlightQuery {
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

    /// Names the kinds, which the planner's schema can't.
    public var searchPlanInstructions: String {
        let kinds = spotlight.kinds.map(\.name)
        let choose = "Choose the search that would find what the question is about, among the \(spotlight.things)."
        return kinds.count > 1 ? choose + " A kind is one of: \(([AskSpotlightSearch.anyKind] + kinds).joined(separator: ", "))." : choose
    }

    /// The same search, through the same tool.
    public func search(_ arguments: AskSpotlightQuery, context: AskToolContext<Row>) async throws -> String {
        try await AskSpotlightTool(spotlight, context: context).call(arguments: arguments)
    }

    /// How many items there are, and how many of each kind.
    ///
    /// Where Spotlight doesn't answer in time, or fails, it is one item in no
    /// scope: an empty overview would tell the reader there is nothing to ask
    /// about.
    public func overview() async -> AskOverview {
        let everything = AskSpotlightSearch(AskSpotlightQuery(words: []), kinds: spotlight.kinds, fields: [])
        guard case .items(let hits, _)? = try? await everything.run(in: spotlight.index, within: spotlight.limit) else {
            return AskOverview(scopes: [], total: 1)
        }
        let scopes = spotlight.kinds.map { kind in
            AskOverview.Scope(id: kind.name, name: kind.name, count: hits.count { $0.row.kind == kind.name })
        }
        return AskOverview(scopes: scopes, total: hits.count)
    }
}

#endif
