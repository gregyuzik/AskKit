#if canImport(FoundationModels) && (os(iOS) || os(macOS) || os(visionOS))

import Foundation
import FoundationModels
import Synchronization
import Testing

@testable import AskCore

// `search_items` against a stand-in for the index. Nothing here reads or files
// anything in Spotlight, and no test waits for its clock: the stand-in's limit
// sets no timer, or is one that has only to expire.

/// What stands in for an app's index: what each text finds, by words and by
/// meaning, and every look it was asked for.
nonisolated private final class StandIn: Sendable {
    let looks = Mutex<[AskSpotlightRequest]>([])
    let preparations = Mutex(0)

    /// What `search_items` would ask, with `answer` called for each look with
    /// how many came before it.
    func index(
        limit: Duration = .seconds(Int.max), _ answer: @escaping @Sendable (AskSpotlightRequest, Int) async throws -> [AskSpotlightHit]
    ) -> AskSpotlightIndex {
        AskSpotlightIndex(
            prepare: { self.preparations.withLock { $0 += 1 } },
            find: { request in
                let earlier = self.looks.withLock { looks in
                    looks.append(request)
                    return looks.count - 1
                }
                return try await answer(request, earlier)
            },
            limit: limit, pauses: [.zero, .zero, .zero]
        )
    }

    /// An index whose words find these, and whose meanings find nothing.
    func index(_ found: [String: [AskSpotlightHit]]) -> AskSpotlightIndex {
        index { request, _ in request.byMeaning ? [] : found[request.text] ?? [] }
    }

    /// The text of each look, with "~" before one by meaning.
    var asked: [String] { looks.withLock { $0.map { ($0.byMeaning ? "~" : "") + $0.text } } }
    var filters: [[String]] { looks.withLock { $0.map(\.filters) } }
}

nonisolated private func hit(_ id: String, _ title: String, in domain: String = "app.books", year: Int? = nil, rating: Double? = nil) -> AskSpotlightHit {
    let released = year.flatMap { Calendar(identifier: .gregorian).date(from: DateComponents(year: $0, month: 6)) }
    return AskSpotlightHit(domain: domain, row: AskSpotlightRow(id: id, title: title, released: released, rating: rating))
}

nonisolated private let kinds: KeyValuePairs = ["book": "app.books", "record": "app.records"]
nonisolated private let notWorking = "The search isn't working right now, so what is there isn't known. Asking again in a moment may help."

@Suite(.hangBackstop) struct AskSpotlightToolTests {
    private let standIn = StandIn()

    private func context(rows: Int = 12) -> AskToolContext<AskSpotlightRow> {
        AskToolContext(collector: AskCollector(), relay: AskActivityRelay(), rowLimit: rows, tier: .onDevice, isConversation: true)
    }

    private func items(_ index: AskSpotlightIndex, with fields: Set<AskSpotlightField> = []) -> AskSpotlightItems<AskSpotlightRow> {
        var items = AskSpotlightItems("books and records the reader owns", kinds: kinds, with: fields)
        items.index = index
        return items
    }

    // MARK: - Nothing found, and not knowing

    @Test func nothingFoundSaysSoAndRecordsNothing() async throws {
        let context = context()
        let said = try await AskSpotlightTool(items(standIn.index([:])), context: context).call(arguments: AskSpotlightQuery(words: ["opera"]))
        #expect(said == "Nothing found.")
        #expect(await context.collector.rows.isEmpty)
        #expect(await context.collector.toolCallCount == 1)
    }

    /// An index that never answers is given up on, and never read as empty.
    @Test(arguments: [false, true]) func aSlowIndexIsNotAnEmptyOne(onlyByMeaning: Bool) async throws {
        let index = standIn.index(limit: .milliseconds(onlyByMeaning ? 200 : 0)) { request, _ in
            if onlyByMeaning, !request.byMeaning { return [] }
            try await Task.sleep(for: .seconds(86_400))
            return []
        }
        let context = context()
        let said = try await AskSpotlightTool(items(index), context: context).call(arguments: AskSpotlightQuery(words: ["opera"]))
        #expect(said == notWorking)
        #expect(await context.collector.rows.isEmpty)
    }

