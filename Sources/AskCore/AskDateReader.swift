import Foundation

/// Reads the dates a text names with their month: "January 3", "3. Januar
/// 2027", "1/23". `AskTimeWords` says what for.
nonisolated struct AskDateReader {
    struct Found {
        /// The tokens it takes.
        var range: Range<Int>
        /// Every date it can be, with a year where one is said; none for a
        /// month beside a number that can't be read, as in "January 2027".
        var dates: [DateComponents]
        var isUnsure = false
        /// Whether its month is said by name.
        var isNamed = false
    }

    private let tokens: [AskTimeText.Token]
    private let lexicon: AskTimeLexicon

    init(_ tokens: [AskTimeText.Token], lexicon: AskTimeLexicon) {
        self.tokens = tokens
        self.lexicon = lexicon
    }

    func dates() -> [Found] {
        var found: [Found] = []
        var index = 0
        while index < tokens.count {
            if let date = named(at: index, from: found.last?.range.upperBound ?? 0) ?? numeric(at: index) {
                found.append(date)
                index = max(date.range.upperBound, index + 1)
            } else {
                index += 1
            }
        }
        return found
    }

    // MARK: A month's name

    /// The date of the month at `index`, whose day is no token before `start`:
    /// the 3 of "Jan 3-Feb 5" is January's.
    private func named(at index: Int, from start: Int) -> Found? {
        let matches = lexicon.months.matches(at: index, in: tokens)
        guard let count = matches.first?.count, let month = matches.first?.value.month else { return nil }
        // Where the day comes first, one after the month is it with a year after
        // that: "mayo 12, 2027".
        let next = dayAfter(index + count)
        let isLeading = matches.contains { $0.count == count && $0.value.leadsDay } || next.flatMap { yearAfter($0.range.upperBound) } != nil
        let after = isLeading ? next : nil
        // The 9 of "at 9 January 3" is an hour.
        let before = dayBefore(index).flatMap { day in
            day.range.lowerBound < start || after != nil && says([.at], endingAt: day.range.lowerBound) ? nil : day
        }
        // French's "sept" is seven too.
        let isMonth = matches.contains { !$0.value.isShort }
        guard let day = after ?? before ?? (isMonth ? next : nil) else {
            guard isBesideNumber(index, count: count), isMonth else { return nil }
            return Found(range: index..<index + count, dates: [], isUnsure: true, isNamed: true)
        }

        var range = min(index, day.range.lowerBound)..<max(index + count, day.range.upperBound)
        var year: Int?
        if let after = yearAfter(range.upperBound) {
            (year, range) = (after.year, range.lowerBound..<after.end)
        } else if range.lowerBound > 1, Self.yearCounters.contains(tokens[range.lowerBound - 1].word ?? ""),
                  let before = self.year(at: range.lowerBound - 2) {
            (year, range) = (before, range.lowerBound - 2..<range.upperBound)
        }
        // "I may 3 times" has no month in it.
        let isOtherWord = Self.monthsThatAreWords.contains(tokens[index].word ?? "") && isUnknownWord(at: range.upperBound)
        var dates = [DateComponents(year: year, month: month, day: day.value)]
        if after != nil, let before { dates.append(DateComponents(year: year, month: month, day: before.value)) }
        let isUnsure = after == nil && before == nil || dates.count > 1 || day.isOneOfSeveral || isOtherWord || !lexicon.isLikely(year)
        return Found(range: range, dates: dates, isUnsure: isUnsure, isNamed: true)
    }

    private struct Day {
        var value: Int
        var range: Range<Int>
        /// Whether another day is joined to it: "January 3 to 5".
        var isOneOfSeveral = false
    }

    /// The day of "January 3", "January 3rd" and 1月3日, after the month.
    private func dayAfter(_ index: Int) -> Day? {
        guard let value = day(at: index) else { return nil }
        var end = index + 1
        if end < tokens.count, Self.dayCounters.contains(tokens[end].word ?? "") {
            end += 1
        } else {
            if isEnding(end) { end += 1 }
            // The 9 of "January 9 pm" is an hour.
            guard !isAmount(at: end) else { return nil }
        }
        return Day(value: value, range: index..<end, isOneOfSeveral: isJoint(end) && day(at: end + 1) != nil)
    }

    /// The day of "3 January", "3rd of January" and "1er mars", before the month.
    private func dayBefore(_ index: Int) -> Day? {
        var end = index
        if end > 0, Self.dayLinks.contains(tokens[end - 1].word ?? "") { end -= 1 }
        if isEnding(end - 1) { end -= 1 }
        guard let value = day(at: end - 1) else { return nil }
        return Day(value: value, range: end - 1..<index, isOneOfSeveral: isJoint(end - 2) && day(at: end - 3) != nil)
    }

    private func day(at index: Int) -> Int? {
        guard tokens.indices.contains(index), case .number(let value, let digits) = tokens[index].kind, digits <= 2 else { return nil }
        return (1...31).contains(value) ? value : nil
    }

    private func year(at index: Int) -> Int? {
        guard tokens.indices.contains(index), case .number(let value, digits: 4) = tokens[index].kind else { return nil }
        return value
    }

    /// The year after a day and its month: "January 3, 2027", "3 de enero del
    /// 2027", "3 tháng 1 năm 2027".
    private func yearAfter(_ index: Int) -> (year: Int, end: Int)? {
        guard index < tokens.count else { return nil }
        let word = tokens[index].word ?? ""
        let isLinked = [.mark(","), .mark("،")].contains(tokens[index].kind) || Self.dayLinks.contains(word) || Self.yearLinks.contains(word)
        let start = isLinked ? index + 1 : index
        return year(at: start).map { ($0, start + 1) }
    }

    /// Whether what is written onto the number before `index` makes it an
    /// ordinal: "3rd", "1er", "3-го". "9am" is an hour.
    private func isEnding(_ index: Int) -> Bool {
        guard index > 0, index < tokens.count, tokens[index].gap != .space, case .word(let word, _) = tokens[index].kind else { return false }
        return word.count <= 3 && lexicon.isUnknownWord(at: index, in: tokens) && lexicon.months.matches(at: index, in: tokens).isEmpty
            && day(at: index - 1) != nil
    }

    private static let dayLinks: Set<String> = ["of", "de"]
    /// What stands between a date and its year alone: Spanish's and Italian's "of
    /// the", and "year" in Vietnamese, Indonesian, Czech, Thai and Arabic.
    private static let yearLinks: Set<String> = ["del", "năm", "tahun", "roku", "ปี", "عام", "سنة"]
    /// "Day" and "date" ahead of a date, in Vietnamese and Indonesian.
    static let dayWords: Set<String> = ["ngày", "tanggal"]
    private static let dayCounters: Set<String> = ["日", "号", "號", "일"]
    private static let yearCounters: Set<String> = ["年", "년"]
    private static let monthsThatAreWords: Set<String> = ["may", "march"]

    // MARK: Numbers

    /// A date in numbers. One whose month and day could change places is both.
    private func numeric(at index: Int) -> Found? {
        let isDayFirst = lexicon.numericDate.isDayFirst
        switch tokens[index].kind {
        case .date(year: nil, _, _, _, _): return Found(range: index..<index + 1, dates: [], isUnsure: true)
        case .date(let year?, let first, let second, let isYearFirst, let mark):
            // A period stands in no date that starts with its month.
            let orders = isYearFirst ? [false] : mark == "." ? [true] : [isDayFirst, !isDayFirst]
            let dates = Self.dates(first, second, orders, year: year)
            return Found(range: index..<index + 1, dates: dates, isUnsure: dates.count != 1 || !lexicon.isLikely(year))
        // "24/7" is all the time, and "1/2 hour" half of one.
        case .pair(let first, _, "/", let second, _) where (first, second) != (24, 7) && !isAmount(at: index + 1):
            let dates = Self.dates(first, second, [isDayFirst, !isDayFirst])
            return dates.isEmpty ? nil : Found(range: index..<index + 1, dates: dates, isUnsure: dates.count > 1)
        case .pair(let first, _, ".", let second, _) where lexicon.numericDate.mark == "." && !isAmount(at: index + 1):
            // "25.12." is a date, and "10.10" a time too.
            let isTime = first <= 24
            guard !isTime || !lexicon.language.writesTimesWithDot && !says([.at], endingAt: index) else { return nil }
            let dates = Self.dates(first, second, [isDayFirst])
            return dates.isEmpty ? nil : Found(range: index..<index + 1, dates: dates, isUnsure: isTime || isUnknownWord(at: index + 1))
        case .number(let first, let digits) where digits <= 2:
            return apart(first, at: index)
        default: return nil
        }
    }

    /// Two numbers that aren't one token: Czech's "28. 1." and Dutch's "28-1".
    private func apart(_ first: Int, at index: Int) -> Found? {
        let isSpaced = lexicon.numericDate.isSpaced
        // "9-12" is a stretch of hours.
        let isHyphen = lexicon.numericDate.mark == "-" && first > 24 && index + 1 < tokens.count && tokens[index + 1].kind == .mark("-")
        let next = isHyphen ? index + 2 : index + 1
        guard isSpaced || isHyphen, let second = day(at: next), !isAmount(at: next + 1) else { return nil }
        let dates = Self.dates(first, second, [lexicon.numericDate.isDayFirst])
        return dates.isEmpty ? nil : Found(range: index..<next + 1, dates: dates, isUnsure: max(first, second) <= 24)
    }

    /// The dates two numbers are, for each order with the day `first` or not.
    private static func dates(_ first: Int, _ second: Int, _ orders: [Bool], year: Int? = nil) -> [DateComponents] {
        var dates: [DateComponents] = []
        for isDayFirst in orders {
            let (day, month) = isDayFirst ? (first, second) : (second, first)
            let date = DateComponents(year: year, month: month, day: day)
            if (1...31).contains(day), (1...12).contains(month), !dates.contains(date) { dates.append(date) }
        }
        return dates
    }

    // MARK: What is around

    /// Whether the number before `index` is counted or is an hour: a unit,
    /// "o'clock" or "pm" follows it.
    private func isAmount(at index: Int) -> Bool {
        lexicon.says([.minutes, .hours, .days, .weeks, .months, .clock, .clock24, .eveningClock, .am, .pm], at: index, in: tokens)
    }

    /// Whether `words` has one that ends right before `index`.
    private func says(_ words: Set<AskHourWord>, endingAt index: Int) -> Bool {
        (1...3).contains { lexicon.says(words, at: index - $0, in: tokens, count: $0) }
    }

    /// Whether a word or a dash that joins two days is at `index`.
    private func isJoint(_ index: Int) -> Bool {
        guard tokens.indices.contains(index) else { return false }
        if case .mark(let mark) = tokens[index].kind { return AskTimeText.dashes.contains(mark) }
        return lexicon.says([.to, .and, .or], at: index, in: tokens, count: 1)
    }

    /// Whether a month at `index` has a number beside it, "one" and "the 3rd
    /// in" too.
    private func isBesideNumber(_ index: Int, count: Int) -> Bool {
        if lexicon.isAfterNumber(index, in: tokens) || index > 0 && lexicon.isLink(index - 1, in: tokens) && lexicon.isAfterNumber(index - 1, in: tokens) {
            return true
        }
        guard tokens.indices.contains(index + count), case .number = tokens[index + count].kind else { return false }
        return true
    }

    private func isUnknownWord(at index: Int) -> Bool { lexicon.isUnknownWord(at: index, in: tokens) }
}
