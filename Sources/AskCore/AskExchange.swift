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
    /// The reply as the reader was shown it, every field of `shape` set: the
    /// answer's prose, the question kind it used (`other` where it chose
    /// none), whether it showed every match, the titles of the tiles it
    /// showed, and the chips it showed, a follow-ups request's included
    /// (`AskFollowUpsRequest`). A `.prose` reply holds its answer and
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

    init(tail: AskThreadTail, exchange: AskExchange, session: (any AskSession)? = nil, appRetrieved: Bool = false) {
        self.tail = tail
        self.exchange = exchange
        self.session = session
        self.appRetrieved = appRetrieved
    }

    /// An exchange read back from disk (`AskEngine.resume(from:)`), which
    /// kept its question, its prose and its titles: its question fenced as
    /// the prompt, and its prose and titles as the reply, with no kind and
    /// no chips, which the tail doesn't keep. A seed of it holds no rows.
    init(restoring tail: AskThreadTail, shape: AskReplyShape) {
        self.init(tail: tail, exchange: AskExchange(
            prompt: AskPrompt.fencedQuestion(tail.question),
            reply: AskReplySnapshot(answer: tail.answer, tiles: tail.rowTitles),
            shape: shape
        ))
    }
}

#endif
