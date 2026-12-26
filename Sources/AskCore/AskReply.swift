#if canImport(FoundationModels) && !os(tvOS)

public import FoundationModels

/// What one turn asks the model to write, unless its domain's reply shape is
/// `.prose` (`AskProseReply`).
///
/// **The order is load-bearing.** `answer` comes first so the prose streams into
/// the thread while everything after it is still being written; `questionKind`
/// comes before the tile decision it drives; `followUps` last, since they are
/// shown only once the turn has landed.
///
/// The follow-ups are MODEL OUTPUT that becomes a PROMPT when tapped, so they
/// ride back in through `ask` and are fenced by `AskPrompt` like any other
/// question. `AskAnswer.cleanedFollowUps` makes them plain text, since a chip
/// shows its text as it is, and is the length-and-shape guard, not the
/// injection one.
@Generable
nonisolated public struct AskReply: Sendable {
    /// The answer's prose, streamed while the rest is still being written.
    @Guide(description: AskReply.answerGuide)
    public var answer: String

    /// What kind of question the reader asked: the word of one of
    /// `AskQuestionKind.all`, which the engine normalizes into a kind.
    ///
    /// **A short phrase, and the schema's words carry the rest.** "Managing
    /// the context window", *Use tool calling efficiently*: "Limit tool
    /// descriptions and @Guide annotations to short phrases." The `.anyOf`
    /// list is the vocabulary, and the guide glosses only the words the model
    /// can't place by name: `count` and `superlative`, `pick` against
    /// `suggestion`, and the wardrobe's `pairing` and `wear`. Every host's
    /// model reads this text, so a word here changes every host's answers.
    /// With `count` unglossed, a host's how-many questions came back `other`
    /// (2026-12-08), and only the kind keeps tiles from under a number.
    ///
    /// It once carried examples and a rule against filing a question by what
    /// its own answer mentioned, each measured against a misfiling ("What
    /// should I watch?" tiling every row, "What should I wear tomorrow?" filed
    /// as a pairing, a possessive question filed outside `lookup`). They made
    /// it far more than a short phrase, so they went, and the phrase that
    /// replaced them is unmeasured.
    @Guide(
        description: "The kind of question asked. count: how many; superlative: the one ranking first; pick: a recommendation; suggestion: a plan for a day or occasion; pairing: what goes with one thing; wear: what has or hasn't been used",
        .anyOf(AskQuestionKind.all.map(\.rawValue))
    )
    public var questionKind: String

    /// Whether the answer is every row the tools found, so all of them show as
    /// tiles.
    ///
    /// **The guide says when it is false.** `AskAnswer.tiles(named:for:…)`
    /// drops the model's own titles when this is true, and "everything the
    /// tools found" alone was read as true for a pick, a superlative and a
    /// pairing (two hosts' on-device evals, 2026-12-08), which tiled every row
    /// the turn read.
    @Guide(description: "True only if they asked for all of them. False for a pick, superlative, pairing, count or yes/no")
    public var showsEveryMatch: Bool

    /// The titles of the rows to show as tiles, in order, when
    /// `showsEveryMatch` is false.
    ///
    /// **Bounded at the most an answer shows** (`AskAnswer.maxTiles`, read from
    /// `AskTileCap`). "Managing the context window", *Ask the model for less
    /// content*: "For `Generable` arrays, add an `@Guide` macro that specifies
    /// a `maximumCount(_:)` to limit the number of items the model produces."
    /// The engine cut the list to that number after generation already, so the
    /// bound changes nothing the reader sees; it stops the model writing titles
    /// past it, which, long, would spend the answer cap (#151).
    @Guide(
        description: "Exact titles from the tool results of what the answer is about, in order. Empty when showsEveryMatch is true",
        .maximumCount(AskTileCap.maximum)
    )
    public var tiles: [String]

    /// Two questions the reader might ask next, offered as chips under the
    /// answer.
    @Guide(description: AskReply.followUpsGuide, .count(2))
    public var followUps: [String]
}

/// The guides the two reply shapes share, written once: `answer`'s and
/// `followUps`' text in `AskReply` and in `AskProseReply` alike. A word changed
/// here changes what every host's model reads in both shapes, as `AskReply`'s
/// other guides do in one.
nonisolated extension AskReply {
    /// `answer`'s guide, in `AskReply` and `AskProseReply` alike.
    static let answerGuide = "One to three short plain sentences. Name things in **bold** the first time"

    /// `followUps`' guide, in `AskReply` and `AskProseReply` alike, and in
    /// the follow-ups request's reply (`AskFollowUpsReply`): one narrower and
    /// one broader, the two shapes docs/DESIGN-RESEARCH.md's fifth principle
    /// asks of the chips.
    static let followUpsGuide = "Two short questions the user could ask next: one narrower, one broader"
}

