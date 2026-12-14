#if canImport(FoundationModels) && (os(iOS) || os(macOS) || os(visionOS))

import AskCore
import Foundation
import FoundationModels
import Testing

/// An app with rows and a tool of its own beside the search, as
/// docs/ADOPTING.md tells it to write them.
private struct SpotlightShelf: AskSpotlightDomain {
    typealias Row = Book

    let brand = LibraryDomain().brand
    let spotlight = AskSpotlightItems("books the reader owns", kinds: ["book": "com.example.mylibrary.books"], with: [.rating], inEnglish: true) { found in
        Book.shelf.first { $0.id == found.id }
    }

    func toolGroups(_ context: AskToolContext<Book>) -> [AskToolGroup] {
        [
            AskToolGroup(tools: [AskSpotlightTool(spotlight, context: context)]),
            AskToolGroup(conversationOnly: true, tools: [AddBook(context: context)])
        ]
    }
}

/// The search of what an app has in Spotlight, as a host without the posture
/// writes it. Nothing here searches: that takes an index.
@Suite(.timeLimit(.minutes(1))) struct CrossPostureSpotlightTests {
    private func context<Row>() -> AskToolContext<Row> {
        AskToolContext(collector: AskCollector(), relay: AskActivityRelay(), rowLimit: 12, tier: .onDevice, isConversation: true)
    }

    /// The guide's sample names no row type, and so shows AskKit's.
    @Test func theGuidesDomainHasTheSearch() {
        let domain = SpotlightLibrary()
        #expect(SpotlightLibrary.Row.self == AskSpotlightRow.self)
        #expect(domain.toolGroups(context()).flatMap(\.tools).map(\.name) == ["search_items"])
        #expect(domain.instructions(tier: .onDevice, isConversation: true, answerLanguage: nil).contains("books the reader owns"))
        #expect(!domain.searchPlanInstructions.isEmpty)
    }

    @Test func anAppsOwnRowsAndToolsStandBesideIt() {
        let groups = SpotlightShelf().toolGroups(context())
        #expect(groups.flatMap(\.tools).map(\.name) == ["search_items", "add_book"])
    }

    @Test func aSearchAndAnItemAreReadOffAnyActor() {
        let query = AskSpotlightQuery(words: ["jazz"], kind: "record", added: "last month", order: "oldest", releasedSince: 1950, releasedBefore: 1960)
        #expect(query.words == ["jazz"] && query.kind == "record" && query.releasedBefore == 1960)
        let item = AskSpotlightRow(id: "BookEntity/42", title: "Housekeeping", kind: "book", creator: "Marilynne Robinson", rating: 5)
        #expect(item.displayTitle == "Housekeeping" && item.genre == nil)
    }
}

#endif
