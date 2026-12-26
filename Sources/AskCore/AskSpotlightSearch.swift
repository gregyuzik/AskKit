#if canImport(FoundationModels) && (os(iOS) || os(macOS) || os(visionOS))

import Foundation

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

    init<Row>(_ query: AskSpotlightQuery, of items: AskSpotlightItems<Row>, now: Date = .now, calendar: Calendar = .current) {
        kinds = items.kinds
        fields = items.fields

        func folded(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let asked = query.kind.map(folded) ?? Self.anyKind
        let kind = kinds.first { asked == folded($0.name) }
        // A kind the app doesn't have, which only a model not held to the
        // schema can write, is still something to look for.
        let words = query.words + (kind == nil && asked != Self.anyKind ? [asked] : [])
        // "records" is in no record's words, and the filter says it already.
        // An app with one kind offers no choice of it, and every search is of
        // that kind.
        var seen: Set<String> = ["", Self.anyKind]
        if let kind = kind ?? (kinds.count == 1 ? kinds.first : nil) {
            seen.formUnion([folded(kind.name), folded(kind.name) + "s"])
        }
        self.words = words.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { seen.insert(folded($0)).inserted }

        let order = query.order.flatMap(AskSpotlightOrder.init) ?? .bestMatch
        self.order = order.field.map(fields.contains) ?? true ? order : .bestMatch

        var filters: [String] = []
        func require(_ attribute: String, _ comparison: String, _ date: Date?) {
            if let date { filters.append("\(attribute) \(comparison) $time.iso(\(date.formatted(.iso8601)))") }
        }
        // The years are Gregorian whatever calendar the reader uses, and begin
        // when the reader's do: an item filed as 1 January there is in its year.
        func start(of year: Int?) -> Date? {
            year.flatMap { DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: calendar.timeZone, year: $0, month: 1, day: 1).date }
        }
        let domains = kind.map { [$0.domain] } ?? kinds.map(\.domain)
        if !domains.isEmpty {
            filters.append(domains.map { "domainIdentifier == \"\($0.replacing("\\", with: "\\\\").replacing("\"", with: "\\\""))\"" }.joined(separator: " || "))
        }
        if fields.contains(.releaseDate) {
            require("contentCreationDate", ">=", start(of: query.releasedSince))
            require("contentCreationDate", "<", start(of: query.releasedBefore))
        }
        if fields.contains(.dateAdded), let span = query.added.flatMap(AskSpotlightSpan.init)?.interval(at: now, in: calendar) {
            require("addedDate", ">=", span.start)
            require("addedDate", "<", span.end)
        }
        self.filters = filters
    }

    /// Everything that fits, by words, or by meaning where no word matches.
    ///
    /// - Throws: `AskSpotlightLate` where Spotlight didn't answer in time, or
    ///   what it threw. Neither is "nothing found".
    func run(in index: AskSpotlightIndex) async throws -> (rows: [AskSpotlightRow], byMeaning: Bool) {
        let byWords = try await look(in: index, byMeaning: false)
        guard byWords.isEmpty, !words.isEmpty else { return (byWords, false) }
        for pause in index.pauses {
            try await Task.sleep(for: pause)
            let near = try await look(in: index, byMeaning: true)
            if !near.isEmpty { return (near, true) }
        }
        return ([], false)
    }

    /// What each of the words finds, every item once, in the order asked for.
    private func look(in index: AskSpotlightIndex, byMeaning: Bool) async throws -> [AskSpotlightRow] {
        let found = try await AskDeadline.run(index.limit) { [words, filters] in
            var lists: [[AskSpotlightHit]] = []
            for text in words.isEmpty ? [""] : words {
                lists.append(try await index.find(AskSpotlightRequest(text: text, filters: filters, byMeaning: byMeaning)))
            }
            return lists
        }
        guard let found else { throw AskSpotlightLate() }
        // In turn, so each thing asked about has its best match among the
        // first rows, however many another one finds.
        var seen = Set<String>()
        let dealt = (0..<(found.map(\.count).max() ?? 0)).flatMap { place in
            found.compactMap { $0.indices.contains(place) ? $0[place] : nil }
        }
        return order.sorted(dealt.filter { seen.insert($0.row.id).inserted }.map(row))
    }

    /// The item with the app's name for its kind, and without a date or a
    /// rating the app didn't say it files: a file's creation date, say, isn't
    /// a release date.
    private func row(_ hit: AskSpotlightHit) -> AskSpotlightRow {
        let filed = hit.row
        return AskSpotlightRow(
            id: filed.id, title: filed.title, kind: kinds.first { $0.domain == hit.domain }?.name,
            creator: filed.creator, genre: filed.genre, summary: filed.summary,
            released: fields.contains(.releaseDate) ? filed.released : nil,
            added: fields.contains(.dateAdded) ? filed.added : nil,
            rating: fields.contains(.rating) ? filed.rating : nil
        )
    }
}

/// Spotlight didn't answer in time.
nonisolated struct AskSpotlightLate: Error {}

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
    func sorted(_ rows: [AskSpotlightRow]) -> [AskSpotlightRow] {
        func by<Value: Comparable>(_ value: (AskSpotlightRow) -> Value?, _ precedes: (Value, Value) -> Bool) -> [AskSpotlightRow] {
            rows.sorted { one, other in
                guard let one = value(one) else { return false }
                guard let other = value(other) else { return true }
                return precedes(one, other)
            }
        }
        return switch self {
        case .bestMatch: rows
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
        let unit: Calendar.Component
        switch self {
        case .anyTime: return nil
        case .today, .yesterday: unit = .day
        case .thisWeek, .lastWeek: unit = .weekOfYear
        case .thisMonth, .lastMonth: unit = .month
        case .thisYear, .lastYear: unit = .year
        }
        guard let current = calendar.dateInterval(of: unit, for: now) else { return nil }
        let isPast = [.yesterday, .lastWeek, .lastMonth, .lastYear].contains(self)
        return isPast ? calendar.dateInterval(of: unit, for: current.start.addingTimeInterval(-1)) : current
    }
}

#endif
