#if canImport(FoundationModels) && (os(iOS) || os(macOS) || os(visionOS))

import Foundation
import os

/// One call's search: what the model asked for, made into looks at the index.
nonisolated struct AskSpotlightSearch {
    /// The kind that stands for no choice.
    static let anyKind = "any"

    /// What to look for, each once. None is everything.
    let words: [String]
    let filters: [String]
    let order: AskSpotlightOrder
    private let kinds: [(name: String, domain: String)]
    private let fields: Set<AskSpotlightField>

    init(
        _ query: AskSpotlightQuery, kinds: [(name: String, domain: String)], fields: Set<AskSpotlightField>,
        now: Date = .now, calendar: Calendar = .current
    ) {
        self.kinds = kinds
        self.fields = fields

        let asked = query.kind.map(Self.folded) ?? Self.anyKind
        let kind = kinds.first { asked == Self.folded($0.name) || asked == Self.folded($0.name) + "s" }
        var words = query.words
        // A kind the app doesn't have, which only a model not held to the
        // schema can write, is still something to look for.
        if kind == nil, let named = query.kind, asked != Self.anyKind { words.append(named) }
        // A word that only repeats a choice finds nothing: the filter says it.
        var seen: Set<String> = ["", Self.anyKind]
        if let kind { seen.formUnion([Self.folded(kind.name), Self.folded(kind.name) + "s"]) }
        self.words = words.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { seen.insert(Self.folded($0)).inserted }

        let order = query.order.flatMap(AskSpotlightOrder.init) ?? .bestMatch
        self.order = order.field.map(fields.contains) ?? true ? order : .bestMatch

        var filters: [String] = []
        let domains = kind.map { [$0.domain] } ?? kinds.map(\.domain)
        if !domains.isEmpty { filters.append(domains.map { "domainIdentifier == \(Self.quoted($0))" }.joined(separator: " || ")) }
        if fields.contains(.releaseDate) {
            if let start = query.releasedSince.flatMap({ AskSpotlightDates.start(ofYear: $0, in: calendar.timeZone) }) {
                filters.append("contentCreationDate >= \(Self.quoted(start))")
            }
            if let end = query.releasedBefore.flatMap({ AskSpotlightDates.start(ofYear: $0, in: calendar.timeZone) }) {
                filters.append("contentCreationDate < \(Self.quoted(end))")
            }
        }
        if fields.contains(.dateAdded), let span = query.added.flatMap(AskSpotlightSpan.init)?.interval(at: now, in: calendar) {
            filters.append("addedDate >= \(Self.quoted(span.start))")
            filters.append("addedDate < \(Self.quoted(span.end))")
        }
        self.filters = filters
    }

    /// What the index holds that fits, or how it didn't answer.
    func run(in index: AskSpotlightIndex, within limit: Duration) async throws -> AskSpotlightFound {
        guard let byWords = try await AskDeadline.run(limit, { [self] in try await look(in: index, byMeaning: false) }) else { return .late }
        guard byWords.isEmpty, !words.isEmpty else { return .items(byWords, byMeaning: false) }
        // Asked again when empty: until the words are ready to be compared by
        // meaning, about a tenth of a second, Spotlight finds nothing and
        // doesn't say why.
        let byMeaning = try await AskDeadline.run(limit) { [self] in
            for pause in [Duration.zero, .milliseconds(250), .milliseconds(500)] {
                try await Task.sleep(for: pause)
                let found = try await look(in: index, byMeaning: true)
                if !found.isEmpty { return found }
            }
            return []
        }
        guard let byMeaning else { return .late }
        return .items(byMeaning, byMeaning: true)
    }

    /// What each of the words finds, every item once, in the order asked for.
    private func look(in index: AskSpotlightIndex, byMeaning: Bool) async throws -> [AskSpotlightHit] {
        var lists: [[AskSpotlightHit]] = []
        for text in words.isEmpty ? [""] : words {
            lists.append(try await index.find(AskSpotlightRequest(text: text, filters: filters, byMeaning: byMeaning)))
        }
        return order.sorted(Self.dealt(lists).map(known))
    }

    /// The lists taken in turn, so each thing asked about has its best match
    /// among the first rows, however many another one finds.
    private static func dealt(_ lists: [[AskSpotlightHit]]) -> [AskSpotlightHit] {
        var seen = Set<String>()
        return (0..<(lists.map(\.count).max() ?? 0)).flatMap { place in
            lists.compactMap { $0.indices.contains(place) ? $0[place] : nil }
        }.filter { seen.insert($0.row.id).inserted }
    }

    /// The hit with the app's name for its kind, and without a date or a
    /// rating the app didn't say it files: a file's creation date, say, isn't
    /// a release date.
    private func known(_ hit: AskSpotlightHit) -> AskSpotlightHit {
        let row = hit.row
        return AskSpotlightHit(domain: hit.domain, row: AskSpotlightRow(
            id: row.id, title: row.title, kind: kinds.first { $0.domain == hit.domain }?.name,
            creator: row.creator, genre: row.genre, summary: row.summary,
            released: fields.contains(.releaseDate) ? row.released : nil,
            added: fields.contains(.dateAdded) ? row.added : nil,
            rating: fields.contains(.rating) ? row.rating : nil
        ))
    }

    private static func folded(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func quoted(_ text: String) -> String {
        "\"\(text.replacing("\\", with: "\\\\").replacing("\"", with: "\\\""))\""
    }

    private static func quoted(_ date: Date) -> String { "$time.iso(\(date.formatted(.iso8601)))" }
}

