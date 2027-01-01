import Foundation

/// Reads the days and the parts of the day a text names. `AskTimeWords` says
/// what for.
nonisolated struct AskDayReader {
    /// By `Calendar`'s numbers, less one.
    static let weekdays: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]

    private struct Item {
        var range: Range<Int>
        var terms: [AskDayTerm]
    }

    private let tokens: [AskTimeText.Token]
    private let lexicon: AskTimeLexicon
    private let items: [Item]

    init(_ tokens: [AskTimeText.Token], lexicon: AskTimeLexicon) {
        self.tokens = tokens
        self.lexicon = lexicon
        var items: [Item] = []
        var index = 0
        while index < tokens.count {
            let matches = lexicon.days.matches(at: index, in: tokens)
            guard let count = matches.first?.count else {
                index += 1
                continue
            }
            items.append(Item(range: index..<index + count, terms: matches.prefix { $0.count == count }.map(\.value)))
            index += count
        }
        self.items = items
    }

    /// The days named, in the text's order, and whether they can't be told.
    func days() -> (days: [AskNamedDay], isUnsure: Bool) {
        var dates = AskDateReader(tokens, lexicon: lexicon).dates()
        var named: [(start: Int, days: [AskNamedDay])] = []
        var isUnsure = false
        for index in items.indices where !dates.contains(where: { $0.range.overlaps(items[index].range) }) {
            // "Pazarlama", marketing, starts with Turkish's Sunday.
            if case .word(.nothing, _) = items[index].terms.first { continue }
            guard let said = items[index].terms.first(where: \.isDay) else { continue }
            let around = wordAround(index)
            var day: AskNamedDay
            switch said {
            case .daysFromToday(let count): day = .daysFromToday(count)
            case .weekday(let weekday, let which):
                if lexicon.language.weekdaysHoldWeek, lexicon.isAfterNumber(items[index].range.lowerBound, in: tokens) { continue }
                // "Saturday, January 3" is one day.
                if which == nil, let date = Self.nearest(to: items[index].range, in: dates, where: isBeside) {
                    for one in dates[date].dates.indices { dates[date].dates[one].weekday = weekday }
                    continue
                }
                day = .weekday(Self.weekdays[weekday - 1], which ?? around?.which ?? .coming)
            case .weakWeekday(let weekday, let isShort):
                if let date = Self.nearest(to: items[index].range, in: dates, where: isBeside) {
                    for one in dates[date].dates.indices { dates[date].dates[one].weekday = weekday }
                    continue
                }
                let hasLead = index > 0 && items[index - 1].terms.contains(.weekdayLead) && isNext(index) || isBesideWeekday(index)
                let isAlone = items[index].range == tokens.indices
                guard hasLead || isAlone || around?.which != nil else { continue }
                // "Na segunda vez" is the second time, and "segunda" by itself
                // Monday or the second.
                if around == nil, isAlone && !isShort || lexicon.isUnknownWord(at: items[index].range.upperBound, in: tokens) { isUnsure = true }
                day = .weekday(Self.weekdays[weekday - 1], around?.which ?? .coming)
            case .weekend(let which): day = .weekend(which ?? around?.which ?? .coming)
            case .weekdayLead, .word: continue
            }
            // "Not on Saturday" is some other day.
            isUnsure = isUnsure || isBesideNot(items[index].range)
            if case .daysFromToday = said {} else if around == .unread || isOfMonth(items[index].range) {
                isUnsure = true
                continue
            }
            named.append((items[index].range.lowerBound, [day]))
        }
        for date in dates {
            isUnsure = isUnsure || date.isUnsure || isBesideNot(date.range)
            named.append((date.range.lowerBound, date.dates.map(AskNamedDay.date)))
        }
        return (named.sorted { $0.start < $1.start }.flatMap(\.days).uniqued(), isUnsure)
    }

    /// Whether the text is a day from its first word to its last, with no more than
    /// says which it is, a comma and the small words a day comes with, `small` among
    /// them: "on Saturday", "next Monday", "Saturday, January 3".
    func isDay(with small: Set<String>) -> Bool {
        let days = AskDateReader(tokens, lexicon: lexicon).dates().map(\.range)
            + items.filter { item in
                // Vietnamese's "trước" is last after a day, and before one it is before.
                guard item.range.lowerBound > 0 || item.terms.contains(where: \.isDay) || !lexicon.says([.until, .after], at: 0, in: tokens) else { return false }
                return item.terms.contains(where: \.isOfADay)
            }
            .map(\.range)
        return tokens.indices.allSatisfy { index in
            days.contains { $0.contains(index) } || tokens[index].kind == .mark(",") || tokens[index].word.map(small.contains) == true
        }
    }

    /// The parts of the day named, in the text's order.
    func parts() -> [AskPartOfDay] {
        var parts: [AskPartOfDay] = []
        var index = 0
        while index < tokens.count {
            guard let (count, term) = lexicon.parts.matches(at: index, in: tokens).first else {
                index += 1
                continue
            }
            index += count
            guard let part = term.part else { continue }
            // Vietnamese's "sáng" is a morning before a weekday too.
            if term.isOnlyBesideHour, !(lexicon.language.hoursNeedClock || term.makesHour) || !isWeekday(at: index) { continue }
            parts.append(part)
        }
        return parts
    }

    /// The word that says which weekday or weekend item `index` is.
    private func wordAround(_ index: Int) -> AskDayWord? {
        func word(_ steps: some Sequence<Int>, isBefore: Bool) -> AskDayWord? {
            for step in steps {
                guard items[isBefore ? step + 1 : step].range.lowerBound == items[isBefore ? step : step - 1].range.upperBound else { return nil }
                var isLink = false
                for case .word(let word, let side) in items[step].terms {
                    if word == .link { isLink = true }
                    if word.isWhich, isBefore || side == .either || side == .beforeOrWeek && word.isWeekOrUnread { return word }
                }
                guard isLink else { return nil }
            }
            return nil
        }
        return word(items.indices.prefix(upTo: index).reversed(), isBefore: true)
            ?? word(items.indices.suffix(from: index + 1), isBefore: false)
    }

    /// Whether a "not" is right before the day at `range`, or before the "on" it
    /// has; after it in the languages that say it there.
    private func isBesideNot(_ range: Range<Int>) -> Bool {
        if lexicon.language.notFollows, lexicon.says([.not], at: range.upperBound, in: tokens) { return true }
        let start = range.lowerBound
        let starts = start > 0 && lexicon.isLink(start - 1, in: tokens) ? [start, start - 1] : [start]
        return starts.contains { start in
            (1...4).contains { lexicon.says([.not], at: start - $0, in: tokens, count: $0) }
        }
    }

    /// The date a weekday belongs to: the nearest one it stands at that has none
    /// yet, and of two as near the one after it.
    private static func nearest(
        to weekday: Range<Int>, in dates: [AskDateReader.Found], where isBeside: (Range<Int>, Range<Int>) -> Bool
    ) -> Int? {
        dates.indices
            .filter { dates[$0].dates.first?.weekday == nil && !dates[$0].dates.isEmpty && isBeside(dates[$0].range, weekday) }
            .min { one, other in
                func distance(_ date: Range<Int>) -> Int {
                    date.lowerBound >= weekday.upperBound ? 2 * (date.lowerBound - weekday.upperBound) : 2 * (weekday.lowerBound - date.upperBound) + 1
                }
                return distance(dates[one].range) < distance(dates[other].range)
            }
    }

    /// Whether a weekday stands at a date: "Saturday, January 3", 1月3日(土曜日).
    private func isBeside(_ date: Range<Int>, _ weekday: Range<Int>) -> Bool {
        let between = min(date.upperBound, weekday.upperBound)..<max(date.lowerBound, weekday.lowerBound)
        return between.count <= 2 && between.allSatisfy { index in
            if case .mark(let mark) = tokens[index].kind { return !AskTimeText.dashes.contains(mark) }
            return tokens[index].word.map { $0.count <= 3 || AskDateReader.dayWords.contains($0) } == true
                && !lexicon.says([.to, .and, .or], at: index, in: tokens)
        }
    }

    /// Whether item `index` comes right after the one before it.
    private func isNext(_ index: Int) -> Bool {
        items[index - 1].range.upperBound == items[index].range.lowerBound
    }

    /// Whether another weekday is joined to item `index`: "segunda a sexta".
    private func isBesideWeekday(_ index: Int) -> Bool {
        let (range, weekday) = (items[index].range, items[index].terms.lazy.compactMap(\.weekday).first)
        return items.contains { item in
            guard let other = item.terms.lazy.compactMap(\.weekday).first, other != weekday else { return false }
            let start = min(item.range.upperBound, range.upperBound)
            let gap = max(item.range.lowerBound, range.lowerBound) - start
            if gap == 1, case .mark = tokens[start].kind { return true }
            return gap == 0 || (1...4).contains(gap) && lexicon.says([.to, .and, .or, .until], at: start, in: tokens, count: gap)
        }
    }

    private func isWeekday(at index: Int) -> Bool {
        items.contains { $0.range.lowerBound == index && $0.terms.contains { if case .weekday = $0 { true } else { false } } }
    }

    /// Whether the weekday at `range` is counted in a month: "the first Saturday
    /// of the month".
    private func isOfMonth(_ range: Range<Int>) -> Bool {
        let around = max(0, range.lowerBound - 4)..<min(tokens.count, range.upperBound + 3)
        return around.contains { index in
            lexicon.says([.months], at: index, in: tokens) && !lexicon.isAfterNumber(index, in: tokens)
        }
    }
}

