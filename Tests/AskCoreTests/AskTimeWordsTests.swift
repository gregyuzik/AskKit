import AskActions
import Foundation
import Testing
@testable import AskCore

/// The readings the tests compare, as `TimePhrase` writes them.
nonisolated enum TimeWordsNotation {
    static func text<Value>(_ reading: AskReading<Value>, _ describe: (Value) -> String) -> String {
        switch reading {
        case .notSaid: ""
        case .said(let value): describe(value)
        case .unclear(let values): values.isEmpty ? "?" : "? " + values.map(describe).joined(separator: " | ")
        }
    }

    static func day(_ day: AskNamedDay) -> String {
        switch day {
        case .daysFromToday(let count): count > 0 ? "+\(count)" : "\(count)"
        case .weekday(let weekday, let which): named(weekday.rawValue, which)
        case .weekend(let which): named("weekend", which)
        case .date(let date): self.date(date)
        }
    }

    /// "01-03", "2027-01-03", "sat 01-03".
    private static func date(_ date: DateComponents) -> String {
        func digits(_ value: Int?) -> String { value.map { $0 < 10 ? "0\($0)" : "\($0)" } ?? "?" }
        let day = [date.year.map(String.init), digits(date.month), digits(date.day)].compactMap(\.self).joined(separator: "-")
        return [date.weekday.map { AskDayReader.weekdays[$0 - 1].rawValue }, day].compactMap(\.self).joined(separator: " ")
    }

    private static func named(_ name: String, _ which: AskNamedDay.Which) -> String {
        switch which {
        case .coming: name
        case .next: "next \(name)"
        case .last: "last \(name)"
        case .ofThisWeek: "\(name) of this week"
        case .ofNextWeek: "\(name) of next week"
        case .ofLastWeek: "\(name) of last week"
        }
    }

    static func time(_ time: AskClockTime) -> String {
        [time.hour, time.minute].map { $0 < 10 ? "0\($0)" : "\($0)" }.joined(separator: ":")
    }

    static func hours(_ hours: AskNamedHours) -> String {
        switch hours {
        case .at(let at): time(at)
        case .span(let from, let until): "\(time(from))-\(time(until))"
        case .after(let from): "after \(time(from))"
        case .until(let until): "until \(time(until))"
        }
    }

    static func length(_ length: DateComponents) -> String {
        [(length.month, "mo"), (length.weekOfYear, "w"), (length.day, "d"), (length.hour, "h"), (length.minute, "m")]
            .compactMap { amount, unit in amount.map { "\($0)\(unit)" } }.joined()
    }
}

struct AskTimeWordsTests {
    /// Gregorian, in `locale`, and in New York, whose clocks change.
    nonisolated static func calendar(_ locale: String, firstWeekday: Int? = nil) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: locale)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        if let firstWeekday { calendar.firstWeekday = firstWeekday }
        return calendar
    }

    /// One reader a language, since building one makes its lists.
    nonisolated static let readers = Dictionary(uniqueKeysWithValues: Set(TimePhrase.all.map(\.locale)).map {
        ($0, AskTimeWords(calendar: calendar($0)))
    })

    @Test("Each language's words are read", arguments: TimePhrase.all)
    func phrase(_ phrase: TimePhrase) throws {
        let words = try #require(Self.readers[phrase.locale])
        let reading = switch phrase.asked {
        case .day: TimeWordsNotation.text(words.day(in: phrase.text), TimeWordsNotation.day)
        case .part: TimeWordsNotation.text(words.partOfDay(in: phrase.text)) { "\($0)" }
        case .hours: TimeWordsNotation.text(words.hours(in: phrase.text), TimeWordsNotation.hours)
        case .length: TimeWordsNotation.text(words.length(in: phrase.text), TimeWordsNotation.length)
        }
        #expect(reading == phrase.reading)
    }

    @Test("Not said, said and unclear are three answers")
    func readings() throws {
        let words = try #require(Self.readers["en_US"])
        #expect(words.hours(in: "a walk") == .notSaid)
        #expect(words.hours(in: "a walk").readings.isEmpty)
        let nine = try #require(AskClockTime(hour: 21))
        #expect(words.hours(in: "at 9 pm") == .said(.at(nine)))
        let either = [try #require(AskClockTime(hour: 9)), nine].map(AskNamedHours.at)
        #expect(words.hours(in: "at 9") == .unclear(either))
        // Something is said here, and no clock has it.
        #expect(words.hours(in: "at 25:00") == .unclear([]))
    }

    /// A host may pass a whole request, however long.
    @Test("A long text is read without running out of stack", arguments: ["ten to ", "10 minutes to "])
    func longText(phrase: String) throws {
        let words = try #require(Self.readers["en_US"])
        let text = String(repeating: phrase, count: 2000)
        #expect(words.hours(in: text).readings.count < 1000)
    }

    /// Where one phrase was listed for two of these, which one is read would
    /// change from launch to launch, with a dictionary's order.
    @Test("No phrase is listed as two parts of the day, two days or two numbers", arguments: Self.readers.keys.sorted())
    func oneMeaning(locale: String) {
        for language in AskTimeLanguage.languages(of: Locale(identifier: locale)) {
            func check(_ lists: [String]) {
                let phrases = lists.flatMap { list in
                    // The same phrase twice in one list says one thing.
                    Set(list.split(separator: ",").map { phrase in
                        let needsAccents = phrase.trimmingCharacters(in: .whitespacesAndNewlines).first == "="
                        return AskTimeText(String(phrase), keepsMarks: true).tokens.compactMap { needsAccents ? $0.marked : $0.word }
                    })
                }
                let repeated = Dictionary(grouping: phrases) { $0 }.filter { $0.value.count > 1 }.keys
                #expect(repeated.isEmpty)
            }
            check(Array(language.parts.values) + [language.notAPart])
            check(Array(language.days.values))
            check(Array(language.weekdays.values))
            check(Array(language.weekends.values))
            check(Array(language.numbers.values))
            check(Array(language.offsets.values))
            check([language.hourWords[.noon] ?? "", language.hourWords[.midnight] ?? ""])
            check(language.lengths.values.flatMap(\.values))
        }
    }

    @Test("A clock's times, and no others")
    func clockTimes() {
        #expect(AskClockTime(hour: 23, minute: 59) != nil)
        #expect(AskClockTime(hour: 24) == nil)
        #expect(AskClockTime(hour: 9, minute: 60) == nil)
        #expect(AskClockTime(hour: -1) == nil)
    }

    @Test("A calendar with no language reads English")
    func noLanguage() {
        let words = AskTimeWords(calendar: Calendar(identifier: .gregorian))
        #expect(words.day(in: "next Saturday") == .said(.weekday(.saturday, .next)))
        #expect(words.day(in: "samedi") == .notSaid)
    }

    @Test("Another calendar's months and weekdays", arguments: [Calendar.Identifier.buddhist, .japanese, .hebrew, .islamicUmmAlQura])
    func otherCalendars(identifier: Calendar.Identifier) throws {
        var calendar = Calendar(identifier: identifier)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = .gmt
        let words = AskTimeWords(calendar: calendar)
        #expect(words.day(in: "on Saturday") == .said(.weekday(.saturday, .coming)))
        let now = try #require(Self.date("2027-01-13T12:00:00Z"))
        #expect(words.date(in: "tomorrow", now: now).readings.map(\.start) == [try #require(Self.date("2027-01-14T00:00:00Z"))])
    }

    nonisolated static func date(_ text: String) -> Date? {
        try? Date(text, strategy: .iso8601)
    }
}
