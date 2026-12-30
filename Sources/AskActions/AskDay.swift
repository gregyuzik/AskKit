public import Foundation

/// A day of the calendar, and no moment in it: the third of January 2027,
/// wherever the reader is by the time it is used.
///
/// Counted in the Gregorian calendar, whichever one the reader's device shows.
nonisolated public struct AskDay: Codable, Hashable, Sendable, LosslessStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    /// The day with these numbers, or nil where there is none, such as a 29
    /// February in a year without one.
    public init?(year: Int, month: Int, day: Int) {
        let calendar = Self.calendar(in: .gmt)
        let parts = DateComponents(calendar: calendar, year: year, month: month, day: day)
        guard (1...9_999).contains(year), parts.isValidDate(in: calendar) else { return nil }
        (self.year, self.month, self.day) = (year, month, day)
    }

    /// The day `date` falls on in `timeZone`.
    public init(_ date: Date, in timeZone: TimeZone = .current) {
        let parts = Self.calendar(in: timeZone).dateComponents([.year, .month, .day], from: date)
        (year, month, day) = (parts.year ?? 1, parts.month ?? 1, parts.day ?? 1)
    }

    /// The day `description` was, "2027-01-03", or nil for any other text.
    public init?(_ description: String) {
        guard let numbers = AskHours.numbers(in: description, of: [4, 2, 2], apart: "-") else { return nil }
        self.init(year: numbers[0], month: numbers[1], day: numbers[2])
    }

    /// "2027-01-03", for a request and not for the reader.
    public var description: String {
        [AskHours.padded(year, to: 4), AskHours.padded(month), AskHours.padded(day)].joined(separator: "-")
    }

    /// The moment the day starts in `timeZone`.
    public func start(in timeZone: TimeZone = .current) -> Date? {
        Self.calendar(in: timeZone).date(from: DateComponents(year: year, month: month, day: day))
    }

    private static func calendar(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

/// A time on a 24-hour clock.
nonisolated public struct AskClockTime: Codable, Hashable, Sendable, LosslessStringConvertible {
    /// 0 to 23.
    public let hour: Int
    /// 0 to 59.
    public let minute: Int

    /// Nil for a time no clock shows.
    public init?(hour: Int, minute: Int = 0) {
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        (self.hour, self.minute) = (hour, minute)
    }

    /// The time `minutes` after midnight, round the clock.
    package init(minutes: Int) {
        let minutes = ((minutes % 1440) + 1440) % 1440
        (hour, minute) = (minutes / 60, minutes % 60)
    }

    package var minutes: Int { hour * 60 + minute }

    /// The time `description` was, "07:30", or nil for any other text.
    public init?(_ description: String) {
        guard let numbers = AskHours.numbers(in: description, of: [2, 2], apart: ":") else { return nil }
        self.init(hour: numbers[0], minute: numbers[1])
    }

    /// "07:30", for a request and not for the reader.
    public var description: String { "\(AskHours.padded(hour)):\(AskHours.padded(minute))" }
}

/// From one time of day until another, such as when to be quiet. Past midnight
/// where `until` isn't later than `from`.
nonisolated public struct AskHours: Codable, Hashable, Sendable, LosslessStringConvertible {
    public let from: AskClockTime
    public let until: AskClockTime

    public init(from: AskClockTime, until: AskClockTime) {
        self.from = from
        self.until = until
    }

    /// The hours `description` were, "22:00-07:00", or nil for any other text.
    public init?(_ description: String) {
        let times = description.split(separator: "-", omittingEmptySubsequences: false)
            .map { AskClockTime(String($0)) }
        guard times.count == 2, let from = times[0], let until = times[1] else { return nil }
        self.init(from: from, until: until)
    }

    /// "22:00-07:00", for a request and not for the reader.
    public var description: String { "\(from)-\(until)" }

    fileprivate static func padded(_ number: Int, to length: Int = 2) -> String {
        let digits = String(number)
        return String(repeating: "0", count: max(length - digits.count, 0)) + digits
    }

    /// The numbers in `text`, each of so many digits and one `separator`
    /// apart, or nil where it is anything else.
    fileprivate static func numbers(in text: String, of lengths: [Int], apart separator: Character) -> [Int]? {
        let parts = text.split(separator: separator, omittingEmptySubsequences: false)
        guard parts.map(\.count) == lengths, parts.joined().allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return parts.compactMap { Int($0) }
    }
}
