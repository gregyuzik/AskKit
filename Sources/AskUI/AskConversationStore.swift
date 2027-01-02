#if os(iOS) || os(macOS) || os(visionOS)

import AskActions
// SPI for `AskPrompt.clampQuestion`, which `prefill` clamps a host's question with.
@_spi(AskKitInternal) public import AskCore
public import CoreGraphics
public import Foundation
public import Observation
import os

/// What the store needs from an engine: `AskEngine`, or an engine of a host's
/// own, such as a scripted one for previews and tests.
///
/// **A protocol rather than `AskEngine` outright, so the store is testable
/// without a model.** What the thread shows is decided by what arrives on the
/// event stream: a failure renders beneath the prose the turn had drawn, and a
/// stop settles with that prose as its answer, since nothing shown is taken
/// back (house rule 5). A test that builds the stream by hand pins all of it
/// with a scripted engine and a minimal domain, and never constructs an
/// `AskEngine`, a seam or a model session.
///
/// **What the store relies on:**
/// - `ask` streams one turn's events (`AskTurnEvent`), and the store writes
///   each onto the turn as it arrives:
///   - `.partial` is the whole prose so far, not what was added, and comes
///     only for prose the turn will keep: once the turn is grounded (house
///     rule 2), or from the first token under a policy that keeps answers
///     nothing grounded (`AskGroundingPolicy.notRequired`). The store draws
///     every snapshot it gets.
///   - `.tier` names the tier answering, as `.restarted` does for the one
///     taking over. A turn that never gets one reads as one the domain
///     answered without a model: it is left out of the tail the store hands
///     `resume(from:)`, its thumbs pass `isLatestTurn` false, and the thread
///     says a photo asked with it went unread.
///   - `.rowsRead` is every row read so far, which the wait row counts.
///   - `.restarted` throws away the attempt on screen, and the store clears
///     its prose and the rows it read.
///   - `.answer` settles the turn. A later one replaces it
///     (`AskTurn.revision`). It is shown and saved as the engine gave it, and
///     the thread reads it back as saved: `AskEngine`'s prose and follow-ups
///     are read once, as the model wrote them (`AskReplyReader`), and an
///     engine of a host's own gives its own as it means them shown, its
///     follow-ups `AskAnswer.maxFollowUps` at most, each one line
///     (`AskAnswer.cleanedFollowUps(_:)` holds a model's to that).
/// - The stream finishes after `.answer`, or ends by throwing:
///   - an `AskError`, which the turn shows as its failure, with the coaching
///     under a refused or ungrounded one;
///   - `CancellationError`, for a turn stopped from the engine's side, which
///     the turn settles as a stop the reader didn't ask for.
///
///   Anything else thrown is logged by its tag and shown as
///   `AskError.couldNotAnswer`. A stream that finishes with no answer shows
///   the same failure, and logs nothing.
/// - Letting a stream go should stop its turn. The store lets one go on Stop,
///   New Chat, an earlier chat opened and a newer question, and asks the newer
///   question at once, without waiting for the old turn to wind down.
/// - `stop()` stops the turn in flight. `reset()` ends the chat, so a turn
///   from it writes nothing into the next one. New Chat, Delete All and
///   opening an earlier chat call `stop()` and then `reset()`, and ask
///   nothing more until both have returned: a question asked between them
///   would be the turn the reset cancels.
/// - `status` is kept current on the main actor: the tier caption, the
///   can't-serve first screen and the quota banner read it.
/// - `hasKeptConversation` says whether the engine keeps a conversation. The
///   store reads it as each turn ends, after a reset, a restore and a seed,
///   and as it refreshes, and the follow-up chips of an answer that came on a
///   tier show only while it is true.
///
/// Seven members are required: `ask(_:mode:images:scope:)`, `stop()`,
/// `reset()`, `prewarm()`, `refreshStatus()`, `status` and
/// `hasKeptConversation`. The rest have defaults for an engine with none of
/// what they're for: a limit-increase route, a warm session to drop, a thread
/// to resume, what became of a card and a feedback attachment.
nonisolated public protocol AskAnswering<Row>: Sendable {
    /// The domain's row type, which the turn's events carry.
    associatedtype Row: AskRow

    /// Ask a question, streaming the turn's events. The store asks one turn at
    /// a time: before it asks again, it settles the turn on screen and lets
    /// that turn's stream go.
    ///
    /// `images` are the photos the reader attached. An engine that reads none
    /// fails a question that has one with `AskError.photosNotSupported`,
    /// rather than answer as though it had seen it. `scope` is the part of
    /// what the app holds a host asked the question from
    /// (`AskConversationStore.prefill(_:scope:send:)`), or nil. An engine that
    /// reads no scopes asks without it, since the question stands on its own
    /// words.
    func ask(
        _ question: String,
        mode: AskTurnMode,
        images: [AskImageAttachment],
        scope: String?
    ) -> AsyncThrowingStream<AskTurnEvent<Row>, any Error>
    /// `ask(_:mode:images:scope:)`, told what the store knows of the request
    /// beside its words, which the store calls. `isStarter` is whether the
    /// reader tapped a starter: a question the app wrote, so an engine that
    /// tells orders from questions needn't read it. `undoable` is the thread's
    /// cards whose change can be undone, newest first, which "undo that" is
    /// about. Defaulted to the other, for an engine that tells none.
    func ask(
        _ question: String,
        mode: AskTurnMode,
        images: [AskImageAttachment],
        scope: String?,
        isStarter: Bool,
        undoable: [AskProposal]?
    ) -> AsyncThrowingStream<AskTurnEvent<Row>, any Error>
    /// Ask for the next of the changes an earlier question asked for
    /// (`AskTurnEvent.furtherChanges`), with `further` still to come after it.
    /// The store asks for it once the turn before it is over. Defaulted to asking
    /// it as any question, for an engine that tells of none.
    func ask(change: String, before further: AskFurtherChanges?, scope: String?, undoable: [AskProposal]?) -> AsyncThrowingStream<AskTurnEvent<Row>, any Error>
    /// Put a card on the thread that the reader chose from the list of what the
    /// chat can do, with no model asked: one `.answer` that is the card, and no
    /// `.tier`. `titles` are the things it is about, and `question` what the
    /// turn says was asked. An engine that tells its model what the chat said
    /// tells it this too. Defaulted to the answer alone.
    func offer(_ card: AskProposal, about titles: [String], for question: String) -> AsyncThrowingStream<AskTurnEvent<Row>, any Error>
    /// Stop the turn in flight, if any. The store has already settled the
    /// turn on screen, or emptied the thread, and let its stream go.
    func stop() async
    /// End the chat: the conversation, any warm session and anything resumed
    /// go, a question waiting for the stopped turn stands down, and a turn
    /// still winding down writes nothing into the next chat. Always called
    /// after `stop()`. `hasKeptConversation` reads false after it.
    func reset() async
    /// Warm a session for the next question. The store calls it only once the
    /// reader's question has begun: as they start a draft or first edit one a
    /// host prefilled, and as the screen appears or the app comes back with
    /// their question half-typed.
    /// Called while a young warm session waits, or one is being built, it
    /// should leave that one alone.
    func prewarm() async
    /// Drop a warm session no question took, when the last screen up goes
    /// away, and a warm still being built when it finishes. A kept
    /// conversation stays. Defaulted to nothing, for an engine that warms
    /// nothing.
    func forgetWarmIfEmpty() async
    /// Read every tier's state again into `status`. The store calls it as the
    /// screen appears and as the app comes back to the foreground
    /// (`AskConversationStore.refresh()`).
    func refreshStatus() async

    /// The mirror the screen reads, on the main actor: which tier is next,
    /// why nothing can serve and where the quota stands. An engine that never
    /// updates it leaves the first screen unable to show `.cannotServe`, and
    /// the quota banner with nothing to appear on.
    @MainActor var status: AskModelStatus { get }

    /// Whether a conversation is kept, or a thread's tail waits for the next
    /// session's recap, so a follow-up chip has something to refer to: true
    /// once a model has answered on the chat, or `resume(from:)` has seeded a
    /// tail, and false after `reset()`. The store keeps a copy
    /// (`AskConversationStore.hasKeptConversation`), read as each turn's
    /// stream ends, after `reset()` and `resume(from:)`, and in
    /// `AskConversationStore.refresh()`.
    ///
    /// **Required, and the engine's own.** An engine that never said would
    /// show no follow-up chips of a model's, so there is no default. And it is never the
    /// mirror's: the seam, and its mirror, can be shared, and one engine's
    /// reset, such as an evaluation's, would hide another's chips.
    var hasKeptConversation: Bool { get async }

    /// Open Apple's limit-increase route: what Show options does, on the
    /// quota banner and on the settings card (`AskPrivateCloudCard`). The
    /// button shows only while `status.hasLimitIncreaseSuggestion` is true.
    func showLimitIncrease() async

    /// Carry a thread read back from disk, or an earlier chat opened, into
    /// the engine, so the first question asked on it starts a session with a
    /// recap of what it said. The store passes the last three exchanges a
    /// model answered, newest last, right after `reset()` when a chat opens.
    /// Defaulted: an engine with no memory of its own has nothing to seed.
    /// An engine that seeds one reads `hasKeptConversation` true after it.
    func resume(from tail: [AskThreadTail]) async
    /// What became of the card an answer put up, once the reader has answered
    /// it: `.performing` as they say yes, and what came of it once it is
    /// known. An engine that tells its model what the chat said tells it this
    /// too. Defaulted to nothing.
    func noteOutcome(_ outcome: AskProposalOutcome, of proposal: AskProposal) async

    /// A reader's thumbs on an answer. `isLatestTurn` is true only for the
    /// newest turn, only when a model answered it, and only while the store
    /// keeps feedback attachments (`AskConversationStore.offersFeedback`): it
    /// is the word to take the session's attachment, which the SDK logs and
    /// serializes as it hands it over, so none is taken that nothing keeps.
    /// Returns the attachment when one could be taken, which the store saves
    /// for the diagnostics row to share. Defaulted to none.
    func recordFeedback(_ feedback: AskFeedback, isLatestTurn: Bool) async -> Data?
}

nonisolated extension AskAnswering {
    /// Asks it as any other question.
    public func ask(
        _ question: String,
        mode: AskTurnMode,
        images: [AskImageAttachment],
        scope: String?,
        isStarter: Bool,
        undoable: [AskProposal]?
    ) -> AsyncThrowingStream<AskTurnEvent<Row>, any Error> {
        ask(question, mode: mode, images: images, scope: scope)
    }

    /// Asks it as any other question.
    public func ask(change: String, before further: AskFurtherChanges?, scope: String?, undoable: [AskProposal]?) -> AsyncThrowingStream<AskTurnEvent<Row>, any Error> {
        ask(change, mode: .conversation, images: [], scope: scope, isStarter: false, undoable: undoable)
    }

    /// The card as the turn's answer, and nothing kept of it.
    public func offer(_ card: AskProposal, about titles: [String], for question: String) -> AsyncThrowingStream<AskTurnEvent<Row>, any Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.answer(AskAnswer(text: "", proposal: card)))
            continuation.finish()
        }
    }

    /// Does nothing. An engine with no route to offer leaves
    /// `status.hasLimitIncreaseSuggestion` false, so Show options never
    /// shows.
    public func showLimitIncrease() async {}

    /// Does nothing: an engine that warms nothing has nothing to drop.
    public func forgetWarmIfEmpty() async {}

    /// Does nothing: an engine with no memory of its own has nothing to seed.
    public func resume(from tail: [AskThreadTail]) async {}

    /// Does nothing: an engine with no memory of its own has nothing to tell.
    public func noteOutcome(_ outcome: AskProposalOutcome, of proposal: AskProposal) async {}

    /// Takes no attachment, and returns nil.
    public func recordFeedback(_ feedback: AskFeedback, isLatestTurn: Bool) async -> Data? { nil }
}

/// `AskEngine` meets every requirement with a member of its own, so none of the
/// defaults apply to it.
extension AskEngine: AskAnswering {}

/// The Ask thread: the turns, the turn in flight, and the draft in the composer.
///
/// **One per app, held by the app.** A generic type can't have a `static let
/// shared`, and it shouldn't: the iOS `TabView` keeps a tab alive across
/// switches, but a Mac `NavigationSplitView` rebuilds its detail on every
/// sidebar change, so a thread owned by the view would vanish because the
/// reader glanced at another screen. The app owns one instance for the
/// process; a turn in flight keeps running while the reader is elsewhere, and
/// its answer is there on return. Two alive over one thread, such as one per
/// window, write the same files and lose whichever chat saved first: the
/// second is logged as a fault.
///
/// **Nothing the thread has shown is ever taken back** (house rule 5). A
/// failure renders beneath the prose the turn had already written, and a
/// stopped turn keeps its text as its answer. Every mutation happens here, so
/// the view stays a rendering of this state.
///
/// **One exception: `.restarted`.** A hand-down, or a follow-up that outgrew
/// its window and is asked again on a fresh session, clears the prose the
/// abandoned attempt had drawn, grounded or not. The question is asked again
/// from the start on another model or another session, and the answer it
/// gets is the turn's whole answer, sent as whole snapshots: kept, the old
/// prose would only be swapped out under the reader's eyes at the new
/// attempt's first words, and a Stop before them would keep, as the turn's
/// answer, half of one from an attempt that was thrown away.
@Observable
@MainActor
public final class AskConversationStore<Domain: AskDomain>: AskChatScreen {
    /// The domain's row type.
    public typealias Row = Domain.Row
    /// One question and what came back for it.
    public typealias Turn = AskTurn<Row>

    /// Every turn on the thread, oldest first, so the turn in flight is last.
    ///
    /// It changes with every streamed snapshot, so a view that needs only
    /// whether there are turns, or which is newest, reads `hasTurns` or
    /// `lastTurnID`, which change only with the thread's shape.
    public private(set) var turns: [Turn] = [] {
        // Runs on every change to the thread, in place or whole: the macro
        // runs it for `update`'s in-place write as for an append. The shape is
        // published only when it moves, and `shape` says why the screen reads
        // that instead.
        didSet { shape = ThreadShape(turns) }
    }
    /// Whether a turn is in flight: from the question until its stream ends,
    /// which is a moment after its answer lands. A question waiting for the
    /// saved thread to be read, or for the chat to change (New Chat, Delete
    /// All Chats, an earlier chat opening), counts. The composer's button is
    /// Stop meanwhile.
    public private(set) var isThinking = false
    /// The composer's text. Lives here so a half-typed question survives a trip
    /// to another screen.
    ///
    /// A host putting a question here goes through `prefill(_:scope:send:)`,
    /// which sets the scope with it: a write of its own keeps whatever scope a
    /// prefill left, unless it empties the field. The reader's own question
    /// beginning here warms a session for it while the screen is up
    /// (`prewarm()`); a prefill alone warms nothing.
    public var draft: String = "" {
        didSet {
            composerRevision &+= 1
            // A draft emptied is a new question, whatever the reader goes on to
            // type: the scope a host left with it goes too.
            if draft.isEmpty { draftScope = nil }
            // The reader's question has begun (typed, or put back by Edit &
            // Resend or by a Stop before it was asked), so warm the session it
            // will run on. Once per question, not per keystroke: only the edge
            // into the reader's own draft warms. A prefill isn't that edge: a
            // link can come from anywhere, and a warm on Private Cloud Compute
            // spends a request of the reader's quota though they sent nothing.
            // Their first edit of it is.
            let wasReaders = draftIsReaders
            draftIsReaders = !draft.isEmpty && !isPrefilling
            if draftIsReaders, !wasReaders, wantsWarm {
                Task { [engine] in await engine.prewarm() }
            }
        }
    }
    /// Whether the draft is the reader's own: typed, edited or put back by
    /// Edit & Resend or a Stop, rather than left by a prefill they haven't
    /// touched.
    /// Only the reader's own draft warms a session.
    @ObservationIgnored private var draftIsReaders = false
    /// True while `prefill(_:scope:send:)` writes the draft, so the write
    /// isn't taken for the reader's.
    @ObservationIgnored private var isPrefilling = false
    /// The scope `prefill(_:scope:send:)` left with the draft, for the question
    /// the reader sends from it, edited or not, but not once emptied.
    @ObservationIgnored private var draftScope: String?
    /// Bumped by every write to the draft or the photo waiting with it, so an
    /// earlier chat opening can tell whether anything has reached the
    /// composer since the reader's tap, and empty it only if nothing has
    /// (`open`): a question Stop gave back meanwhile, or one typed or
    /// prefilled, is newer than the chat they chose. A count, not the
    /// composer's contents at the tap, since the question Stop gives back
    /// can be the very words the composer held then.
    @ObservationIgnored private var composerRevision = 0
    /// Bumped every time the thread is emptied, by New Chat or Delete All, so
    /// the composer can take focus the instant a new chat opens: the composer
    /// of the screen that emptied it, or every screen's where the host did. A
    /// count rather than a flag: two New Chat taps in a row are two events,
    /// and a flag would only be one. Not for an earlier chat opened
    /// (`openThread(_:)`), which is there to be read: on a phone the keyboard
    /// would come up over it.
    private(set) var threadGeneration = 0
    /// The screen whose New Chat or Delete All bumped `threadGeneration` last,
    /// or nil where the host called `startOver()` or `deleteAllThreads()`
    /// itself, as the Mac's menu bar item does. Only that screen takes the
    /// focus for the new chat, or every screen for the host's call. The
    /// screen in another window on the store shows the same chat ending and
    /// takes no focus (ARCHITECTURE.md, "A host's request for the composer"
    /// has why). Read in the screen's handler, never its body, so nothing
    /// observes it.
    @ObservationIgnored private(set) var threadEndOrigin: UUID?

