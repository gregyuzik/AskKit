/// A request to run one action: which, and with what.
///
/// Made by the action itself (`AskAction.request(_:)`), or by code that fills
/// in what an action says it needs (`AskAnyAction.needs`). It can be saved, and
/// run later through the list the action is in (`AskActionList.run(_:)`).
///
/// It is kept as `{"kind":"action","action":"lend","values":{"book":"b6"}}`.
/// The kind keeps it apart from an app's other payloads, the id from every
/// other action's, and the names from another shape of the same action's, so
/// nothing reads it as what it isn't.
nonisolated public struct AskActionRequest: Codable, Sendable, Hashable {
    /// The tag's one value: any other, or none, doesn't decode.
    private nonisolated enum Kind: String, Codable {
        case action
    }

    private var kind = Kind.action
    /// The action's id. One the app has since dropped still decodes, and fails
    /// as it is run.
    public let action: String
    /// What to run it with, by the names it gives them (`AskAnyNeed.name`).
    public let values: [String: AskActionValue]

    /// A request put together by name. It is checked against the action as it
    /// is run.
    public init(action: String, values: [String: AskActionValue] = [:]) {
        self.action = action
        self.values = values
    }
}

/// A value in a request, as JSON has it. `AskNeedKind` says which case keeps
/// what.
///
/// Closed: these are all a request holds.
nonisolated public enum AskActionValue: Codable, Sendable, Hashable {
    case flag(Bool)
    case number(Double)
    case text(String)
    case list([String])

    /// A length of time, as `AskNeed.length(_:in:)` keeps one.
    package static func length(_ length: Duration) -> AskActionValue { .number(length.seconds) }

    package var number: Double? { if case .number(let number) = self { number } else { nil } }
    package var text: String? { if case .text(let text) = self { text } else { nil } }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let flag = try? container.decode(Bool.self) {
            self = .flag(flag)
        } else if let number = try? container.decode(Double.self) {
            self = .number(number)
        } else if let text = try? container.decode(String.self) {
            self = .text(text)
        } else {
            self = .list(try container.decode([String].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .flag(let flag): try container.encode(flag)
        case .number(let number): try container.encode(number)
        case .text(let text): try container.encode(text)
        case .list(let list): try container.encode(list)
        }
    }
}
