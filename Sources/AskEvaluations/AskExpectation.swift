#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

public import AskCore
public import Evaluations

/// What a right answer says, shows and offers.
///
/// Code checks each part, so the same answer always gets the same verdict, and
/// a wrong one says what was wrong. Each part has a result of its own
/// (`AskMetric`).
///
/// What you leave out isn't checked, with two exceptions: an answer that offers
/// a card it wasn't expected to offer is wrong (`card`), and so is one in
/// another language than the question's (`language`).
nonisolated public struct AskExpectation: Codable, Sendable {
    /// What the answer names, in its words or on a tile: for each entry, one
    /// of its wordings.
    public var names: [AskWording]
    /// What the answer's words say: for each entry, one of its wordings.
    public var says: [AskWording]
    /// What neither the words nor a tile may hold.
    public var never: [String]
    /// The tiles under the answer.
    public var tiles: Tiles
    /// The confirmation card it offers. In a conversation the card is the
    /// whole answer, with no words for `names` or `says` to find.
    public var card: Card
    /// The question kinds that are right, when the kind matters
    /// (`AskDomain.questionKinds`).
    public var kinds: [AskQuestionKind]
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
        tiles: Tiles = Tiles(),
        card: Card = .notOffered,
        kinds: [AskQuestionKind] = [],
        tools: [TrajectoryExpectation] = [],
        language: String? = nil
    ) {
        self.names = names
        self.says = says
        self.never = never
        self.tiles = tiles
        self.card = card
        self.kinds = kinds
        self.tools = tools
        self.language = language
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
        /// Any card, or none.
        case unchecked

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
