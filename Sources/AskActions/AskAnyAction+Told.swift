/// What tells an action from the others of its name (`AskAction.known(as:)`),
/// by what a reader can say.
nonisolated extension AskAnyAction {
    /// The thing it is about: the first it can't do without. One it can do
    /// without tells nothing, since leaving it out is no mistake.
    package var subject: AskAnyNeed? {
        needs.first { need in
            switch need.kind {
            case .thing, .things: !need.isOptional
            default: false
            }
        }
    }

    /// The needs that take a length of time, and those that take the hours.
    package var lengths: [AskAnyNeed] {
        needs.filter { need in
            switch need.kind {
            case .length, .lengthChoice: true
            default: false
            }
        }
    }

    package var hours: [AskAnyNeed] { needs.filter { $0.kind == .hours } }

    /// What a request for it can be told by. Two of one name have to differ in
    /// it.
    struct Told: Equatable {
        let kind: String?
        let takesLength: Bool
        let takesHours: Bool

        /// What two that have it both need, in English.
        var said: String {
            let parts = [kind.map { "a thing of the kind “\($0)”" }, takesLength ? "a length of time" : nil, takesHours ? "hours" : nil]
                .compactMap(\.self)
            return parts.isEmpty ? "neither needs a thing, a length of time or hours" : "both need \(parts.joined(separator: " and "))"
        }
    }

    var told: Told {
        let kind: String? = switch subject?.kind {
        case .thing(let kind), .things(let kind, _): kind
        default: nil
        }
        return Told(kind: kind, takesLength: !lengths.isEmpty, takesHours: !hours.isEmpty)
    }
}
