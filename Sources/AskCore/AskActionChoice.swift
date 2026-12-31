/// One of the actions a request was offered as, where reading it twice came to
/// more than one (`AskAnswer.choices`): what its row says, and what taking it
/// goes on with. Nothing is done by choosing it: it is an order from there on,
/// and comes to a card or a question like any other.
nonisolated package struct AskActionChoice: Codable, Sendable, Equatable {
    /// What it says, in the reader's language: "Mark as Lent: Dune".
    package let title: String
    package let systemImage: String
    /// The action's id.
    package let action: String
    /// What it is about, as the reading that came to it has it, or empty: found
    /// again as it is taken, since the app's things can change meanwhile.
    let thing: String
    /// The request was for more than this one change.
    let isFirstOfSeveral: Bool

    /// Whether `request`, as it is asked, is the row's own words: said again, it
    /// is this action and not that it was none.
    package func isWorded(as request: String) -> Bool { AskPrompt.asked(title) == AskPrompt.asked(request) }
}
