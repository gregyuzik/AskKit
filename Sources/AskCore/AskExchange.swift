#if canImport(FoundationModels) && !os(tvOS)

public import FoundationModels

/// One exchange of a thread as the engine records it, which a session the
/// engine has just built is seeded with before its first request
/// (`AskSession.seed(_:)`): the prompt as the engine sent it, the tool calls
/// and outputs of the newest exchange, and the reply the reader was shown.
///
/// **The engine owns the conversation, and a session is a rendering of it.**
/// A healthy session goes on from its own transcript. Where it can't, after a
/// runaway, a stop, the token cap, a failure, the deadline, a rollover, a
/// hand-down or a relaunch, the engine builds a new session and writes these
/// into it, where it used to start one with a recap in its first prompt.
/// What "those" refers to is then in the transcript, as the model wrote it.
///
/// **The reply is always whole**, every field of `shape`, as the reader was
/// shown them: a runaway's text never enters, and a field the reply never
/// reached is written empty, never left out. #145's trial saw a response
/// that held only its answer teach the next reply to write only an answer,
/// and close it with `」}<ctrl46>}`.
nonisolated public struct AskExchange: Sendable, Equatable {
    /// The prompt as the engine sent it, without its photo lines: a seeded
    /// prompt carries no picture, and may land on a tier that reads none.
    /// For an exchange read back from disk, which kept no prompt, its
    /// question, fenced as the engine fences one.
    public let prompt: String
    /// The tool calls the exchange made and their outputs, as its session's
    /// transcript held them (`AskSession.newestToolEntries()`): the rows it
    /// read. Only the newest exchange of a seed carries them, and only where
    /// they fit the window; empty otherwise.
    public let toolEntries: [Transcript.Entry]
    /// The reply as the thread keeps it, every field of `shape` set: the
    /// answer's prose as the reader was shown it, the question kind it used
    /// (`other` where it chose none), whether it showed every match, the
    /// titles of the tiles it showed, and its chips, a follow-ups request's
    /// included (`AskFollowUpsRequest`), which may be one run for the seed
    /// alone and never shown. A `.prose` reply holds its answer and
    /// follow-ups alone, as `AskProseReply` does.
    public let reply: AskReplySnapshot
    /// The reply the exchange was asked for: `AskReply` for `.full`,
    /// `AskProseReply` for `.prose`.
    public let shape: AskReplyShape

    /// An exchange: its prompt as sent, the newest one's tool entries, and
    /// its reply, which is written with every field of `shape`.
    public init(prompt: String, toolEntries: [Transcript.Entry] = [], reply: AskReplySnapshot, shape: AskReplyShape) {
        self.prompt = prompt
        self.toolEntries = toolEntries
        self.reply = Self.whole(reply, shape: shape)
        self.shape = shape
    }

    /// This exchange with `entries` as its tool entries.
    func carrying(_ entries: [Transcript.Entry]) -> AskExchange {
        AskExchange(prompt: prompt, toolEntries: entries, reply: reply, shape: shape)
    }

    /// This exchange with `followUps` as its reply's chips, every other field
    /// kept: the chips a follow-ups request gave a reply the reader was shown
    /// with none, for the seed alone (`AskEngine.warmThread`).
    func replying(followUps: [String]) -> AskExchange {
        var reply = reply
        reply.followUps = followUps
        return AskExchange(prompt: prompt, toolEntries: toolEntries, reply: reply, shape: shape)
    }

    /// `reply` with every field of `shape`: one it never reached is written
    /// empty (a kind of `other`, no every-match, no tiles, no follow-ups),
    /// and a `.prose` reply keeps its answer and follow-ups alone.
    static func whole(_ reply: AskReplySnapshot, shape: AskReplyShape) -> AskReplySnapshot {
        switch shape {
        case .full:
            AskReplySnapshot(
                answer: reply.answer ?? "",
                questionKind: reply.questionKind ?? AskQuestionKind.other.rawValue,
                showsEveryMatch: reply.showsEveryMatch ?? false,
                tiles: reply.tiles ?? [],
                followUps: reply.followUps ?? []
            )
        case .prose:
            AskReplySnapshot(answer: reply.answer ?? "", followUps: reply.followUps ?? [])
        }
    }

    /// The reply `answer` showed the reader: its prose, its kind, the titles
    /// of its tiles, none where `showsEveryMatch` says it showed every match
    /// (`AskReply.tiles` is empty then), and its chips.
    static func shown<Row: AskRow>(_ answer: AskAnswer<Row>, showsEveryMatch: Bool) -> AskReplySnapshot {
        AskReplySnapshot(
            answer: answer.text,
            questionKind: answer.questionKind?.rawValue,
            showsEveryMatch: showsEveryMatch,
            tiles: showsEveryMatch ? [] : answer.tiles.map(\.displayTitle),
            followUps: answer.followUps
        )
    }
}

