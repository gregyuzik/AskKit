public import AskActions

/// What a chat can do for the reader when they ask it to, beside answering
/// (`AskDomain.chatActions`).
///
///     var chatActions: AskChatActions? { AskChatActions(Library.actions) }
///
/// Each request the model would get is first read on the device: a question
/// goes to the chat as it always did, and an order becomes a card with one of
/// these actions on it, which the reader confirms. `docs/ACTIONS.md` says what
/// an action needs for that, and `docs/ARCHITECTURE.md` how the reading works.
nonisolated public struct AskChatActions: Sendable {
    /// The app's actions. The chat offers each of them, but for one that needs
    /// a thing the app doesn't say how to find (`AskNeed.found(by:)`).
    public let list: AskActionList
    /// What readers ask for and the chat can't do.
    public let uncovered: [AskUncoveredAction]

    /// What the chat can do.
    ///
    /// - Parameters:
    ///   - list: the app's actions.
    ///   - uncovered: what readers will ask for that isn't in the list. The
    ///     model is held to a closed list, and one that is close to what was
    ///     asked draws it: name what is close and can't be done, such as
    ///     selling a book beside lending one. A few will do.
    public init(_ list: AskActionList, uncovered: [AskUncoveredAction] = []) {
        self.list = list
        self.uncovered = uncovered
    }
}

/// Something readers ask a chat for that it can't do, so that it says so and
/// doesn't offer what comes closest.
nonisolated public struct AskUncoveredAction: Sendable, Identifiable {
    /// Its name in code. No action in the list has it.
    public let id: String
    /// What it is, in a short English phrase: "sell a book or give it away".
    public let guide: String
    /// What to answer, in the reader's language: where to do it, or why it
    /// can't be done. Nil says that it can't be done here, and what can.
    public let line: String?

    public init(_ id: String, guide: String, line: String? = nil) {
        self.id = id
        self.guide = guide
        self.line = line
    }
}

nonisolated extension AskThingWords {
    /// The things among `things` these words can mean, by title: those named
    /// so, whatever their case and accents, or else those whose title holds
    /// every one of the words ("ring lord"), or else those whose title the
    /// words hold ("the Hobbit book").
    ///
    ///     .thing("book").found { @MainActor words in
    ///         words.matches(among: library.books.map { AskThing($0.id, $0.title) })
    ///     }
    ///
    /// With no name, or with one the reader didn't write and nothing has, as
    /// where the model translated it, those the whole request names. Empty
    /// where nothing fits, and never the nearest.
    public func matches(among things: [AskThing]) -> [AskThing] {
        guard !name.isEmpty else { return AskMatching.named(in: request, among: things) }
        // A name they did write is the only one looked for: in "lend Ulysses to
        // Emma", with no Ulysses, Emma is no book of theirs.
        guard !AskMatching.says(name, in: request) else { return named(among: things) }
        // One they didn't is what the chat was on before, which "it" means and
        // "and The Hobbit too" doesn't.
        let written = AskMatching.named(in: request, among: things).filter { AskMatching.writes($0.title, in: request) }
        guard written.isEmpty else { return written }
        let found = named(among: things)
        return found.isEmpty ? AskMatching.named(in: request, among: things) : found
    }

    private func named(among things: [AskThing]) -> [AskThing] {
        let same = things.filter { AskMatching.isTitle($0.title, named: name) }
        guard same.isEmpty else { return same }
        let words = AskMatching.words(of: name)
        let holding = words.isEmpty ? [] : things.filter { thing in words.allSatisfy { AskMatching.opensAWord($0, of: thing.title) } }
        return holding.isEmpty ? AskMatching.named(in: name, among: things) : holding
    }
}