    @Test(arguments: [false, true]) func aFailingIndexIsNotAnEmptyOne(onlyByMeaning: Bool) async throws {
        let index = standIn.index { request, _ in
            if onlyByMeaning, !request.byMeaning { return [] }
            throw CocoaError(.featureUnsupported)
        }
        let said = try await AskSpotlightTool(items(index), context: context()).call(arguments: AskSpotlightQuery(words: ["opera"]))
        #expect(said == notWorking)
    }

    /// A turn that is stopped stays stopped: it isn't a search that failed.
    @Test func aStoppedSearchThrowsItsCancellation() async throws {
        let tool = AskSpotlightTool(items(standIn.index { _, _ in
            try await Task.sleep(for: .seconds(86_400))
            return []
        }), context: context())
        let call = Task { try await tool.call(arguments: AskSpotlightQuery(words: ["opera"])) }
        await yieldUntil { !standIn.asked.isEmpty }
        call.cancel()
        await #expect(throws: CancellationError.self) { try await valueOf(call) }
    }

    // MARK: - Words, then meaning

    @Test func meaningIsNotAskedWhereAWordMatches() async throws {
        let index = standIn.index { request, _ in request.text == "jazz" ? [hit("r1", "Blue Hour", in: "app.records")] : [hit("b1", "Near Enough")] }
        let said = try await AskSpotlightTool(items(index), context: context()).call(arguments: AskSpotlightQuery(words: ["jazz"]))
        #expect(said == "Total found: 1.\nBlue Hour | record")
        #expect(standIn.asked == ["jazz"])
    }

    @Test func meaningIsAskedWhereNoWordMatchesAndSaysSo() async throws {
        let index = standIn.index { request, _ in request.byMeaning ? [hit("b1", "Night Tide")] : [] }
        let said = try await AskSpotlightTool(items(index), context: context()).call(arguments: AskSpotlightQuery(words: ["relaxing"]))
        #expect(said == "Nothing matches the words. Near in meaning: 1.\nNight Tide | book")
        #expect(standIn.asked == ["relaxing", "~relaxing"])
    }

    /// Search by meaning that isn't ready finds nothing and doesn't say why.
    @Test func aColdSearchByMeaningIsAskedAgain() async throws {
        let index = standIn.index { request, earlier in request.byMeaning && earlier > 2 ? [hit("b1", "Night Tide")] : [] }
        let said = try await AskSpotlightTool(items(index), context: context()).call(arguments: AskSpotlightQuery(words: ["relaxing"]))
        #expect(said.hasSuffix("Night Tide | book"))
        #expect(standIn.asked == ["relaxing", "~relaxing", "~relaxing", "~relaxing"])
    }

    /// No words is everything that passes the filters, which has no meaning to
    /// go by.
    @Test func noWordsFindsEverythingAndNeverGoesByMeaning() async throws {
        let said = try await AskSpotlightTool(items(standIn.index([:])), context: context()).call(arguments: AskSpotlightQuery(words: []))
        #expect(said == "Nothing found.")
        #expect(standIn.asked == [""])
    }

    /// Made with the tool, so as the session is, ahead of the first question.
    @Test func searchByMeaningIsMadeReadyWithTheTool() {
        _ = AskSpotlightTool(items(standIn.index([:])), context: context())
        #expect(standIn.preparations.withLock { $0 } == 1)
    }

    // MARK: - What it shows

    /// The count is of everything, and only the rows shown are recorded, since
    /// a tile can show only what the model read.
    @Test func aCutListSaysHowManyMore() async throws {
        let context = context(rows: 2)
        let index = standIn.index(["": (1...5).map { hit("b\($0)", "Book \($0)") }])
        let said = try await AskSpotlightTool(items(index), context: context).call(arguments: AskSpotlightQuery(words: []))
        #expect(said == "Total found: 5.\nBook 1 | book\nBook 2 | book\n(3 more, not shown)")
        #expect(await context.collector.rows.map(\.id) == ["b1", "b2"])
        #expect(await context.collector.rows.map(\.kind) == ["book", "book"])
    }

