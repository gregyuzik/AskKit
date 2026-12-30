import Foundation
import Testing
@testable import AskCore

/// A named day as a date, from a time the test passes in. New York, whose
/// clocks go forward on March 14, 2027 and back on November 7.
struct AskTimeWordsDateTests {
    private static func words(_ locale: String = "en_US", firstWeekday: Int = 1) -> AskTimeWords {
        AskTimeWords(calendar: AskTimeWordsTests.calendar(locale, firstWeekday: firstWeekday))
    }

    /// `days`, each as the date it starts on, in the calendar's time zone.
    private static func starts(_ reading: AskReading<DateInterval>, _ calendar: Calendar) -> String {
        TimeWordsNotation.text(reading) { interval in
            interval.start.formatted(
                Date.VerbatimFormatStyle(
                    format: "\(month: .twoDigits)-\(day: .twoDigits)", timeZone: calendar.timeZone, calendar: calendar
                )
            )
        }
    }

    private static func now(_ text: String) throws -> Date {
        try #require(AskTimeWordsTests.date(text))
    }

    /// January 13, 2027 is a Wednesday.
    @Test("From a Wednesday", arguments: [
        ("today", "01-13"), ("tomorrow", "01-14"), ("yesterday", "01-12"), ("the day after tomorrow", "01-15"),
        ("Friday", "01-15"), ("Monday", "01-18"), ("last Friday", "01-08"), ("last Wednesday", "01-06"),
        ("next Friday", "? 01-15 | 01-22"), ("next Wednesday", "01-20"),
        ("Wednesday", "? 01-13 | 01-20"), ("this Wednesday", "? 01-13 | 01-20"),
        ("the weekend", "01-16"), ("next weekend", "? 01-16 | 01-23"), ("last weekend", "01-09"),
        ("tomorrow, Thursday", "01-14"), ("Thursday or Friday", "? 01-14 | 01-15"),
        ("the Friday after next", "?"), ("Friday, January 15", "01-15"), ("a walk", ""),
        // January 2 was a Saturday this year, and is a Sunday next.
        ("January 20", "? 01-20 | 01-20"), ("January 13", "01-13"), ("January 20, 2027", "01-20"), ("Saturday, January 2", "01-02"),
        ("Saturday, January 20, 2027", "?"), ("February 30", "?"), ("February 29", "? 02-29 | 02-29")
    ])
    func fromWednesday(text: String, expected: String) throws {
        let words = Self.words()
        #expect(Self.starts(words.date(in: text, now: try Self.now("2027-01-13T17:00:00Z")), words.calendar) == expected)
    }

    /// "Saturday" asked on a Saturday is that day or a week on, whichever day
    /// the week starts on.
    @Test("From a Saturday", arguments: [1, 2, 7])
    func fromSaturday(firstWeekday: Int) throws {
        let words = Self.words(firstWeekday: firstWeekday)
        let now = try Self.now("2027-01-16T17:00:00Z")
        for (text, expected) in [
            ("Saturday", "? 01-16 | 01-23"), ("next Saturday", "01-23"), ("last Saturday", "01-09"), ("Sunday", "01-17"),
            ("the weekend", "01-16"), ("next weekend", "01-23"), ("last weekend", "01-09")
        ] {
            #expect(Self.starts(words.date(in: text, now: now), words.calendar) == expected, "\(text)")
        }
    }

    /// The week next week's Saturday is in, from Sunday the 10th, Monday the
    /// 11th or Saturday the 9th.
    @Test("The first weekday decides which days a week has", arguments: [
        (1, "Saturday next week", "01-23"), (1, "Sunday next week", "01-17"), (1, "Sunday this week", "01-10"),
        (2, "Saturday next week", "01-23"), (2, "Sunday next week", "01-24"), (2, "Sunday this week", "01-17"),
        (7, "Saturday next week", "01-16"), (7, "Sunday next week", "01-17"), (7, "Sunday this week", "01-10"),
        (1, "Saturday last week", "01-09"), (2, "Saturday last week", "01-09"), (7, "Saturday last week", "01-02"),
        (2, "the weekend of next week", "01-23"), (7, "the weekend of next week", "01-16")
    ])
    func weekStarts(firstWeekday: Int, text: String, expected: String) throws {
        let words = Self.words(firstWeekday: firstWeekday)
        #expect(Self.starts(words.date(in: text, now: try Self.now("2027-01-13T17:00:00Z")), words.calendar) == expected)
    }

    @Test("A region's own weekend: Friday and Saturday in Egypt")
    func weekend() throws {
        let words = Self.words("ar_EG", firstWeekday: 7)
        let weekend = words.date(of: .weekend(.coming), now: try Self.now("2027-01-13T17:00:00Z"))
        #expect(Self.starts(weekend, words.calendar) == "01-15")
        #expect(weekend.readings.first?.duration == 172_800.0)
    }

    /// 11:30 p.m. the evening before and half past midnight on it are both a
    /// day away from a midnight that isn't 24 hours off.
    @Test("The day the clocks change", arguments: [
        ("2027-03-14T04:30:00Z", "tomorrow", "2027-03-14T05:00:00Z", 23.0),
        ("2027-03-14T05:30:00Z", "today", "2027-03-14T05:00:00Z", 23.0),
        ("2027-03-14T05:30:00Z", "tomorrow", "2027-03-15T04:00:00Z", 24.0),
        ("2027-11-07T03:30:00Z", "tomorrow", "2027-11-07T04:00:00Z", 25.0),
        ("2027-11-07T04:30:00Z", "tomorrow", "2027-11-08T05:00:00Z", 24.0),
        ("2027-11-01T16:00:00Z", "Sunday", "2027-11-07T04:00:00Z", 25.0)
    ])
    func clockChange(now: String, text: String, start: String, hours: Double) throws {
        let expected = DateInterval(start: try Self.now(start), duration: hours * 3600)
        #expect(Self.words().date(in: text, now: try Self.now(now)) == .said(expected))
    }

    @Test("The calendar's time zone decides what day it is")
    func timeZone() throws {
        var calendar = AskTimeWordsTests.calendar("en_US")
        let now = try Self.now("2027-01-13T23:30:00Z")
        #expect(Self.starts(AskTimeWords(calendar: calendar).date(of: .today, now: now), calendar) == "01-13")
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        #expect(Self.starts(AskTimeWords(calendar: calendar).date(of: .today, now: now), calendar) == "01-14")
    }
}
