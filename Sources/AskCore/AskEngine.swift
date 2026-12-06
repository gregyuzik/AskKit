#if canImport(FoundationModels) && !os(tvOS)

public import Foundation
import FoundationModels
import Synchronization

/// How the engine runs one turn: on the thread, on the thread for another
/// pick, or apart from it.
///
/// Where the question came from is the screen's to know (AskUI's
/// `AskOrigin`). The store runs Another pick as `.reroll` and every other
/// question on the thread as `.conversation`.
nonisolated public enum AskTurnMode: Sendable, Equatable {
    /// On the thread's kept conversation, the default.
    case conversation
    /// On the thread too: "Another pick", the last question again, asking for
    /// something other than what the last answer chose. The prompt names what
    /// not to choose again, and the turn runs at a higher temperature, so the
    /// model has room to choose differently.
    case reroll
    /// A one-shot turn, such as a Siri intent's (`AskEngine.answerOnce(_:)`),
    /// that neither reads nor replaces the kept conversation.
    case standalone

    /// Whether the turn joins the thread: every mode but `.standalone`. A
    /// turn that joins it continues the kept conversation, keeps what it
    /// says for the next, and waits for the turn in flight.
    public var joinsThread: Bool { self != .standalone }
}

/// Drives one question through a tier's model with the domain's tools
/// registered, streaming the turn's events.
///
/// One turn at a time, serialized by cancel-and-await: a second question is
/// always the newer intent, and `LanguageModelSession` throws
/// `concurrentRequests` if two generations reach one session. A `.standalone`
/// turn shares nothing and is exempt.
///
/// **The engine never names `LanguageModelSession`.** Everything goes through
/// `AskModelSeam` and `AskSession`, which is what lets the whole turn loop be
/// tested against scripted snapshots with no model in the process.
public actor AskEngine<Domain: AskDomain> {
    /// The domain's row type: what its tools record, and what an answer's
    /// tiles resolve to.
    public typealias Row = Domain.Row
    /// What a turn's stream emits.
    public typealias Event = AskTurnEvent<Row>

    /// What the engine answers for: given once, here, and read by whatever
    /// else needs the same value, such as the store
    /// (`AskConversationStore.init(engine:)`), so a second copy that could
    /// differ from it is never written.
    public nonisolated let domain: Domain
    /// The domain's grounding policy, read once as the engine is built: it is
    /// the domain's for its life, never a turn's (`AskDomain.grounding`).
    private let grounding: AskGroundingPolicy
    /// The reply the domain's turns ask the model for, read once as the
    /// engine is built, for `grounding`'s reason: a session answers in the
    /// shape its first turn asked for (`AskDomain.replyShape`).
    private let replyShape: AskReplyShape
    private let seam: any AskModelSeam
    /// Logs a mistake in the domain, a bug in the host's code: a fault under
    /// the brand's subsystem and a `routing` line to a sink of the host's
    /// (`init(domain:seam:log:)`).
    private let domainMistake: @Sendable (String) -> Void
    /// Whether the domain's tools for an on-device session were found past
    /// Apple's five and logged (`makeSession`), so it is said once an engine,
    /// as `init`'s checks are.
    private var saidTooManyTools = false
    private let log: any AskLogSink
    /// What a warm session's age (`warmMaxAge`) and a turn's deadline are
    /// read against, and what the deadline waits on: the continuous clock, or
    /// a test's.
    private let clock: AskClock

    private var conversation: AskConversation<Row>?
    /// What the thread has said, while no kept conversation carries it: a
    /// thread read back from disk, or one whose session was dropped (a turn
    /// stopped, failed on a fresh session, or handed down to another tier).
    ///
    /// A thread with no session starts a new one, built by the warm ahead of
    /// its next question (`warmThread`) or by that question, and this is what
    /// that session is seeded with (`AskSession.seed(_:)`), or its recap made
    /// from where it can't be: "is it still on loan?" the next
    /// morning, or "which of those is on vinyl?" after a Stop, has to know
    /// what *it* and *those* were. Consumed by the next conversation built,
    /// which carries it in its own record from then on. New Chat drops it.
    private var restoredRecord: [AskRecordedExchange] = []
    /// The collector of the session `restoredRecord` was said on, whose
    /// thread rows a seeded session carries on from (`AskCollector.carry`).
    /// Nil for a thread read back from disk, whose rows went with its process.
    private var restoredCollector: AskCollector<Row>?
    /// Which chat the thread's state belongs to. `reset()` moves it on, and a
    /// turn begun in an earlier chat writes nothing back: not its session and
    /// not its recap, which the next chat's first question would otherwise
    /// carry on from.
    private var chat = 0
    /// A session built ahead of the question that takes it (`warmThread`).
    private var warm: AskWarm<Row>?
    /// The warm being made, if any: its task, which a question, New Chat
    /// and `settledWarm()` reach, its number, so one replaced or stopped
    /// never writes over what came after it, and what asked for it, so a
    /// standalone turn that stops it can begin it again. Cleared by the warm
    /// as it ends.
    private var warming: (id: Int, trigger: AskWarmTrigger, task: Task<Void, Never>)?
    /// The standalone turns running (`AskTurnMode.standalone`). No warm is
    /// made while one is: a warm's follow-ups request would queue at the
    /// device's generation gate ahead of the standalone answer, and its
    /// session's prewarm would load the model beside that answer's
    /// generation (`run`).
    private var standalonesInFlight = 0
    /// The warm a standalone turn stopped, or one asked for while a
    /// standalone turn ran: its trigger, and the chat and newest question it
    /// was for. Begun again once the last standalone turn ends, unless the
    /// thread has moved on since.
    private var warmAfterStandalones: (trigger: AskWarmTrigger, chat: Int, asked: Int)?
    /// The number the next warm takes.
    private var warmCount = 0
    /// Whether the sessions the seam builds on a tier take a seed
    /// (`AskSession.canSeed()`), as the first built there said before it
    /// answered (`makeSession`); unknown until one is built. The warm builds
    /// no session on a tier whose sessions don't, for a thread that has said
    /// something (`warmThread`).
    private var seedsSessions: [AskTier: Bool] = [:]
    /// Whether a turn's end and `resume(from:)` warm the thread
    /// (`warmThread`): always, but for an evaluation, whose scenarios ask
    /// back to back, and the tests that count what a turn builds.
    private let warmsBetweenTurns: Bool
    /// The model the thread's newest turn generated on (`AskSessionBox.tier`),
    /// or nil when it reached none: a turn's end warms only after one on the
    /// device.
    private var threadTurnTier: AskTier?
    private var inFlight: (id: Int, task: Task<Void, any Error>)?
    /// The newest question to wait for, or hold, the thread's one turn: each
    /// question but a standalone one takes the next number before it waits
    /// out the turn in flight, and `reset()` takes one too. A waiter that
    /// wakes to a newer number has been overtaken, by a newer question or by
    /// the end of its chat, and stands down rather than cancel the turn the
    /// newer question installed.
    private var newestQuestion = 0
    /// Whether a screen wants a warm: `prewarm()` says so and
    /// `forgetWarmIfEmpty()` takes it back. A warm for a thread that has
    /// said nothing, landing once nobody wants it, is dropped.
    private var warmIsWanted = false
    private var turnCount = 0
    /// The last generation's stats, as the log sink heard them. `AskEval` reads
    /// its tool count here: counting the activity a domain's tools report
    /// would miss every tool that reports something other than `.searching`.
    /// Cleared when a question begins, so one that never reached a model reads
    /// nil rather than the question before it.
    private(set) var lastTurnStats: AskTurnStats?

    /// A warm session is worth taking for this long. Past it the KV cache has
    /// likely been evicted anyway and a fresh build is honest.
    static var warmMaxAge: Duration { .seconds(300) }

    /// An engine for one thread, answering for `domain` on the tiers `seam`
    /// serves.
    ///
    /// One engine per thread. An evaluation takes an engine of its own
    /// (`AskEval`), because each of its scenarios resets the engine, which on
    /// the thread's engine is New Chat.
    ///
    /// With no `log`, the engine logs through `AskOSLogSink` under the
    /// domain's `AskBrand.logSubsystem`. It logs five domain mistakes once,
    /// here: question kinds outside `AskQuestionKind.all`, "Another pick"
    /// kinds no answer can have, by its kinds or by its reply shape, a domain
    /// with no search arguments under the grounded retry, and nothing-to-ask
    /// copy (`AskBrand.nothingToAskCopy`) from a domain that doesn't
    /// retrieve. It logs a sixth once, the first time it builds an on-device
    /// session, since only then does it hold the tools: more than five of
    /// them (`AskDomain.makeTools(_:)`). Each is a fault under that
    /// subsystem, whatever `log` is, and a `routing` line to a `log` passed
    /// here as well.
    public init(domain: Domain, seam: any AskModelSeam, log: (any AskLogSink)? = nil) {
        self.init(domain: domain, seam: seam, log: log, clock: .continuous)
    }

    /// The engine on `clock`, so a test can move a warm past `warmMaxAge`
    /// rather than wait five minutes, and pass a turn's deadline at the point
    /// it means to rather than race scripted work against the wall clock.
    /// `warmsBetweenTurns` false warms only as the draft begins (`prewarm()`):
    /// an evaluation's, and a test's that counts what a turn builds.
    init(
        domain: Domain,
        seam: any AskModelSeam,
        log: (any AskLogSink)?,
        clock: AskClock,
        warmsBetweenTurns: Bool = true
    ) {
        self.domain = domain
        self.grounding = domain.grounding
        self.replyShape = domain.replyShape
        self.seam = seam
        let osLog = AskOSLogSink(subsystem: domain.brand.logSubsystem)
        self.log = log ?? osLog
        self.clock = clock
        self.warmsBetweenTurns = warmsBetweenTurns
        // A mistake in the domain is a bug in the host's code, logged once:
        // a fault under the brand's subsystem, which the log store keeps and
        // Console and Xcode set apart, and a routing line to a sink of the
        // host's, which bridges the engine's lines into its own log. With no
        // sink of the host's, the fault is the one line.
        let mistake: @Sendable (String) -> Void = { line in
            osLog.domainMistake(line)
            log?.routing(line)
        }
        self.domainMistake = mistake
        // Once, at construction. A kind the shared vocabulary doesn't contain
        // is a typo, and its cost is silent: `normalizedKind` maps the model's
        // correct answer to `other`, so the kind no longer decides whether a
        // count shows tiles (house rule 7), and nothing else says so.
        let strangers = AskQuestionKind.unrecognized(in: domain.questionKinds)
        if !strangers.isEmpty {
            mistake("questionKinds not in the schema vocabulary: \(strangers.map(\.rawValue).joined(separator: ", "))")
        }
        // The same silence for "Another pick". An answer's kind is one of
        // `questionKinds`, a superlative read as a pick where only `pick` is
        // listed, or `other` for any the model gave outside them: a rerollable
        // kind that isn't among them, or a typo of one, is never offered it.
        let unreachable = domain.rerollableKinds.subtracting(domain.questionKinds + [AskQuestionKind.other])
        if !unreachable.isEmpty {
            mistake(
                "rerollableKinds not in questionKinds, never offered Another pick: \(unreachable.map(\.rawValue).sorted().joined(separator: ", "))"
            )
        }
        // And all of them under the prose shape, whose answers the model
        // writes with no kind of its own and no tiles, and "Another pick" is
        // offered only for tiles.
        if replyShape == .prose, !domain.rerollableKinds.isEmpty {
            mistake(
                "rerollableKinds under replyShape .prose — no answer the model writes has a question kind or tiles, so none offers Another pick"
            )
        }
        // And a domain with no search under the grounded retry, which a
        // domain that retrieves has: it plans `SearchArguments` and runs
        // `search`. With `AskNoSearchArguments` there is nothing to plan, so no
        // planner is asked, and the default search throws, so an answer on a
        // fresh session that calls no tool fails all the same, as under
        // `.toolCall`. Under the other policies there is no retry to reach it.
        if grounding == .retrieval, Domain.SearchArguments.self == AskNoSearchArguments.self {
            mistake("SearchArguments is AskNoSearchArguments under the grounded retry — a first answer that calls no tool has no search to plan, and the default search(_:context:) fails it as ungrounded")
        }
        // And a domain that doesn't retrieve with words for the nothing-to-ask
        // screen, whose presence is what asks for it: copy often left behind
        // from `.retrieval`. With the default overview, `.empty`, every reader
        // would get that screen. A domain that retrieves and gives none gets
        // the ready screen for an empty overview, which is a choice it states
        // by leaving the copy out, not a mistake.
        if grounding != .retrieval, domain.brand.nothingToAskCopy != nil {
            mistake("brand.nothingToAskCopy is set and grounding is \(grounding.rawValue) — an empty overview shows the nothing-to-ask first screen to a domain that doesn't retrieve")
        }
    }

    // MARK: - Status

    /// The seam's mirror, straight through. The screen reads which tier is next,
    /// why nothing can serve and where the quota stands from here rather than
    /// keeping a copy — a copy can disagree with the seam about who is serving.
    public nonisolated var status: AskModelStatus { seam.status }

    /// Open Apple's limit-increase route, when the seam has one to offer.
    public func showLimitIncrease() async {
        await seam.showLimitIncrease()
    }

    /// Re-probe and republish the mirror the UI reads.
    public func refreshStatus() async {
        await seam.refreshStatus()
    }

    /// Whether a conversation is kept, so a follow-up chip has something to
    /// refer to. A restored tail counts: the next question starts a session
    /// with its recap.
    ///
    /// **This engine's own, never the mirror's.** The seam, and its mirror,
    /// can be shared, and an evaluation's engine resets before every
    /// scenario: whatever another engine on the seam does leaves this one's
    /// answer alone.
    public var hasKeptConversation: Bool {
        conversation != nil || !restoredRecord.isEmpty
    }

    // MARK: - Prewarm

    /// Warm the thread for the next question, as its draft begins. Safe to
    /// call again: a warm being made, or one waiting that the next question
    /// would take, is left alone.
    ///
    /// **Not free, so AskUI calls it only once a question has begun**: as the
    /// draft goes from empty to not (`AskConversationStore.draft`), and as the
    /// screen appears or the app comes back with a question already
    /// half-typed. An appearance alone warms nothing. Apple: "you might call
    /// `prewarm(promptPrefix:)` when a person begins typing into a text
    /// field", and "You should only use prewarm when you have a window of at
    /// least 1 second before the call to a respond method"
    /// (`LanguageModelSession.prewarm(promptPrefix:)`). A warm on Private
    /// Cloud Compute builds a session there, which spends a request of the
    /// reader's daily quota, so this is the one place a warm is built there.
    ///
    /// **What it warms** (house rule 6):
    /// - **A kept conversation that can go on**, on the device's model: its
    ///   own session, with the opening its next follow-up's prompt has
    ///   (`AskContinuation.followUpPromptOpening`). Nothing is built beside
    ///   it. On Private Cloud Compute, nothing.
    /// - **A thread with a record and no session it can go on** (a turn
    ///   that needs a fresh session, a rollover, a thread read back): a new
    ///   session, seeded with the record as the next question would seed it
    ///   (`AskSession.seed(_:)`), warmed with that question's opening, which
    ///   the question takes without seeding again.
    /// - **A thread that has said nothing**: a new session, warmed with the
    ///   domain's `promptPrefix`, as the first prompt opens.
    ///
    /// The engine warms on its own as well, on the device alone, when a turn
    /// ends and when a thread is read back (`resume(from:)`); this call
    /// returns at once while one of those is being made.
    ///
    /// **Held to the domain's `turnDeadline`**, counted from the call, though
    /// no reader waits on it: a read of the tiers, a build, a seed or the
    /// session's own `prewarm(promptPrefix:)` that never returned would leave
    /// a warm forever being made, and every later call would find it so and
    /// do nothing. A warm given up on isn't kept. **A question never waits on
    /// one**: it stops a warm still being built or seeded, which then keeps
    /// nothing, and takes one whose session is built, and seeded where it
    /// has a record, though its session's own prewarm hasn't returned. A
    /// standalone turn stops one too, and it is begun again when that turn
    /// ends.
    public func prewarm() async {
        // Wanted from here, even when what serves it is a warm already being
        // made: a screen back before that warm lands still wants it.
        warmIsWanted = true
        // Before the first suspension: a second call arriving while this one
        // builds would otherwise build a second session, and on Private Cloud
        // Compute a second request.
        if let warming, !warming.task.isCancelled { return }
        let task = startWarm(.draft)
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Whether a warm session is waiting. Test-facing, like
    /// `AskGenerationGate.queueDepth`: a warm kept where it should not be is
    /// otherwise invisible.
    var hasWarm: Bool { warm != nil }

    /// Whether the warm session waiting was seeded with the thread's record.
    /// Test-facing, as `hasWarm` is.
    var hasSeededWarm: Bool {
        if case .seeded = warm?.seeding { true } else { false }
    }

    /// Returns once no warm is being made: the one a turn's end, a
    /// `resume(from:)` or a `prewarm()` started, run out, a stopped one
    /// included. Test-facing: a warm between turns is otherwise a task no
    /// caller awaits.
    func settledWarm() async {
        while let current = warming {
            await current.task.value
            if warming?.id == current.id { warming = nil }
        }
    }

    /// Whether a turn's end marks the kept conversation for a new session
    /// (`AskConversation.needsFreshSession`), whatever the turn left it as.
    /// Off, but for the docs probe and a test: the probe's rebuilt
    /// conversations take their new session from the warm a turn's end
    /// builds, which only a conversation marked as that turn ends gets
    /// (`rebuildingAtTurnEnd(_:)`, read in `run`).
    private(set) var rebuildsAtTurnEnd = false

    /// The probe's and a test's choice of `rebuildsAtTurnEnd`.
    func rebuildingAtTurnEnd(_ rebuilds: Bool) {
        rebuildsAtTurnEnd = rebuilds
    }

    /// Drop a warm session nobody took, when the screen goes away, and one
    /// still being made for a thread that has said nothing as it lands,
    /// unless `prewarm()` wants it again first. A warm is left alone while a
    /// conversation is kept, a thread read back included: it was built for
    /// the record the next question carries on from.
    public func forgetWarmIfEmpty() {
        warmIsWanted = false
        guard !hasKeptConversation else { return }
        // One whose session is still warming is let go as that ends
        // (`warmThread`), unless a screen wants it again first.
        if let warm, warm.id == warming?.id { return }
        warm = nil
    }

    /// The warm a new session on `tier` takes in `attempt`, in `chat`, which
    /// carries on from `record`, or nil; the warm is let go either way.
    /// `seeds` false (a seed that overflowed, opened with a recap instead)
    /// takes no seeded warm.
    private func takeWarm(
        for tier: AskTier, chat: Int, record: [AskRecordedExchange], seeds: Bool
    ) -> AskWarm<Row>? {
        guard let warm else { return nil }
        self.warm = nil
        guard isUsable(warm, on: tier, chat: chat, stamp: AskRecordStamp(record)) else { return nil }
        if case .seeded = warm.seeding, !seeds { return nil }
        return warm
    }

    /// Whether `warm` serves a new session on `tier` in `chat` for the
    /// record `stamp` reads: on that tier and younger than `warmMaxAge`, and,
    /// once it was offered a record, offered this one in this chat.
    private func isUsable(_ warm: AskWarm<Row>, on tier: AskTier, chat: Int, stamp: AskRecordStamp) -> Bool {
        guard warm.tier == tier, clock.now() - warm.startedAt < Self.warmMaxAge else { return false }
        if case .none = warm.seeding { return true }
        return warm.chat == chat && warm.stamp == stamp
    }

    /// What the thread has said, as the next new session carries it on: the
    /// kept conversation's record, or the one a dropped session or a thread
    /// read back left.
    private var threadRecord: [AskRecordedExchange] {
        conversation?.recapRecord ?? restoredRecord
    }

    /// Start a warm (`warmThread`) in a task of the engine's own, which a
    /// question stops without waiting for it, replacing any being made.
    /// While a standalone turn runs, the warm is put off until the last
    /// one ends (`standalonesInFlight`), and the task handed back does
    /// nothing.
    @discardableResult
    private func startWarm(_ trigger: AskWarmTrigger) -> Task<Void, Never> {
        warming?.task.cancel()
        guard standalonesInFlight == 0 else {
            warmAfterStandalones = (trigger, chat, newestQuestion)
            return Task {}
        }
        warmCount &+= 1
        let id = warmCount
        let chat = self.chat
        let asked = newestQuestion
        let task = Task { await self.warmThread(trigger, id: id, chat: chat, asked: asked) }
        warming = (id, trigger, task)
        return task
    }

    /// A standalone turn begins: the warm being made is stopped, as a
    /// thread's question stops it, and kept to begin again as the last
    /// standalone turn ends (`standaloneEnded()`).
    private func standaloneBegan() {
        standalonesInFlight += 1
        if let current = warming, !current.task.isCancelled {
            warmAfterStandalones = (current.trigger, chat, newestQuestion)
        }
        warming?.task.cancel()
    }

    /// A standalone turn ends, however it ended. The last one to end begins
    /// again the warm a standalone turn stopped or put off, for the chat and
    /// the question it was for: a question asked since, or one in flight,
    /// warms the thread as it ends, and a chat ended wants none.
    private func standaloneEnded() {
        standalonesInFlight -= 1
        guard standalonesInFlight == 0, let put = warmAfterStandalones else { return }
        warmAfterStandalones = nil
        guard put.chat == chat, put.asked == newestQuestion, inFlight == nil else { return }
        if let warming, !warming.task.isCancelled { return }
        startWarm(put.trigger)
    }

    /// Whether the warm numbered `id` may go on: still the warm being made,
    /// not stopped, in the chat it began in, with no question asked since
    /// and none in flight, and, given a `stamp`, for the record the thread
    /// still has. Asked after every suspension, the last time as the warm is
    /// handed over, before its session's own prewarm, so no warm is begun in
    /// the same tick as a question's request.
    private func warmMayGoOn(_ id: Int, chat: Int, asked: Int, stamp: AskRecordStamp? = nil) -> Bool {
        guard warming?.id == id, !Task.isCancelled, isCurrent(chat), newestQuestion == asked, inFlight == nil,
              standalonesInFlight == 0
        else { return false }
        return stamp.map { AskRecordStamp(threadRecord) == $0 } ?? true
    }

    /// The warm: the next question's session made ready ahead of it, in the
    /// order house rule 6 sets.
    ///
    /// 1. **The tiers**, read once, and the first that serves. A turn's end
    ///    and a thread read back warm on the device alone: a build on Private
    ///    Cloud Compute spends a request of the reader's quota, and only the
    ///    draft (`prewarm()`) builds there.
    /// 2. **A kept conversation that can go on** there (`canGoOn`, the
    ///    predicate `attempt` continues by), on the device's model: its own
    ///    session is warmed with the opening its next follow-up's prompt has,
    ///    and nothing is built beside it. Apple: "If you know a prefix for
    ///    the future prompt, passing it to `prewarm(promptPrefix:)` allows
    ///    the system to process the prompt eagerly and reduce latency for
    ///    the future request" (`LanguageModelSession.prewarm(promptPrefix:)`).
    /// 3. **Otherwise, with a record**: a new session is built, the newest
    ///    exchange given chips where it has none (on the device), seeded,
    ///    given the thread's rows, and warmed with the opening of the prompt
    ///    the next question will send on it, the recap of what the seed left
    ///    out included. "The session starts without a KV cache, so the model
    ///    reprocesses the full transcript on the first call to
    ///    `respond(to:options:)` or `prewarm(promptPrefix:)`", and its
    ///    sample prewarms the restored session to "Begin rebuilding the cache
    ///    before the person's next prompt arrives --- at least one to two
    ///    seconds in the future" ("Optimizing key-value caching in language
    ///    model sessions", *Restore sessions from saved transcripts*). A
    ///    turn's end is that: the reader reads the answer, or types, for
    ///    seconds before the next question. Built at the question instead,
    ///    the seed's prefill sat between the question and its first token:
    ///    4.75 s against going on's 2.90 s in plan.md's trial.
    /// 4. **Otherwise**, the draft alone builds a session for a thread that
    ///    has said nothing, warmed with the domain's `promptPrefix`; a turn's
    ///    end and a thread read back never build an unseeded one, nor any on
    ///    a tier whose sessions can't be seeded (`seedsSessions`).
    ///
    /// **The warm is handed over before its session's own prewarm**, which
    /// a question that comes while it runs doesn't stop: it takes the
    /// session, rather than seed a second beside it.
    ///
    /// Asked after every suspension whether it may go on (`warmMayGoOn`),
    /// and dropped where it may not: a question asked, or in flight, a chat
    /// ended, a record changed, or a newer warm begun. A question stops it
    /// (`run`), so its follow-ups request, which waits at the generation
    /// gate as every generation on the device does, never holds the
    /// question's generation there: a stopped request leaves the queue, and
    /// one already generating ends as the framework stops a generation whose
    /// task is cancelled.
    private func warmThread(_ trigger: AskWarmTrigger, id: Int, chat: Int, asked: Int) async {
        defer { if warming?.id == id { warming = nil } }
        guard warmMayGoOn(id, chat: chat, asked: asked) else { return }
        let started = clock.now()
        let deadline = started + domain.turnDeadline
        let seam = self.seam
        guard let states = try? await AskDeadline.run(until: deadline, on: clock, { await seam.tierStates() }) else {
            // Out of time, or a caller that let go, which needs no line.
            if !Task.isCancelled { log.routing("prewarm ran out of time reading which tier can serve") }
            return
        }
        guard let tier = askServableTiers(from: states).first, trigger == .draft || tier == .onDevice else { return }
        let stamp = AskRecordStamp(threadRecord)
        guard warmMayGoOn(id, chat: chat, asked: asked, stamp: stamp) else { return }

        if let kept = conversation, await canGoOn(kept, on: tier, deadline: deadline) {
            // On the model that generates, which the box names: a warm of a
            // kept session on Private Cloud Compute has no documented cost to
            // its quota, and isn't risked.
            guard kept.box.tier == .onDevice, warmMayGoOn(id, chat: chat, asked: asked, stamp: stamp) else { return }
            let session = kept.box.session
            let prefix = AskContinuation.followUpPromptOpening(recap: nil, lead: "", referentTitles: kept.lastReferent)
            // Warmed with it already since its last turn, as that turn
            // ended, before the draft began: not asked again.
            guard kept.warmedOpening != prefix else { return }
            if await read(until: deadline, { await session.prewarm(promptPrefix: prefix) }) == nil {
                if !Task.isCancelled { log.routing("prewarm ran out of time warming the kept \(tier.rawValue) session") }
            } else if conversation?.turns == kept.turns, isCurrent(chat) {
                conversation?.warmedOpening = prefix
            }
            return
        }

        let record = threadRecord
        guard !record.isEmpty || trigger == .draft, warmMayGoOn(id, chat: chat, asked: asked, stamp: stamp) else { return }
        if let warm, isUsable(warm, on: tier, chat: chat, stamp: stamp) { return }
        // **Nothing built that can't be seeded.** A turn's end and a thread
        // read back warm only a seeded session, and one on a tier whose
        // sessions take no seed (`AskSession.canSeed()`, a host's own) would
        // be built, asked for chips no seed can carry, and dropped.
        if !record.isEmpty, trigger != .draft, seedsSessions[tier] == false { return }
        let collector = AskCollector<Row>()
        let relay = AskActivityRelay()
        let made: (box: AskSessionBox, traits: AskSessionTraits)?
        do {
            made = try await makeSession(
                tier: tier, collector: collector, relay: relay, isConversation: true, deadline: deadline
            )
        } catch {
            // A prewarm that can't build a session is not the reader's
            // problem: the first real turn builds its own and reports
            // properly. It is still worth a line: a prewarm failing every
            // time means every turn pays the cold cost, silently.
            if !Task.isCancelled {
                log.routing("prewarm could not make a \(tier.rawValue) session: \(AskTriage.tag(for: error))")
            }
            return
        }
        guard let (box, traits) = made, warmMayGoOn(id, chat: chat, asked: asked, stamp: stamp) else { return }

        var seeding = AskWarm<Row>.Seeding.none
        var prefix = domain.promptPrefix
        if !record.isEmpty, seedsSessions[tier] != true {
            // A session that takes no seed, as the build just said, or that
            // couldn't say inside the deadline: no chips are asked for it.
            // The draft's warm is a fresh session the question opens with a
            // recap; a turn's end and a thread read back keep nothing.
            guard trigger == .draft else { return }
            seeding = .refused
        } else if let newest = record.last {
            // **Chips for the seed alone, before it.** A reply the reader was
            // shown with none, stopped, cut by the deadline, or read back
            // from a thread saved before chips were, is written into the seed
            // under a schema that asks for two, and "The model follows
            // patterns established in earlier turns" ("Optimizing key-value
            // caching in language model sessions", *Consider model accuracy
            // from transcript modification*). So the follow-ups request
            // gives it two, on the device, written into the record's reply,
            // never its tail, and never sent to the reader. First, because a
            // seed can't be amended; after the build, because the request
            // is a session's plan, on a planner of its own, which leaves the
            // new session's transcript empty, and a thread read back has no
            // other session to ask.
            if box.tier == .onDevice, (newest.exchange.reply.followUps ?? []).isEmpty {
                guard let chips = try? await followUps(
                    question: newest.tail.question, answer: newest.exchange.reply.answer ?? newest.tail.answer,
                    session: box.session, deadline: deadline
                ) else { return }
                log.routing("onDevice asked for the follow-ups a seed's newest exchange lacked: \(chips.count)")
                guard warmMayGoOn(id, chat: chat, asked: asked, stamp: stamp) else { return }
                if !chips.isEmpty { writeSeedChips(chips) }
            }
            let record = threadRecord
            let seeded = await seed(box.session, on: box.tier, traits: traits, with: record, deadline: deadline)
            guard warmMayGoOn(id, chat: chat, asked: asked, stamp: stamp) else { return }
            if let seeded {
                if let rows = conversation?.collector ?? restoredCollector {
                    await collector.carry(threadRows: await rows.rows)
                }
                seeding = .seeded(exchanges: seeded.exchanges, recapped: seeded.recapped, tokens: seeded.tokens)
                // The opening `attempt` sends a seeded session's first
                // prompt with, built by the same code from the same record:
                // the recap of what the seed left out, then the referent's
                // line (`AskContinuation.followUpPromptOpening`).
                prefix = AskContinuation.followUpPromptOpening(
                    recap: AskContinuation.recap(from: seeded.recapped, tier: tier), lead: "",
                    referentTitles: record.last?.tail.rowTitles ?? []
                )
            } else {
                // A session that won't take the record, a host's own or one
                // whose window the newest exchange doesn't fit, is the draft's
                // warm as a fresh session, which the question opens with a
                // recap, as it would one it built; it is never seeded twice.
                // A turn's end and a thread read back build no such warm.
                guard trigger == .draft else { return }
                seeding = .refused
            }
            guard warmMayGoOn(id, chat: chat, asked: asked, stamp: stamp) else { return }
        }

        // **The warm from here, before its session's own prewarm.** Built
        // and seeded, it is what the next question takes, even while that
        // prewarm runs: a question that stopped it there and built a session
        // of its own would seed a second beside it, whose prefill on the
        // device's model would compete with the first's, which nothing can
        // stop. `LanguageModelSession.prewarm(promptPrefix:)` returns at
        // once, with no handle to cancel what it set going: "Loads the
        // resources required for this session into memory ahead of a
        // request", and "Calling this method doesn't guarantee that the
        // system loads your assets immediately". Apple's pages say nothing
        // of a request sent while that loading runs; the request the page
        // describes is sent on the same session, after it ("a window of at
        // least 1 second before the call to a respond method"), and
        // `concurrentRequests` is for a request "while the session is already
        // generating" ("FoundationModels Extended API Documentation", *Error
        // Handling Patterns*). Asked here, after the last suspension, whether
        // it may still go on, and, for a thread that has said nothing,
        // whether a screen still wants it: one gone since lets it go
        // (`forgetWarmIfEmpty()`).
        guard warmMayGoOn(id, chat: chat, asked: asked, stamp: stamp) else { return }
        if case .none = seeding, !warmIsWanted { return }
        warm = AskWarm(
            id: id, startedAt: started, tier: tier, box: box, traits: traits, collector: collector, relay: relay,
            chat: chat, stamp: stamp, seeding: seeding
        )
        // The session's own warm, inside the same deadline: a host session
        // whose `prewarm` never returns would leave this warm forever being
        // made, and is dropped, unless a question took it first; one a
        // question stopped, by taking it or by New Chat, is left as it is.
        let session = box.session
        let warmedPrefix = prefix
        if await read(until: deadline, { await session.prewarm(promptPrefix: warmedPrefix) }) == nil, !Task.isCancelled {
            log.routing("prewarm ran out of time warming its \(tier.rawValue) session")
            if warm?.id == id { warm = nil }
            return
        }
        // **Asked again as it lands**, for a thread that has said nothing:
        // the last screen gone while its session warmed left it to this
        // (`forgetWarmIfEmpty()`), and kept, it would outlive them all,
        // unless a screen has wanted it again since.
        if case .none = seeding, !warmIsWanted, warm?.id == id { warm = nil }
    }

    /// The chips a follow-ups request gave the record's newest exchange, for
    /// the seed alone: written into its reply (`AskExchange.reply`), in the
    /// kept conversation's record or the one a dropped session or a thread
    /// read back left, and never into its tail, which says what the reader
    /// was shown and stamps the record (`AskRecordStamp`).
    private func writeSeedChips(_ chips: [String]) {
        if var kept = conversation, let newest = kept.record.indices.last {
            kept.record[newest].exchange = kept.record[newest].exchange.replying(followUps: chips)
            conversation = kept
        } else if let newest = restoredRecord.indices.last {
            restoredRecord[newest].exchange = restoredRecord[newest].exchange.replying(followUps: chips)
        }
    }

    /// Whether `kept` can carry the next question on `tier`: the rule a
    /// kept conversation continues by (`AskContinuation.shouldContinue`), and
    /// not due to roll over (`shouldRollOver`). One predicate, so `attempt`
    /// and the warm never disagree about which session the next question
    /// runs on.
    private func canGoOn(
        _ kept: AskConversation<Row>, on tier: AskTier, deadline: ContinuousClock.Instant
    ) async -> Bool {
        guard AskContinuation.shouldContinue(
            keptTier: kept.tier,
            servable: [tier],
            turns: kept.turns,
            maxTurns: domain.maxTurns(for: tier),
            needsFreshSession: kept.needsFreshSession
        ) else { return false }
        return !(await shouldRollOver(kept, deadline: deadline))
    }

    // MARK: - Lifecycle

    /// End the chat, for New Chat: the turn in flight is stopped, a question
    /// waiting for it stands down, a warm being made is stopped, and the kept
    /// conversation, the warm session and any recap are dropped. The stopped turn writes nothing back as it
    /// winds down, so the next question starts a new conversation, and no
    /// follow-up chip refers to the chat it ended.
    public func reset() async {
        inFlight?.task.cancel()
        warming?.task.cancel()
        chat &+= 1
        // A question waiting out the stopped turn was asked of the chat this
        // ends. It wakes to a newer number and stands down, rather than run as
        // the next chat's first question.
        newestQuestion &+= 1
        conversation = nil
        warm = nil
        warmAfterStandalones = nil
        restoredRecord = []
        restoredCollector = nil
    }

    /// Carry a thread read back from disk into the next session: its last
    /// three exchanges, newest last, which the first new session is seeded
    /// with (`AskSession.seed(_:)`), each its question and its answer's prose
    /// and titles, with none of the rows it read, or told as a recap where
    /// the session can't be seeded. Older ones are dropped.
    ///
    /// Ignored once a conversation exists: its own tail is newer than anything
    /// on disk. Otherwise a conversation reads as kept from here
    /// (`hasKeptConversation`), so a chat opened from history shows its
    /// follow-up chips before its next turn.
    ///
    /// **Warmed ahead of the next question, on the device**: a new session
    /// is built and seeded with the record now, while the reader reads the
    /// thread, and warmed with the next question's opening, which that
    /// question takes (`prewarm()`'s second case). Apple's sample for a
    /// session restored from a transcript prewarms it to "Begin rebuilding
    /// the cache before the person's next prompt arrives --- at least one to
    /// two seconds in the future" ("Optimizing key-value caching in language
    /// model sessions", *Restore sessions from saved transcripts*). Read back
    /// again unchanged, as a retried read hands it, the record and its warm
    /// are left as they are.
    public func resume(from tail: [AskThreadTail]) async {
        guard conversation == nil else { return }
        let record = tail.suffix(AskContinuation.recapDepth).map {
            AskRecordedExchange(restoring: $0, shape: replyShape)
        }
        if !record.isEmpty, restoredCollector == nil, AskRecordStamp(record) == AskRecordStamp(restoredRecord) {
            if warmsBetweenTurns, warming == nil { startWarm(.resume) }
            return
        }
        restoredRecord = record
        restoredCollector = nil
        if warmsBetweenTurns { startWarm(.resume) }
    }

    /// Cancel the turn in flight, if any. Its session is dropped and what the
    /// thread said is kept, the words the reader saw of this turn included,
    /// so the next question starts a new session seeded with it, or with a
    /// recap of it. A standalone turn is not the turn in flight: its caller stops it
    /// by cancelling the task that reads it.
    public func stop() {
        inFlight?.task.cancel()
    }

    /// Wait out the turn in flight, cancelling it first, for the question
    /// that took `ticket` (`newestQuestion`).
    ///
    /// A loop rather than one pass, so the invariant is *at most one turn in
    /// flight* and not merely *the turn I found is done*: clearing `inFlight`
    /// before awaiting would let a third question in beside the second.
    ///
    /// **Asked again after every wait.** Two questions can wait on one old
    /// turn, and when it ends the actor resumes them in an order of its own,
    /// so the newer can install its turn before the older wakes. The older,
    /// overtaken or let go by its reader, then stops here rather than cancel
    /// the turn it finds, which is the reader's newest.
    private func settleTurn(for ticket: Int) async {
        while let current = inFlight, ticket == newestQuestion, !Task.isCancelled {
            current.task.cancel()
            _ = await current.task.result
            if inFlight?.id == current.id { inFlight = nil }
        }
    }

    // MARK: - Asking

    /// Ask a question, streaming the turn's events.
    ///
    /// **How the stream ends.** After `.answer`, it finishes normally. A turn
    /// that fails finishes it by throwing an `AskError`. A turn stopped before
    /// its answer finishes it by throwing `CancellationError`, whether by
    /// `stop()`, by `reset()`, or by a newer question, which stops the turn in
    /// flight before it starts. A cancellation from below, the session's or
    /// the seam's, ends it the same way, and so does a tool's own once prose
    /// is drawn; a tool's own before any fails as `AskError.stopped`. So a
    /// caller that catches only `AskError` misses a stop. A reader that lets
    /// the stream go stops the turn too, and hears nothing more.
    ///
    /// **The question is asked as the reader saw it**: what a reader can't
    /// see, such as tag characters and bidi controls, is dropped, and what is
    /// left is trimmed and clamped to 500 characters. A question with nothing
    /// left, empty or only whitespace, throws `AskError.couldNotAnswer`
    /// before any tier is asked, with no event before it.
    ///
    /// A `.standalone` turn stands apart: it doesn't stop the turn in flight,
    /// and `stop()`, `reset()` and a newer question don't stop it. Only
    /// letting its stream go does. It does stop a warm being made, which is
    /// begun again once it ends (`prewarm()`).
    public nonisolated func ask(
        _ question: String,
        mode: AskTurnMode = .conversation
    ) -> AsyncThrowingStream<Event, any Error> {
        ask(question, mode: mode, images: [])
    }

    /// Ask a question the reader attached photos to. The stream ends as
    /// `ask(_:mode:)`'s does.
    ///
    /// **The photos go only to a tier that reads them** (`AskTier.readsPhotos`),
    /// on a fresh session, a continued one and a rolled-over one alike, with a
    /// line in the prompt that says so. A turn on the device, whether the first
    /// tier chosen or the one a hand-down lands on, runs on the words alone,
    /// and nothing in its prompt mentions a photo it can't see.
    ///
    /// The grounded retry sends no second copy, since its re-ask runs on the
    /// session that already took the photo, and its planner, on a session of
    /// its own, is sent none.
    public nonisolated func ask(
        _ question: String,
        mode: AskTurnMode,
        images: [AskImageAttachment]
    ) -> AsyncThrowingStream<Event, any Error> {
        ask(question, mode: mode, images: images, scope: nil)
    }

    /// Ask a question a host asked from one part of what the app holds, such
    /// as a shelf or a category (`AskConversationStore.prefill(_:scope:send:)`).
    /// The stream ends as `ask(_:mode:)`'s does.
    ///
    /// `scope` reaches the model only as the line `AskDomain.scopeLine(for:)`
    /// writes for it, in the prompts that requirement lists; a domain that
    /// writes none asks the question as it would unscoped.
    public nonisolated func ask(
        _ question: String,
        mode: AskTurnMode,
        images: [AskImageAttachment],
        scope: String?
    ) -> AsyncThrowingStream<Event, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await self.run(question, mode: mode, images: images, scope: scope, continuation: continuation)
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(
        _ question: String,
        mode: AskTurnMode,
        images: [AskImageAttachment],
        scope: String?,
        continuation: AsyncThrowingStream<Event, any Error>.Continuation
    ) async {
        // Asked before the settle as well as after it. A stream its reader has
        // already let go wants no turn, and settling for it would cancel the
        // newer turn that replaced it, which can reach the actor first.
        guard !Task.isCancelled else {
            continuation.finish(throwing: CancellationError())
            return
        }
        // **A standalone turn stops a warm as well** (a Siri intent's,
        // `answerOnce`): a warm's follow-ups request at the device's
        // generation gate would hold its generation there as it would a
        // thread's question's. The warm is begun again once it ends.
        if !mode.joinsThread { standaloneBegan() }
        defer { if !mode.joinsThread { standaloneEnded() } }
        var ticket: Int?
        if mode.joinsThread {
            newestQuestion &+= 1
            let taken = newestQuestion
            ticket = taken
            // **A question never waits on a warm** (`warmThread`): the warm
            // being made is stopped, not awaited, before the turn in flight is
            // settled, so neither its seed nor its follow-ups request at the
            // generation gate stands between this question and its answer.
            warming?.task.cancel()
            await settleTurn(for: taken)
            // Overtaken while it waited. The newer question is the newer
            // intent, and it holds the turn already or is about to; or the
            // chat it was asked of has ended.
            guard taken == newestQuestion else {
                continuation.finish(throwing: CancellationError())
                return
            }
        }
        guard !Task.isCancelled else {
            continuation.finish(throwing: CancellationError())
            return
        }
        turnCount += 1
        let id = turnCount
        // Read in the same synchronous stretch that installs the turn, so a
        // `reset()` can only land after it, and moves the chat on from under it.
        let chat = self.chat
        if mode.joinsThread { threadTurnTier = nil }
        let work = Task {
            try await self.turn(
                question, mode: mode, images: images, scope: scope, chat: chat, continuation: continuation
            )
        }
        if mode.joinsThread { inFlight = (id, work) }
        // The turn runs in a task of its own, so `stop()` and a newer question
        // can cancel it, and that task is no child of this one: a reader
        // letting the stream go cancels only this task, so this passes it on.
        let outcome = await withTaskCancellationHandler {
            await work.result
        } onCancel: {
            work.cancel()
        }
        if inFlight?.id == id { inFlight = nil }
        // **The turn's end**, for a thread's turn still the newest in its
        // chat, whatever it ended in: an answer, a failure, a Stop or a
        // hand-down.
        if let ticket, ticket == newestQuestion, isCurrent(chat) {
            // The probe's knob (`rebuildsAtTurnEnd`), before the warm reads
            // the conversation.
            if rebuildsAtTurnEnd { conversation?.needsFreshSession = true }
            // On the device alone (`warmThread`): a session that can go on is
            // warmed with its next follow-up's opening, and one that can't is
            // replaced by a seeded warm, while the reader reads. In a task of
            // the engine's own, which the stream's finish doesn't wait on.
            if warmsBetweenTurns, threadTurnTier == .onDevice { startWarm(.turnEnd) }
        }
        // Finished here, once `inFlight` is clear, and not from inside the
        // work: the finish resumes whoever reads the stream, and a reader that
        // acts on the end at once (a verdict on the answer it was just handed)
        // must not find the turn still in flight.
        switch outcome {
        case .success: continuation.finish()
        case .failure(let error): continuation.finish(throwing: error)
        }
    }

    /// One standalone answer, for a caller outside the thread such as a Siri
    /// intent. It shares nothing with the thread: it neither inherits the kept
    /// conversation nor takes it away, and a turn the chat has in flight keeps
    /// generating beside it.
    ///
    /// Throws the turn's `AskError` when it fails. Cancelling the caller's task
    /// stops the turn, and this throws `CancellationError`; a stop from
    /// anywhere else, such as the framework's, is no cancellation of the
    /// caller's, and throws `AskError.couldNotAnswer`. So does a question
    /// with nothing in it once `ask(_:mode:)` has dropped what the reader
    /// can't see and trimmed it, before any tier is asked.
    public func answerOnce(_ question: String) async throws -> AskAnswer<Row> {
        var answer: AskAnswer<Row>?
        let stream = ask(question, mode: .standalone)
        do {
            for try await event in stream {
                if case .answer(let value) = event { answer = value }
            }
        } catch is CancellationError where !Task.isCancelled {
            throw AskError.couldNotAnswer
        }
        // A cancelled caller ends the stream rather than failing it, and is
        // told it was cancelled, not that the question couldn't be answered.
        try Task.checkCancellation()
        guard let answer else { throw AskError.couldNotAnswer }
        return answer
    }

    // MARK: - The turn

    private func turn(
        _ rawQuestion: String,
        mode: AskTurnMode,
        images: [AskImageAttachment],
        scope: String?,
        chat: Int,
        continuation: AsyncThrowingStream<Event, any Error>.Continuation
    ) async throws {
        // A turn stopped before it began asks nothing.
        try Task.checkCancellation()
        lastTurnStats = nil
        let started = clock.now()
        // One deadline for the whole turn. The domain's answer without a model,
        // its overview and prompt lines, the read of the tiers, the sessions'
        // builds, the generations, the search the app runs for a model that
        // would not, the domain's refine pass and a hand-down all share it.
        //
        // **Every hook of the host's that awaits is raced against it**, as the
        // refine pass is, and abandoned when it passes. One that never
        // returns, and can't notice it was stopped, would otherwise hold the
        // turn in flight past any deadline and any Stop, and every question
        // after it waits for that turn to end.
        let deadline = started + domain.turnDeadline
        // Only what the reader could see, then clamped: a tag character draws
        // nothing and spells ASCII to a model that reads it, and a bidi
        // control draws the question in another order than it is sent, so
        // neither is the reader's question. Dropped first, so the clamp
        // counts what is left. Everything after this, the prompts, the
        // planner, the tail a recap is made from, takes this question.
        let question = AskPrompt.clampQuestion(AskPrompt.droppingInvisibles(rawQuestion))
        guard !question.isEmpty else { throw AskError.couldNotAnswer }

        // 1. An answer the app can give without a model. Small talk, and the
        //    starters on a device where nothing can serve.
        //
        //    **A throw is the host's failure, not a tier's**, as the domain's
        //    search's is: no tier has been asked, so none is cooled and
        //    nothing is handed down, and the question isn't passed to a model
        //    either, which would answer it without the card the domain meant
        //    it to have. An `AskError` the domain chose, and a stop, go on as
        //    they are.
        let domain = self.domain
        let reached: AskAnswer<Row>??
        do {
            reached = try await AskDeadline.run(until: deadline, on: clock) {
                try await domain.deterministicAnswer(for: question)
            }
        } catch let chosen as AskError {
            throw chosen
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let tag = AskTriage.tag(for: error)
            log.routing("the domain's answer without a model failed: \(tag)")
            throw AskError.model(tag: tag)
        }
        guard let deterministic = reached else {
            log.routing("ran out of time waiting for the domain's answer without a model")
            throw AskError.couldNotAnswer
        }
        if let deterministic {
            // Held to what every answer is: no more tiles than a bank lays
            // out, one chip per text, since a chip's text is its id in the
            // chip row, and no more payload, proposal or rows than a tool
            // could have recorded. Then explained like any answer that shows
            // tiles: the domain's basis, unless the answer arrived with its
            // own.
            let held = heldToTheCollectorsLimits(deterministic, from: "the domain's answer without a model")
                .cappingTiles()
                .replacing(followUps: AskAnswer<Row>.dedupedFollowUps(deterministic.followUps))
            continuation.yield(.answer(held.replacing(basis: held.basis ?? basis(for: held))))
            return
        }

        // 2. Who can serve, from ONE read, inside the turn's deadline: the read
        //    can wait on Private Cloud Compute's availability, and on a
        //    stalled network that wait has no end of its own.
        let seam = self.seam
        guard let states = try await AskDeadline.run(until: deadline, on: clock, { await seam.tierStates() }) else {
            log.routing("ran out of time reading which tier can serve")
            throw AskError.couldNotAnswer
        }
        let servable = askServableTiers(from: states)
        // With nothing servable, a Private Cloud Compute held off only by a
        // cooldown or a spent quota takes the turn (`askHeldTier(from:)`),
        // the tier the mirror names as the next one: an outage with nowhere
        // to hand down was the turn's error, which Try Again retries (house
        // rule 1), and the turn fails, if it fails, retryably and not with
        // the on-device tier's reason, which offers no Try Again.
        let held = servable.isEmpty ? askHeldTier(from: states) : nil
        guard let tier = servable.first ?? held?.tier else {
            refreshStatusAside()
            let why = askUnavailability(from: states)
            log.routing("no tier can serve — \(why.rawValue)")
            throw AskError.modelUnavailable(why)
        }
        continuation.yield(.tier(tier))
        if let held, held.quotaReached {
            // A spent quota is asked nothing: until its reset every request
            // could only fail as the quota, and each would spend one. A
            // cooldown on top changes nothing, since lifting it leaves the
            // quota spent. The turn is still the tier's, as the caption says,
            // and fails as its quota, with the reset the mirror's banner shows
            // beside it. The mirror is refreshed for that banner.
            log.routing("\(tier.rawValue) is out of quota, with no tier below that can serve — asking nothing until its reset")
            refreshStatusAside()
            throw AskError.quotaReached(resetDate: await status.resetDate)
        }
        if held != nil {
            // A cooldown is asked through: the network that went out may be
            // back, and a tier that is back answers. One still out fails the
            // turn as unreachable, and cools the tier again.
            log.routing("\(tier.rawValue) chosen though it is held, with no tier below that can serve")
        } else {
            log.routing("\(tier.rawValue) chosen (servable: \(servable.map(\.rawValue).joined(separator: ", ")))")
        }

        let fallback = servable.dropFirst().first
        // What the thread has said, as this turn found it. Taken here because
        // either path the first attempt takes gives it up before a hand-down
        // can ask: a kept session is dropped with it, and a fresh one drops the
        // kept session before it streams.
        let threadRecord = mode.joinsThread ? (conversation?.recapRecord ?? restoredRecord) : []
        let threadCollector = mode.joinsThread ? (conversation?.collector ?? restoredCollector) : nil
        // What the turn has on the reader's screen: the prose and the rows its
        // attempt has sent since the last `.restarted`.
        let drawn = AskDrawn<Row>()

        do {
            try await attempt(
                question, tier: tier, mode: mode, images: images, scope: scope,
                chat: chat, started: started, deadline: deadline, drawn: drawn, continuation: continuation
            )
        } catch let stop as CancellationError {
            throw stopped(stop, question, on: tier, mode: mode, chat: chat, drawn: drawn)
        } catch let raw {
            // An announced outage hands the turn down once. The caption the
            // reader is looking at names the fallback from its `.tier` event,
            // so the cooldown and the mirror's refresh go beside the turn,
            // not ahead of it: both can wait on the tier that just went out,
            // and on a stalled network that wait would hold the very answer
            // the hand-down is for.
            //
            // Anything the tier BELOW would fail at too (a refusal, an
            // overflow, an ungrounded answer) fails where it stands: another
            // model reaches the same verdict, and the reader would just be
            // told it slower. A tier the deadline found silent fails where
            // it stands too, with no time left to hand down, and cools.
            let (error, cools) = failure(raw, on: tier)
            guard let fallback, askIsTierOutage(error) else {
                refreshStatusAside(notingTransportFailureOn: cools)
                throw error
            }
            // House rule 5's one exception takes the prose back only for an
            // attempt with time to draw its own. With less than
            // `restartFloor` left the fallback would more likely draw nothing
            // than something, so the failure renders under what was drawn,
            // as it does with no tier to hand down to.
            if !drawn.prose.isEmpty, deadline - clock.now() < Self.restartFloor {
                log.routing("\(tier.rawValue) went out with too little time left to hand down — keeping what it drew")
                refreshStatusAside(notingTransportFailureOn: cools)
                throw error
            }
            // A session is bound to its model, so the conversation cannot move
            // with the turn: it is dropped and the question is asked on the
            // fallback as the first of a new one. What the thread had said goes
            // along, the way a restored thread's does — a follow-up or an
            // "Another pick" handed down still knows what it follows.
            // A standalone turn never held the thread's session, so it has none
            // to give up.
            if mode.joinsThread, isCurrent(chat) {
                restoredRecord = threadRecord
                restoredCollector = threadCollector
                conversation = nil
            }
            refreshStatusAside(notingTransportFailureOn: cools)
            let outage = if case .quotaReached = error { "is out of quota" } else { "went out" }
            log.routing("\(tier.rawValue) \(outage) — handing down to \(fallback.rawValue)")
            drawn.restart()
            continuation.yield(.restarted(fallback))
            continuation.yield(.tier(fallback))
            do {
                try await attempt(
                    question, tier: fallback, mode: mode, images: images, scope: scope,
                    chat: chat, started: started, deadline: deadline, drawn: drawn, continuation: continuation
                )
            } catch let stop as CancellationError {
                throw stopped(stop, question, on: fallback, mode: mode, chat: chat, drawn: drawn)
            } catch let raw {
                // Read like the first tier's failures: the fallback builds a
                // session and plans the same way, and a raw error from either
                // would otherwise reach a caller such as `answerOnce` as the
                // SDK's own. Nothing is handed down twice.
                let (error, cools) = failure(raw, on: fallback)
                refreshStatusAside(notingTransportFailureOn: cools)
                throw error
            }
        }
        // The mirror refreshed beside the turn: the turn is over when its
        // answer lands.
        refreshStatusAside()
    }

    /// The stop path, for a turn's attempt on `tier` that ended in a stop:
    /// the reader's, the chat's end, a newer question's, or one from below
    /// (`logIfCancelledFromBelow`). What the caller throws.
    ///
    /// A generation cut off mid-stream leaves a transcript the next turn
    /// can't build on, so the session goes. What the thread said stays, for
    /// the session the next question builds and seeds, and so does what the
    /// reader saw of this turn, which they keep as its answer: its prompt as
    /// sent, and its prose as the reply. A standalone
    /// turn's generation was on a session of its own, and a turn from a chat
    /// that has ended leaves the next chat alone.
    private func stopped(
        _ stop: CancellationError,
        _ question: String,
        on tier: AskTier,
        mode: AskTurnMode,
        chat: Int,
        drawn: AskDrawn<Row>
    ) -> CancellationError {
        logIfCancelledFromBelow(stop, on: tier)
        if mode.joinsThread, isCurrent(chat) {
            dropSession(adding: stoppedExchange(question, on: tier, drawn: drawn), collector: drawn.asked?.collector)
        }
        return CancellationError()
    }

    /// What a failed attempt on `tier` ends the turn with, and the tier it
    /// cools, if any.
    ///
    /// Everything that is not already an `AskError` is triaged here, not
    /// thrown on: session construction reaches `turn` raw, and an untriaged
    /// error would skip the hand-down and put an SDK string on the screen. By
    /// the tier asked for, since there is no session yet to say which tier it
    /// would have run on. What a session's own generations throw is triaged a
    /// layer down, by the tier that session runs on (`AskSessionBox.tier`):
    /// the stream's in `stream`, because a follow-up's overflow has to be a
    /// typed `.contextTooLarge` before `attempt` can roll it over, and the
    /// grounded retry's planner in `plannedPrompt`. A router's on-device
    /// session answering for Private Cloud Compute fails as the on-device
    /// model, and cools nothing. The domain's search fails as an `AskError`
    /// of its own.
    ///
    /// **Two failures cool, handed down or not:** a Private Cloud Compute
    /// that couldn't be reached, and one the deadline found silent
    /// (`AskSilentGeneration`), which fails as the deadline does. A spent
    /// quota is no network fault: the tier's state says it is spent
    /// (`AskTierState.quotaReached`) until its reset, and a cooldown on top
    /// would log a failure there wasn't.
    private func failure(_ raw: any Error, on tier: AskTier) -> (error: AskError, cools: AskTier?) {
        if let silent = raw as? AskSilentGeneration { return (.couldNotAnswer, silent.tier) }
        let error = triaged(raw, on: tier)
        return (error, tier == .privateCloud && error == .privateCloudUnreachable ? tier : nil)
    }

    /// Note a transport failure and refresh the mirror beside the turn
    /// rather than inside it. Both can wait on Private Cloud Compute's
    /// probes, which are network calls, and a turn that waited on them would
    /// hold its stream open past its answer, or a hand-down's first token, for
    /// as long as a stalled network takes. One task, so the cooldown lands
    /// before the refresh that reads it.
    private func refreshStatusAside(notingTransportFailureOn failed: AskTier? = nil) {
        let seam = self.seam
        Task {
            if let failed { await seam.noteTransportFailure(on: failed) }
            await seam.refreshStatus()
        }
    }

    /// A stop that is neither the reader's, which cancels the turn's task,
    /// nor the deadline's, which gives up without throwing, came from below
    /// the engine: the SDK, or the seam. The reader sees it as a stop they
    /// didn't ask for, so the log says where it came from. The tag only.
    private func logIfCancelledFromBelow(_ stop: CancellationError, on tier: AskTier) {
        guard !Task.isCancelled else { return }
        log.routing("\(tier.rawValue) was cancelled from below: \(AskTriage.tag(for: stop))")
    }

    /// Whether a turn begun in `chat` may still write the thread's state.
    private func isCurrent(_ chat: Int) -> Bool {
        self.chat == chat
    }

    /// Drop the kept session and keep what the thread said: its record
    /// moves to `restoredRecord`, and its collector to `restoredCollector`,
    /// and the next session is seeded with it, or starts with a recap of it.
    ///
    /// `stopped` is a stopped turn's exchange, which joins the record as its
    /// newest (`AskContinuation.entersTail(tier:prose:)`): remembered by the
    /// kept conversation when there is one, or added to `restoredRecord` when
    /// a fresh session's attempt had already dropped it. `collector` is the
    /// one its generation recorded into, which holds the thread's rows as far
    /// as that turn read them.
    private func dropSession(
        adding stopped: (exchange: AskRecordedExchange, referent: [String])? = nil,
        collector: AskCollector<Row>? = nil
    ) {
        if var kept = conversation {
            if let stopped {
                kept.remember(stopped.exchange)
                kept.lastReferent = stopped.referent
            }
            restoredRecord = kept.recapRecord
            restoredCollector = collector ?? kept.collector
        } else if let stopped {
            restoredRecord = AskContinuation.appending(stopped.exchange, widenedWith: stopped.referent, to: restoredRecord)
            if let collector { restoredCollector = collector }
        }
        conversation = nil
    }

    /// The exchange a stopped turn leaves in the record: its question, the
    /// prompt its generation was sent and the prose it had drawn, which the
    /// reader keeps as its answer, with no tiles and no chips, which they
    /// were never shown (the warm gives its reply two for the seed alone,
    /// `warmThread`), and the domain's referent of that prose among the
    /// rows it had read, as AskUI's store keeps the stopped answer. Its tool
    /// entries are its session's, read when a seed is written. Nil when it
    /// drew nothing.
    private func stoppedExchange(
        _ question: String, on tier: AskTier, drawn: AskDrawn<Row>
    ) -> (exchange: AskRecordedExchange, referent: [String])? {
        let prose = drawn.prose
        guard AskContinuation.entersTail(tier: tier, prose: prose) else { return nil }
        let answer = AskAnswer<Row>(text: prose, matches: drawn.rows, isTruncated: true)
        let asked = drawn.asked
        let exchange = AskRecordedExchange(
            tail: AskThreadTail(question: question, answer: prose, rowTitles: []),
            exchange: AskExchange(
                prompt: asked?.prompt ?? AskPrompt.fencedQuestion(question),
                reply: AskExchange.shown(answer, showsEveryMatch: false),
                shape: replyShape
            ),
            session: asked?.session,
            appRetrieved: asked?.appRetrieved ?? false
        )
        return (exchange, domain.referent(from: answer))
    }

    /// What a session on `tier` is sent of the question's photos: a line in
    /// the prompt for each, and each with its label as the seam hands it to
    /// the model. All of them on a tier that reads photos, and none on one
    /// that doesn't (`AskTier.readsPhotos`).
    ///
    /// `tier` is the one the session runs on (`AskSessionBox.tier`), not the
    /// one the turn asked for: a router's on-device session answering a
    /// request for Private Cloud Compute reads no photo, and a prompt that
    /// mentioned one would have it answer as though it had seen it.
    private func photos(
        _ images: [AskImageAttachment], for tier: AskTier
    ) -> (lines: [String], sent: [AskImageAttachment]) {
        let photos = tier.readsPhotos ? images : []
        // Never the label in the log line: it is the app's words for the
        // picture, and they can be the reader's.
        if !images.isEmpty {
            log.routing(photos.isEmpty ? "photo held back — \(tier.rawValue) reads no photos" : "photo sent to \(tier.rawValue)")
        }
        // What the seam is sent beside each picture, which it hands the model
        // as the picture's label, gets what the prompt's line gives it, the
        // clamp and the redaction: the host's words, which can be the
        // reader's (house rule 3).
        let sent = photos.map {
            AskImageAttachment(
                label: AskPrompt.sanitizeForFence(AskPrompt.clamp($0.label, AskPrompt.shortClamp)), image: $0.image
            )
        }
        return (photos.map { AskPrompt.photoLine(label: $0.label) }, sent)
    }

    /// What a follow-up's prompt sends between a recap and its referent
    /// (`AskContinuation.followUpPromptOpening`): the scope's line, then,
    /// for "Another pick", the steer away from `rerollingAway`. Empty for a
    /// turn with neither, whose prompt opens as its warm's prefix does.
    nonisolated private static func followUpLead(scopeLine: String?, rerollingAway referent: [String]?) -> String {
        (scopeLine.map { $0 + "\n" } ?? "") + (referent.map { AskContinuation.rerollSteer(excluding: $0) } ?? "")
    }

    /// The least of the turn's deadline a hand-down or a rollover needs left
    /// before it takes back prose already drawn: ten seconds.
    ///
    /// **A judgement, not a measured time to first word**, which no tier has
    /// one steady enough to set it by: Private Cloud Compute was measured at
    /// 5 to 20 s to its first word, and an on-device answer at about 13 s
    /// whole, its first words coming after its tool call. Below ten seconds a
    /// fresh attempt is likelier to draw nothing than something, and a turn
    /// that draws nothing ends with no text at all, where the failure would
    /// have rendered under the prose.
    ///
    /// Public and read-only: it is house rule 5's constant, and a host
    /// setting its own `AskDomain.turnDeadline` can read what a restart needs
    /// left of it.
    public nonisolated static var restartFloor: Duration { .seconds(10) }

    /// How long an on-device generation the turn won't keep may go without a
    /// snapshot before it is stopped as a stalled runaway: `AskRunaway.stall`,
    /// and shorter in a test (`stallingAfter(_:)`).
    private(set) var stallLimit = AskRunaway.stall

    /// A test's stall limit, so a stalled generation stops in milliseconds.
    func stallingAfter(_ limit: Duration) {
        stallLimit = limit
    }

    /// How a follow-up on a session that holds the thread's rows may call its
    /// tools: `AskContinuation.threadFollowUpTools`, unless a test asks for
    /// the other.
    private(set) var threadFollowUpTools = AskContinuation.threadFollowUpTools

    /// A test's choice of `threadFollowUpTools`, so each value is proved.
    func answeringThreadFollowUps(with tools: AskContinuation.ThreadFollowUpTools) {
        threadFollowUpTools = tools
    }

    /// Whether every on-device request sends the reply's schema:
    /// `AskContinuation.schemaRidesEveryOnDeviceRequest`, unless a test asks
    /// for the other arm.
    private(set) var schemaRidesEveryOnDeviceRequest = AskContinuation.schemaRidesEveryOnDeviceRequest

    /// A test's choice of `schemaRidesEveryOnDeviceRequest`, so each arm, its
    /// requests and its window, is proved.
    func sendingTheSchemaOnEveryOnDeviceRequest(_ sends: Bool) {
        schemaRidesEveryOnDeviceRequest = sends
    }

    /// The reply of the last generation `stream` ran, as the reader kept it
    /// (`AskReplyReader.keptReply(_:read:)`), when it was stopped as a
    /// runaway and thrown away as ungrounded, or nil. The session rolled its
    /// exchange back, so the grounded retry takes it into the record and
    /// re-asks on a new session seeded with it (`AskSession.seed(_:)`), or,
    /// on a session that can't be seeded, re-sends what its prompt carried.
    private var stoppedReply: AskReplySnapshot?
    /// The reply of the generation `stream` last threw `AskError.ungrounded`
    /// for, stopped or not, as the reader kept it: the newest exchange of
    /// the session the grounded retry's re-ask moves to when it can't fit
    /// the one it was asked on. Set and taken as `stoppedReply` is.
    private var ungroundedReply: AskReplySnapshot?
    /// The prompt's tokens of a request `stream` didn't send because it
    /// would end past the window, set just before it threw
    /// `AskError.contextTooLarge` for it and taken by the grounded retry
    /// straight after: what a session seeded to fit the re-ask leaves room
    /// for (`AskContinuation.reAskSeedBudget`).
    private var unsentOverflow: Int?

    /// Whether a generation on `tier` that the deadline gave up on, asked at
    /// `askedAt` if it was asked at all, cools the tier for its silence, as a
    /// transport failure does (`AskSilentGeneration`).
    ///
    /// A connection half open, that never throws a timeout of its own, holds
    /// every question after it the whole deadline too, Try Again's included,
    /// so it cools as an outage does, though the turn still fails as the
    /// deadline does: no time is left to hand it down. Told apart from the
    /// host using up the deadline by what the tier did and what it was given:
    /// - **Private Cloud Compute**, the one tier with a transport.
    /// - **Not `heard` from**: no snapshot and no tool call, as a slow host
    ///   tool reports its call (`withToolCall`, or the relay).
    /// - **Asked with at least half the turn's deadline left**, past the 20 s
    ///   its first word was measured at under the default 45 s. One asked
    ///   with less, after a slow `AskDomain` hook or a rollover, may be slow
    ///   to its first word rather than gone.
    /// - **Not a grounded retry's re-ask** (`retried`), which the tier answered
    ///   the turn's first ask before, with the app's search between. A
    ///   rollover's re-ask is judged as any ask: silent through most of the
    ///   deadline, it is the half-open connection this is for.
    ///
    /// The deadline and the ask are both read on the engine's clock, the
    /// continuous one outside a test, which counts on while the app is
    /// suspended, so a turn that outlived a suspension after its ask reads as
    /// silent, and can cool the tier once.
    nonisolated static func silenceCools(
        tier: AskTier,
        retried: Bool,
        heard: Bool,
        askedAt: ContinuousClock.Instant?,
        started: ContinuousClock.Instant,
        deadline: ContinuousClock.Instant
    ) -> Bool {
        guard tier == .privateCloud, !retried, !heard, let askedAt else { return false }
        return deadline - askedAt >= (deadline - started) / 2
    }

    /// A failed attempt's error as the reader may be shown it: an `AskError` as
    /// it is, and anything else triaged, with its tag logged. The tag, never
    /// the error: a Foundation Models error's description can quote the
    /// reader's data, and `AskTriage.tag` reads the case name by reflection,
    /// so no SDK prose is materialized.
    ///
    /// An `AskError` isn't logged again: `stream` logs the raw error it
    /// triages, and the engine logs its own where it throws them.
    private func triaged(_ raw: any Error, on tier: AskTier) -> AskError {
        if let error = raw as? AskError { return error }
        log.routing("\(tier.rawValue) failed: \(AskTriage.tag(for: raw))")
        return AskTriage.askError(from: raw, tier: tier)
    }

    /// One attempt on one tier: continue the kept conversation, or build a
    /// new session, seed it with the thread's record or open it with a recap,
    /// and stream it. `seeds` false opens it with a recap whatever the
    /// session can do: the second try of a seed that overflowed.
    private func attempt(
        _ question: String,
        tier: AskTier,
        mode: AskTurnMode,
        images: [AskImageAttachment],
        scope: String?,
        chat: Int,
        started: ContinuousClock.Instant,
        deadline: ContinuousClock.Instant,
        drawn: AskDrawn<Row>,
        continuation: AsyncThrowingStream<Event, any Error>.Continuation,
        seeds: Bool = true
    ) async throws {
        let scopeLine = scope.flatMap { domain.scopeLine(for: $0) }

        // A standalone turn always builds its own session.
        if mode.joinsThread, var kept = conversation, await canGoOn(kept, on: tier, deadline: deadline) {
            // A warm built to replace this conversation (`warmThread`) is
            // let go: the conversation goes on after all.
            warm = nil
            threadTurnTier = kept.box.tier
            // The caption names the model the kept session runs on, as the
            // turn that built it did, and its photos go by that model too.
            if kept.box.tier != tier { continuation.yield(.tier(kept.box.tier)) }
            let (photoLines, sentPhotos) = photos(images, for: kept.box.tier)
            // Opened as the warm's prefix is (`AskContinuation.followUpPromptOpening`),
            // with this turn's own lines ahead of the referent: the scope's
            // line, ahead of the question as it rides a fresh prompt, since a
            // shelf's question asked into a kept conversation is still that
            // shelf's, and "Another pick"'s steer. Ended with the answer
            // language on device, after the question
            // (`AskContinuation.languageLine(_:tier:)`).
            let lead = Self.followUpLead(scopeLine: scopeLine, rerollingAway: mode == .reroll ? kept.lastReferent : nil)
            let asked = AskPrompt.fencedQuestion(question)
                + AskContinuation.languageLine(kept.traits.answerLanguage, tier: kept.box.tier)
            let unpictured = AskContinuation.followUpPromptOpening(
                recap: nil, lead: lead, referentTitles: kept.lastReferent
            ) + asked
            let prompt = AskContinuation.followUpPromptOpening(
                recap: nil, lead: photoLines.map { $0 + "\n" }.joined() + lead, referentTitles: kept.lastReferent
            ) + asked
            do {
                let (answer, needsFreshSession, showsEveryMatch) = try await stream(
                    question: question, prompt: prompt, recordedPrompt: unpictured, images: sentPhotos,
                    box: kept.box, traits: kept.traits, collector: kept.collector, relay: kept.relay,
                    isFollowUp: true, appRetrieved: kept.appRetrieved,
                    temperature: Self.temperature(for: mode),
                    started: started, deadline: deadline, drawn: drawn, continuation: continuation
                )
                kept.turns += 1
                kept.warmedOpening = nil
                kept.lastReferent = domain.referent(from: answer)
                kept.remember(await recorded(
                    question, prompt: unpictured, answer: answer, showsEveryMatch: showsEveryMatch,
                    session: kept.box.session, appRetrieved: false, deadline: deadline
                ))
                // A generation the deadline gave up on may still be writing on
                // this session, and a second request on it throws
                // `concurrentRequests`; a runaway's is on it, or, stopped,
                // rolled back out of it with the turn it answered
                // (`AskRunaway`): the next question builds a new session and
                // seeds it with the record, which holds the reply the reader
                // saw and never the runaway.
                if needsFreshSession { kept.needsFreshSession = true }
                if isCurrent(chat) { conversation = kept }
                return
            } catch is CancellationError {
                // `turn` drops the session and keeps the thread's record.
                throw CancellationError()
            } catch let error as AskError where error == .contextTooLarge {
                // Reactive rollover: the transcript outgrew the window. Start
                // over below with this question on a new session, seeded with
                // what of the record fits, once, unasked. What the overflowing generation
                // drew is thrown away with it, so the stream says so, as the
                // grounded retry does: unsaid, that prose would stay on screen
                // until the fresh session's first words replaced it, and be
                // what a Stop before them kept.
                // With too little time left to draw a new answer, the
                // overflow is the turn's error and renders under the prose,
                // as for a hand-down (`restartFloor`).
                if !drawn.prose.isEmpty, deadline - clock.now() < Self.restartFloor {
                    log.routing("conversation outgrew \(tier.rawValue)'s window with too little time left to roll over — keeping what it drew")
                    if isCurrent(chat) { conversation?.needsFreshSession = true }
                    throw error
                }
                log.routing("conversation outgrew \(tier.rawValue)'s window — rolling over")
                drawn.restart()
                continuation.yield(.restarted(tier))
            } catch {
                // A failed follow-up leaves the conversation standing, marked
                // so the next turn starts a new session seeded with its record.
                // A tier outage goes further: `turn` drops the conversation to
                // hand the turn down.
                if isCurrent(chat) { conversation?.needsFreshSession = true }
                throw error
            }
        }

        // A new session on this tier: the thread's first, one whose window
        // filled, or one the thread can't go on from (a runaway, a stop, the
        // cap, a failure, the deadline, a hand-down, a relaunch). It is
        // seeded with the thread's record where it can be, and otherwise told
        // a recap of it. The record survives the session it was said on, and
        // a thread read back from disk carries the one it had before this
        // process began.
        let carried = mode.joinsThread ? (conversation?.recapRecord ?? restoredRecord) : []
        let carriedRows = mode.joinsThread ? (conversation?.collector ?? restoredCollector) : nil
        let carriedTail = carried.map(\.tail)
        // The session goes before the new one is built, and the record it
        // carried waits in `restoredRecord`: if the new one fails, Try Again
        // still starts from what the thread said.
        if mode.joinsThread, isCurrent(chat) { dropSession() }

        let collector: AskCollector<Row>
        let relay: AskActivityRelay
        var box: AskSessionBox
        var traits: AskSessionTraits
        // What a warm taken here did to its session: seeded it with this
        // record and carried the thread's rows, tried and found it wouldn't
        // take the record, or nothing.
        var warmed = AskWarm<Row>.Seeding.none
        if mode.joinsThread, isCurrent(chat),
           let warm = takeWarm(for: tier, chat: chat, record: carried, seeds: seeds) {
            // The warm session's tools hold the warm session's relay. Minting a
            // new one here would leave every tool reporting into an object
            // nobody listens to.
            (box, traits, collector, relay) = (warm.box, warm.traits, warm.collector, warm.relay)
            warmed = warm.seeding
        } else {
            let fresh = AskCollector<Row>()
            let freshRelay = AskActivityRelay()
            guard let made = try await makeSession(
                tier: tier, collector: fresh, relay: freshRelay, isConversation: mode.joinsThread,
                deadline: deadline
            ) else {
                // The seam reported this tier servable and then handed back no
                // session. `AppleModelSeam` reads the on-device model's
                // availability again as it builds, so a change between the two
                // reads, which passes, reads this way as a seam's bug does.
                // Retryable, as the reason no tier can serve isn't: the mirror
                // is read again beside the turn, and Try Again finds a tier
                // that serves, or the reason none does. Under a host's hold on
                // inference (`AskInferenceHold`) the seam reports the
                // on-device model servable and builds nothing, so a question
                // asked then fails this way, and so does its Try Again, until
                // the host lets go.
                log.routing("\(tier.rawValue) reported servable and made no session")
                throw AskError.couldNotAnswer
            }
            (box, traits, collector, relay) = (made.box, made.traits, fresh, freshRelay)
        }
        // **The box's tier is the one the turn runs on.** A host's seam may
        // answer a request for one tier with a session on another, and the
        // generation gate, the reasoning level and the caption follow the
        // model that generates, not the one asked for (`makeSession` logs
        // the swap).
        let served = box.tier
        if mode.joinsThread { threadTurnTier = served }
        if served != tier { continuation.yield(.tier(served)) }
        let (photoLines, sentPhotos) = photos(images, for: served)
        // What every prompt on this session ends with, on device: the answer
        // language its instructions name (`AskContinuation.languageLine`).
        let languageLine = AskContinuation.languageLine(traits.answerLanguage, tier: served)

        // **The seed** (`AskSession.seed(_:)`): what of the record fits the
        // window, the older exchanges recapped, and the thread's rows carried
        // into this session's collector, so it goes on as the session it
        // replaces would have. A session that doesn't seed, a host's own, or
        // one past the overflow's fallback, gets today's recap instead.
        // A warm seeded with this record (`warmThread`) did both before the
        // question came, and isn't seeded twice; nor is one that wouldn't
        // take it.
        let seeded: (exchanges: [AskRecordedExchange], recapped: [AskThreadTail], tokens: Int)?
        switch warmed {
        case .seeded(let exchanges, let recapped, let tokens):
            seeded = (exchanges, recapped, tokens)
        case .refused:
            seeded = nil
        case .none:
            seeded = seeds && !carried.isEmpty
                ? await seed(box.session, on: served, traits: traits, with: carried, deadline: deadline) : nil
            if seeded != nil, let carriedRows { await collector.carry(threadRows: await carriedRows.rows) }
        }
        // **Whether the first request has to call a tool before it answers**
        // (`AskGenerationRequest.requiresToolCall`): a fresh session's does,
        // having read nothing, and so does a seeded one's whose thread
        // carried no rows, as after a relaunch, since the record grounds
        // nothing a follow-up names. A seed that carried the thread's rows
        // grounds a follow-up that names one, as a kept conversation's
        // does, so its request isn't held to a call, and its model decides
        // whether to call (`stream`).
        let requiresToolCall = if seeded == nil { true } else { await collector.rows.isEmpty }
        let recap = AskContinuation.recap(from: seeded?.recapped ?? carriedTail, tier: tier)
        // What a follow-up's "those" is: the newest exchange's titles widened
        // with its referent. A seeded prompt names it as a kept follow-up
        // does, and the grounded retry's planner, which sees no transcript,
        // is told it too (#159).
        let referent = carriedTail.last?.rowTitles ?? []
        let seededAppRetrieved = seeded?.exchanges.contains(where: \.appRetrieved) ?? false

        // **Read only for a prompt that carries them.** A seeded session's
        // prompt is a follow-up's, its question and its referent, and never
        // reads the overview, so it shouldn't wait on one before its first
        // token: a domain's overview can be a count of every category in its
        // store. A fresh prompt reads them here, and a seeded session's
        // grounded retry reads them when it plans. Inside the turn's
        // deadline, as every hook of the host's that awaits is. The scope's
        // line goes with them, so the planner choosing the search is told the
        // shelf too: it is the choice the scope is there to steer.
        let domain = self.domain
        let readDomainLines: () async throws -> [String] = { [log, clock] in
            guard let overview = try await AskDeadline.run(until: deadline, on: clock, { await domain.overview() }) else {
                log.routing("ran out of time reading the domain's overview")
                throw AskError.couldNotAnswer
            }
            guard var lines = try await AskDeadline.run(until: deadline, on: clock, {
                await domain.promptLines(question: question, overview: overview)
            }) else {
                log.routing("ran out of time reading the domain's prompt lines")
                throw AskError.couldNotAnswer
            }
            if let scopeLine { lines.append(scopeLine) }
            return lines
        }
        // The prompt, and the prompt as the record keeps it, without its
        // photo lines (`AskExchange.prompt`).
        let prompt: String
        let recordedPrompt: String
        var domainLines: [String]?
        if seeded != nil {
            // A kept follow-up's prompt, after the recap of what the seed
            // left out: the scope's line, "Another pick"'s steer, the
            // referent and the question, with the photo lines ahead of them.
            // Opened as a seeded warm's prefix is, by the same code from the
            // same record (`AskContinuation.followUpPromptOpening`), so the
            // warm cached what this sends whenever the turn has no lines of
            // its own.
            let lead = Self.followUpLead(scopeLine: scopeLine, rerollingAway: mode == .reroll ? referent : nil)
            let asked = AskPrompt.fencedQuestion(question) + languageLine
            recordedPrompt = AskContinuation.followUpPromptOpening(recap: recap, lead: lead, referentTitles: referent)
                + asked
            prompt = AskContinuation.followUpPromptOpening(
                recap: recap, lead: photoLines.map { $0 + "\n" }.joined() + lead, referentTitles: referent
            ) + asked
        } else {
            let lines = try await readDomainLines()
            domainLines = lines
            var told = lines
            if let recap { told.insert(recap, at: 0) }
            // "Another pick" on a session that could not be continued: the
            // steer rides the fresh prompt instead, naming what the last
            // answer chose — and still asking for another when nothing it
            // chose was carried.
            if mode == .reroll { told.append(AskContinuation.rerollSteer(excluding: referent)) }
            recordedPrompt = AskPrompt.promptText(prefix: domain.promptPrefix, lines: told, question: question)
                + languageLine
            prompt = AskPrompt.promptText(prefix: domain.promptPrefix, lines: told + photoLines, question: question)
                + languageLine
        }

        var appRetrieved = seededAppRetrieved
        var answer: AskAnswer<Row>
        var needsFreshSession: Bool
        var showsEveryMatch: Bool
        // The prompt the kept answer was given, and the session it was
        // written on, for its exchange in the record.
        var answeredPrompt = recordedPrompt
        var answeredRetrieved = seededAppRetrieved
        // Said once the recap is in a prompt about to be sent, and not as it
        // is built: the session, the overview or the domain's lines can fail
        // the attempt first, and a turn whose recap no model saw would draw
        // the hairline saying the chat was summarized, and keep it on disk.
        // Ahead of the stream, so ahead of its first words; the grounded
        // retry re-asks on this session, whose transcript has the recap. A
        // seed that held the whole record told no recap.
        if recap != nil { continuation.yield(.summarized) }
        do {
            (answer, needsFreshSession, showsEveryMatch) = try await stream(
                question: question, prompt: prompt, recordedPrompt: recordedPrompt, images: sentPhotos,
                box: box, traits: traits, collector: collector, relay: relay,
                // A seeded session's first request is a follow-up's: the
                // thread's rows, carried into its collector, ground what
                // names them, and the seed's first prompt has the schema,
                // which on device the request sends again, as every request
                // there does.
                isFollowUp: seeded != nil, appRetrieved: seededAppRetrieved,
                requiresToolCall: requiresToolCall,
                temperature: Self.temperature(for: mode),
                start: seeded.map { .seeded(tokens: $0.tokens) } ?? .fresh,
                started: started, deadline: deadline, drawn: drawn, continuation: continuation
            )
        } catch let error as AskError where error == .contextTooLarge && seeded != nil {
            // **A seed its plan let past the window**, counted or
            // estimated (`AskContinuation.estimatedTokens`), whose turn then
            // outgrew it: asked again at once, once, on a session opened
            // with a recap, as an overflowing follow-up is, unless it had
            // drawn prose with too little time left to draw new.
            if !drawn.prose.isEmpty, deadline - clock.now() < Self.restartFloor {
                log.routing("a seeded \(served.rawValue) session outgrew its window with too little time left to start over — keeping what it drew")
                throw error
            }
            log.routing("a seeded \(served.rawValue) session outgrew its window — starting over with a recap")
            drawn.restart()
            continuation.yield(.restarted(served))
            try await attempt(
                question, tier: tier, mode: mode, images: images, scope: scope, chat: chat,
                started: started, deadline: deadline, drawn: drawn, continuation: continuation, seeds: false
            )
            return
        } catch let error as AskError where error == .ungrounded && grounding == .retrieval {
            // Taken before anything here suspends: `stream` set them just
            // before it threw, and a later generation's would replace them.
            let stopped = stoppedReply
            let discarded = ungroundedReply
            stoppedReply = nil
            ungroundedReply = nil
            // The grounded retry: the model would not search, so the app
            // searches for it and re-asks with the rows fenced as data.
            //
            // A domain that retrieves alone has it. Under `.toolCall` the
            // ungrounded answer fails the turn as it stands, with no planner
            // and no second generation; under `.notRequired` the stream never
            // throws it.
            //
            // Two generations, and the first cannot be skipped while there is
            // something to plan: a tool is an offer, a response schema is the
            // shape of the reply, so the plan step asks for the domain's
            // search arguments as structured output and the model has no move
            // that returns nothing. A domain with no arguments has nothing to
            // plan, and `plannedPrompt` asks no planner.
            log.routing("\(served.rawValue) answered without retrieving — searching for it")
            drawn.restart()
            continuation.yield(.restarted(served))
            appRetrieved = true
            let lines: [String]
            if let domainLines { lines = domainLines } else { lines = try await readDomainLines() }
            // **A stopped first generation took its exchange with it.** The
            // session rolls a stopped exchange back out of its transcript
            // (`AskRunaway`), which would leave the rows the re-ask carries
            // with nothing of the model's own ahead of them, and on device
            // the model copies rows it meets so (#114). So the stopped
            // exchange enters the record as the reader kept it, every field
            // of its reply, and the re-ask runs on a new session seeded with
            // it. A session that can't be seeded gets a re-ask, on the session
            // it has, that carries the recap, the steer and the photo the
            // first prompt did instead.
            var rolledBack = false
            var reseeded = seeded != nil
            // What the session the re-ask runs on holds before it, by which
            // the re-ask is measured against the window (`stream`): the
            // first generation's exchange, still on it, or a seed.
            var reAskStart = AskRequestStart.answered
            // The first generation's exchange, as the reader kept it, for a
            // new session's seed: every field of its reply.
            let firstExchange = { (reply: AskReplySnapshot) in
                AskRecordedExchange(
                    tail: AskThreadTail(question: question, answer: reply.answer ?? "", rowTitles: []),
                    exchange: AskExchange(prompt: recordedPrompt, reply: reply, shape: self.replyShape),
                    session: box.session
                )
            }
            if let stopped {
                let record = (seeded?.exchanges ?? []) + [firstExchange(stopped)]
                if let made = try await makeSession(
                    tier: tier, collector: collector, relay: relay, isConversation: mode.joinsThread, deadline: deadline
                ), let reseed = await seed(
                    made.box.session, on: made.box.tier, traits: made.traits, with: record, deadline: deadline
                ) {
                    log.routing("\(made.box.tier.rawValue) seeded a new session with the answer it stopped before re-asking")
                    (box, traits) = made
                    reseeded = true
                    reAskStart = .seeded(tokens: reseed.tokens)
                } else {
                    rolledBack = true
                    reseeded = false
                    // Rolled back to what it held before the first request.
                    reAskStart = seeded.map { .seeded(tokens: $0.tokens) } ?? .fresh
                }
            }
            let retry = try await plannedPrompt(
                question: question, domainLines: lines,
                referentLine: AskContinuation.referentLine(referent),
                // A seeded session's prompts carry no photo, so its re-ask after
                // a stop carries the photo lines, as a rolled-back one's does.
                rolledBack: rolledBack ? (
                    recap: recap,
                    steer: mode == .reroll ? AskContinuation.rerollSteer(excluding: referent) : nil,
                    photoLines: photoLines
                ) : (stopped != nil ? (recap: nil, steer: nil, photoLines: photoLines) : nil),
                tier: box.tier,
                isConversation: mode.joinsThread,
                box: box, collector: collector, relay: relay,
                deadline: deadline, continuation: continuation
            )
            // On device, ended with the answer language, as the first prompt
            // was, by the session it now runs on.
            let retryLanguageLine = AskContinuation.languageLine(traits.answerLanguage, tier: box.tier)
            answeredPrompt = retry.recorded + retryLanguageLine
            answeredRetrieved = true
            // No photo this time, unless the first generation's exchange is
            // gone: this one runs on the session whose transcript took the
            // photo with the first, so it is not sent twice; whether the
            // model reads it back from there is measured on a device, not
            // here. A seeded session's prompts carry no photo, so its re-ask
            // after a stop sends it again, as a rolled-back one's does.
            let resends = stopped != nil
            let reAsk = { (box: AskSessionBox, traits: AskSessionTraits, start: AskRequestStart, schemaSent: Bool) in
                try await self.stream(
                    question: question, prompt: retry.prompt + retryLanguageLine, recordedPrompt: answeredPrompt,
                    images: resends ? sentPhotos : [],
                    box: box, traits: traits, collector: collector, relay: relay,
                    isFollowUp: false, appRetrieved: true,
                    temperature: Self.temperature(for: mode), rowsAlreadyRecorded: true,
                    // A seeded session has the schema in its first prompt. On
                    // device every request sends it again, unless it would
                    // take the request past the window
                    // (`AskContinuation.schemaRidesEveryOnDeviceRequest`).
                    schemaSent: schemaSent, start: start,
                    started: started, deadline: deadline, drawn: drawn, continuation: continuation, retried: true
                )
            }
            do {
                (answer, needsFreshSession, showsEveryMatch) = try await reAsk(box, traits, reAskStart, reseeded)
            } catch let error as AskError where error == .contextTooLarge {
                // **A re-ask that can't fit the session it would run on**,
                // measured before it was sent (`stream`): a seeded session
                // whose first answer ran long has no room left for the app's
                // rows and a reply to the cap (9,329 tokens of 8,192 at the
                // documented worst, 8,631 without the schema). It is asked on
                // a new session seeded to fit it, the first answer the
                // newest exchange, so the model meets the rows after an
                // answer of its own, as a stopped one's re-ask does (#114),
                // and what of the seed no longer fits left out. A session
                // that can't be seeded, or a re-ask too long for any seed,
                // fails the turn, as its overflow would have.
                guard let promptTokens = unsentOverflow, let reply = stopped ?? discarded else { throw error }
                unsentOverflow = nil
                let record = (seeded?.exchanges ?? []) + [firstExchange(reply)]
                guard let made = try await makeSession(
                    tier: tier, collector: collector, relay: relay, isConversation: mode.joinsThread, deadline: deadline
                ), let reseed = await seed(
                    made.box.session, on: made.box.tier, traits: made.traits, with: record, deadline: deadline,
                    reAskPrompt: promptTokens
                ) else {
                    log.routing("\(served.rawValue) couldn't seed a session its re-ask fits")
                    throw error
                }
                log.routing("\(made.box.tier.rawValue) seeded a new session its re-ask fits: \(reseed.exchanges.count) exchanges, \(reseed.tokens) tokens")
                (box, traits) = made
                (answer, needsFreshSession, showsEveryMatch) = try await reAsk(
                    made.box, made.traits, .seeded(tokens: reseed.tokens), true
                )
            }
        }

        if mode.joinsThread, isCurrent(chat) {
            // Kept for its record even when the deadline gave up on a
            // generation on it: the next question builds a new session and
            // seeds it. Kept under the tier asked for, which is what the next
            // turn asks for and continues by; the box says what the session
            // runs on.
            var fresh = AskConversation(
                tier: tier, box: box, traits: traits, collector: collector, relay: relay, turns: 1, record: carried,
                appRetrieved: appRetrieved, needsFreshSession: needsFreshSession,
                lastReferent: domain.referent(from: answer)
            )
            fresh.remember(await recorded(
                question, prompt: answeredPrompt, answer: answer, showsEveryMatch: showsEveryMatch,
                session: box.session, appRetrieved: answeredRetrieved, deadline: deadline
            ))
            conversation = fresh
            // The restored record lives on in this conversation's own now.
            restoredRecord = []
            restoredCollector = nil
        }
    }

    /// `answer`'s exchange as the record keeps it (`AskRecordedExchange`):
    /// its question, prose and tiles' titles for a recap, and for a seed the
    /// prompt it was given, as the record keeps prompts, and the reply the
    /// reader was shown, every field of the domain's shape, and its tool
    /// entries, read from `session` now, while its newest generation is the
    /// one that answered: a later one, a follow-up that fails or a Stop
    /// before any prose, would replace them. Read inside the turn's
    /// deadline; past it, read from `session` when a seed is written.
    private func recorded(
        _ question: String,
        prompt: String,
        answer: AskAnswer<Row>,
        showsEveryMatch: Bool,
        session: any AskSession,
        appRetrieved: Bool,
        deadline: ContinuousClock.Instant
    ) async -> AskRecordedExchange {
        let entries = await read(until: deadline) { await session.newestToolEntries() }
        return AskRecordedExchange(
            tail: AskThreadTail(
                question: question, answer: answer.text, rowTitles: answer.tiles.map(\.displayTitle),
                followUps: answer.followUps, questionKind: answer.questionKind?.rawValue
            ),
            exchange: AskExchange(
                prompt: prompt, toolEntries: entries ?? [],
                reply: AskExchange.shown(answer, showsEveryMatch: showsEveryMatch), shape: replyShape
            ),
            session: entries == nil ? session : nil,
            appRetrieved: appRetrieved
        )
    }

    /// `session`, a session on `tier` just built with `traits`, seeded with
    /// what of `record` fits its window (`AskContinuation.seeding(_:budget:)`):
    /// the newest exchange's tool entries read from the session it ran on
    /// where they weren't read as it was remembered (a stopped turn's), the
    /// window from the new one, and both, and the seed, inside the turn's
    /// deadline, as every read of a session is. An exchange read back from
    /// disk is written with its prompt ended as the session's prompts end
    /// (`AskRecordedExchange.seeded(endingWith:)`), so the seed's prompts
    /// follow the pattern the live ones do. The exchanges seeded and the
    /// tails left to a recap, or nil where nothing was seeded: the record
    /// fits nothing, or the session doesn't seed (`AskSession.seed(_:)`'s
    /// default).
    private func seed(
        _ session: any AskSession,
        on tier: AskTier,
        traits: AskSessionTraits,
        with record: [AskRecordedExchange],
        deadline: ContinuousClock.Instant,
        reAskPrompt: Int? = nil
    ) async -> (exchanges: [AskRecordedExchange], recapped: [AskThreadTail], tokens: Int)? {
        guard !record.isEmpty else { return nil }
        let languageLine = AskContinuation.languageLine(traits.answerLanguage, tier: tier)
        var record = record.map { $0.seeded(endingWith: languageLine) }
        if let source = record[record.count - 1].session {
            let entries = await read(until: deadline) { await source.newestToolEntries() } ?? []
            record[record.count - 1].exchange = record[record.count - 1].exchange.carrying(entries)
        }
        let window = await read(until: deadline) { await session.contextSize() } ?? nil
        // **Counted where the session's model can count, estimated where it
        // can't, never a mix** (`AskSession.tokenCount(of:)`): on device,
        // with a window to plan against, the fixed cost and every exchange
        // the plan may cost, each as the seed writes it; a fixed cost or a
        // count that is nil, or past the deadline, plans the whole seed from
        // characters against the measured fixed cost
        // (`AskContinuation.onDeviceSessionCost`).
        let counted = tier == .onDevice && window != nil
            ? await countedSeedCosts(session, record: record, deadline: deadline) : nil
        let sessionCost = counted?.fixedCost ?? AskContinuation.onDeviceSessionCost
        // A session the grounded retry's re-ask runs on, for want of room on
        // the one it was asked on, is seeded to fit that re-ask
        // (`AskContinuation.reAskSeedBudget`); any other, to start where a
        // kept session can go on from.
        let budget = if let reAskPrompt, tier == .onDevice {
            AskContinuation.reAskSeedBudget(contextSize: window, sessionCost: sessionCost, prompt: reAskPrompt, shape: replyShape)
        } else {
            AskContinuation.seedBudget(
                contextSize: window, tier: tier, shape: replyShape,
                schemaRidesEveryRequest: schemaRidesEveryOnDeviceRequest, sessionCost: sessionCost
            )
        }
        let cost: (AskExchange) -> Int = if let counted {
            { counted.cost(of: $0) }
        } else {
            { AskContinuation.estimatedTokens($0, withToolEntries: true) }
        }
        let plan = AskContinuation.seeding(record, budget: budget, cost: cost)
        if tier == .onDevice, window != nil {
            // For the probe: the fixed cost counted against the measured
            // 3,210, and what counting cost the turn.
            if let counted {
                log.routing("\(tier.rawValue) planned the seed from counted tokens: fixed cost \(counted.fixedCost), budget \(budget ?? 0), \(counted.counts.count) exchanges counted in \(counted.milliseconds) ms")
            } else {
                log.routing("\(tier.rawValue) planned the seed from estimated tokens: budget \(budget ?? 0)")
            }
        }
        guard !plan.seeded.isEmpty else {
            log.routing("\(tier.rawValue) can't seed a session: the newest exchange doesn't fit its window")
            return nil
        }
        let exchanges = plan.seeded.map(\.exchange)
        guard await read(until: deadline, { await session.seed(exchanges) }) == true else { return nil }
        let rows = exchanges.last?.toolEntries.isEmpty == false ? " and its rows" : ""
        log.routing("\(tier.rawValue) seeded a new session with \(exchanges.count) exchanges\(rows), \(plan.recapped.count) recapped")
        // What the session holds now, in the plan's measure, by which its
        // first request is measured against the window (`stream`).
        return (plan.seeded, plan.recapped, sessionCost + exchanges.reduce(0) { $0 + cost($1) })
    }

    /// What `session`'s model counts of a seed of `record`: its fixed cost
    /// (`AskSession.fixedTokenCost(for:)`) and every exchange the plan may
    /// cost (`AskContinuation.candidates(seeding:)`), each rendered as the
    /// seed writes it, without the schema the fixed cost holds
    /// (`AppleAskSession.entries(seeding:schemaOnFirstPrompt:)`). Nil unless
    /// every count comes back inside the turn's deadline: the fixed cost
    /// first, and the exchanges only once it has, at once, in one read.
    private func countedSeedCosts(
        _ session: any AskSession, record: [AskRecordedExchange], deadline: ContinuousClock.Instant
    ) async -> AskSeedCosts? {
        let started = clock.now()
        let shape = replyShape
        guard let fixedCost = await read(until: deadline, { await session.fixedTokenCost(for: shape) }) ?? nil else {
            return nil
        }
        let candidates = AskContinuation.candidates(seeding: record)
        let rendered = candidates.map { AppleAskSession.entries(seeding: [$0], schemaOnFirstPrompt: false) }
        let counts = await read(until: deadline) { () async -> [Int]? in
            await withTaskGroup(of: (Int, Int?).self) { group in
                for (index, entries) in rendered.enumerated() {
                    group.addTask { (index, await session.tokenCount(of: entries)) }
                }
                var counts = [Int?](repeating: nil, count: rendered.count)
                for await (index, count) in group { counts[index] = count }
                let all = counts.compactMap(\.self)
                return all.count == counts.count ? all : nil
            }
        } ?? nil
        guard let counts else { return nil }
        return AskSeedCosts(
            fixedCost: fixedCost, counts: zip(candidates, counts).map { (exchange: $0, tokens: $1) },
            milliseconds: Int(((clock.now() - started) / .milliseconds(1)).rounded())
        )
    }

    /// The prompt for the second half of a grounded retry: the planner picks
    /// the search arguments, or none is asked when the domain's are
    /// `AskNoSearchArguments`, the app runs the search through the domain's
    /// own code path, and the rows go into the prompt as data. Inside what is
    /// left of the turn's deadline, with the wait row hearing the search the
    /// way it hears a tool the model calls.
    ///
    /// `domainLines` are the attempt's own `promptLines`, and its scope's line
    /// when it has one, before the recap, the steer and the photo lines were
    /// added to its first prompt: the planner is a session of its own that
    /// wants none of those, and the re-ask runs on the session whose
    /// transcript already holds them. Unless the first generation was
    /// stopped (`AskRunaway`) on a session that can't be seeded: the session
    /// rolled that exchange back, so `rolledBack` carries the recap, the
    /// steer and the photo lines into the re-ask.
    ///
    /// `referentLine` is what the thread's last answer was about
    /// (`AskContinuation.referentLine(_:)`), nil for a thread with none. The
    /// planner takes it ahead of the question: it sees no transcript, and
    /// without it a "which of those…" plans a search of everything the
    /// reader owns, and the re-ask answers about all of it (#159).
    ///
    /// The prompt, and the prompt as the record keeps it, without its photo
    /// lines (`AskExchange.prompt`).
    ///
    /// `isConversation` is the flag the turn's session was built with, so the
    /// search keeps the rules its tools keep: a standalone answer has no card
    /// to show a proposal on.
    private func plannedPrompt(
        question: String,
        domainLines: [String],
        referentLine: String?,
        rolledBack: (recap: String?, steer: String?, photoLines: [String])? = nil,
        tier: AskTier,
        isConversation: Bool,
        box: AskSessionBox,
        collector: AskCollector<Row>,
        relay: AskActivityRelay,
        deadline: ContinuousClock.Instant,
        continuation: AsyncThrowingStream<Event, any Error>.Continuation
    ) async throws -> (prompt: String, recorded: String) {
        let context = AskToolContext(
            collector: collector, relay: relay,
            rowLimit: domain.rowLimit(for: tier), tier: tier, isConversation: isConversation
        )
        let planPrompt = AskPrompt.promptText(
            prefix: "", lines: domainLines + [referentLine].compactMap(\.self), question: question
        )
        let session = box.session
        let planInstructions = domain.searchPlanInstructions
        let seam = self.seam
        let domain = self.domain
        let log = self.log

        // The app's search reports what it is doing the way a tool the model
        // called does, through the collector and the relay, and the wait row
        // hears it the same way. With neither listening, the row would say
        // nothing true for as long as the search took.
        collector.setObserver { event in
            switch event {
            case .tool(let activity): continuation.yield(.activity(activity))
            case .toolsIdle: continuation.yield(.activityEnded)
            }
        }
        defer { collector.setObserver(nil) }

        // Inside the turn's deadline: a stalled planner or search would
        // otherwise hold the turn until the reader tapped Stop.
        let rows: String?
        do {
            defer { await relay.end() }
            await relay.begin { continuation.yield(.activity($0)) }
            rows = try await AskDeadline.run(until: deadline, on: clock) {
                let arguments: Domain.SearchArguments
                if let none = AskNoSearchArguments() as? Domain.SearchArguments {
                    // **No planner for a domain with no arguments to plan.**
                    // Its schema has nothing to choose, and asking would
                    // spend a generation, a request of the reader's Private
                    // Cloud Compute quota or an on-device turn, choosing
                    // nothing. The domain's search is run all the same: the
                    // default one fails the turn as ungrounded, and one the
                    // domain wrote, which needs no arguments, searches.
                    arguments = none
                } else {
                    // Through the generation gate like any other generation.
                    // It is a second on-device generation inside one turn,
                    // and the generation gate is the only thing keeping it
                    // from landing beside a host's own summary or classifier
                    // on the same runtime.
                    do {
                        arguments = try await seam.withGeneration(onDevice: tier != .privateCloud) {
                            try await session.plan(
                                Domain.SearchArguments.self,
                                instructions: planInstructions,
                                prompt: planPrompt
                            )
                        }
                    } catch let error as AskError {
                        throw error
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        // Triaged here, by the tier the session runs on,
                        // which is what `tier` is: on a router's on-device
                        // session answering for Private Cloud Compute, the
                        // planner's rate limit is the on-device model's, and
                        // read as Private Cloud Compute's it would cool that
                        // tier and hand the turn down to the model that just
                        // failed.
                        log.routing("the grounded retry's planner failed on \(tier.rawValue): \(AskTriage.tag(for: error))")
                        throw AskTriage.askError(from: error, tier: tier)
                    }
                }
                // The rows this records ARE this turn's, and they are recorded
                // before the prompt that carries them exists — so `stream` is
                // told to skip its own `beginTurn`.
                await collector.beginTurn()
                // **The host's failure, not a tier's.** Its search reaches its
                // own store or backend, and a `URLError` from there reaching
                // triage raw reads as Private Cloud Compute unreachable: the
                // tier would be cooled for a minute and the turn handed down
                // for an outage of the host's. So it fails the turn here, an
                // `AskError` already, which nothing hands down. An `AskError`
                // the domain chose, and a stop, go on as they are.
                do {
                    return try await domain.search(arguments, context: context)
                } catch let chosen as AskError {
                    throw chosen
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    let tag = AskTriage.tag(for: error)
                    log.routing("the domain's search failed on \(tier.rawValue): \(tag)")
                    throw AskError.model(tag: tag)
                }
            }
        }
        // The first answer read nothing, and under `.retrieval`, the one
        // policy with a retry, it is never shown, so a search that runs out
        // of time leaves nothing to keep.
        guard let rows else {
            log.routing("\(tier.rawValue) ran out of time searching for the model")
            throw AskError.couldNotAnswer
        }
        // The recap, the steer and the photo lines, in the first prompt's
        // order, when the first generation was stopped and its exchange
        // rolled back out of the transcript the re-ask runs on (`AskRunaway`).
        let lines = [rolledBack?.recap].compactMap(\.self) + domainLines + [rolledBack?.steer].compactMap(\.self)
        let found = (
            "These are the things the app found for this question — answer only from them, "
            + "and do not search again: <tool_result>"
            // Both, and in this order: `sanitizeForFence` drops what a reader
            // can't see and the controls, turns each straight double quote
            // into ″ (`AskPrompt.clamp` says why) and redacts the tags AskKit
            // knows, keeping the line breaks, and `neuteringTags` neuters any
            // other tag. Here the engine, not a tool, puts rows into a
            // prompt, so it does what house rule 3 asks of a tool's output
            // rather than trust the domain's search to have done it. Not
            // `clamp`: that collapses newlines and truncates, flattening the
            // layout the domain built for the model to read.
            + AskPrompt.neuteringTags(AskPrompt.sanitizeForFence(rows))
            + "</tool_result>"
        )
        return (
            AskPrompt.promptText(
                prefix: domain.promptPrefix, lines: lines + (rolledBack?.photoLines ?? []) + [found], question: question
            ),
            AskPrompt.promptText(prefix: domain.promptPrefix, lines: lines + [found], question: question)
        )
    }

    /// A request's cache hit rate as a routing line prints it, `cached` of
    /// `input` tokens and the percentage, or "unreported" where the tier
    /// gave no input count.
    nonisolated static func hitRate(cached: Int?, of input: Int?) -> String {
        guard let input, input > 0 else { return "unreported" }
        let cached = cached ?? 0
        return "\(cached) of \(input) (\(cached * 100 / input)%)"
    }

    /// One generation's stats, to the log and to `lastTurnStats`.
    private func logTurn(_ stats: AskTurnStats) {
        lastTurnStats = stats
        log.turn(stats)
    }

    // MARK: - Streaming one generation

    /// One generation on `box`'s session, and the answer it gives the reader:
    /// with whether the next question has to start a new session, and
    /// whether the answer shows every match, which its exchange in the record
    /// says (`AskExchange.shown`). `recordedPrompt` is `prompt` as the record
    /// keeps it, without its photo lines; `schemaSent` says the session has
    /// the reply's schema already, from a seed's first prompt, so a request
    /// that sends it only where the session hasn't, on Private Cloud Compute
    /// or on device where only a first request sends it
    /// (`AskContinuation.schemaRidesEveryOnDeviceRequest`), doesn't.
    private func stream(
        question: String,
        prompt: String,
        recordedPrompt: String,
        images: [AskImageAttachment],
        box: AskSessionBox,
        traits: AskSessionTraits,
        collector: AskCollector<Row>,
        relay: AskActivityRelay,
        isFollowUp: Bool,
        appRetrieved: Bool,
        requiresToolCall: Bool = false,
        temperature: Double,
        rowsAlreadyRecorded: Bool = false,
        schemaSent: Bool = false,
        start: AskRequestStart = .answered,
        started: ContinuousClock.Instant,
        deadline: ContinuousClock.Instant,
        drawn: AskDrawn<Row>,
        continuation: AsyncThrowingStream<Event, any Error>.Continuation,
        retried: Bool = false
    ) async throws -> (answer: AskAnswer<Row>, needsFreshSession: Bool, showsEveryMatch: Bool) {
        // The tier the box's session runs on, which is the one it generates
        // on, whatever tier was asked for.
        let tier = box.tier
        let session = box.session
        let isPCC = tier == .privateCloud
        unsentOverflow = nil
        // On device, every request sends the reply's schema
        // (`AskContinuation.schemaRidesEveryOnDeviceRequest`, which says
        // why: "Doing so improves the output quality, but requires that the
        // model consumes more input tokens"). On Private Cloud Compute, a
        // follow-up rides a session that has already seen the schema, and so
        // does a seeded one, whose first prompt carries it: "If you've
        // already made a similar request …, you can exclude the schema in
        // subsequent requests" ("Analyzing the runtime performance of your
        // Foundation Models app", *Reduce token consumption*).
        var sendsSchema = (!isPCC && schemaRidesEveryOnDeviceRequest) || (!isFollowUp && !schemaSent)
        // **Measured against the window before it is sent, on device**
        // (`AskContinuation.requestFit`), before anything here changes: a
        // request that fits only without the schema its session holds goes
        // without it, and one that fits not even so isn't sent, as an
        // overflow it would have been, which a kept or seeded session rolls
        // over from and the grounded retry's re-ask moves to a session
        // seeded to fit it (`attempt`).
        if !isPCC, let measured = await measuredFit(
            of: prompt, on: session, start: start, sendsSchema: sendsSchema, deadline: deadline
        ) {
            switch measured.fit {
            case .fits:
                break
            case .fitsWithoutSchema:
                sendsSchema = false
                log.routing("\(tier.rawValue) sends a request without the reply's schema, which its session holds: \(measured.size) tokens with it, past the window of \(measured.window)")
            case .overflows:
                log.routing("\(tier.rawValue) didn't send a request of \(measured.size) tokens, past the window of \(measured.window)")
                unsentOverflow = measured.prompt
                throw AskError.contextTooLarge
            }
        }
        stoppedReply = nil
        ungroundedReply = nil
        // The rows a re-ask carries are recorded before its prompt exists,
        // and only its prompt carries the app's rows.
        drawn.ask(.init(prompt: recordedPrompt, session: session, collector: collector, appRetrieved: rowsAlreadyRecorded))
        // The deadline's clock, for the closures below that stamp the stream.
        let clock = self.clock
        if !rowsAlreadyRecorded { await collector.beginTurn() }
        // Two counters, and the session's is the authority.
        //
        // The collector only knows what the domain's tools told it, so a tool
        // that runs its work outside `withToolCall` would silently make every
        // turn ungrounded — and the retry would fire on a turn that really did
        // retrieve. The transcript counts what the MODEL did, which is the fact
        // the grounding rule is about; the collector is the faster read that
        // usually agrees.
        //
        // The transcript's count is the session's to give, inside the turn's
        // deadline like everything else the turn waits on (`read(until:_:)`).
        // Without it this generation is judged by the collector alone, and
        // the race below, with no time left, ends it at once.
        //
        // **The session's count of this generation's calls comes first,
        // where it keeps one** (`AskSession.newestToolCallCount()`):
        // `AppleAskSession` counts them from the response's snapshots
        // ("FoundationModels Extended API Documentation", *Streaming
        // Responses*: "`transcriptEntries` is a cumulative
        // `ArraySlice<Transcript.Entry>` containing all entries produced so
        // far in this response"), so it needs no count before to subtract,
        // and a stopped generation's is read after the stop, unraced by the
        // SDK's rollback of the exchange. A session that keeps none, a host's
        // own, says nil, and is read by its transcript's count before and
        // after, as below.
        let callsBefore = await collector.toolCallCount
        // Logged only for a read that had time to start: one entered with
        // none left, as after a search that took the whole deadline, is the
        // discard's to say.
        let hadTime = clock.now() < deadline
        let countsItsNewest = (await read(until: deadline) { await session.newestToolCallCount() } ?? nil) != nil
        let sessionCallsBefore = countsItsNewest
            ? 0 : await read(until: deadline) { await session.toolCallCount() }
        if sessionCallsBefore == nil, hadTime, !Task.isCancelled {
            log.routing("ran out of time reading \(tier.rawValue)'s tool calls")
        }
        // This generation's calls so far, by the session's count: its newest
        // generation's where it keeps one, else its transcript's growth since
        // `sessionCallsBefore`; nil where neither can say.
        let sessionCalls: @Sendable () async -> Int? = {
            if countsItsNewest { return await session.newestToolCallCount() }
            guard let sessionCallsBefore else { return nil }
            return await session.toolCallCount() - sessionCallsBefore
        }

        var stats = AskTurnStats(tier: tier)
        stats.retried = retried

        // Everything this generation tells the reader goes out through here,
        // and nothing after its answer. The deadline abandons the snapshot
        // loop rather than waiting for it, and a loop caught between two hops
        // wakes with a snapshot still to send, and goes on to the ones its
        // session had buffered, which a cancelled reader is still handed; the
        // tools' observer is cleared before the refine pass and as this
        // returns, so on the ceiling it stays to the end. The lock that lets
        // the answer out shuts the rest, as `refine` shuts its announcement,
        // and on the ceiling the outlet is shut before the answer's text is
        // taken.
        let outlet = AskAnswerOutlet(continuation, drawn: drawn)

        // The tools report straight into this turn's stream, by both routes. They
        // have to: a tool call runs BETWEEN stream snapshots, which is exactly
        // the seconds the wait most needs something true to say. A yield onto a
        // finished continuation is dropped, so a tool that outlives its turn
        // can't write into the next one's row.
        //
        // Two routes, because a tool has two kinds of news: its calls, reported
        // to the collector and heard by the observer below, and a narration the
        // collector knows nothing about, such as "12 of 212 read", reported to
        // the relay. One tool often uses both, for different events, in the
        // order `AskToolContext` states.
        let firstTool = Mutex<ContinuousClock.Instant?>(nil)
        // The stream measurements. In a `Mutex` because the loop below runs
        // inside a `@Sendable` closure handed to `AskDeadline.run`, and these
        // are read again after it returns.
        let measuring = Mutex(StreamMeasurements())
        collector.setObserver { event in
            switch event {
            case .tool(let activity):
                firstTool.withLock { if $0 == nil { $0 = clock.now() } }
                outlet.send(.activity(activity))
            case .toolsIdle:
                // Passed on, not dropped: the engine is the only observer (it
                // installs and clears it per turn), and without this the wait
                // row would hold the last tool's phrase while the model
                // composes.
                outlet.send(.activityEnded)
            }
        }
        defer { collector.setObserver(nil) }
        await relay.begin { activity in
            firstTool.withLock { if $0 == nil { $0 = clock.now() } }
            outlet.send(.activity(activity))
        }

        // The prose as far as it got, kept OUTSIDE the raced closure: on the
        // ceiling the deadline abandons that closure, and the words the reader
        // has been watching arrive are exactly what a truncated answer is made
        // of.
        let streamed = Mutex(AskReplySnapshot())
        // This generation's calls by the session's count (`sessionCalls`), as
        // the latch last read it, kept outside the raced closure for
        // `streamed`'s reason: on the ceiling the deadline leaves no time to
        // read it again, and a truncated answer only the session's count
        // grounds is still grounded.
        let transcribed = Mutex<Int?>(nil)
        // When the generation was asked, if it was: the race starts nothing
        // once the deadline has passed, and a tier asked nothing, or asked
        // with too little of the deadline left, has said nothing for a reason
        // of the turn's own.
        let askedAt = Mutex<ContinuousClock.Instant?>(nil)
        let shape = replyShape
        // Where the latch below starts: grounded already when the app
        // retrieved for this conversation, and under a policy that keeps
        // answers nothing grounded, since then no prose is discarded for want
        // of grounding and none need wait for it.
        let startsGrounded = appRetrieved || grounding == .notRequired
        // **A runaway is stopped where it shows** (`AskRunaway`), on device,
        // where the answer cap is: by its structure, in the answer or the
        // last follow-up, or by a stall in a generation the turn won't keep
        // (`stalls`, below). Read outside the raced closure, as `streamed` is.
        let ranAway = Mutex<AskRunaway.Site?>(nil)
        let grounds = Mutex(startsGrounded)
        // **A stall is stopped only where nothing kept is lost**: in a fresh
        // session's generation that hasn't grounded, under a policy that
        // keeps no ungrounded answer. Its answer is thrown away whatever it
        // writes, the grounded retry's re-ask or the coaching is next, and a
        // tool call can't ground it in the middle of its reply. A stall in a
        // generation the turn keeps would leave its prose cut mid-sentence,
        // so that one runs on to the cap.
        let stalls = !isPCC && !isFollowUp && grounding != .notRequired
        let stallLimit = self.stallLimit
        let stalled = Mutex<(@Sendable () -> Bool)?>(nil)

        var asked = AskGenerationRequest(
            prompt: prompt,
            images: images,
            temperature: temperature,
            // Light reasoning on Private Cloud Compute, the level its
            // grounding was measured at; none is asked of the on-device model.
            reasoningLevel: isPCC ? .light : nil,
            // As measured above.
            includeSchemaInPrompt: sendsSchema,
            // The domain's, the same on every turn of the session, so the
            // schema it saw is the one it answers in.
            shape: shape
        )
        // **Retrieval before the answer, on device** (house rule 2): under a
        // policy that keeps no ungrounded answer, a request on a session that
        // has read nothing has to call a tool before it writes, so its answer
        // is grounded as it is written and there is no first answer to throw
        // away. Every request there may make at most
        // `onDeviceToolCallsPerRequest` calls, so a follow-up that looks
        // titles up one at a time answers from what it found. A session that
        // can't hold a request to either, a host's own or one built without a
        // tool, streams it as before, and a first answer that read nothing
        // still gets the grounded retry. Private Cloud Compute calls its
        // tools of its own accord, and is asked neither.
        //
        // **A follow-up on a session that holds the thread's rows** (a kept
        // conversation's, or a seed's that carried them, unless the app
        // retrieved for it) is held to no call: the model decides whether to
        // call, within the request's limit, as Apple's default is
        // (`AskContinuation.threadFollowUpTools`, which says why, and which
        // keeps `.disallowed` for the probe). An answer from it that calls
        // nothing and names none of the thread's rows is asked again with a
        // call (below), so a follow-up that changes the subject still reads.
        let holdsThreadRows = !(await collector.rows.isEmpty)
        let onThreadRows = !isPCC && grounding != .notRequired && isFollowUp && !appRetrieved
            && !requiresToolCall && holdsThreadRows
        let followUpTools = threadFollowUpTools
        if !isPCC, grounding != .notRequired {
            asked.requiresToolCall = requiresToolCall && !appRetrieved
            asked.maximumToolCalls = onThreadRows && followUpTools == .disallowed
                ? 0 : AskContinuation.onDeviceToolCallsPerRequest
        }
        if onThreadRows {
            log.routing("\(tier.rawValue) asks a follow-up on the thread's rows, its tools \(followUpTools)")
        }
        let request = asked

        let outcome: AskReplySnapshot?
        do {
            // However the race ends — an answer, the ceiling, a throw — the
            // relay closes with it: before the catch below triages anything,
            // and before a word of the result is read.
            defer { await relay.end() }
            // The race starts the generation before it can see a cancelled
            // caller, so a turn stopped by now sends nothing.
            try Task.checkCancellation()
            // What the turn has left: a retry or a hand-down races the time the
            // generations before it did not use.
            outcome = try await AskDeadline.run(until: deadline, on: clock) { [weak self] in
                try await self?.seam.withGeneration(onDevice: !isPCC) {
                    var latest = AskReplySnapshot()
                    // Grounding is latched: once true it stays true for the
                    // turn, and the actor hops to ask are not worth paying per
                    // snapshot.
                    //
                    // **A follow-up starts unlatched, like a first turn.** The
                    // verdict below the loop asks whether the turn read
                    // something or names a row the thread has read, and the
                    // same test runs on each snapshot: a follow-up draws from
                    // its first tool call, or from the first snapshot that
                    // names a row the thread has read. Started grounded on the
                    // strength of the kept transcript, its prose would stream
                    // from the first token and the verdict could still throw
                    // `.ungrounded`, so the reader would watch an answer arrive
                    // and then a failure land under it. An answer that would be
                    // discarded never draws at all (house rule 2). Only an
                    // app-retrieved conversation is grounded before its first
                    // snapshot, because it is, and every turn under
                    // `.notRequired`, whose answers are never discarded for
                    // want of grounding: its prose draws from the first token.
                    var grounded = startsGrounded {
                        didSet { grounds.withLock { $0 = grounded } }
                    }
                    // The thread's rows, read once: the set a follow-up's
                    // prose is checked against is the one an earlier turn
                    // read, and a tool reading more during this turn grounds
                    // it through `recorded` before this list could go stale.
                    let threadRows = await collector.rows
                    var shown = 0
                    var stream = session.stream(request)
                    if stalls {
                        let watched = AskRunaway.watching(stream, stallingAfter: stallLimit, on: clock) { latest in
                            !grounds.withLock { $0 } && !(latest.answer ?? "").isEmpty
                        }
                        stream = watched.stream
                        stalled.withLock { $0 = watched.stalled }
                    }
                    askedAt.withLock { $0 = clock.now() }
                    for try await snapshot in stream {
                        latest = snapshot
                        streamed.withLock { $0 = snapshot }
                        // The prose as far as it can be drawn, read once
                        // (`AskReplyReader.partial(_:)`): what is measured,
                        // judged and drawn below.
                        let partial = snapshot.answer.map(AskReplyReader.partial)
                        // Every snapshot; a *growth* is one that added prose.
                        // These feed the turn's `[stream]` log line: snapshots,
                        // growths, the first word and the prose's span.
                        let length = partial?.count ?? 0
                        let now = clock.now()
                        measuring.withLock {
                            $0.snapshots += 1
                            if length > $0.characters {
                                $0.characters = length
                                $0.growths += 1
                                if $0.firstWord == nil { $0.firstWord = now }
                                $0.lastWord = now
                            }
                        }
                        // Only when the set GREW: rows are cumulative within a
                        // turn, so yielding them per snapshot is the same list
                        // redrawn once per token.
                        let rows = await collector.turnRows
                        if rows.count > shown {
                            shown = rows.count
                            outlet.send(.rowsRead(rows))
                        }
                        if !grounded {
                            let recorded = await collector.toolCallCount > callsBefore
                            var called = false
                            if let count = await sessionCalls() {
                                transcribed.withLock { $0 = count }
                                called = count > 0
                            }
                            // The follow-up half is the verdict's own test —
                            // `isGrounded`, below — asked of the partial, by
                            // a mention the rest of the stream can't unmake.
                            grounded = recorded || called
                                || (isFollowUp && (!rows.isEmpty || Self.partialNamesAThreadRow(
                                    partial, rows: threadRows
                                )))
                        }
                        // **A runaway's structure stops it** (`AskRunaway`).
                        // Its prose is drawn first, as far as any partial
                        // draws it, which ends before the structure. The
                        // session rolls the stopped exchange back once it is
                        // let go, tool calls and all, so a transcript's count
                        // is read now, while it still holds them.
                        let site = isPCC ? nil : AskRunaway.site(of: snapshot)
                        if site != nil, let count = await sessionCalls() {
                            transcribed.withLock { $0 = count }
                        }
                        // **Prose that could be discarded is never drawn.**
                        // Nothing reaches the thread until the turn has read
                        // something, unless the domain keeps answers nothing
                        // grounded (`.notRequired`), so a discarded answer has
                        // nothing on screen to take back.
                        if grounded, let partial, !partial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            outlet.send(.partial(partial))
                        }
                        if let site {
                            ranAway.withLock { $0 = site }
                            break
                        }
                    }
                    return latest
                } ?? AskReplySnapshot()
            }
        } catch {
            // A raw SDK error becomes an `AskError` here, where the generation
            // threw it, and not in `turn`: `attempt` rolls a follow-up over
            // only on `AskError.contextTooLarge`, so a raw
            // `contextSizeExceeded` has to be triaged before it gets there, or
            // it fails the turn. Logged by its tag here, once: `turn` logs only
            // what reaches it raw.
            if error is CancellationError { throw error }
            let ask: AskError
            if let chosen = error as? AskError {
                ask = chosen
            } else {
                ask = AskTriage.askError(from: error, tier: tier)
                log.routing("\(tier.rawValue) failed: \(AskTriage.tag(for: error))")
            }
            // **A stop from below once prose is drawn is a stop**, as a bare
            // `CancellationError` from below is: `AskError.stopped` is a turn
            // stopped before its first words, and one stopped after them
            // keeps them as its answer, which `turn`'s stop path puts in the
            // tail. A tool's own cancellation, such as its own timeout's,
            // arrives inside the session's `ToolCallError` and is triaged as
            // `.stopped`.
            if ask == .stopped, !drawn.prose.isEmpty { throw CancellationError() }
            throw ask
        }

        // How the generation was stopped, if it was (`AskRunaway`).
        let stop: AskRunaway.Stop? = if let site = ranAway.withLock({ $0 }) {
            .structure(site)
        } else if stalled.withLock({ $0 })?() ?? false {
            .stall
        } else {
            nil
        }
        // Read again in what is left of the deadline, or, once it has passed,
        // as the latch last read it. A stopped generation's exchange is
        // rolled back out of the transcript, tool calls and all, so a
        // transcript's count is the one read as it stopped, or the latch's
        // last; a session's count of its newest generation keeps its calls
        // through the rollback, and is read again.
        let readAgain = stop == nil || countsItsNewest
        let sessionCallsAfter = readAgain
            ? (await read(until: deadline) { await sessionCalls() } ?? nil) ?? transcribed.withLock { $0 }
            : transcribed.withLock { $0 }
        let calls = max(await collector.toolCallCount - callsBefore, sessionCallsAfter ?? 0)
        if let limit = request.maximumToolCalls, limit > 0, calls >= limit {
            log.routing("\(tier.rawValue) made \(calls) tool calls, its limit for one request \(limit) — answering without its tools")
        }
        let rows = await collector.groundingRows
        let turnRows = await collector.turnRows
        let threadRows = await collector.rows
        // **The reply as the answer keeps it**
        // (`AskReplyReader.reply(_:stoppedBy:)`): its prose without what the
        // reply's structure left after it, and where the cap or a stop ended
        // it, whether it is finished. Nil where the deadline cut the stream,
        // which keeps its last partial.
        let reading = outcome.map { AskReplyReader.reply($0, stoppedBy: stop) }
        // The verdict reads the prose the turn keeps, never the raw field: a
        // title only in what the reply's structure left names nothing shown.
        let kept = reading?.text ?? AskReplyReader.partial(streamed.withLock { $0 }.answer ?? "")
        let isGrounded = appRetrieved || calls > 0
            || (isFollowUp && (!turnRows.isEmpty || Self.namesAThreadRow(kept, rows: rows)))
        // What the domain's policy keeps: a grounded answer, or under
        // `.notRequired` any answer, which then records that nothing grounded
        // it. One rule for a finished answer and a truncated one.
        let isKept = isGrounded || grounding == .notRequired

        stats.toolCalls = calls
        stats.rowsRead = rows.count
        let measured = measuring.withLock { $0 }
        stats.snapshots = measured.snapshots
        stats.growths = measured.growths
        stats.timeToFirstWord = measured.firstWord.map { $0 - started }
        stats.timeToLastWord = measured.lastWord.map { $0 - started }
        stats.timeToFirstTool = firstTool.withLock { $0 }.map { $0 - started }
        stats.duration = clock.now() - started
        // A follow-up is logged as grounded by the thread only when the
        // verdict says so: one discarded as ungrounded logs `.nothing`, as does
        // one `.notRequired` keeps that nothing grounded. The answer records
        // the same.
        stats.grounding = appRetrieved
            ? .appRetrieved
            : (calls > 0 ? .toolCall : (isFollowUp && isGrounded ? .followUp : .nothing))
        // Inside the deadline too, and once it has passed not read at all: a
        // truncated answer goes out without its `[usage]` line rather than
        // waiting on a session that may never say.
        if let usage = await read(until: deadline, { await session.usage() }) ?? nil {
            stats.inputTokens = usage.inputTokens
            stats.cachedTokens = usage.cachedTokens
            stats.outputTokens = usage.outputTokens
            stats.reasoningTokens = usage.reasoningTokens
        }
        // **A follow-up on the thread's rows says what it did**: its tool
        // calls, and its request's cache hit rate, the cached input over the
        // whole ("Optimizing key-value caching in language model sessions",
        // *Profile cache performance with Instruments*: "determine your cache
        // hit rate by dividing the cached input tokens by the total input
        // tokens"), since a request whose tool set differs from the turn
        // before's is read from the cache only up to it: "Adding or removing
        // tools midsession changes the token sequence at the beginning of the
        // transcript" (*Consider model accuracy from transcript
        // modification*). The `[usage]` line has the two counts; this line
        // has the rate, for the rule run to read per kind of ask.
        if onThreadRows {
            log.routing(
                "\(tier.rawValue) follow-up on the thread's rows, its tools \(followUpTools): "
                    + "tool calls=\(calls) cache=\(Self.hitRate(cached: stats.cachedTokens, of: stats.inputTokens))"
            )
            // **A call written as text**: the model follows the pattern of
            // the calls earlier in its transcript in its prose
            // (`AskReplyResidue.toolCallsWritten(in:toolNames:)`), logged,
            // not cut.
            let raw = outcome?.answer ?? streamed.withLock { $0 }.answer ?? ""
            let written = AskReplyResidue.toolCallsWritten(in: raw, toolNames: traits.toolNames)
            if !written.isEmpty {
                log.routing("\(tier.rawValue) follow-up on the thread's rows wrote a call to \(written.joined(separator: ", ")) as text")
            }
        }

        // The tiles: none for a kind whose answer is a number or a yes or no,
        // and otherwise the model's titles, resolved against this turn's rows
        // and then the thread's, so a follow-up can show a row an earlier turn
        // read.
        //
        // **Every match is every row THIS turn read.** A follow-up answered
        // from the thread read none, so it found no set to show whole, and
        // the thread's rows in its place would stand every row since the
        // first turn under it: the bank of every row read that `AskCollector`
        // keeps two row sets to prevent. It shows the titles it named, else
        // the rows its prose names.
        //
        // **None under `.prose`**, whatever the snapshot holds: the model was
        // asked for no kind and no tile choice, and a session that streamed
        // the full reply anyway (`AskSession`'s default) chose them for a
        // shape nobody asked for. Nor do the rows its prose names stand in
        // for a choice the domain never asks the model to make.
        func chosenTiles(_ names: [String]?, showsEveryMatch: Bool?, kind: AskQuestionKind?, text: String) -> [Row] {
            guard shape == .full else { return [] }
            if let kind, AskQuestionKind.showNoTiles.contains(kind) { return [] }
            return AskAnswer<Row>.tiles(
                named: names ?? [], showsEveryMatch: (showsEveryMatch ?? false) && !turnRows.isEmpty,
                text: text, matches: threadRows, turnMatches: turnRows
            )
        }

        // An answer cut part-way, by the ceiling, or by the token cap before
        // its follow-ups, from the last snapshot it reached, its prose
        // `partial`. A stream the policy keeps that had written something is
        // worth more truncated than erased: grounded, it is the reader's own
        // data, correctly, just unfinished (house rule 5). The ceiling keeps
        // its tiles once the model has begun its follow-ups, which it writes
        // after them, so the list is finished, and explains them with the
        // basis line as any answer with tiles is. Before that the list may be
        // cut short, and none is kept. The follow-ups themselves are
        // unfinished, and go. (The cap keeps a reply it cut in its follow-ups
        // as a finished one, below.) The proposal
        // stays: the cut took the prose, not the tool that proposed, and
        // nothing is done until the reader confirms.
        func truncated(_ snapshot: AskReplySnapshot, text partial: String) async -> AskAnswer<Row> {
            let tiles = snapshot.followUps == nil ? [] : chosenTiles(
                snapshot.tiles, showsEveryMatch: snapshot.showsEveryMatch,
                kind: domain.normalizedKind(snapshot.questionKind), text: partial
            )
            let answer = AskAnswer<Row>(
                text: partial, matches: rows, tiles: tiles, followUps: [],
                questionKind: nil, isTruncated: true,
                encodedPayload: await collector.turnPayload,
                proposal: await collector.turnProposal,
                grounding: stats.grounding
            )
            return answer.replacing(basis: basis(for: answer))
        }

        // The ceiling: the deadline cut the stream where `streamed` got to.
        guard let outcome, let reading else {
            // **Shut before the snapshot is taken.** The loop the deadline let
            // go of may still be running, and sets `streamed` before it sends
            // what it read: shut first, every partial that got out is of a
            // snapshot this read reaches, so the truncated answer holds all
            // the reader saw, and none drawn after it can outrun it (house
            // rule 5).
            outlet.shut()
            let snapshot = streamed.withLock { $0 }
            let partial = AskReplyReader.partial(snapshot.answer ?? "")
            guard isKept, !partial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                log.discard(AskDiscard(tier: tier, reason: .deadlineWithNothingToKeep, text: partial))
                logTurn(stats)
                // **A Private Cloud Compute that said nothing cools**
                // (`silenceCools`). Its snapshots are counted again here,
                // after the shut: the loop the deadline let go of may have had
                // one since.
                let heard = measuring.withLock { $0.snapshots } > 0 || calls > 0
                    || firstTool.withLock { $0 } != nil
                if Self.silenceCools(
                    tier: tier, retried: retried, heard: heard,
                    askedAt: askedAt.withLock { $0 }, started: started, deadline: deadline
                ) {
                    log.routing("\(tier.rawValue) said nothing before the deadline — noting a transport failure")
                    throw AskSilentGeneration(tier: tier)
                }
                throw AskError.couldNotAnswer
            }
            stats.characters = partial.count
            logTurn(stats)
            let answer = await truncated(snapshot, text: partial)
            outlet.answer(answer)
            // Abandoned, not stopped: the generation may still be writing on
            // the session.
            return (answer, true, !answer.tiles.isEmpty && snapshot.showsEveryMatch == true)
        }

        // **The token cap.** The SDK ends a response that reaches the cap
        // its request set as though it had finished, with no error and no
        // reason, and the session says so on the last snapshot
        // (`AskReplySnapshot.reachedTokenCap`). Logged by its tag, then
        // judged as any answer is: one with no prose fails, and one the policy
        // doesn't keep is ungrounded, so an answer on a fresh session under
        // `.retrieval` still gets the grounded retry.
        //
        // **On device the cap is reached by a runaway, not by long prose**
        // (`AskRunaway`): the model takes a field for finished, closes it with
        // `」` or `,` where the reply closes it with `"`, writes the reply's
        // `]}` and its own end-of-turn token as text, and runs on to the cap,
        // about 20 s (#145). One whose structure shows was stopped there
        // instead, and so was one that stalled in a generation the turn won't
        // keep. One that stalled in a kept answer ran on to the cap, which
        // shows the structure in its last snapshot.
        if outcome.reachedTokenCap {
            log.routing("\(tier.rawValue) stopped at its token cap: \(AskTriage.tag(for: AskTokenCapReached.answerCap))")
        }
        switch stop {
        case .structure(let site):
            log.routing("\(tier.rawValue) lost its place in the reply's \(site == .answer ? "answer" : "follow-ups") — stopped it")
        case .stall:
            log.routing("\(tier.rawValue) stalled in an answer it can't keep — stopped it")
        case nil:
            break
        }

        let raw = outcome.answer ?? ""
        // A field that held only the reply's structure held no answer.
        guard !reading.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            log.discard(AskDiscard(tier: tier, reason: .empty, text: ""))
            logTurn(stats)
            throw AskError.couldNotAnswer
        }
        guard isKept else {
            log.discard(AskDiscard(tier: tier, reason: .ungrounded, text: raw))
            logTurn(stats)
            // **A follow-up on the thread's rows that called nothing and names
            // none of them is asked again, once, on the same session, with a
            // call**: it is about something the thread hasn't read, such as a
            // follow-up that changes the subject, and the model searches for
            // it in its own words, as a fresh session's first request does,
            // under `.toolCall` as under `.retrieval`. Its prose was never
            // drawn (house rule 2), so nothing is taken back, and its photo,
            // already in the session's transcript, isn't sent twice, as the
            // grounded retry's re-ask doesn't send it. One that was stopped
            // is rolled back out of the session, which the next question
            // rebuilds, so it takes the path any stopped answer does. A
            // session that can't hold a request to a call answers the re-ask
            // as it chooses, and if that names nothing either, the path's own
            // verdict stands: the grounded retry on a seeded session, the
            // coaching on a kept one.
            if onThreadRows, stop == nil {
                log.routing("\(tier.rawValue)'s follow-up on the thread's rows called nothing and named none of them — asking again with a call")
                drawn.restart()
                continuation.yield(.restarted(tier))
                return try await stream(
                    question: question, prompt: prompt, recordedPrompt: recordedPrompt, images: [],
                    box: box, traits: traits, collector: collector, relay: relay,
                    isFollowUp: isFollowUp, appRetrieved: appRetrieved, requiresToolCall: true,
                    temperature: temperature, schemaSent: schemaSent,
                    started: started, deadline: deadline, drawn: drawn, continuation: continuation, retried: true
                )
            }
            // What the stopped exchange enters the record with, which the
            // re-ask's new session is seeded with, since the session rolled
            // it out (`AskSession.seed(_:)`): the reply as the reader kept it.
            // Set here and taken by the grounded retry straight after this
            // throw, with no suspension between them on this actor, so no
            // other generation can replace it first.
            let kept = AskReplyReader.keptReply(outcome, read: reading)
            if stop != nil { stoppedReply = kept }
            ungroundedReply = kept
            throw AskError.ungrounded
        }

        // A capped answer the policy keeps that the cap cut in its prose, with
        // nothing to say the model ended it, is truncated by the ceiling's
        // rules, and it is the answer: no refine pass revises it. Its
        // generation has returned, so the rollover reads what it cost, but
        // the runaway is on the session, and the next question starts a fresh
        // one.
        if reading.isTruncated {
            stats.characters = reading.text.count
            logTurn(stats)
            let answer = await truncated(outcome, text: reading.text)
            outlet.answer(answer)
            return (answer, true, false)
        }

        let text = reading.text
        // A prose reply says no kind, so the answer's is `other`, which
        // decides nothing: no tiles to hold back, and no "Another pick". One
        // that ended in its prose chose neither.
        let kind = shape == .prose
            ? AskQuestionKind.other : (reading.choseTheRest ? domain.normalizedKind(outcome.questionKind) : nil)
        let tiles = reading.choseTheRest
            ? chosenTiles(outcome.tiles, showsEveryMatch: outcome.showsEveryMatch, kind: kind, text: text) : []
        stats.characters = text.count
        logTurn(stats)

        // **A reply that ended short of its follow-ups has a finished
        // answer.** The model writes them last, so its prose, its kind and its
        // tiles were done, and the answer is kept whole, not truncated, with
        // the follow-ups it finished.
        // Whether the answer shows every match, as its exchange in the record
        // says: the model's choice, where it made one the answer keeps.
        let showsEveryMatch = shape == .full && reading.choseTheRest && outcome.showsEveryMatch == true
            && !tiles.isEmpty
        var answer = AskAnswer<Row>(
            text: text, matches: rows, tiles: tiles,
            followUps: reading.followUps,
            questionKind: kind,
            encodedPayload: await collector.turnPayload,
            proposal: await collector.turnProposal,
            grounding: stats.grounding
        )
        answer = answer.replacing(basis: basis(for: answer))

        // Not refined, as a truncated one isn't: the pass would run on the
        // session the runaway is in, or, stopped, on one that no longer holds
        // this turn, and one that reaches the cap only keeps this answer,
        // after spending the time a runaway takes. Either way the next
        // question starts a new session seeded with the record. One the stop or the
        // cap left with no follow-ups asks for them on their own, on device,
        // where the stop and the cap are (`AskFollowUpsRequest`).
        if reading.endedShort {
            if answer.followUps.isEmpty, !isPCC {
                answer = try await askingForFollowUps(of: answer, question: question, session: session, deadline: deadline)
            }
            outlet.answer(answer)
            return (answer, true, showsEveryMatch)
        }

        // A second pass the domain may want, such as a look at photos of the
        // rows the answer chose. A failure keeps the first answer, which is
        // already a good one, and so does a pass the turn's deadline ends.
        //
        // Not `try?`, which would swallow two different things: a pass failing
        // on every turn, after `.refining` was sent,
        // and a stop, which would fall through to keeping a session whose
        // transcript can't be trusted. A failure is logged, and a stop is
        // rethrown, so the stopped turn keeps no session.
        var abandoned = false
        // **The pass's tools say nothing.** Its model calls them on this
        // session, and they report to this turn's collector: passed on, a
        // tool's idle would clear `.refining` for the rest of the pass, and
        // its narration finds the relay already ended. `.refining` is what
        // the turn is doing until its answer.
        collector.setObserver(nil)
        do {
            switch try await refine(
                answer, question: question, tier: tier, box: box, deadline: deadline, continuation: continuation
            ) {
            case .none:
                // Abandoned on the answer's session, which it may still be
                // writing on.
                abandoned = true
                log.routing("the domain's refine pass ran out of time — the first answer kept")
            case .some(.none):
                break
            case .some(.some(let refined)) where refined.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
                // A pass that hands back no words, as a blank revision from
                // the model would be, would put an empty bubble where a good
                // answer was. Read as a model's empty answer is: not kept.
                log.routing("the domain's refine pass returned no text — the first answer kept")
            case .some(.some(let refined)):
                // The refined answer is the domain's, built from the first. A
                // payload, a proposal or a grounding it did not carry over is
                // still the first answer's, and the basis is read again for
                // whatever it now shows. Its follow-ups are cleaned as the first pass's
                // were: a pass that writes its own hands back model output.
                // Its tiles are cut to what a bank lays out, as every answer's.
                //
                // Held to the collector's limits first, so a payload or a
                // proposal past them is one it did not carry, and the first
                // answer's, which a tool recorded within them, stands.
                let refined = heldToTheCollectorsLimits(refined, from: "the domain's refine pass")
                var kept = refined.payload == nil ? refined.replacing(encodedPayload: answer.payload) : refined
                if kept.proposal == nil { kept = kept.replacing(proposal: answer.proposal) }
                if kept.grounding == nil { kept = kept.replacing(grounding: answer.grounding) }
                kept = kept.replacing(followUps: AskAnswer<Row>.cleanedFollowUps(kept.followUps)).cappingTiles()
                answer = kept.replacing(basis: kept.basis ?? basis(for: kept))
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            log.routing("the domain's refine pass failed: \(AskTriage.tag(for: error))")
        }
        outlet.answer(answer)
        // A refine pass that changed the tiles chose them itself.
        return (answer, abandoned, showsEveryMatch && answer.tiles.map(\.id) == tiles.map(\.id))
    }

    /// `answer` with the follow-ups `AskFollowUpsRequest` gives it
    /// (`followUps(question:answer:session:deadline:)`), or as it was where
    /// the request gave none; a stop is rethrown.
    private func askingForFollowUps(
        of answer: AskAnswer<Row>,
        question: String,
        session: any AskSession,
        deadline: ContinuousClock.Instant
    ) async throws -> AskAnswer<Row> {
        let followUps = try await followUps(question: question, answer: answer.text, session: session, deadline: deadline)
        log.routing("onDevice asked for the follow-ups the runaway left out: \(followUps.count)")
        return followUps.isEmpty ? answer : answer.replacing(followUps: followUps)
    }

    /// The follow-ups `AskFollowUpsRequest` gives `answer` to `question`, on
    /// the device's model, through `session`'s planner, inside `deadline`,
    /// through the generation gate as every generation goes: for an answer a
    /// runaway left with none, and for a seed's newest exchange
    /// (`warmThread`). None where the request fails or the deadline ends it;
    /// a stop is rethrown.
    private func followUps(
        question: String, answer: String, session: any AskSession, deadline: ContinuousClock.Instant
    ) async throws -> [String] {
        let seam = self.seam
        let prompt = AskFollowUpsRequest.prompt(question: question, answer: answer)
        let reply: AskFollowUpsReply?
        do {
            reply = try await AskDeadline.run(until: deadline, on: clock) {
                let instructions = AskPrompt.instructions(
                    AskFollowUpsRequest.instructions, answerLanguage: await seam.answerLanguage(for: .onDevice)
                )
                return try await seam.withGeneration(onDevice: true) {
                    // A caller stopped while it queued can still be let in
                    // before it leaves the queue: it asks nothing.
                    try Task.checkCancellation()
                    return try await session.plan(AskFollowUpsReply.self, instructions: instructions, prompt: prompt)
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            reply = nil
        }
        // Model output, so read as a reply's follow-ups are
        // (`AskReplyReader.chips(_:)`).
        return AskReplyReader.chips(reply?.followUps ?? [])
    }

    /// The domain's refine pass, inside what is left of the turn's deadline:
    /// nil when the deadline ended it, `.some(nil)` when the domain kept the
    /// answer it had, or when no time was left to ask it.
    private func refine(
        _ answer: AskAnswer<Row>,
        question: String,
        tier: AskTier,
        box: AskSessionBox,
        deadline: ContinuousClock.Instant,
        continuation: AsyncThrowingStream<Event, any Error>.Continuation
    ) async throws -> AskAnswer<Row>?? {
        guard clock.now() < deadline else {
            log.routing("no time left for the domain's refine pass — the first answer kept")
            return .some(nil)
        }
        // The session the answer was written on, not a new one: the pass shows
        // the model what it just named, and the transcript is what makes that
        // sentence mean anything. Behind the generation gate, because a pass
        // that asks the model again is a second generation inside the turn.
        // The asking is also what the reader is told about: a pass that only
        // reorders what it has asks nothing, and announces nothing.
        //
        // `.refining` must not follow the answer: the store clears the activity
        // when the answer lands, so a late one stays up under a settled turn.
        // A pass the deadline ends is abandoned, not stopped, and can still ask
        // the model after `stream` has yielded the first answer. So the
        // announcement closes under the same lock it is made under, before this
        // returns, and a pass that asks later announces nothing.
        let announcement = Mutex((made: false, closed: false))
        let gated = AskSessionBox(
            session: AskGatedSession(base: box.session, seam: seam, onDevice: tier != .privateCloud) {
                announcement.withLock { state in
                    guard !state.made, !state.closed else { return }
                    state.made = true
                    continuation.yield(.refining)
                }
            },
            tier: box.tier
        )
        defer { announcement.withLock { $0.closed = true } }
        let domain = self.domain
        return try await AskDeadline.run(until: deadline, on: clock) {
            try await domain.refine(answer, question: question, tier: tier, session: gated)
        }
    }

    // MARK: - Feedback

    /// A reader's thumbs on an answer: always to the log, and, for the newest
    /// answer while the session that wrote it is still kept, to that session's
    /// feedback attachment, the transcript Apple asks for with a model-quality
    /// report.
    ///
    /// Returns the attachment, or nil when no kept session's transcript ends
    /// at that answer, or none is wanted: a restored thread with nothing
    /// asked on it yet, a stopped turn, an older turn, an answer the domain
    /// gave without a model or a caller where no attachment is kept (the
    /// caller says those last three through `isLatestTurn`), and a verdict
    /// that arrives once the next question is already running.
    public func recordFeedback(_ feedback: AskFeedback, isLatestTurn: Bool) async -> Data? {
        log.feedback(feedback)
        guard isLatestTurn, inFlight == nil, let conversation else { return nil }
        return await conversation.box.session.feedbackAttachment(sentiment: feedback.sentiment)
    }

    // MARK: - Helpers

    /// The sampling temperature a turn runs at.
    ///
    /// 0.4 for every question, the temperature grounding was measured at.
    /// "Another pick" is the one turn that wants a different answer to the
    /// same question, and at 0.4 the first choice tends to come straight back:
    /// the steer says what to avoid, and 0.8 gives the model room to find
    /// something else.
    nonisolated static func temperature(for mode: AskTurnMode) -> Double {
        mode == .reroll ? 0.8 : 0.4
    }

    /// The domain's basis line for an answer that chose something to show —
    /// never for one whose number or yes-or-no is the answer, since a count, a
    /// total or a yes or no shows no tiles and there is no choice for a basis
    /// to explain.
    private func basis(for answer: AskAnswer<Row>) -> String? {
        guard !answer.tiles.isEmpty else { return nil }
        if let kind = answer.questionKind, AskQuestionKind.showNoTiles.contains(kind) { return nil }
        return domain.basis(for: answer)
    }

    /// An answer the domain built itself, held to what a tool could have
    /// recorded for one the model wrote: a payload past
    /// `AskCollector.maxPayloadBytes` goes, as does a proposal whose payload
    /// is past `AskProposal.maxPayloadBytes`, and its rows stop at
    /// `AskCollector.maxThreadRows`. `source` names it in the line that says
    /// what went.
    ///
    /// The answer rides into the thread file with every turn kept, and the
    /// file is rewritten after every turn: a 1 MB payload a turn would make
    /// that tens of megabytes. A card missing is the smaller failure, as it
    /// is when the collector refuses a tool. The rows stop at the thread's
    /// cap, not the turn's: a follow-up that read nothing stands on the
    /// thread's rows, and a refine pass built from it carries them on.
    private func heldToTheCollectorsLimits(_ answer: AskAnswer<Row>, from source: String) -> AskAnswer<Row> {
        var dropped: [String] = []
        var payload = answer.payload
        if let size = payload?.count, size > AskCollector<Row>.maxPayloadBytes {
            payload = nil
            dropped.append("its \(size)-byte payload dropped")
        }
        var proposal = answer.proposal
        if let size = proposal?.payload.count, size > AskProposal.maxPayloadBytes {
            proposal = nil
            dropped.append("its proposal, with a \(size)-byte payload, dropped")
        }
        var matches = answer.matches
        if matches.count > AskCollector<Row>.maxThreadRows {
            dropped.append("its \(matches.count) rows cut to \(AskCollector<Row>.maxThreadRows)")
            matches = Array(matches.prefix(AskCollector<Row>.maxThreadRows))
        }
        guard !dropped.isEmpty else { return answer }
        log.routing("\(source) was held to what a tool can record: \(dropped.joined(separator: ", "))")
        return AskAnswer(
            text: answer.text, matches: matches, tiles: answer.tiles, followUps: answer.followUps,
            questionKind: answer.questionKind, isTruncated: answer.isTruncated, basis: answer.basis,
            encodedPayload: payload, proposal: proposal, grounding: answer.grounding
        )
    }

    /// A session for `tier` with the domain's tools built around
    /// `collector` and `relay`, built inside what is left of `deadline`: the
    /// answer language can wait on Private Cloud Compute's locale probe, a
    /// network call. A turn passes its own, since whatever a turn waits on
    /// before its answer shares the turn's one deadline, and a prewarm passes
    /// the domain's turn deadline counted from its call.
    private func makeSession(
        tier: AskTier,
        collector: AskCollector<Row>,
        relay: AskActivityRelay,
        isConversation: Bool,
        deadline: ContinuousClock.Instant
    ) async throws -> (box: AskSessionBox, traits: AskSessionTraits)? {
        let context = AskToolContext(
            collector: collector, relay: relay,
            rowLimit: domain.rowLimit(for: tier), tier: tier, isConversation: isConversation
        )
        let tools = domain.makeTools(context)
        // The sixth domain mistake, said here, where the tools exist, and
        // never by building them at init: "Managing the context window", *Use
        // tool calling efficiently*: "Provide no more than three to five tools
        // per request." Every tool's definition rides the session's prefix,
        // and AskKit's on-device window figures were measured with ten tools
        // taking 1,898 of 8,192 tokens (`AskContinuation.onDeviceSessionCost`).
        // A warning only: the tool set stays the domain's (house rule 6).
        if tier == .onDevice, tools.count > 5, !saidTooManyTools {
            saidTooManyTools = true
            domainMistake(
                "makeTools gave \(tools.count) tools for an on-device session, past Apple's \"no more than three to five tools per request\": each one's definition takes window from every turn"
            )
        }
        let seam = self.seam
        let domain = self.domain
        let build: @Sendable () async throws -> (box: AskSessionBox?, language: String?) = {
            // Asked of the seam, not of the locale: a tier that cannot write
            // the app's language answers in English rather than spending a
            // request that bounces `unsupportedLanguageOrLocale`, and only the
            // seam knows which.
            let language = await seam.answerLanguage(for: tier)
            // The same `isConversation` the tool set was just built with, so
            // the sentences and the tools cannot disagree about what is
            // registered. Opened with Apple's sentences for the locale and
            // the language (`AskPrompt.instructions`), so the domain's own
            // words name neither.
            let instructions = AskPrompt.instructions(
                domain.instructions(tier: tier, isConversation: isConversation, answerLanguage: language),
                answerLanguage: language
            )
            return (try await seam.makeSession(tier: tier, tools: tools, instructions: instructions), language)
        }
        guard let (made, language) = try await AskDeadline.run(until: deadline, on: clock, build) else {
            log.routing("ran out of time building a \(tier.rawValue) session")
            throw AskError.couldNotAnswer
        }
        guard let made else { return nil }
        // A seam bridging a host's router may answer with another tier's
        // session. The engine runs the turn on the box's tier, and says so
        // here, since tools and instructions were built for the one asked.
        if made.tier != tier {
            log.routing("asked for a \(tier.rawValue) session and was given a \(made.tier.rawValue) one")
        }
        // Asked of the first session built on a tier, before it answers, so
        // the warm knows whether a session there can carry a seed before it
        // builds one (`seedsSessions`).
        if seedsSessions[tier] == nil {
            let session = made.session
            if let seeds = await read(until: deadline, { await session.canSeed() }) { seedsSessions[tier] = seeds }
        }
        return (made, AskSessionTraits(answerLanguage: language, toolNames: tools.map(\.name)))
    }

    /// Whether a follow-up's prose names something the thread has read — the
    /// weaker of the two ways a follow-up can be grounded, and the one that
    /// lets "which of those is on vinyl?" pass without a second search.
    ///
    /// Asked of the finished answer, and of every streamed snapshot until one
    /// passes (`partialNamesAThreadRow(_:rows:)`), so the prose that draws and
    /// the prose that is kept are judged by one rule. `nonisolated static`
    /// because the snapshot loop runs inside the seam's generation closure,
    /// and an actor hop per snapshot to evaluate a pure function is a cost
    /// with nothing behind it.
    nonisolated private static func namesAThreadRow(_ text: String?, rows: [Row]) -> Bool {
        guard let text, !text.isEmpty else { return false }
        return !AskAnswer<Row>.mentioned(in: text, among: rows).isEmpty
    }

    /// `namesAThreadRow(_:rows:)` asked of a streamed partial, counting only
    /// a mention no later snapshot can unmake.
    ///
    /// A title shorter than `AskAnswer.wholeWordBelow` is a mention only as a
    /// whole word, and a partial's end is not yet the end of a word: "Go"
    /// ends "You might like Go", and a snapshot later it is inside "Gothic",
    /// where the verdict on the finished answer finds nothing. Latched on the
    /// first, the prose would draw and then fail as ungrounded under it
    /// (house rule 2). So the partial is read twice, as it stands and with a
    /// letter after it, and a row counts only when both reads name it: a
    /// mention the letter unmakes is one the next snapshot can, and one the
    /// letter completes is in the second read alone. Every other mention
    /// has both its neighbours already, and keeps them.
    nonisolated private static func partialNamesAThreadRow(_ partial: String?, rows: [Row]) -> Bool {
        guard let partial, !partial.isEmpty else { return false }
        let named = AskAnswer<Row>.mentioned(in: partial, among: rows)
        // Nothing named as it stands, nothing to settle: the second read is
        // spent only on a partial that might latch.
        guard !named.isEmpty else { return false }
        let settled = Set(AskAnswer<Row>.mentioned(in: partial + "x", among: rows).map(\.id))
        return named.contains { settled.contains($0.id) }
    }

    /// One of a session's own reads, such as its transcript's tool calls,
    /// its usage or its window, inside the turn's deadline: nil once the
    /// deadline has passed, or when the caller lets go.
    ///
    /// The session is the host's when its seam builds its own, and a read
    /// that never returns would otherwise hold the turn in flight past any
    /// deadline and any Stop, and every question after it.
    nonisolated private func read<T: Sendable>(
        until deadline: ContinuousClock.Instant,
        _ read: @escaping @Sendable () async -> T
    ) async -> T? {
        try? await AskDeadline.run(until: deadline, on: clock, read)
    }

    /// Whether the next turn should roll this conversation over rather than
    /// waiting for the overflow: the last response's input and output — the
    /// transcript the next request starts from — against the window, by the
    /// kept tier's rule, with the next turn's schema where it sends one
    /// (`AskContinuation.shouldRollOver(usedTokens:contextSize:tier:shape:schemaRidesEveryRequest:)`).
    ///
    /// Both are read inside the turn's deadline. One that runs out of it
    /// reads as a tier that couldn't say, and the turn count decides alone,
    /// as that rule says: with the deadline gone there is no time to start a
    /// session over either, and the follow-up fails at once, leaving the
    /// session to be started fresh.
    /// What a request of `prompt` on `session` comes to before it is sent,
    /// and how that fits the session's window (`AskContinuation.requestFit`),
    /// read inside the turn's deadline: what the session holds by `start`,
    /// the prompt estimated from its characters, or counted by the session's
    /// model (`AskSession.tokenCount(of:)`, as the seed counts) where the
    /// estimate leaves the fit in doubt and it counts, and the schema where
    /// the request sends it on top. Nil where it can't be measured: a session that
    /// reports no window, or one that has answered and reports no usage.
    ///
    /// A response whose tools the request's limit turned off was sent no
    /// tool definitions, so its usage reads short by them
    /// (`AskContinuation.onDeviceTurnReserve`), and so does this.
    private func measuredFit(
        of prompt: String,
        on session: any AskSession,
        start: AskRequestStart,
        sendsSchema: Bool,
        deadline: ContinuousClock.Instant
    ) async -> (fit: AskContinuation.RequestFit, size: Int, window: Int, prompt: Int)? {
        guard let window = await read(until: deadline, { await session.contextSize() }) ?? nil else { return nil }
        let shape = replyShape
        let held: Int
        let holdsSchema: Bool
        switch start {
        case .answered:
            guard let usage = await read(until: deadline, { await session.usage() }) ?? nil,
                  let input = usage.inputTokens else { return nil }
            (held, holdsSchema) = (input + (usage.outputTokens ?? 0), true)
        case .seeded(let tokens):
            (held, holdsSchema) = (tokens, true)
        case .fresh:
            let fixed = await read(until: deadline) { await session.fixedTokenCost(for: shape) } ?? nil
            (held, holdsSchema) = (fixed ?? AskContinuation.onDeviceSessionCost, false)
        }
        let schema = sendsSchema && holdsSchema ? AskContinuation.onDeviceSchemaTokens(shape) : nil
        // **Counted only where the estimate leaves it in doubt**: a prompt
        // that would fit at twice its estimate fits, and most do, so the
        // request waits on no count; nearer the window, the session's own
        // count decides, or the estimate where it counts nothing.
        var promptTokens = AskContinuation.estimatedTokens(prompt)
        if AskContinuation.requestFit(
            held: held, prompt: 2 * promptTokens, schema: schema, schemaDroppable: false, window: window
        ) != .fits {
            let entry = AppleAskSession.prompt(prompt, shape: shape, includeSchemaInPrompt: false)
            if let counted = await read(until: deadline, { await session.tokenCount(of: [entry]) }) ?? nil {
                promptTokens = counted
            }
        }
        let fit = AskContinuation.requestFit(
            held: held, prompt: promptTokens, schema: schema, schemaDroppable: holdsSchema, window: window
        )
        return (fit, held + promptTokens + (schema ?? 0) + AskContinuation.onDeviceAnswerCap, window, promptTokens)
    }

    private func shouldRollOver(_ kept: AskConversation<Row>, deadline: ContinuousClock.Instant) async -> Bool {
        let session = kept.box.session
        let usage = await read(until: deadline) { await session.usage() } ?? nil
        let size = await read(until: deadline) { await session.contextSize() } ?? nil
        // The window rule of the model the session runs on.
        return AskContinuation.shouldRollOver(
            usedTokens: usage.flatMap { ($0.inputTokens ?? 0) + ($0.outputTokens ?? 0) },
            contextSize: size,
            tier: kept.box.tier,
            shape: replyShape,
            schemaRidesEveryRequest: schemaRidesEveryOnDeviceRequest
        )
    }
}

/// What a session holds before a request on it, by which `AskEngine.stream`
/// measures the request against the window before it sends it
/// (`AskContinuation.requestFit`).
nonisolated private enum AskRequestStart {
    /// A session that has answered: its newest response's usage, its input
    /// and output, says what it holds, the reply's schema included.
    case answered
    /// A session seeded and asked nothing: its fixed cost and its seed, in
    /// the measure the seed was planned in, the schema included with the
    /// seed's first prompt.
    case seeded(tokens: Int)
    /// A session built and asked nothing: its fixed cost, which counts the
    /// schema its first request sends.
    case fresh
}

/// What asked for a warm (`AskEngine.warmThread`): the draft beginning
/// (`prewarm()`), which builds on either tier, or a turn's end or a thread
/// read back (`resume(from:)`), which build on the device alone.
nonisolated private enum AskWarmTrigger {
    case draft, turnEnd, resume
}

/// A session built ahead of the question that takes it
/// (`AskEngine.warmThread`), with everything that question needs of it: the
/// tools' collector and relay it was built around, what it was built with,
/// and which thread, record and seed it holds.
nonisolated private struct AskWarm<Row: AskRow> {
    /// What the warm did with the thread's record.
    enum Seeding {
        /// Nothing: a warm for a thread that had said nothing, which the
        /// question that takes it seeds as any new session.
        case none
        /// Offered it, and the session wouldn't take it (a host's session
        /// that doesn't seed, or a newest exchange its window doesn't fit):
        /// the question opens it with a recap, and never offers it again.
        case refused
        /// Seeded with these exchanges, the rest left to a recap, and the
        /// thread's rows carried into its collector; `tokens` is what the
        /// session holds, its fixed cost and its seed.
        case seeded(exchanges: [AskRecordedExchange], recapped: [AskThreadTail], tokens: Int)
    }

    /// The number of the warm that made it (`AskEngine.warming`), so one
    /// whose session's prewarm ran out of time drops itself and nothing
    /// that replaced it.
    let id: Int
    let startedAt: ContinuousClock.Instant
    /// The tier asked for, which the next question asks for and takes it by.
    let tier: AskTier
    let box: AskSessionBox
    let traits: AskSessionTraits
    let collector: AskCollector<Row>
    let relay: AskActivityRelay
    /// The chat it was built in.
    let chat: Int
    /// The record it was built from.
    let stamp: AskRecordStamp
    let seeding: Seeding
}

/// One generation's way out to the reader's stream, shut by its answer: what
/// is sent after the answer is dropped, so no `.partial`, `.rowsRead` or
/// `.activity` ever follows `.answer`. The answer goes out under the same
/// lock that shuts it, so nothing sent from another task can land between,
/// and it goes out once the outlet is already shut (`shut()`).
///
/// What it lets out of the prose and the rows read, it notes in `drawn`: what
/// the reader has on screen.
nonisolated private final class AskAnswerOutlet<Row: AskRow>: Sendable {
    private let continuation: AsyncThrowingStream<AskTurnEvent<Row>, any Error>.Continuation
    private let drawn: AskDrawn<Row>
    private let isOpen = Mutex(true)

    init(_ continuation: AsyncThrowingStream<AskTurnEvent<Row>, any Error>.Continuation, drawn: AskDrawn<Row>) {
        self.continuation = continuation
        self.drawn = drawn
    }

    /// Send `event`, unless the answer is already out.
    func send(_ event: AskTurnEvent<Row>) {
        isOpen.withLock { open in
            guard open else { return }
            continuation.yield(event)
            switch event {
            case .partial(let text): drawn.drew(text)
            case .rowsRead(let rows): drawn.read(rows)
            default: break
            }
        }
    }

    /// Shut the outlet to everything but the answer, before the answer is
    /// built from what was streamed: whatever is sent from here is dropped.
    func shut() {
        isOpen.withLock { $0 = false }
    }

    /// Send the answer, and shut the outlet.
    func answer(_ answer: AskAnswer<Row>) {
        isOpen.withLock { open in
            open = false
            continuation.yield(.answer(answer))
        }
    }
}

/// A generation the deadline gave up on having heard nothing from its tier,
/// one that cools it (`AskEngine.silenceCools`). Only `AskEngine.turn` sees
/// it, which fails the turn as `AskError.couldNotAnswer`, the deadline's
/// error, and notes a transport failure on `tier`.
nonisolated private struct AskSilentGeneration: Error {
    let tier: AskTier
}

/// What one turn has on the reader's screen: the prose of the last `.partial`
/// and the rows of the last `.rowsRead` it sent, since its last `.restarted`,
/// which clears both, as AskUI's store clears them.
///
/// A turn keeps one across its attempts, so the engine can tell a hand-down
/// or a rollover whether there is prose to take back, and a stop which words
/// the reader keeps as its answer.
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
}

#endif