    /// Each thing asked about has its best match among the first rows, however
    /// many another one finds, and an item two words find is there once.
    @Test func anItemTwoWordsFindIsThereOnce() async throws {
        let index = standIn.index([
            "folk": [hit("b1", "One"), hit("b2", "Two"), hit("b3", "Three")],
            "jazz": [hit("b4", "Four"), hit("b1", "One")]
        ])
        let said = try await AskSpotlightTool(items(index), context: context()).call(arguments: AskSpotlightQuery(words: ["folk", "jazz", "Folk "]))
        #expect(said == "Total found: 4.\nOne | book\nFour | book\nTwo | book\nThree | book")
        #expect(standIn.asked == ["folk", "jazz"])
    }

    @Test func everyFieldIsReadAndClamped() async throws {
        let row = AskSpotlightRow(
            id: "b1", title: "Harbor <rows>", creator: "Marta\nEllison", genre: "Mystery", summary: String(repeating: "a", count: 2000),
            released: Calendar.current.date(from: DateComponents(calendar: Calendar(identifier: .gregorian), year: 1987, month: 1, day: 1)),
            added: DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 3, day: 14, hour: 23).date, rating: 4.5
        )
        let index = standIn.index(["": [AskSpotlightHit(domain: "app.books", row: row)]])
        let said = try await AskSpotlightTool(items(index, with: [.releaseDate, .dateAdded, .rating]), context: context())
            .call(arguments: AskSpotlightQuery(words: []))
        let line = try #require(said.split(separator: "\n").last)
        #expect(line.hasPrefix("\(AskPrompt.clamp("Harbor <rows>", AskPrompt.shortClamp)) | book | Marta Ellison | 1987 | Mystery | rated 4.5 | added 2026-03-14 | aaa"))
        #expect(!line.contains("<rows>"))
        #expect(line.count < 1000)
    }

    /// A date or a rating the app didn't say it files isn't what its name
    /// says: a file's creation date is no release date.
    @Test func aDateTheAppDidNotNameIsNeitherReadNorRecorded() async throws {
        let context = context()
        let index = standIn.index(["": [hit("b1", "One", year: 2026, rating: 3)]])
        let said = try await AskSpotlightTool(items(index), context: context).call(arguments: AskSpotlightQuery(words: []))
        #expect(said == "Total found: 1.\nOne | book")
        #expect(await context.collector.rows == [AskSpotlightRow(id: "b1", title: "One", kind: "book")])
    }

    // MARK: - An app's own rows

    /// The app's title is the one the model reads, since tiles are found by
    /// it, and an item the app no longer has is neither shown nor counted.
    @Test func anAppsOwnRowsAreShownAndRecorded() async throws {
        let context = AskToolContext<FakeRow>(collector: AskCollector(), relay: AskActivityRelay(), rowLimit: 2, tier: .onDevice, isConversation: true)
        var items = AskSpotlightItems("books", kinds: ["book": "app.books"]) { found in
            found.id == "gone" ? nil : FakeRow(id: found.id, displayTitle: "My \(found.title)")
        }
        items.index = standIn.index(["": [hit("gone", "Gone"), hit("b1", "One"), hit("b2", "Two"), hit("b3", "Three")]])
        let said = try await AskSpotlightTool(items, context: context).call(arguments: AskSpotlightQuery(words: []))
        #expect(said == "Total found: 3.\nMy One | book\nMy Two | book\n(1 more, not shown)")
        #expect(await context.collector.rows.map(\.id) == ["b1", "b2"])
    }

    /// An item the app no longer has is left out of the count wherever it is
    /// in the list, past the last row shown too.
    @Test func anItemGonePastTheLastRowShownIsNotCounted() async throws {
        let context = AskToolContext<FakeRow>(collector: AskCollector(), relay: AskActivityRelay(), rowLimit: 1, tier: .onDevice, isConversation: true)
        var items = AskSpotlightItems("books") { found in
            found.id.hasPrefix("gone") ? nil : FakeRow(id: found.id, displayTitle: found.title)
        }
        items.index = standIn.index(["": [hit("b1", "One"), hit("gone1", "Gone"), hit("b2", "Two"), hit("gone2", "Gone too")]])
        let said = try await AskSpotlightTool(items, context: context).call(arguments: AskSpotlightQuery(words: []))
        #expect(said == "Total found: 2.\nOne\n(1 more, not shown)")
        #expect(await context.collector.rows.map(\.id) == ["b1"])
    }

    // MARK: - The arguments

    /// The schema offers only what the app's items can be searched by.
    @Test(arguments: [
        ([], ["words", "kind"]),
        ([.releaseDate], ["words", "kind", "order", "releasedSince", "releasedBefore"]),
        ([.dateAdded], ["words", "kind", "added", "order"]),
        ([.rating], ["words", "kind", "order"]),
        ([.releaseDate, .dateAdded, .rating], ["words", "kind", "added", "order", "releasedSince", "releasedBefore"])
    ] as [(Set<AskSpotlightField>, [String])])
    func anArgumentIsThereOnlyForWhatTheAppFiles(fields: Set<AskSpotlightField>, names: [String]) throws {
        let offered = try arguments(of: items(standIn.index([:]), with: fields))
        #expect(Set(offered.keys) == Set(names))
        #expect(offered["kind"]?["enum"] as? [String] == ["any", "book", "record"])
    }

    @Test func anOrderIsThereOnlyForWhatTheAppFiles() throws {
        let offered = try arguments(of: items(standIn.index([:]), with: [.rating]))
        #expect(offered["order"]?["enum"] as? [String] == ["best match", "highest rated", "lowest rated"])
    }

    @Test func oneKindIsNoChoice() throws {
        var items = AskSpotlightItems("books", kinds: ["book": "app.books"])
        items.index = standIn.index([:])
        #expect(try Set(arguments(of: items).keys) == ["words"])
    }

    /// What the model writes where it was offered no more than the words.
    @Test func aCallWithTheWordsAloneIsRead() throws {
        #expect(try AskSpotlightQuery(GeneratedContent(json: #"{"words": ["jazz"]}"#)) == AskSpotlightQuery(words: ["jazz"]))
    }

    private func arguments(of items: AskSpotlightItems<AskSpotlightRow>) throws -> [String: [String: Any]] {
        let schema = try JSONSerialization.jsonObject(with: JSONEncoder().encode(AskSpotlightTool(items, context: context()).parameters))
        return try #require((schema as? [String: Any])?["properties"] as? [String: [String: Any]])
    }
}

