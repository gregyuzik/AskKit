#if canImport(FoundationModels) && !os(tvOS)

import Synchronization

/// One turn, as every part of it reads it: what was asked and how, when it
/// has to be over, what of it is on the reader's screen, and where its events
/// go. A hand-down, a rollover and a grounded retry are attempts of the one
/// turn, so they share it, its deadline above all.
nonisolated struct AskEngineTurn<Row: AskRow>: Sendable {
    /// The question as it is asked: what the reader could see of it, clamped.
    /// Where a request asks for several changes, the one the turn is about
    /// (`taking(up:)`).
    private(set) var question: String
    let mode: AskTurnMode
    /// The photos the reader attached, as the host handed them.
    let images: [AskImageAttachment]
    /// The part of what the app holds the question was asked from, if any.
    let scope: String?
    /// The chat the turn was begun in (`AskEngine.reset()` moves it on).
    let chat: Int
    let started: ContinuousClock.Instant
    let deadline: ContinuousClock.Instant
    let drawn: AskDrawn<Row>
    let continuation: AsyncThrowingStream<AskTurnEvent<Row>, any Error>.Continuation
    /// What the screen said of the question beside its words.
    var notes = AskQuestionNotes()
    /// What the app had asked for when this was written, where code couldn't read it
    /// as the answer: whoever answers the turn is held to it.
    var answering: AskAnswerReader?

    /// `step`, which is what the answer to `question` comes to, with the changes
    /// that waited for it: they come after this turn now.
    func goingOn(from question: AskOrderQuestion, to step: AskOrderStep) -> AskOrderStep {
        guard let further = question.further else { return step }
        continuation.yield(.furtherChanges(further))
        guard case .asks(var asks) = step else { return step }
        asks.further = further
        return .asks(asks)
    }

    /// The same turn for the first of `changes`, what a request of several asks
    /// for, with the others to come after it.
    func taking(up changes: [String]) -> Self {
        var turn = self
        turn.question = changes[0]
        turn.notes.isOneOfSeveral = true
        turn.notes.further = AskFurtherChanges(after: changes)
        return turn
    }

    /// The attempt that drew what is on screen is thrown away, and `tier`
    /// answers in its place.
    func restart(on tier: AskTier) {
        drawn.restart()
        continuation.yield(.restarted(tier))
    }

    /// Whether what the turn drew stays, `now`, rather than be taken back for
    /// an attempt with too little of the deadline left to draw its own
    /// (`AskEngine.restartFloor`). A turn that has drawn nothing has nothing
    /// to take back.
    func keepsWhatItDrew(at now: ContinuousClock.Instant) -> Bool {
        !drawn.prose.isEmpty && deadline - now < AskContinuation.restartFloor
    }

    /// What a session on `tier` is sent of the question's photos: a line in
    /// the prompt for each, and each with its label as the seam hands it to
    /// the model, whichever tier it runs on. `tier` is the one the session
    /// runs on (`AskSessionBox.tier`), which the log line names.
    func photos(for tier: AskTier, log: any AskLogSink) -> (lines: [String], sent: [AskImageAttachment]) {
        // Never the label in the log line: it is the app's words for the
        // picture, and they can be the reader's.
        if !images.isEmpty { log.routing("photo sent to \(tier.rawValue)") }
        // What the seam is sent beside each picture, which it hands the model
        // as the picture's label, gets what the prompt's line gives it, the
        // clamp and the redaction: the host's words, which can be the
        // reader's (house rule 3).
        let sent = images.map {
            AskImageAttachment(
                label: AskPrompt.sanitizeForFence(AskPrompt.clamp($0.label, AskPrompt.shortClamp)), image: $0.image
            )
        }
        return (images.map { AskPrompt.photoLine(label: $0.label) }, sent)
    }
}

