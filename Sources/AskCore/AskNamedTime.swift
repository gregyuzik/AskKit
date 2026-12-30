public import Foundation

/// A day as a request names it: "tomorrow", "Saturday", "January 3". Which
/// date that is depends on the day it is said, and is
/// ``AskTimeWords/date(of:now:)``'s to work out.
///
/// Open: a later version may read more ways to name a day, so a `switch` over
/// it takes `@unknown default`.
@nonexhaustive
public nonisolated enum AskNamedDay: Hashable, Sendable {
    /// "Today" is 0, "tomorrow" 1 and "yesterday" -1.
    case daysFromToday(Int)
    /// "Saturday", "next Saturday", "Saturday of next week".
    case weekday(Locale.Weekday, Which)
    /// "The weekend", "next weekend".
    case weekend(Which)
    /// "January 3": its month and day, and its year (2027) and weekday (1 is
    /// Sunday) where they are said.
    case date(DateComponents)

    public static let yesterday = AskNamedDay.daysFromToday(-1)
    public static let today = AskNamedDay.daysFromToday(0)
    public static let tomorrow = AskNamedDay.daysFromToday(1)

    /// Which Saturday, or which weekend, the words around it ask for.
    ///
    /// Open, as `AskNamedDay` is.
    @nonexhaustive
    public enum Which: Hashable, Sendable {
        /// "Saturday", "this Saturday", "the coming Saturday".
        case coming
        /// "Next Saturday", which some say of the coming one and some of the
        /// one after it.
        case next
        /// "Last Saturday".
        case last
        /// "Saturday of this week", as Chinese's "本周六" says it: it can have passed.
        case ofThisWeek
        /// "Saturday of next week", as Japanese's "来週の土曜日" says it.
        case ofNextWeek
        /// "Saturday of last week".
        case ofLastWeek
    }
}

/// A part of the day as a request names it: "in the morning", "tonight".
///
/// Open: a later version may tell more parts apart, so a `switch` over it
/// takes `@unknown default`.
@nonexhaustive
public nonisolated enum AskPartOfDay: Hashable, Sendable {
    case morning
    case midday
    case afternoon
    case evening
    case night

    /// The hours of a clock's face that this part settles. Never twelve apart,
    /// so an hour with no am or pm is one of them or none.
    ///
    /// They hold every hour Apple's formatters say with a word of this part,
    /// in all of AskKit's languages: Arabic's midnight is "12 in the evening"
    /// and Indonesian's 10 a.m. "10 siang". An hour outside them, such as
    /// "10 in the afternoon", stays unclear.
    var hours: Set<Int> {
        switch self {
        case .morning: Set(0...11)
        case .midday: Set(10...17)
        case .afternoon: Set(12...21)
        case .evening: Set(15...23).union([0])
        case .night: Set(18...23).union(0...5)
        }
    }
}

/// A time on a 24-hour clock.
public nonisolated struct AskClockTime: Hashable, Sendable {
    /// 0 to 23.
    public let hour: Int
    /// 0 to 59.
    public let minute: Int

    /// Nil for a time no clock shows.
    public init?(hour: Int, minute: Int = 0) {
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        self.hour = hour
        self.minute = minute
    }

    /// The time `minutes` after midnight, round the clock.
    init(minutes: Int) {
        let minutes = ((minutes % 1440) + 1440) % 1440
        hour = minutes / 60
        minute = minutes % 60
    }

    var minutes: Int { hour * 60 + minute }
}

/// The hours a request names: a time, or a stretch of the day.
///
/// Open: a later version may read more ways to name hours, so a `switch` over
/// it takes `@unknown default`.
@nonexhaustive
public nonisolated enum AskNamedHours: Hashable, Sendable {
    /// "At 9 pm", "noon".
    case at(AskClockTime)
    /// "10 pm to 7 am". Past midnight when `until` isn't later than `from`.
    case span(from: AskClockTime, until: AskClockTime)
    /// "After 9 pm", "from 9 pm".
    case after(AskClockTime)
    /// "Until noon", "before 7 am".
    case until(AskClockTime)

    /// The rest of the day's hours: those after 9 where these are before it.
    /// Nil for a time, which has no other side.
    var turnedRound: AskNamedHours? {
        switch self {
        case .at: nil
        case .span(let from, let until): .span(from: until, until: from)
        case .after(let time): .until(time)
        case .until(let time): .after(time)
        }
    }

    /// Whether only one end is said.
    var isBound: Bool {
        switch self {
        case .after, .until: true
        case .at, .span: false
        }
    }
}