    /// The turn that most recently ended, with an answer, a failure or a stop:
    /// an event, not a property of the thread. Nil once the thread is emptied
    /// or another chat takes its place. The screen announces each ending as
    /// this changes, and only this turn's pieces arrive (`AskArrival`).
    ///
    /// **Not derived from `turns.last?.isComplete`**, which is true of a thread
    /// read back from disk too: restoring a thread would announce "Answer
    /// ready" at launch, for an answer the reader read the day before. It is
    /// set only where a turn ends: its answer landing, its failure, or a stop
    /// that keeps its prose.
    private(set) var lastTerminalTurn: UUID?

    /// When `lastTerminalTurn` ended, on `clock`, written in the same mutation
    /// (`noteTerminal`) so the pieces built in the frame a turn ends read the
    /// two together, which is what brings them in rather than drawing them at
    /// rest (`AskArrival`). Set from the screen's own `onChange`, it would land
    /// a frame late, and those pieces would be at rest for good.
    private(set) var lastTerminalTurnEndedAt: TimeInterval?

    /// The thread saved last time couldn't be read on this launch. New Chat
    /// and Delete All clear it.
    ///
    /// A thread whose bytes aren't one this build can decode, or none of
    /// whose turns decode, is set aside beside the thread, whole, and filed
    /// with the earlier chats on a later launch that can read it; the chat on
    /// screen is saved as usual. One that couldn't be read at all (a locked
    /// device) stays where it is, and nothing is written over it until it is
    /// read, as protected data comes back or the screen does (its turns then
    /// go above the ones asked meanwhile), or until New Chat, which sets it
    /// aside, or Delete All, which deletes it. The turns asked meanwhile are
    /// filed with the earlier chats until then, as a chat of their own.
    public var readFailed: Bool { keeper.readFailed }

    /// Whether the first screen says the thread saved last time couldn't be
    /// read: from a failed read until the reader asks something, opens an
    /// earlier chat or starts a new one, since each of those puts something
    /// in the empty place it explains. Read from the thread's shape, so the
    /// screen reading it doesn't hear every snapshot (`shape`).
    var showsUnreadableThreadNotice: Bool { readFailed && shape.ids.isEmpty }

    /// Whether the quota banner shows over the thread: a question in this
    /// chat failed because Private Cloud Compute's daily quota is spent
    /// (`AskError.quotaReached`), and the mirror still says it is spent.
    /// Private Cloud Compute was asked and refused it, or was held as spent
    /// and asked nothing, and a turn the device handed over counts as either.
    ///
    /// **Not `status.quotaReached` alone.** The on-device model answers every
    /// question it can, and Private Cloud Compute only the ones it can't
    /// (house rule 1), so a quota spent while the device answers is no news to
    /// the reader, and a banner saying so was noise over answers that came
    /// all the same. Here it explains a question that failed, and stays
    /// through the answers the device gives after it.
    ///
    /// It goes once the mirror says the quota is back, and doesn't come back
    /// when the quota is spent again until a question fails on it again
    /// (`AskModelStatus.quotaResets`). New Chat, Delete All and opening an
    /// earlier chat take it away too: the question it explained has left the
    /// screen, and the next one that needs Private Cloud Compute puts it back.
    ///
    /// An overflow on the device that a spent quota kept from being handed
    /// over fails as `AskError.contextTooLarge` and shows no banner: Private
    /// Cloud Compute was asked nothing, and the turn's own line says what to
    /// do.
    public var showsQuotaBanner: Bool {
        status.quotaReached && quotaRefusal == status.quotaResets
    }

    /// The mirror's `quotaResets` when a question in this chat last failed on
    /// the quota, or nil while none has: what `showsQuotaBanner` compares, so
    /// a reset since leaves the refusal behind.
    private var quotaRefusal: Int?

    /// What the app knows about the library right now, for the first screen and
    /// the starters. Read again by `refresh()`.
    private(set) var overview = AskOverview.empty
    /// Whether `overview` has been read yet. Until it has, every library reads
    /// as empty, and the stage says the first screen isn't known yet
    /// (`AskStage.firstScreenIsKnown`).
    private(set) var hasReadOverview = false
    /// Whether the first read of the overview ran past the domain's turn
    /// deadline with none read before it, so the first screen waits for it no
    /// longer (`AskStage.firstScreenIsKnown`).
    private(set) var overviewIsOverdue = false
    /// How many reads of the overview have begun, and the newest of them to
    /// have landed, so one begun earlier that lands later changes nothing.
    @ObservationIgnored private var overviewReadsBegun = 0
    @ObservationIgnored private var overviewReadLanded = 0
    /// Whether the engine's first `refreshStatus()` has returned. With the
    /// mirror having heard from its seam (`AskModelStatus.hasHeardFromSeam`),
    /// it is what `statusIsRead` stands on.
    private(set) var hasRefreshedStatus = false
    /// The starters the domain offers for the library as it stands
    /// (`AskDomain.starters(overview:window:)`): the first screen's, and the
    /// coaching under a refused or ungrounded failure. `availableStarters`
    /// leaves out the ones the reader has asked or passed over.
    public private(set) var starters: [AskStarter] = []
    /// The starters and coaching the reader has asked or passed over, by id:
    /// they don't come back in this thread. A follow-up passed over is kept
    /// apart (`declinedFollowUps`).
    private(set) var declinedStarters: Set<String> = []
    /// The follow-ups the reader passed over, by their words: they don't come
    /// back in this thread. Apart from `declinedStarters`, whose ids are the
    /// host's, such as a slug ("vinyl"): in one set, a follow-up worded as a
    /// starter's id would hide that starter, and the starter the follow-up.
    private var declinedFollowUps: Set<String> = []
    /// Whether the thread has been read back from disk yet. True once the read
    /// has finished and the engine has been handed the thread's tail, not once
    /// it has begun: a question asked in between waits for it. The turns are
    /// on screen a moment sooner, and what the reader does to one is saved
    /// from then on (`AskChatKeeper.save(from:)`).
    private(set) var hasRestored = false
    /// A host's request to put the reader in the composer: made by
    /// `prefill(_:scope:send:)` or `focusComposer()`, and taken by one screen,
    /// which focuses its field (`claimComposerFocus(_:)`).
    ///
    /// A token rather than a flag, so two prefills in a row are two requests;
    /// optional rather than a counter, so a screen that appears after the
    /// request was made still finds it waiting. The usual entry point switches
    /// to the Ask tab and prefills in the same breath.
    ///
    /// **One screen takes it, in the window the reader is in.** The screen in
    /// every window on the store hears the request, and the first whose window
    /// appears active claims it (`AskScreen.deliverComposerFocus(_:)`), and
    /// hands it on if the reader's tap brings another window to the front just
    /// after (`AskHostFocusHandOver`). ARCHITECTURE.md, "A host's request for
    /// the composer", says why not every screen. The draft stays the store's:
    /// every window shows it.
    private(set) var composerFocusRequest: UUID?
    /// The reader's earlier chats, newest first: what the history list shows
    /// under the chat on screen. Always empty on a domain that keeps no chats.
    ///
    /// A list of a host's own reads them again with `loadHistory()`, shows
    /// `currentSummary` for the chat on screen, and opens or deletes one with
    /// `openThread(_:)` or `deleteThread(_:)`.
    public var history: [AskThreadSummary] { keeper.history }

    /// The domain this thread asks about.
    public let domain: Domain
    /// The domain's `brand`, read once as the store is made: its copy, its
    /// folder in Application Support and its log subsystem.
    public let brand: AskBrand

