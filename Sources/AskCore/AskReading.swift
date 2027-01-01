/// What came of looking for one thing in a reader's words: they didn't say
/// it, they said it, or they said something that can't be told for certain.
///
/// The last two are apart so that nobody guesses. "Remind me at 9" says an
/// hour and doesn't say which half of the day, so `AskTimeWords` answers
/// ``unclear(_:)`` with both, and the caller asks, or offers one on a card
/// the reader confirms.
///
/// Closed: there is no fourth outcome.
public nonisolated enum AskReading<Value> {
    /// The words hold nothing of the kind.
    case notSaid
    /// The one thing the words can mean.
    case said(Value)
    /// The words say something of the kind and leave open which: every
    /// reading they can have, none of them preferred. Empty when they name
    /// something that can't be read at all, such as an hour no clock has.
    case unclear([Value])

    /// Every reading the words can have: none, one, or several.
    public var readings: [Value] {
        switch self {
        case .notSaid: []
        case .said(let value): [value]
        case .unclear(let values): values
        }
    }

    /// Whether the words can mean one thing and no other.
    var isSaid: Bool { if case .said = self { true } else { false } }

    /// `values` as a reading: nothing said when there are none, said when
    /// there is one, and unclear when there are more or `isUnsure`.
    static func of(_ values: [Value], isUnsure: Bool = false) -> Self {
        if isUnsure { return .unclear(values) }
        guard let first = values.first else { return .notSaid }
        return values.count == 1 ? .said(first) : .unclear(values)
    }
}

nonisolated extension AskReading: Equatable where Value: Equatable {}
nonisolated extension AskReading: Hashable where Value: Hashable {}
nonisolated extension AskReading: Sendable where Value: Sendable {}
