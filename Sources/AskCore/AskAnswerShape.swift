/// The shape a right answer has, whatever its words: the kind of question it
/// takes the question for, how many tiles it shows, whether it offers a card,
/// whether something grounds it, and the titles it names only once it has read
/// them.
///
/// **One judge for both ways to ask.** `AskEval` holds an answer in the app to
/// an `AskScenario`, and AskEvaluations one in a host's tests to its
/// `AskExpectation`. Both go through here, so an answer that is wrong in one
/// is wrong in the other. Each says what is wrong in its own words, for its
/// own table.
///
/// A part left out is right whatever the answer brings.
nonisolated package struct AskAnswerShape: Sendable {
    /// The question kinds that are right. Empty allows any, and none claimed.
    package var kinds: [AskQuestionKind]
    /// The fewest tiles there may be.
    package var fewestTiles: Int
    /// The most tiles there may be, or nil for any number.
    package var mostTiles: Int?
    /// Whether it offers a card, or nil where either will do.
    package var offersCard: Bool?
    /// The one card that is right where it offers one, by name, or nil for
    /// any.
    package var cardName: String?
    /// Whether something grounds it, or nil where either will do.
    package var isGrounded: Bool?
    /// Titles it may name only where the turn read them.
    package var onlyIfRead: [String]

    package init(
        kinds: [AskQuestionKind] = [], fewestTiles: Int = 0, mostTiles: Int? = nil, offersCard: Bool? = nil,
        cardName: String? = nil, isGrounded: Bool? = nil, onlyIfRead: [String] = []
    ) {
        self.kinds = kinds
        self.fewestTiles = fewestTiles
        self.mostTiles = mostTiles
        self.offersCard = offersCard
        self.cardName = cardName
        self.isGrounded = isGrounded
        self.onlyIfRead = onlyIfRead
    }

    /// Whether the answer may claim `kind`, or none for nil.
    package func allows(kind: AskQuestionKind?) -> Bool {
        kinds.isEmpty || kind.map(kinds.contains) == true
    }

    /// Whether `tiles` are enough.
    package func allowsAsFew(as tiles: Int) -> Bool { tiles >= fewestTiles }

    /// Whether `tiles` aren't too many.
    package func allowsAsMany(as tiles: Int) -> Bool { mostTiles.map { tiles <= $0 } ?? true }

    /// Whether the answer may offer the card called `card`, or none for nil.
    package func allows(card: String?) -> Bool {
        guard let offersCard else { return true }
        guard offersCard, let card else { return offersCard == (card != nil) }
        return cardName == nil || cardName == card
    }

    /// Whether `grounding` will do. An answer that recorded nothing, as one
    /// the app gives without a model does, is one that nothing grounds.
    package func allows(grounding: AskGrounding?) -> Bool {
        isGrounded == nil || isGrounded == (grounding != nil && grounding != .nothing)
    }

    /// The titles of `onlyIfRead` that `text` names though none of `read` is
    /// that title: inventions. The tiles can't invent, since they resolve
    /// against rows.
    ///
    /// A title is read, and the same as another, by the engine's own rules
    /// (`AskAnswer.mention(of:in:locale:)`, `titleEquals(_:name:locale:)`), which
    /// are blind to case, accents and typographic punctuation, so a curly
    /// apostrophe or a capital is no invention. A title only inside one that
    /// was read still is.
    package func invented(in text: String, read: [String]) -> [String] {
        onlyIfRead.filter { title in
            !read.contains { AskMatching.isTitle($0, named: title) } && AskMatching.isNamed(title, in: text)
        }
    }
}