/// Which reply a domain's turns ask the model to write (`AskDomain.replyShape`).
///
/// **Two static schemas, and only two.** Each is a `@Generable` type of its
/// own, so each keeps typed `PartiallyGenerated` streaming, the reason a
/// schema built per domain was ruled out (ARCHITECTURE.md, Rejected designs).
/// A third case would be a new shape for every host's sessions to stream, and
/// a breaking change.
nonisolated public enum AskReplyShape: String, Sendable, Equatable {
    /// `AskReply`: the answer, the question kind, the tile choice and the
    /// follow-ups. The default.
    case full
    /// `AskProseReply`: the answer and the follow-ups alone, for a domain
    /// whose answers never show tiles. The model writes no question kind and
    /// chooses no tiles, so the window those fields cost is saved, and a
    /// domain with no rows has no tile titles invented for it.
    case prose
}

/// What one turn asks the model to write for a domain whose answers never
/// show tiles (`AskReplyShape.prose`): `AskReply` without the question kind
/// and the tile choice.
///
/// **The same two fields, word for word.** Each guide is `AskReply`'s own, so
/// a word changed for one shape is changed for both, and in `AskReply`'s
/// order, for its reasons: the answer streams first, and the follow-ups,
/// shown once the turn has landed, come last.
@Generable
nonisolated public struct AskProseReply: Sendable {
    /// The answer's prose, streamed while the follow-ups are still to come.
    @Guide(description: AskReply.answerGuide)
    public var answer: String

    /// Two questions the reader might ask next, offered as chips under the
    /// answer.
    @Guide(description: AskReply.followUpsGuide, .count(2))
    public var followUps: [String]
}

/// One streaming snapshot of an `AskReply` or an `AskProseReply`, as the
/// engine sees it. Each field is nil until the model has begun writing it, and
/// the three a prose reply doesn't have stay nil.
///
/// **The engine never touches `AskReply.PartiallyGenerated`.** A session is
/// reached only through `AskSession`, so a test's session can emit these
/// directly, and the whole turn loop (grounding, partials, tile resolution,
/// hand-downs, deadlines) runs without a model.
nonisolated public struct AskReplySnapshot: Sendable, Equatable {
    /// `AskReply.answer`, as far as it has been written.
    public var answer: String?
    /// `AskReply.questionKind`, as far as it has been written: the word, not
    /// yet an `AskQuestionKind`, since a partial "cou" isn't one until the
    /// engine normalizes it against the domain's `questionKinds`.
    public var questionKind: String?
    /// `AskReply.showsEveryMatch`, once the model has written it.
    public var showsEveryMatch: Bool?
    /// `AskReply.tiles`, as far as they have been written.
    public var tiles: [String]?
    /// `AskReply.followUps`, as far as they have been written.
    public var followUps: [String]?
    /// The generation stopped at the token cap its request set
    /// (`GenerationOptions.maximumResponseTokens`): this is as far as the
    /// reply gets, and a field it hasn't begun it never will.
    ///
    /// **The SDK stops a response at its cap without throwing, and SDK 27
    /// gives no finish reason.** `AppleAskSession` sets this once the
    /// response's output count, which every snapshot carries, reaches its
    /// cap. The engine keeps a reply that reached it in its prose as a
    /// truncated answer (`AskAnswer.isTruncated`), as it keeps one the turn's
    /// deadline cut, unless its last text shows the model ended the field. One
    /// that reached it after the prose and before its follow-ups, in the kind
    /// or the tiles, is truncated too, its prose whole. One that reached it in
    /// its follow-ups is a finished answer with the follow-ups the model
    /// finished. That reading
    /// assumes the follow-ups come last, as `AskReply` and `AskProseReply`
    /// declare them and the model writes them: a session of a host's own that
    /// sets this streams its replies in that order too.
    ///
    /// False unless a session sets it, so a host's own session that never does
    /// streams as it did before; one whose model can tell sets it on the last
    /// snapshot, on the value, since the initializer doesn't take it.
    public var reachedTokenCap = false

    /// A snapshot, with nil for each field the model hasn't begun.
    public init(
        answer: String? = nil,
        questionKind: String? = nil,
        showsEveryMatch: Bool? = nil,
        tiles: [String]? = nil,
        followUps: [String]? = nil
    ) {
        self.answer = answer
        self.questionKind = questionKind
        self.showsEveryMatch = showsEveryMatch
        self.tiles = tiles
        self.followUps = followUps
    }
}

#endif
