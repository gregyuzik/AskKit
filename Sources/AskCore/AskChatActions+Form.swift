package import AskActions

/// What the list of a chat's actions needs of them, beside what the pick does.
nonisolated extension AskChatActions {
    /// The actions a reader can choose from a list and fill in by hand: each of
    /// them, but for one that needs a thing the app doesn't list
    /// (`AskNeed.listed(by:)`). One that can do without the thing is there, and
    /// its form doesn't ask for it.
    ///
    /// - Parameter opens: whether the app takes what a card opens. One that
    ///   opens a sheet or a page is left out where it doesn't.
    package func choosable(opens: Bool) -> [AskAnyAction] {
        list.actions.filter { action in
            (opens || !action.needsApp) && Self.unlistable(in: action) == nil
        }
    }

    /// What the log says of each action the list leaves out for want of the
    /// things to choose from.
    var unlisted: [String] {
        list.actions.compactMap { action in
            Self.unlistable(in: action).map { "\(action.id) isn't in the list to choose from: nothing lists its \($0.name) (AskNeed.listed(by:))" }
        }
    }

    /// The need of `action`'s that no form can fill in.
    private static func unlistable(in action: AskAnyAction) -> AskAnyNeed? {
        action.needs.first { !$0.isOptional && !$0.canBeFilledIn }
    }
}

nonisolated extension AskAnyNeed {
    /// Whether a form can ask for it: it is no thing, or one the app lists.
    package var canBeFilledIn: Bool { !kind.isThing || canBeListed }
}

nonisolated extension AskNeedKind {
    /// Whether it is one of the app's things, or several.
    package var isThing: Bool {
        switch self {
        case .thing, .things: true
        default: false
        }
    }
}

#if canImport(FoundationModels) && !os(tvOS)

nonisolated extension AskAnyNeed {
    /// What to ask the reader for it: the app's own question, or the chat's for
    /// a value of its kind.
    package var asked: String { question ?? askedOfItsKind }

    /// The chat's question for a value of its kind, which says what a number
    /// can be.
    package var askedOfItsKind: String { AskOrderLines.question(for: self) }
}

#endif
