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

    /// This exchange with its titles widened with `referent`
    /// (`AskContinuation.widened(_:with:)`), every other field kept.
    func widened(with referent: [String]) -> AskThreadTail {
        AskThreadTail(
            question: question, answer: answer, rowTitles: AskContinuation.widened(rowTitles, with: referent),
            followUps: followUps, questionKind: questionKind
        )
    }
}

/// What the engine built a session with that its turns still read: the
/// answer language its instructions name, which every on-device prompt on it
/// restates at its end (`AskContinuation.languageLine(_:tier:)`), and its
/// tools' names, which the residue check of an answer from the thread reads.
/// Read where the session is built (`AskEngine.makeSession`) and carried with
/// its box, on the conversation and the warm, so a session taken up later is
/// read as it was built.
nonisolated struct AskSessionTraits: Sendable, Equatable {
    /// The language the session's instructions tell it to answer in
    /// (`AskModelSeam.answerLanguage(for:)`), nil where the seam named none.
    var answerLanguage: String?
    /// The names of the tools the session was built with, in the domain's
    /// order (`AskDomain.makeTools(_:)`).
    var toolNames: [String] = []
}

/// One open thread: the tier it runs on, the session its turns append to, the
/// collector each turn records into, and what has been said.
nonisolated struct AskConversation<Row: AskRow>: Sendable {
    let tier: AskTier
    let box: AskSessionBox
    /// What `box`'s session was built with (`AskSessionTraits`).
    let traits: AskSessionTraits
    let collector: AskCollector<Row>
    /// The relay THIS session's tools were built around. It can't be minted per
    /// turn: the tool set is fixed for the session's life, so a fresh relay is
    /// one no tool holds and a follow-up's wait row goes silent.
    let relay: AskActivityRelay
    var turns: Int
    /// What the thread has said, newest last, capped at
    /// `AskContinuation.recapDepth`: each exchange as a recap tells it and as
    /// a seed writes it (`AskRecordedExchange`). A cut reply enters it, by
    /// `AskContinuation.entersTail(tier:prose:)`; a runaway's text never
    /// does, since each reply is the one the reader was shown.
    var record: [AskRecordedExchange]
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
    var appRetrieved: Bool
    /// A turn on this session failed, the deadline gave up on a generation
    /// that may still be writing on it, or an on-device reply ran away, to
    /// its cap or to a stop that rolled the turn back out of the transcript
    /// (`AskRunaway`), so its transcript can't be trusted: the next question
    /// starts a new session seeded with `record` (`AskSession.seed(_:)`),
    /// or with a recap of it, rather than building on this one.
    var needsFreshSession: Bool
    /// What the last answer was about, as the DOMAIN reads it: tiles for one
    /// domain, tiles or else the rows its prose names for another. A
    /// follow-up's "those" resolves against exactly this list, so it is stored
    /// rather than re-derived from the tail, where the engine records only the
    /// tiles' titles.
    var lastReferent: [String]
    /// The opening its session was warmed with since its last turn
    /// (`AskEngine.warmThread`), so a turn's end and the draft after it
    /// don't both ask it.
    var warmedOpening: String?

    init(
        tier: AskTier,
        box: AskSessionBox,
        traits: AskSessionTraits = AskSessionTraits(),
        collector: AskCollector<Row>,
        relay: AskActivityRelay,
        turns: Int = 0,
        record: [AskRecordedExchange] = [],
        appRetrieved: Bool = false,
        needsFreshSession: Bool = false,
        lastReferent: [String] = []
    ) {
        self.tier = tier
        self.box = box
        self.traits = traits
        self.collector = collector
        self.relay = relay
        self.turns = turns
        self.record = record
        self.appRetrieved = appRetrieved
        self.needsFreshSession = needsFreshSession
        self.lastReferent = lastReferent
    }

    mutating func remember(_ entry: AskRecordedExchange) {
        record = AskContinuation.appending(entry, to: record)
    }

    /// The tail as a recap, or a hand-down, is told it: the newest exchange's
    /// titles widened with the last answer's referent, the way AskUI's store
    /// widens the newest exchange of a thread read back from disk. A count or
    /// a yes-or-no shows no tiles, and the rows its prose named are the only
    /// titles it has: kept to the tiles, the recap after a stop, a rollover
    /// or a hand-down would name none of them, where the same thread after a
    /// relaunch names them all.
    var recapTail: [AskThreadTail] { recapRecord.map(\.tail) }

    /// The record with its newest exchange's titles widened as `recapTail`
    /// widens them: what a seed or a recap is made from once this
    /// conversation's session is gone.
    var recapRecord: [AskRecordedExchange] {
        guard var newest = record.last else { return record }
        newest.tail = newest.tail.widened(with: lastReferent)
        return record.dropLast() + [newest]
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
    /// or a yes-or-no shows no tiles, and the rows its prose named are the
    /// only titles it has: kept to the tiles, its recap would name none.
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
    /// that carries a proposal, is left out, as one with no prose is.
    package static func tail<Row: AskRow>(
        from entries: [AskThreadEntry<Row>],
        referent: (AskAnswer<Row>) -> [String]
    ) -> [AskThreadTail] {
        let answered = Array(
            entries
                .compactMap { entry -> (question: String, answer: AskAnswer<Row>)? in
                    guard let answer = entry.answer, entersTail(tier: entry.tier, prose: answer.text),
                          entersTail(tier: entry.tier, prose: AskReplyReader.partial(answer.text)) else { return nil }
                    return (entry.question, answer)
                }
                .suffix(recapDepth)
        )
        return answered.enumerated().map { index, exchange in
            let tail = AskThreadTail(
                question: exchange.question, answer: exchange.answer.text,
                rowTitles: exchange.answer.tiles.map(\.displayTitle),
                followUps: exchange.answer.followUps, questionKind: exchange.answer.questionKind?.rawValue
            )
            return index == answered.count - 1 ? tail.widened(with: referent(exchange.answer)) : tail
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

    /// Whether a kept conversation may carry this question.
    ///
    /// Three conditions, and the tier is the interesting one: the kept tier
    /// must still be the FIRST servable tier, not merely servable. A thread
    /// kept on the device moves back to Private Cloud Compute, with a recap,
    /// on the better model, the moment Private Cloud Compute is back.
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

    /// What a word like "those" resolves against, said after the line that
    /// names the rows.
    private static let pronounLine = "A word like \"those\", \"it\" or \"them\" in the next question refers to them.\n"

    /// The prompt a follow-up sends: the question, and the titles the last
    /// answer was about, so "which of those…" has a list behind it rather
    /// than an inference. A kept session's follow-up sends it, and so does a
    /// seeded session's first (`AskSession.seed(_:)`), the referent straight
    /// before the question. Its head (`followUpPromptHead(referentTitles:)`)
    /// is built apart, so whatever is built from the opening alone, such as
    /// a prewarm's prefix, can't drift from the prompt. On device the engine
    /// ends it with the answer language (`languageLine(_:tier:)`).
    static func followUpPrompt(question: String, referentTitles: [String]) -> String {
        followUpPromptHead(referentTitles: referentTitles) + AskPrompt.fencedQuestion(question)
    }

    /// A follow-up prompt's opening, known before its question is: the line
    /// naming the titles the last answer was about and what a word like
    /// "those" refers to, or nothing when it named none.
    static func followUpPromptHead(referentTitles: [String]) -> String {
        guard !referentTitles.isEmpty else { return "" }
        return "The answer you just gave was about these: <rows>\(titleList(referentTitles))</rows>\n" + pronounLine
    }

    /// Everything a follow-up's prompt sends ahead of its fenced question, a
    /// kept session's and a seeded one's alike: the recap of what a seed
    /// left out, then `lead` (the photo lines, the scope's line and "Another
    /// pick"'s steer, the turn's own), then the head
    /// (`followUpPromptHead(referentTitles:)`).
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
        (recap ?? "") + lead + followUpPromptHead(referentTitles: referentTitles)
    }

    /// What every prompt an on-device session streams ends with when the
    /// seam names an answer language: the instructions' own "You MUST respond
    /// in …" (`AskPrompt.instructions`), after the fenced question. Nothing
    /// on Private Cloud Compute, or where the seam names no language.
    ///
    /// **Why the end of the prompt too.** On device the model reads tool
    /// listings in English straight before it answers, and the language is
    /// otherwise said only at the top of the instructions: in the docs
    /// probe's arm B, Korean asks were answered in Korean 38 of 48 times
    /// against main's 48 of 48, one question's first ask 2 of 6. Apple:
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
    static func referentLine(_ titles: [String]) -> String? {
        guard !titles.isEmpty else { return nil }
        return "The previous answer was about these: <rows>\(titleList(titles))</rows>\n" + pronounLine
    }

    /// The steer "Another pick" sends ahead of the question: the reader wants
    /// something other than what the last answer chose, named so the model can
    /// avoid it rather than guess at it.
    ///
    /// Fenced and clamped like every title a prompt carries: the app's own
    /// data, chosen by a model.
    static func rerollSteer(excluding titles: [String]) -> String {
        guard !titles.isEmpty else {
            return "The reader wants a different pick from the one you just gave. Choose another.\n"
        }
        return "The reader wants a different pick. Do not choose these again: <rows>\(titleList(titles))</rows>\n"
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

        var text = "Earlier in this conversation.\n"
        if !titles.isEmpty {
            text += "Already discussed: <rows>\(titleList(titles))</rows>\n"
        }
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

    /// What one more on-device follow-up adds at its worst, in tokens, less
    /// the reply's schema, which `onDeviceTurnReserve(shape:schemaRidesEveryRequest:)`
    /// adds where every request sends it: the follow-up prompt (~220 with
    /// twelve referent titles and a clamped question), two tool calls and
    /// their results (~1,200 when one of them is a twelve-row listing), and
    /// the reply (up to 311 measured). A reply that runs to
    /// `onDeviceAnswerCap` instead takes the ceiling's headroom: a turn
    /// starts at 4,465 of 8,192 at most with `AskReply`'s schema on every
    /// request (5,163 without it), and 4,465 + 1,420 + 698 + 1,024 is 7,607.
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
    /// 698, or `AskProseReply`'s 186, the first prompt ~350), and three turns
    /// ended at 4,272, 5,061 and 5,908, the schema sent with the first alone.
    /// A turn that starts at 74% passes the 75% rule and can end past the
    /// window, and an overflow throws away everything the turn wrote.
    /// Private Cloud Compute's 32K window absorbs the same turn in under 6%, so
    /// its rule is the 75% alone.
    static let onDeviceTurnReserve = 1_800

    /// **Whether every on-device request sends the reply's schema**
    /// (`AskGenerationRequest.includeSchemaInPrompt`), not only a session's
    /// first, unless it would take a request past the window that fits
    /// without it, its session holding it already (`requestFit`). One switch, so the probe can run the other arm
    /// (`AskEngine.sendingTheSchemaOnEveryOnDeviceRequest(_:)` in a test).
    /// Private Cloud Compute's requests are as they were: its first sends the
    /// schema, and a follow-up rides it.
    ///
    /// **Why.** "Analyzing the runtime performance of your Foundation Models
    /// app", *Reduce token consumption*: `includeSchemaInPrompt` "tells the
    /// framework to include information about `Generable` types in your
    /// prompts before processing the request. Doing so improves the output
    /// quality, but requires that the model consumes more input tokens." On
    /// device the format fails on follow-ups as well: continuing next asks
    /// ran away 7 of 39 in Japanese, and 7 of 9 after a runaway (#145). The
    /// cost is the schema on every turn, 698 tokens for `AskReply` and 186
    /// for `AskProseReply`, which the reserve and the seed's budget take
    /// (`onDeviceTurnReserve(shape:schemaRidesEveryRequest:)`,
    /// `seedBudget(contextSize:tier:shape:schemaRidesEveryRequest:sessionCost:)`),
    /// so a conversation rolls over sooner. A seed writes it with its first
    /// prompt alone, as a session's first request would (`AskSession.seed(_:)`).
    static let schemaRidesEveryOnDeviceRequest = true

    /// `shape`'s schema on device, in tokens, by the on-device model's count
    /// (`SystemLanguageModel.tokenCount(for:)`): `AskReply`'s 698 and
    /// `AskProseReply`'s 186. Measured before `AskReply.tiles` took its
    /// bound (`maximumCount`), which adds a few tokens these don't count;
    /// `swift test` can't reach the on-device model to count them again.
    static func onDeviceSchemaTokens(_ shape: AskReplyShape) -> Int {
        switch shape {
        case .full: 698
        case .prose: 186
        }
    }

    /// What one more on-device follow-up adds at its worst, in tokens:
    /// `onDeviceTurnReserve`, and the reply's schema where every request
    /// sends it (`schemaRidesEveryOnDeviceRequest`): 2,498 for `AskReply`,
    /// 1,986 for `AskProseReply`, and 1,800 where only a session's first
    /// request sends it. The documented counts, never a counted one: the
    /// rollover check reads this before every follow-up.
    static func onDeviceTurnReserve(shape: AskReplyShape, schemaRidesEveryRequest: Bool) -> Int {
        onDeviceTurnReserve + (schemaRidesEveryRequest ? onDeviceSchemaTokens(shape) : 0)
    }

    /// The longest on-device answer, in tokens: a guard against a runaway, not
    /// a length rule. The SDK stops a response at the cap without throwing,
    /// which on a runaway is better than the overflow it would otherwise
    /// reach. A streamed answer that reaches it is kept
    /// (`AskReplySnapshot.reachedTokenCap`), truncated only where the cap cut
    /// its prose with nothing to say the model ended it. The engine stops
    /// most runaways before the cap, where they show (`AskRunaway`), so what
    /// it ends now is mostly one that stalls in an answer the turn keeps.
    ///
    /// **Why a kept answer that stalls still runs to it (#151).** In a stall
    /// the snapshots stop, not the prose: in 3 of the 4 stalls in a kept
    /// answer that #145's pilot recorded snapshot by snapshot, the cap's last
    /// snapshot finished the sentence the stall had cut, so the answer reads
    /// as finished, where stopping at the stall would draw it cut mid-word. A
    /// stall in a generation the turn throws away is stopped
    /// (`AskRunaway.watching(_:stallingAfter:isArmed:)`).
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
    /// show, about 1,640, past this cap already. **Why not higher:** a turn may start at 4,465
    /// of 8,192 with `AskReply`'s schema on every request, 5,163 without
    /// (`onDeviceTurnReserve(shape:schemaRidesEveryRequest:)`), and either
    /// way a cap past about 1,600 could overflow the window that the cap is
    /// there to protect.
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
    /// answer (`AskToolCallingProfile`) searched one title at a time when
    /// asked a Japanese follow-up such as "which of those is the oldest": 7
    /// of 40 such follow-ups made 4 or more calls, one made 22 and took
    /// 23.3 s (the architecture trial's re-measure of arm Tp). **Why 3:**
    /// first and next asks alike took a median of one or two calls in
    /// Japanese and English; the most a first ask made was 4, searching each
    /// of the demo's four kinds in turn, which this cuts to 3. The rule run
    /// that judges the whole change measures whether 3 holds, and this is the
    /// one place it is set.
    ///
    /// **It binds where the calls run** (`AskLimitedTool`): a step's
    /// parallel calls past it never reach the host's tool.
    static let onDeviceToolCallsPerRequest = 3

    /// How a follow-up on a session that holds the thread's rows may call its
    /// tools: a kept conversation's, or a seed's that carried the rows,
    /// unless the app retrieved for it (`AskEngine.stream`). One switch, so
    /// the probe can run the other.
    enum ThreadFollowUpTools: Sendable, Equatable {
        /// The model decides, as on any request, within the request's limit
        /// (`onDeviceToolCallsPerRequest`).
        case allowed
        /// No call (`maximumToolCalls` 0, which `AskToolCalling.mode` makes
        /// `.disallowed`): the model answers from the thread's rows.
        case disallowed
    }

    /// **The model decides whether a follow-up on the thread's rows calls a
    /// tool.** "Expanding generation with tool calling", *Configure the tool
    /// calling mode*: "By default, the model decides whether to call a tool
    /// based on the prompt", and "Use `.disallowed` when you know the model
    /// already has enough context in the session to respond without calling
    /// any tools." The engine can't know that of a follow-up that changes the
    /// subject, short of reading its words (house rule 7). In the docs
    /// probe, follow-ups run `.disallowed` that changed the subject answered
    /// from the wrong rows: they named the right item 1 time in 20, against
    /// main's 10 in 20 with its tools allowed, and as they named a row the
    /// thread had read, the grounding check kept them. Allowed, the model
    /// searched on a change of subject and seldom on a follow-up about the
    /// same rows (2 of 57 outside English); the final rule run's 77 searches
    /// in 77 follow-ups came from each request's required first call, not
    /// from `.allowed`. A follow-up that calls nothing and names none of the
    /// thread's rows is still asked again with a call.
    static let threadFollowUpTools = ThreadFollowUpTools.allowed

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
    static let toolCallLimitLine = "Not run: this request has reached its limit of tool calls."

    /// Whether the next turn should roll the session over before sending, by
    /// the tier's own window.
    ///
    /// Private Cloud Compute rolls over at three quarters of its window. On
    /// the device the same rule stands, and a session also rolls over when one
    /// more worst-case turn in `shape`
    /// (`onDeviceTurnReserve(shape:schemaRidesEveryRequest:)`) would end past
    /// `onDeviceCeiling`: an early, cheap rollover beats an overflow that costs
    /// the whole turn.
    static func shouldRollOver(
        usedTokens: Int?, contextSize: Int?, tier: AskTier, shape: AskReplyShape, schemaRidesEveryRequest: Bool
    ) -> Bool {
        guard shouldRollOver(usedTokens: usedTokens, contextSize: contextSize) == false else { return true }
        guard tier == .onDevice, let usedTokens, let contextSize, contextSize > 0 else { return false }
        let reserve = onDeviceTurnReserve(shape: shape, schemaRidesEveryRequest: schemaRidesEveryRequest)
        return Double(usedTokens + reserve) > Double(contextSize) * onDeviceCeiling
    }

    // MARK: - The seed

    /// An on-device session's fixed cost before its first prompt, in tokens,
    /// measured on a domain with ten tools: instructions 612, the tools
    /// 1,898 and `AskReply`'s schema 698. A seed's first prompt carries the
    /// schema, as a session's first request does (`AskSession.seed(_:)`).
    ///
    /// **The fallback, where the session's own count isn't there**
    /// (`AskSession.fixedTokenCost(for:)`): Private Cloud Compute's sessions,
    /// a host's, any on watchOS, and an on-device count that failed or ran
    /// past the turn's deadline. A domain with three tools is then budgeted
    /// as one with ten, and an older exchange a larger seed would have held
    /// goes to the recap. Measured before `AskReply.tiles` took its bound,
    /// which adds a few tokens it doesn't count.
    static let onDeviceSessionCost = 3_210

    /// What one on-device follow-up added to its session, in tokens, at the
    /// most of three measured: 712, 789 and 847, each sent without the
    /// reply's schema.
    static let onDeviceMeasuredTurn = 850

    /// The most a seed may hold, in tokens, for a session on `tier` whose
    /// window is `contextSize`, whose turns ask for `shape` and whose fixed
    /// cost is `sessionCost`, or nil where the window is unknown, when the
    /// record is the only bound. The seed is then planned in the same
    /// measure as `sessionCost`: counted by the session's model where it
    /// counted that (`AskSession.fixedTokenCost(for:)`), estimated from
    /// characters (`estimatedTokens(_:withToolEntries:)`) against the
    /// measured `onDeviceSessionCost` where it didn't.
    ///
    /// **On device, where a seeded session starts no fuller than a kept one
    /// can go on from**: the session's fixed cost and the seed end at the
    /// line a turn may start at (85% of the window less the reserve,
    /// `onDeviceTurnReserve(shape:schemaRidesEveryRequest:)`). Where every
    /// request sends the reply's schema (`schemaRidesEveryOnDeviceRequest`),
    /// that is 6,963 − 2,498 − 3,210 = 1,255 tokens for `AskReply` on 8,192
    /// (1,767 for `AskProseReply`, whose fixed cost this still takes as
    /// `AskReply`'s, 512 more than it is), and the seeded session rolls over
    /// after its first turn. Allowing for a second turn as well
    /// (`onDeviceMeasuredTurn`, 850 without the schema, 1,548 with it) would
    /// leave −293, nothing to seed. Where only a session's first request
    /// sends it, one measured follow-up fits too: 6,963 − 1,800 − 3,210 −
    /// 850 = 1,103, and the seeded session takes a second turn before it
    /// rolls over and seeds again.
    ///
    /// **Its worst turn doesn't fit with the schema on every request.** Its
    /// follow-up prompt (about 220), a first reply to the answer cap (1,024),
    /// the app's rows for the grounded retry (about 1,200) and the re-ask to
    /// the cap again come to 7,781 with the session's cost and a 1,103 seed;
    /// with a 1,255 seed and the schema on both requests (698 each), 9,329,
    /// past the window, and 8,631 without the re-ask's. Each before a recap
    /// of what the seed left out and the re-ask's domain lines. So every
    /// request is measured before it is sent (`requestFit`), and a re-ask
    /// that can't fit is asked on a new session seeded to fit it
    /// (`reAskSeedBudget`).
    ///
    /// **On Private Cloud Compute, half of what a session may reach before
    /// it rolls over**, the other half for its turns: a record of three
    /// exchanges fits it many times over.
    static func seedBudget(
        contextSize: Int?, tier: AskTier, shape: AskReplyShape, schemaRidesEveryRequest: Bool,
        sessionCost: Int = onDeviceSessionCost
    ) -> Int? {
        guard let contextSize, contextSize > 0 else { return nil }
        switch tier {
        case .onDevice:
            let reserve = onDeviceTurnReserve(shape: shape, schemaRidesEveryRequest: schemaRidesEveryRequest)
            // A second turn is allowed for only where it fits beside the
            // schema's cost on the first.
            let secondTurn = schemaRidesEveryRequest ? 0 : onDeviceMeasuredTurn
            return max(0, Int(Double(contextSize) * onDeviceCeiling) - reserve - sessionCost - secondTurn)
        case .privateCloud:
            return Int(Double(contextSize) * rolloverFraction) / 2
        }
    }

    /// How a request on device fits its session's window, measured before
    /// it is sent (`requestFit(held:prompt:schema:schemaDroppable:window:)`).
    enum RequestFit: Sendable, Equatable {
        /// As it is.
        case fits
        /// Only without the reply's schema, which the session holds already.
        case fitsWithoutSchema
        /// Not at all: it isn't sent.
        case overflows
    }

    /// **Whether a request can be counted past the window before it is
    /// sent**: what the session holds (`held`: its usage once it has
    /// answered, else its fixed cost and its seed), the request's prompt, the
    /// reply's schema where the request sends it on top of what the session
    /// holds (`schema`, nil where it sends none, or where `held` already
    /// counts it, as a fresh session's fixed cost counts its first
    /// request's), and a reply to `onDeviceAnswerCap`, the most the request
    /// may write. What its tools return can't be counted before it runs, and
    /// isn't: the rollover's reserve allows for it
    /// (`onDeviceTurnReserve(shape:schemaRidesEveryRequest:)`), and a request
    /// it takes past the window overflows as before.
    ///
    /// **The schema is the part that can go**, where the session holds it
    /// already (`schemaDroppable`): a seed's first prompt, or a request it
    /// has answered, carried it. "If you've already made a similar request
    /// or provided examples in your instructions, you can exclude the schema
    /// in subsequent requests. Excluding the schema removes redundant schema
    /// information and can save hundreds of tokens per request" ("Analyzing
    /// the runtime performance of your Foundation Models app", *Reduce token
    /// consumption*), and `includeSchemaInPrompt`'s own page makes the same
    /// exception for "when the model has knowledge about the expected
    /// response format, either because it has been trained on it, or because
    /// it has seen exhaustive examples during this session". A request that
    /// doesn't fit even so is never sent: "After reaching the context size,
    /// the session can no longer process additional requests and throws an
    /// `LanguageModelError.contextSizeExceeded(_:)` error" ("Managing the
    /// context window", *Understand tokens and the context window*), and an
    /// overflow throws away everything the turn wrote.
    static func requestFit(held: Int, prompt: Int, schema: Int?, schemaDroppable: Bool, window: Int) -> RequestFit {
        let without = held + prompt + onDeviceAnswerCap
        if without + (schema ?? 0) <= window { return .fits }
        if schema != nil, schemaDroppable, without <= window { return .fitsWithoutSchema }
        return .overflows
    }

    /// The most a seed may hold, in tokens, for a new session the grounded
    /// retry's re-ask runs on when the session it was asked on can't fit it
    /// (`requestFit`): the window less the session's fixed cost
    /// (`sessionCost`), the re-ask's prompt, its schema and a reply to the
    /// cap, so the re-ask fits as it is. Nil where the window is unknown.
    /// What follows the re-ask on that session rolls over by the usual rule.
    static func reAskSeedBudget(contextSize: Int?, sessionCost: Int, prompt: Int, shape: AskReplyShape) -> Int? {
        guard let contextSize, contextSize > 0 else { return nil }
        return max(0, contextSize - sessionCost - prompt - onDeviceSchemaTokens(shape) - onDeviceAnswerCap)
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
        let reply = exchange.reply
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
    /// exchange of a seed is. An exchange that doesn't fit ends the seed, so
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
            newest.exchange = newest.exchange.carrying([])
            spent = cost(newest.exchange)
        }
        guard spent <= limit else { return ([], record.map(\.tail)) }
        var seeded = [newest]
        var older = record.dropLast()
        while var next = older.last {
            next.exchange = next.exchange.carrying([])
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
        if !newest.toolEntries.isEmpty { candidates.append(newest.carrying([])) }
        candidates += record.dropLast().reversed().map { $0.exchange.carrying([]) }
        return candidates
    }
}

#endif
