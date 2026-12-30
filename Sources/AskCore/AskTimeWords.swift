public import Foundation

/// Reads the day, the hours and the length a few words name: "next Saturday",
/// "10 pm to 7 am", "half an hour", in AskKit's languages.
///
/// It is for a tool's argument. An on-device model copies the reader's words
/// well and turns them into numbers badly, so a tool asks it for the words
/// ("the hours, as the request says them") and its code reads those here, by
/// rules a test can hold.
///
/// It says what the words name, never what the request wants: "not before 9"
/// has "before 9" in it, and a sentence that only mentions Saturday has
/// Saturday in it. What a request is for is the model's to decide
/// (docs/ARCHITECTURE.md's house rule 7), and the tool or argument it picks
/// carries that.
///
/// Nothing is guessed. ``AskReading/unclear(_:)`` holds every reading when the
/// words leave more than one, so the caller can ask: an hour with no am or pm
/// is two, and so is "next Saturday" said on a Tuesday. A date with its month
/// ("January 3") isn't read, and makes the day unclear.
///
/// The words are read in the calendar's language and in English, and the
/// calendar's time zone, first weekday and weekend turn a day into a date.
/// Nothing comes from the system, not even the time it is now. A calendar has
/// to have a locale: `Calendar.current` does, and one made from an identifier
/// alone reads English only.
///
/// Apple's own parsers leave this open. `NSDataDetector` reads dates against the
/// system's clock, time zone and language, with no way to pass others, and fills
/// in what wasn't said: "9 Uhr" is nine in the morning. `Date.ParseStrategy`
/// parses one exact format and no words, and `Duration`'s styles only format.
/// Apple's data is used where it has the words: the calendar's names for
/// weekdays, months and halves of the day, and `NumberFormatter`'s spelled-out
/// numbers.
///
/// Building one makes its lists of words, so keep it for as long as the calendar
/// stays the same.
public nonisolated struct AskTimeWords: Sendable {
    /// The calendar the words are read for.
    public let calendar: Calendar
    private let lexicon: AskTimeLexicon

    public init(calendar: Calendar) {
        self.calendar = calendar
        lexicon = AskTimeLexicon(calendar: calendar)
    }

    /// The day `text` names: "tomorrow", "Saturday", "next weekend".
    ///
    /// Two days are unclear, since which one a request is about isn't in the
    /// words.
    public func day(in text: String) -> AskReading<AskNamedDay> {
        let named = AskDayReader(lexicon.tokens(text), lexicon: lexicon).days()
        return .of(named.days, isUnsure: named.isUnsure)
    }

    /// The part of the day `text` names: "in the morning", "tonight", "noon".
    public func partOfDay(in text: String) -> AskReading<AskPartOfDay> {
        let text = lexicon.tokens(text)
        let parts = AskDayReader(text, lexicon: lexicon).parts()
            + AskHourReader(text, lexicon: lexicon).expressions().flatMap(\.parts)
        return .of(parts.uniqued())
    }

    /// The hours `text` names: "at 9 pm", "10 pm to 7 am", "until noon".
    ///
    /// An hour from 1 to 12 with nothing to say which half of the day it is in
    /// is unclear, with both readings, whatever clock the calendar's region
    /// uses: "um 9 Uhr" is said of the evening too.
    public func hours(in text: String) -> AskReading<AskNamedHours> {
        let expressions = AskHourReader(lexicon.tokens(text), lexicon: lexicon).expressions()
        return .of(expressions.flatMap(\.readings).uniqued(), isUnsure: expressions.contains(where: \.isUnsure))
    }

    /// The length `text` names: "two hours", "for 3 days", "half an hour".
    ///
    /// Its components are the ones said, so 90 minutes stay minutes, and an
    /// hour and a half is an hour and 30 minutes. Add one to a date with the
    /// calendar, which knows how long a day or a month is.
    public func length(in text: String) -> AskReading<DateComponents> {
        let named = AskHourReader(lexicon.tokens(text), lexicon: lexicon).lengths()
        return .of(named.lengths.map(\.components).uniqued(), isUnsure: named.isUnsure)
    }

    /// The date a day said at `now` is, from its midnight to the next, or a
    /// weekend's from its first day's.
    ///
    /// Said on a Saturday, "Saturday" is that day or a week later. "Next
    /// Saturday" said on any other day is the coming one or the one after it.
    /// Both are unclear.
    public func date(of day: AskNamedDay, now: Date) -> AskReading<DateInterval> {
        .of(dates(of: day, now: now))
    }

    /// The date `text` names, said at `now`.
    ///
    /// Two ways to say one day are one date: "tomorrow, Saturday" on a Friday.
    public func date(in text: String, now: Date) -> AskReading<DateInterval> {
        let named = AskDayReader(lexicon.tokens(text), lexicon: lexicon).days()
        return .of(named.days.flatMap { dates(of: $0, now: now) }.uniqued(), isUnsure: named.isUnsure)
    }

    // MARK: Dates

    /// Every date `day` can be. The calendar does the arithmetic, since a day
    /// is 23 or 25 hours long when the clocks change.
    private func dates(of day: AskNamedDay, now: Date) -> [DateInterval] {
        switch day {
        case .daysFromToday(let count): [self.day(count, from: now)].compactMap(\.self)
        case .weekday(let weekday, let which): dates(which, now: now) { calendar.component(.weekday, from: $0) == weekday.number }
        case .weekend(let which): weekends(which, now: now)
        }
    }

    private func day(_ count: Int, from now: Date) -> DateInterval? {
        calendar.date(byAdding: .day, value: count, to: now).flatMap { calendar.dateInterval(of: .day, for: $0) }
    }

    private func dates(_ which: AskNamedDay.Which, now: Date, isDay: (Date) -> Bool) -> [DateInterval] {
        func first(_ counts: some Sequence<Int>) -> [DateInterval] {
            counts.lazy.compactMap { day($0, from: now) }.first { isDay($0.start) }.map { [$0] } ?? []
        }
        let isToday = isDay(now)
        switch which {
        case .coming: return first(0...6) + (isToday ? first(1...7) : [])
        case .next: return isToday ? first(1...7) : first(1...6) + first(8...13)
        case .last: return first((-7 ... -1).reversed())
        case .ofThisWeek, .ofNextWeek, .ofLastWeek:
            guard let week = week(which, now: now) else { return [] }
            return (0...6).compactMap { day($0, from: week.start) }.first { isDay($0.start) }.map { [$0] } ?? []
        }
    }

    /// The week a day is asked in, which starts on the calendar's first weekday.
    private func week(_ which: AskNamedDay.Which, now: Date) -> DateInterval? {
        let count = switch which {
        case .ofNextWeek: 1
        case .ofLastWeek: -1
        default: 0
        }
        return calendar.date(byAdding: .weekOfYear, value: count, to: now).flatMap { calendar.dateInterval(of: .weekOfYear, for: $0) }
    }

    /// The region's own weekend, which isn't Saturday and Sunday everywhere.
    private func weekends(_ which: AskNamedDay.Which, now: Date) -> [DateInterval] {
        let current = calendar.dateIntervalOfWeekend(containing: now)
        func next(after date: Date) -> DateInterval? { calendar.nextWeekend(startingAfter: date) }
        switch which {
        case .coming: return [current ?? next(after: now)].compactMap(\.self)
        case .next:
            guard let coming = next(after: now) else { return [] }
            return current == nil ? [coming, next(after: coming.end)].compactMap(\.self) : [coming]
        case .last:
            return [calendar.nextWeekend(startingAfter: current?.start ?? now, direction: .backward)].compactMap(\.self)
        case .ofThisWeek, .ofNextWeek, .ofLastWeek:
            guard let week = week(which, now: now) else { return [] }
            // A week that starts on Sunday ends with its weekend's first day.
            return (0...6).reversed().lazy.compactMap { day($0, from: week.start) }
                .compactMap { calendar.dateIntervalOfWeekend(containing: $0.start) }.first.map { [$0] } ?? []
        }
    }
}

private nonisolated extension Locale.Weekday {
    /// `Calendar`'s number for it: 1 is Sunday.
    var number: Int? {
        AskDayReader.weekdays.firstIndex(of: self).map { $0 + 1 }
    }
}

private nonisolated extension AskHourReader.Length {
    var components: DateComponents {
        var components = DateComponents()
        for amount in amounts {
            switch amount.unit {
            case .minutes: components.minute = amount.count
            case .hours: components.hour = amount.count
            case .days: components.day = amount.count
            case .weeks: components.weekOfYear = amount.count
            case .months: components.month = amount.count
            }
        }
        return components
    }
}

private nonisolated extension Array where Element: Hashable {
    /// Each element once, in the order they come.
    func uniqued() -> [Element] {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}