private nonisolated extension AskDayTerm {
    /// The weekday it names, by `Calendar`'s number.
    var weekday: Int? {
        switch self {
        case .weekday(let weekday, _), .weakWeekday(let weekday, _): weekday
        default: nil
        }
    }

    /// Whether it names a day or goes with one. "Every" and "the one after next" ask
    /// for something else.
    var isOfADay: Bool {
        switch self {
        case .weekdayLead, .word(.unread, _), .word(.nothing, _): false
        default: true
        }
    }

    /// Whether it names a day itself.
    var isDay: Bool {
        switch self {
        case .daysFromToday, .weekday, .weakWeekday, .weekend: true
        case .weekdayLead, .word: false
        }
    }
}

private nonisolated extension AskDayWord {
    var which: AskNamedDay.Which? {
        switch self {
        case .this: .coming
        case .next: .next
        case .last: .last
        case .thisWeek: .ofThisWeek
        case .nextWeek: .ofNextWeek
        case .lastWeek: .ofLastWeek
        case .weekend, .link, .unread, .nothing: nil
        }
    }

    /// Whether it says which day, or that this can't tell which.
    var isWhich: Bool { which != nil || self == .unread }

    var isWeekOrUnread: Bool {
        switch self {
        case .thisWeek, .nextWeek, .lastWeek, .unread: true
        default: false
        }
    }
}