/// What a call's arguments become: the words, the filters and the order.
@Suite struct AskSpotlightSearchTests {
    private static let berlin = calendar("Europe/Berlin", firstWeekday: 2)

    private static func calendar(_ zone: String, firstWeekday: Int) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone) ?? .gmt
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    private func search(
        _ query: AskSpotlightQuery, with fields: Set<AskSpotlightField> = [.releaseDate, .dateAdded, .rating],
        now: Date = .now, in calendar: Calendar = AskSpotlightSearchTests.berlin
    ) -> AskSpotlightSearch {
        AskSpotlightSearch(query, of: AskSpotlightItems("things", kinds: kinds, with: fields), now: now, calendar: calendar)
    }

    private let everyKind = #"domainIdentifier == "app.books" || domainIdentifier == "app.records""#

    /// With no kind, only the app's own domains are searched: the system files
    /// things of its own under an app.
    @Test func theKindIsTheDomainItIsFiledUnder() {
        #expect(search(AskSpotlightQuery(words: ["jazz"], kind: "record")).filters == [#"domainIdentifier == "app.records""#])
        #expect(search(AskSpotlightQuery(words: ["jazz"], kind: "any")).filters == [everyKind])
        #expect(search(AskSpotlightQuery(words: ["jazz"])).filters == [everyKind])
        #expect(AskSpotlightSearch(AskSpotlightQuery(words: []), of: AskSpotlightItems("things")).filters.isEmpty)
    }

    /// "records" is in no record's words: the kind says it already.
    @Test func aWordThatRepeatsTheKindIsLeftOut() {
        #expect(search(AskSpotlightQuery(words: ["Records", "record", " jazz ", "", "any"], kind: "record")).words == ["jazz"])
    }

    /// An app with one kind has no kind to choose, so "books" comes as a word,
    /// and no book has it among its own.
    @Test func aWordThatRepeatsTheOnlyKindIsLeftOut() {
        let items = AskSpotlightItems("books", kinds: ["Book": "app.books"])
        let search = AskSpotlightSearch(AskSpotlightQuery(words: ["books", "jazz"]), of: items)
        #expect(search.words == ["jazz"])
        #expect(search.filters == [#"domainIdentifier == "app.books""#])
        #expect(AskSpotlightSearch(AskSpotlightQuery(words: ["Book"]), of: items).words.isEmpty)
        // Of two kinds, one only named in the words is still looked for.
        #expect(self.search(AskSpotlightQuery(words: ["books"])).words == ["books"])
    }

    /// Only a model not held to the schema can write one, and it is still
    /// something to look for.
    @Test func anUnknownKindIsLookedForAsAWord() {
        let search = search(AskSpotlightQuery(words: ["harbor"], kind: "film"))
        #expect(search.words == ["harbor", "film"])
        #expect(search.filters == [everyKind])
    }

    /// A year begins when the reader's does, whatever calendar they read: an
    /// item filed as 1 January there is in it.
    @Test(arguments: [Calendar.Identifier.gregorian, .buddhist]) func aYearIsTheReadersOwn(identifier: Calendar.Identifier) {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = Self.berlin.timeZone
        let search = search(AskSpotlightQuery(words: [], releasedSince: 1980, releasedBefore: 1990), in: calendar)
        #expect(search.filters.dropFirst() == [
            "contentCreationDate >= $time.iso(1979-12-31T23:00:00Z)", "contentCreationDate < $time.iso(1989-12-31T23:00:00Z)"
        ])
    }

    /// Sunday, 13 December 2026, 12:00 in Berlin.
    @Test(arguments: [
        ("today", "2026-12-12T23:00:00Z", "2026-12-13T23:00:00Z"),
        ("yesterday", "2026-12-11T23:00:00Z", "2026-12-12T23:00:00Z"),
        ("this week", "2026-12-06T23:00:00Z", "2026-12-13T23:00:00Z"),
        ("last week", "2026-11-29T23:00:00Z", "2026-12-06T23:00:00Z"),
        ("last month", "2026-10-31T23:00:00Z", "2026-11-30T23:00:00Z"),
        ("last year", "2024-12-31T23:00:00Z", "2025-12-31T23:00:00Z")
    ]) func aSpanIsReadInTheReadersCalendar(span: String, start: String, end: String) throws {
        let now = try Date("2026-12-13T11:00:00Z", strategy: .iso8601)
        let search = search(AskSpotlightQuery(words: [], added: span), now: now)
        #expect(search.filters.dropFirst() == ["addedDate >= $time.iso(\(start))", "addedDate < $time.iso(\(end))"])
    }

    @Test func anyTimeIsNoFilter() {
        #expect(search(AskSpotlightQuery(words: [], added: "any time")).filters == [everyKind])
    }

    /// What the app didn't say it files is ignored, if a model asks anyway.
    @Test func anArgumentTheAppFilesNothingForIsIgnored() {
        let query = AskSpotlightQuery(words: [], added: "today", order: "oldest", releasedSince: 1980, releasedBefore: 1990)
        let search = search(query, with: [])
        #expect(search.filters == [everyKind])
        #expect(search.order == .bestMatch)
    }

    /// Each order, with an item that lacks the date or the rating last.
    @Test(arguments: [
        ("best match", ["b2", "b1", "none", "b3"]), ("oldest", ["b1", "b2", "b3", "none"]), ("newest", ["b3", "b2", "b1", "none"]),
        ("highest rated", ["b2", "b3", "b1", "none"]), ("lowest rated", ["b1", "b3", "b2", "none"])
    ]) func itemsComeInTheOrderAskedFor(order: String, ids: [String]) async throws {
        let index = StandIn().index(["": [
            hit("b2", "Two", year: 1980, rating: 5), hit("b1", "One", year: 1950, rating: 1),
            hit("none", "None"), hit("b3", "Three", year: 1990, rating: 3)
        ]])
        let found = try await search(AskSpotlightQuery(words: [], order: order)).run(in: index)
        #expect(found.rows.map(\.id) == ids)
    }
}

