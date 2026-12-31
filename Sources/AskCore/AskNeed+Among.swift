public import AskActions

/// A thing of the app's from one closure: listed to choose from, and found by
/// the words somebody used for it.
nonisolated extension AskNeed where Value: AskThingID {
    /// The same, one of `things`: a form lists them (`listed(by:)`), and a chat
    /// finds one by its title (`AskThingWords.matches(among:)`).
    ///
    ///     .thing("book").found(among: { @MainActor in library.books.map { AskThing($0.id, $0.title, detail: $0.author) } })
    ///
    /// For words that need more than titles, or things too many to list, say
    /// each on its own: `found(by:)` and `listed(by:)`.
    ///
    /// - Parameter things: all of them, in the app's own order.
    public func found(among things: @escaping AskAnyNeed.Listing) -> AskNeed {
        listed(by: things).found { words in words.matches(among: await things()) }
    }
}

nonisolated extension AskNeed {
    /// The same, for several of `things`.
    public func found<ID: AskThingID>(among things: @escaping AskAnyNeed.Listing) -> AskNeed where Value == [ID] {
        listed(by: things).found { words in words.matches(among: await things()) }
    }
}
