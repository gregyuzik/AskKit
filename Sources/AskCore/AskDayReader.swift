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
        var days: [AskNamedDay] = []
        var isUnsure = hasDate
        for index in items.indices {
            // "Pazarlama", marketing, starts with Turkish's Sunday.
            if case .word(.nothing, _) = items[index].terms.first { continue }
            guard let said = items[index].terms.first(where: \.isDay) else { continue }
            let around = wordAround(index)
            var day: AskNamedDay
            switch said {
            case .daysFromToday(let count): day = .daysFromToday(count)
            case .weekday(let weekday, let which):
                if lexicon.language.weekdaysHoldWeek, isAfterNumber(items[index].range.lowerBound) { continue }
                day = .weekday(Self.weekdays[weekday - 1], which ?? around?.which ?? .coming)
            case .weakWeekday(let weekday):
                let hasLead = index > 0 && items[index - 1].terms.contains(.weekdayLead) && isNext(index) || isBesideWeekday(index)
                let isAlone = items[index].range == tokens.indices
                guard hasLead || isAlone || around?.which != nil else { continue }
                // "Na segunda vez" is the second time, and "segunda" by itself
                // Monday or the second.
                if around == nil, isAlone || isUnknownWord(at: items[index].range.upperBound) { isUnsure = true }
                day = .weekday(Self.weekdays[weekday - 1], around?.which ?? .coming)
            case .weekend(let which): day = .weekend(which ?? around?.which ?? .coming)
            case .weekdayLead, .word: continue
            }
            // "Not on Saturday" is some other day.
            isUnsure = isUnsure || isAfterNot(index)
            if case .daysFromToday = said {} else if around == .unread || isOfMonth(items[index].range) {
                isUnsure = true
                continue
            }
            if !days.contains(day) { days.append(day) }
        }
        return (days, isUnsure)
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

    /// Whether a "not" is right before item `index`, or before the "on" it has.
    private func isAfterNot(_ index: Int) -> Bool {
        var start = items[index].range.lowerBound
        if index > 0, isNext(index), isLink(items[index - 1].range.lowerBound) { start = items[index - 1].range.lowerBound }
        return (1...3).contains { back in
            start >= back && lexicon.hours.matches(at: start - back, in: tokens).contains { $0.count == back && $0.value.kind == .word(.not) }
        }
    }

    /// Whether item `index` comes right after the one before it.
    private func isNext(_ index: Int) -> Bool {
        items[index - 1].range.upperBound == items[index].range.lowerBound
    }

    /// Whether another weekday is a word or a mark away from item `index`:
    /// "segunda a sexta".
    private func isBesideWeekday(_ index: Int) -> Bool {
        let range = items[index].range
        return items.contains { item in
            let start = min(item.range.upperBound, range.upperBound)
            let gap = max(item.range.lowerBound, range.lowerBound) - start
            let isJoined = (0...1).contains(gap) || (2...4).contains(gap) && lexicon.hours.matches(at: start, in: tokens).contains { $0.count == gap }
            return isJoined && item.terms.contains {
                switch $0 {
                case .weekday, .weakWeekday: true
                default: false
                }
            }
        }
    }

    private func isWeekday(at index: Int) -> Bool {
        items.contains { $0.range.lowerBound == index && $0.terms.contains { if case .weekday = $0 { true } else { false } } }
    }

    private func isUnknownWord(at index: Int) -> Bool {
        guard index < tokens.count, case .word = tokens[index].kind else { return false }
        return lexicon.days.matches(at: index, in: tokens).isEmpty && lexicon.hours.matches(at: index, in: tokens).isEmpty
            && lexicon.parts.matches(at: index, in: tokens).isEmpty
    }

    // MARK: What isn't read

    /// Whether the text has a date with its month, which isn't read, and which
    /// a weekday beside it doesn't settle: "Saturday, January 3".
    private var hasDate: Bool {
        tokens.indices.contains { index in
            if case .date = tokens[index].kind { return true }
            guard let count = lexicon.months.matches(at: index, in: tokens).first?.count else { return false }
            return isAfterNumber(index) || index > 0 && isLink(index - 1) && isAfterNumber(index - 1) || isNumber(at: index + count)
        }
    }

    /// Whether the weekday at `range` is counted in a month: "the first Saturday
    /// of the month".
    private func isOfMonth(_ range: Range<Int>) -> Bool {
        let around = max(0, range.lowerBound - 4)..<min(tokens.count, range.upperBound + 3)
        return around.contains { index in
            lexicon.hours.matches(at: index, in: tokens).contains { $0.value.kind == .word(.months) } && !isAfterNumber(index)
        }
    }

    private func isLink(_ index: Int) -> Bool {
        lexicon.days.matches(at: index, in: tokens).contains { if case .word(.link, _) = $0.value { true } else { false } }
    }

    private func isNumber(at index: Int) -> Bool {
        guard index < tokens.count, case .number = tokens[index].kind else { return false }
        return true
    }

    /// Whether a number, in digits or in words, ends right before `index`.
    private func isAfterNumber(_ index: Int) -> Bool {
        guard index > 0 else { return false }
        return isNumber(at: index - 1) || (1...3).contains { back in
            index >= back && lexicon.hours.matches(at: index - back, in: tokens).contains { match in
                guard match.count == back, case .number = match.value.kind else { return false }
                return true
            }
        }
    }
}

private nonisolated extension AskDayTerm {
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