/// A domain that writes a brand and a description of its items, and nothing
/// else.
@Suite(.hangBackstop) struct AskSpotlightDomainTests {
    private struct Shelf: AskSpotlightDomain {
        var spotlight = AskSpotlightItems("books and records the reader owns", kinds: kinds)
        let brand = AskBrand(
            title: "t", appDirectory: "AskSpotlightTests", logSubsystem: "s", help: "h",
            firstScreenHeadline: "h", firstScreenSentence: "s", disclosureSentence: "d", scopeCaveat: "c"
        )

        init(_ index: AskSpotlightIndex) { spotlight.index = index }
    }

    private let context = AskToolContext<AskSpotlightRow>(
        collector: AskCollector(), relay: AskActivityRelay(), rowLimit: 12, tier: .onDevice, isConversation: true
    )

    @Test func itHasTheToolAndInstructionsThatNameIt() {
        let shelf = Shelf(StandIn().index([:]))
        #expect(shelf.toolGroups(context).flatMap(\.tools).map(\.name) == ["search_items"])
        let instructions = shelf.instructions(tier: .onDevice, isConversation: true, answerLanguage: nil)
        #expect(instructions.contains("search_items") && instructions.contains("books and records the reader owns"))
    }

    /// The planner has no tools, so its words name none, and its schema can't
    /// say the app's kinds, so they do.
    @Test func thePlannerIsToldTheKindsAndNoTool() {
        let shelf = Shelf(StandIn().index([:]))
        #expect(shelf.searchPlanInstructions.contains("any, book, record"))
        #expect(!shelf.searchPlanInstructions.contains("search_items"))
    }

