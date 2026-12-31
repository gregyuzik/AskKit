#if os(iOS) || os(macOS) || os(visionOS)

import Foundation

/// The units a length of time is chosen in: so many of one of them.
///
/// No system control asks for a length on every platform, so AskKit asks for a
/// number and a unit, both system controls.
nonisolated enum AskLengthUnit: Int, CaseIterable, Identifiable {
    case seconds = 1
    case minutes = 60
    case hours = 3_600
    case days = 86_400
    case weeks = 604_800

    var id: Int { rawValue }

    /// The amounts of it a picker lists: no more than two digits, since past
    /// that the next unit says it better, and `amount` with them, which is
    /// chosen already.
    func listed(in range: ClosedRange<Duration>, with amount: Int) -> [Int] {
        guard let amounts = amounts(in: range) else { return [amount] }
        let most = Swift.min(amounts.upperBound, Swift.max(99, amounts.lowerBound))
        let listed = Array(amounts.lowerBound...most)
        return listed.contains(amount) || !amounts.contains(amount) ? listed : listed + [amount]
    }

    /// The whole numbers of it that `range` holds, or nil for none.
    func amounts(in range: ClosedRange<Duration>) -> ClosedRange<Int>? {
        let one = Duration.seconds(rawValue)
        let least = max(Int((range.lowerBound / one).rounded(.up)), 1), most = Int((range.upperBound / one).rounded(.down))
        return least <= most ? least...most : nil
    }

    /// `amount` of it.
    func length(_ amount: Int) -> Duration { .seconds(amount * rawValue) }

    /// How many of it `length` is.
    func amount(of length: Duration) -> Int { Int((length / .seconds(rawValue)).rounded()) }

    /// The unit's own name beside `amount` of it: "hours". What the language says
    /// with no number beside it, as Arabic does for two, comes whole.
    func name(_ amount: Int) -> String {
        let words = length(amount).formatted(.units(allowed: [unit], width: .wide).attributed)
        let names = words.runs.filter { $0.measurement != .value }.map { String(words[$0.range].characters) }
        return names.joined().trimmingCharacters(in: .whitespaces)
    }

    /// `length` in the reader's language: "1 hour, 30 minutes".
    static func words(_ length: Duration) -> String {
        length.formatted(.units(allowed: [.weeks, .days, .hours, .minutes, .seconds], width: .wide))
    }

    private var unit: Duration.UnitsFormatStyle.Unit {
        switch self {
        case .seconds: .seconds
        case .minutes: .minutes
        case .hours: .hours
        case .days: .days
        case .weeks: .weeks
        }
    }

    /// The units there is something to choose in, the smallest first: none so
    /// small that the least of them is one of the next, but for the one it takes
    /// to say `length`, which is chosen already.
    static func offered(in range: ClosedRange<Duration>, with length: Duration? = nil) -> [AskLengthUnit] {
        let fitting = allCases.filter { $0.amounts(in: range) != nil }
        let needed = length.flatMap { length in fitting.last { $0.length($0.amount(of: length)) == length } }
        return fitting.filter { unit in
            let next = allCases.first { $0.rawValue > unit.rawValue && $0.amounts(in: range) != nil }
            return unit == needed || next.map { range.lowerBound < $0.length(1) } != false
        }
    }

    /// The largest unit `length` is a whole number of, among those offered.
    static func of(_ length: Duration, in range: ClosedRange<Duration>) -> AskLengthUnit {
        let offered = offered(in: range, with: length)
        return offered.last { $0.length($0.amount(of: length)) == length } ?? offered.first ?? .seconds
    }

    /// The length a control for `range` opens on: an hour, or else the least there
    /// is of the smallest unit.
    static func opensOn(_ range: ClosedRange<Duration>) -> Duration {
        if range.contains(.seconds(hours.rawValue)) { return .seconds(hours.rawValue) }
        guard let unit = offered(in: range).first, let amounts = unit.amounts(in: range) else { return range.lowerBound }
        return unit.length(amounts.lowerBound)
    }
}

#endif
