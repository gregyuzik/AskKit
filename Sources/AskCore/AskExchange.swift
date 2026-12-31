#if canImport(FoundationModels) && !os(tvOS)

import Foundation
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
    /// they fit the window; empty otherwise, but for the call that offered a
    /// card, which says what became of it.
    public let toolEntries: [Transcript.Entry]
    /// The reply as the thread keeps it, every field of `shape` set: the
    /// answer's prose as the reader was shown it, the question kind it used
    /// (`other` where it chose none), whether it showed every match, the
    /// titles of the tiles it showed (none for a yes-or-no's, as in a thread
    /// read back from disk), and its chips, a follow-ups request's included
    /// (`AskFollowUpsRequest`). A `.prose` reply holds its answer and
    /// follow-ups alone, as `AskProseReply` does.
    public let reply: AskReplySnapshot
    /// The reply the exchange was asked for: `AskReply` for `.full`,
    /// `AskProseReply` for `.prose`.
    public let shape: AskReplyShape
    /// What became of the card that was this exchange's whole answer, where
    /// its tool entries say it (`telling(_:)`). A seed then writes no reply,
    /// as the model wrote none. Nil otherwise, and `reply` says it.
    private(set) var card: String?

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

    /// This exchange, which ended at a card, with `card`, what became of it
    /// (`AskProposal.told(_:)`), in place of the receipt its tool returned as
    /// the card went up. Unchanged where no output holds AskKit's receipt: a
    /// thread read back from disk, which keeps no calls, or a tool that words
    /// its own. `reply` says it there.
    ///
    /// **In the tool's output, since a reply reads to the model as its own
    /// words**, and it took them up: asked how many books there are after two
    /// cards, it answered "A card returned this: One book found." A tool's
    /// output is "provided back to the model" (`Transcript.ToolOutput`), and a
    /// request a tool ended has no response after it ("FoundationModels
    /// Extended API Documentation", *Tool Calling Mode and Transcript Error
    /// Handling*, `.preserveTranscript`).
    func telling(_ card: String) -> AskExchange {
        var isTold = false
        let entries = toolEntries.map { entry in
            guard case .toolOutput(var output) = entry else { return entry }
            output.segments = output.segments.map { segment in
                guard case .text(var text) = segment,
                      let receipt = [AskProposal.modelReceipt, AskProposal.handOffReceipt].first(where: text.content.contains)
                else { return segment }
                text.content = text.content.replacing(receipt, with: card)
                isTold = true
                return .text(text)
            }
            return .toolOutput(output)
        }
        guard isTold else { return self }
        var told = carrying(entries)
        told.card = card
        return told
    }

    /// This exchange without the rows it read, as a seed writes every one but
    /// its newest: with no tool entries, or, where one says what became of its
    /// card, that call and its output alone.
    var withoutRows: AskExchange {
        guard let card else { return carrying([]) }
        let told = Set(toolEntries.compactMap { entry -> String? in
            guard case .toolOutput(let output) = entry, output.segments.contains(where: {
                if case .text(let text) = $0 { text.content.contains(card) } else { false }
            }) else { return nil }
            return output.id
        })
        var bare = carrying(toolEntries.compactMap { entry in
            switch entry {
            case .toolCalls(let calls):
                let offered = calls.filter { told.contains($0.id) }
                return offered.isEmpty ? nil : .toolCalls(Transcript.ToolCalls(id: calls.id, offered))
            case .toolOutput(let output): return told.contains(output.id) ? entry : nil
            default: return nil
            }
        })
        bare.card = card
        return bare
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
    /// (`AskReply.tiles` is empty then), and its chips. A yes-or-no writes no
    /// tiles, though it may have shown some, as one read back from disk
    /// writes none (`AskRecordedExchange.init(restoring:shape:)`): a seed
    /// reads the same whether or not the app relaunched.
    static func shown<Row: AskRow>(_ answer: AskAnswer<Row>, showsEveryMatch: Bool) -> AskReplySnapshot {
        let writesNoTiles = answer.questionKind.map(AskQuestionKind.numberOrYesNo.contains) == true
        return AskReplySnapshot(
            answer: answer.text,
            questionKind: answer.questionKind?.rawValue,
            showsEveryMatch: showsEveryMatch && !writesNoTiles,
            tiles: showsEveryMatch || writesNoTiles ? [] : answer.tiles.map(\.displayTitle),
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
    /// (`AskQuestionKind.numberOrYesNo`): the titles its tail holds can be the
    /// rows its prose named, which the store widened it with for the recap.
    /// Whether it showed every match isn't kept, so it reads as not.
    init(restoring tail: AskThreadTail, shape: AskReplyShape) {
        let showedNoTiles = tail.questionKind.map { AskQuestionKind.numberOrYesNo.contains(AskQuestionKind(rawValue: $0)) }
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

    /// An order's exchange (`AskOrderDesk`), which no session streamed: the
    /// request as its prompt, fenced as one read back from disk is, and what
    /// the reader was shown as its reply.
    ///
    /// **A card is told as the tool call that would have offered it**, with
    /// AskKit's receipt as its output, so a seed says what became of it where
    /// it says so of every card's (`AskExchange.telling(_:)`).
    init(ordering request: String, answer: AskAnswer<some AskRow>, shape: AskReplyShape) {
        let tail = AskThreadTail(question: request, answer: answer)
        var entries: [Transcript.Entry] = []
        if let card = tail.card {
            let call = Transcript.ToolCall(id: card.id.uuidString, toolName: "offer_card", arguments: GeneratedContent(properties: [:]))
            let receipt = card.kind == .handOff ? AskProposal.handOffReceipt : AskProposal.modelReceipt
            entries = [
                .toolCalls(Transcript.ToolCalls([call])),
                .toolOutput(Transcript.ToolOutput(
                    id: call.id, toolName: call.toolName, segments: [.text(Transcript.TextSegment(content: receipt))]
                ))
            ]
        }
        self.init(
            tail: tail,
            exchange: AskExchange(
                prompt: AskPrompt.fencedQuestion(request), toolEntries: entries,
                reply: AskExchange.shown(answer.replacing(text: tail.answer), showsEveryMatch: false), shape: shape
            ),
            restored: true
        )
    }

    /// This exchange saying what became of `proposal`, where that was its card.
    func settled(_ proposal: AskProposal, with outcome: AskProposalOutcome) -> AskRecordedExchange {
        guard tail.card?.id == proposal.id else { return self }
        var copy = self
        copy.tail = tail.settled(with: outcome)
        var reply = exchange.reply
        reply.answer = copy.tail.answer
        copy.exchange = AskExchange(
            prompt: exchange.prompt, toolEntries: exchange.toolEntries, reply: reply, shape: exchange.shape
        )
        return copy
    }

    /// This exchange saying what became of its card where the tool that
    /// offered it did (`AskExchange.telling(_:)`), as a seed writes it.
    func tellingItsCard() -> AskRecordedExchange {
        guard tail.card != nil else { return self }
        var copy = self
        copy.exchange = exchange.telling(tail.answer)
        return copy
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

#endif
