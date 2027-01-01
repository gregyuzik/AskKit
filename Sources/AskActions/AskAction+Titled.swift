/// What an action about one of the app's things is called, and what it says of
/// some values, for a chat that reads a request by its title
/// (`AskChatActions.readsTitles` in AskCore).
nonisolated extension AskAction {
    /// The same, called `title` where all that is known is the thing it is
    /// about: what a reader types who knows what they want.
    ///
    ///     lend.titled { String(localized: "Lend \($0)") }
    ///
    /// **Only for an action whose `summary` says more than the thing**, "Lend
    /// Dune to Ana", or says it in words nobody types, "Mark Dune as lent". A
    /// summary such as "Pack Dune" is that title already.
    ///
    /// Or for one whose lookup knows other things than that of the actions of its
    /// kind above it in the list, as "Stop Watching" and "Watch" may: what a
    /// request names is otherwise looked for once for each kind of thing.
    ///
    /// Write it as the app's own commands are written, in each language: with
    /// the name as it stands, and with nothing around it that depends on the
    /// name. Two actions of a list with one title here are told apart by a
    /// model, as if neither had it.
    ///
    /// - Parameter title: the title, for the title of the first thing the
    ///   action needs, which has to be in it.
    public func titled(_ title: @escaping @Sendable (String) -> String) -> AskAction {
        var action = self
        action.erased.titled = title
        return action
    }
}

nonisolated extension AskAnyAction {
    /// What running it with `values` would do, in the app's own words, or nil
    /// where it has none for them: not its title, as
    /// `AskActionList.summary(of:)` says then.
    nonisolated(nonsending) package func summary(with values: [String: AskActionValue]) async -> String? { await says.summary(values) }

    /// What the button that runs it with `values` says, or nil where that is
    /// its title.
    nonisolated(nonsending) package func button(with values: [String: AskActionValue]) async -> String? { await says.button(values) }
}
