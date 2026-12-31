/// What a form knows once the values that come first are chosen: what the
/// action would change, as it is now, what the app suggests where there is
/// nothing, and what a text can be chosen from.
///
/// A setting's action knows what it is now without being told, from its `get`.
nonisolated extension AskAction {
    // MARK: What is there now

    /// The action, with what it would change as that is now, for a form to
    /// start from: the title an "Edit Title" would replace.
    ///
    ///     rename.startingFrom { @MainActor book in library.title(of: book) }
    ///
    /// Nil where there is nothing yet, or where it can't be read. What doesn't
    /// fit the action's needs is passed over.
    ///
    /// **It is what is in force**, so a form left as it opened changes nothing
    /// and can't be gone on with. What the app only suggests goes in
    /// `suggesting(_:)`.
    ///
    /// **An action whose value can be left out needs it.** With it, a form
    /// tells a field nobody touched from one that was cleared, and never clears
    /// what it couldn't read. Without it a field left empty goes on the card as
    /// left out.
    ///
    /// - Parameter now: the second value, for the first one chosen.
    public func startingFrom<First: Sendable, Second: Sendable>(
        _ now: nonisolated(nonsending) @escaping @Sendable (First) async -> Second?
    ) -> AskAction where Input == (First, Second) {
        starting(\.now, start(now))
    }

    /// The same, for an action that needs three values, of which the last two
    /// depend on the first.
    public func startingFrom<First: Sendable, Second: Sendable, Third: Sendable>(
        _ now: nonisolated(nonsending) @escaping @Sendable (First) async -> (Second, Third)?
    ) -> AskAction where Input == (First, Second, Third) {
        starting(\.now, start(now))
    }

    /// The same, for an action whose third value depends on the two before it:
    /// a thing, and which of its fields.
    ///
    ///     edit.startingFrom { @MainActor book, field in library.text(of: field, in: book) }
    ///
    /// It is asked once both are chosen, and again when either changes. What
    /// the reader has written themselves stays.
    public func startingFrom<First: Sendable, Second: Sendable, Third: Sendable>(
        _ now: nonisolated(nonsending) @escaping @Sendable (First, Second) async -> Third?
    ) -> AskAction where Input == (First, Second, Third) {
        starting(\.now, start(now))
    }

    /// The same, for an action whose values depend on no other: the hours that
    /// are quiet now.
    public func startingFrom(_ now: nonisolated(nonsending) @escaping @Sendable () async -> Input?) -> AskAction {
        starting(\.now, start(now))
    }

    // MARK: What the app suggests

    /// The action, with what the app suggests for a form to start from where
    /// nothing is there now: hours for a schedule that is off.
    ///
    ///     quietHours
    ///         .startingFrom { @MainActor in schedule.isOn ? schedule.hours : nil }
    ///         .suggesting { AskHours(from: tenAtNight, until: sevenInTheMorning) }
    ///
    /// **A suggestion is not in force**, so going on with it as it stands is a
    /// choice like any other. It is asked for only where `startingFrom(_:)`
    /// gives nothing, or isn't there. Nil suggests nothing, and what doesn't
    /// fit the action's needs is passed over.
    ///
    /// - Parameter suggestion: the second value, for the first one chosen.
    public func suggesting<First: Sendable, Second: Sendable>(
        _ suggestion: nonisolated(nonsending) @escaping @Sendable (First) async -> Second?
    ) -> AskAction where Input == (First, Second) {
        starting(\.suggestion, start(suggestion))
    }

    /// The same, for an action that needs three values, of which the last two
    /// depend on the first.
    public func suggesting<First: Sendable, Second: Sendable, Third: Sendable>(
        _ suggestion: nonisolated(nonsending) @escaping @Sendable (First) async -> (Second, Third)?
    ) -> AskAction where Input == (First, Second, Third) {
        starting(\.suggestion, start(suggestion))
    }

    /// The same, for an action whose third value depends on the two before it.
    public func suggesting<First: Sendable, Second: Sendable, Third: Sendable>(
        _ suggestion: nonisolated(nonsending) @escaping @Sendable (First, Second) async -> Third?
    ) -> AskAction where Input == (First, Second, Third) {
        starting(\.suggestion, start(suggestion))
    }

    /// The same, for an action whose values depend on no other.
    public func suggesting(_ suggestion: nonisolated(nonsending) @escaping @Sendable () async -> Input?) -> AskAction {
        starting(\.suggestion, start(suggestion))
    }

    private func starting(_ part: WritableKeyPath<AskAnyAction, AskAnyAction.Start?>, _ start: AskAnyAction.Start) -> AskAction {
        var action = self
        action.erased[keyPath: part] = start
        return action
    }

    private func start<First: Sendable, Second: Sendable>(
        _ read: nonisolated(nonsending) @escaping @Sendable (First) async -> Second?
    ) -> AskAnyAction.Start where Input == (First, Second) {
        AskAnyAction.Start(after: needs.names(ofFirst: 1)) { [needs] values in
            guard let first = needs.value(at: 0, in: values, as: First.self), let second = await read(first) else { return nil }
            return needs.values(of: [second], from: 1)
        }
    }

    private func start<First: Sendable, Second: Sendable, Third: Sendable>(
        _ read: nonisolated(nonsending) @escaping @Sendable (First) async -> (Second, Third)?
    ) -> AskAnyAction.Start where Input == (First, Second, Third) {
        AskAnyAction.Start(after: needs.names(ofFirst: 1)) { [needs] values in
            guard let first = needs.value(at: 0, in: values, as: First.self), let (second, third) = await read(first) else { return nil }
            return needs.values(of: [second, third], from: 1)
        }
    }

    private func start<First: Sendable, Second: Sendable, Third: Sendable>(
        _ read: nonisolated(nonsending) @escaping @Sendable (First, Second) async -> Third?
    ) -> AskAnyAction.Start where Input == (First, Second, Third) {
        AskAnyAction.Start(after: needs.names(ofFirst: 2)) { [needs] values in
            guard let first = needs.value(at: 0, in: values, as: First.self), let second = needs.value(at: 1, in: values, as: Second.self),
                  let third = await read(first, second) else { return nil }
            return needs.values(of: [third], from: 2)
        }
    }

    private func start(_ read: nonisolated(nonsending) @escaping @Sendable () async -> Input?) -> AskAnyAction.Start {
        AskAnyAction.Start { [needs] _ in await read().map(needs.values(of:)) }
    }

    // MARK: What a text is chosen from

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
        offering(name) { [needs] in needs.value(at: 0, in: $0, as: First.self) } from: { await choices($0) }
    }

    /// The same, for an action that needs three values.
    public func offering<First: Sendable, Second, Third>(
        _ name: String, from choices: nonisolated(nonsending) @escaping @Sendable (First) async -> [AskChoice]
    ) -> AskAction where Input == (First, Second, Third) {
        offering(name) { [needs] in needs.value(at: 0, in: $0, as: First.self) } from: { await choices($0) }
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
}

