#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import FoundationModels

/// One exchange the thread has already had, kept so a session that has to
/// start over can be told what came before it. A host hands an engine the
/// saved thread's newest ones through `AskEngine.resume(from:)`, as AskUI's
/// store does.
///
/// **The row titles are the load-bearing part.** A recap of prose alone leaves
/// "is it still on loan?" and "which of those is on vinyl?" with nothing to
/// resolve *it* and *those* against, and almost every follow-up takes that
/// shape. The tiles the turn put on screen are exactly that list, already
/// collected.
nonisolated public struct AskThreadTail: Sendable, Equatable {
    /// The question, as the model was asked it.
    public let question: String
    /// The answer's prose.
    public let answer: String
    /// The titles of the rows the answer showed as tiles, which a recap lists
    /// as already discussed. The newest exchange's are widened to the
    /// domain's referent as well, by AskUI for a thread read back from disk
    /// and by the engine for its own (`AskConversation.recapTail`).
    public let rowTitles: [String]
    /// The chips the answer showed, the follow-ups request's included, or
    /// none, as for a stopped answer, which showed none.
    public let followUps: [String]
    /// The question kind the answer used (`AskQuestionKind.rawValue`), or nil
    /// where it used none, as for a stopped answer or one a domain gave.
    ///
    /// **Why the tail keeps the chips and the kind.** A session the engine
    /// seeds with a thread read back from disk writes each exchange's reply
    /// with every field of its shape (`AskExchange`), and one written with
    /// no chips under a schema that asks for two, and kind `other` whatever
    /// it was, teaches the next reply to leave them out: "The model follows
    /// patterns established in earlier turns", and "State tracking errors:
    /// Without evidence of prior action, the model loses its place and
    /// begins repeating, skipping, or undoing its work" ("Optimizing
    /// key-value caching in language model sessions", *Consider model
    /// accuracy from transcript modification*).
    public let questionKind: String?
    /// The card that was the whole answer, where it had no words: `answer`
    /// then says what it offered and what became of it (`AskProposal.told(_:)`).
    private(set) var card: AskProposal?
    /// The actions the answer had the reader choose from, which their next
    /// request can be an answer to, in a chat opened again too.
    private(set) var choices: [AskActionChoice]?

    /// An exchange: a question, its answer and the titles of the rows it
    /// showed, with no chips and no kind.
    public init(question: String, answer: String, rowTitles: [String]) {
        self.init(question: question, answer: answer, rowTitles: rowTitles, followUps: [], questionKind: nil)
    }

    /// An exchange: a question, its answer, the titles of the rows it
    /// showed, its chips and its question kind (`AskQuestionKind.rawValue`).
    public init(question: String, answer: String, rowTitles: [String], followUps: [String], questionKind: String?) {
        self.question = question
        self.answer = answer
        self.rowTitles = rowTitles
        self.followUps = followUps
        self.questionKind = questionKind
    }

    /// The exchange `answer` ended. `outcome` is what became of its card, so
    /// far as the thread knows.
    init<Row: AskRow>(question: String, answer: AskAnswer<Row>, outcome: AskProposalOutcome? = nil) {
        let card = answer.isCard ? answer.proposal : nil
        self.init(
            question: question, answer: card?.told(outcome) ?? answer.text,
            rowTitles: answer.tiles.map(\.displayTitle), followUps: answer.followUps,
            questionKind: answer.questionKind?.rawValue
        )
        self.card = card
        choices = answer.choices
    }

    /// This exchange with its titles widened with `referent`
    /// (`AskContinuation.widened(_:with:)`), every other field kept.
    func widened(with referent: [String]) -> AskThreadTail {
        replacing(answer: answer, rowTitles: AskContinuation.widened(rowTitles, with: referent))
    }

    /// This exchange saying what became of its card.
    func settled(with outcome: AskProposalOutcome) -> AskThreadTail {
        replacing(answer: card?.told(outcome) ?? answer, rowTitles: rowTitles)
    }

    private func replacing(answer: String, rowTitles: [String]) -> AskThreadTail {
        var copy = AskThreadTail(
            question: question, answer: answer, rowTitles: rowTitles, followUps: followUps, questionKind: questionKind
        )
        (copy.card, copy.choices) = (card, choices)
        return copy
    }
}