    /// The Ask log, under the host's subsystem (`AskBrand.logSubsystem`).
    @ObservationIgnored private let logger: Logger
    @ObservationIgnored private let engine: any AskAnswering<Row>
    /// What keeps the chats: the thread's file, the earlier chats and their
    /// list, the feedback attachments, and what is owed to the disk.
    @ObservationIgnored let keeper: AskChatKeeper<Row>
    /// The chat on screen's identity in the history list. Only the list reads
    /// it, and only to tell its rows apart.
    @ObservationIgnored private let currentChatID = UUID()
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The read of the saved thread, begun by whichever comes first (the
    /// screen appearing, a host's own call, a question) and awaited by the
    /// rest.
    @ObservationIgnored private var restoring: Task<Void, Never>?
    /// The chat on screen giving way to another: New Chat, Delete All Chats
    /// or an earlier chat opening, from the reader's tap until the engine has
    /// been stopped, reset and handed the new chat's tail. Each waits for the
    /// one before it (`queueChatChange`), so they reach the screen, the disk
    /// and the engine in the order they were asked for, and a question asked
    /// meanwhile waits for the last (`start`).
    ///
    /// **Stop's word to the engine rides here too**, though no chat changes
    /// (`stop(byReader:)`): the engine's `stop()` cancels whatever it is
    /// asking when it lands, so a question asked in the same tick has to
    /// reach the engine after it, as one asked after New Chat does.
    @ObservationIgnored private var changingChat: Task<Void, Never>? {
        didSet { isChangingChat = changingChat != nil }
    }
    /// Whether a chat change is under way, Stop's word to the engine included
    /// (`changingChat`): observed, where `changingChat` isn't, so Try Again
    /// hides while `retry(_:)` refuses it.
    private(set) var isChangingChat = false
    /// How many chat changes have been queued, so the last can tell it is the
    /// last and clear `changingChat`.
    @ObservationIgnored private var chatChangesQueued = 0
    /// The question waiting to be asked (`start`), if any. An earlier chat
    /// opening opens with it still waiting, to be asked there, rather than
    /// settling it as a turn of the chat it replaces. Stop, or a newer
    /// question, puts it back in the composer
    /// (`returnTheWaitingQuestion()`). Observed, since the newest card's
    /// phase reads whether there is one (`proposalPhase(for:)`).
    private var waitingQuestion: WaitingQuestion?
    /// Whether a question waits to be asked.
    private var questionWaits: Bool { waitingQuestion != nil }

    /// A question asked before it could reach the engine: its words, and
    /// what goes with them.
    private struct WaitingQuestion {
        let text: String
        let photo: AskQuestionPhoto?
        let image: CGImage?
        let scope: String?
    }
    /// Whether a host's own `prewarm()` wants a session warm for the next
    /// question, until its `releaseWarmSession()`.
    @ObservationIgnored private var keepsWarm = false
    /// The screens up that want a session warm for their next question, by
    /// the identity each holds: from `prewarm(for:)` until
    /// `screenDisappeared(_:)`. A set, not a flag, so one window of several
    /// closing doesn't let go of the warm the others' questions will take.
    @ObservationIgnored private var warmingScreens: Set<UUID> = []
    /// Whether anything up wants a session warm: a screen, or a host's own
    /// `prewarm()`. `rewarm()` and the reader's question beginning (`draft`)
    /// ask it.
    private var wantsWarm: Bool { keepsWarm || !warmingScreens.isEmpty }
    /// The clock the reveal is measured on. One `TimeInterval` origin for the
    /// whole thread, so every chunk is comparable.
    @ObservationIgnored private let clock: @Sendable () -> TimeInterval
    @ObservationIgnored private let undoClock: any Clock<Duration>
    /// The thread for `engine`'s domain (`AskEngine.domain`), asked through
    /// `engine`: what a host builds.
    ///
    /// Make one for the life of the app, and hold it outside any view: the
    /// type's note says why. Nothing is read or asked here. The screen reads
    /// the saved thread, the library and the model's state as it appears
    /// (`restoreIfNeeded()`, `refresh()`), and a host may call either first.
    ///
    /// **The domain is given once, to the engine.** The store reads the
    /// engine's, so the rules the engine answers by (its grounding policy,
    /// what its tools read and write) and the ones the store draws and keeps
    /// by (its brand, its folder, its persistence, its actions) are one
    /// value's.
    ///
    /// The last three default to the domain's folder in Application Support
    /// (`AskBrand.appDirectory`), logging under `AskBrand.logSubsystem`. A
    /// test passes its own, in a folder of its own.
    ///
    /// - Parameters:
    ///   - engine: What asks the questions, and what the thread asks about.
    ///     The screen reads the model's state from its `status`.
    ///   - thread: Where the thread on screen is kept, for a domain whose
    ///     `persistence` is `.thread`.
    ///   - archive: Where the earlier chats are kept, for the same domains.
    ///   - feedbackAttachments: Where a rated answer's feedback attachment is
    ///     kept, for the diagnostics row to share.
    public convenience init(
        engine: AskEngine<Domain>,
        thread: AskThreadStore<Row>? = nil,
        archive: AskThreadArchive<Row>? = nil,
        feedbackAttachments: AskFeedbackAttachments? = nil
    ) {
        self.init(
            domain: engine.domain, engine: engine, thread: thread, archive: archive,
            feedbackAttachments: feedbackAttachments
        )
    }

    /// The thread for `domain`, asked through an engine of the host's own
    /// (`AskAnswering`), such as a scripted one for previews and tests.
    ///
    /// **Not for an `AskEngine`**, which carries its domain: build the store
    /// from it with `init(engine:thread:archive:feedbackAttachments:)`. Here
    /// only the row type ties `domain` to `engine`, and nothing checks the
    /// rest: an engine answering by another domain's folder, grounding policy
    /// or tools would answer by rules the store doesn't draw or keep by.
    ///
    /// Everything else is as `init(engine:thread:archive:feedbackAttachments:)`
    /// says.
    ///
    /// - Parameters:
    ///   - domain: What the thread asks about.
    ///   - engine: What asks the questions. The screen reads the model's
    ///     state from its `status`.
    ///   - thread: Where the thread on screen is kept, for a domain whose
    ///     `persistence` is `.thread`.
    ///   - archive: Where the earlier chats are kept, for the same domains.
    ///   - feedbackAttachments: Where a rated answer's feedback attachment is
    ///     kept, for the diagnostics row to share.
    public convenience init(
        domain: Domain,
        engine: any AskAnswering<Row>,
        thread: AskThreadStore<Row>? = nil,
        archive: AskThreadArchive<Row>? = nil,
        feedbackAttachments: AskFeedbackAttachments? = nil
    ) {
        self.init(
            domain: domain, engine: engine, thread: thread, archive: archive,
            feedbackAttachments: feedbackAttachments,
            clock: { Date.timeIntervalSinceReferenceDate }
        )
    }

    /// The same, with the reveal measured on `clock`, with files of a test's
    /// own in front of the real ones (`AskThreadFile`), and with diagnostics
    /// as `diagnosticsAreEnabled` says: a Debug build, which tests run, has
    /// them always on. `undoClock` counts how long an undo is waited for
    /// (`AskUndoQueue.patience`).
    ///
    /// **Not public.** The views measure the reveal against the wall clock
    /// (`Date.timeIntervalSinceReferenceDate`), so a store on any other clock
    /// draws every answer at once, or never.
    init(
        domain: Domain,
        engine: any AskAnswering<Row>,
        thread: (any AskThreadFile<Row>)? = nil,
        archive: (any AskChatArchive<Row>)? = nil,
        feedbackAttachments: AskFeedbackAttachments? = nil,
        diagnosticsAreEnabled: @escaping () -> Bool = { AskDiagnostics.isEnabled },
        undoClock: any Clock<Duration> = ContinuousClock(),
        clock: @escaping @Sendable () -> TimeInterval
    ) {
        self.domain = domain
        self.brand = domain.brand
        logger = Logger(subsystem: domain.brand.logSubsystem, category: "ask")
        self.engine = engine
        keeper = AskChatKeeper(
            brand: domain.brand, logger: logger, keepsChats: { domain.persistence == .thread },
            thread: thread, archive: archive, feedbackAttachments: feedbackAttachments
        )
        self.diagnosticsAreEnabled = diagnosticsAreEnabled
        self.clock = clock
        self.undoClock = undoClock
        keeper.protectedDataReturned = { [weak self] in self?.protectedDataBecameAvailable() }
    }

    // MARK: - Asking

    /// The photo waiting in the composer for the reader's next question.
    private(set) var pendingPhoto: AskPendingPhoto? {
        didSet { composerRevision &+= 1 }
    }

    /// Ask a question, as a new turn at the foot of the thread. Everything the
    /// turn does arrives as events; the store only writes them onto the turn.
    ///
    /// A question that is only whitespace asks nothing. A turn in flight is
    /// stopped first, and keeps what it had said. A question asked before the
    /// saved thread is read, or as the chat changes (New Chat, Delete All
    /// Chats, an earlier chat opening), waits for it, and is thinking
    /// meanwhile; one still waiting when another is asked goes back to the
    /// composer, as Stop puts it back (`stop(byReader:)`).
    ///
    /// A question from the composer (`.typed`, or `.prefilled` from an entry
    /// point's `prefill(_:scope:send:)`) empties the draft and takes the photo
    /// waiting there, and a `.typed` one takes the scope a prefill left with
    /// the draft. A starter, a chip or Another pick is a question of its own,
    /// so the draft and the photo wait on for the next one.
    ///
    /// Every origin is asked as itself, on the thread. `.reroll` is Another
    /// pick's: the engine runs it as `AskTurnMode.reroll`, hotter, and tells
    /// the model what the last answer chose so it picks something else
    /// (`rerollPick(_:)` asks one of a turn on the thread, with its photo and
    /// scope). Every other origin runs as `AskTurnMode.conversation`.
    public func ask(_ question: String, origin: AskOrigin = .typed) {
        // The composer's send carries the scope a host left in the draft. Read
        // here, before the draft is emptied, and the scope with it.
        ask(question, origin: origin, scope: origin == .typed ? draftScope : nil)
    }

    /// The composer's send, on a screen that is asked from `scope`
    /// (`AskScreen.askedFrom(_:)`): the draft, in the scope a prefill left with
    /// it, which is the newer and the nearer of the two, or else the screen's.
    func askDraft(from scope: String?) {
        ask(draft, origin: .typed, scope: draftScope ?? scope)
    }

    private func ask(_ question: String, origin: AskOrigin, scope: String?) {
        let fromComposer = origin == .typed || origin == .prefilled
        let pending = fromComposer ? pendingPhoto : nil
        start(
            question, origin: origin, photo: pending?.photo, image: pending?.image, scope: scope,
            emptyingTheComposer: fromComposer
        )
    }

    /// Put a photo in the composer, to go with the reader's next question: the
    /// host's `onAttach`, once the reader has chosen one, and `AskScreen`, for
    /// an image pasted into the field, with no label or reference. A second
    /// photo replaces the first.
    ///
    /// Only on a domain that accepts photos. `acceptsPhotoAttachments` decides
    /// whether the composer offers the button, and here whether a photo can
    /// reach the engine at all.
    ///
    /// - Parameters:
    ///   - image: the photo's pixels: what the thumbnail above the question
    ///     draws, and what goes to a model that reads photos. Held for this
    ///     process only, and never written to disk.
    ///   - label: what the photo shows, in the app's words. The model is told
    ///     it with the picture, and VoiceOver reads it for the thumbnail.
    ///   - reference: where the host keeps the photo, for
    ///     `AskDomain.photoThumbnail(for:)` to draw it again in a thread read
    ///     back from disk. Nil for a photo kept nowhere.
    public func attachPhoto(_ image: CGImage, label: String, reference: String? = nil) {
        guard domain.acceptsPhotoAttachments else { return }
        pendingPhoto = AskPendingPhoto(photo: AskQuestionPhoto(label: label, reference: reference), image: image)
    }

    /// Take the waiting photo back out of the composer.
    func removePhoto() {
        pendingPhoto = nil
    }

    /// Start a turn: the question, the photo it goes with, and the pixels where
    /// this process still has them. False for a question with no words and no
    /// pixels, which starts nothing. `emptyingTheComposer` for the composer's own
    /// question, which leaves it: the draft and the photo waiting there.
    @discardableResult
    private func start(
        _ question: String,
        origin: AskOrigin,
        photo: AskQuestionPhoto?,
        image: CGImage?,
        scope: String?,
        emptyingTheComposer: Bool = false,
        further: AskFurtherChanges? = nil
    ) -> Bool {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || image != nil else { return false }
        // Before a question still waiting comes back to the composer, below.
        // Only for the composer's question: Try Again comes through here too,
        // with a question of its own, and leaves the draft alone.
        if emptyingTheComposer {
            draft = ""
            if pendingPhoto != nil { pendingPhoto = nil }
        }
        // A question asked is the reader's attention elsewhere.
        letTheOutcomesFocusGo()
        // A question asked over a turn in flight settles that one first, so the
        // thread never holds two unfinished turns. The reader's question cut it
        // short, so the stop is theirs. Saved now, as Stop saves it: its own
        // task ends without a save once let go, and the newer turn's save
        // comes only when that turn ends, after an app killed meanwhile. One
        // still waiting has no turn to keep it, and goes back to the composer.
        returnTheWaitingQuestion()
        if settleTurnInFlight(byReader: true) { keeper.save(from: self) }
        leaveTheFurtherChanges(butForAnAnswer: true)

        // A question can come before the saved thread has been read: an entry
        // point that sends as it opens Ask gets here ahead of the screen.
        // Asked at once, it would keep the thread from coming back or be
        // replaced by it, and the save after its answer would write over the
        // thread on disk. So it waits for the read, which also hands the
        // engine the thread's tail before the question.
        //
        // And a question asked as the chat changes (New Chat, Delete All
        // Chats, an earlier chat opening) waits for the change. Asked at
        // once, it would reach the engine between the change's `stop()` and
        // its `reset()`, and the reset would cancel it; or it would go onto
        // the chat being replaced and be lost with it. A question asked right
        // after Stop waits the same way, for Stop's `stop()`, which would
        // otherwise land after it and cancel it.
        //
        // It is thinking from the tap, as a turn asked at once would be, and
        // the wait is the turn's task, so Stop and New Chat cancel it the way
        // they cancel a turn.
        let waitsForTheRead = keeper.keepsChats && !hasRestored
        guard !waitsForTheRead, changingChat == nil else {
            isThinking = true
            waitingQuestion = WaitingQuestion(text: trimmed, photo: photo, image: image, scope: scope)
            // Begun at the tap, not a hop later.
            if waitsForTheRead { _ = restoration() }
            task = Task { [weak self] in
                await self?.readyForAQuestion()
                guard !Task.isCancelled else { return }
                self?.waitingQuestion = nil
                self?.begin(trimmed, origin: origin, photo: photo, image: image, scope: scope, further: further)
            }
            return true
        }
        begin(trimmed, origin: origin, photo: photo, image: image, scope: scope, further: further)
        return true
    }

    /// Whether the app has actions for the reader to choose from a list
    /// (`AskDomain.chatActions`).
    ///
    /// - Parameter opens: whether the host takes what a card opens
    ///   (`askDraftOpener`).
    func offersActions(opens: Bool) -> Bool {
        domain.chatActions?.choosable(opens: opens).isEmpty == false
    }

    /// Whether the newest turn leaves the reader with that list to go to: the
    /// chat can't do what they asked, or no model can answer here.
    var leadsToActions: Bool {
        guard let turn = turns.last, turn.isComplete else { return false }
        if case .modelUnavailable = turn.failure?.error { return true }
        return turn.answer?.leadsToActions == true
    }

    /// Whether the actions under the newest answer (`AskAnswer.choices`) are
    /// there to choose from, and not once anything newer is asked: on the terms
    /// its follow-ups are offered on, and as its turn ends too, before the
    /// engine has been asked what it keeps. Drawn as past for that moment, they
    /// would come up as words and turn into rows.
    var takesAChoice: Bool {
        guard isThinking || hasKeptConversation, let last = turns.last, last.isComplete, last.failure == nil else { return false }
        return last.answer?.choices != nil
    }

    /// Say which of them the request was for, in the row's own words, and return
    /// the id of the turn it comes to, or nil where that waits for the chat to
    /// change, or for the answer's own turn to end.
    func choose(_ choice: AskActionChoice) -> UUID? {
        guard !isThinking else { return nil }
        let newest = turns.last?.id
        ask(choice.title, origin: .followUp)
        return turns.last?.id == newest ? nil : turns.last?.id
    }

    /// Say that the request was for none of them: it is asked once more, which
    /// the engine reads as that and the session answers. So Try Again and Ask
    /// Again have the request to ask, and not "None of these". One in the very
    /// words of a row would be that row, so there the last row's words are asked.
    func chooseNone() {
        guard !isThinking, let turn = turns.last, let answer = turn.answer, let choices = answer.choices else { return }
        if choices.contains(where: { $0.isWorded(as: turn.question) }), let none = answer.followUps.last {
            ask(none, origin: .followUp)
        } else {
            askAgain(turn)
        }
    }

    /// Put a card on the thread that the reader chose from the list of what the
    /// chat can do (`AskActionsSheet`), as a turn of its own under the card's
    /// title, and return the turn once the card is on it. No model is asked, so
    /// it works on a device that has none.
    ///
    /// It is newer than whatever the chat is doing, as a question is: a turn in
    /// flight is stopped where it stands, and a chat on its way in is waited
    /// for, so the card lands on the chat the reader ends up on.
    ///
    /// Nil where the chat ended, or something newer was asked, before the card
    /// was up. Nothing is offered then, and it can be asked for again.
    func offer(_ card: AskProposal, about titles: [String]) async -> Turn? {
        await readyForAQuestion()
        guard !Task.isCancelled else { return nil }
        // As `start` does for a question.
        letTheOutcomesFocusGo()
        returnTheWaitingQuestion()
        if settleTurnInFlight(byReader: true) { keeper.save(from: self) }
        // From the form of what the last turn asked for, it is the answer to that.
        let isAnAnswer = card.payload(as: AskActionRequest.self).map { $0.action == turns.last?.answer?.form?.action } ?? false
        let further = isAnAnswer ? passOnTheFurtherChanges() : nil
        leaveTheFurtherChanges()
        let id = begin(card.title, origin: .action, photo: nil, image: nil, scope: nil, card: (card, titles), further: further)
        await task?.value
        guard let last = turns.last, last.id == id, last.answer?.proposal?.id == card.id else { return nil }
        return last
    }

    /// Wait until the saved thread is read and no chat is changing: what a
    /// question asked before either waits for.
    ///
    /// A loop, since a change queued while this waits is waited for too. New
    /// Chat cancels the question anyway, as it settles the turn in flight at
    /// the tap; an earlier chat opens with the question waiting, to be asked
    /// on it (`questionWaits`).
    private func readyForAQuestion() async {
        if keeper.keepsChats, !hasRestored { await restoration().value }
        while let pending = changingChat, !Task.isCancelled {
            await pending.value
            if changingChat == pending { changingChat = nil }
        }
    }

    /// Put the question on the thread and ask the engine, or hand it the card
    /// the reader chose. The turn's id.
    @discardableResult
    private func begin(
        _ trimmed: String,
        origin: AskOrigin,
        photo: AskQuestionPhoto?,
        image: CGImage?,
        scope: String?,
        card: (proposal: AskProposal, titles: [String])? = nil,
        further: AskFurtherChanges? = nil
    ) -> UUID {
        var turn = Turn(question: trimmed, origin: origin, photo: photo, photoImage: image, scope: scope)
        (turn.further, turn.goesOn) = (further, further != nil)
        turns.append(turn)
        isThinking = true
        let id = turn.id
        // Pixels only with the photo they belong to, never for a turn read
        // back from disk, which has none to send.
        var images: [AskImageAttachment] = []
        if let photo, let image { images = [AskImageAttachment(label: photo.label, image: image)] }

        task = Task { [weak self] in
            guard let self else { return }
            // Asked as the card before it is answered, so what came of that is
            // told first.
            if origin == .furtherChange {
                await self.toldTheEngine?.value
                if Task.isCancelled { return }
            }
            let undoable = self.undoableTurns.compactMap { $0.answer?.proposal }
            let events = if let card {
                self.engine.offer(card.proposal, about: card.titles, for: trimmed)
            } else if origin == .furtherChange {
                self.engine.ask(change: trimmed, before: further, scope: scope, undoable: undoable)
            } else {
                self.engine.ask(trimmed, mode: origin.mode, images: images, scope: scope, isStarter: origin == .starter, undoable: undoable)
            }
            do {
                for try await event in events {
                    if Task.isCancelled { return }
                    self.apply(event, to: id)
                }
                if Task.isCancelled { return }
                // The stream finished without an answer event: a turn that
                // produced nothing at all, rather than one that failed.
                if self.turn(id)?.isComplete != true {
                    self.fail(id, with: .couldNotAnswer)
                }
            } catch is CancellationError {
                // Cancelled by this store, which settled the turn first. Any
                // other cancellation came from the engine's side, a host
                // resetting it or another store asking it something, and the
                // turn is stopped where it stands, as Stop would leave it,
                // though not as the reader's stop.
                if Task.isCancelled { return }
                self.markStopped(id, byReader: false)
            } catch let error as AskError {
                if Task.isCancelled { return }
                self.fail(id, with: error)
            } catch {
                if Task.isCancelled { return }
                // `AskEngine` triages every SDK error into an `AskError` before
                // it gets here, so this is a fault in the engine, not the
                // model's, and the reader is about to get the same line as an
                // ordinary timeout. This line in the log is the only way to
                // tell the two apart afterwards. The tag, never the error:
                // `AskTriage.tag` reads the case name by reflection, where
                // `String(describing:)` would materialize SDK prose that can
                // quote model output.
                self.logger.error("a turn failed with an untriaged error: \(AskTriage.tag(for: error), privacy: .public)")
                self.fail(id, with: .couldNotAnswer)
            }
            // What the engine keeps now that the turn is over, read before the
            // store stops thinking: the follow-up chips wait on it. A turn
            // this store let go returned above, and whatever replaced it reads
            // it in turn.
            await self.readKeptConversation()
            // Let go during that hop: by Stop, or an earlier chat opening,
            // with a question asked after it waiting for its turn. That
            // question has no turn yet, so this is still the last one, and
            // going on would stop the store thinking for it and drop the task
            // Stop cancels it by. Whatever let it go has saved this turn and
            // forgotten its reveal (`settleTurnInFlight`).
            guard !Task.isCancelled else { return }
            // Only if this is still the thread's last turn. A backstop: what
            // replaces the last turn cancels this task first, and the checks
            // above return on that. Without it, a turn ending after a newer one
            // began would unset `isThinking` for the newer turn. `AskEngine`
            // keeps the same invariant with its id check.
            guard self.turns.last?.id == id else { return }
            self.isThinking = false
            self.task = nil
            self.leaveTheFurtherChanges(before: id)
            self.keeper.save(from: self)
            self.forgetChunksOnceSettled(id)
            self.goOn()
        }
        return id
    }

    // MARK: Several changes

    /// Ask for the next of the changes a request asked for, once the turn before
    /// it is over (`AskTurn.isOver`) and nothing it opened is up: one card at a
    /// time, each with its own yes.
    ///
    /// The turn is under the reader's own words for that change, and everything
    /// else of it is any turn's: its card, its Undo, Try Again, and what is saved.
    /// What came of the card before keeps VoiceOver's focus, since nobody asked
    /// for this one just now, and this one's ending is spoken after it.
    private func goOn() {
        guard !isThinking, !questionWaits, !isChangingChat, let last = turns.last, last.isOver, handOffs[last.id] == nil,
              let next = last.toCome.first else { return }
        let rest = Array(last.toCome.dropFirst()), leftOut = last.further?.leftOut ?? []
        update(last.id) { ($0.further, $0.goesOn) = (leftOut.isEmpty ? nil : AskFurtherChanges(next: [], leftOut: leftOut), false) }
        begin(
            next, origin: .furtherChange, photo: nil, image: nil, scope: last.scope,
            further: rest.isEmpty ? nil : AskFurtherChanges(next: rest)
        )
    }

    /// What was still to come is left out, and the thread says so under the turn
    /// it would have come after: something else was asked, or the turn was
    /// stopped.
    ///
    /// - Parameters:
    ///   - butForAnAnswer: whether it waits where the last turn asked something,
    ///     since what the reader writes next may be the answer. Only the engine
    ///     knows, and sends the changes again where it was.
    ///   - id: only for the turns before this one, which has ended and would have
    ///     taken them along (`takeAlong(_:for:)`).
    private func leaveTheFurtherChanges(butForAnAnswer: Bool = false, before id: UUID? = nil) {
        if butForAnAnswer, let last = turns.last, last.goesOn, last.isComplete, last.failure == nil, last.answer?.asksBack == true { return }
        for index in turns.indices where turns[index].goesOn && turns[index].id != id { turns[index].goesOn = false }
    }

    /// The changes still to come after the last turn, which asks for something, for
    /// the one that answers it to go on with. Nil where there are none.
    private func passOnTheFurtherChanges() -> AskFurtherChanges? {
        guard let last = turns.last, last.goesOn, last.answer?.asksBack == true else { return nil }
        update(last.id) { ($0.further, $0.goesOn) = (nil, false) }
        return last.further
    }

    /// The engine says what comes after the turn `id`: what its own question asked
    /// for, or what waited for it to answer the turn before, which then has
    /// nothing left to wait for.
    private func takeAlong(_ further: AskFurtherChanges, for id: UUID) {
        if let index = turns.firstIndex(where: { $0.id == id }), index > 0, turns[index - 1].answer?.asksBack == true,
           turns[index - 1].further == further {
            (turns[index - 1].further, turns[index - 1].goesOn) = (nil, false)
        }
        update(id) { ($0.further, $0.goesOn) = (further, true) }
    }

    /// Drop a finished turn's arrival stamps once the last of them has faded:
    /// sleep until every chunk has settled
    /// (`AskArrivals.timeUntilSettled(_:at:)`), then 0.05 s more, and clear.
    ///
    /// **What clearing them buys.** While a turn has chunks, `AskStreamingText`
    /// draws its prose the reveal's way: the stamped text, a slice and a
    /// `Text` for each chunk, built again on every evaluation of the row's
    /// body, painted through `AskRevealRenderer` in a `TimelineView`. The
    /// timeline pauses itself once every chunk has settled, so the cost isn't
    /// per frame, but only clearing the chunks gives the row back a plain
    /// `Text`, with no renderer and no clock, as a turn read back from disk
    /// has. Left alone, every finished turn on the thread draws the long way
    /// for the life of the screen.
    ///
    /// **The wait is read from the chunks, not a constant.** Clearing the stamps
    /// paints every run opaque, and a chunk sweeps for as long as it is long
    /// (`AskArrivals.stagger(forLength:)`). A fixed wait of
    /// `AskArrivals.settle`, 0.33 s, would snap a long chunk to full part-way
    /// through a drawing-in that takes up to 0.75 s. Read before the sleep:
    /// the turn is settled by the time this is called, so nothing more arrives
    /// to lengthen it. And read on `clock`, the clock the chunks were stamped
    /// on: on another, the wait would be the gap between two clocks.
    private func forgetChunksOnceSettled(_ id: UUID) {
        let remaining = AskArrivals.timeUntilSettled(turn(id)?.chunks ?? [], at: clock())
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(remaining + 0.05))
            guard let self, self.turn(id)?.isComplete == true else { return }
            self.update(id) { $0.chunks = [] }
        }
    }

    /// Ask a starter, as `.starter`, and don't offer it again in this thread.
    public func ask(_ starter: AskStarter) {
        declinedStarters.insert(starter.id)
        ask(starter.text, origin: .starter)
    }

    /// Pass over a chip: it doesn't come back in this thread. A follow-up on
    /// offer is passed over by its words, and any other chip by its id
    /// (`declinedFollowUps`).
    func decline(_ starter: AskStarter) {
        if followUps.contains(starter) {
            declinedFollowUps.insert(starter.text)
        } else {
            declinedStarters.insert(starter.id)
        }
    }

    /// Try Again: ask a failed turn's question again, the way it was first
    /// asked. A failed turn that drew nothing, a message and never an answer,
    /// gives its place to the re-ask. One that drew prose before it failed
    /// keeps it, and the question is asked again below it, as Ask again asks
    /// it: nothing shown is taken back (house rule 5). The composer's draft is
    /// left as it is; the question is the turn's.
    ///
    /// For the newest turn once it has failed. It does nothing for an older
    /// turn, which asked again would be pulled out of the middle of the thread
    /// and would stop the turn streaming below it, and nothing for a turn that
    /// hasn't failed: an answer, or a turn in flight, would lose its prose.
    /// Nor while a question waits to be asked (the saved thread being read,
    /// the chat changing, Stop's word on its way to the engine): it is newer
    /// though it has no turn yet, and asking again would cancel it.
    ///
    /// **Nor while the chat changes, with nothing waiting**: an earlier chat
    /// opening, or Stop's word on its way to the engine (`isChangingChat`).
    /// The question asked again would wait for the change, its turn already
    /// off the thread: a thread of that one turn would leave for a first
    /// screen, and a second Stop puts a waiting question back only into an
    /// empty draft, so with one begun there the question would be in
    /// neither. Try Again hides meanwhile
    /// (`AskTurn.offersRetry(isNewest:whileThinking:whileTheChatChanges:)`),
    /// so after a Stop it comes back once the engine has heard it.
    ///
    /// Try Again, Ask again and Another pick carry the turn's photo and scope,
    /// and send the photo again while this process has its pixels. A turn
    /// read back from disk has neither its pixels nor its scope, so its
    /// question goes on the words alone, and the thread says so under it when
    /// a photo went with it.
    func retry(_ turn: Turn) {
        guard !questionWaits, !isChangingChat, let last = turns.last, last.id == turn.id, last.failure != nil,
              last.canAskAgain else {
            return
        }
        // One of several changes still has those after it, which go along.
        let further = turn.origin == .furtherChange ? last.further : nil
        if !last.hasContent { turns.removeLast() } else if further != nil { update(last.id) { $0.further = nil } }
        start(turn.question, origin: turn.origin, photo: turn.photo, image: turn.photoImage, scope: turn.scope, further: further)
    }

    /// Ask again: the same question over the thread as it stands, as a new
    /// turn asked as `.followUp`. The reader wants a different answer, not
    /// the failed one retried.
    func askAgain(_ turn: Turn) {
        start(turn.question, origin: .followUp, photo: turn.photo, image: turn.photoImage, scope: turn.scope)
    }

    /// "Another pick": the question again, over the thread as it stands, for
    /// something other than what the answer chose. The engine runs it hotter
    /// and tells the model what not to choose again.
    func rerollPick(_ turn: Turn) {
        start(turn.question, origin: .reroll, photo: turn.photo, image: turn.photoImage, scope: turn.scope)
    }

    /// Edit & Resend: the question back in the composer, with the scope it was
    /// asked in and the photo it went with while this process still has its
    /// pixels. Whatever the composer held goes, the scope a prefill left with
    /// the draft and a photo waiting for another question included: the draft
    /// is this question now.
    func edit(_ turn: Turn) {
        // Nothing to put back, and the composer keeps what it holds.
        guard turn.canAskAgain else { return }
        draft = turn.question
        draftScope = turn.scope
        if let photo = turn.photo, let image = turn.photoImage {
            attachPhoto(image, label: photo.label, reference: photo.reference)
        } else {
            pendingPhoto = nil
        }
    }

    /// Put a question in the composer, and the reader in front of it.
    ///
    /// For a host's entry points: "Ask about this" on an item, an Ask link
    /// (`AskLink`), a notification action. The question lands in the draft,
    /// which every window on the store shows, and the screen in the window the
    /// reader is in focuses its field (`composerFocusRequest`), so it arrives
    /// with the keyboard up and the thread untouched, and the reader sends it.
    /// `send: true` asks it at once, as `.prefilled`, for an entry point whose
    /// tap already was the reader choosing to ask, and never for a link, which
    /// can come from anywhere.
    ///
    /// **Sent only where the composer would send it.** On the first screen of
    /// a device that can't serve, whose composer is disabled
    /// (`AskStage.Phase.cannotServe`, for a domain that can't answer without
    /// a model), `send: true` leaves the question in the composer unsent, as
    /// without it: asked, it would fail as that screen's reason, in that
    /// screen's place, and left there it is ready once something can serve.
    /// A host's own `ask(_:origin:)` is its call, and goes on to the engine.
    ///
    /// Clamped like any question, and an empty one does nothing. A draft the
    /// reader was halfway through is replaced: the entry point is the newer
    /// intent. A question left in the composer warms no session until the
    /// reader edits it (`draft`).
    ///
    /// **`scope` is the part of what the app holds the question was asked
    /// from**, such as the id of the shelf whose "Ask About My Records" was
    /// tapped, and the domain says what it means to the prompt
    /// (`AskDomain.scopeLine(for:)`). Always the app's own id, never words
    /// from a link. Sent at once, the turn is asked with it; left in the
    /// composer, it goes with the question the reader sends from there,
    /// edited or not, unless they empty the field first. The turn keeps it
    /// for Try Again, Ask again and Another pick.
    public func prefill(_ question: String, scope: String? = nil, send: Bool = false) {
        let clamped = AskPrompt.clampQuestion(question)
        guard !clamped.isEmpty else { return }
        if send, !composerIsDisabled {
            ask(clamped, origin: .prefilled, scope: scope)
        } else {
            isPrefilling = true
            draft = clamped
            isPrefilling = false
            draftScope = scope
            composerFocusRequest = UUID()
        }
    }

    /// Put the reader in the composer with no question for it: a Control
    /// Center control's "Ask", a keyboard shortcut. `prefill(_:scope:send:)` is
    /// the way in with a question, and it refuses an empty one, so this is the
    /// way in without. Whatever the reader left in the draft is still there.
    /// The screen in the window the reader is in takes it, as it takes a
    /// prefill (`composerFocusRequest`).
    public func focusComposer() {
        composerFocusRequest = UUID()
    }

    /// A screen takes the request it heard, if it is still the one waiting:
    /// true once, for the first screen to claim it, which then focuses its
    /// field. The screen in another window on the store hears the same request
    /// in the same update, and its claim fails, as does one for a request a
    /// newer one has replaced.
    func claimComposerFocus(_ request: UUID) -> Bool {
        guard composerFocusRequest == request else { return false }
        composerFocusRequest = nil
        return true
    }

    /// A screen that took a host's request in a window the reader has just
    /// left asks again, for the screen in the window in front now
    /// (`AskHostFocusHandOver`). A new token, so every screen hears it as a
    /// request of its own; the draft stays as it is.
    func repostComposerFocus() {
        composerFocusRequest = UUID()
    }

    /// The reader's thumbs on an answer. A turn with no answer, or a failed
    /// one, takes none.
    ///
    /// Kept on the turn and persisted with the thread, and logged through the
    /// engine. Where diagnostics are on (`offersFeedback`), the newest answer
    /// a model wrote, while its session is still kept and idle, has its
    /// feedback attachment saved too, for the diagnostics row to share; with
    /// them off there is no row to share it from, and none is taken. An answer
    /// the domain gave without a model has no transcript of its own, and the
    /// session's would describe some other exchange. The other thumb replaces
    /// the verdict; the same thumb again changes nothing.
    public func rate(_ turn: Turn, _ sentiment: AskFeedback.Sentiment) {
        guard let current = self.turn(turn.id), let answer = current.answer, current.failure == nil,
              current.feedback != sentiment else { return }
        update(turn.id) { $0.feedback = sentiment }
        keeper.save(from: self)
        let feedback = AskFeedback(
            sentiment: sentiment, tier: current.tier, questionKind: answer.questionKind,
            tilesShown: answer.tiles.count, rowsRead: answer.matches.count,
            wasTruncated: answer.isTruncated
        )
        // No tier is an answer the domain gave without a model. And no
        // attachment is taken that nothing would keep: the SDK logs and
        // serializes the session's transcript as it hands it over.
        let keepsAttachment = offersFeedback
        let takesAttachment = keepsAttachment && turns.last?.id == turn.id && current.tier != nil
        keeper.keepAttachment(of: sentiment) { [engine] in
            let data = await engine.recordFeedback(feedback, isLatestTurn: takesAttachment)
            return keepsAttachment ? data : nil
        }
    }

    /// Every feedback attachment kept, newest first: what the settings card's
    /// diagnostics row shares (`AskPrivateCloudCard`). Read from the
    /// attachments this store was handed, so a store given another folder
    /// lists its own.
    func feedbackAttachmentURLs() async -> [URL] {
        await keeper.attachmentURLs()
    }

    /// Counts the changes to the feedback attachments, for the card to read
    /// them again (`AskChatKeeper.feedbackRevision`).
    var feedbackRevision: Int { keeper.feedbackRevision }

    // MARK: - Proposals

    /// What came of a proposal, as VoiceOver words it, new each time an
    /// outcome is set.
    ///
    /// The card moves VoiceOver's focus to the same line where the reader
    /// said yes or not now, and the screen speaks this only where that line
    /// hasn't claimed it a beat after it came (`AskUnclaimedEnding`). Nothing
    /// speaks it for a hand-off as it opens, where what opened takes the
    /// focus, nor for an outcome nobody waited on at the card. What came of a
    /// hand-off is set here once what opened has gone (`AskHandOffReport`). A
    /// host whose own control confirms or declines a proposal can speak it.
    public private(set) var proposalAnnouncement: AskProposalAnnouncement?

    /// The turn whose card the reader said yes, not now or Undo on, while they
    /// wait on what came of it: its outcome line takes VoiceOver's focus once it
    /// is there (`AskConfirmationCard`), and lets the request go
    /// (`proposalOutcomeFocused(_:)`).
    ///
    /// **Here rather than in the card.** A question asked meanwhile, or the
    /// chat changing, drops it, as a question asked drops every request still
    /// waiting, so an outcome that lands later leaves the reader's focus where
    /// they took it. And a card the thread rebuilt while the app worked, a
    /// lazy row made again, still takes it.
    private(set) var proposalOutcomeFocus: UUID?

    /// The turns whose proposals this process is carrying out, undoing or
    /// doing again, or has something open for. A turn read back while its
    /// perform is out, its chat opened again, reads as carrying it out
    /// (`readBack`), not as an outcome nobody knows, and takes no tap.
    @ObservationIgnored private(set) var performingProposals: Set<UUID> = []

    /// What each turn's card last opened that has still to go
    /// (`openProposal(_:with:undoManager:)`). One opened before it is no longer
    /// here, and can only say that it finished.
    @ObservationIgnored private var handOffs: [UUID: HandOff] = [:]

    /// The turns whose hand-off finished. One opened again before that can
    /// finish too, which the card has no second line for.
    @ObservationIgnored private var finishedHandOffs: Set<UUID> = []

    /// The turn whose hand-off the reader opened from its card and is still
    /// in, so the card's line takes VoiceOver's focus as what opened goes.
    /// Let go with `proposalOutcomeFocus`, and for its reasons.
    @ObservationIgnored private var handOffFocus: UUID?

    /// The last word sent to the engine of what became of a card.
    @ObservationIgnored private var toldTheEngine: Task<Void, Never>?

    /// The undos and redos not yet ended, and whose turn it is.
    @ObservationIgnored private(set) lazy var undoQueue = AskUndoQueue(
        clock: undoClock, logger: logger, isOnScreen: { [weak self] in self?.turn($0) != nil },
        changed: { [weak self] in self?.undoQueueChanged(for: $0) }
    )

    /// The changes on the window's own undo stack.
    @ObservationIgnored private lazy var undoStack = AskUndoStack { [weak self] choice in
        guard let self else { return }
        if let system = choice.system, turn(choice.turn) != nil {
            systemUndo = AskSystemUndo(turn: shown(choice.turn), manager: ObjectIdentifier(system))
        }
        queue(choice.side, of: choice.turn, bySystem: choice.system != nil)
    }

    /// The change the system's Undo or Redo last reached, for the screen in
    /// that window to show, where the thread is scrolled away from it.
    private(set) var systemUndo: AskSystemUndo?

    /// What the card under this turn's answer shows, or nil for no card: the
    /// answer proposed nothing, or the turn failed.
    ///
    /// **Only the newest turn's card takes a tap**, from the moment its answer
    /// lands. A proposal was made about the thread as it stood. Once the
    /// reader has asked something else, one they left unanswered reads "Not
    /// done": still on screen, since nothing the thread has shown is taken
    /// back, but no longer something to confirm. A question waiting to be
    /// asked counts, though it has no turn yet.
    ///
    /// A chat read back from disk offers its newest turn's card again, unless
    /// the reader had confirmed it: while that perform is still out in this
    /// process the card is carrying it out, and read back where nothing is,
    /// what came of it is unknown and the card takes no tap. An undo or a redo
    /// that is out follows the same rule, and one that waits for those before
    /// it (`AskUndoQueue`) reads as under way too. A hand-off nobody can say the
    /// end of is offered again: opening it does nothing twice.
    ///
    /// Undo is on every card whose change has one, the newest or not
    /// (`canUndoProposal(_:)`).
    public func proposalPhase(for turn: Turn) -> AskProposalPhase? {
        guard let current = self.turn(turn.id), current.failure == nil, current.answer?.proposal != nil else {
            return nil
        }
        let isNewest = turns.last?.id == current.id && !questionWaits
        let undo = current.proposalUndo
        switch current.proposalOutcome {
        case .confirmed(let line) where current.isUndoWaiting: return .undoing(line)
        case .undone(let line) where current.isUndoWaiting: return .redoing(line)
        case .confirmed(let line):
            guard let refusal = undo?.refusal else { return .done(line) }
            return .undoFailed(refusal.line, done: line)
        case .undone(let line):
            guard let refusal = undo?.refusal else { return .undone(line) }
            return .redoFailed(refusal.line, undone: line)
        case .undoing: return current.isPerformingProposal ? .undoing(undo?.line) : .undoUnknown(undo?.line)
        case .performing where current.answer?.proposal?.kind == .handOff:
            return current.isPerformingProposal ? .handingOff(canOpenAgain: isNewest) : .handOffUnknown(canRetry: isNewest)
        case .performing where !current.isPerformingProposal: return .outcomeUnknown
        case .performing: return undo.map { .redoing($0.line) } ?? .performing
        case .handedOff(let line): return .handedOff(line)
        case .cancelled: return .cancelled(canRetry: isNewest)
        case .declined: return .declined
        case .failed(let line): return .failed(line, canRetry: isNewest)
        case nil: return isNewest ? .awaiting : .notDone
        }
    }

    /// The reader said yes: the domain carries the proposal out, and the card
    /// says what came of it. A card that takes no tap ignores one, and so does
    /// a card whose proposal is already being carried out.
    ///
    /// **At most once.** The yes is saved with the turn before the domain is
    /// asked (`AskProposalOutcome.performing`), and the domain is asked only
    /// once that write has landed, so a chat that ends, or an app that quits,
    /// while it works never offers the action again. A yes the disk refused
    /// is never carried out, and nor is one whose chat ended before it was
    /// saved (New Chat or Delete All Chats in the same moment): the card says
    /// it couldn't be done (`.failed(nil)`), as a perform that failed does.
    /// An earlier chat opening refuses none: it files the chat on screen
    /// again until its filing holds the yes, so the yes's save runs before
    /// the chat leaves the screen. The task holds the store until the domain
    /// returns, and what came of it is written onto the turn wherever it is
    /// by then: on screen, read back in a chat opened again, or in the filing
    /// of a chat that has ended. Nothing waits for the domain: New Chat and
    /// an earlier chat opening go ahead while it works, so a perform that
    /// never returns holds up no chat. It is asked off the main actor
    /// (`carryOut(_:of:by:logger:)`).
    ///
    /// A yes given again, on a card whose last one failed, retires what came
    /// of that one (`AskChatKeeper.saveTheYes`): the turn read back while this
    /// one is out says it is under way, and this one's outcome lands on it.
    ///
    /// A `.handOff` is never performed: the card opens it
    /// (`openProposal(_:with:undoManager:)`), and a tap that reaches here for
    /// one is ignored rather than handed to the domain.
    public func confirmProposal(_ turn: Turn) {
        confirmProposal(turn, undoManager: nil)
    }

    /// `confirmProposal(_:)`, with the change on `undoManager`'s stack once it
    /// is made, where it can be undone: the system's Undo then undoes it, and
    /// its Redo does it again, for as long as the chat is on screen. Pass the
    /// window's, SwiftUI's `undoManager` environment value, as AskKit's own
    /// card does.
    public func confirmProposal(_ turn: Turn, undoManager: UndoManager?) {
        confirmProposal(turn, awaitingTheOutcome: false, undoManager: undoManager)
    }

    /// `confirmProposal(_:)`, from the card itself when `awaitingTheOutcome`,
    /// whose outcome line then takes VoiceOver's focus
    /// (`proposalOutcomeFocus`).
    func confirmProposal(_ turn: Turn, awaitingTheOutcome: Bool, undoManager: UndoManager? = nil) {
        guard let current = self.turn(turn.id), current.answer?.proposal?.kind != .handOff,
              proposalPhase(for: current)?.takesATap == true,
              let asked = ask({ _ in AskProposalState(.performing) }, of: turn.id) else { return }
        proposalOutcomeFocus = awaitingTheOutcome ? turn.id : nil
        // Weakly: a window closed while the domain works takes its undo stack.
        Task { [weak undoManager] in
            await self.carryOut(asked, undoManager: undoManager)
            guard let undoManager, canUndoProposal(turn) else { return }
            undoStack.add(turn.id, named: asked.proposal.actionLabel, on: undoManager)
        }
    }

    // MARK: Undo

    /// Whether the card under this turn offers Undo: its change is done, the
    /// host gave what takes it back (`AskPerformed`), and nothing is being
    /// done to it now. On any turn of the chat, a chat read back included.
    public func canUndoProposal(_ turn: Turn) -> Bool {
        self.turn(turn.id)?.canUndoProposal == true
    }

    /// The turns whose change can be undone (`canUndoProposal(_:)`), newest
    /// first: the order to undo them in, since a later change can be to what
    /// an earlier one made.
    public var undoableTurns: [Turn] {
        turns.reversed().filter(\.canUndoProposal)
    }

    /// The reader undid what this turn's card did: the domain puts it back
    /// (`AskDomain.undo(_:of:)`), and the card says it was undone, or why it
    /// wasn't. Ignored for a turn with nothing to undo, or whose undo is
    /// already being carried out.
    ///
    /// **At most once for each time it is asked**, by the rule of
    /// `confirmProposal(_:)`: the turn is saved as being undone
    /// (`AskProposalOutcome.undoing`) before the domain is asked. An undo the
    /// disk refused to save is never carried out, and the change stands.
    ///
    /// **In the order they were asked for.** The undos and redos of a chat are
    /// carried out one after another, since a later change can be to what an
    /// earlier one made. One that waits is saved, and the domain asked, only
    /// once its turn comes: an app that quits before then, or a chat that
    /// leaves the screen, leaves the change done, with its Undo. One the
    /// domain hasn't returned from in ten seconds holds up the others no
    /// longer, and its card takes what comes of it whenever that is.
    ///
    /// With the window's `undoManager`, the change is on its redo stack after,
    /// so the system's Redo does it again. Not for a hand-off, which only the
    /// reader can do again.
    public func undoProposal(_ turn: Turn, undoManager: UndoManager? = nil) {
        undoProposal(turn, awaitingTheOutcome: false, undoManager: undoManager)
    }

    /// `undoProposal(_:undoManager:)`, from the card itself when
    /// `awaitingTheOutcome`, as `confirmProposal(_:awaitingTheOutcome:)` is.
    func undoProposal(_ turn: Turn, awaitingTheOutcome: Bool, undoManager: UndoManager?) {
        guard canUndoProposal(turn), let proposal = self.turn(turn.id)?.answer?.proposal else { return }
        proposalOutcomeFocus = awaitingTheOutcome ? turn.id : nil
        guard !undoStack.undo(turn.id, named: proposal.actionLabel, on: undoManager) else { return }
        queue(.undo, of: turn.id, bySystem: false)
    }

    /// Undo the changes `turns` made, newest first, each once the one before
    /// it has ended, and hand back those turns as they then stand, in that
    /// order: what "undo that" and "undo everything" ask for, with
    /// `undoableTurns` or as many of its first as the reader meant.
    ///
    /// One the host refuses is left as it is, and the rest go on. So they do
    /// past one it hasn't returned from in ten seconds, which is handed back as
    /// `AskProposalOutcome.undoing`: nothing says yet what came of it. A turn
    /// with nothing to undo is passed over. A chat that leaves the screen
    /// meanwhile keeps the changes not yet asked about.
    @discardableResult
    public func undoChanges(_ turns: [Turn], undoManager: UndoManager? = nil) async -> [Turn] {
        let ids = Set(turns.map(\.id))
        let chosen = undoableTurns.filter { ids.contains($0.id) }.map { shown($0.id) }
        var ended: [Turn] = []
        for change in chosen where stillShows(change) {
            guard let current = turn(change.id), canUndoProposal(current) else { continue }
            undoProposal(current, undoManager: undoManager)
            await undoQueue.othersGoOn(after: change.id)
            if stillShows(change), let undone = turn(change.id) { ended.append(undone) }
        }
        return ended
    }

    /// Carry out an undo or a redo once its turn comes (`AskUndoQueue`), which
    /// is at once where nothing in this chat is before it. Another chat's hold
    /// up nothing, so an undo that never returns doesn't reach past New Chat.
    ///
    /// **Shown and saved as its turn comes**, and asked again then whether there
    /// is anything to do: a Redo chosen while its undo was out does nothing
    /// where the host refused that.
    private func queue(_ side: AskUndoStack.Side, of id: UUID, bySystem: Bool) {
        let change: (AskProposalState?) -> AskProposalState? = side == .undo ? { $0?.askedToUndo } : { [self] in
            canRedo(id) ? $0?.askedToRedo : nil
        }
        guard undoQueue.holds(id) || change(turn(id)?.proposalState) != nil else { return settleTheStack(for: id) }
        let shown = shown(id)
        undoQueue.add(id) { [self] in
            guard stillShows(shown), let asked = ask(change, of: id, bySystem: bySystem) else { return nil }
            return { await self.carryOut(asked) }
        }
    }

    /// The card says whether an undo or a redo of its turn waits, and once none
    /// is left the window's stack agrees with it.
    private func undoQueueChanged(for id: UUID) {
        let waits = undoQueue.waits(id)
        if let turn = turn(id), turn.isUndoWaiting != waits { update(id) { $0.isUndoWaiting = waits } }
        if !undoQueue.holds(id) { settleTheStack(for: id) }
    }

    /// The window's undo stack made to agree with the card, once nothing more
    /// is asked of this turn.
    private func settleTheStack(for id: UUID) {
        undoStack.settled(id, on: turn(id)?.canUndoProposal == true ? .undo : canRedo(id) ? .redo : nil)
    }

    /// Whether the change was undone and the app can make it again. A hand-off
    /// was done by the reader in what opened, and `performWithUndo(_:)` knows
    /// nothing of it.
    private func canRedo(_ id: UUID) -> Bool {
        guard let turn = turn(id), turn.answer?.proposal?.kind != .handOff else { return false }
        return turn.proposalState?.canRedo == true
    }

    // MARK: Carried out

    /// A yes, an undo or a redo, shown on its turn and on its way to disk.
    private struct ProposalAsk {
        let turn: AskShownTurn
        let proposal: AskProposal
        /// The turn's state, waiting on what comes of it.
        let state: AskProposalState
        /// The write that saves that, or nil where no chat is kept.
        let saving: Task<Bool, Never>?
        let bySystem: Bool
    }

    /// Ask for `change` of the turn's proposal: the card says it is under way
    /// from here, and it is saved with the turn. Nil where the turn's proposal
    /// can't have it as it stands.
    private func ask(
        _ change: (AskProposalState?) -> AskProposalState?, of id: UUID, bySystem: Bool = false
    ) -> ProposalAsk? {
        guard let current = turn(id), let proposal = current.answer?.proposal,
              let state = change(current.proposalState) else { return nil }
        performingProposals.insert(id)
        keeper.useUndo(of: state)
        update(id) { turn in
            turn.isPerformingProposal = true
            turn.proposalState = state
        }
        return ProposalAsk(
            turn: shown(id), proposal: proposal, state: state, saving: keeper.saveTheYes(to: id, from: self),
            bySystem: bySystem
        )
    }

    /// Carry out what was asked, once it is saved, and write what came of it
    /// onto the turn. Never carried out where the disk refused it: read back
    /// after a quit, the card would offer it again.
    ///
    /// `undoManager` is the window's, for a card that undoes others' changes.
    private func carryOut(_ asked: ProposalAsk, undoManager: UndoManager? = nil) async {
        // Before the domain is asked, so it lands before what came of it does.
        await tellTheEngine(asked.state.outcome, of: asked.proposal).value
        let came: AskProposalState
        if let saving = asked.saving, await !saving.value {
            logger.error("a proposal's yes, undo or redo could not be saved with its chat, so it was not carried out")
            came = asked.state.cameToNothing(nil)
        } else if !asked.proposal.undoes.isEmpty {
            came = await undoWhatItNames(asked, undoManager: undoManager)
        } else {
            switch await keeper.change(undoneBy: asked.state) {
            case .change(let performed):
                came = await keeper.keepingItsUndoApart(
                    Self.carryOut(asked.state, taking: performed, of: asked.proposal, by: domain, logger: logger)
                )
            case .gone: came = asked.state.canNoLongerBeUndone(AskAnnouncement.noLongerUndoable)
            case .unreadable: came = asked.state.cameToNothing(nil)
            }
        }
        await settleProposal(of: asked, with: came)?.value
    }

    /// The yes to "undo that" or "undo everything" (`AskProposal.undoes`): each
    /// change it names is undone as its own card's Undo would, newest first,
    /// and says there what came of it. The domain never sees this card.
    ///
    /// A change undone from its own card since counts as undone. Where some
    /// weren't, the line says so, and where none was the card offers it again.
    private func undoWhatItNames(_ asked: ProposalAsk, undoManager: UndoManager?) async -> AskProposalState {
        let names = Set(asked.proposal.undoes), focus = proposalOutcomeFocus
        let named = stillShows(asked.turn) ? turns.filter { $0.answer?.proposal.map { names.contains($0.id) } == true } : []
        let already = named.count(where: \.isProposalUndone)
        let ended = await undoChanges(named, undoManager: undoManager)
        // Each undo lets the focus go, and this card's line is to take it.
        if focus == asked.turn.id, stillShows(asked.turn), proposalOutcomeFocus == nil { proposalOutcomeFocus = focus }
        let undone = ended.count(where: \.isProposalUndone)
        // What the change's own card says, where it is the only one.
        let its = names.count == 1 ? (ended.first ?? named.first)?.proposalState : nil
        guard already + undone < names.count else {
            return AskProposalState(.confirmed(its.flatMap(AskAnnouncement.proposal) ?? AskAnnouncement.proposal(.undone(nil))))
        }
        let why = switch (names.count, its?.outcome) {
        case (1, .undoing): AskAnnouncement.undoUnknown
        case (1, _): its?.undo?.refusal.flatMap(\.line) ?? AskAnnouncement.notUndone
        default: AskAnnouncement.notAllUndone
        }
        return AskProposalState(undone > 0 ? .confirmed(why) : .failed(why))
    }

    /// Carry `proposal` out, or undo `performed`, off every actor, as `overview(of:)`
    /// reads the overview: a plain `nonisolated async` perform runs where it is
    /// called from, and a slow one on the main actor would hitch the screen.
    /// Says what came of it: the domain's line, an `AskProposalFailure`'s, or a
    /// failure with no words of its own for any other error.
    @concurrent nonisolated private static func carryOut(
        _ asked: AskProposalState, taking performed: AskPerformed?, of proposal: AskProposal, by domain: Domain, logger: Logger
    ) async -> AskProposalState {
        do {
            guard asked.outcome == .undoing else { return asked.done(try await domain.performWithUndo(proposal)) }
            guard let performed else { return asked.cameToNothing(nil) }
            return asked.undone(try await domain.undo(performed, of: proposal))
        } catch let failure as AskProposalFailure {
            return asked.cameToNothing(failure.line)
        } catch {
            // Never the error's own words; `AskProposalFailure` says why. The
            // tag, so the log can tell a host's own fault from one it meant
            // to report.
            logger.error("a proposal failed with an error it didn't explain: \(AskTriage.tag(for: error), privacy: .public)")
            return asked.cameToNothing(nil)
        }
    }

    // MARK: Handed off

    /// What a card opened that will say what came of it, until it has gone.
    private final class HandOff {
        let asked: ProposalAsk
        /// The window's, for a change that can be undone. Weakly: a window
        /// closed meanwhile takes its undo stack.
        weak var undoManager: UndoManager?
        /// Whether it has said anything.
        var hasSpoken = false
        /// Whether the card listens to it no more, as another has finished. It is
        /// kept until it has gone, for what waits for that (`goOn()`).
        var isIgnored = false
        /// The last word waiting to be heard, where one waits for an undo value
        /// to be written to its file (`listen(to:from:)`).
        var hearing: Task<Void, Never>?

        init(_ asked: ProposalAsk, undoManager: UndoManager?) {
            self.asked = asked
            self.undoManager = undoManager
        }
    }

    /// The reader said yes to a `.handOff`: `opener` opens something of the
    /// host's own for it, and the card says that it did, or what came of it
    /// where the host reports that (`AskHandOffRouter`). What AskKit's own card
    /// does, for a host's own control. Ignored for a card that takes no tap,
    /// except that one whose hand-off is still open opens it again
    /// (`AskProposalPhase.handingOff`), so a control that can be tapped twice
    /// reads the phase first.
    ///
    /// **Nothing waits for it.** The reader can swipe away what opened, another
    /// sheet can cover it, and a host can forget to say, so the card can be
    /// opened again while its turn is the newest, and every other card works
    /// meanwhile. What it says is written onto the turn wherever that is by
    /// then, as what comes of a perform is (`confirmProposal(_:)`).
    ///
    /// **It opens before the yes is on disk**, where a perform waits: opening
    /// it changes nothing, so a write the disk refuses loses only the card's
    /// word that it was opened. Read back after the app quit with it open, as
    /// the system can end an app behind the camera, the card says it can't
    /// tell what came of it and offers to open it again.
    ///
    /// A change it finished with an undo value goes on `undoManager`'s stack,
    /// as `confirmProposal(_:undoManager:)`'s does.
    public func openProposal(_ turn: Turn, with opener: AskDraftOpenAction, undoManager: UndoManager? = nil) {
        let again = proposalPhase(for: turn)?.canOpenAgain == true
        openProposal(turn, with: opener, again: again, awaitingTheOutcome: false, undoManager: undoManager)
    }

    /// `openProposal(_:with:undoManager:)`, from the card itself when
    /// `awaitingTheOutcome`. `again` is which of its buttons the reader tapped:
    /// its yes, or the one beside the line that says it was opened. A second
    /// tap on the yes can land before that button has gone, and opens nothing.
    func openProposal(
        _ turn: Turn, with opener: AskDraftOpenAction, again: Bool, awaitingTheOutcome: Bool, undoManager: UndoManager?
    ) {
        guard let current = self.turn(turn.id), let proposal = current.answer?.proposal, proposal.kind == .handOff,
              let phase = proposalPhase(for: current), again ? phase.canOpenAgain : phase.takesATap,
              // Before the host is asked, which can end the chat as it opens.
              let asked = ask({ _ in AskProposalState(.performing) }, of: turn.id) else { return }
        // What opens takes the focus, and no line waits for it.
        letTheOutcomesFocusGo()
        handOffs[turn.id] = nil
        let report = AskHandOffReport()
        guard opener.open(proposal, reporting: report) == .willReport || report.outcome != nil else {
            settleProposal(of: asked, with: AskProposalState(.handedOff(nil)))
            return
        }
        tellTheEngine(asked.state.outcome, of: proposal)
        let handOff = HandOff(asked, undoManager: undoManager)
        handOffs[turn.id] = handOff
        if awaitingTheOutcome, stillShows(asked.turn) { handOffFocus = turn.id }
        // Holds the store until the report goes, as a perform's task does.
        report.heard { self.listen(to: $0, from: handOff) }
    }

    /// Hear what a hand-off said, once the file of an undo value too heavy for
    /// its turn is written, and in the order it was said: at once where there is
    /// no such value.
    private func listen(to word: AskHandOffReport.Word, from handOff: HandOff) {
        var came: AskProposalState?
        if case .finished(let performed) = word { came = handOff.asked.state.done(performed) }
        guard handOff.hearing != nil || came.map(keeper.keepsItsUndoApart) == true else {
            return hear(word, from: handOff, finishing: came)
        }
        handOff.hearing = Task { [before = handOff.hearing] in
            await before?.value
            if let finished = came { came = await keeper.keepingItsUndoApart(finished) }
            hear(word, from: handOff, finishing: came)
        }
    }

    /// What a hand-off said, written onto its turn (`settleProposal`).
    ///
    /// **Only the one opened last can say that it failed or was closed.** Said
    /// of one opened before it, the card would stop waiting for the one the
    /// reader is in. That one finished is true whichever it was, and the card,
    /// which has one line and one Undo, then listens to no other.
    ///
    /// **What came of it is announced as what opened goes**, not over what the
    /// reader is still in, and the card's line takes VoiceOver's focus then.
    ///
    /// `came` is what the change it finished came to.
    private func hear(_ word: AskHandOffReport.Word, from handOff: HandOff, finishing came: AskProposalState?) {
        let id = handOff.asked.turn.id
        let isTheLast = handOffs[id] === handOff && !handOff.isIgnored
        switch word {
        case .finished:
            guard let came else { return }
            guard finishedHandOffs.insert(id).inserted else {
                logger.error("a hand-off opened more than once finished more than once, and its card says only what the first one did")
                return keeper.doneWithUndo(of: handOff.asked.state, into: came, for: self)
            }
            if !isTheLast {
                let open = handOffs[id] ?? handOff
                (open.isIgnored, handOffs[id]) = (true, open)
            }
            settle(handOff, with: came, announcing: !isTheLast)
            // On the stack of the window it was opened from, as a perform's is.
            if let undoManager = handOff.undoManager, turn(id)?.canUndoProposal == true {
                undoStack.add(id, named: handOff.asked.proposal.actionLabel, on: undoManager)
            }
        case .failed(let line) where isTheLast: settle(handOff, with: AskProposalState(.failed(line)))
        case .cancelled where isTheLast: settle(handOff, with: AskProposalState(.cancelled))
        case .gone where isTheLast:
            if !handOff.hasSpoken { settle(handOff, with: AskProposalState(.cancelled)) }
            handOffs[id] = nil
            if handOffFocus == id {
                handOffFocus = nil
                proposalOutcomeFocus = id
            }
            if let state = turn(id)?.proposalState { announce(state) }
            goOn()
        case .gone where handOffs[id] === handOff:
            handOffs[id] = nil
            goOn()
        case .failed, .cancelled, .gone: break
        }
    }

    private func settle(_ handOff: HandOff, with came: AskProposalState, announcing: Bool = false) {
        handOff.hasSpoken = true
        settleProposal(of: handOff.asked, with: came, announcing: announcing)
    }

    /// The host has opened something of its own for a `.handOff` by itself, and
    /// the turn records that much. `line` is what the card then says, or nil
    /// for its own ("Opened in the app").
    ///
    /// For a host's own control that opened it: AskKit's card, and a control
    /// that means to say what came of it, go through
    /// `openProposal(_:with:undoManager:)`. The domain is never asked: there is
    /// nothing to perform and nothing to fail, so the outcome is recorded at
    /// once rather than through a task, and it is `handedOff` and not
    /// `confirmed`, since nothing says what the reader then does.
    public func handOffProposal(_ turn: Turn, line: String? = nil) {
        guard let current = self.turn(turn.id), current.answer?.proposal?.kind == .handOff,
              proposalPhase(for: current)?.takesATap == true else { return }
        // What opened takes the focus, and no line waits for it.
        letTheOutcomesFocusGo()
        recordProposal(turn.id, AskProposalState(.handedOff(line)))
    }

    /// The reader said not now. Nothing is carried out, and the card says so.
    public func declineProposal(_ turn: Turn) {
        declineProposal(turn, awaitingTheOutcome: false)
    }

    /// `declineProposal(_:)`, from the card itself when `awaitingTheOutcome`,
    /// as `confirmProposal(_:awaitingTheOutcome:)` is.
    func declineProposal(_ turn: Turn, awaitingTheOutcome: Bool) {
        guard let current = self.turn(turn.id), proposalPhase(for: current)?.takesATap == true else { return }
        proposalOutcomeFocus = awaitingTheOutcome ? turn.id : nil
        recordProposal(turn.id, AskProposalState(.declined))
    }

    /// The card under this turn has asked its outcome line to take the focus
    /// `proposalOutcomeFocus` held for it.
    func proposalOutcomeFocused(_ id: UUID) {
        guard proposalOutcomeFocus == id else { return }
        proposalOutcomeFocus = nil
    }

    /// What came of a yes, an undo or a redo, written onto its turn wherever
    /// the turn is now: on screen, as the turn that asked for it or as the same
    /// turn read back in its chat opened again, and in the filing of its chat
    /// where that chat has ended since. Lost there, it would leave the filed
    /// card offering the action again, and a second yes would carry it out
    /// twice.
    ///
    /// Where its chat has left the screen since, opened again or not, the
    /// keeper keeps it for a copy the write misses, until the turn's next yes,
    /// undo or redo retires it (`AskChatKeeper.settle(_:of:for:)`): the filing
    /// a chat was opened from can still hold the last one. The write is queued
    /// here, before the reader can ask for the next, so it lands before that
    /// one is saved and never over it.
    ///
    /// The task is that write, or nil where there is none.
    @discardableResult
    private func settleProposal(
        of asked: ProposalAsk, with came: AskProposalState, announcing: Bool = true
    ) -> Task<Void, Never>? {
        let id = asked.turn.id
        performingProposals.remove(id)
        let leftTheScreen = !stillShows(asked.turn)
        if came.settles(turn(id)?.proposalState) {
            recordProposal(id, came, bySystem: asked.bySystem, announcing: announcing)
        }
        // Its chat ended while the domain worked (New Chat, or an earlier chat
        // opened in its place), filed with the turn waiting on this.
        let writing = leftTheScreen ? keeper.settle(came, of: id, for: self) : nil
        keeper.doneWithUndo(of: asked.state, into: came, for: self)
        return writing
    }

    private func recordProposal(_ id: UUID, _ state: AskProposalState, bySystem: Bool = false, announcing: Bool = true) {
        update(id) { turn in
            turn.isPerformingProposal = false
            turn.proposalState = state
        }
        keeper.save(from: self)
        if let proposal = turn(id)?.answer?.proposal { tellTheEngine(state.outcome, of: proposal) }
        if announcing { announce(state, bySystem: bySystem) }
        goOn()
    }

    private func announce(_ state: AskProposalState, bySystem: Bool = false) {
        guard let line = AskAnnouncement.proposal(state) else { return }
        proposalAnnouncement = AskProposalAnnouncement(line: line, isTheSystems: bySystem)
    }

    /// Tell the engine what became of a card, after whatever it was told
    /// before: a sheet can be closed as it opens, and told of in the other
    /// order it would be open for good.
    @discardableResult
    private func tellTheEngine(_ outcome: AskProposalOutcome, of proposal: AskProposal) -> Task<Void, Never> {
        let telling = Task { [engine, before = toldTheEngine] in
            await before?.value
            await engine.noteOutcome(outcome, of: proposal)
        }
        toldTheEngine = telling
        return telling
    }

    /// The reader's attention is elsewhere, so what comes of a card leaves
    /// their focus where they took it.
    private func letTheOutcomesFocusGo() {
        proposalOutcomeFocus = nil
        handOffFocus = nil
    }

    /// A turn read back from disk, carrying out its proposal where this
    /// process still is.
    private func readBack(_ entry: AskThreadEntry<Row>) -> Turn {
        var turn = Turn(entry: entry, couldNotReadDataLine: domain.couldNotReadDataLine)
        turn.isPerformingProposal = isCarryingOut(turn)
        return turn
    }

    /// Whether this process is doing what the turn waits on
    /// (`performingProposals`).
    private func isCarryingOut(_ turn: Turn) -> Bool {
        turn.proposalState?.isOut == true && performingProposals.contains(turn.id)
    }

    private func apply(_ event: AskTurnEvent<Row>, to id: UUID) {
        let now = clock()
        update(id) { turn in
            switch event {
            case .tier(let tier):
                turn.runs(on: tier)
            case .activity(let activity):
                turn.activity = activity
            case .activityEnded:
                turn.activity = nil
            case .partial(let text):
                // Not once the answer has landed, as for `.rowsRead` and
                // `.restarted`: a late snapshot would write over the answer's
                // tidied prose. `AskEngine` sends none after it; an engine of
                // a host's own might.
                if turn.answer == nil { turn.write(text, at: now) }
            case .rowsRead(let rows):
                // Everything the turn has read so far: the wait row counts
                // them, and a turn the reader stops keeps them as its
                // grounding. **Not a bank to draw:** the grid draws
                // `answer.tiles`, the rows the model chose, and only once it
                // has chosen them (`AskThreadRow.answerBody`).
                if turn.answer == nil { turn.rowsRead = rows }
            case .restarted(let tier):
                // The attempt that wrote what is on screen was thrown away, and
                // the one taking over has drawn nothing yet. So its prose
                // goes, and the rows it read go with it: a Stop before the new
                // attempt's first words keeps none of the old.
                // Grounded prose too, after a hand-down or a rollover: the one
                // exception to house rule 5, and the type's note says why.
                if turn.answer == nil {
                    turn.write("", at: now)
                    turn.rowsRead = []
                }
                turn.runs(on: tier)
                turn.activity = .restarted(tier)
            case .summarized:
                turn.summarizedBefore = true
            case .refining:
                turn.activity = .custom(AskActivity.refiningKey)
            case .furtherChanges: break
            case .answer(let answer):
                if turn.answer != nil { turn.revision += 1 }
                turn.settle(answer, at: now)
                turn.activity = nil
            }
        }
        if case .furtherChanges(let further) = event { takeAlong(further, for: id) }
        if case .answer = event { noteTerminal(id, at: now) }
    }

    // MARK: - Lifecycle

    /// Stop the turn in flight where it stands. What it had said stays as its
    /// answer; a turn that had said nothing offers Try Again. Nothing leaves
    /// the thread.
    ///
    /// - Parameter byReader: whether the reader asked for the stop, as the
    ///   screen's Stop buttons do: the note under the prose the turn kept, or
    ///   the line of a turn stopped before its first word, then reads "You
    ///   stopped this answer". Any other stop, such as a host's own, says
    ///   nothing of the reader: the prose it kept reads "Answer cut short",
    ///   and a turn stopped before its first word shows `AskError.stopped`'s
    ///   own line ("Couldn't answer that just now"), with Try Again either
    ///   way.
    ///
    /// A question still waiting to be asked, for the saved thread's read or a
    /// chat change, has no turn to keep it, and goes back to the composer,
    /// with its scope and its photo, unless the reader has begun another
    /// there (`returnTheWaitingQuestion()`).
    ///
    /// A question asked after it, at once or not, reaches the engine after
    /// the engine has stopped.
    public func stop(byReader: Bool = false) {
        // A question asked after it waits in `start`.
        returnTheWaitingQuestion()
        settleTurnInFlight(byReader: byReader)
        // Queued as a chat change is, not sent from a task of its own: the
        // engine's `stop()` cancels whatever it is asking when it lands, and
        // sent beside a question asked in the same tick, it could land second
        // and cancel that question (`changingChat`).
        queueChatChange { [engine] _ in await engine.stop() }
        keeper.save(from: self)
    }

    /// New Chat: put the screen back the way it opened. The turn in flight is
    /// stopped where it stands and goes with the chat, the chat's turns are
    /// filed with the earlier chats on a domain that keeps them, the composer
    /// empties, and the next question starts a new conversation. The feedback
    /// attachments the chat produced go with it. Called before the saved
    /// thread has been read, it ends the chat once the read has landed.
    ///
    /// A question asked after it, at once or not, waits until the engine has
    /// been reset for the new chat.
    public func startOver() {
        // A question asked after it waits in `start`.
        startOver(from: nil)
    }

    /// New Chat from the screen with this id, or from the host where it's
    /// nil (`startOver()`): that screen's composer takes the focus for the
    /// new chat, or every screen's for the host's (`threadEndOrigin`).
    func startOver(from screen: UUID?) {
        endTheChat(from: screen, filing: true)
    }

    /// Delete All Chats: forget the earlier chats, and the one on screen,
    /// which ends the way New Chat ends it and isn't filed on the way out. A
    /// thread that couldn't be read goes too, whether set aside or still in
    /// the thread's place: deleting it is the reader's own instruction. Does
    /// nothing on a domain that keeps no chats.
    public func deleteAllThreads() {
        deleteAllThreads(from: nil)
    }

    /// Delete All Chats from the screen with this id, or from the host where
    /// it's nil (`deleteAllThreads()`), named as New Chat names it
    /// (`startOver(from:)`).
    func deleteAllThreads(from screen: UUID?) {
        guard offersHistory else { return }
        endTheChat(from: screen, filing: false)
    }

    /// End the chat on screen, for New Chat, or for Delete All Chats where it
    /// isn't `filing`: the screen at the tap, before the saved thread is read
    /// as after, then the disk, then the engine.
    private func endTheChat(from screen: UUID?, filing: Bool) {
        // The turn in flight first, as opening an earlier chat settles it, so
        // the chat is filed with it and comes back whole. Before the read, it
        // is a question waiting for the read, and it goes with the chat.
        settleTurnInFlight(byReader: true)
        keeper.noteRequest()
        emptyTheComposer()
        isThinking = false
        forgetWhatTheChatLeft()
        // Named for the screen that asked, ahead of the bump the screens hear.
        threadEndOrigin = screen
        threadGeneration += 1
        // After the saved thread is read. Before it, the chat on screen is
        // still empty: New Chat would file nothing and clear a thread the
        // reader never saw, and the read landing afterwards would put it back,
        // or put back a chat Delete All Chats deleted. Queued rather than
        // waiting on the read beside whatever else does, so a question asked
        // after it is asked after it.
        guard hasRestored || !keeper.keepsChats else {
            queueChatChange { store in
                await store.restoration().value
                store.keeper.end(store, filing: filing)
                await store.resetEngine()
            }
            return
        }
        keeper.end(self, filing: filing)
        queueChatChange { await $0.resetEngine() }
    }

    private func emptyTheComposer() {
        draft = ""
        pendingPhoto = nil
    }

    /// What the store keeps of a chat besides its turns, let go as the chat
    /// leaves the screen, whatever takes its place: what the reader passed
    /// over, the turn that last ended, the card waiting to speak, the changes
    /// the system's Undo would reach, the undos still waiting for their turn,
    /// and the question the quota refused.
    private func forgetWhatTheChatLeft() {
        declinedStarters = []
        declinedFollowUps = []
        lastTerminalTurn = nil
        lastTerminalTurnEndedAt = nil
        letTheOutcomesFocusGo()
        undoQueue.forgetWhatWaits()
        undoStack.removeAll()
        systemUndo = nil
        quotaRefusal = nil
    }

    /// The engine's side of a chat ending: its turn stopped, then the chat
    /// reset, then a warm for a question already begun.
    private func resetEngine() async {
        // Stopped before it is reset: a turn left running would finish unseen
        // and spend its request.
        await engine.stop()
        await engine.reset()
        await readKeptConversation()
        // The warm went with the chat. The composer is empty now, so this
        // warms nothing; the next question's first keystroke will, after the
        // reset rather than before it.
        await rewarm()
    }

    /// Queue a chat change after the one before it, and say when it is done.
    /// The last one queued clears `changingChat` as it ends.
    @discardableResult
    private func queueChatChange(
        _ change: @escaping @MainActor (AskConversationStore) async -> Void
    ) -> Task<Void, Never> {
        let previous = changingChat
        chatChangesQueued &+= 1
        let mine = chatChangesQueued
        let next = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            await change(self)
            guard self.chatChangesQueued == mine else { return }
            self.changingChat = nil
            self.goOn()
        }
        changingChat = next
        return next
    }

    /// Settle the turn in flight, and say whether there was one to settle,
    /// which is then a turn to save.
    @discardableResult
    private func settleTurnInFlight(byReader: Bool) -> Bool {
        // A task still out while the store has stopped thinking is a turn that
        // failed and is reading what the engine keeps before it saves itself
        // and forgets its reveal (`begin`): a failure stops the store thinking
        // in the update that writes it, so Try Again shows at once. Let go in
        // that hop, the task does neither, so this does both, as for a turn
        // whose answer landed before its stream ended.
        let failedInTheHop = task != nil && !isThinking
        task?.cancel()
        task = nil
        waitingQuestion = nil
        guard isThinking || failedInTheHop else { return false }
        isThinking = false
        guard let last = turns.last else { return false }
        // The overtaken turn's reveal chunks have to be forgotten by whoever
        // settles it, an answered or a failed one included: its own task
        // returns on cancellation, and the answer or the failure can land a
        // moment before the stream ends. Left behind, the settled turn draws
        // through the reveal's renderer for the life of the screen
        // (`forgetChunksOnceSettled`).
        defer { forgetChunksOnceSettled(last.id) }
        // A turn to save either way, one that ended before its stream did
        // included: the task that would have saved it returns on the
        // cancellation.
        if !last.isComplete { markStopped(last.id, byReader: byReader) }
        leaveTheFurtherChanges()
        return true
    }

    /// Put the question still waiting to be asked back in the composer, as
    /// Stop or a newer question lets it go: it has no turn to keep it, as a
    /// stopped turn keeps its question, and the draft it came from was
    /// emptied as it was sent. Its scope comes back with it, and its photo
    /// where none waits there. Only into an empty draft: one the reader has
    /// begun since is the newer question, and the waiting one goes.
    private func returnTheWaitingQuestion() {
        guard let waiting = waitingQuestion, draft.isEmpty else { return }
        draft = waiting.text
        draftScope = waiting.scope
        if pendingPhoto == nil, let photo = waiting.photo, let image = waiting.image {
            attachPhoto(image, label: photo.label, reference: photo.reference)
        }
    }

    /// Settle a turn that was stopped before it finished. What it had written
    /// is its answer; a turn that had written nothing offers Try Again, under
    /// a line that says the reader stopped it when they did.
    /// `byReader` is whether the reader asked for the stop (`AskTurn.stopped`).
    private func markStopped(_ id: UUID, byReader: Bool) {
        guard let stopped = turn(id), !stopped.isComplete else { return }
        // Whoever stopped it, what comes after it was stopped with it.
        leaveTheFurtherChanges()
        if stopped.hasContent {
            // The text it had written is its answer. The rows it had read stay
            // with it as `matches`, so the evidence line can still say what the
            // prose stood on; the model never got to choose which to show, so
            // the grid draws none of them.
            update(id) { turn in
                turn.stopped = byReader
                turn.activity = nil
                turn.answer = AskAnswer(
                    text: turn.text, matches: turn.rowsRead, tiles: [],
                    followUps: [], questionKind: nil, isTruncated: true
                )
            }
            noteTerminal(id, at: clock())
        } else {
            update(id) { turn in
                turn.stopped = byReader
                turn.activity = nil
            }
            // The reader's own stop says so, and offers Try Again all the
            // same: "Couldn't answer" would be untrue (`AskTurn.Failure`).
            fail(id, with: .stopped, stoppedByReader: byReader)
        }
    }

    private func fail(_ id: UUID, with error: AskError, stoppedByReader: Bool = false) {
        // A turn ends once. An engine that answers and then throws breaks the
        // stream's contract, and its answer stays without a failure under it.
        guard let failing = turn(id), !failing.isComplete else {
            logger.error("a turn that had ended failed again: \(AskTriage.tag(for: error), privacy: .public)")
            return
        }
        // A refused or ungrounded failure has somewhere to go: the coaching,
        // two starters under the line, so a blocked reader isn't left at a
        // dead end.
        let coaching = error.isCoached ? Array(availableStarters.prefix(2)) : []
        update(id) { turn in
            turn.activity = nil
            turn.failure = AskTurn.Failure(
                message: Turn.Failure.message(
                    for: error, stoppedByReader: stoppedByReader, couldNotReadDataLine: domain.couldNotReadDataLine
                ),
                isRetryable: error.isRetryable,
                error: error,
                coaching: coaching
            )
        }
        noteTerminal(id, at: clock())
        // Whatever the mirror says yet: where Private Cloud Compute was asked
        // and refused, the seam's refresh lands beside the failure, after it,
        // and the banner shows once it has.
        if case .quotaReached = error { quotaRefusal = status.quotaResets }
        // As in `begin`: never clear the flag on behalf of a turn that has
        // been overtaken.
        if turns.last?.id == id { isThinking = false }
    }

    // MARK: - The library, the model, the disk

    /// Read the library's overview and the starters again, give a failure
    /// read back from disk its coaching, and have the engine read every
    /// tier's state again (`AskAnswering.refreshStatus()`). The screen calls it
    /// as it appears and as the app comes back to the foreground. A host may
    /// call it too, such as when its library changes while the screen is up.
    ///
    /// Beside those, what the disk refused is tried again: a thread the
    /// device was too locked to read, a save, a chat New Chat couldn't file,
    /// what Delete All Chats couldn't delete, and the feedback attachments a
    /// chat that ended left. The screen coming back is
    /// the moment the reader is looking, on every platform.
    ///
    /// **The overview holds back nothing else.** It is the host's hook, and
    /// one that counts a library over the network, or never returns, would
    /// keep a device that can't serve from saying so and leave a refused
    /// save waiting. So the three run at once, and the overview gets the
    /// domain's turn deadline (`AskDomain.turnDeadline`), the time its hooks
    /// have within a turn: one still out then is abandoned, and the overview
    /// read before it stands. The overview is read off the main actor.
    public func refresh() async {
        await refresh { _ in }
    }

    /// `refresh()` as the screen holding `screen` appears, which also arms
    /// its warm session (`prewarm(for:)`) once the tiers' state is read, so
    /// the warm goes to the tier that serves now, and no later: a reader who
    /// types while a slow overview is still out gets a warm all the same.
    ///
    /// Not for a screen gone by then, whose task is cancelled.
    /// `screenDisappeared(_:)` has let its warm go, and arming it again would
    /// keep one for a screen nobody is on.
    func refresh(warmingFor screen: UUID) async {
        await refresh { store in
            guard !Task.isCancelled else { return }
            await store.prewarm(for: screen)
        }
    }

    /// `refresh()` as the app comes back to the foreground, which also warms
    /// a half-typed question again (`rewarm()`), as
    /// `refresh(warmingFor:)` arms the first one: after the tiers' state,
    /// and never after the overview.
    func refreshAndRewarm() async {
        await refresh { await $0.rewarm() }
    }

    /// `refresh()`, with `warm` run as soon as the tiers' state is read.
    private func refresh(thenWarming warm: @escaping @MainActor (AskConversationStore) async -> Void) async {
        async let overviewRead: Void = readOverview()
        async let statusRead: Void = readStatus(thenWarming: warm)
        async let diskRetry: Void = retryWhatWaitsOnTheDisk()
        _ = await (overviewRead, statusRead, diskRetry)
    }

    /// `refresh()`'s read of the overview and the starters it gives.
    private func readOverview() async {
        overviewReadsBegun &+= 1
        let read = overviewReadsBegun
        let domain = domain
        let fresh = try? await AskDeadline.run(domain.turnDeadline) { await Self.overview(of: domain) }
        guard let fresh else {
            guard !Task.isCancelled else { return }
            logger.error("the domain's overview did not return within its turn deadline, so the last one read stands")
            // Before any read has landed, the first screen waits no longer: it
            // opens as on a library it knows nothing of, never one it calls
            // empty (`AskStage.firstScreenIsKnown`).
            if !hasReadOverview { overviewIsOverdue = true }
            return
        }
        guard read > overviewReadLanded else { return }
        overviewReadLanded = read
        overview = fresh
        // Ask for as many as the first screen can show, or a domain that
        // windows by this number hands back a phone's three on a Mac.
        starters = domain.starters(overview: fresh, window: AskLayout.starterBank)
        hasReadOverview = true
        restoreCoaching()
    }

    /// The domain's overview, read off every actor: a plain `nonisolated
    /// async` overview runs where it is called from, and a count over a large
    /// store on the main actor would hitch every return to the foreground.
    @concurrent nonisolated private static func overview(of domain: Domain) async -> AskOverview {
        await domain.overview()
    }

    /// `refresh()`'s read of every tier's state, and of whether the engine
    /// keeps a conversation, then its warm.
    private func readStatus(thenWarming warm: @MainActor (AskConversationStore) async -> Void) async {
        await engine.refreshStatus()
        await readKeptConversation()
        // After the refresh, not before: until it returns, a mirror nobody
        // has published to reads as a tier serving (`statusIsRead`).
        hasRefreshedStatus = true
        await warm(self)
    }

    /// Whether the first screen can trust the mirror yet: its seam has
    /// published to it, or the engine's refresh has returned, for an engine
    /// whose refresh publishes nothing. Before either, nothing serving and
    /// nothing known look alike, and a device that can't serve would open on
    /// the ready screen for the length of a Private Cloud Compute probe.
    var statusIsRead: Bool { hasRefreshedStatus || status.hasHeardFromSeam }

    /// Give the coaching back to a refused or ungrounded failure that has
    /// none, such as one read back from disk.
    ///
    /// The coaching isn't persisted: it is `AskStarter`s the domain makes from
    /// the library, and frozen on disk it would pin a suggestion to a library
    /// that has since changed. So it is derived again here, or a failure read
    /// back would leave the reader at the dead end the coaching exists to
    /// avoid. Here rather than in `restoreIfNeeded`, because `starters` is
    /// empty until `refresh()` has read them.
    private func restoreCoaching() {
        let offered = Array(availableStarters.prefix(2))
        guard !offered.isEmpty else { return }
        for turn in turns where turn.failure?.coaching.isEmpty == true {
            guard let failure = turn.failure, failure.error?.isCoached == true else { continue }
            update(turn.id) { turn in
                turn.failure = AskTurn.Failure(
                    message: failure.message, isRetryable: failure.isRetryable,
                    error: failure.error, coaching: offered
                )
            }
        }
    }

    /// Keep a session warm on the host's behalf: one is warmed as the reader's
    /// question begins (`draft`), or now if they have one half-typed, until
    /// `releaseWarmSession()`. `AskScreen` warms for itself; call this only to
    /// keep warming while no Ask screen is up.
    ///
    /// **An appearance alone warms nothing.** A warm on Private Cloud Compute
    /// spends a request of the reader's daily quota, and most appearances,
    /// returns to the app and New Chats ask nothing. The cost is a cold start
    /// for a first question nobody typed, such as a starter. Nor does a
    /// question a prefill left that the reader hasn't touched.
    public func prewarm() async {
        keepsWarm = true
        await warmForTheReadersDraft()
    }

    /// `prewarm()` for the screen that holds `screen`, until it disappears
    /// (`screenDisappeared(_:)`).
    func prewarm(for screen: UUID) async {
        warmingScreens.insert(screen)
        await warmForTheReadersDraft()
    }

    private func warmForTheReadersDraft() async {
        guard draftIsReaders else { return }
        await engine.prewarm()
    }

    /// Warm again, while a screen still wants a warm session and the reader's
    /// question has begun: as the app comes back to the foreground with a
    /// half-typed question, where a warm made before it left may be past
    /// `AskEngine.warmMaxAge`, 300 s, and a younger one the engine leaves
    /// alone. As a chat ends the warm goes with it and the composer is empty,
    /// so this warms nothing until the next keystroke. Never once every screen
    /// has gone: a warm nobody will take is retained until a screen next
    /// disappears.
    func rewarm() async {
        guard wantsWarm, draftIsReaders else { return }
        await engine.prewarm()
    }

    /// Undo the host's `prewarm()`: stop warming for it, and drop a warm
    /// session no question took (`AskAnswering.forgetWarmIfEmpty()`), unless an
    /// Ask screen that is up still wants one. A kept conversation stays. Kept,
    /// a warm session nobody takes would hold its tool set, its collector and
    /// its relay for the life of the process.
    public func releaseWarmSession() async {
        keepsWarm = false
        guard !wantsWarm else { return }
        await engine.forgetWarmIfEmpty()
    }

    // MARK: - The screens
    //
    // What a screen hands the face in a host's slot, its style and whether its
    // composer is raised over it, isn't kept here: one store stands behind a
    // screen in each of an app's windows, and each window has a slot of its
    // own, which holds what its own screen reports (`askComposerSlot`).

    /// The screen holding `screen` has gone: its warm session goes unless
    /// another screen wants it (`releaseWarmSession()`).
    func screenDisappeared(_ screen: UUID) async {
        warmingScreens.remove(screen)
        guard !wantsWarm else { return }
        await engine.forgetWarmIfEmpty()
    }

    /// Open Apple's limit-increase route: what Show options does, on the
    /// quota banner and on the settings card.
    public func showLimitIncrease() async {
        await engine.showLimitIncrease()
    }

    /// Read the thread back from disk, once. A domain that keeps its thread
    /// for the process only (`AskPersistence.perLaunch`) restores nothing.
    ///
    /// Every caller waits for the same read, so a host that awaits this before
    /// asking never puts its question into a thread the read then replaces.
    /// The screen calls it as it appears, and a host may call it first.
    public func restoreIfNeeded() async {
        await restoration().value
    }

    /// The read of the saved thread: begun on the first call, shared by every
    /// call after it.
    private func restoration() -> Task<Void, Never> {
        if let restoring { return restoring }
        let read = Task { [weak self] in
            guard let self else { return }
            await self.restore()
        }
        restoring = read
        return read
    }

    private func restore() async {
        defer { hasRestored = true }
        let restored = await keeper.restore(onto: self)
        // The session died with the process; the thread didn't. Handing the
        // engine the tail is what lets the first question on a restored thread
        // start its session with a recap rather than with nothing: "is it
        // still on loan?" the next morning has an *it*.
        if await handTheEngineTheTail(of: restored) { await readKeptConversation() }
        // Only now: a save the disk refuses as the engine takes the tail waits
        // on the same word.
        keeper.stopWatchingIfNothingWaits()
    }

    /// Hand the engine the tail of a chat read back, and say whether it has
    /// one: a chat no model answered has none.
    private func handTheEngineTheTail(of entries: [AskThreadEntry<Row>]) async -> Bool {
        let tail = Self.recapTail(from: entries, domain: domain)
        guard !tail.isEmpty else { return false }
        await engine.resume(from: tail)
        return true
    }

    /// What the engine is told a restored thread said: its last exchanges
    /// by the rule the engine keeps its own tail by (`AskContinuation`), a
    /// model's answer with prose, the one the reader stopped included, newest
    /// last. The newest one's titles are widened to the domain's referent,
    /// which is the list a follow-up's "those" resolves against.
    static func recapTail(from entries: [AskThreadEntry<Row>], domain: Domain) -> [AskThreadTail] {
        AskContinuation.tail(from: entries, referent: domain.referent(from:))
    }

    /// Try again what the disk refused: a thread the device was too locked to
    /// read, a save it failed, a chat New Chat couldn't file, and what Delete
    /// All Chats couldn't delete. As protected data comes back
    /// (`UIApplication`'s `.protectedDataDidBecomeAvailable`, on the iOS
    /// family) and as the screen does (`refresh()`). Does nothing when
    /// nothing waits. A domain that keeps no thread can still owe the
    /// feedback attachments a chat left, and those are tried again too.
    ///
    /// Asked while the saved thread is still being read, it waits for the
    /// read rather than doing nothing, since what the read leaves held is
    /// what it is for; a read nothing has begun, it doesn't begin.
    func retryWhatWaitsOnTheDisk() async {
        if keeper.keepsChats, !hasRestored, let restoring { await restoring.value }
        guard !keeper.keepsChats || hasRestored else { return }
        // The engine is handed the thread's tail as a launch hands it, unless
        // the reader has asked since: the conversation that holds is newer
        // than anything on disk.
        if let read = await keeper.rereadHeldThread(onto: self), !isThinking, await handTheEngineTheTail(of: read) {
            await readKeptConversation()
        }
        await keeper.retryOwedWrites(of: self)
    }

    /// Protected data is back: try again what the disk refused.
    func protectedDataBecameAvailable() {
        Task { await retryWhatWaitsOnTheDisk() }
    }

    // MARK: - Earlier chats

    /// Whether this domain keeps chats to go back to. A per-launch domain
    /// forgets a chat with the process, so there is nothing to list.
    var offersHistory: Bool { keeper.keepsChats }

    /// The chat on screen as the history list shows it, above the earlier
    /// ones: the turns New Chat would file. Nil until one of them has ended.
    ///
    /// Read from the thread's shape, so a view that reads it, the toolbar's
    /// chats and the pane beside iPhone Duo's fold, hears a turn end and not
    /// every snapshot of one.
    public var currentSummary: AskThreadSummary? {
        // The shape: `shape`.
        guard offersHistory, let ended = shape.ended else { return nil }
        return AskThreadSummary(
            id: currentChatID, title: ended.title, startedAt: ended.startedAt,
            updatedAt: ended.updatedAt, turnCount: ended.count,
            firstTurn: ended.first, lastTurn: ended.last
        )
    }

    /// Read the list of earlier chats again. The earlier chat on screen is
    /// left out of it while it is there, and so are a filing an earlier chat
    /// opening has made of the chat still on screen and a chat deleted whose
    /// removal hasn't landed; a chat New Chat ended whose filing hasn't is on
    /// it.
    public func loadHistory() async {
        await keeper.loadHistory()
    }

    /// Go back to an earlier chat from the history list.
    ///
    /// The turn in flight stops where it stands, and the chat on screen is
    /// filed first, so nothing the reader leaves is discarded to open another:
    /// a chat that can't be filed stays on screen, and nothing opens. The
    /// chosen chat becomes the thread and comes off the list, the composer
    /// empties unless anything has reached it since the tap (a question Stop
    /// gave back, one typed or prefilled while the chat opened), and the
    /// engine is handed the chat's tail the way a relaunch hands one, so the
    /// next question starts its session with a recap. A filing of the chat on
    /// screen itself, which an interrupted write can leave, joins the
    /// screen's turns instead, and the chat goes on.
    ///
    /// A chat gone from disk leaves the list. One that won't read stays on it
    /// untouched, and nothing opens. Nothing opens either while the thread's
    /// place on disk holds what is nowhere else (a saved thread a locked
    /// device couldn't read, or a chat New Chat couldn't file): opening would
    /// write over it. Does nothing on a domain that keeps no chats.
    ///
    /// Queued behind any chat change before it, and given way to by any asked
    /// for while it reads or files, so the reader's last tap wins and two
    /// opens never file the same chat over the one between them.
    public func openThread(_ summary: AskThreadSummary) async {
        await openThread(summary) { _ in }
    }

    /// `openThread(_:)`, telling the list the chat was chosen from what came
    /// of it (`AskChatOpenOutcome`) as soon as that is known, once: before the
    /// engine is handed the chat and before the warm, either of which can
    /// take as long as a turn's deadline, which a list waiting on the word
    /// shouldn't.
    func openThread(_ summary: AskThreadSummary, reporting report: @escaping @MainActor (AskChatOpenOutcome) -> Void) async {
        guard offersHistory else {
            report(.refused)
            return
        }
        let request = keeper.noteRequest(toOpen: summary)
        // The composer as the tap left it, which the open empties only if
        // nothing has written to it by the time the chat lands.
        let composerAtTheTap = composerRevision
        await queueChatChange { store in
            // After the saved thread is read. Before it, the chat on screen is
            // still empty, so the thread on disk would be written over without
            // being filed, and the read landing afterwards would replace the
            // chat opened.
            await store.restoration().value
            await store.open(summary, request: request, composerAtTheTap: composerAtTheTap, reporting: report)
        }.value
        // The reset took the warm. With the composer emptied this warms
        // nothing until the reader types; a question that reached it during
        // the open, or a chat that rejoined its own filing and kept both,
        // warms as a return to the app would. Last, so the chat is on screen
        // before anything could wait on a session being built.
        await rewarm()
    }

    /// `openThread`'s change: the keeper files the chat on screen and puts the
    /// chosen one in its place, then the composer, then the engine.
    /// `composerAtTheTap` is `composerRevision` as the reader chose the chat.
    /// Tells `report` what came of it, once, as soon as that is known: at each
    /// way out, and once the chat is on screen, before the engine.
    private func open(
        _ summary: AskThreadSummary, request: Int, composerAtTheTap: Int,
        reporting report: @MainActor (AskChatOpenOutcome) -> Void
    ) async {
        let entries: [AskThreadEntry<Row>]
        switch await keeper.open(summary, request: request, on: self) {
        case .stayed(let outcome): return report(outcome)
        case .tookTheScreen(let opened): entries = opened
        }
        // Emptied as New Chat empties it, but here, after the reads, rather
        // than at the tap: an open that gives way or gives up leaves the
        // draft. So only what the tap left goes. Anything written since is
        // newer than the chat chosen: a question asked meanwhile, which waits
        // for the open and which Stop gives back with its scope and photo, or
        // words typed or prefilled while the chat opened.
        if composerRevision == composerAtTheTap { emptyTheComposer() }
        forgetWhatTheChatLeft()
        report(.opened)

        // The engine after the screen, and a question asked of the chat now
        // showing waits for all of it (`start`): its turn stopped, its session
        // gone and the chosen chat's tail handed over first.
        await engine.stop()
        await engine.reset()
        _ = await handTheEngineTheTail(of: entries)
        await readKeptConversation()
    }

    /// Forget an earlier chat. Does nothing on a domain that keeps no chats.
    ///
    /// The chat the reader's last request opens, deleted while it opens, opens
    /// nothing: the open gives way, and the chat on screen stays as it was.
    public func deleteThread(_ summary: AskThreadSummary) async {
        guard offersHistory else { return }
        await keeper.delete(summary, for: self)
    }

    /// Delete every chat an earlier version of the app saved, on a domain
    /// that keeps none now: one moved from `AskPersistence.thread` to
    /// `.perLaunch`, whose chats would otherwise stay on the device with no
    /// screen to show or delete them. The chat on screen, which is on disk
    /// nowhere, and its feedback attachments stay.
    ///
    /// Says whether every one is gone. False when the disk refused some, as a
    /// locked device does; call it again then, or at every launch, since with
    /// nothing saved it only looks. False as well, with nothing deleted, on a
    /// domain that keeps its chats: Delete All Chats is the reader's there
    /// (`deleteAllThreads()`).
    @discardableResult
    public func deleteSavedChats() async -> Bool {
        guard !offersHistory else { return false }
        return await keeper.deleteSavedChats(for: self)
    }

    // MARK: - What the view reads

    /// The thread reduced to what the screen reads of it besides its rows.
    struct ThreadShape: Equatable {
        var ids: [UUID] = []
        var lastHasText = false
        var lastIsComplete = false
        var lastTier: AskTier?
        /// The turns that have ended, as the history list sums them up
        /// (`currentSummary`). Nil until one has.
        var ended: Ended?

        /// The first ended turn, its question and when it was asked, the last
        /// and when it was, and how many have ended.
        struct Ended: Equatable {
            var first: UUID
            var last: UUID
            var title: String
            var startedAt: Date
            var updatedAt: Date
            var count: Int
        }

        init() {}

        init(_ turns: [Turn]) {
            ids = turns.map(\.id)
            lastHasText = !(turns.last?.text.isEmpty ?? true)
            lastIsComplete = turns.last?.isComplete ?? false
            lastTier = turns.last?.tier
            for turn in turns where turn.isComplete {
                if ended == nil {
                    ended = Ended(
                        first: turn.id, last: turn.id, title: turn.question,
                        startedAt: turn.askedAt, updatedAt: turn.askedAt, count: 1
                    )
                } else {
                    ended?.last = turn.id
                    ended?.updatedAt = turn.askedAt
                    ended?.count += 1
                }
            }
        }
    }

    /// What the stage, the caption, New Chat, the follow, the chats in the
    /// toolbar and the pane, and the unreadable thread's notice read of the
    /// thread, kept beside `turns` rather than derived from it on every read.
    ///
    /// **Derived, it would tie the whole screen to every token.** Each of those
    /// would read `turns`, which changes with every streamed snapshot, so
    /// `AskScreen.body` (its toolbar, its composer bar, every modifier on it)
    /// would run once a snapshot to draw one row's new words. Counted with
    /// the screen in an `NSHostingView`, a turn of 40 snapshots on a thread of
    /// four ran it 44 times derived, and 5 times reading this. Swift 6.4's
    /// `@Observable` publishes an `Equatable` write only when the value
    /// differs (`AskScrollFollow` has the probe), so this is written on
    /// every change to `turns` and heard only when a turn arrives or goes,
    /// writes its first words, ends, or changes tier.
    private var shape = ThreadShape()

    /// Whether the thread has anything on it: what New Chat and a host's own
    /// command enable on. Read this rather than `turns.isEmpty`, which ties
    /// whoever reads it to every streamed snapshot.
    public var hasTurns: Bool { !shape.ids.isEmpty }

    /// The newest turn's identity, which tells whether a turn is the newest.
    /// Read this rather than `turns.last?.id`, for `hasTurns`'s reason.
    ///
    /// The same turn has the same id in its chat opened again, so what has to
    /// start over then, as the thread's follow and its scroll to the end do,
    /// reads `lastShownTurn`.
    public var lastTurnID: UUID? { shape.ids.last }

    /// How many times a chat has taken the screen, an empty one included: one
    /// more each time a chat is put up in place of what was there (`show(_:)`).
    /// A turn asked, and the saved thread's turns or its filing's joining the
    /// chat there, leave it as it is.
    private(set) var showing = 0

    /// The turn `id` as this showing of its chat has it.
    func shown(_ id: UUID) -> AskShownTurn { AskShownTurn(id: id, showing: showing) }

    /// Whether `turn` is still on screen as it was: its chat hasn't left since,
    /// opened again or not.
    func stillShows(_ turn: AskShownTurn) -> Bool {
        turn.showing == showing && self.turn(turn.id) != nil
    }

    /// The newest turn, as this showing of its chat has it: what the thread's
    /// follow starts on, so a chat opened again is gone to the end of as any
    /// chat opened is.
    var lastShownTurn: AskShownTurn? { lastTurnID.map(shown) }

    /// Whether the newest turn has ended with words in it, so its question's
    /// menu holds Copy answer: what the question's tip waits for
    /// (`AskTipGates.questionMenu`). Read this rather than `turns.last`, for
    /// `hasTurns`'s reason.
    var lastTurnEndedWithText: Bool { shape.lastIsComplete && shape.lastHasText }

    /// The thread's stage: the screen's one layout animation key a turn can
    /// reach (`AskStage`), and which first screen shows, if any. It changes
    /// with the thread's shape, with a turn starting or ending, and with
    /// which first screen applies, never with a snapshot's words alone.
    var stage: AskStage {
        AskStage.of(
            turnIDs: shape.ids, lastHasText: shape.lastHasText,
            lastIsComplete: shape.lastIsComplete, isThinking: isThinking,
            overview: overview, unavailability: unavailability,
            hasNothingToAskCopy: brand.nothingToAskCopy != nil,
            overviewIsRead: hasReadOverview, overviewIsOverdue: overviewIsOverdue, statusIsRead: statusIsRead
        )
    }

    /// Whether the composer is disabled: only on the can't-serve first screen
    /// (`AskStage.Phase.cannotServe`), and only when the domain can't answer
    /// without a model. A domain that can keeps it live, since its own data
    /// can still route a typed question. A thread with turns never disables
    /// it, a turn in flight included. The composer and its face in the slot
    /// both read this, and so does `prefill(_:scope:send:)`, which sends only
    /// where the composer would.
    var composerIsDisabled: Bool {
        if case .cannotServe = stage.phase {
            return !domain.answersWithoutModel
        }
        return false
    }

    /// The engine's mirror (`AskAnswering.status`), which the tier caption, the
    /// can't-serve first screen and the quota banner read. Read straight
    /// through rather than copied, so the screen can never disagree with the
    /// engine about who is serving.
    public var status: AskModelStatus { engine.status }

    /// Whether the engine keeps a conversation, so a follow-up chip has
    /// something to refer to (`AskAnswering.hasKeptConversation`), as the store
    /// last read it: as each turn's stream ended, after the engine's reset, a
    /// restore and a seed, and in `refresh()`. The follow-up chips read it.
    ///
    /// **The engine's, never the mirror's.** The seam, and its mirror, can be
    /// shared with another engine, such as an evaluation's, whose resets would
    /// otherwise hide this thread's chips.
    public private(set) var hasKeptConversation = false

    /// The newest read of the engine's `hasKeptConversation`. A read that
    /// lands after a newer one began changes nothing: the newer one read the
    /// engine later.
    @ObservationIgnored private var keptConversationReads = 0

    /// Read the engine's `hasKeptConversation` into the copy the chips read.
    private func readKeptConversation() async {
        keptConversationReads &+= 1
        let read = keptConversationReads
        let kept = await engine.hasKeptConversation
        guard read == keptConversationReads else { return }
        hasKeptConversation = kept
    }

    /// The reason nothing can serve, or nil while something can.
    var unavailability: AskUnavailability? { status.unavailability }

    /// Which tier the caption names: the one answering the turn in flight, and
    /// otherwise the one that would answer next.
    ///
    /// **Who is answering, or who would.** The last turn's tier is right only
    /// while that turn is in flight, and stale the moment it lands: a thread
    /// whose last answer came from Private Cloud Compute would go on saying so
    /// after the quota was spent, and tell the reader the wrong thing about
    /// the question they are about to ask, the only question the caption is
    /// for.
    ///
    /// The inner fallback is what stops it blinking. A turn is appended before
    /// the engine's `.tier` event arrives (that event waits on
    /// `tierStates()`), so for those frames the turn's own tier is nil, and
    /// reading it alone would empty the subtitle on every send. The mirror
    /// already knows who the turn is about to run on.
    ///
    /// **Only a turn still running is in flight.** While a question waits for
    /// the saved thread to be read or the chat to change, the store is
    /// thinking, but the newest turn on screen belongs to another chat, and
    /// its tier says nothing about the question waiting.
    var captionTier: AskTier? {
        guard isThinking, !shape.ids.isEmpty, !shape.lastIsComplete else { return status.nextTier }
        return shape.lastTier ?? status.nextTier
    }

    /// Each turn beside the one before it, from **one** read of the thread.
    ///
    /// The date line is decided by comparing a turn with its predecessor, and
    /// the obvious way to write that in a `ForEach` (enumerate, then reach
    /// back into `turns[index - 1]` inside the row builder) reads the array
    /// *live*. `ForEach` holds the sequence it was given, but the builder
    /// closure runs later and against whatever `turns` is by then: New Chat
    /// empties it while rows are still mounted, the next body evaluation
    /// indexes an emptied array, and the app traps with
    /// `Fatal error: Index out of range`.
    ///
    /// Written that way, it traps on every New Chat, and a test that drives
    /// the store never sees it: the store is fine, and the trap is in a view
    /// builder holding a stale index. Pairing here makes each row a value that
    /// can't go out of date.
    ///
    /// `shown` is what a row is known by: a chat opened again gets new rows,
    /// though its turns have the ids they had. A row kept from the chat's last
    /// showing would keep what it was handed then (`AskShownTurn`).
    var pairedTurns: [(turn: Turn, previous: Turn?, shown: AskShownTurn)] {
        let all = turns
        return all.enumerated().map { index, turn in
            (turn, index > 0 ? all[index - 1] : nil, shown(turn.id))
        }
    }

    /// The starters the reader hasn't asked or passed over.
    public var availableStarters: [AskStarter] {
        starters.filter { !declinedStarters.contains($0.id) }
    }

    /// The follow-ups the last answer offered, while there is a kept
    /// conversation to answer them against, less any the reader passed over.
    ///
    /// **An answered last turn isn't enough: the chips also wait on
    /// `hasKeptConversation`.** With no conversation kept and no tail for a
    /// recap, a chip's "which of those…" would reach a model with nothing to
    /// resolve "those" against.
    ///
    /// **Those of an answer the app gave by itself don't, in a chat that reads
    /// titles** (`AskChatActions.readsTitles`): "Which one?", with the title of a card
    /// for each. The app wrote them to stand alone, and no model has to have answered
    /// for one to be that card, nor is one asked.
    var followUps: [AskStarter] {
        guard let last = turns.last, last.isComplete, last.failure == nil else { return [] }
        guard hasKeptConversation || last.tier == nil && domain.chatActions?.readsTitles == true else { return [] }
        // Those of an answer with actions to choose from are its rows
        // (`takesAChoice`).
        guard last.answer?.choices == nil else { return [] }
        // A follow-up the reader said not to suggest stays gone for the thread,
        // the way a declined starter does.
        return (last.answer?.followUps ?? [])
            .filter { !declinedFollowUps.contains($0) }
            .map { AskStarter(text: $0) }
    }

    /// Whether the last answer offers "Another pick": its stream has ended, it
    /// chose something to show, it wasn't cut short, and the domain says it
    /// can be rerolled (`AskDomain.isRerollable`). Never a count, a total or a
    /// yes or no, whatever a domain says: the number or the word is the
    /// answer, and there is no other pick to ask for.
    ///
    /// Not gated on a kept conversation, unlike the follow-ups: the reroll asks
    /// the whole question again, and a session built fresh (the thread's next,
    /// or one handed down to the other tier) carries the recap and the steer.
    /// An answer the domain gave without a model offers it too, and the
    /// domain's own answer decides what comes back.
    var offersAnotherPick: Bool {
        guard !isThinking, let last = turns.last, last.failure == nil, last.canAskAgain,
              let answer = last.answer, !answer.isTruncated, !answer.tiles.isEmpty else { return false }
        if let kind = answer.questionKind, AskQuestionKind.numberOrYesNo.contains(kind) { return false }
        return domain.isRerollable(answer, question: last.question)
    }

    /// Whether answers carry the feedback thumbs: while
    /// `AskDiagnostics.isEnabled`, the switch that also shows the settings
    /// card's diagnostics row. That is a Debug build, a TestFlight build, the
    /// Mac's included, once StoreKit has said so (`AskDiagnostics.isTestFlight`),
    /// or a host that turns it on (`AskDiagnostics.enabledByApp`). A verdict
    /// keeps the session's feedback attachment only while it holds (`rate`).
    var offersFeedback: Bool { diagnosticsAreEnabled() }
    @ObservationIgnored private let diagnosticsAreEnabled: () -> Bool

    /// Whether the newest turn's prose is still drawing in at `now`. The turns
    /// above it aren't checked.
    func isRevealing(at now: TimeInterval) -> Bool {
        turns.last?.isRevealing(at: now) ?? false
    }

    // MARK: - The keeper's screen

    var endedTurns: [AskThreadEntry<Row>] { turns.filter(\.isComplete).map(\.entry) }

    func show(_ entries: [AskThreadEntry<Row>]) {
        showing += 1
        turns = entries.map(readBack)
    }

    func putAbove(_ entries: [AskThreadEntry<Row>]) {
        turns = entries.map(readBack) + turns
        restoreCoaching()
    }

    /// The screen's own turns keep what a turn read back lacks: their photos'
    /// pixels and their scopes. Found by id, which a join leaves each of them,
    /// as `entries` may leave one out, a failure Try Again replaced.
    func join(_ entries: [AskThreadEntry<Row>]) {
        var kept = turns.filter(\.isComplete)
        turns = entries.map { entry in
            guard let index = kept.firstIndex(where: { $0.id == entry.id }) else { return readBack(entry) }
            var next = kept.remove(at: index)
            next.proposalState = entry.proposalState
            next.isPerformingProposal = isCarryingOut(next)
            next.feedback = entry.feedback
            return next
        }
        restoreCoaching()
    }

    /// A question waiting to be asked waits on, to be asked on the chat that
    /// opens, whenever it was asked: no turn of the chat on screen yet, it
    /// would go with nothing left of it. A turn in flight is settled, and goes
    /// with the chat it is on.
    func settleForAnEarlierChat() -> Bool {
        !questionWaits && settleTurnInFlight(byReader: true)
    }

    // MARK: - Plumbing

    private func turn(_ id: UUID) -> Turn? {
        turns.first { $0.id == id }
    }

    private func update(_ id: UUID, _ change: (inout Turn) -> Void) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        change(&turns[index])
    }

    /// A turn reached a terminal state: which, and when, in one mutation
    /// (`lastTerminalTurnEndedAt` says why).
    private func noteTerminal(_ id: UUID, at time: TimeInterval) {
        lastTerminalTurn = id
        lastTerminalTurnEndedAt = time
    }
}

