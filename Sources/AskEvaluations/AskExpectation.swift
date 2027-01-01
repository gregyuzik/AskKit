#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

public import AskActions
public import AskCore
public import Evaluations

/// What a right answer says, shows and offers.
///
/// Code checks each part, so the same answer always gets the same verdict, and
/// a wrong one says what was wrong. Each part has a result of its own
/// (`AskMetric`).
///
/// What you leave out isn't checked, with two exceptions: an answer that offers
/// a card, or actions to choose from, it wasn't expected to offer is wrong
/// (`card`), and so is one in another language than the question's
/// (`language`).
nonisolated public struct AskExpectation: Codable, Sendable {
    /// What the answer names, in its words or on a tile: for each entry, one
    /// of its wordings.
    public var names: [AskWording]
    /// What the answer's words say: for each entry, one of its wordings.
    public var says: [AskWording]
    /// What neither the words nor a tile may hold.
    public var never: [String]
    /// Titles the words may name only where the turn read them. Naming one it
    /// never read is an invention.
    public var onlyIfRead: [String] {
        get { titlesToRead ?? [] }
        set { titlesToRead = newValue.isEmpty ? nil : newValue }
    }
    /// Nil with none, so that a record kept by a version without it is still
    /// read (`AskEvaluationReport`).
    private var titlesToRead: [String]?
    /// The tiles under the answer.
    public var tiles: Tiles
    /// The confirmation card it offers. In a conversation the card is the
    /// whole answer, with no words for `names` or `says` to find.
    public var card: Card
    /// What the card's action is to be run with, by the names it gives its
    /// values (`AskActionRequest.values`): the thing it is for, and the rest.
    /// The card may hold more, and a value given as `nil` is one it must not
    /// hold.
    ///
    ///     AskExpectation(card: "lend", values: ["book": .text("b6"), "to": .text("Sam")])
    public var values: [String: AskActionValue?] {
        get { cardValues ?? [:] }
        set { cardValues = newValue.isEmpty ? nil : newValue }
    }
    /// Nil with none, as `titlesToRead` is.
    private var cardValues: [String: AskActionValue?]?
    /// What the request is read as before the chat's model has it, in a domain
    /// with actions (`AskTurnRecord.pick`). Nil checks nothing.
    ///
    /// The card doesn't say it all. "Can I sort my shelves?" read as an order
    /// may only be asked "Which one do you mean?", which offers no card, and
    /// still isn't an answer. A request that wasn't read at all, as in a
    /// language the domain has none read in, fails whichever is expected.
    ///
    ///     AskExpectation(reading: .question)
    public var reading: Reading?
    /// The question kinds that are right, when the kind matters
    /// (`AskDomain.questionKinds`).
    public var kinds: [AskQuestionKind]
    /// Whether something grounds the answer (`AskAnswer.grounding`): `true`
    /// where a tool, the app's search or the thread's rows should, and `false`
    /// for a question to answer from the conversation alone, such as "thanks"
    /// to a domain that keeps such answers (`AskGroundingPolicy.notRequired`).
    public var grounding: Bool?
    /// The tool calls a right answer is made from, in Apple's words for them.
    /// With more than one, any of them will do. The calls of this turn alone
    /// are read, not those of the turns before it.
    public var tools: [TrajectoryExpectation]
    /// The language the answer and its follow-ups are in, such as "de" or
    /// "zh-Hant".
    ///
    /// Nil expects the sample's `locale`'s language, or, for a sample with no
    /// locale, the language the question is in.
    public var language: String?

    /// An expectation with each part as given.
    public init(
        names: [AskWording] = [],
        says: [AskWording] = [],
        never: [String] = [],
        onlyIfRead: [String] = [],
        tiles: Tiles = Tiles(),
        card: Card = .notOffered,
        values: [String: AskActionValue?] = [:],
        reading: Reading? = nil,
        kinds: [AskQuestionKind] = [],
        grounding: Bool? = nil,
        tools: [TrajectoryExpectation] = [],
        language: String? = nil
    ) {
        self.names = names
        self.says = says
        self.never = never
        self.tiles = tiles
        self.card = card
        self.reading = reading
        self.kinds = kinds
        self.grounding = grounding
        self.tools = tools
        self.language = language
        self.onlyIfRead = onlyIfRead
        self.values = values
    }

    /// What `scenario` expects, for a question `AskEval` asks in the app too.
    ///
    /// An answer is held to its kinds, tiles, card and grounding, and to
    /// inventing none of its titles, as it is there. `AskEval` only notes which
    /// of the titles an answer names. Where it has to name one, add that to
    /// `names`: your tests know what the library holds.
    public init(_ scenario: AskScenario) {
        self.init(
            onlyIfRead: scenario.expectedTitles,
            tiles: scenario.expectsNoTiles ? .noTiles : Tiles(),
            card: scenario.expectsProposal.map { $0 ? .anyOffered : .notOffered } ?? .unchecked,
            kinds: scenario.expectedKinds,
            grounding: scenario.expectsGrounding
        )
    }

    /// The parts `AskEval` checks too, checked as it checks them.
    var shape: AskAnswerShape {
        AskAnswerShape(
            kinds: kinds, fewestTiles: tiles.fewest, mostTiles: tiles.most, offersCard: card.isOffered,
            cardName: card.name, isGrounded: grounding, onlyIfRead: onlyIfRead
        )
    }

    /// The tiles an answer may show. Titles are compared without case, accents
    /// or the style of a quotation mark.
    nonisolated public struct Tiles: Codable, Sendable, Equatable {
        /// The titles that all show.
        public var including: [String]
        /// The only titles that may show, or nil for any.
        public var only: [String]?
        /// The fewest tiles there may be.
        public var fewest: Int
        /// The most tiles there may be, or nil for any number.
        public var most: Int?

        /// Tiles held to each part given. With none, any tiles will do.
        public init(including: [String] = [], only: [String]? = nil, fewest: Int = 0, most: Int? = nil) {
            self.including = including
            self.only = only
            self.fewest = fewest
            self.most = most
        }

        /// No tile at all, as under a count.
        public static let noTiles = Tiles(most: 0)

        /// Every one of `titles`, and nothing else.
        public static func exactly(_ titles: String...) -> Tiles { exactly(titles) }

        /// Every one of `titles`, and nothing else.
        public static func exactly(_ titles: [String]) -> Tiles { Tiles(including: titles, only: titles) }

        /// Some of `titles`, and nothing else: one tile to three unless `count`
        /// says otherwise, as under a recommendation.
        ///
        /// Leave out what can't be picked, such as a book that is lent out.
        /// Listed here, it would pass as a right answer.
        public static func some(of titles: [String], _ count: ClosedRange<Int> = 1...3) -> Tiles {
            Tiles(only: titles, fewest: count.lowerBound, most: count.upperBound)
        }
    }

    /// What a request can be read as.
    ///
    /// New cases can be added, so a `switch` over this needs an
    /// `@unknown default`.
    @nonexhaustive
    nonisolated public enum Reading: String, Codable, Sendable {
        /// A question, which the chat's model answers: "Can I lend a book?" So is
        /// what the app says the chat answers itself, "Show me what is lent"
        /// (`AskUncoveredAction.answeredInChat(_:guide:)`).
        case question
        /// An order for one of the app's actions, or for an undo.
        case order
        /// An order for something the chat can't do, which the answer says
        /// (`AskUncoveredAction`).
        case uncovered
    }

    /// The card an answer may offer. A string literal is a card by that name.
    ///
    /// New cases can be added, so a `switch` over this needs an
    /// `@unknown default`.
    @nonexhaustive
    nonisolated public enum Card: Codable, Sendable, Equatable, ExpressibleByStringLiteral {
        /// No card. The default, since a card nobody asked for is wrong.
        case notOffered
        /// The card `AskEvaluation.cardName` gives this name.
        case offered(String)
        /// The card with this name, or actions to choose from with the one of
        /// this id among them, as a request that can be read two ways gets
        /// (`AskDomain.chatActions`). Each is counted by a metric of its own:
        /// `AskMetric.card` where there is a card or neither, and
        /// `AskMetric.choice` where there is a choice.
        ///
        ///     AskExpectation(card: .offeredOrAmongChoices("lend"))
        case offeredOrAmongChoices(String)
        /// A card, whichever it is.
        case anyOffered
        /// Any card, or none.
        case unchecked

        /// Whether there should be a card, or nil where either will do.
        var isOffered: Bool? {
            switch self {
            case .notOffered: false
            case .offered, .offeredOrAmongChoices, .anyOffered: true
            case .unchecked: nil
            }
        }

        /// The only card that will do, or nil for any.
        var name: String? {
            switch self {
            case .offered(let name), .offeredOrAmongChoices(let name): name
            case .notOffered, .anyOffered, .unchecked: nil
            }
        }

        /// The action a choice has to have in it, or nil where none will do.
        var choice: String? {
            if case .offeredOrAmongChoices(let id) = self { id } else { nil }
        }

        public init(stringLiteral name: String) {
            self = .offered(name)
        }
    }
}

/// One thing an answer says, in any of the wordings that say it.
///
/// A string literal is one wording, and an array literal several:
///
///     says: ["shelf B", ["4", "four"]]
///
/// expects "shelf B", and either "4" or "four".
///
/// A wording is found as whole words, whatever its case, its accents and the
/// style of its quotation marks. "dos" isn't found in "todos", nor "3" in
/// "1973", "3.5" or "3,000". In a language that writes words without spaces
/// between them, it is found anywhere.
nonisolated public struct AskWording: Codable, Sendable, Equatable, ExpressibleByStringLiteral, ExpressibleByArrayLiteral {
    /// The wordings, any of which will do.
    public var anyOf: [String]

    /// Any of `wordings`.
    public init(_ wordings: String...) { anyOf = wordings }

    /// Any of `wordings`.
    public init(anyOf wordings: [String]) { anyOf = wordings }

    public init(stringLiteral wording: String) { anyOf = [wording] }

    public init(arrayLiteral wordings: String...) { anyOf = wordings }
}

#endif
