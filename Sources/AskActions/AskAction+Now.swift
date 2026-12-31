/// What a form knows once the first value is chosen: what the action would
/// change, as it is now, and what a text can be chosen from.
///
/// A setting's action knows what it is now without being told, from its `get`.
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

    /// The action, with what its text called `name` is chosen from for the first
    /// value chosen: a coin's grades, where a comic has others.
    ///
    ///     grade.offering("grade") { @MainActor thing in
    ///         library.grades(for: thing).map { AskChoice($0.rawValue, $0.name) }
    ///     }
    ///
    /// A form has a list of them in place of a field to type in, and the field
    /// where there are none. A request can still hold other text, so refuse what
    /// isn't one of them. Where the choices depend on nothing, need a
    /// `choice(_:_:title:)`.
    public func offering<First: Sendable, Second>(
        _ name: String, from choices: nonisolated(nonsending) @escaping @Sendable (First) async -> [AskChoice]
    ) -> AskAction where Input == (First, Second) {
        offering(name) { [needs] in needs.first(in: $0, as: First.self) } from: { await choices($0) }
    }

    /// The same, for an action that needs three values.
    public func offering<First: Sendable, Second, Third>(
        _ name: String, from choices: nonisolated(nonsending) @escaping @Sendable (First) async -> [AskChoice]
    ) -> AskAction where Input == (First, Second, Third) {
        offering(name) { [needs] in needs.first(in: $0, as: First.self) } from: { await choices($0) }
    }

    private func offering<First: Sendable>(
        _ name: String, for first: @escaping @Sendable ([String: AskActionValue]) -> First?,
        from choices: nonisolated(nonsending) @escaping @Sendable (First) async -> [AskChoice]
    ) -> AskAction {
        var action = self
        action.erased.offers[name] = { values in
            guard let first = first(values) else { return [] }
            return await choices(first)
        }
        return action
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
        await allNow(for: request)?.filter { name, value in self[request.action]?.needs.contains { $0.name == name && $0.takes(value) } == true } ?? [:]
    }

    /// The same with what doesn't fit left in, and nil where the app doesn't
    /// say. A value that isn't among them has nothing there now.
    nonisolated(nonsending) package func allNow(for request: AskActionRequest) async -> [String: AskActionValue]? {
        await self[request.action]?.now?(request.values)
    }

    /// What each text `request`'s action needs can be chosen from, by the names
    /// of its values, for what `request` holds. Those with nothing to choose from
    /// are left out (`AskAction.offering(_:from:)`).
    nonisolated(nonsending) public func choicesNow(for request: AskActionRequest) async -> [String: [AskChoice]] {
        guard let action = self[request.action] else { return [:] }
        var choices: [String: [AskChoice]] = [:]
        for need in action.needs {
            let offered = await action.offers[need.name]?(request.values).filter { need.takes(.text($0.id)) } ?? []
            if !offered.isEmpty { choices[need.name] = offered }
        }
        return choices
    }
}