/// A prompt as its session is sent it, and as the record keeps it.
nonisolated struct AskWrittenPrompt: Sendable, Equatable {
    let sent: String
    /// Without its photo lines (`AskExchange.prompt`).
    let recorded: String

    /// A follow-up's: on a kept session, or on one seeded with the thread's
    /// record, whose `recap` says what the seed left out. `referent` is what
    /// the last answer was about.
    ///
    /// Opened as the warm's prefix is (`AskContinuation.followUpPromptOpening`),
    /// from the same record, with this turn's own lines ahead of the referent:
    /// the photos', then the scope's, ahead of the question as it rides a
    /// fresh prompt, since a shelf's question asked into a kept conversation
    /// is still that shelf's, and "Another pick"'s steer away from the
    /// referent. A turn with none of them opens as its warm's prefix does, so
    /// the warm cached what this sends. Ended with `languageLine`, the answer
    /// language on device, after the question
    /// (`AskContinuation.languageLine(_:tier:)`).
    static func followUp(
        _ turn: AskEngineTurn<some AskRow>, scopeLine: String?, recap: String? = nil, referent: [String],
        photoLines: [String], languageLine: String
    ) -> AskWrittenPrompt {
        let lead = (scopeLine.map { $0 + "\n" } ?? "")
            + (turn.mode == .reroll ? AskContinuation.rerollSteer(excluding: referent) : "")
        let asked = AskPrompt.fencedQuestion(turn.question) + languageLine
        func text(photos: String) -> String {
            AskContinuation.followUpPromptOpening(recap: recap, lead: photos + lead, referentTitles: referent) + asked
        }
        return AskWrittenPrompt(sent: text(photos: photoLines.map { $0 + "\n" }.joined()), recorded: text(photos: ""))
    }

    /// A question's on its own: the domain's `prefix`, `lines`, the photos'
    /// lines, `found`, the rows the app found for it where it searched, and
    /// the question, ended as `followUp` ends.
    static func whole(
        _ question: String, prefix: String, lines: [String], photoLines: [String], found: String? = nil,
        languageLine: String
    ) -> AskWrittenPrompt {
        let rest = [found].compactMap(\.self)
        func text(photos: [String]) -> String {
            AskPrompt.promptText(prefix: prefix, lines: lines + photos + rest, question: question) + languageLine
        }
        return AskWrittenPrompt(sent: text(photos: photoLines), recorded: text(photos: []))
    }
}

/// What one turn has on the reader's screen: the prose of the last `.partial`
/// and the rows of the last `.rowsRead` it sent, since its last `.restarted`,
/// which clears both, as AskUI's store clears them.
///
/// A turn keeps one across its attempts, so the engine can tell a hand-down
/// or a rollover whether there is prose to take back, and a stop which words
/// the reader keeps as its answer. With it goes the generation those words
/// came from (`asked`) and what the last one to end cost (`stats`): a turn's
/// own, never the engine's, since a standalone turn can run beside it.
nonisolated final class AskDrawn<Row: AskRow>: Sendable {
    private let state = Mutex<(prose: String, rows: [Row])>(("", []))

    /// The prose drawn, as the last `.partial` sent it.
    var prose: String { state.withLock { $0.prose } }
    /// The rows read, as the last `.rowsRead` sent them.
    var rows: [Row] { state.withLock { $0.rows } }

    func drew(_ prose: String) {
        state.withLock { $0.prose = prose }
    }

    func read(_ rows: [Row]) {
        state.withLock { $0.rows = rows }
    }

    /// The attempt that drew them was thrown away (`AskTurnEvent.restarted`).
    func restart() {
        state.withLock { $0 = ("", []) }
    }

    /// The generation the turn has in flight, or last had: its prompt as the
    /// record keeps it, the session and collector it runs on, and whether
    /// its prompt carries rows the app found. A stopped turn's exchange
    /// enters the record with them (`AskEngine.stoppedExchange`).
    struct Asked: Sendable {
        let prompt: String
        let session: any AskSession
        let collector: AskCollector<Row>
        let appRetrieved: Bool
    }

    private let asking = Mutex<Asked?>(nil)

    /// The generation the turn has in flight, or last had.
    var asked: Asked? { asking.withLock { $0 } }

    /// A generation is asked.
    func ask(_ asked: Asked) {
        asking.withLock { $0 = asked }
    }

    private let measured = Mutex<AskTurnStats?>(nil)

    /// The stats of the turn's last generation to end, or nil where none has.
    var stats: AskTurnStats? { measured.withLock { $0 } }

    /// A generation ended, with `stats`.
    func finished(with stats: AskTurnStats) {
        measured.withLock { $0 = stats }
    }
}

/// What whoever asks a question knows of it, beside its words.
nonisolated struct AskQuestionNotes: Sendable {
    /// The app wrote it, as a starter is, and knows it for a question.
    var isStarter = false
    /// The chat's cards whose change can be undone, newest first: what "undo
    /// that" is about. Nil where nobody said, and the engine can't know: a
    /// card's undo is kept with the thread, by the screen.
    var undoable: [AskProposal]?
    /// The card the reader chose for themselves, from the list of what the chat
    /// can do, and the things it is about: with one there is nothing to read
    /// and nobody to ask (`AskEngine.offer(_:about:for:)`).
    var chosen: (card: AskProposal, titles: [String])?
    /// It is one change of a request for several, so it isn't read for more.
    var isOneOfSeveral = false
    /// The changes still to come after this one.
    var further: AskFurtherChanges?
}

#endif
