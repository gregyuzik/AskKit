#if canImport(CoreSpotlight) && (os(iOS) || os(macOS) || os(visionOS))

import CoreSpotlight
import Foundation

/// One look into the app's Spotlight index.
nonisolated struct AskSpotlightRequest: Sendable, Equatable {
    /// What to look for, as a reader would type it. Empty finds everything
    /// the filters let through.
    var text: String
    /// Conditions every item has to meet, in Core Spotlight's query syntax.
    var filters: [String] = []
    /// Whether Spotlight may go by what the text means, beside its words.
    var byMeaning = false
}

/// One item as the index holds it, with the domain it was filed under.
nonisolated struct AskSpotlightHit: Sendable, Equatable {
    var domain: String?
    var row: AskSpotlightRow
}

/// Where a search looks: the app's own index, or a test's stand-in for it.
nonisolated struct AskSpotlightIndex: Sendable {
    /// Gets search by meaning ready. Until it is, such a search finds nothing
    /// and doesn't say why.
    let prepare: @Sendable () -> Void
    /// Everything that fits, the best match first.
    let find: @Sendable (AskSpotlightRequest) async throws -> [AskSpotlightHit]
    /// How long Spotlight gets to answer before it is given up on. On a busy
    /// Mac one request went without an answer for 21 minutes.
    var limit: Duration = .seconds(5)
    /// The wait before each try by meaning, since one that isn't ready yet
    /// finds nothing: the text gets about a tenth of a second to be read.
    var pauses: [Duration] = [.zero, .milliseconds(250), .milliseconds(500)]

    /// The app's own index.
    static let system = AskSpotlightIndex(prepare: { prepared }, find: { try await find($0) })

    /// Once a process, when the first session that can search is built, which
    /// is as Ask opens: "You don't need to call the method more than once when
    /// your app is running", and "call it as late as possible", for the memory
    /// it takes ("Building a search interface for your app").
    private static let prepared: Void = CSUserQuery.prepare()

    /// Apple's query for text a person typed. It takes the words as they are,
    /// so nothing the model writes can be read as query syntax.
    private static func find(_ request: AskSpotlightRequest) async throws -> [AskSpotlightHit] {
        let context = CSUserQueryContext()
        context.fetchAttributes = [
            "title", "displayName", "authorNames", "genre", "contentDescription", "contentCreationDate", "addedDate", "rating"
        ]
        context.enableRankedResults = true
        context.disableSemanticSearch = !request.byMeaning
        context.filterQueries = request.filters
        var found: [CSUserQuery.Item] = []
        for try await case .item(let item) in CSUserQuery(userQueryString: request.text, userQueryContext: context).responses {
            found.append(item)
        }
        return found.sorted().compactMap { AskSpotlightHit($0.item) }
    }
}

nonisolated extension AskSpotlightHit {
    /// What the index holds of `item`, or nil for one with no name to show.
    init?(_ item: CSSearchableItem) {
        let filed = item.attributeSet
        guard let title = [filed.title, filed.displayName].compactMap(\.self).first(where: { !$0.isEmpty }) else { return nil }
        self.init(domain: item.domainIdentifier, row: AskSpotlightRow(
            id: item.uniqueIdentifier, title: title, creator: filed.authorNames?.first, genre: filed.genre,
            summary: filed.contentDescription, released: filed.contentCreationDate, added: filed.addedDate,
            rating: filed.rating?.doubleValue
        ))
    }
}

#endif
