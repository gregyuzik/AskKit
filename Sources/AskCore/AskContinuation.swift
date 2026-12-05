#if canImport(FoundationModels) && !os(tvOS)

import Foundation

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

    /// An exchange: a question, its answer and the titles of the rows it
    /// showed.
    public init(question: String, answer: String, rowTitles: [String]) {
        self.question = question
        self.answer = answer
        self.rowTitles = rowTitles
    }
}

/// One open thread: the tier it runs on, the session its turns append to, the
/// collector each turn records into, and what has been said.
nonisolated struct AskConversation<Row: AskRow>: Sendable {
    let tier: AskTier
    let box: AskSessionBox
    let collector: AskCollector<Row>
    /// The relay THIS session's tools were built around. It can't be minted per
    /// turn: the tool set is fixed for the session's life, so a fresh relay is
    /// one no tool holds and a follow-up's wait row goes silent.
    let relay: AskActivityRelay
    var turns: Int
    /// Newest last, capped at `AskContinuation.recapDepth`. Each exchange
    /// holds its tiles' titles; `recapTail` widens the newest.
    var tail: [AskThreadTail]
    /// The app searched for the model on this conversation, so it is grounded
    /// for as long as the conversation lives.
    ///
    /// For its whole life, not one turn: the rows the app found sit in this
    /// session's transcript, and its model has already answered once without
    /// searching. A follow-up it answers from those rows, calling no tool and
    /// naming no row the thread has read, would otherwise be discarded as
    /// ungrounded.
    var appRetrieved: Bool
    /// A turn on this session failed, or the deadline gave up on a generation
    /// that may still be writing on it, so its transcript can't be trusted:
    /// the next question starts fresh with the recap rather than building on it.
    var needsFreshSession: Bool
    /// What the last answer was about, as the DOMAIN reads it: tiles for one
    /// domain, tiles or else the rows its prose names for another. A
    /// follow-up's "those" resolves against exactly this list, so it is stored
    /// rather than re-derived from the tail, where the engine records only the
    /// tiles' titles.
    var lastReferent: [String]

    init(
        tier: AskTier,
        box: AskSessionBox,
        collector: AskCollector<Row>,
        relay: AskActivityRelay,
        turns: Int = 0,
        tail: [AskThreadTail] = [],
        appRetrieved: Bool = false,
        needsFreshSession: Bool = false,
        lastReferent: [String] = []
    ) {
        self.tier = tier
        self.box = box
        self.collector = collector
        self.relay = relay
        self.turns = turns
        self.tail = tail
        self.appRetrieved = appRetrieved
        self.needsFreshSession = needsFreshSession
        self.lastReferent = lastReferent
    }

    mutating func remember(_ entry: AskThreadTail) {
        tail.append(entry)
        if tail.count > AskContinuation.recapDepth {
            tail.removeFirst(tail.count - AskContinuation.recapDepth)
        }
    }

    /// The tail as a recap, or a hand-down, is told it: the newest exchange's
    /// titles widened with the last answer's referent, the way AskUI's store
    /// widens the newest exchange of a thread read back from disk. A count or
    /// a yes-or-no shows no tiles, and the rows its prose named are the only
    /// titles it has: kept to the tiles, the recap after a stop, a rollover
    /// or a hand-down would name none of them, where the same thread after a
    /// relaunch names them all.
    var recapTail: [AskThreadTail] {
        guard let newest = tail.last else { return tail }
        return tail.dropLast() + [AskThreadTail(
            question: newest.question, answer: newest.answer,
            rowTitles: AskContinuation.widened(newest.rowTitles, with: lastReferent)
        )]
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
    /// question, its answer's prose and its tiles' titles, the newest's
    /// widened with `referent` of its answer, as the engine keeps its own.
    ///
    /// **The prose as the engine keeps it now** (`recapProse(of:)`), without
    /// what the reply's structure left after it, which a chat an earlier
    /// build saved can still hold, so the recap doesn't teach the model the
    /// slip again. An answer with no prose before that structure doesn't
    /// enter, as one with none at all doesn't.
    package static func tail<Row: AskRow>(
        from entries: [AskThreadEntry<Row>],
        referent: (AskAnswer<Row>) -> [String]
    ) -> [AskThreadTail] {
        let answered = Array(
            entries
                .compactMap { entry -> (question: String, answer: AskAnswer<Row>, prose: String)? in
                    guard let answer = entry.answer else { return nil }
                    let prose = recapProse(of: answer)
                    guard entersTail(tier: entry.tier, prose: prose) else { return nil }
                    return (entry.question, answer, prose)
                }
                .suffix(recapDepth)
        )
        return answered.enumerated().map { index, exchange in
            let titles = exchange.answer.tiles.map(\.displayTitle)
            return AskThreadTail(
                question: exchange.question, answer: exchange.prose,
                rowTitles: index == answered.count - 1 ? widened(titles, with: referent(exchange.answer)) : titles
            )
        }
    }

    /// An answer's prose as a recap sends it: cut as the engine cuts a
    /// finished reply (`AskPrompt.finishedText`) or a truncated one's last
    /// partial (`AskPrompt.partialText`). Prose this build kept is as either
    /// cut leaves it. A finished answer an earlier build saved shows its
    /// prose as saved, since that may be a refine pass's, the domain's own
    /// words (`AskThreadEntry.proseReadBack(text:answer:tier:)`), but a
    /// recap is no reader's to see, and a domain's words the cut would
    /// shorten there cost the model nothing it needs.
    static func recapProse<Row: AskRow>(of answer: AskAnswer<Row>) -> String {
        answer.isTruncated ? AskPrompt.partialText(answer.text) : AskPrompt.finishedText(answer.text)
    }

    /// `tail` with `exchange` as its newest, its titles widened with
    /// `referent`, held to `recapDepth`: a stopped exchange joining a tail
    /// with no kept conversation to remember it.
    static func appending(_ exchange: AskThreadTail, widenedWith referent: [String], to tail: [AskThreadTail]) -> [AskThreadTail] {
        let newest = AskThreadTail(
            question: exchange.question, answer: exchange.answer,
            rowTitles: widened(exchange.rowTitles, with: referent)
        )
        return Array((tail + [newest]).suffix(recapDepth))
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
    /// than an inference.
    static func followUpPrompt(question: String, referentTitles: [String]) -> String {
        var text = ""
        if !referentTitles.isEmpty {
            text += "The answer you just gave was about these: <rows>\(titleList(referentTitles))</rows>\n"
            text += pronounLine
        }
        text += AskPrompt.fencedQuestion(question)
        return text
    }

    /// What a fresh session that opens with a recap is told the last answer
    /// was about, ahead of the question, and what the grounded retry's
    /// planner and re-ask are told with it: the newest exchange's titles,
    /// widened with its referent (`AskConversation.recapTail`), or nil when it
    /// named none.
    ///
    /// **The follow-up's referent, said of an answer this session didn't
    /// give.** A fresh session's model has only the recap's word for it, and
    /// the planner is a session of its own with no recap at all. Without it,
    /// "which of those is the oldest?" plans a search of the whole collection
    /// and is answered about all of it (#159): asked in Japanese on a fresh
    /// session, 13 of 14 such follow-ups were, against 1 in 10 continuing.
    /// Said whatever the question, as the follow-up's line is: whether a
    /// question refers back is the model's to read, never a word list's
    /// (house rule 7).
    static func referentLine(_ titles: [String]) -> String? {
        guard !titles.isEmpty else { return nil }
        return "The previous answer was about these: <rows>\(titleList(titles))</rows>\n" + pronounLine
    }

    /// The steer "Another pick" sends ahead of the question: the reader wants
    /// something other than what the last answer chose, named so the model can
    /// avoid it rather than guess at it.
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

    /// What one more on-device follow-up adds at its worst, in tokens: the
    /// follow-up prompt (~220 with twelve referent titles and a clamped
    /// question), two tool calls and their results (~1,200 when one of them
    /// is a twelve-row listing), and the reply (up to 311 measured). A reply
    /// that runs to `onDeviceAnswerCap` instead takes the ceiling's headroom:
    /// a turn starts at 5,163 of 8,192 at most, and 5,163 + 1,420 + 1,024 is
    /// 7,607.
    ///
    /// **Why the 75% rule isn't enough on device.** Measured on a domain with
    /// ten tools: a session's fixed cost is ~3,560 of the 8,192 tokens before
    /// any tool runs (instructions 612, ten tools 1,898, `AskReply`'s schema
    /// 698, or `AskProseReply`'s 186, the first prompt ~350), and three turns
    /// ended at 4,272, 5,061 and 5,908. A turn that starts at 74% passes the
    /// 75% rule and can end past the window, and an overflow throws away
    /// everything the turn wrote.
    /// Private Cloud Compute's 32K window absorbs the same turn in under 6%, so
    /// its rule is the 75% alone.
    static let onDeviceTurnReserve = 1_800

    /// The longest on-device answer, in tokens: a guard against a runaway, not
    /// a length rule. The SDK stops a response at the cap without throwing,
    /// which on a runaway is better than the overflow it would otherwise
    /// reach. A streamed answer that reaches it is kept
    /// (`AskReplySnapshot.reachedTokenCap`), truncated only where the cap cut
    /// its prose with nothing to say the model ended it.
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
    /// **Why not lower, though a runaway's time falls with it (#151).** A
    /// legitimate reply can be far longer than any measured, which had the
    /// demo's short English titles. Counted with the on-device tokenizer, a
    /// reply of three sentences naming two 60-character titles each, with
    /// eight tiles of such titles and two 80-character follow-ups, is about
    /// 880 tokens in kanji or Traditional Chinese and 810 in Japanese; with no
    /// tiles, 455 to 493; with the 24 tiles an answer may show, about 1,640,
    /// past this cap already. **Why not higher:** a turn may start at 5,163
    /// of 8,192 (`onDeviceTurnReserve`), and a cap past about 1,600 could
    /// overflow the window that the cap is there to protect.
    static let onDeviceAnswerCap = 1_024

    /// The longest on-device planner reply, in tokens. The planner writes a
    /// handful of search arguments. A plan that reaches it fails the grounded
    /// retry (`AppleAskSession.plan(_:instructions:prompt:)` says why).
    static let onDevicePlanCap = 256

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
}

#endif
