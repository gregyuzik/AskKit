public import Foundation

/// Reads the day, the hours and the length a few words name: "next Saturday",
/// "10 pm to 7 am", "half an hour", in AskKit's languages.
///
/// It is for a tool's argument. An on-device model copies the reader's words
/// well and turns them into numbers badly, so a tool asks it for the words
/// ("the hours, as the request says them") and its code reads those here, by
/// rules a test can hold.
///
/// It says what the words name, never what the request wants: "no alerts
/// between 10 pm and 7 am" names those hours, and a sentence that only mentions
/// Saturday has Saturday in it. What a request is for is the model's to decide
/// (docs/ARCHITECTURE.md's house rule 7), and the tool or argument it picks
/// carries that.
///
/// "Not before 9" is after it. Where the "not" could as well be the verb's, as
/// in "don't call before 9" or German's "nicht vor 9 Uhr stören", the hours are
/// those before 9 or those after, and the reading is unclear with both.
///
/// Nothing is guessed. ``AskReading/unclear(_:)`` holds every reading when the
/// words leave more than one, so the caller can ask: an hour with no am or pm
/// is two, and so is "next Saturday" said on a Tuesday, or "1/3", in either
/// order. "January 3" is one day and two dates, the last and the next, and a
/// tool that looks only ahead or only back takes the one on its side.
///
/// Known limits: a weekday inside another name is that weekday ("Sunday
/// school"), and so is Czech's "středu", which is Wednesday and the middle, but
/// after "do", "ke" and "od". An abbreviation that is also a word, such as
/// "Sat", is a day by itself, after "on" or "next", and beside a date or
/// another weekday. A day of the month without its month ("the 3rd") isn't read.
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

    /// The day `text` names: "tomorrow", "Saturday", "January 3". It is named in
    /// "before Saturday" too, where "before" isn't read.
    ///
    /// Two days are unclear, since which one a request is about isn't in the
    /// words.
    public func day(in text: String) -> AskReading<AskNamedDay> {
        let named = named(in: text)
        return .of(named.days, isUnsure: named.isUnsure)
    }

    private func named(in text: String) -> (days: [AskNamedDay], isUnsure: Bool) { AskDayReader(lexicon.tokens(text), lexicon: lexicon).days() }

    /// Every number in `text`, in digits or in words, whatever it counts and
    /// without its sign. "1,500" is both one and a half and fifteen hundred,
    /// since the mark that groups in one language is another's decimal point.
    func numbers(in text: String) -> Set<Double> {
        let grouped = text.matches(of: /\d{1,3}(?:[.,'’\u{A0}\u{202F} ]\d{3})+/).compactMap { match in
            Double(match.output.compactMap(\.wholeNumberValue).map(String.init).joined())
        }
        return AskHourReader(lexicon.tokens(text), lexicon: lexicon).numbers().union(grouped)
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
    /// calendar, which knows how long a day or a month is. `duration(in:now:)`
    /// reads the same words as one length of time.
    public func length(in text: String) -> AskReading<DateComponents> {
        let named = AskHourReader(lexicon.tokens(text), lexicon: lexicon).lengths()
        return .of(named.lengths.map(\.components).uniqued(), isUnsure: named.isUnsure)
    }

    /// The length `text` names, said at `now`, as a length of time: what an
    /// action that needs one takes (`AskNeed.length(_:in:)`). 90 minutes and an
    /// hour and a half are the same one.
    ///
    ///     guard case .said(let length) = words.duration(in: "for four hours", now: .now) else { … }
    ///     return await context.offer(actions.mute.request(service, length), from: actions.all)
    ///
    /// A day is 24 hours and a week seven days, on a day the clocks change too,
    /// as `Duration.UnitsFormatStyle` counts them. So "a day" is the day a list
    /// of choices has. A month is as many of those days as the one that begins
    /// at `now`.
    public func duration(in text: String, now: Date) -> AskReading<Duration> {
        let named = AskHourReader(lexicon.tokens(text), lexicon: lexicon).lengths()
        let durations = named.lengths.compactMap { duration(of: $0.components, from: now) }.uniqued()
        return .of(durations, isUnsure: named.isUnsure || durations.isEmpty && !named.lengths.isEmpty)
    }

    /// Whether `text` is a length from its first word to its last: "an hour and a
    /// half", and not "for an hour and a half".
    func isLength(_ text: String) -> Bool { AskHourReader(lexicon.tokens(text), lexicon: lexicon).isLength }

    // MARK: Answers

    /// The length all of `text` is, said at `now` by someone asked for how long:
    /// "two hours", "for two hours". Nil with any other word beside it: "in two
    /// hours" is when, and "about two hours" leaves it open.
    ///
    /// Nobody asked how long says a day of the month, or an hour, so "3日" is three
    /// days here and Dutch's "voor 2 uur" two hours.
    func onlyLength(in text: String, now: Date) -> Duration? {
        let words = lexicon.answers
        return AskHourReader(lexicon.tokens(text), lexicon: lexicon).onlyLength(before: words.beforeLength, after: words.afterLength)
            .flatMap { duration(of: $0.components, from: now) }
    }

    /// Whether all of `text` is a day, with the small words one comes with: "on
    /// Saturday", and not "every Saturday" or "before Saturday".
    func isDay(_ text: String) -> Bool { AskDayReader(lexicon.tokens(text), lexicon: lexicon).isDay(with: lexicon.answers.besideDay) }

    /// Whether all of `text` is a time, or the hours between two.
    func isHours(_ text: String) -> Bool { AskHourReader(lexicon.tokens(text), lexicon: lexicon).isHours }

    /// The number all of `text` is, in digits or in words, or nil where it can be
    /// another or has anything beside it: "4 stars", "-4", "1,500".
    func onlyNumber(in text: String) -> Double? {
        let numbers = numbers(in: text)
        return numbers.count == 1 && AskHourReader(lexicon.tokens(text), lexicon: lexicon).isNumber ? numbers.first : nil
    }

    // MARK: Dates said at a time

    /// The date a day said at `now` is, from its midnight to the next, or a
    /// weekend's from its first day's.
    ///
    /// Said on a Saturday, "Saturday" is that day or a week later. "Next
    /// Saturday" said on any other day is the coming one or the one after it.
    /// Both are unclear, and so is a date without its year, which is the last one
    /// and the next, unless it is today or its weekday fits only one. A date no
    /// year has, such as February 30, is unclear with no reading.
    public func date(of day: AskNamedDay, now: Date) -> AskReading<DateInterval> {
        let dates = dates(of: day, now: now)
        return .of(dates, isUnsure: dates.isEmpty)
    }

    /// The date `text` names, said at `now`.
    ///
    /// Two ways to say one day are one date: "tomorrow, Saturday" on a Friday.
    public func date(in text: String, now: Date) -> AskReading<DateInterval> { date(in: text, of: text, now: now) }

    /// The same, where `words` were taken from `text`: a date there that says
    /// more of the day they name is the one they were taken from.
    ///
    /// Asked for the day in "I bought it on May 12 2024", a model can copy "May
    /// 12", which is the last one and the next. The days are compared, and not
    /// the words: "the 2019 pressing, bought May 12" has no date with a year, and
    /// of two dates the one on another day says nothing. A day `text` names as
    /// `words` do stays as it is, beside a longer one too.
    func date(in words: String, of text: String, now: Date) -> AskReading<DateInterval> {
        var named = self.named(in: words)
        if words != text {
            let all = self.named(in: text)
            let longer = named.days.map { day in all.days.contains(day) ? [] : all.days.filter { day.isPart(of: $0) && lexicon.isLikely($0.year) } }
            if !longer.isEmpty, !longer.contains(where: \.isEmpty) { named.isUnsure = named.isUnsure && all.isUnsure }
            named.days = zip(named.days, longer).flatMap { $1.isEmpty ? [$0] : $1 }
        }
        let dates = named.days.flatMap { dates(of: $0, now: now) }.uniqued()
        return .of(dates, isUnsure: named.isUnsure || dates.isEmpty && !named.days.isEmpty)
    }

    // MARK: Lengths

    /// Nil for more months than the calendar has.
    private func duration(of length: DateComponents, from now: Date) -> Duration? {
        var days = (length.day ?? 0) + 7 * (length.weekOfYear ?? 0)
        if let months = length.month {
            guard let end = calendar.date(byAdding: .month, value: months, to: now),
                  let long = calendar.dateComponents([.day], from: now, to: end).day else { return nil }
            days += long
        }
        return .seconds(60 * ((length.minute ?? 0) + 60 * ((length.hour ?? 0) + 24 * days)))
    }

    // MARK: Dates

    /// Every date `day` can be. The calendar does the arithmetic, since a day
    /// is 23 or 25 hours long when the clocks change.
    private func dates(of day: AskNamedDay, now: Date) -> [DateInterval] {
        switch day {
        case .daysFromToday(let count): [self.day(count, from: now)].compactMap(\.self)
        case .weekday(let weekday, let which): dates(which, now: now) { calendar.component(.weekday, from: $0) == weekday.number }
        case .weekend(let which): weekends(which, now: now)
        case .date(let date): days(matching: date, now: now)
        }
    }

    /// The day `date` is in its year. Without one it is today, or the last such
    /// day and the next, and a weekday said with it leaves those it fits.
    private func days(matching date: DateComponents, now: Date) -> [DateInterval] {
        var day = DateComponents(year: date.year, month: date.month, day: date.day)
        let today = calendar.startOfDay(for: now)
        let starts: [Date?]
        if date.year != nil {
            // The calendar takes "February 30" for a day in March.
            let start = calendar.date(from: day)
            starts = [start.flatMap { calendar.date($0, matchesComponents: day) ? $0 : nil }]
        } else if calendar.date(today, matchesComponents: day) {
            starts = [today]
        } else {
            starts = [Calendar.SearchDirection.backward, .forward].map {
                calendar.nextDate(after: today, matching: day, matchingPolicy: .strict, direction: $0)
            }
        }
        day.weekday = date.weekday
        return starts.compactMap(\.self)
            .filter { calendar.date($0, matchesComponents: day) }
            .compactMap { calendar.dateInterval(of: .day, for: $0) }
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

private nonisolated extension AskNamedDay {
    /// The year said with it.
    var year: Int? { if case .date(let date) = self { date.year } else { nil } }

    /// Whether `other` is this day with more said of it: "May 12" of "May 12
    /// 2024", and "Sunday" of "Sunday, May 12".
    func isPart(of other: AskNamedDay) -> Bool {
        guard case .date(let whole) = other else { return false }
        switch self {
        case .date(let date):
            return date.month == whole.month && date.day == whole.day
                && (date.year == nil || date.year == whole.year) && (date.weekday == nil || date.weekday == whole.weekday)
        case .weekday(let weekday, .coming): return whole.weekday != nil && weekday.number == whole.weekday
        default: return false
        }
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

nonisolated extension Array where Element: Hashable {
    /// Each element once, in the order they come.
    func uniqued() -> [Element] {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}