/// One open thread: the tier it runs on, the session its turns append to, the
/// collector each turn records into, and what has been said.
nonisolated struct AskConversation<Row: AskRow>: Sendable {
    let tier: AskTier
    /// The session, which can run on another tier (`AskOpenSession.tier`),
    /// where a host's seam answered with one.
    let open: AskOpenSession<Row>
    var turns = 0
    /// What the thread has said, newest last, capped at
    /// `AskContinuation.recapDepth`: each exchange as a recap tells it and as
    /// a seed writes it (`AskRecordedExchange`). A cut reply enters it, by
    /// `AskContinuation.entersTail(tier:prose:)`; a runaway's text never
    /// does, since each reply is the one the reader was shown.
    var record: [AskRecordedExchange] = []
    /// The record as a recap tells it. Each exchange holds its tiles' titles;
    /// `recapTail` widens the newest.
    var tail: [AskThreadTail] { record.map(\.tail) }
    /// The app searched for the model on this conversation, so it is grounded
    /// for as long as the conversation lives, a session seeded with the
    /// exchange that holds the app's rows included.
    ///
    /// For its whole life, not one turn: the rows the app found sit in this
    /// session's transcript, and its model has already answered once without
    /// searching. A follow-up it answers from those rows, calling no tool and
    /// naming no row the thread has read, would otherwise be discarded as
    /// ungrounded.
    var appRetrieved = false
    /// A turn on this session failed, the deadline gave up on a generation
    /// that may still be writing on it, or an on-device reply ran away, to
    /// its cap or to a stop that rolled the turn back out of the transcript
    /// (`AskRunaway`), so its transcript can't be trusted: the next question
    /// starts a new session seeded with `record` (`AskSession.seed(_:)`),
    /// or with a recap of it, rather than building on this one.
    var needsFreshSession = false
    /// Whether the session's transcript ends at the thread's newest answer,
    /// so a verdict on that answer can take the transcript along
    /// (`AskEngine.recordFeedback(_:isLatestTurn:)`). Not the same as going
    /// on: a reply that reached its token cap is on a session no question
    /// goes on on, and it is that session's last.
    var holdsItsAnswer = true
    /// What the last answer was about, as the DOMAIN reads it: tiles for one
    /// domain, tiles or else the rows its prose names for another. A
    /// follow-up's "those" resolves against exactly this list, so it is stored
    /// rather than re-derived from the tail, where the engine records only the
    /// tiles' titles.
    var lastReferent: [String] = []

    mutating func remember(_ entry: AskRecordedExchange) {
        record = AskContinuation.appending(entry, to: record)
    }

    /// The tail as a recap, or a hand-down, is told it: the newest exchange's
    /// titles widened with the last answer's referent, the way AskUI's store
    /// widens the newest exchange of a thread read back from disk. A count
    /// shows no tiles, and the rows its prose named are the only titles it
    /// has: kept to the tiles, the recap after a stop, a rollover or a
    /// hand-down would name none of them, where the same thread after a
    /// relaunch names them all.
    var recapTail: [AskThreadTail] { recapRecord.map(\.tail) }

    /// The record with its newest exchange's titles widened as `recapTail`
    /// widens them: what a seed or a recap is made from once this
    /// conversation's session is gone. A card's exchange says what the engine
    /// knew of it as the record was written; what it knows now it adds as it
    /// reads this (`AskEngine.threadRecord`).
    var recapRecord: [AskRecordedExchange] {
        guard var newest = record.last else { return record }
        newest.tail = newest.tail.widened(with: lastReferent)
        return record.dropLast() + [newest]
    }

    /// The exchanges of the session's opening that were a card alone, as its
    /// transcript tells them. No later one joins them: a turn that ends at a
    /// card is the last on its session.
    var toldCards: [AskThreadTail] = []

    /// Whether the session's transcript tells of `card`, which the record can
    /// have let go of since.
    func tells(of card: AskProposal.ID) -> Bool { toldCards.contains { $0.card?.id == card } }

    /// Whether what the session was told of its cards still stands, now that
    /// `outcomes` came of them. A change undone since reads in the transcript
    /// as done, and nothing written there can be taken back.
    private func tellsTheTruth(of outcomes: [AskProposal.ID: AskProposalOutcome]) -> Bool {
        toldCards.allSatisfy { told in
            guard let card = told.card, let outcome = outcomes[card.id] else { return true }
            return told.settled(with: outcome) == told
        }
    }

    /// Whether this can carry the next question on `tier`: the rule a kept
    /// conversation continues by (`AskContinuation.shouldContinue`), what its
    /// session was told of the thread's cards still true (`tellsTheTruth`),
    /// and not due to roll over (`shouldRollOver`). One predicate, so a turn
    /// and the warm ahead of it never disagree about which session the next
    /// question runs on.
    func canGoOn(
        on tier: AskTier, deadline: ContinuousClock.Instant, setup: AskEngineSetup<some AskDomain>,
        knowing outcomes: [AskProposal.ID: AskProposalOutcome]
    ) async -> Bool {
        guard tellsTheTruth(of: outcomes), AskContinuation.shouldContinue(
            keptTier: self.tier,
            servable: [tier],
            turns: turns,
            maxTurns: setup.domain.maxTurns(for: tier),
            needsFreshSession: needsFreshSession
        ) else { return false }
        return !(await shouldRollOver(deadline: deadline, clock: setup.clock))
    }

    /// Whether the next turn should roll this over rather than waiting for
    /// the overflow: the last response's input and output — the transcript
    /// the next request starts from — against the window, by the rule of the
    /// model the session runs on
    /// (`AskContinuation.shouldRollOver(usedTokens:contextSize:tier:)`).
    ///
    /// Both are read inside the turn's deadline. One that runs out of it
    /// reads as a tier that couldn't say, and the turn count decides alone,
    /// as that rule says: with the deadline gone there is no time to start a
    /// session over either, and the follow-up fails at once, leaving the
    /// session to be started fresh.
    private func shouldRollOver(deadline: ContinuousClock.Instant, clock: AskClock) async -> Bool {
        let session = open.session
        let usage = await AskDeadline.read(until: deadline, on: clock) { await session.usage() } ?? nil
        let size = await AskDeadline.read(until: deadline, on: clock) { await session.contextSize() } ?? nil
        return AskContinuation.shouldRollOver(
            usedTokens: usage.flatMap { ($0.inputTokens ?? 0) + ($0.outputTokens ?? 0) },
            contextSize: size,
            tier: open.tier
        )
    }
}

