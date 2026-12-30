import AskActions
import Foundation
import Testing
@testable import AskCore

/// Reads back what Apple's formatters write, in every language: a day, a part
/// of the day, a time, a stretch or a length they have words for is one
/// `AskTimeWords` knows, whatever a system update changes it to.
struct AskTimeWordsAppleTests {
    nonisolated static let locales = Set(TimePhrase.all.map(\.locale)).sorted()

    private static func words(_ locale: String) throws -> AskTimeWords {
        try #require(AskTimeWordsTests.readers[locale])
    }

    /// `hour` o'clock on a day in winter.
    private static func date(_ calendar: Calendar, hour: Int, minute: Int = 0) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 13, hour: hour, minute: minute)))
    }

    @Test("Every weekday's name is its day", arguments: locales)
    func weekdays(locale: String) throws {
        let words = try Self.words(locale)
        for names in [words.calendar.weekdaySymbols, words.calendar.standaloneWeekdaySymbols] {
            for (weekday, name) in zip(AskDayReader.weekdays, names) {
                #expect(words.day(in: name) == .said(.weekday(weekday, .coming)), "\(name)")
            }
        }
    }

    /// The 28th can't be a month or an hour, so its order in numbers is no question.
    @Test("A date with its month, in words and in numbers", arguments: locales)
    func dates(locale: String) throws {
        let words = try Self.words(locale)
        let date = try #require(words.calendar.date(from: DateComponents(year: 2027, month: 1, day: 28, hour: 12)))
        var style = Date.FormatStyle(calendar: words.calendar, timeZone: words.calendar.timeZone)
        style.locale = try #require(words.calendar.locale)
        let day = DateComponents(month: 1, day: 28)
        let named = DateComponents(month: 1, day: 28, weekday: 5)
        let whole = DateComponents(year: 2027, month: 1, day: 28)
        for (style, expected) in [
            (style.month(.wide).day(), day), (style.month(.abbreviated).day(), day), (style.month(.defaultDigits).day(), day),
            (style.month(.wide).day().year(), whole), (style.month(.abbreviated).day().year(), whole),
            (style.month(.defaultDigits).day().year(), whole), (style.weekday(.wide).month(.wide).day(), named)
        ] {
            let text = date.formatted(style)
            #expect(words.day(in: text) == .said(.date(expected)), "\(text)")
        }
        // A short weekday that is another word too says nothing here, or the same.
        let short = date.formatted(style.weekday(.abbreviated).month(.abbreviated).day())
        #expect([[.date(day)], [.date(named)]].contains(words.day(in: short).readings), "\(short)")
    }

    @Test("Every month's name, with its day", arguments: locales)
    func months(locale: String) throws {
        let words = try Self.words(locale)
        var style = Date.FormatStyle(calendar: words.calendar, timeZone: words.calendar.timeZone)
        style.locale = try #require(words.calendar.locale)
        for month in 1...12 {
            let date = try #require(words.calendar.date(from: DateComponents(year: 2027, month: month, day: 3, hour: 12)))
            let text = date.formatted(style.month(.wide).day())
            #expect(words.day(in: text) == .said(.date(DateComponents(month: month, day: 3))), "\(text)")
            #expect(words.hours(in: text) == .notSaid, "\(text)")
        }
    }

    @Test("Yesterday, today and tomorrow, as the relative formatter says them", arguments: locales)
    func relativeDays(locale: String) throws {
        let words = try Self.words(locale)
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = words.calendar.locale
        formatter.dateTimeStyle = .named
        for count in -2...2 {
            let text = formatter.localizedString(from: DateComponents(day: count))
            // The languages without a word for the second day count it: "in 2 days".
            if text.contains(where: \.isNumber) { continue }
            #expect(words.day(in: text) == .said(.daysFromToday(count)), "\(text)")
        }
    }

    @Test("Each hour with its part of the day", arguments: locales)
    func hoursWithTheirPart(locale: String) throws {
        let words = try Self.words(locale)
        let formatter = DateFormatter()
        formatter.locale = words.calendar.locale
        formatter.calendar = words.calendar
        formatter.timeZone = words.calendar.timeZone
        // The part of the day in full: "9 in the evening".
        formatter.setLocalizedDateFormatFromTemplate("BBBBh")
        for hour in 0...23 {
            let text = formatter.string(from: try Self.date(words.calendar, hour: hour))
            let expected = try #require(AskClockTime(hour: hour))
            // Russian's and Ukrainian's "2 дня" is also two days.
            #expect(words.hours(in: text).readings == [.at(expected)], "\(hour): \(text)")
        }
    }

    @Test("A time, in the region's own form", arguments: locales, [(9, 5), (12, 0), (21, 30), (0, 15)])
    func times(locale: String, time: (hour: Int, minute: Int)) throws {
        let words = try Self.words(locale)
        let style = Date.FormatStyle(calendar: words.calendar, timeZone: words.calendar.timeZone).locale(try #require(words.calendar.locale))
        let text = try Self.date(words.calendar, hour: time.hour, minute: time.minute).formatted(style.hour().minute())
        let expected = try #require(AskClockTime(hour: time.hour, minute: time.minute))
        let readings = words.hours(in: text).readings
        // A region that writes "9:05" for the morning leaves the evening open.
        #expect(readings.contains(.at(expected)) && readings.count <= (1...12).count { $0 == time.hour } + 1, "\(text)")
    }

    @Test("A stretch of hours, in the region's own form", arguments: locales)
    func stretches(locale: String) throws {
        let words = try Self.words(locale)
        let style = Date.IntervalFormatStyle(
            date: .omitted, time: .shortened, locale: try #require(words.calendar.locale), calendar: words.calendar,
            timeZone: words.calendar.timeZone
        )
        for (from, until) in [(13, 17), (21, 23), (8, 22)] {
            let range = try Self.date(words.calendar, hour: from)..<Self.date(words.calendar, hour: until)
            let expected = AskNamedHours.span(
                from: try #require(AskClockTime(hour: from)), until: try #require(AskClockTime(hour: until))
            )
            #expect(words.hours(in: style.format(range)) == .said(expected), "\(style.format(range))")
        }
    }

    /// `length` counted from `now`, with every day 24 hours long.
    private static func duration(of length: DateComponents, _ calendar: Calendar, from now: Date) throws -> Duration {
        var gmt = calendar
        gmt.timeZone = .gmt
        return .seconds(try #require(gmt.date(byAdding: length, to: now)).timeIntervalSince(now))
    }

    @Test("Lengths, spelled out", arguments: locales)
    func lengths(locale: String) throws {
        let words = try Self.words(locale)
        let now = try Self.date(words.calendar, hour: 12)
        for unitsStyle in [DateComponentsFormatter.UnitsStyle.full, .spellOut] {
            let formatter = DateComponentsFormatter()
            formatter.calendar = words.calendar
            formatter.unitsStyle = unitsStyle
            for count in [1, 2, 3, 5, 11, 21] {
                let written: [(NSCalendar.Unit, DateComponents, DateComponents)] = [
                    (.minute, DateComponents(minute: count), DateComponents(minute: count)),
                    (.hour, DateComponents(hour: count), DateComponents(hour: count)),
                    (.day, DateComponents(day: count), DateComponents(day: count)),
                    // The formatter's weeks are a month's, and a calendar adds a year's.
                    (.weekOfMonth, DateComponents(weekOfMonth: count), DateComponents(weekOfYear: count)),
                    (.month, DateComponents(month: count), DateComponents(month: count)),
                    ([.hour, .minute], DateComponents(hour: count, minute: 30), DateComponents(hour: count, minute: 30))
                ]
                for (units, components, expected) in written {
                    formatter.allowedUnits = units
                    guard let text = formatter.string(from: components) else { continue }
                    #expect(words.length(in: text).readings == [expected], "\(text)")
                    // And as one length of time, which an action's need takes.
                    #expect(try words.duration(in: text, now: now).readings == [Self.duration(of: expected, words.calendar, from: now)], "\(text)")
                }
            }
        }
    }
}