nonisolated extension AskAnyAction {
    /// The names of the values that what is there now, or what the app
    /// suggests, is read for: a thing, and which of its fields. The action is
    /// about them, and changes the rest.
    package var startsAfter: Set<String> { (now?.after ?? []).union(suggestion?.after ?? []) }

    /// Whether the app says what is there now (`AskAction.startingFrom(_:)`),
    /// though it can be nothing.
    package var saysWhatIsNow: Bool { now != nil }

    /// Those of `values` that fit what the action needs.
    package func fitting(_ values: [String: AskActionValue]) -> [String: AskActionValue] {
        values.filter { name, value in needs.contains { $0.name == name && $0.takes(value) } }
    }
}

nonisolated extension AskActionList {
    /// What `request`'s action would change, as it is now, by the names of its
    /// values: where a form starts, and what it changes nothing by. Empty where
    /// the app doesn't say (`AskAction.startingFrom(_:)`), or can't before more
    /// is chosen than `request` holds.
    nonisolated(nonsending) public func valuesNow(for request: AskActionRequest) async -> [String: AskActionValue] {
        guard let action = self[request.action] else { return [:] }
        return action.fitting(await action.now?.read(request.values) ?? [:])
    }

    /// What the app suggests for `request`'s action, by the names of its values:
    /// where a form starts that has nothing to start from now
    /// (`AskAction.suggesting(_:)`). Empty where the app says that something is
    /// there (`AskAction.startingFrom(_:)`).
    nonisolated(nonsending) public func valuesSuggested(for request: AskActionRequest) async -> [String: AskActionValue] {
        self[request.action]?.fitting(await start(for: request).suggested) ?? [:]
    }

    /// Both, with what doesn't fit left in. What is there now is nil where the
    /// app says nothing of it, and a value that isn't among it has nothing there
    /// now.
    nonisolated(nonsending) package func start(
        for request: AskActionRequest
    ) async -> (now: [String: AskActionValue]?, suggested: [String: AskActionValue]) {
        guard let action = self[request.action] else { return (nil, [:]) }
        let now = await action.now?.read(request.values)
        guard now?.isEmpty != false else { return (now, [:]) }
        return (now, await action.suggestion?.read(request.values) ?? [:])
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