/// A turn as one showing of its chat has it (`AskConversationStore.showing`):
/// what the screen keeps of a turn for as long as its chat is up.
///
/// **A turn's id outlives that.** It is saved with the turn, so a chat left and
/// opened again has the turns it had, and what was kept by the id alone would
/// still hold: the thread would be taken for one coming back into view and not
/// be gone to the end of, and a line about an ending would be spoken over the
/// chat read back.
nonisolated struct AskShownTurn: Hashable, Sendable {
    let id: UUID
    let showing: Int
}

/// A change the system's Undo or Redo reached (`AskConversationStore.systemUndo`).
nonisolated struct AskSystemUndo: Equatable {
    let turn: AskShownTurn
    /// The undo manager it was chosen in: its window's.
    let manager: ObjectIdentifier
    /// New each time, so the same card twice in a row is shown twice.
    let id = UUID()
}

/// What came of the reader's choice of an earlier chat
/// (`AskConversationStore.openThread(_:reporting:)`), for the list it was
/// chosen from: the sheet closes on a chat that opened, and says why nothing
/// opened on one that didn't (house rule 8), rather than close on the tap and
/// leave the reader on the chat they meant to leave.
nonisolated enum AskChatOpenOutcome: Equatable, Sendable {
    /// The chat is on screen: opened, or joined with the chat on screen,
    /// whose own filing it was.
    case opened
    /// A request made after it took its place: New Chat, Delete All Chats or
    /// another chat, from the same list, the menu, another window or the
    /// host, or the chat itself deleted from the list as it opened. The list
    /// says nothing of this one: a later request from it says what came of
    /// that, and a deleted chat's row is gone.
    case gaveWay
    /// Nothing opened, and nothing took its place: the chat won't read or
    /// has gone from disk, the chat on screen couldn't be filed first, or the
    /// thread's place holds what is nowhere else.
    case refused
}

#endif