/// What came of a search.
nonisolated enum AskSpotlightFound: Sendable, Equatable {
    /// Everything that fits, and whether it was found only by meaning.
    case items([AskSpotlightHit], byMeaning: Bool)
    /// Spotlight didn't answer in time.
    case late
    /// Spotlight failed, with the error's tag.
    case failed(String)

    /// What the model is told where there are no items to show. Both ways of
    /// not knowing read alike to it: neither says that nothing is there.
    var words: String {
        switch self {
        case .items: AskSpotlightWords.result([], of: 0, byMeaning: false)
        case .late, .failed: "The search isn't working right now, so what is there isn't known. Asking again in a moment may help."
        }
    }

    /// How many, and never of what.
    var logLine: String {
        switch self {
        case .items(let hits, false): "\(hits.count) found by their words"
        case .items(let hits, true): "none found by their words, \(hits.count) by meaning"
        case .late: "Spotlight didn't answer in time, which is not the same as nothing found"
        case .failed(let tag): "Spotlight failed, which is not the same as nothing found: \(tag)"
        }
    }

    var logLevel: OSLogType {
        switch self {
        case .items: .info
        case .late, .failed: .error
        }
    }
}

/// What comes first.
nonisolated enum AskSpotlightOrder: String, CaseIterable {
    case bestMatch = "best match"
    case oldest
    case newest
    case highestRated = "highest rated"
    case lowestRated = "lowest rated"
    case lastAdded = "last added"

    /// What an item has to carry to be put in this order.
    var field: AskSpotlightField? {
        switch self {
        case .bestMatch: nil
        case .oldest, .newest: .releaseDate
        case .highestRated, .lowestRated: .rating
        case .lastAdded: .dateAdded
        }
    }

    /// An item without the date or the rating comes last either way.
    func sorted(_ hits: [AskSpotlightHit]) -> [AskSpotlightHit] {
        func by<Value: Comparable>(_ value: (AskSpotlightRow) -> Value?, _ precedes: (Value, Value) -> Bool) -> [AskSpotlightHit] {
            hits.sorted { one, other in
                guard let one = value(one.row) else { return false }
                guard let other = value(other.row) else { return true }
                return precedes(one, other)
            }
        }
        return switch self {
        case .bestMatch: hits
        case .oldest: by(\.released, <)
        case .newest: by(\.released, >)
        case .highestRated: by(\.rating, >)
        case .lowestRated: by(\.rating, <)
        case .lastAdded: by(\.added, >)
        }
    }
}

/// When something was added. Whole phrases, since a list of part of them has
/// the model finish one it began with another (docs/ADOPTING.md, The rules for
/// tools).
nonisolated enum AskSpotlightSpan: String, CaseIterable {
    case anyTime = "any time"
    case today
    case yesterday
    case thisWeek = "this week"
    case lastWeek = "last week"
    case thisMonth = "this month"
    case lastMonth = "last month"
    case thisYear = "this year"
    case lastYear = "last year"

    /// The span around `now` in the reader's own calendar, whose week may
    /// begin on a Sunday or a Monday. Nil for any time.
    func interval(at now: Date, in calendar: Calendar) -> DateInterval? {
        let (unit, isPast): (Calendar.Component, Bool)
        switch self {
        case .anyTime: return nil
        case .today: (unit, isPast) = (.day, false)
        case .yesterday: (unit, isPast) = (.day, true)
        case .thisWeek: (unit, isPast) = (.weekOfYear, false)
        case .lastWeek: (unit, isPast) = (.weekOfYear, true)
        case .thisMonth: (unit, isPast) = (.month, false)
        case .lastMonth: (unit, isPast) = (.month, true)
        case .thisYear: (unit, isPast) = (.year, false)
        case .lastYear: (unit, isPast) = (.year, true)
        }
        guard let current = calendar.dateInterval(of: unit, for: now) else { return nil }
        return isPast ? calendar.dateInterval(of: unit, for: current.start.addingTimeInterval(-1)) : current
    }
}

/// Dates as the model writes and reads them: Gregorian years, in the reader's
/// time zone.
nonisolated enum AskSpotlightDates {
    /// When `year` begins. An item filed as 1 January in the reader's own time
    /// is in that year, where midnight in Greenwich could put it in the one
    /// before.
    static func start(ofYear year: Int, in timeZone: TimeZone) -> Date? {
        gregorian(timeZone).date(from: DateComponents(year: year, month: 1, day: 1))
    }

    static func year(of date: Date, in timeZone: TimeZone = .current) -> Int {
        gregorian(timeZone).component(.year, from: date)
    }

    static func day(_ date: Date, in timeZone: TimeZone = .current) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day())
    }

    private static func gregorian(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

#endif
