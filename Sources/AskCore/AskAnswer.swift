package import AskActions
public import Foundation
import Synchronization

/// One answer: the prose, the rows behind it, the rows to show, what kind of
/// question it was, and what grounded it.
///
/// `matches` are the rows behind the answer, and `tiles` the ones the model
/// chose to stand under it: every match for a which or what question, the
/// pick for a recommendation, nothing for a count.
nonisolated public struct AskAnswer<Row: AskRow>: Sendable, Equatable, Codable {
    /// The answer's prose, without what the reply's structure left after it
    /// once the model lost its place in the reply
    /// (`AskReplyResidue.prose(_:finished:)`). A model's finished answer is
    /// tidied, with headings and bullets flattened to prose; a truncated
    /// one's is as far as the stream got, as its last partial drew it
    /// (`AskReplyReader.partial(_:)`). A thread reads one an earlier build
    /// saved as the reader would have read it (`AskReplyReader.readBack(_:)`).
    ///
    /// It can hold inline Markdown, since the answer guide asks the model for
    /// names in bold, and AskUI draws it. `plainText` is the words alone.
    public internal(set) var text: String
    /// The rows behind the answer, each once, in the order they were read:
    /// the rows this turn's tools read, or, for a follow-up that read none,
    /// every row read on this session, up to `AskCollector.maxThreadRows`
    /// (`AskCollector.groundingRows`). A turn the reader stopped keeps the
    /// rows it had read by then.
    public internal(set) var matches: [Row]
    /// The rows shown as tiles. For a model's answer, what its question's
    /// kind, its list of titles and its prose come to
    /// (`tiles(named:for:showsEveryMatch:text:matches:turnMatches:)`): the
    /// rows it names, every match this turn read when it said the answer is
    /// all of them, and none for a count or a total. A truncated answer keeps
    /// them only when the deadline cut it once its follow-ups had begun, and a
    /// stopped one keeps none; a reply its token cap cut there, or an
    /// on-device runaway stopped there (`AskRunaway`), isn't truncated, and
    /// keeps them as a finished one does. A deterministic answer's, and a
    /// refine pass's, are the domain's. Whoever chose them, the engine hands
    /// out at most `maxTiles`.
    public internal(set) var tiles: [Row]
    /// Up to two questions offered as the next thing to ask, cleaned to plain
    /// text (`cleanedFollowUps(_:)`), except a deterministic answer's, which
    /// are the domain's with only their duplicates dropped. Empty for a
    /// truncated answer. A reply cut or stopped in its follow-ups keeps the
    /// ones the model finished (`isTruncated`); one whose runaway the cap
    /// cut, or the engine stopped, in its prose, or in its first follow-up,
    /// has the ones a request of their own gave it (`AskFollowUpsRequest`),
    /// or none where that failed. An engine of a host's own gives them as it
    /// chooses, and AskUI shows and saves them so.
    public internal(set) var followUps: [String]
    /// What kind of question this was, normalized to the domain's vocabulary
    /// (`AskDomain.questionKinds`), or nil when there is none, as for a
    /// truncated answer. It decides "no tiles for a count"
    /// (`tiles(named:for:showsEveryMatch:text:matches:turnMatches:)`): a list
    /// of English cues would decide nothing in the other 24 languages (house
    /// rule 7).
    public internal(set) var questionKind: AskQuestionKind?
    /// The answer ended part-way: the turn's deadline cut the stream, the
    /// model's reply reached its token cap (`AskReplySnapshot.reachedTokenCap`)
    /// in its prose with nothing to say the model had ended it, which the SDK
    /// ends as though it had finished, or the reader stopped a turn that had
    /// already written something (`AskThreadEntry.stopped` tells a stop from
    /// the other two). `text` is
    /// as far as it got, kept by the rule a finished answer is kept by:
    /// grounded, unless the domain's policy keeps answers nothing grounded
    /// (`AskGroundingPolicy.notRequired`). The model chooses its tiles after
    /// its prose and writes its follow-ups after them, so a deadline that cut
    /// it once the follow-ups had begun keeps the finished tile list, with its
    /// basis line; cut sooner, by either, or stopped by the reader, it has no
    /// tiles.
    ///
    /// **A runaway's answer isn't truncated where the model ended it.** On
    /// device the model takes a field for finished, closes it with `」` or
    /// `,`, and writes the reply's structure on as text (#145). Cut by the
    /// cap, or stopped by the engine (`AskRunaway`), in its follow-ups, its
    /// prose, kind and tiles were finished, so it is kept as a finished
    /// answer, with the follow-ups the model finished
    /// (`AskReplyReader.chipsFinishedBeforeTheCap(_:)`). In its prose, where
    /// that structure follows the prose
    /// (`AskReplyResidue.showsTheFieldEnded(_:)`), or where the engine
    /// stopped it for that structure, the prose is whole, and it is a
    /// finished answer with no kind or tiles, which the model never began.
    /// Neither gets a refine pass, and either one left with no follow-ups
    /// asks for them on their own (`followUps`).
    public internal(set) var isTruncated: Bool
    /// The domain's factual sentence about why the answer chose what it shows
    /// (`AskDomain.basis(for:)`), never sentiment, never a percentage. Asked
    /// only of an answer that shows tiles and isn't a count, a total or a
    /// yes-or-no; nil for no line.
    public internal(set) var basis: String?
    /// What a tool also knew about this turn: the data a card under the
    /// answer draws from, recorded through `AskCollector.record(payload:)`,
    /// or given to the initializer of an answer the domain builds itself,
    /// which encode it as JSON, and read back with `payload(as:)`. Persisted
    /// with the thread.
    public internal(set) var payload: Data?
    /// What the answer offers to do, which happens only if the reader confirms
    /// it on the card under the answer. Recorded by a tool through
    /// `AskCollector.record(proposal:)`. Persisted with the thread. In a
    /// conversation an answer with one has no `text`: the card is the answer.
    public internal(set) var proposal: AskProposal?
    /// What grounded the answer, as the turn's stats log it: a tool call, the
    /// app's search, the thread's rows on a follow-up, or nothing
    /// (`AskGrounding.nothing`), which the engine writes only under a policy
    /// that keeps such answers (`AskGroundingPolicy.notRequired`). The engine
    /// writes it on every answer a model wrote, a truncated one included.
    ///
    /// Nil when nobody judged it: a turn the reader stopped, which the store
    /// keeps from the prose on screen, and one read from a thread written
    /// before answers recorded it. An answer the domain gave without a model
    /// (`AskDomain.deterministicAnswer(for:)`) carries what the domain set,
    /// usually nil; the engine passes it on as it is, so one that sets it is
    /// attributed as a model's answer with that grounding would be. A refine
    /// pass's answer that leaves it nil keeps the first answer's. Persisted
    /// with the thread.
    public internal(set) var grounding: AskGrounding?
    /// Whether the answer says that the chat can't do what was asked, so the
    /// screen offers the list of what it can (`AskDomain.chatActions`). Nil for
    /// every other, which is then saved as it always was.
    package var leadsToActions: Bool?
    /// The actions the reader can choose from, where it isn't clear which one
    /// their request was for. `followUps` holds the same titles and "None of
    /// these", for a screen that draws no rows. Nil for every other answer,
    /// which is then saved as it always was.
    package var choices: [AskActionChoice]?
    /// The form of the action the reader chose there, with what they said filled
    /// in, where the answer asks for the rest. For the screen they are on, so
    /// it isn't saved.
    package var form: AskActionRequest?
    /// Whether the answer asks what an order still needs, so that what the reader
    /// writes next may be its answer. For the turn that gave it, so it isn't saved.
    package var asksBack = false

    /// An answer with each field as given and no payload. The engine builds
    /// one per turn; a domain builds one for a deterministic answer
    /// (`AskDomain.deterministicAnswer(for:)`) or a refine pass.
    public init(
        text: String,
        matches: [Row] = [],
        tiles: [Row] = [],
        followUps: [String] = [],
        questionKind: AskQuestionKind? = nil,
        isTruncated: Bool = false,
        basis: String? = nil,
        proposal: AskProposal? = nil,
        grounding: AskGrounding? = nil
    ) {
        self.init(
            text: text, matches: matches, tiles: tiles, followUps: followUps, questionKind: questionKind,
            isTruncated: isTruncated, basis: basis, encodedPayload: nil, proposal: proposal, grounding: grounding
        )
    }

    /// An answer with each field as given, carrying `payload`, which AskKit
    /// encodes as JSON for `payload(as:)` to read back, as it encodes what a
    /// tool records (`AskCollector.record(payload:)`): the value itself, such
    /// as the years a pick spans, never its encoding.
    ///
    /// **Throws, rather than building an answer missing its card.** A value
    /// that doesn't encode, such as a `Double` that is infinite or NaN, or a
    /// `Data`, which is a payload already encoded, throws the encoder's
    /// `EncodingError`: a mistake in the domain's type, which a card left out
    /// without a word would hide. Thrown from
    /// `AskDomain.deterministicAnswer(for:)`, it fails the turn, and from a
    /// refine pass it keeps the first answer; the log names it either way.
    public init(
        text: String,
        matches: [Row] = [],
        tiles: [Row] = [],
        followUps: [String] = [],
        questionKind: AskQuestionKind? = nil,
        isTruncated: Bool = false,
        basis: String? = nil,
        payload: some Encodable & Sendable,
        proposal: AskProposal? = nil,
        grounding: AskGrounding? = nil
    ) throws {
        self.init(
            text: text, matches: matches, tiles: tiles, followUps: followUps, questionKind: questionKind,
            isTruncated: isTruncated, basis: basis, encodedPayload: try AskPayloadCoding.encode(payload),
            proposal: proposal, grounding: grounding
        )
    }

    /// An answer whose payload is already JSON, or nil for none: what the
    /// engine builds from a turn's collector, and what a test scripts.
    ///
    /// **Not public**, so a domain can't hand in bytes in an encoding of its
    /// own, which `payload(as:)` would read as nil.
    init(
        text: String,
        matches: [Row] = [],
        tiles: [Row] = [],
        followUps: [String] = [],
        questionKind: AskQuestionKind? = nil,
        isTruncated: Bool = false,
        basis: String? = nil,
        encodedPayload payload: Data?,
        proposal: AskProposal? = nil,
        grounding: AskGrounding? = nil
    ) {
        self.text = text
        self.matches = matches
        self.tiles = tiles
        self.followUps = followUps
        self.questionKind = questionKind
        self.isTruncated = isTruncated
        self.basis = basis
        self.payload = payload
        self.proposal = proposal
        self.grounding = grounding
    }

    /// What is saved: all of it but `form` and `asksBack`.
    private enum CodingKeys: String, CodingKey {
        case text, matches, tiles, followUps, questionKind, isTruncated, basis, payload, proposal, grounding, leadsToActions, choices
    }

    /// Hand-written so a thread saved before a field existed still decodes.
    ///
    /// The synthesized initializer throws on a missing key, and a throw here
    /// drops the whole entry the answer belongs to (`AskThreadStore.load()`
    /// counts it): every reader would lose that turn on the first launch
    /// after an update. Every field added here after the first release must
    /// be `decodeIfPresent`.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decode(String.self, forKey: .text)
        let droppedRows = AskDroppedRows.key.flatMap { decoder.userInfo[$0] as? AskDroppedRows }
        matches = Self.salvagedRows(in: container, forKey: .matches, counting: droppedRows)
        tiles = Self.salvagedRows(in: container, forKey: .tiles, counting: droppedRows)
        followUps = try container.decodeIfPresent([String].self, forKey: .followUps) ?? []
        questionKind = try container.decodeIfPresent(AskQuestionKind.self, forKey: .questionKind)
        isTruncated = try container.decodeIfPresent(Bool.self, forKey: .isTruncated) ?? false
        basis = try container.decodeIfPresent(String.self, forKey: .basis)
        payload = try container.decodeIfPresent(Data.self, forKey: .payload)
        // `try?`, not `try`: a proposal a newer build wrote costs the card,
        // never the answer.
        proposal = try? container.decodeIfPresent(AskProposal.self, forKey: .proposal)
        // `try?` for the same reason: a grounding a newer build named costs
        // the record of it, never the answer.
        grounding = try? container.decodeIfPresent(AskGrounding.self, forKey: .grounding)
        leadsToActions = try? container.decodeIfPresent(Bool.self, forKey: .leadsToActions)
        choices = try? container.decodeIfPresent([AskActionChoice].self, forKey: .choices)
    }

    /// A list of rows decoded one row at a time, keeping those that still
    /// decode: a host that adds a field to its row type makes every row saved
    /// before it fail, and one such row costs the answer that row, never the
    /// turn. A list that is missing, null or not a list at all is no rows.
    /// The rows left out are added to `droppedRows`, for the read to log.
    private static func salvagedRows<Key: CodingKey>(
        in container: KeyedDecodingContainer<Key>, forKey key: Key, counting droppedRows: AskDroppedRows?
    ) -> [Row] {
        guard var list = try? container.nestedUnkeyedContainer(forKey: key) else { return [] }
        var rows: [Row] = []
        while !list.isAtEnd {
            if let row = try? list.decode(Row.self) {
                rows.append(row)
            } else if (try? list.decode(AskSkippedRow.self)) == nil {
                // A failed decode leaves the list where it was, which is why
                // the skip exists; one that can't even skip would spin here.
                break
            }
        }
        // A JSON list knows its length, so a list cut short by a row that
        // couldn't be skipped counts the rows after it too.
        if let droppedRows, let count = list.count, count > rows.count {
            droppedRows.add(count - rows.count)
        }
        return rows
    }

    // MARK: - Plain text

    /// `text` without its Markdown: the words AskUI draws, for a place that
    /// takes a string as it is, such as an App Intent's dialog, its snippet's
    /// `Text` or a notification. A `Text` given `text` itself draws the
    /// asterisks round a name. Line breaks stay, and a link keeps its label.
    public var plainText: String { AskMarkdown.plainText(text) }

    // MARK: - Payload, basis, proposal and grounding

    /// The payload as the domain's own type, decoded from the JSON AskKit
    /// encoded it as, or nil when there is none or it no longer decodes. A
    /// card that can't be drawn is left out; it is never a failed answer.
    public func payload<Value: Decodable>(as type: Value.Type) -> Value? {
        guard let payload else { return nil }
        return AskPayloadCoding.decode(type, from: payload)
    }

    /// This answer with one field changed: a copy, so a field added later is
    /// carried by every change here without being named in it.
    private func setting<Value>(_ field: WritableKeyPath<Self, Value>, to value: Value) -> Self {
        var copy = self
        copy[keyPath: field] = value
        return copy
    }

    /// This answer with a different basis line.
    public func replacing(basis newBasis: String?) -> AskAnswer<Row> {
        setting(\.basis, to: newBasis)
    }

    /// This answer carrying `payload` in place of whatever it carried,
    /// encoded as JSON as the initializer encodes one. Throws the encoder's
    /// `EncodingError` for a value that doesn't encode, as the initializer
    /// does, and for a `Data`.
    public func replacing(payload newPayload: some Encodable & Sendable) throws -> AskAnswer<Row> {
        replacing(encodedPayload: try AskPayloadCoding.encode(newPayload))
    }

    /// This answer with a payload already JSON, or none: the engine's, which
    /// keeps the first answer's payload under a refined one that has none.
    func replacing(encodedPayload newPayload: Data?) -> AskAnswer<Row> {
        setting(\.payload, to: newPayload)
    }

    /// Whether the answer is its card alone, with no words: what a turn that
    /// put a card up ends in. AskUI's own line stands above such a card.
    package var isCard: Bool {
        proposal != nil && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// This answer with a different proposal.
    public func replacing(proposal newProposal: AskProposal?) -> AskAnswer<Row> {
        setting(\.proposal, to: newProposal)
    }

    /// This answer with a different record of what grounded it: a refine
    /// pass's, to say its own answer rests on something else.
    public func replacing(grounding newGrounding: AskGrounding?) -> AskAnswer<Row> {
        setting(\.grounding, to: newGrounding)
    }

    /// This answer with different follow-ups: the engine's, once it has
    /// cleaned a refine pass's.
    func replacing(followUps newFollowUps: [String]) -> AskAnswer<Row> {
        setting(\.followUps, to: newFollowUps)
    }

    /// This answer with different prose: one an earlier build saved, as the
    /// thread reads it back (`AskReplyReader.readBack(_:)`).
    func replacing(text newText: String) -> AskAnswer<Row> {
        setting(\.text, to: newText)
    }

    /// This answer with different tiles.
    func replacing(tiles newTiles: [Row]) -> AskAnswer<Row> {
        setting(\.tiles, to: newTiles)
    }

    /// This answer with only the rows `isKept` keeps, in `matches` and
    /// `tiles` alike, and how many went, counted per list as a read counts
    /// the rows that no longer decode (`salvagedRows`): how a write leaves out
    /// a row that won't encode (`AskThreadStore.encodeEntries(_:logger:)`).
    func keepingRows(where isKept: (Row) -> Bool) -> (answer: AskAnswer<Row>, dropped: Int) {
        var kept = self
        kept.matches.removeAll { !isKept($0) }
        kept.tiles.removeAll { !isKept($0) }
        return (kept, matches.count - kept.matches.count + tiles.count - kept.tiles.count)
    }

    /// This answer with no more than `maxTiles` tiles, the first ones kept:
    /// what the engine hands out for every answer, the domain's own included,
    /// since AskUI lays a bank out whole on the strength of that bound.
    func cappingTiles() -> AskAnswer<Row> {
        tiles.count > Self.maxTiles ? replacing(tiles: Array(tiles.prefix(Self.maxTiles))) : self
    }

    // MARK: - Follow-ups

    /// Two chips at most, as `AskReply.followUps`' guide asks for.
    public static var maxFollowUps: Int { 2 }
    /// Longer than this is not a question, it is an answer.
    public static var maxFollowUpLength: Int { 80 }

    /// The follow-ups as the thread may show them: plain text, trimmed, one
    /// line, with a word in it, short enough to be a question, de-duplicated,
    /// and capped at two.
    ///
    /// **Plain text, because a chip draws its text as it is and a tap asks
    /// it.** The model carries the bold the answer guide asks of the prose into
    /// its follow-ups, and a chip would show the asterisks and send them back.
    /// So each loses a leading heading or list marker as the prose does, then
    /// its inline Markdown, read as the screen reads the prose's: emphasis
    /// and code lose their marks and a link keeps only its label, while
    /// `snake_case` and `5 * 3`, which aren't Markdown, stay. The length, the
    /// line, the word and the duplicates are judged on the plain text, so
    /// `**Dune**?` and `Dune?` are one chip, and markup alone (`****`) is
    /// none.
    ///
    /// They are model output that becomes a prompt when tapped, so they go back
    /// in through `ask` and are fenced by `AskPrompt` like any other question.
    /// This is the length-and-shape guard, not the injection one, but a chip
    /// sends what the reader saw on it: what draws nothing goes, as from an
    /// `AskLink`'s question (tag characters, the other invisible format
    /// characters and bidi controls, keeping the joiners and variation
    /// selectors where text puts them, and the recommended subdivision
    /// flags), from the text as written and again from the plain text, since
    /// an entity such as `&#x202E;` reads as the invisible it names.
    ///
    /// **Without what the reply's structure left in it.** A model that loses
    /// its place in the reply writes on past the question: the brackets that
    /// close the reply's fields, then a control token from its vocabulary
    /// (`「どの本が一番古いですか？」]}<ctrl46>}`, from the on-device model), or a
    /// Markdown code fence (`「どの本が一番古いですか？」]}```」`). So a chip is
    /// cut at its first such token, and then at the first `]` or `}` that
    /// closes nothing it opened with only the reply's structure after it, a
    /// fence included, or with a token written bare straight after it
    /// (`]}ctrl46`), whatever follows that. Where either cut, it loses the
    /// separators, the quote the reply closed its field with and a corner
    /// bracket the model closed it with instead, as in `ですか？」]}`
    /// (`withoutReplyResidue(_:)`).
    /// Both are read from the text's shape alone, so they hold in every
    /// script, Thai's questions with no mark at their end included (house
    /// rule 7): a chip opens what it closes, goes on past a bracket of its
    /// own, and keeps one inside a code span it closes. Cut from the text as
    /// written and again from the plain text, as what draws nothing is, since
    /// an entity can spell either. A chip with nothing left is none.
    ///
    /// The engine cleans every model answer's follow-ups, a domain's `refine`
    /// pass's included. A deterministic answer's are the domain's, and lose
    /// only their duplicates. A domain that builds an
    /// answer from model output of its own, as a `refine` pass does, cleans
    /// the follow-ups the engine's way with this: to tell whether a revision's
    /// survive before it chooses between them and the first answer's.
    public static func cleanedFollowUps(_ raw: [String]) -> [String] {
        AskReplyReader.chips(raw)
    }

    /// `chip` without what followed its question once the model lost its place
    /// in the reply (`cleanedFollowUps(_:)`), or as it is where nothing did:
    /// cut where the reply's structure begins
    /// (`whereTheReplysStructureBegins(in:finished:)`), then trimmed of what
    /// the cut left at its end: the space and the `,` or `:` between the
    /// reply's fields, the `"` that closed the reply's field
    /// (`closesTheRepliesField(_:)`), and a corner bracket that closed it in
    /// the quote's place (`closesACornerItNeverOpened(_:)`). A chip the cut
    /// didn't touch keeps them, as `…ですか？」` does: with nothing after it,
    /// nothing says that the reply's field closed there.
    static func withoutReplyResidue(_ chip: String) -> String {
        guard let cut = whereTheReplysStructureBegins(in: Substring(chip)) else { return chip }
        var kept = Substring(chip)[..<cut]
        func trimSeparators() {
            while let last = kept.last, last.isWhitespace || last == "," || last == ":" {
                kept.removeLast()
            }
        }
        trimSeparators()
        if closesTheRepliesField(kept) {
            kept.removeLast()
            trimSeparators()
        }
        if closesACornerItNeverOpened(kept) {
            kept.removeLast()
            trimSeparators()
        }
        return String(kept)
    }

    /// Where the reply's structure begins in `chip`, once the model lost its
    /// place in the reply and wrote on past its question, or nil where it
    /// doesn't:
    ///
    /// 1. At its first control token, in either form a model's vocabulary
    ///    writes one: `<ctrl46>`, `<|end|>`. Nothing a reader asks is spelled
    ///    so, and what follows one is the model's, not the question.
    /// 2. Else at the first `]` or `}` that closes no `[` or `{` before it in
    ///    the chip and is the reply's own fields closing, by what is around it:
    ///    - a corner bracket the chip never opened straight before it, as the
    ///      model closes the reply's field with one in the quote's place
    ///      (`ですか？」]}`, #158), whatever follows;
    ///    - past the brackets, quotes, separators and space after it, a
    ///      control token written bare (`]}ctrl46`, `runsIntoABareToken(_:)`)
    ///      or the backticks of a Markdown code fence (`]}``` ``` …`), as a
    ///      model writes one round the reply it took for a code block,
    ///      whatever follows either;
    ///    - in a finished chip, nothing after it but more of the reply's
    ///      structure: `]`, `}`, `"`, `,`, `:`, space, a run in angle
    ///      brackets, a token in a form step 1 doesn't know (`<end_of_turn>`),
    ///      and a fence with the rest of its line (`isReplyResidue(_:)`).
    ///
    ///    One the chip goes on past is the chip's, as in `(1969, 1975]?`, and
    ///    so is one inside a code span the chip closes, as in `` `]` ``, which
    ///    Markdown reads as text.
    ///
    /// **`finished` says whether the chip's end is its own.** A finished
    /// chip's is. A chip still streaming (`AskRunaway`) may yet go on past a
    /// bracket at its end, or close a code span it has opened, so there only
    /// a token, or a bracket with a stray corner before it or a bare token or
    /// a fence after it, outside any span still open, decides: each stays the
    /// reply's whatever is written after it, so the finished chip is cut
    /// where the streaming one was.
    ///
    /// Read from the text's shape alone, so it holds in every script, Thai's
    /// questions with no mark at their end included (house rule 7): a chip
    /// opens what it closes, goes on past a bracket of its own, and keeps one
    /// inside a code span it closes.
    static func whereTheReplysStructureBegins(in chip: Substring, finished: Bool = true) -> String.Index? {
        let token = chip.indices.first { isWhole(AskReplyResidue.bracketedToken(chip[$0...])) }
        let kept = chip[..<(token ?? chip.endIndex)]
        var squares = 0
        var braces = 0
        var corners = AskOpenCorners()
        // Whether the character before this one, past any `"`, is a corner
        // bracket that closed nothing the chip opened.
        var afterAStrayCorner = false
        var index = kept.startIndex
        while index < kept.endIndex {
            let character = kept[index]
            switch character {
            case "`":
                // A code span the chip closes is its text, as Markdown reads
                // it, so a bracket in it closes nothing of the reply's. A run
                // that closes nothing is text too, in a finished chip; a
                // streaming one may still close it, so nothing after it
                // decides.
                let run = kept[index...].prefix { $0 == "`" }
                let close = AskReplyResidue.endOfCodeSpan(openedBy: run, in: kept)
                if close == nil, !finished { return token }
                index = close ?? run.endIndex
                afterAStrayCorner = false
                continue
            case "[": squares += 1
            case "{": braces += 1
            case "]" where squares == 0, "}" where braces == 0:
                let tail = kept[index...]
                if afterAStrayCorner || runsIntoABareToken(tail) || runsIntoAFence(tail)
                    || (finished && isReplyResidue(tail)) {
                    return index
                }
            case "]": squares -= 1
            case "}": braces -= 1
            default: break
            }
            if character != "\"" { afterAStrayCorner = corners.closesNothing(character) }
            index = kept.index(after: index)
        }
        return token
    }

    /// Whether `tail`, from a `]` or `}` that closes nothing its chip opened,
    /// runs, past the brackets, quotes, separators and space straight after
    /// it, into the backticks of a Markdown code fence: three or more, as
    /// `AskReplyResidue.fence(_:)` opens one, whatever follows them.
    private static func runsIntoAFence(_ tail: Substring) -> Bool {
        let rest = tail.drop { "]}\",:".contains($0) || $0.isWhitespace }
        return rest.prefix { $0 == "`" }.count >= 3
    }

    /// Whether `tail`, from a `]` or `}` that closes nothing its chip opened,
    /// runs, past the brackets straight after it, into a control token
    /// written bare: `ctrl` and its number, as the on-device model writes one
    /// without its angle brackets (`]}ctrl46`). What follows one is the
    /// model's, as after a token in brackets, so what it wrote on past the
    /// reply needn't be the reply's structure: more text, or more tokens. Only
    /// there is `ctrl` a token: anywhere else, after a bracket the chip
    /// opened included, it is the chip's text.
    private static func runsIntoABareToken(_ tail: Substring) -> Bool {
        isWhole(AskReplyResidue.bareToken(tail.drop { $0 == "]" || $0 == "}" }))
    }

    /// Whether `match` is a whole piece of the reply's structure: a chip is
    /// finished, so one it ends part-way into is its text.
    private static func isWhole(_ match: AskReplyResidue.Match) -> Bool {
        if case .whole = match { true } else { false }
    }

    /// Whether `tail`, from a `]` or `}` that closes nothing its chip opened,
    /// holds only what the reply's structure writes after a field it closes:
    /// brackets, braces, the quotes and separators between its fields, space,
    /// a run in angle brackets (`AskReplyResidue.angleRun(_:)`), and a
    /// Markdown code fence, as a model writes one round the reply it took for
    /// a code block (`AskReplyResidue.fence(_:)`): a language tag
    /// (`]}```json`), or what the model wrote on after it (`]}```」`).
    private static func isReplyResidue(_ tail: Substring) -> Bool {
        var rest = tail
        while let next = rest.first {
            if "]}\",:".contains(next) || next.isWhitespace {
                rest = rest.dropFirst()
            } else if case .whole(let end) = AskReplyResidue.angleRun(rest) {
                rest = rest[end...]
            } else if case .whole(let end) = AskReplyResidue.fence(rest) {
                rest = rest[end...]
            } else {
                return false
            }
        }
        return true
    }

    /// Whether the `"` that `chip`, cut where the reply's structure began,
    /// ends with is the one that closed the reply's field: a quote the chip
    /// left unpaired, or one straight after the mark that ends its question
    /// in any script (`?`, `？`, `。`, `؟`: Unicode's sentence terminals).
    /// One paired with an earlier quote and after a letter is the chip's own,
    /// as in `Tell me about "Rumours"`, and an inch mark further in is never
    /// the last character, as in `12" singles?"`.
    ///
    /// Given up: a chip that ends with its own quoted text, closed by a
    /// sentence mark inside the quote (`Have you read "Is It Dune?"`, `Tell me
    /// about "U.S."`), loses its closing quote when the reply's structure
    /// followed it, since nothing in the text tells that quote from the
    /// reply's.
    private static func closesTheRepliesField(_ chip: Substring) -> Bool {
        guard chip.last == "\"" else { return false }
        let endsAQuestion = chip.dropLast().last.map(isSentenceMark) == true
        return endsAQuestion || chip.count(where: { $0 == "\"" }) % 2 == 1
    }

    /// Whether the corner bracket that `chip`, cut where the reply's structure
    /// began, ends with closes nothing the chip opened, and so closed the
    /// reply's field in the quote's place (`ですか？」]}`), as `AskOpenCorners`
    /// reads one. One that closes a quote the chip opened is the chip's, as in
    /// `「どの本が一番古いですか？」`.
    private static func closesACornerItNeverOpened(_ chip: Substring) -> Bool {
        var corners = AskOpenCorners()
        var closesNothing = false
        for character in chip {
            closesNothing = corners.closesNothing(character)
        }
        return closesNothing
    }

    /// A domain's own follow-ups, as given but for the empty and the
    /// repeated: a chip's text is its id in the chip row, so two the same
    /// would collide there. Compared trimmed and blind to case, as
    /// `cleanedFollowUps(_:)` compares its plain text. Nothing else is cut or
    /// made plain: the domain wrote these, not a model.
    static func dedupedFollowUps(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        return raw.compactMap { candidate in
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { return nil }
            return trimmed
        }
    }

    // MARK: - Tiles

    /// The most tiles an answer shows. With the model asking for every match,
    /// a turn that read Private Cloud Compute's default 40 rows
    /// (`AskDomain.rowLimit(for:)`) would otherwise put a wall of tiles under
    /// a one-line answer. The engine cuts every answer's tiles to it, a
    /// deterministic answer's and a refine pass's included, and the reply
    /// schema bounds the model's tile list at it (`AskTileCap`).
    public static var maxTiles: Int { AskTileCap.maximum }

    /// A title shorter than this is only a mention as a whole word: "It" is
    /// inside "with", "Go" inside "Gloomhaven". Longer titles are unlikely
    /// enough inside other words that a plain substring is the better trade:
    /// the answer may inflect them, or make them possessive.
    ///
    /// A word ends where the next letter belongs to a script that sets words
    /// apart with spaces. Chinese, Japanese, Thai, Lao, Khmer and Burmese
    /// write the next word straight on, and Korean, which spaces its words,
    /// writes a particle straight onto one ("토지를"), so beside a letter of
    /// any of them a short title is a word, and 三体 is named in "三体是…" as
    /// "Go" is in "play Go tonight".
    public static var wholeWordBelow: Int { 4 }

    /// The fewest characters a title cut short keeps for a name or a mention
    /// ending in the cut's ellipsis to count as that title.
    ///
    /// A tool clamps the titles it shows (`AskPrompt.clamp(_:_:)`), and the
    /// model names a row whose title the clamp cut as it was shown: its first
    /// characters, then an ellipsis (`AskPrompt.cutMark`), which the model may
    /// retype as three periods. So a name or a mention that ends in one names
    /// the row whose title, as shown or as stored (`needles(for:)`), opens
    /// with what comes before it and goes on past it, unless a row's whole
    /// title is what comes before it: then it names that row.
    ///
    /// Shorter than this, what comes before an ellipsis can be the model
    /// trailing off after a word or three, and a word can open a title: "You
    /// could play…" opens Playing the Angel, and a tile named "The B…" opens
    /// every band whose name starts so. `wholeWordBelow`, the floor for a
    /// title inside other text, lets both through. A clamp's cut is as long as
    /// the tool's limit, 60 characters at `AskPrompt.shortClamp`, so only a
    /// tool that clamps titles to fewer than this shows the model a cut that
    /// names no row.
    static var cutTitleFloor: Int { 16 }

    /// The rows in `matches` whose title the prose names, in the order it
    /// names them.
    public var mentioned: [Row] {
        Self.mentioned(in: text, among: matches)
    }

    /// The rows to show with the answer outside the thread: on an App Intent's
    /// card, as `AskAnswerSnippet` does, and as the value the intent hands
    /// to the next step of a shortcut.
    ///
    /// The answer's `tiles` or, where it has none, the rows its words name
    /// (`mentioned`), as for an answer cut short before it chose any and one
    /// the domain gave without choosing.
    ///
    /// **Never the rows a count or a total names.** Its number is the answer,
    /// and three covers under "You own 40 books" read as the three you own.
    /// The question's kind says so (`AskQuestionKind.count`, `totalValue`), in
    /// every language. Tiles a domain chose for a count of its own are shown.
    public var snippetRows: [Row] {
        guard tiles.isEmpty else { return tiles }
        return questionKind?.isNumber == true ? [] : mentioned
    }

    static func mentioned(in text: String, among rows: [Row], locale: Locale = .current) -> [Row] {
        // The prose's punctuation is made plain once, not once per row. The
        // engine asks this of every streamed snapshot of a follow-up until one
        // names a row, against up to `AskCollector.maxThreadRows` rows, so once
        // per row would rework the whole answer two hundred times a snapshot.
        firstOwnPlaces(
            of: namedRows(inPlain: plainPunctuation(text), among: rows, by: AskTitleComparison(locale))
        ).map(\.row)
    }

    /// Where the prose names each row it names (`mentioned`'s rules): the
    /// first place it names the row outside every longer title it names, in
    /// the order of those places, as offsets of the characters of `text`
    /// itself, so a caller can slice the text it passed. An answer's prose
    /// links each row there (AskUI's `AskProseLinks`), over the text it draws.
    ///
    /// A place that runs on through an ellipsis, a title cut short, takes the
    /// ellipsis with it. Two rows of one title are named at one place, and
    /// both are listed there.
    ///
    /// **`whileWriting` keeps only what no later text can change.** A place
    /// at the very end of a stream may be the start of a longer name, and a
    /// longer title read alongside may still be written around it ("Charcoal
    /// Black", then "Charcoal Black Jeans"). So while the prose is still
    /// arriving, a place counts only once the text runs on past it, by a
    /// character at least and, where another row's title holds this one's,
    /// by as much as that title and a cut's ellipsis could still take
    /// (`settles(_:named:inPlain:among:by:)`).
    ///
    /// Empty when the matching's copy of the text (`plainPunctuation`) can't
    /// be lined up with the text character by character: nothing is linked
    /// rather than something at the wrong place.
    package static func mentionSpans(
        in text: String, among rows: [Row], whileWriting: Bool = false
    ) -> [(row: Row, characters: Range<Int>)] {
        guard !rows.isEmpty, !text.isEmpty else { return [] }
        let haystack = plainPunctuation(text)
        guard let widths = AskPlainWidths(text, plain: haystack) else { return [] }
        let comparison = AskTitleComparison(.current)
        var places = firstOwnPlaces(of: namedRows(inPlain: haystack, among: rows, by: comparison))
        if whileWriting {
            places = places.filter { settles($0.place, named: $0.row, inPlain: haystack, among: rows, by: comparison) }
        }
        return places.compactMap { entry in
            widths.characters(of: entry.place.range, in: haystack).map { (entry.row, $0) }
        }
    }

    /// Whether a place, named while the prose is still arriving, has text
    /// enough after it that no later text can change it: a character at
    /// least, so a name at the end is whole and a short title a whole word
    /// (`wholeWordBelow`), as the engine reads a partial
    /// (`AskVerdict.latches`); and, for each other row whose title holds
    /// this one's, as much past the place's start as that title runs, and a
    /// cut's space and ellipsis past it, since only a place that long could
    /// still come to hold it.
    private static func settles(
        _ place: Place, named row: Row, inPlain haystack: String, among rows: [Row], by comparison: AskTitleComparison
    ) -> Bool {
        let start = haystack.distance(from: haystack.startIndex, to: place.range.lowerBound)
        let end = haystack.distance(from: haystack.startIndex, to: place.range.upperBound)
        let written = haystack.count
        guard end < written else { return false }
        let forms = needles(for: row.displayTitle)
        let reach = rows.reduce(0) { longest, other in
            guard other.id != row.id else { return longest }
            let holding = needles(for: other.displayTitle).filter { title in
                title.count > forms.map(\.count).min() ?? 0
                    && forms.contains { firstMention(of: $0, inPlain: title, by: comparison) != nil }
            }
            return max(longest, holding.map(\.count).max() ?? 0)
        }
        guard reach > 0 else { return true }
        return written - start > reach + 1 + plainCutMark.count
    }

    /// Each row the prose, its punctuation made plain, names, with every
    /// place it names it: among `rows`, then among `earlier`, the rows only
    /// an earlier turn read.
    private static func namedRows(
        inPlain haystack: String, among rows: [Row], then earlier: [Row] = [], by comparison: AskTitleComparison
    ) -> [(row: Row, places: [Place])] {
        let cuts = cutMarks(inPlain: haystack)
        func named(_ rows: [Row], isEarlier: Bool) -> [(row: Row, places: [Place])] {
            rows.compactMap { row in
                var places = places(of: row.displayTitle, inPlain: haystack, cuts: cuts, by: comparison)
                for index in places.indices { places[index].isEarlier = isEarlier }
                return places.isEmpty ? nil : (row, places)
            }
        }
        return named(rows, isEarlier: false) + named(earlier, isEarlier: true)
    }

    /// Each of `named` with the first place the prose names it outside every
    /// longer title it names, in the order of those places.
    private static func firstOwnPlaces(of named: [(row: Row, places: [Place])]) -> [(row: Row, place: Place)] {
        // A title inside a longer one the prose names is that one's mention:
        // "Aliens" does not also name Alien, nor "Dune Messiah" Dune, nor a
        // title cut short ("Dune: The Machine Crusade and the Butlerian…") the
        // Dune it opens with, unless all that comes before the ellipsis is
        // that title ("Mission: Impossible…"). The shorter title counts only
        // where the prose names it outside every longer title it names: at a
        // place no other row's place holds (`Place.holds(_:)`). Only the rows already named
        // are compared, so the cost is the few titles an answer names, never
        // every row read.
        var kept: [(row: Row, place: Place)] = []
        for (index, entry) in named.enumerated() {
            let own = entry.places.first { place in
                !named.indices.contains { other in
                    other != index && named[other].places.contains { $0.holds(place) }
                }
            }
            if let own { kept.append((entry.row, own)) }
        }
        return kept.sorted { $0.place.range.lowerBound < $1.place.range.lowerBound }
    }

    /// Where the prose, its punctuation made plain, names a title, and
    /// whether it names it cut short: then `stemEnd` is where the text
    /// before the ellipsis ends, short of any spaces before it, and the
    /// place runs on through the ellipsis.
    private struct Place {
        let range: Range<String.Index>
        var stemEnd: String.Index?
        /// Whether only an earlier turn read the row it names.
        var isEarlier = false

        var isCut: Bool { stemEnd != nil }

        /// Whether this place, another row's, is where `place` is named.
        ///
        /// - A title whole where the stem of a cut stands, from its start to
        ///   its stem's end, is the place's: the model trailed off after the
        ///   title, as in "…and Mission: Impossible…", far oftener than a
        ///   tool's limit lands on the end of another row's whole title. It
        ///   holds the cut, and the cut doesn't hold it.
        /// - Otherwise a place holds one it takes in and runs further than,
        ///   or the same place with the title whole where `place` is cut: a
        ///   title that ends in an ellipsis is that title, not the start of a
        ///   longer one.
        /// - Where the same words, cut or whole alike, name a row of this turn
        ///   and one only an earlier turn read, this turn's holds the other.
        func holds(_ place: Place) -> Bool {
            if place.isWholeTitle(atTheStemOf: self) { return false }
            if isWholeTitle(atTheStemOf: place) { return true }
            guard range.lowerBound <= place.range.lowerBound, place.range.upperBound <= range.upperBound else { return false }
            guard range == place.range else { return true }
            return isCut == place.isCut ? place.isEarlier && !isEarlier : place.isCut
        }

        /// Whether this is a whole title that runs from where `cut` starts to
        /// its stem's end.
        private func isWholeTitle(atTheStemOf cut: Place) -> Bool {
            guard !isCut, let stemEnd = cut.stemEnd else { return false }
            return range.lowerBound == cut.range.lowerBound && range.upperBound == stemEnd
        }
    }

    /// Every place the prose, its punctuation made plain, names a title, in
    /// order: whole in any of its forms (`needles(for:)`), or cut short
    /// before one of the prose's ellipses (`cutMentions(of:at:inPlain:by:)`).
    private static func places(
        of title: String, inPlain haystack: String, cuts: [CutMark], by comparison: AskTitleComparison
    ) -> [Place] {
        let forms = needles(for: title)
        var places: [Place] = []
        for form in forms {
            places += mentions(of: form, inPlain: haystack, by: comparison).map { Place(range: $0) }
            if !cuts.isEmpty { places += cutMentions(of: form, at: cuts, inPlain: haystack, by: comparison) }
        }
        return places.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// The tiles a turn shows, from what the model returned: the things its
    /// prose names, so the pictures say what the words over them do. In this
    /// order:
    /// 1. **A count or a total: none.** The number is the answer.
    /// 2. **A superlative whose prose names a row**: the rows named by the end
    ///    of the sentence that names the first. A tie named together keeps
    ///    both, and a runner-up in a later sentence gets no tile. It comes
    ///    before the whole set, which the model can ask for with the rows it
    ///    ranked: "**Catan** is the oldest" stood over all three games.
    /// 3. **The whole set** (`showsEveryMatch`): every row this turn read, in
    ///    reading order. That is a decision a small model gets right where a
    ///    list of nine exact titles is one it shortens.
    /// 4. **Otherwise the rows the list and the prose share**, in the list's
    ///    order. The on-device model names the right row and then lists every
    ///    row it read, so a row it only listed gets no tile, nor does one the
    ///    prose only contrasts. Where the two share none, the list: prose in
    ///    another language can translate a title, and the list is asked for
    ///    the exact one. Where no title resolves, the rows the prose names.
    ///
    /// Of a host's 45 recorded on-device answers (2026-12-13), this showed the
    /// right tiles on 39, where the model's list, with none for a yes-or-no,
    /// did on 31.
    ///
    /// **Never every row read, by default.** The rows a turn read are its
    /// grounding, not its answer, and an answer that chose to show nothing
    /// shows nothing.
    ///
    /// This turn's rows are `turnMatches`, or `matches` when that is empty,
    /// and they are what `showsEveryMatch` shows. Titles and prose are read
    /// against them first and `matches` second, so given earlier turns' rows
    /// as `matches`, a follow-up can show a row an earlier turn read without
    /// the whole thread's history standing under every answer. The engine
    /// passes the rows its session has read (`AskCollector.rows`) as
    /// `matches` and this turn's (`AskCollector.turnRows`) as `turnMatches`.
    ///
    /// A turn that read nothing, such as a follow-up answered from the
    /// thread, found no set to show whole: the engine passes it
    /// `showsEveryMatch` false whatever the model said, so its tiles are the
    /// rows it named, and never every row the thread has read.
    ///
    /// Public for a domain's refine pass (`AskDomain.refine`), which builds its
    /// own answer from what the model returned and resolves its tiles the way
    /// the engine resolves the first pass's.
    ///
    /// - Parameters:
    ///   - names: The titles the model chose, in its order.
    ///   - kind: The question's kind, normalized to the domain's vocabulary.
    ///     A refine pass passes the first answer's `questionKind`. Nil, the
    ///     default, is judged by the list and the prose alone. A domain whose
    ///     `questionKinds` leaves `superlative` out never has one here: its
    ///     superlatives arrive as picks, or as `other`.
    ///   - showsEveryMatch: Whether the model said the answer is the whole set
    ///     the turn found.
    ///   - text: The answer's prose.
    ///   - matches: The rows to resolve against after this turn's own.
    ///   - turnMatches: This turn's rows, or none to read `matches` as them.
    /// - Returns: At most `maxTiles` rows, each one a row given here.
    public static func tiles(
        named names: [String],
        for kind: AskQuestionKind? = nil,
        showsEveryMatch: Bool = false,
        text: String,
        matches: [Row],
        turnMatches: [Row] = []
    ) -> [Row] {
        guard kind?.isNumber != true else { return [] }
        let turn = turnMatches.isEmpty ? matches : turnMatches
        let showsTurn = showsEveryMatch && !turn.isEmpty
        if showsTurn, kind != .superlative { return Array(turn.prefix(maxTiles)) }
        let prose = plainPunctuation(text)
        let turnIDs = Set(turn.map(\.id))
        let named = namedRows(
            inPlain: prose, among: turn, then: matches.filter { !turnIDs.contains($0.id) }, by: AskTitleComparison(.current)
        )
        let said = firstOwnPlaces(of: named)
        if kind == .superlative, let first = said.first {
            let end = sentenceEnd(past: first.place, among: named.flatMap(\.places), inPlain: prose)
            // Two rows of one title share its place: the first read, as of a listed title.
            var places = Set<Range<String.Index>>()
            return said.prefix { $0.place.range.lowerBound < end }
                .filter { places.insert($0.place.range).inserted }
                .prefix(maxTiles).map(\.row)
        }
        if showsTurn { return Array(turn.prefix(maxTiles)) }
        let listed = resolve(names, in: turn, then: matches)
        guard !listed.isEmpty else { return said.prefix(maxTiles).map(\.row) }
        let saidIDs = Set(said.map(\.row.id))
        let shared = listed.filter { saidIDs.contains($0.id) }
        return Array((shared.isEmpty ? listed : shared).prefix(maxTiles))
    }

    /// Where the sentence that names a title ends: the first end Foundation's
    /// sentence enumeration gives past it, by Unicode's rules, so `。` ends
    /// one and no locale changes the answer.
    ///
    /// **A mark inside a title is the title's, and ends no sentence.** The
    /// enumeration breaks after the "Dr." of Dr. No and after Help! in "Help!
    /// and Rubber Soul", so an end that is a mark of one of `titles` is passed
    /// over, on to the end of the sentence that title finishes in, and a tie
    /// named after it is kept. Only the last mark of a title that ends in one
    /// can end the sentence too, and does where the next one starts straight
    /// after it: a space and a capital letter, past the asterisks and the
    /// quotes round either.
    private static func sentenceEnd(past title: Place, among titles: [Place], inPlain prose: String) -> String.Index {
        var title = title.range
        while true {
            let rest = prose[title.upperBound...]
            if let last = prose[title].last, isSentenceMark(last),
               rest.prefixMatch(of: /[*_"'\p{Pe}\p{Pf}]*\s+[*_"'\p{Pi}]*\p{Lu}/) != nil { return title.upperBound }
            var end = prose.endIndex
            prose.enumerateSubstrings(
                in: title.upperBound..., options: [.bySentences, .substringNotRequired]
            ) { _, _, sentence, stop in
                end = sentence.upperBound
                stop = true
            }
            guard let mark = prose[title.upperBound..<end].lastIndex(where: isSentenceMark),
                  let next = titles.map(\.range).filter({ $0.contains(mark) }).max(by: { $0.upperBound < $1.upperBound })
            else { return end }
            title = next
        }
    }

    /// Whether a sentence can end in `character`, in any script.
    private static func isSentenceMark(_ character: Character) -> Bool {
        character.unicodeScalars.last?.properties.isSentenceTerminal == true
    }

    /// Resolve the model's tile titles to rows: an exact title first, in
    /// `turn` and then in `thread`, then the title before a name's ellipsis,
    /// then a title cut short, and only then a near one, each in the same
    /// order. A near match is for a model that
    /// paraphrased; when the title it wrote is a row, that row is the one it
    /// meant, so "Aliens" is never Alien for having been read first, nor
    /// "Dune" Dune Messiah. A title that resolves to nothing is dropped: a
    /// tile must be a row the thread actually read.
    ///
    /// **A title cut short, after an exact one and before a near one.** A
    /// name that ends in an ellipsis, as the clamp ends a title it cut, names
    /// the row whose title opens with what comes before it and goes on past
    /// it (`cutTitleFloor`), in `turn` and then in `thread`. After an exact
    /// one, so a title that itself ends in an ellipsis is still that title.
    /// After the row whose whole title is what comes before the ellipsis,
    /// too, so "Mission: Impossible…" is Mission: Impossible and not
    /// Mission: Impossible – Fallout: a model trails off after a title that
    /// opens a longer one, as a series' titles do, far oftener than a tool's
    /// limit lands on the end of another row's whole title. Before a near
    /// match, since a shorter row inside the cut's text is a near match to
    /// every cut of a longer one. Titles that open with the same characters
    /// were shown cut there alike, so a cut name is the first of them read,
    /// this turn's before the thread's.
    ///
    /// **The nearest near match, not the first.** Of the rows a paraphrase
    /// matches, the one sharing the most of it wins: the length of whichever
    /// of the two titles sits inside the other, and reading order only between
    /// equals. So "Blue Oxford" is Blue Oxford Shirt, which holds all of it,
    /// and not Blue, read first, which holds four letters of it.
    static func resolve(
        _ names: [String], in turn: [Row], then thread: [Row], locale: Locale = .current
    ) -> [Row] {
        let comparison = AskTitleComparison(locale)
        var picked: [Row] = []
        var seen = Set<Row.ID>()
        for raw in names {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            func firstExact(in rows: [Row]) -> Row? {
                rows.first { !seen.contains($0.id) && isTitle($0.displayTitle, named: name, by: comparison) }
            }
            let cut = cutTitle(in: name)
            func firstOnTheStem(in rows: [Row]) -> Row? {
                guard let cut else { return nil }
                return rows.first { !seen.contains($0.id) && isTitle($0.displayTitle, named: String(cut), by: comparison) }
            }
            func firstCut(in rows: [Row]) -> Row? {
                guard let cut else { return nil }
                return rows.first { !seen.contains($0.id) && needles(for: $0.displayTitle).contains { opens($0, with: cut, by: comparison) } }
            }
            func nearest(in rows: [Row]) -> Row? {
                var best: (row: Row, overlap: Int)?
                for row in rows where !seen.contains(row.id) {
                    guard let overlap = nearOverlap(row.displayTitle, name: name, by: comparison), overlap > (best?.overlap ?? 0) else { continue }
                    best = (row, overlap)
                }
                return best?.row
            }
            let hit = firstExact(in: turn) ?? firstExact(in: thread)
                ?? firstOnTheStem(in: turn) ?? firstOnTheStem(in: thread)
                ?? firstCut(in: turn) ?? firstCut(in: thread)
                ?? nearest(in: turn) ?? nearest(in: thread)
            guard let hit else { continue }
            seen.insert(hit.id)
            picked.append(hit)
        }
        return picked
    }

    /// The same title once both are trimmed and their punctuation is made
    /// plain (`plainPunctuation`), and blind to case and diacritics, with the
    /// title read as stored or as a tool's clamp showed it (`needles(for:)`).
    /// The exact half of tile resolution, and what `AskEval` counts as a
    /// title the turn read.
    static func titleEquals(_ title: String, name: String, locale: Locale = .current) -> Bool {
        isTitle(title, named: name, by: AskTitleComparison(locale))
    }

    private static func isTitle(_ title: String, named name: String, by comparison: AskTitleComparison) -> Bool {
        let name = needle(for: name)
        return needles(for: title).contains { comparison.equals($0, name) }
    }

    /// How much of the model's `name` a row titled `title` shares as a near
    /// match, or nil for none: equal by `titleEquals`, or one inside the
    /// other when the shorter side is long enough not to be a stray word, and
    /// the length of that shorter side. The title is read in each of its
    /// forms (`needles(for:)`), and the nearest of them counts.
    private static func nearOverlap(_ title: String, name: String, by comparison: AskTitleComparison) -> Int? {
        let name = needle(for: name)
        guard !name.isEmpty else { return nil }
        let overlaps = needles(for: title).compactMap { title -> Int? in
            let shorter = min(title.count, name.count)
            if comparison.equals(title, name) { return shorter }
            guard shorter >= wholeWordBelow else { return nil }
            let inside = firstMention(of: title, inPlain: name, by: comparison) != nil
                || firstMention(of: name, inPlain: title, by: comparison) != nil
            return inside ? shorter : nil
        }
        return overlaps.max()
    }

    /// Where `title` is named in `text`, if it is: case- and
    /// diacritic-insensitive, over both strings with their typographic
    /// punctuation made plain, so a title stored with three periods or a
    /// straight apostrophe is found in prose the model wrote with an ellipsis
    /// or a curly one, and with the title read as stored or as a tool's
    /// clamp showed it (`needles(for:)`), whole or cut short before an
    /// ellipsis (`cutTitleFloor`): the first place it is named. The range
    /// indexes the text with its punctuation made plain (`plainPunctuation`),
    /// not the original; callers use it only to order mentions, never to
    /// slice the original. A place to slice is `mentionSpans`'s, in the
    /// text's own characters.
    static func mention(of title: String, in text: String, locale: Locale = .current) -> Range<String.Index>? {
        let haystack = plainPunctuation(text)
        return places(
            of: title, inPlain: haystack, cuts: cutMarks(inPlain: haystack), by: AskTitleComparison(locale)
        ).first?.range
    }

    /// The first place a needle is named in prose whose punctuation is
    /// already plain.
    private static func firstMention(
        of needle: String, inPlain haystack: String, by comparison: AskTitleComparison
    ) -> Range<String.Index>? {
        var places = mentions(of: needle, inPlain: haystack, by: comparison).makeIterator()
        return places.next()
    }

    /// Every place a title is named in prose, both with their punctuation
    /// made plain, in order and lazily, so a caller that wants only the first
    /// scans no further. A title shorter than `wholeWordBelow` counts only as
    /// a whole word, and one with a number at an end only with all of that number
    /// (`AskMatching.cutsANumber(_:in:)`).
    private static func mentions(
        of needle: String, inPlain haystack: String, by comparison: AskTitleComparison
    ) -> UnfoldSequence<Range<String.Index>, String.Index> {
        sequence(state: haystack.startIndex) { start in
            guard !needle.isEmpty else { return nil }
            while start < haystack.endIndex,
                  let range = comparison.range(of: needle, in: haystack, within: start..<haystack.endIndex) {
                start = range.upperBound
                guard !AskMatching.cutsANumber(range, in: haystack) else { continue }
                if needle.count >= wholeWordBelow || isWholeWord(range, in: haystack) { return range }
            }
            return nil
        }
    }

    /// Where an ellipsis stands in prose whose punctuation is plain: the
    /// ellipsis, and where the text before it ends, short of any spaces
    /// between them, as the clamp leaves one when it cuts after a space.
    private struct CutMark {
        let end: String.Index
        let mark: Range<String.Index>
    }

    /// The clamp's ellipsis (`AskPrompt.cutMark`) as matching reads it, its
    /// punctuation made plain: three periods.
    private static var plainCutMark: String { plainPunctuation(String(AskPrompt.cutMark)) }

    /// Every ellipsis in the prose, in order. None in most answers, which
    /// then cost the mention scan nothing more.
    private static func cutMarks(inPlain haystack: String) -> [CutMark] {
        var marks: [CutMark] = []
        var start = haystack.startIndex
        while let mark = haystack.range(of: plainCutMark, options: .literal, range: start..<haystack.endIndex) {
            var end = mark.lowerBound
            while end > haystack.startIndex, haystack[haystack.index(before: end)].isWhitespace,
                  !haystack[haystack.index(before: end)].isNewline {
                end = haystack.index(before: end)
            }
            marks.append(CutMark(end: end, mark: mark))
            start = mark.upperBound
        }
        return marks
    }

    /// Where the prose names a title cut short, one of the title's forms
    /// `needle`: before an ellipsis, the text from a word's start that opens
    /// the title and stops short of its end, `cutTitleFloor` characters or
    /// more, counting any spaces before the ellipsis as a name's cut counts
    /// them (`cutTitle(in:)`). The place runs to the ellipsis's end, from the
    /// earliest start each ellipsis allows.
    private static func cutMentions(
        of needle: String, at cuts: [CutMark], inPlain haystack: String, by comparison: AskTitleComparison
    ) -> [Place] {
        guard needle.count > cutTitleFloor else { return [] }
        let head = String(needle.prefix(cutTitleFloor))
        return cuts.compactMap { cut in
            // A cut opens the title, so it can't run far past the title's
            // length: twice that, for the case-blind comparison's leeway.
            let reach = haystack.index(cut.end, offsetBy: -2 * needle.count, limitedBy: haystack.startIndex)
                ?? haystack.startIndex
            var earliest: String.Index?
            // To the ellipsis, not to `end`: a cut just past a space keeps
            // it, so the title's opening can run into the spaces.
            var searchEnd = cut.mark.lowerBound
            while reach < searchEnd,
                  let found = comparison.range(of: head, in: haystack, .backwards, within: reach..<searchEnd) {
                let before = found.lowerBound == haystack.startIndex ? nil : haystack[haystack.index(before: found.lowerBound)]
                if !continuesAWord(before), opens(needle, with: haystack[found.lowerBound..<cut.end], by: comparison) {
                    earliest = found.lowerBound
                }
                searchEnd = haystack.index(before: found.upperBound)
            }
            return earliest.map { Place(range: $0..<cut.mark.upperBound, stemEnd: cut.end) }
        }
    }

    /// What comes before the ellipsis a name ends in, without the spaces
    /// before it, when it is long enough to be a title cut short
    /// (`cutTitleFloor`), or nil. Counted with those spaces, as the clamp's
    /// limit counts a cut that falls just past one.
    private static func cutTitle(in name: String) -> Substring? {
        let name = needle(for: name)
        guard name.hasSuffix(plainCutMark) else { return nil }
        var kept = name.dropLast(plainCutMark.count)
        guard kept.count >= cutTitleFloor else { return nil }
        while let last = kept.last, last.isWhitespace { kept.removeLast() }
        return kept
    }

    /// Whether `cut` opens the title form `needle` and stops short of its
    /// end, blind to case and diacritics.
    private static func opens(_ needle: String, with cut: some StringProtocol, by comparison: AskTitleComparison) -> Bool {
        guard let range = comparison.range(of: cut, in: needle, .anchored) else { return false }
        return range.upperBound < needle.endIndex
    }

    /// The model's name for a row as the matching reads it: trimmed,
    /// punctuation made plain.
    private static func needle(for name: String) -> String {
        plainPunctuation(name.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// A row's title in each form the model may name it by, as the matching
    /// reads them (`needle(for:)`): as a tool's clamp showed it, which is how
    /// the model saw it in tool output, a recap or a referent
    /// (`AskPrompt.shownWhole(_:)`: brackets swapped, tabs and line breaks
    /// made spaces, invisible and control characters dropped, straight
    /// quotes turned to double primes); and as stored, which the model can
    /// know from elsewhere in the turn, such as the question. One form where
    /// the two agree, and none that is empty.
    ///
    /// Read once a title, not once a call (`AskTitleForms`): the mention scan
    /// reads every row the thread has read on every streamed snapshot of a
    /// follow-up, and the clamp's reading is several passes over each title.
    private static func needles(for title: String) -> [String] {
        AskTitleForms.forms(of: title) { title in
            let stored = needle(for: title)
            let shown = needle(for: AskPrompt.shownWhole(title))
            return [shown, stored].reduce(into: []) { forms, form in
                if !form.isEmpty, !forms.contains(form) { forms.append(form) }
            }
        }
    }

    /// The typographic variants a model writes and a catalog stores
    /// interchangeably, replaced with their plain forms. Applied to both sides
    /// of a mention, so which form either side used stops mattering.
    ///
    /// The double prime (`″`) is a straight double quote as the model reads
    /// one: `AskPrompt.sanitizeForFence`, which every fenced path runs, swaps
    /// each for it, so an answer that copies `7″` still names the row titled
    /// `7"`.
    static func plainPunctuation(_ text: String) -> String {
        // Most titles have none, and a lookup makes each of thousands plain.
        guard text.unicodeScalars.contains(where: { (0x2013...0x2033).contains($0.value) }) else { return text }
        var out = text
        for (fancy, plain) in [("…", "..."), ("’", "'"), ("‘", "'"), ("“", "\""), ("”", "\""), ("″", "\""), ("—", "-"), ("–", "-")] {
            out = out.replacingOccurrences(of: fancy, with: plain)
        }
        return out
    }

    /// Whether the text on both sides of `range` ends a word there: no
    /// letter, or a letter of a script that writes its words without spaces
    /// (`wholeWordBelow`).
    private static func isWholeWord(_ range: Range<String.Index>, in text: String) -> Bool {
        let before = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
        let after = range.upperBound == text.endIndex ? nil : text[range.upperBound]
        return !continuesAWord(before) && !continuesAWord(after)
    }

    private static func continuesAWord(_ neighbour: Character?) -> Bool {
        guard let neighbour, neighbour.isLetter else { return false }
        return !AskScripts.writesWordsWithoutSpaces(neighbour)
    }
}

/// The most tiles an answer shows (`AskAnswer.maxTiles`), in a home no
/// generic parameter hides, so the bound the reply schema puts on the model's
/// tile list (`AskReply.tiles`) and the cut `AskAnswer` makes after generation
/// read one number and can't drift. Outside the Foundation Models gate, since
/// `AskAnswer` compiles on tvOS too.
nonisolated enum AskTileCap {
    /// The most tiles: 24.
    static let maximum = 24
}

/// Counts the rows a read leaves out of their answers (`AskAnswer`'s
/// `salvagedRows`), handed to the decoder in its `userInfo` by a read that
/// logs them (`AskThreadStore.decodeEntries(from:)`).
///
/// A row a host's type has evolved past costs its answer that row and never
/// the turn, so nothing else would say it went: a migration gone wrong would
/// take every saved tile, and the next save would write the answers back
/// without them.
nonisolated final class AskDroppedRows: Sendable {
    /// Where a decoder's `userInfo` holds one. Optional only because
    /// `CodingUserInfoKey`'s initializer is.
    static let key = CodingUserInfoKey(rawValue: "AskKit.droppedRows")

    private let count = Mutex(0)

    /// How many rows were left out.
    var total: Int { count.withLock { $0 } }

    func add(_ rows: Int) {
        count.withLock { $0 += rows }
    }
}

/// The forms of the titles read lately, as tile and mention matching read
/// them (`AskAnswer`'s `needles(for:)`), so each title is read once rather
/// than on every streamed snapshot that is scanned for it. What a title's
/// forms are depends on the title alone.
///
/// Emptied whole once it holds `capacity` titles: four times
/// `AskCollector.maxThreadRows` (200), the most a scan reads at once, so a
/// thread's rows stay in it while a long-lived process can't grow it without
/// bound. A number rather than that constant: this file builds on every
/// platform, and `AskCollector` only where Foundation Models runs.
nonisolated enum AskTitleForms {
    static var capacity: Int { 800 }

    private static let known = Mutex<[String: [String]]>([:])

    /// `title`'s forms, made by `make` the first time it is asked for.
    static func forms(of title: String, making make: (String) -> [String]) -> [String] {
        if let forms = known.withLock({ $0[title] }) { return forms }
        let forms = make(title)
        known.withLock { known in
            if known.count >= capacity { known.removeAll(keepingCapacity: true) }
            known[title] = forms
        }
        return forms
    }
}

/// How the matching's copy of a text, its punctuation made plain
/// (`AskAnswer.plainPunctuation`), lines up with the text, character by
/// character: each of the text's characters is one of the copy's, but an
/// ellipsis, which is three periods there. So a place found in the copy can
/// be named in the text's own characters.
nonisolated struct AskPlainWidths {
    /// Where each of the text's characters starts in the copy, and, last,
    /// the copy's length.
    private let starts: [Int]

    /// Nil when the copy isn't the text with each ellipsis made three
    /// characters and every other character one: `plainPunctuation` replaces
    /// strings, not characters, and a mark that joins an ellipsis or a curly
    /// quote to the character beside it could make the two disagree.
    init?(_ text: String, plain: String) {
        var starts: [Int] = []
        starts.reserveCapacity(text.count + 1)
        var offset = 0
        for character in text {
            starts.append(offset)
            offset += character == "…" ? 3 : 1
        }
        starts.append(offset)
        guard offset == plain.count else { return nil }
        self.starts = starts
    }

    /// The characters of the text a range of the copy covers, widened to whole
    /// characters at both ends: an ellipsis is linked whole or not at all.
    func characters(of range: Range<String.Index>, in plain: String) -> Range<Int>? {
        let lower = plain.distance(from: plain.startIndex, to: range.lowerBound)
        var upper = plain.distance(from: plain.startIndex, to: range.upperBound)
        // An end inside a character, as a case-blind match can leave one,
        // counts the character it is inside.
        if upper < plain.count, plain.index(plain.startIndex, offsetBy: upper) < range.upperBound { upper += 1 }
        guard lower < upper, upper <= starts[starts.count - 1] else { return nil }
        // The last character starting at or before `lower`, and the first
        // whose start is at or past `upper`.
        let first = starts.lastIndex { $0 <= lower } ?? 0
        let last = starts.firstIndex { $0 >= upper } ?? (starts.count - 1)
        return first < last ? first..<last : nil
    }
}

/// Consumes one element of a list of any shape, so a row that no longer
/// decodes can be stepped over.
nonisolated private struct AskSkippedRow: Decodable {
    init(from decoder: any Decoder) throws {
        _ = try decoder.singleValueContainer()
    }
}

/// Which writing systems set their words apart with spaces, for a scan that
/// has to know where a word ends: `AskAnswer`'s mentions, and the bold against
/// Chinese and Japanese punctuation (`AskMarkdown.unspacedBold(in:)`).
nonisolated enum AskScripts {
    /// Whether `character` belongs to a script that writes the next word
    /// straight on, with no space between: Han, Hiragana, Katakana, Thai, Lao,
    /// Khmer and Myanmar. And Hangul: Korean spaces its words, but writes a
    /// particle straight onto one, so a title ends a word where a Hangul
    /// letter follows it, as "토지" does in "토지를". Read from the first
    /// scalar's block, since the standard library names no script.
    static func writesWordsWithoutSpaces(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        return unspacedBlocks.contains { $0.contains(scalar.value) }
    }

    private static let unspacedBlocks: [ClosedRange<UInt32>] = [
        0x0E00...0x0E7F, // Thai
        0x0E80...0x0EFF, // Lao
        0x1000...0x109F, // Myanmar
        0x1100...0x11FF, // Hangul Jamo
        0x1780...0x17FF, // Khmer
        0x19E0...0x19FF, // Khmer Symbols
        0x2E80...0x2FDF, // CJK and Kangxi Radicals
        0x3005...0x3007, // 々, 〆 and 〇, which Han text writes as letters
        0x3040...0x30FF, // Hiragana and Katakana
        0x3130...0x318F, // Hangul Compatibility Jamo
        0x31F0...0x31FF, // Katakana Phonetic Extensions
        0x3400...0x4DBF, // CJK Unified Ideographs Extension A
        0x4E00...0x9FFF, // CJK Unified Ideographs
        0xA960...0xA97F, // Hangul Jamo Extended-A
        0xA9E0...0xA9FF, // Myanmar Extended-B
        0xAA60...0xAA7F, // Myanmar Extended-A
        0xAC00...0xD7FF, // Hangul Syllables and Jamo Extended-B
        0xF900...0xFAFF, // CJK Compatibility Ideographs
        0xFF66...0xFF9F, // Halfwidth Katakana
        0xFFA0...0xFFDC, // Halfwidth Hangul
        0x1B000...0x1B16F, // Kana Supplement and Extended-A
        0x20000...0x3347F // CJK Unified Ideographs Extensions B to J, and the Compatibility Supplement among them
    ]
}
