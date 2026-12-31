/// Where a form starts: what an action would change, as it is now.
///
/// A setting's action knows without being told, from its `get`.
nonisolated extension AskAction {
    /// The action, with what it would change as that is now, for a form to
    /// start from: the title an "Edit Title" would replace.
    ///
    ///     rename.startingFrom { @MainActor book in library.title(of: book) }
    ///
    /// Nil where there is nothing yet. What doesn't fit the action's needs is
    /// passed over.
    ///
    /// - Parameter now: the second value, for the first one chosen.
    public func startingFrom<First: Sendable, Second: Sendable>(
        _ now: nonisolated(nonsending) @escaping @Sendable (First) async -> Second?
    ) -> AskAction where Input == (First, Second) {
        starting { [needs] values in
            guard let first = needs.first(in: values, as: First.self), let second = await now(first) else { return nil }
            return needs.values(ofRest: [second])
        }
    }

    /// The same, for an action that needs three values.
    public func startingFrom<First: Sendable, Second: Sendable, Third: Sendable>(
        _ now: nonisolated(nonsending) @escaping @Sendable (First) async -> (Second, Third)?
    ) -> AskAction where Input == (First, Second, Third) {
        starting { [needs] values in
            guard let first = needs.first(in: values, as: First.self), let (second, third) = await now(first) else { return nil }
            return needs.values(ofRest: [second, third])
        }
    }

    /// The same, for an action whose values depend on no other: the hours that
    /// are quiet now.
    public func startingFrom(_ now: nonisolated(nonsending) @escaping @Sendable () async -> Input?) -> AskAction {
        starting { [needs] _ in await now().map(needs.values(of:)) }
    }

    func starting(
        _ now: nonisolated(nonsending) @escaping @Sendable ([String: AskActionValue]) async -> [String: AskActionValue]?
    ) -> AskAction {
        var action = self
        action.erased.now = now
        return action
    }
}

nonisolated extension AskActionList {
    /// What `request`'s action would change, as it is now, by the names of its
    /// values: where a form starts, and what it changes nothing by. Empty where
    /// the app doesn't say (`AskAction.startingFrom(_:)`), or can't before more
    /// is chosen than `request` holds.
    nonisolated(nonsending) public func valuesNow(for request: AskActionRequest) async -> [String: AskActionValue] {
        guard let action = self[request.action], let now = await action.now?(request.values) else { return [:] }
        return now.filter { name, value in action.needs.contains { $0.name == name && $0.takes(value) } }
    }
}