/// An exchange in the engine's record of a thread
/// (`AskConversation.record`): what a recap tells of it, the exchange a seed
/// writes, and where the newest's tool entries are read.
nonisolated struct AskRecordedExchange: Sendable {
    /// The exchange as a recap tells it: its question, its prose and its
    /// tiles' titles.
    var tail: AskThreadTail
    /// The exchange as a seed writes it, its tool entries not yet read.
    var exchange: AskExchange
    /// The session the exchange's generation ran on, whose
    /// `AskSession.newestToolEntries()` are its tool entries, where they
    /// weren't read as it was remembered: a stopped turn's, read when a seed
    /// is written. Nil once they were read, for an exchange read back from
    /// disk, and for every exchange but the newest, which carries none.
    var session: (any AskSession)?
    /// Whether the exchange's prompt carries rows the app found for the model
    /// (the grounded retry's re-ask): a session seeded with it holds them, so
    /// it is grounded as the conversation that read them was
    /// (`AskConversation.appRetrieved`).
    var appRetrieved: Bool
    /// Whether the exchange was read back from disk, whose prompt is its
    /// question fenced with nothing after it: a seed ends it with the
    /// session's answer language (`AskContinuation.languageLine(_:tier:)`),
    /// as every prompt the engine sends on device ends, and the record keeps
    /// it as read back.
    var restored: Bool

    init(
        tail: AskThreadTail, exchange: AskExchange, session: (any AskSession)? = nil, appRetrieved: Bool = false,
        restored: Bool = false
    ) {
        self.tail = tail
        self.exchange = exchange
        self.session = session
        self.appRetrieved = appRetrieved
        self.restored = restored
    }

    /// An exchange read back from disk (`AskEngine.resume(from:)`), which
    /// kept its question, its prose, its titles, its chips and its kind: its
    /// question fenced as the prompt, and the rest as the reply, every field
    /// the reader was shown, so the model sees the reply's whole pattern
    /// ("Optimizing key-value caching in language model sessions",
    /// *Consider model accuracy from transcript modification*: "The model
    /// follows patterns established in earlier turns"). A seed of it holds
    /// no rows.
    ///
    /// **A count, a total or a yes-or-no writes no tiles**
    /// (`AskQuestionKind.showNoTiles`): it showed none, and the titles its
    /// tail holds are the rows its prose named, which the store widened it
    /// with for the recap. Whether it showed every match isn't kept, so it
    /// reads as not.
    init(restoring tail: AskThreadTail, shape: AskReplyShape) {
        let showedNoTiles = tail.questionKind.map { AskQuestionKind.showNoTiles.contains(AskQuestionKind(rawValue: $0)) }
        self.init(
            tail: tail,
            exchange: AskExchange(
                prompt: AskPrompt.fencedQuestion(tail.question),
                reply: AskReplySnapshot(
                    answer: tail.answer, questionKind: tail.questionKind,
                    tiles: showedNoTiles == true ? [] : tail.rowTitles, followUps: tail.followUps
                ),
                shape: shape
            ),
            restored: true
        )
    }

    /// This exchange as a seed on a session whose prompts end with
    /// `languageLine` writes it: a restored one's prompt ended with it, and
    /// marked as no longer restored, so a second seed of the copy, the
    /// grounded retry's, doesn't end it twice.
    func seeded(endingWith languageLine: String) -> AskRecordedExchange {
        guard restored, !languageLine.isEmpty else { return self }
        var copy = self
        copy.exchange = AskExchange(
            prompt: exchange.prompt + languageLine, toolEntries: exchange.toolEntries,
            reply: exchange.reply, shape: exchange.shape
        )
        copy.restored = false
        return copy
    }
}

/// Which record a warm session was seeded from (`AskEngine.warmThread`): each
/// exchange's tail and its prompt as the record keeps it. A turn, a stop, a
/// referent, a hand-down or a thread read back changes it, and a warm whose
/// stamp no longer matches the record is never taken. The chips a warm writes
/// for its seed go into the exchange's reply alone, which the stamp doesn't
/// read, so writing them leaves the warm the record it was built from.
nonisolated struct AskRecordStamp: Sendable, Equatable {
    let tails: [AskThreadTail]
    let prompts: [String]

    init(_ record: [AskRecordedExchange]) {
        tails = record.map(\.tail)
        prompts = record.map(\.exchange.prompt)
    }
}

#endif