/// What a session's model counted of a seed (`AskSession.tokenCount(of:)`):
/// its fixed cost, each exchange the plan may cost as the seed writes it
/// (`AskContinuation.candidates(seeding:)`), and how long the counts took.
nonisolated struct AskSeedCosts: Sendable {
    let fixedCost: Int
    let counts: [(exchange: AskExchange, tokens: Int)]
    let milliseconds: Int

    /// `exchange`'s counted tokens. Every exchange the plan costs is among
    /// the candidates counted; one that isn't reads as too large to seed,
    /// never as an estimate beside counts.
    func cost(of exchange: AskExchange) -> Int {
        counts.first { $0.exchange == exchange }?.tokens ?? Int(Int32.max)
    }
}

/// The rules a conversation continues, rolls over or is dropped by.
///
/// Pure and static so every one of them is testable without a model: the
/// engine holds the state, and this decides what to do with it.
nonisolated package enum AskContinuation {
    /// How many exchanges the tail holds. Three is what the widest recap can
    /// afford.
    package static let recapDepth = 3

    /// Whether an exchange enters the tail: a model answered it (`tier`), and
    /// the reader saw prose of it, which the thread keeps as its answer. That
    /// is a finished answer, one the deadline cut, and one the reader stopped
    /// after its first words. An answer the domain gave without a model
    /// doesn't enter, nor does a turn that failed, or one stopped before it
    /// drew anything.
    ///
    /// **One rule for the engine and the store.** The engine keeps its own
    /// tail by it, a stopped exchange included, and AskUI's store reads a
    /// restored thread's tail by it (`tail(from:referent:)`), so a follow-up
    /// after a Stop is asked over the same recap whether the app relaunched
    /// in between or not.
    static func entersTail(tier: AskTier?, prose: String) -> Bool {
        tier != nil && !prose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The newest exchange's row titles widened with what the answer was
    /// about (`AskDomain.referent(from:)`), each once, in that order. A count
    /// shows no tiles, and the rows its prose named are the only titles it
    /// has: kept to the tiles, its recap would name none.
    static func widened(_ titles: [String], with referent: [String]) -> [String] {
        var widened = titles
        for title in referent where !widened.contains(title) {
            widened.append(title)
        }
        return widened
    }

    /// What a thread read back from disk said, as the engine is told it
    /// (`AskEngine.resume(from:)`): its last `recapDepth` exchanges that
    /// enter the tail (`entersTail(tier:prose:)`), newest last, each its
    /// question, its answer's prose, its tiles' titles, its chips and its
    /// question kind, the newest's titles widened with `referent` of its
    /// answer, as the engine keeps its own. All from the answer the thread
    /// already holds, so its file is as it was.
    ///
    /// **The prose as the thread holds it**, which the reader read, as the
    /// turn was answered or, for a chat an earlier build saved, as it was
    /// read back (`AskReplyReader.readBack(_:)`), so the recap doesn't teach
    /// the model what the reply's structure left in it. The one answer that
    /// read keeps with no prose before that structure, an earlier build's
    /// that carries a proposal, is left out, as one with no prose is. An answer
    /// that was a card alone enters as what the card offered and what became
    /// of it.
    package static func tail<Row: AskRow>(
        from entries: [AskThreadEntry<Row>],
        referent: (AskAnswer<Row>) -> [String]
    ) -> [AskThreadTail] {
        let answered = Array(
            entries
                .compactMap { entry -> (answer: AskAnswer<Row>, tail: AskThreadTail)? in
                    guard let answer = entry.answer else { return nil }
                    let tail = AskThreadTail(question: entry.question, answer: answer, outcome: entry.proposalOutcome)
                    // A card the reader chose for themselves has no tier, and is
                    // in the engine's own record all the same
                    // (`AskEngine.offer(_:about:for:)`).
                    guard answer.isCard || entersTail(tier: entry.tier, prose: tail.answer)
                            && entersTail(tier: entry.tier, prose: AskReplyReader.partial(tail.answer)) else { return nil }
                    return (answer, tail)
                }
                .suffix(recapDepth)
        )
        return answered.enumerated().map { index, exchange in
            index == answered.count - 1 ? exchange.tail.widened(with: referent(exchange.answer)) : exchange.tail
        }
    }

    /// `record` with `exchange` as its newest, held to `recapDepth`. Only
    /// the newest keeps the session its tool entries are read from: a seed
    /// carries the newest exchange's alone.
    static func appending(_ exchange: AskRecordedExchange, to record: [AskRecordedExchange]) -> [AskRecordedExchange] {
        let older = record.map { entry in
            var entry = entry
            entry.session = nil
            return entry
        }
        return Array((older + [exchange]).suffix(recapDepth))
    }

    /// `record` with `exchange` as its newest, its titles widened with
    /// `referent`, held to `recapDepth`: a stopped exchange joining a record
    /// with no kept conversation to remember it.
    static func appending(
        _ exchange: AskRecordedExchange, widenedWith referent: [String], to record: [AskRecordedExchange]
    ) -> [AskRecordedExchange] {
        var newest = exchange
        newest.tail = exchange.tail.widened(with: referent)
        return appending(newest, to: record)
    }

    /// Roll a session over before the next turn would pass this share of the
    /// window, rather than waiting for the overflow.
    ///
    /// **Proactive, because the reactive path costs a whole turn.** An overflow
    /// mid-generation throws away everything the model has written, and the
    /// re-ask starts from nothing.
    static let rolloverFraction = 0.75

    /// `AskEngine.restartFloor`, which says what it is for and why ten
    /// seconds, for the parts of a turn that are handed no engine.
    static let restartFloor: Duration = .seconds(10)

    /// Whether a kept conversation may carry this question.
    ///
    /// Three conditions, and the tier is the interesting one: the kept tier
    /// must still be the turn's, the FIRST servable tier, not merely
    /// servable. A thread kept on Private Cloud Compute while the device
    /// couldn't serve, or after a hand-over, moves back to the device, with a
    /// recap, the moment the device can serve the next question (house
    /// rule 1): Private Cloud Compute is asked only for a turn that needs
    /// it.
    static func shouldContinue(
        keptTier: AskTier,
        servable: [AskTier],
        turns: Int,
        maxTurns: Int,
        needsFreshSession: Bool
    ) -> Bool {
        guard !needsFreshSession else { return false }
        guard servable.first == keptTier else { return false }
        return turns < maxTurns
    }

    /// Titles as every prompt line that names rows carries them: at most
    /// twelve, the count `onDeviceTurnReserve` allows for, each clamped and
    /// fenced like any other untrusted text, since they came from the app's
    /// own data but a model chose them. The caller puts them in `<rows>`.
    static func titleList(_ titles: [String]) -> String {
        titles
            .prefix(12)
            .map { AskPrompt.sanitizeForFence(AskPrompt.clamp($0, AskPrompt.shortClamp)) }
            .joined(separator: ", ")
    }

    /// Everything a follow-up's prompt sends ahead of its fenced question, a
    /// kept session's and a seeded one's alike: the recap of what a seed
    /// left out, then `lead` (the photo lines, the scope's line and "Another
    /// pick"'s steer, the turn's own), then, straight before the question, the
    /// titles the last answer was about (`referentLine(_:)`), so "which of
    /// those…" has a list behind it rather than an inference. The engine
    /// follows it with the fenced question and, on device, the answer language
    /// (`languageLine(_:tier:)`).
    ///
    /// **One builder for the prompt and its prewarm.** `AskEngine` builds a
    /// follow-up's prompt with it, and the warm builds the prefix it passes
    /// `AskSession.prewarm(promptPrefix:)` with it, with no lead, since the
    /// turn's own lines are unknown until it is asked: so the prefix is the
    /// prompt's opening byte for byte whenever the turn has none. "If you
    /// know a prefix for the future prompt, passing it to
    /// `prewarm(promptPrefix:)` allows the system to process the prompt
    /// eagerly and reduce latency for the future request"
    /// (`LanguageModelSession.prewarm(promptPrefix:)`).
    static func followUpPromptOpening(recap: String?, lead: String, referentTitles: [String]) -> String {
        (recap ?? "") + lead + (referentLine(referentTitles) ?? "")
    }

    /// What every prompt an on-device session streams ends with when the
    /// seam names an answer language: the instructions' own "You MUST respond
    /// in …" (`AskPrompt.instructions`), after the fenced question. Nothing
    /// on Private Cloud Compute, or where the seam names no language.
    ///
    /// **Why the end of the prompt too.** On device the model reads tool
    /// listings in English straight before it answers, and the language is
    /// otherwise said only at the top of the instructions, where some
    /// answers passed it by and came in English. Apple:
    /// "Prompting an on-device foundation model", *Iterate and improve
    /// instruction following*: "Repeat yourself: Try repeating key
    /// instructions at the end of your input to emphasize the importance";
    /// and "Supporting languages and locales with Foundation Models": "If the
    /// model isn't following your instructions, try capitalized words like
    /// "MUST" or "ALWAYS" to strengthen your instructions." At the end, it
    /// leaves the prompt's opening byte-stable for a prewarm's prefix, and
    /// the record keeps it with the prompt as sent.
    ///
    /// Every prompt the engine streams on device takes it: a fresh first
    /// ask, a kept or seeded follow-up, the grounded retry's re-ask and the
    /// re-ask with a call of an answer from the thread. The planner and the
    /// follow-ups request have their own instructions, and take none.
    static func languageLine(_ answerLanguage: String?, tier: AskTier) -> String {
        guard tier == .onDevice, let answerLanguage, !answerLanguage.isEmpty else { return "" }
        return "\nYou MUST respond in \(answerLanguage)."
    }

    /// What the grounded retry's planner is told the last answer was about,
    /// when the thread has one: the newest exchange's titles, widened with
    /// its referent (`AskConversation.recapTail`), or nil when it named none.
    ///
    /// **The follow-up's referent, for a session that sees no transcript.**
    /// The planner is a session of its own, asked with the domain's lines and
    /// the question alone. Without this, "which of those is the oldest?"
    /// plans a search of the whole collection and is answered about all of
    /// it (#159). The titles alone, not the thread's prose, which the planner
    /// doesn't need to choose a search. Said whatever the question, as the
    /// follow-up's line is: whether a question refers back is the model's to
    /// read, never a word list's (house rule 7). In #159's pilot the line in
    /// the first prompt and the re-ask as well kept no more referents than
    /// the planner's alone, so only the planner takes it.
    ///
    /// **One line for both sessions**: a follow-up's prompt opens with it too
    /// (`followUpPromptOpening(recap:lead:referentTitles:)`). It names the titles and
    /// nothing more: what a word like "those" in the question refers to is
    /// the model's to read from it.
    static func referentLine(_ titles: [String]) -> String? {
        guard !titles.isEmpty else { return nil }
        return "The last answer was about: <rows>\(titleList(titles))</rows>\n"
    }

    /// The steer "Another pick" sends ahead of the question: the reader wants
    /// something other than what the last answer chose, named so the model can
    /// avoid it rather than guess at it.
    ///
    /// Fenced and clamped like every title a prompt carries: the app's own
    /// data, chosen by a model.
    static func rerollSteer(excluding titles: [String]) -> String {
        guard !titles.isEmpty else { return "Choose a pick other than the last one.\n" }
        return "Choose a pick other than: <rows>\(titleList(titles))</rows>\n"
    }

    /// What a fresh session is told about the thread it is joining: the titles
    /// already discussed, then the last exchanges.
    ///
    /// Not just the last answer: without the reader's questions and the things
    /// under discussion, a thread loses the plot, and on device a rollover
    /// comes every third turn.
    ///
    /// **The row line comes first and on its own**, because it is what a
    /// follow-up actually needs. The budgets are per tier, and they keep a
    /// rollover cheap rather than rare: on device, a session kept longer only
    /// reaches the edge of its window sooner, and an overflow costs the whole
    /// turn.
    static func recap(from tail: [AskThreadTail], tier: AskTier) -> String? {
        guard !tail.isEmpty else { return nil }
        let depth: Int
        let questionLimit: Int
        let answerLimit: Int
        switch tier {
        case .privateCloud: (depth, questionLimit, answerLimit) = (recapDepth, 200, 1200)
        case .onDevice: (depth, questionLimit, answerLimit) = (2, 200, 400)
        }
        let kept = tail.suffix(depth)

        // Every row the thread has been about, newest first, deduped —
        // including ones from exchanges too old to quote, because the title is
        // the referent even when the prose around it is gone.
        var seen = Set<String>()
        let titles = tail.reversed().flatMap(\.rowTitles).filter { seen.insert($0).inserted }

        var text = titles.isEmpty ? "" : "Already discussed: <rows>\(titleList(titles))</rows>\n"
        for entry in kept {
            // The question as the reader saw it, as the engine asks it: a
            // thread read back from disk carries the one they sent, with any
            // tag characters or bidi controls a paste brought along.
            text += "<previous_question>"
                + AskPrompt.sanitizeForFence(AskPrompt.clamp(AskPrompt.droppingInvisibles(entry.question), questionLimit))
                + "</previous_question><previous_answer>"
                + AskPrompt.sanitizeForFence(AskPrompt.clamp(entry.answer, answerLimit))
                + "</previous_answer>\n"
        }
        return text
    }

    /// Whether the next turn should roll the session over before sending.
    ///
    /// Nil `contextSize` or nil `usedTokens` means the tier couldn't say, and
    /// the turn count is the only budget left, which is what `maxTurns` is for.
    static func shouldRollOver(usedTokens: Int?, contextSize: Int?) -> Bool {
        guard let usedTokens, let contextSize, contextSize > 0 else { return false }
        return Double(usedTokens) >= Double(contextSize) * rolloverFraction
    }

    // MARK: - The device's window

    /// The share of the on-device window a turn may END at. The last 15% is
    /// headroom for an answer longer than the ones measured.
    static let onDeviceCeiling = 0.85

    /// What one more on-device follow-up adds at its worst, in tokens: the
    /// follow-up prompt (~220 with twelve referent titles and a clamped
    /// question), two tool calls and their results (~1,200 when one of them
    /// is a twelve-row listing), and the reply (up to 311 measured). A reply
    /// that runs to `onDeviceAnswerCap` instead takes the ceiling's headroom:
    /// a turn starts at 5,163 of 8,192 at most, and 5,163 + 1,420 + 1,024 is
    /// 7,607.
    /// A request may make three calls (`onDeviceToolCallsPerRequest`), and a
    /// third twelve-row listing can pass this; a follow-up that overflows
    /// rolls over as any does. A request whose tools the limit turned off
    /// ends on a response sent no tool definitions, so the usage it leaves
    /// reads short by them, and the next turn can start fuller than this
    /// allows.
    ///
    /// **Why the 75% rule isn't enough on device.** Measured on a domain with
    /// ten tools: a session's fixed cost is ~3,560 of the 8,192 tokens before
    /// any tool runs (instructions 612, ten tools 1,898, `AskReply`'s schema
    /// 698, or `AskProseReply`'s 186, today 337 and 124 with their guides
    /// short phrases; the first prompt ~350), and three turns
    /// ended at 4,272, 5,061 and 5,908, the schema sent with the first alone.
    /// A turn that starts at 74% passes the 75% rule and can end past the
    /// window, and an overflow throws away everything the turn wrote.
    /// Private Cloud Compute's 32K window absorbs the same turn in under 6%, so
    /// its rule is the 75% alone.
    ///
    /// **A photo is in the headroom, not the reserve.** Counted on the
    /// on-device model's tokenizer (`fm count-tokens --image`, 2026-12-08),
    /// one picture cost 67 to 195 tokens across the sizes and shapes
    /// measured, from a 256 px square to a 4,032 × 3,024 photo, and the most
    /// a turn can reach above, 7,607, leaves 585 of the window. Once sent it is in the usage of the
    /// response that carried it, which the next turn's rule reads, as on
    /// Private Cloud Compute. A turn that overflows all the same rolls over,
    /// and then hands over (`askHandsOver(_:from:)`).
    static let onDeviceTurnReserve = 1_800

    /// The longest on-device answer, in tokens: a guard against a runaway, not
    /// a length rule. The SDK stops a response at the cap without throwing,
    /// which on a runaway is better than the overflow it would otherwise
    /// reach. A streamed answer that reaches it is kept
    /// (`AskReplySnapshot.reachedTokenCap`), truncated only where the cap cut
    /// its prose with nothing to say the model ended it. The engine stops
    /// most runaways before the cap, where they show (`AskRunaway`), so what
    /// it ends now is mostly one that stalls.
    ///
    /// **Why an answer that stalls still runs to it (#151).** In a stall the
    /// snapshots stop, not the prose: in 3 of the 4 stalls in a kept answer
    /// that #145's pilot recorded snapshot by snapshot, the cap's last
    /// snapshot finished the sentence the stall had cut, so the answer reads
    /// as finished, where stopping at the stall would draw it cut mid-word.
    ///
    /// **It is reached by runaways, never by long prose.** In vultyr's eval,
    /// 8 of 20 on-device follow-ups in one arm ran to it, taking 30–36 s
    /// against 5–11 s for the rest, and stopped mid-sentence ("The incident is
    /// titled "): the model copied a straight double quote from a title into
    /// the answer, which ended the field, and the generation ran on to the cap
    /// without the kind, tiles or follow-ups after it. In #105's and #145's
    /// runs (about 900 turns in en, de, fr, ja and ko) every reply that
    /// reached it was a runaway: asked in Japanese, the model closed a string
    /// with 「」's `」` instead of `"`, wrote the reply's `]}` and its
    /// end-of-turn token as text, and spent the rest of the cap, about 20 s,
    /// on tokens the reader never saw. The longest finished reply was 311
    /// tokens.
    ///
    /// **Why not lower, though a stalled runaway's time falls with it
    /// (#151).** A legitimate reply can be far longer than any measured,
    /// which had the demo's short English titles. Counted with the on-device
    /// tokenizer, a reply of three sentences naming two 60-character titles
    /// each, with eight tiles of such titles and two 80-character follow-ups,
    /// is about 880 tokens in kanji or Traditional Chinese and 810 in
    /// Japanese; with no tiles, 455 to 493; with the 24 tiles an answer may
    /// show, about 1,640, past this cap already. **Why not higher:** a turn may start at 5,163
    /// of 8,192 (`onDeviceTurnReserve`), and a cap past about 1,600 could
    /// overflow the window that the cap is there to protect.
    static let onDeviceAnswerCap = 1_024

    /// The longest on-device planner reply, in tokens. The planner writes a
    /// handful of search arguments. A plan that reaches it fails the grounded
    /// retry (`AppleAskSession.plan(_:instructions:prompt:)` says why).
    static let onDevicePlanCap = 256

    /// The most tool calls one on-device request may make under the
    /// `.retrieval` and `.toolCall` policies
    /// (`AskGenerationRequest.maximumToolCalls`): at that many its tools are
    /// off, and the model answers from what they found.
    ///
    /// **Why a limit.** A session that has to call a tool before its first
    /// answer (`AskToolCallingProfile`) can search one title at a time when
    /// asked a follow-up such as "which of those is the oldest", for as long
    /// as the last answer had titles. **Why 3:** a question takes one or two
    /// calls as a rule, a search and another where the first missed, and one
    /// more leaves room for a question about several kinds of thing. This is
    /// the one place it is set.
    ///
    /// **It binds where the calls run** (`AskLimitedTool`): a step's
    /// parallel calls past it never reach the host's tool.
    static let onDeviceToolCallsPerRequest = 3

    /// What a tool call past its request's limit returns to the model, in
    /// place of the host's tool, which it never runs (`AskLimitedTool`).
    /// Bare, as a tool's own lines are, and in no fence: the model reads it
    /// as that call's output, beside the outputs of the calls that ran.
    ///
    /// **What didn't work, and no order.** "Expanding generation with tool
    /// calling", *Handle errors thrown by a tool*: "your tool can return a
    /// string that briefly tells the model what didn't work, like "Cannot
    /// access the database."" An English imperative to answer, read straight
    /// before the answer, was one more English instruction between the
    /// answer and the language it is to be written in (`languageLine`).
    static let toolCallLimitLine = "Not run: tool call limit reached."

    /// Whether the next turn should roll the session over before sending, by
    /// the tier's own window.
    ///
    /// Private Cloud Compute rolls over at three quarters of its window. On
    /// the device the same rule stands, and a session also rolls over when one
    /// more worst-case turn (`onDeviceTurnReserve`) would end past
    /// `onDeviceCeiling`: an early, cheap rollover beats an overflow that costs
    /// the whole turn.
    static func shouldRollOver(usedTokens: Int?, contextSize: Int?, tier: AskTier) -> Bool {
        guard shouldRollOver(usedTokens: usedTokens, contextSize: contextSize) == false else { return true }
        guard tier == .onDevice, let usedTokens, let contextSize, contextSize > 0 else { return false }
        return Double(usedTokens + onDeviceTurnReserve) > Double(contextSize) * onDeviceCeiling
    }

    // MARK: - The seed

    /// An on-device session's fixed cost before its first prompt, in tokens,
    /// for a domain with ten tools: instructions 612 and the tools 1,898,
    /// measured for 0.1.0 (2026-10-27), and `AskReply`'s schema 337,
    /// counted with `SystemLanguageModel.tokenCount(for:)` with its guides as
    /// short phrases (2026-12-08). A seed's first prompt carries the schema,
    /// as a session's first request does (`AskSession.seed(_:)`).
    ///
    /// **The fallback, where the session's own count isn't there**
    /// (`AskSession.fixedTokenCost(for:)`): Private Cloud Compute's sessions,
    /// a host's, any on watchOS, and an on-device count that failed or ran
    /// past the turn's deadline. A domain with three tools is then budgeted
    /// as one with ten, and an older exchange a larger seed would have held
    /// goes to the recap. Ten tools, not the five the engine holds a domain's
    /// groups to (`AskToolGroup.onDeviceToolLimit`): a domain that writes
    /// `makeTools(_:)` alone keeps its one group whole, at any size.
    static let onDeviceSessionCost = 2_847

    /// What one on-device follow-up added to its session, in tokens, at the
    /// most of three measured: 712, 789 and 847, each sent without the
    /// reply's schema.
    static let onDeviceMeasuredTurn = 850

    /// The most a seed may hold, in tokens, for a session on `tier` whose
    /// window is `contextSize` and whose fixed cost is `sessionCost`, or nil
    /// where the window is unknown, when the record is the only bound. The
    /// seed is then planned in the same measure as `sessionCost`: counted by
    /// the session's model where it counted that
    /// (`AskSession.fixedTokenCost(for:)`), estimated from characters
    /// (`estimatedTokens(_:withToolEntries:)`) against the measured
    /// `onDeviceSessionCost` where it didn't.
    ///
    /// **On device, where a seeded session starts no fuller than a kept one
    /// can go on from, with room for one measured follow-up**: the session's
    /// fixed cost, the seed and a follow-up (`onDeviceMeasuredTurn`) end at
    /// the line a turn may start at (85% of the window less
    /// `onDeviceTurnReserve`): 6,963 − 1,800 − 2,847 − 850 = 1,466 tokens on
    /// 8,192. The seeded session takes a second turn before it rolls over and
    /// seeds again. Its worst turn, a follow-up prompt (about 220), a first
    /// reply to the answer cap (1,024), the app's rows for the grounded retry
    /// (about 1,200) and the re-ask to the cap again, comes to 7,781 with the
    /// session's cost and the seed, which come to 4,313 together whatever the
    /// cost, the seed taking what the cost leaves: inside the window. A turn
    /// that passes it anyway throws `LanguageModelError.contextSizeExceeded`
    /// and rolls over as any overflow does ("Managing the context window",
    /// *Handle context window errors*).
    ///
    /// **On Private Cloud Compute, half of what a session may reach before
    /// it rolls over**, the other half for its turns: a record of three
    /// exchanges fits it many times over.
    static func seedBudget(contextSize: Int?, tier: AskTier, sessionCost: Int = onDeviceSessionCost) -> Int? {
        guard let contextSize, contextSize > 0 else { return nil }
        switch tier {
        case .onDevice:
            return max(
                0, Int(Double(contextSize) * onDeviceCeiling) - onDeviceTurnReserve - sessionCost - onDeviceMeasuredTurn
            )
        case .privateCloud:
            return Int(Double(contextSize) * rolloverFraction) / 2
        }
    }

    /// `text`'s tokens, estimated from its characters rather than counted:
    /// one for every four ASCII characters, about what the on-device
    /// tokenizer gives English, and one for every other character, about
    /// what it gives kana and kanji.
    ///
    /// **The fallback where nothing counts.** An on-device session the seam
    /// built counts with the model's own tokenizer, which needs no session
    /// (`AskSession.tokenCount(of:)`; "Managing the context window",
    /// *Understand tokens and the context window*: "Use `tokenCount(for:)`
    /// to understand how many tokens your prompt, instruction, or tool
    /// uses"). Private Cloud Compute and a host's own model have no tokenizer
    /// AskKit can ask, `SystemLanguageModel.tokenCount(for:)` is unavailable
    /// on watchOS and tvOS, and a count can fail or run past the turn's
    /// deadline: a seed is then planned from this, against
    /// `onDeviceSessionCost`.
    static func estimatedTokens(_ text: String) -> Int {
        var ascii = 0
        var other = 0
        for scalar in text.unicodeScalars {
            if scalar.isASCII { ascii += 1 } else { other += 1 }
        }
        return (ascii + 3) / 4 + other
    }

    /// `exchange`'s estimated tokens as a seed writes it: its prompt, its
    /// reply's fields and their names, and, `withToolEntries`, its tool
    /// calls' arguments and outputs.
    static func estimatedTokens(_ exchange: AskExchange, withToolEntries: Bool) -> Int {
        // A card that was the answer leaves no reply to write.
        let reply = exchange.card == nil ? exchange.reply : AskReplySnapshot()
        var text = exchange.prompt + (reply.answer ?? "") + (reply.questionKind ?? "")
        text += (reply.tiles ?? []).joined(separator: "\",\"") + (reply.followUps ?? []).joined(separator: "\",\"")
        // Each field's name, its quotes and its punctuation.
        var tokens = estimatedTokens(text) + 8 * 5
        if withToolEntries {
            for entry in exchange.toolEntries {
                switch entry {
                case .toolCalls(let calls):
                    for call in calls { tokens += estimatedTokens(call.toolName + call.arguments.jsonString) }
                case .toolOutput(let output):
                    tokens += estimatedTokens(output.toolName)
                    for segment in output.segments {
                        if case .text(let written) = segment { tokens += estimatedTokens(written.content) }
                        if case .structure(let structure) = segment { tokens += estimatedTokens(structure.content.jsonString) }
                    }
                default: break
                }
            }
        }
        return tokens
    }

    /// What a session just built is seeded with, and what its first prompt
    /// recaps: the newest exchanges of `record` whose tokens (`cost`) fit
    /// `budget`, oldest first, the newest with its tool entries where they
    /// fit too, and the older exchanges that don't, as a recap tells them.
    /// `cost` is handed each exchange as it would be seeded, its tool
    /// entries already dropped where they would be (`candidates(seeding:)`
    /// lists them): estimated from characters by default, or the session's
    /// own count, never a mix of the two.
    ///
    /// The newest goes first, since a follow-up's "those" is about it: with
    /// its tool entries, or without them where only that fits. Then each
    /// older one while it fits, without its tool entries, as every earlier
    /// exchange of a seed is (`AskExchange.withoutRows`, which keeps the call
    /// that offered a card). An exchange that doesn't fit ends the seed, so
    /// what is seeded is the record's end and what is recapped its start. A
    /// newest exchange that doesn't fit alone leaves nothing to seed, and the
    /// whole record is recapped.
    static func seeding(
        _ record: [AskRecordedExchange], budget: Int?,
        cost: (AskExchange) -> Int = { estimatedTokens($0, withToolEntries: true) }
    ) -> (seeded: [AskRecordedExchange], recapped: [AskThreadTail]) {
        guard var newest = record.last else { return ([], []) }
        let limit = budget ?? .max
        var spent = cost(newest.exchange)
        if spent > limit, !newest.exchange.toolEntries.isEmpty {
            newest.exchange = newest.exchange.withoutRows
            spent = cost(newest.exchange)
        }
        guard spent <= limit else { return ([], record.map(\.tail)) }
        var seeded = [newest]
        var older = record.dropLast()
        while var next = older.last {
            next.exchange = next.exchange.withoutRows
            let cost = cost(next.exchange)
            guard spent + cost <= limit else { break }
            spent += cost
            seeded.insert(next, at: 0)
            older.removeLast()
        }
        return (seeded, older.map(\.tail))
    }

    /// Every exchange `seeding(_:budget:cost:)` may cost for `record`, as it
    /// would be seeded: the newest with its tool entries, and without them
    /// where it has any, then each older one without them. What a session
    /// counts, so a plan reads every count it needs or none.
    static func candidates(seeding record: [AskRecordedExchange]) -> [AskExchange] {
        guard let newest = record.last?.exchange else { return [] }
        var candidates = [newest]
        if newest.withoutRows != newest { candidates.append(newest.withoutRows) }
        candidates += record.dropLast().reversed().map(\.exchange.withoutRows)
        return candidates
    }
}

#endif