    @Test func theGroundedRetryRunsTheToolsOwnSearch() async throws {
        let shelf = Shelf(StandIn().index(["jazz": [hit("r1", "Blue Hour", in: "app.records")]]))
        #expect(try await shelf.search(AskSpotlightQuery(words: ["jazz"]), context: context) == "Total found: 1.\nBlue Hour | record")
        #expect(await context.collector.rows.map(\.id) == ["r1"])
        #expect(await context.collector.toolCallCount == 1)
    }

    /// The first screen says there is nothing to ask about only where the
    /// index said so, and not where it said nothing.
    @Test func theOverviewCountsWhatIsFiled() async {
        #expect(await Shelf(StandIn().index(["": [hit("b1", "One"), hit("r1", "Two", in: "app.records")]])).overview().total == 2)
        #expect(await Shelf(StandIn().index([:])).overview().isEmpty)
        let hung = StandIn().index(limit: .zero) { _, _ in
            try await Task.sleep(for: .seconds(86_400))
            return []
        }
        #expect(await !Shelf(hung).overview().isEmpty)
        #expect(await !Shelf(StandIn().index { _, _ in throw CocoaError(.featureUnsupported) }).overview().isEmpty)
    }

    /// An item the app no longer has is nothing to ask about.
    @Test func theOverviewLeavesOutWhatTheAppNoLongerHas() async {
        var shelf = Shelf(StandIn().index([:]))
        var items = AskSpotlightItems<AskSpotlightRow>("books", row: { $0.id == "gone" ? nil : $0 })
        items.index = StandIn().index(["": [hit("gone", "Gone")]])
        shelf.spotlight = items
        #expect(await shelf.overview().isEmpty)
        items.index = StandIn().index(["": [hit("gone", "Gone"), hit("b1", "One")]])
        shelf.spotlight = items
        #expect(await shelf.overview().total == 1)
    }

    /// Items in English are looked for in English, by the tool and by the
    /// planner. Any others are looked for as the reader wrote them.
    @Test(arguments: [false, true]) func theWordsAreInTheItemsLanguage(inEnglish: Bool) throws {
        var shelf = Shelf(StandIn().index([:]))
        var items = AskSpotlightItems("books", inEnglish: inEnglish)
        items.index = shelf.spotlight.index
        shelf.spotlight = items
        let schema = try String(bytes: JSONEncoder().encode(AskSpotlightTool(items, context: context).parameters), encoding: .utf8)
        #expect(schema?.contains("English") == inEnglish)
        #expect(shelf.searchPlanInstructions.contains("English") == inEnglish)
    }
}

#endif
