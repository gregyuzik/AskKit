#if canImport(FoundationModels) && !os(tvOS)

public import Foundation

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
///
/// **The actor holds the thread, and nothing else does**: the kept
/// conversation, the record, the warms and the turn in flight, and which tier
/// a turn runs on. The work between is values it makes and awaits
/// (`AskGeneration`, `AskFreshAttempt`, `AskSeeder`, `AskWarmer`), which are
/// handed what they need, hand back what they found, and can't reach the
/// thread. Each runs on this actor, its caller's, so it can interleave with
/// the engine only where it awaits.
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
    /// What the engine was built with, which every part of a turn is handed.
    private let setup: AskEngineSetup<Domain>
    /// Builds the sessions, a turn's and a warm's, and checks the domain as it
    /// does (`AskDomainChecks`).
    private let maker: AskSessionMaker<Domain>
    /// Seeds them with what the thread has said.
    private let seeder: AskSeeder
    /// Makes the next question's session ready ahead of it.
    private let warmer: AskWarmer<Domain>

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
    /// What became of the chat's cards, each by its proposal's id, as last
    /// told (`noteOutcome(_:of:)`). Kept beside the record and applied as it
    /// is read (`threadRecord`), not written into it as they land: a turn holds
    /// a copy of the record across its generation and writes that back as it
    /// ends, over anything written meanwhile. New Chat drops them.
    private var cardOutcomes: [AskProposal.ID: AskProposalOutcome] = [:]
    /// What the app asked in place of the last order's card, until the next
    /// request. In memory alone, but for the actions a request was offered as,
    /// which the thread keeps (`AskThreadTail.choices`): for the rest a chat
    /// opened again asks afresh.
    private var asked: AskOrderQuestion?
    /// The request whose actions the reader meant none of, until they ask
    /// something else: asked again, it is the session's, and isn't read as one
    /// of them once more.
    private var declined: String?
    /// Which chat the thread's state belongs to. `reset()` moves it on, and a
    /// turn begun in an earlier chat writes nothing back: not its session and
    /// not its recap, which the next chat's first question would otherwise
    /// carry on from.
    private var chat = 0
    /// The sessions made ready ahead of the question that takes one
    /// (`warmThread`).
    private var warms = AskWarms<Row>()
    /// Whether a turn's end and `resume(from:)` warm the thread
    /// (`warmThread`): always, but for an evaluation, whose scenarios ask
    /// back to back, and the tests that count what a turn builds.
    private let warmsBetweenTurns: Bool
    private var inFlight: (id: Int, task: Task<Void, any Error>)?
    /// The newest question to wait for, or hold, the thread's one turn: each
    /// question but a standalone one takes the next number before it waits
    /// out the turn in flight, and `reset()` takes one too. A waiter that
    /// wakes to a newer number has been overtaken, by a newer question or by
    /// the end of its chat, and stands down rather than cancel the turn the
    /// newer question installed.
    private var newestQuestion = 0
    private var turnCount = 0

    private nonisolated var seam: any AskModelSeam { setup.seam }
    private nonisolated var log: any AskLogSink { setup.log }
    private nonisolated var clock: AskClock { setup.clock }

    /// How long a warm session is worth taking (`AskWarm.maxAge`).
    static var warmMaxAge: Duration { AskWarm<Row>.maxAge }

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
    /// retrieve. It logs four more as it builds sessions, since only then
    /// does it hold the tools (`AskDomain.toolGroups(_:)`) and the
    /// instructions: an on-device session's first tool group with more than
    /// five tools, and each later group the on-device limit of five leaves
    /// out, each once an engine; instructions or a prompt prefix that name a
    /// tool the session lacks, once an engine; and instructions past Apple's
    /// three paragraphs, once a process. Each is a fault under that
    /// subsystem, whatever `log` is, and a `routing` line to a `log` passed
    /// here as well.
    ///
    /// One advisory goes to `log` as a `routing` line alone, at notice
    /// level, once a process: an on-device session's counted fixed cost past
    /// the one AskKit's budgets were measured with
    /// (`AskContinuation.onDeviceSessionCost`).
    public init(domain: Domain, seam: any AskModelSeam, log: (any AskLogSink)? = nil) {
        self.init(domain: domain, seam: seam, log: log, clock: .continuous)
    }

    /// The engine for a reader whose device is set to `locale`, for
    /// `AskEvaluations`, whose question can name one (`AskSample.locale`). Nil
    /// for the locale the tests run in.
    package init(domain: Domain, seam: any AskModelSeam, log: (any AskLogSink)?, locale: Locale?) {
        self.init(domain: domain, seam: seam, log: log, clock: .continuous, locale: locale)
    }

    /// The engine on `clock`, so a test can move a warm past `warmMaxAge`
    /// rather than wait five minutes, and pass a turn's deadline at the point
    /// it means to rather than race scripted work against the wall clock.
    /// `warmsBetweenTurns` false warms only as the draft begins (`prewarm()`):
    /// an evaluation's, and a test's that counts what a turn builds.
    package init(
        domain: Domain,
        seam: any AskModelSeam,
        log: (any AskLogSink)?,
        clock: AskClock,
        warmsBetweenTurns: Bool = true,
        locale: Locale? = nil
    ) {
        let osLog = AskOSLogSink(subsystem: domain.brand.logSubsystem)
        let setup = AskEngineSetup(domain: domain, seam: seam, log: log ?? osLog, clock: clock, locale: locale)
        let checks = AskDomainChecks(AskDomainMistakeLog(osLog: osLog, log: log))
        self.domain = domain
        self.setup = setup
        let maker = AskSessionMaker(setup: setup, checks: checks)
        let seeder = AskSeeder(replyShape: setup.replyShape, clock: clock, log: setup.log)
        self.maker = maker
        self.seeder = seeder
        self.warmer = AskWarmer(setup: setup, maker: maker, seeder: seeder)
        self.warmsBetweenTurns = warmsBetweenTurns
        checks.checkVocabulary(of: setup)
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
    /// ends and when a thread is read back (`resume(from:)`). While one of
    /// those is being made, this call makes it the draft's, so it builds what
    /// the draft would, and returns at once.
    ///
    /// **Held to the domain's `turnDeadline`**, counted from the call, though
    /// no reader waits on it: a read of the tiers, a build, a seed or the
    /// session's own `prewarm(promptPrefix:)` that never returned would leave
    /// a warm forever being made, and every later call would find it so and
    /// do nothing. A warm given up on isn't kept. **A question never waits on
    /// one**: it stops a warm still being made, which then keeps nothing,
    /// and takes one kept, its session built, seeded where it has a record,
    /// and prewarmed.
    public func prewarm() async {
        // Wanted from here, even when what serves it is a warm already being
        // made: a screen back before that warm lands still wants it.
        warms.isWanted = true
        // Before the first suspension: a second call arriving while this one
        // builds would otherwise build a second session, and on Private Cloud
        // Compute a second request. One a turn's end or a thread read back
        // started is the draft's from here: on its own account it would build
        // nothing on Private Cloud Compute, and the draft would go cold.
        if warms.takeUpForTheDraft() { return }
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
    var hasWarm: Bool { warms.waiting != nil }

    /// Whether the warm session waiting was seeded with the thread's record.
    /// Test-facing, as `hasWarm` is.
    var hasSeededWarm: Bool { warms.waiting?.seed != nil }

    /// Returns once no warm is being made: the one a turn's end, a
    /// `resume(from:)` or a `prewarm()` started, run out, a stopped one
    /// included. Test-facing: a warm between turns is otherwise a task no
    /// caller awaits.
    func settledWarm() async {
        while let current = warms.making {
            await current.task.value
            warms.ended(current.id)
        }
    }

    /// Drop a warm session nobody took, when the screen goes away, unless
    /// `prewarm()` wants it again first. A warm is left alone while a
    /// conversation is kept, a thread read back included: it was built for
    /// the record the next question carries on from.
    public func forgetWarmIfEmpty() {
        warms.isWanted = false
        guard !hasKeptConversation else { return }
        warms.forget()
    }

    /// What the thread has said, as the next new session carries it on: the
    /// kept conversation's record, or the one a dropped session or a thread
    /// read back left, each card's exchange saying what became of it
    /// (`cardOutcomes`). Whatever tells a model the record reads it here.
    private var threadRecord: [AskRecordedExchange] {
        (conversation?.recapRecord ?? restoredRecord).map { exchange in
            guard let card = exchange.tail.card, let outcome = cardOutcomes[card.id] else { return exchange }
            return exchange.settled(card, with: outcome)
        }
    }

    /// The collector that holds the thread's rows: the kept conversation's,
    /// or the one a dropped session left.
    private var threadCollector: AskCollector<Row>? { conversation?.open.collector ?? restoredCollector }

    /// Start a warm (`warmThread`) in a task of the engine's own, which a
    /// question stops without waiting for it, replacing any being made.
    @discardableResult
    private func startWarm(_ trigger: AskWarmTrigger) -> Task<Void, Never> {
        let id = warms.number()
        let task = Task { await self.warmThread(id: id) }
        warms.started(id, for: trigger, in: task)
        return task
    }

    /// Whether the warm numbered `id` may go on: still the warm being made,
    /// not stopped (a question, New Chat and a newer warm stop it), and with
    /// no turn in flight, whose record the warm would miss. Asked after every
    /// suspension, the last time as the warm is kept.
    private func warmMayGoOn(_ id: Int) -> Bool {
        warms.making?.id == id && !Task.isCancelled && inFlight == nil
    }

    /// Whether the warm being made is the draft's, read where it matters
    /// rather than once: `prewarm()` can make it so part-way.
    private var warmIsForTheDraft: Bool { warms.making?.trigger == .draft }

    /// The warm: the next question's session made ready ahead of it, in the
    /// order house rule 6 sets.
    ///
    /// 1. **The tiers**, read once, and the first that serves. A turn's end
    ///    and a thread read back warm on the device alone: a build on Private
    ///    Cloud Compute spends a request of the reader's quota, and only the
    ///    draft (`prewarm()`) builds there.
    /// 2. **A kept conversation that can go on** there
    ///    (`AskConversation.canGoOn`, the predicate `attempt` continues by),
    ///    on the device's model: its own session is warmed with the opening
    ///    its next follow-up's prompt has, and nothing is built beside it.
    ///    Apple: "If you know a prefix for the future prompt, passing it to
    ///    `prewarm(promptPrefix:)` allows the system to process the prompt
    ///    eagerly and reduce latency for the future request"
    ///    (`LanguageModelSession.prewarm(promptPrefix:)`).
    /// 3. **Otherwise, with a record**: Apple's sample for a session that
    ///    can't go on ("Managing the context window", *Handle context window
    ///    errors*): "extract key entries from the original transcript and use
    ///    them to seed the new session", then `newSession.prewarm()`. A new
    ///    session is built, seeded with the record as it stands, given the
    ///    thread's rows, and warmed with the opening of the prompt the next
    ///    question will send on it, the recap of what the seed left out
    ///    included. "The session starts without a KV cache, so the model
    ///    reprocesses the full transcript on the first call to
    ///    `respond(to:options:)` or `prewarm(promptPrefix:)`" ("Optimizing
    ///    key-value caching in language model sessions", *Restore sessions
    ///    from saved transcripts*). Built at the question instead, that work
    ///    would sit between the question and its first token. A session that
    ///    refuses the seed (a host's own) is let go: the refusal is the
    ///    answer.
    /// 4. **Otherwise**, the draft alone builds a session for a thread that
    ///    has said nothing, warmed with the domain's `promptPrefix`.
    ///
    /// Asked after every suspension whether it may go on (`warmMayGoOn`),
    /// and dropped where it may not. A question stops it (`run`) without
    /// waiting for it. A warm runs no generation: it reads the tiers, builds,
    /// counts, seeds and prewarms (`AskWarmer`).
    private func warmThread(id: Int) async {
        defer { warms.ended(id) }
        guard warmMayGoOn(id) else { return }
        let started = clock.now()
        let deadline = started + domain.turnDeadline
        let seam = self.seam
        guard let states = await AskDeadline.read(until: deadline, on: clock, { await seam.tierStates() }) else {
            // Out of time, or a caller that let go, which needs no line.
            if !Task.isCancelled { log.routing("prewarm ran out of time reading which tier can serve") }
            return
        }
        guard warmMayGoOn(id), let tier = askServableTiers(from: states).first,
              warmIsForTheDraft || tier == .onDevice
        else { return }

        if let kept = conversation, await kept.canGoOn(on: tier, deadline: deadline, setup: setup, knowing: cardOutcomes) {
            // On the model that generates, which the box names: a warm of a
            // kept session on Private Cloud Compute has no documented cost to
            // its quota, and isn't risked.
            guard kept.open.tier == .onDevice, warmMayGoOn(id) else { return }
            await warmer.warm(kept, deadline: deadline)
            return
        }

        let record = threadRecord
        guard warmMayGoOn(id), !record.isEmpty || warmIsForTheDraft else { return }
        // One already waiting is for this record (`AskWarms.take`), and left
        // alone while it is young enough to take.
        if let waiting = warms.waiting, waiting.isYoung(at: clock.now()) { return }
        let made = await warmer.make(
            on: tier, seededWith: record, started: started, deadline: deadline,
            threadCollector: { self.threadCollector }, mayGoOn: { self.warmMayGoOn(id) }
        )
        // **Asked again, now that it is warmed**, and, for a thread that has
        // said nothing, whether a screen still wants it: the last screen gone
        // while this was being made found no warm to let go, and this one,
        // kept, would outlive them all.
        guard let made, warmMayGoOn(id), made.seed != nil || warms.isWanted else { return }
        warms.keep(made)
    }

    private var filler: AskFormFiller { AskFormFiller(seam: seam, clock: clock) }

    // MARK: - Lifecycle

    /// End the chat, for New Chat: the turn in flight is stopped, a question
    /// waiting for it stands down, a warm being made is stopped, and the kept
    /// conversation, the warm session and any recap are dropped. The stopped
    /// turn writes nothing back as it winds down, so the next question starts
    /// a new conversation, and no follow-up chip refers to the chat it ended.
    public func reset() async {
        inFlight?.task.cancel()
        warms.stopMaking()
        chat &+= 1
        // A question waiting out the stopped turn was asked of the chat this
        // ends. It wakes to a newer number and stands down, rather than run as
        // the next chat's first question.
        newestQuestion &+= 1
        conversation = nil
        warms.forget()
        restoredRecord = []
        restoredCollector = nil
        cardOutcomes = [:]
        (asked, declined) = (nil, nil)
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
            AskRecordedExchange(restoring: $0, shape: setup.replyShape)
        }
        if !record.isEmpty, restoredCollector == nil, record.map(\.tail) == threadRecord.map(\.tail) {
            if warmsBetweenTurns, warms.making == nil, warms.waiting == nil { startWarm(.resume) }
            return
        }
        restoredRecord = record
        restoredCollector = nil
        // A chat left on a few actions to choose from can still be told which.
        if let last = tail.last, let choices = last.choices, let actions = domain.chatActions {
            asked = AskOrderQuestion(restoring: choices, of: AskPrompt.asked(last.question), in: actions)
        }
        // The warm went with the record it was built for.
        warms.forget()
        if warmsBetweenTurns { startWarm(.resume) }
    }

    /// What became of a card the thread put up, so what the model reads of that
    /// turn from the next question on is true: that this was offered, and
    /// whether it was done, or done and undone. A kept session that was told
    /// something else doesn't go on, so the next question starts a new one
    /// (`AskConversation.canGoOn`). One that lands while a turn is in flight is
    /// told from the question after it on, that turn's own card included.
    /// Ignored for a card neither the engine's record nor its session holds.
    public func noteOutcome(_ outcome: AskProposalOutcome, of proposal: AskProposal) {
        // A turn's card is on the reader's screen before the turn has put its
        // exchange in the record.
        guard inFlight != nil || threadRecord.contains(where: { $0.tail.card?.id == proposal.id })
                || conversation?.tells(of: proposal.id) == true else { return }
        cardOutcomes[proposal.id] = outcome
        // The warm was seeded with the record as it was.
        warms.forget()
        if warmsBetweenTurns, inFlight == nil { startWarm(.turnEnd) }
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
    /// left, empty or only whitespace, and no photo throws
    /// `AskError.couldNotAnswer` before any tier is asked, with no event
    /// before it. A photo alone is a question: it goes with its words empty,
    /// and `deterministicAnswer(for:)` isn't asked about it.
    ///
    /// A `.standalone` turn stands apart: it doesn't stop the turn in flight,
    /// and `stop()`, `reset()` and a newer question don't stop it. Only
    /// letting its stream go does. It leaves the thread's warm alone, one
    /// being made or one waiting (`warmThread`): it builds a session of its
    /// own and records nothing the warm was built from.
    public nonisolated func ask(
        _ question: String,
        mode: AskTurnMode = .conversation
    ) -> AsyncThrowingStream<Event, any Error> {
        ask(question, mode: mode, images: [])
    }

    /// Ask a question the reader attached photos to. The stream ends as
    /// `ask(_:mode:)`'s does.
    ///
    /// **The photos go to whichever tier takes the turn**, the on-device
    /// model wherever it can serve (house rule 1), on a fresh session, a
    /// continued one and a rolled-over one alike, with a line in the prompt
    /// that says so, and to the tier a hand-down or a hand-over lands on too.
    /// Apple's "Analyzing images with multimodal prompting" analyzes images
    /// "with the on-device model first". A model that can't take a photo
    /// fails the turn with `AskError.photosNotSupported`, which nothing hands
    /// on: it would fail the same way every turn.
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
        ask(question, mode: mode, images: images, scope: scope, drawn: AskDrawn())
    }

    /// `ask(_:mode:images:scope:)`, with what the screen knows of the request
    /// beside its words. A domain with `AskDomain.chatActions` reads each
    /// request for an order first, in the languages it says to
    /// (`AskChatActions.readsOrders`); for any other this changes nothing.
    ///
    /// - Parameters:
    ///   - isStarter: the app wrote it, such as a starter
    ///     (`AskDomain.starters(overview:window:)`). It is known for a
    ///     question, so it isn't read for an order.
    ///   - undoable: the thread's cards whose change can be undone, newest
    ///     first: what "undo that" and "undo everything" are answered with, on
    ///     a card that names them (`AskProposal.undoes`). With nil the chat
    ///     says that Undo is on each change's own card.
    public nonisolated func ask(
        _ question: String,
        mode: AskTurnMode,
        images: [AskImageAttachment],
        scope: String?,
        isStarter: Bool,
        undoable: [AskProposal]?
    ) -> AsyncThrowingStream<Event, any Error> {
        ask(
            question, mode: mode, images: images, scope: scope,
            notes: AskQuestionNotes(isStarter: isStarter, undoable: undoable), drawn: AskDrawn()
        )
    }

    /// Ask for the next change of a request that asked for several
    /// (`AskTurnEvent.furtherChanges(_:)`), once the turn before it is over.
    /// `further` are those still to come after it. It is read as any request is,
    /// by its title first, but for more changes in it. The stream ends as
    /// `ask(_:mode:)`'s does.
    public nonisolated func ask(
        change: String,
        before further: AskFurtherChanges?,
        scope: String?,
        undoable: [AskProposal]?
    ) -> AsyncThrowingStream<Event, any Error> {
        ask(
            change, mode: .conversation, images: [], scope: scope,
            notes: AskQuestionNotes(undoable: undoable, isOneOfSeveral: true, further: further), drawn: AskDrawn()
        )
    }

    /// Put a card on the thread that the reader chose for themselves, from the
    /// list of what the chat can do, with no model asked: the stream is its
    /// `.answer` alone, with no `.tier` before it, and it works where no tier can
    /// serve. It takes a turn's place as a question does, and ends as `ask(_:mode:)`'s
    /// stream ends.
    ///
    /// The thread remembers it as it does a card a request came to
    /// (`AskDomain.chatActions`), so the next question knows what was offered
    /// and, from `noteOutcome(_:of:)`, what became of it.
    ///
    /// - Parameters:
    ///   - card: what to offer (`AskActionList.proposal(for:)`).
    ///   - titles: the things it is about, which "it" can mean next.
    ///   - question: what the turn says was asked.
    public nonisolated func offer(
        _ card: AskProposal, about titles: [String], for question: String
    ) -> AsyncThrowingStream<Event, any Error> {
        stream { engine, continuation in
            await engine.run(
                question, mode: .conversation, images: [], scope: nil, notes: AskQuestionNotes(chosen: (card, titles)),
                drawn: AskDrawn(), continuation: continuation
            )
        }
    }

    /// `ask(_:mode:images:scope:)`, for a caller that reads the turn's own
    /// state once it is over: `AskEval`, its last generation's stats.
    nonisolated func ask(
        _ question: String,
        mode: AskTurnMode,
        images: [AskImageAttachment],
        scope: String?,
        notes: AskQuestionNotes = AskQuestionNotes(),
        drawn: AskDrawn<Row>
    ) -> AsyncThrowingStream<Event, any Error> {
        stream { engine, continuation in
            await engine.run(
                question, mode: mode, images: images, scope: scope, notes: notes, drawn: drawn, continuation: continuation
            )
        }
    }

    /// The stream one turn is run into, which stops with its reader.
    private nonisolated func stream(
        _ run: @escaping @Sendable (AskEngine, AsyncThrowingStream<Event, any Error>.Continuation) async -> Void
    ) -> AsyncThrowingStream<Event, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task { await run(self, continuation) }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(
        _ question: String,
        mode: AskTurnMode,
        images: [AskImageAttachment],
        scope: String?,
        notes: AskQuestionNotes,
        drawn: AskDrawn<Row>,
        continuation: AsyncThrowingStream<Event, any Error>.Continuation
    ) async {
        // Asked before the settle as well as after it. A stream its reader has
        // already let go wants no turn, and settling for it would cancel the
        // newer turn that replaced it, which can reach the actor first.
        guard !Task.isCancelled else {
            continuation.finish(throwing: CancellationError())
            return
        }
        var ticket: Int?
        if mode.joinsThread {
            newestQuestion &+= 1
            let taken = newestQuestion
            ticket = taken
            // **A question never waits on a warm** (`warmThread`): the warm
            // being made is stopped, not awaited, before the turn in flight is
            // settled, so neither its build, its counts, its seed nor its
            // prewarm stands between this question and its answer.
            warms.stopMaking()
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
        let work = Task {
            try await self.turn(
                question, mode: mode, images: images, scope: scope, notes: notes, chat: chat, drawn: drawn,
                continuation: continuation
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
            // On the device alone (`warmThread`): a session that can go on is
            // warmed with its next follow-up's opening, and one that can't is
            // replaced by a seeded warm, while the reader reads. In a task of
            // the engine's own, which the stream's finish doesn't wait on.
            if warmsBetweenTurns { startWarm(.turnEnd) }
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
        notes: AskQuestionNotes,
        chat: Int,
        drawn: AskDrawn<Row>,
        continuation: AsyncThrowingStream<Event, any Error>.Continuation
    ) async throws {
        // A turn stopped before it began asks nothing.
        try Task.checkCancellation()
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
        // As the reader saw it. Everything after this, the prompts, the
        // planner, the tail a recap is made from, takes this question.
        let written = AskPrompt.asked(rawQuestion)
        let declined = mode.joinsThread && notes.chosen == nil ? asksAgain(written) : nil
        let question = declined?.request ?? written
        // The changes that waited on what they declined come after its answer.
        if let further = declined?.further { continuation.yield(.furtherChanges(further)) }
        // A photo can be the whole question: its words are empty, and nothing
        // is written for the reader in their place.
        guard !question.isEmpty || !images.isEmpty else { throw AskError.couldNotAnswer }
        var turn = AskEngineTurn(
            question: question, mode: mode, images: images, scope: scope, chat: chat, started: started,
            deadline: deadline, drawn: drawn, continuation: continuation, notes: notes
        )

        // 0. A card the reader chose for themselves: there is nothing to read
        //    and no one to ask.
        if let chosen = notes.chosen { return settle(.card(chosen.card, about: chosen.titles), of: turn) }

        // 1. The answer to a value the app asked for, and then an order that is its
        //    card's own title, word for word. Code tells each, so it waits for no
        //    tier, and is a card where none can serve. Before the app's own answer,
        //    which would otherwise have to tell them too, so as to leave them
        //    alone. A title that leaves something to ask comes after that answer.
        if let answered = try await answer(in: turn) {
            log.pick(answered.report)
            return settle(answered.step, of: turn)
        }
        //    From here the turn is about one change, where it asked for several.
        let titled = try await orderByTitle(in: &turn)
        if let titled, !titled.step.isQuestion {
            log.pick(titled.report)
            return settle(titled.step, of: turn)
        }
        // Any other request can still be the answer, in words only a model reads.
        if titled == nil, isAnswer(turn) { turn.answering = answerTaker(for: turn)?.answering }

        // 2. An answer the app can give without a model. Small talk, and the
        //    starters on a device where nothing can serve.
        //
        //    **A throw is the host's failure, not a tier's**, as the domain's
        //    search's is: no tier has been asked, so none is cooled and
        //    nothing is handed down, and the question isn't passed to a model
        //    either, which would answer it without the card the domain meant
        //    it to have. An `AskError` the domain chose, and a stop, go on as
        //    they are.
        let domain = self.domain, request = turn.question
        let reached: AskAnswer<Row>??
        do {
            // Not for a photo alone: there are no words to answer, and an
            // answer without a model would not have seen the picture.
            reached = try await AskDeadline.run(until: deadline, on: clock) {
                request.isEmpty ? nil : try await domain.deterministicAnswer(for: request)
            }
        } catch {
            throw setup.read(error, from: nil, "the domain's answer without a model failed")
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
            let held = setup.heldToTheCollectorsLimits(deterministic, from: "the domain's answer without a model")
                .cappingTiles()
                .replacing(followUps: AskAnswer<Row>.dedupedFollowUps(deterministic.followUps))
            if mode.joinsThread { asked = nil }
            continuation.yield(.answer(held.replacing(basis: held.basis ?? setup.basis(for: held))))
            return
        }

        //    Then a title's question, for a reader no order is read for, where code can
        //    read all of the answers (`AskOrderStep.isAnsweredByCode`): it waits for no
        //    tier either. Any other goes on to 4.
        if let titled, titled.step.isAnsweredByCode, domain.chatActions?.readsOrders(in: setup.locale) == false {
            log.pick(titled.report)
            return settle(titled.step, of: turn)
        }

        // 3. Who can serve, from ONE read, inside the turn's deadline: the read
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
            return try askAgain(turn, for: AskError.modelUnavailable(why))
        }
        continuation.yield(.tier(tier))
        if let held, held.quotaReached {
            // A spent quota is asked nothing: until its reset every request
            // could only fail as the quota, and each would spend one. A
            // cooldown on top changes nothing, since lifting it leaves the
            // quota spent. The turn is still the tier's, as the caption says,
            // and fails as its quota, which puts up the screen's banner with
            // the reset the mirror holds. The mirror is refreshed for it.
            log.routing("\(tier.rawValue) is out of quota, with no tier below that can serve — asking nothing until its reset")
            refreshStatusAside()
            return try askAgain(turn, for: AskError.quotaReached(resetDate: await status.resetDate))
        }
        if held != nil {
            // A cooldown is asked through: the network that went out may be
            // back, and a tier that is back answers. One still out fails the
            // turn as unreachable, and cools the tier again.
            log.routing("\(tier.rawValue) chosen though it is held, with no tier below that can serve")
        } else {
            log.routing(
                "\(tier.rawValue) chosen (servable: \(servable.map(\.rawValue).joined(separator: ", ")))",
                for: .tierChosen
            )
        }

        // 4. An order, where the domain has actions: read ahead of the
        //    session and carried to its card by code. Anything else, and
        //    whatever couldn't be read, goes on to the session.
        if let step = try await order(in: turn, titled: titled, onDevice: servable.contains(.onDevice)) {
            // The device's model read it, whichever tier would have answered.
            if tier != .onDevice { continuation.yield(.tier(.onDevice)) }
            settle(step, of: turn)
            refreshStatusAside()
            return
        }

        // 5. The question, on the tier.
        //
        // The tier a failure hands the turn on to, once (`askHandsOver`): up to
        // Private Cloud Compute when the device's window can't hold the turn,
        // or down from Private Cloud Compute when it goes out.
        let fallback = servable.dropFirst().first
        // What the thread has said, as this turn found it. Taken here because
        // either path the first attempt takes gives it up before a hand-down
        // can ask: a kept session is dropped with it, and a fresh one drops the
        // kept session before it streams.
        let threadRecord = mode.joinsThread ? self.threadRecord : []
        let threadCollector = mode.joinsThread ? self.threadCollector : nil

        do {
            try await attempt(turn, on: tier)
        } catch let stop as CancellationError {
            throw stopped(stop, turn, on: tier)
        } catch let unsaid as AskValueUnsaid {
            refreshStatusAside()
            return try askAgain(turn, on: tier, for: unsaid)
        } catch let raw {
            // An announced outage on Private Cloud Compute hands the turn
            // down once, and an overflow on the device hands it over once
            // (`askHandsOver`). The caption the reader is looking at names the
            // fallback from its `.tier` event, so the cooldown and the
            // mirror's refresh go beside the turn, not ahead of it: both can
            // wait on the tier that just went out, and on a stalled network
            // that wait would hold the very answer the hand-down is for.
            //
            // Anything else (a refusal, an ungrounded answer, a request the
            // model can't take) fails where it stands: another model reaches
            // the same verdict, or would only overrule this one's mistake,
            // and the reader would just be told it slower. A tier the
            // deadline found silent fails where it stands too, with no time
            // left to hand on, and cools.
            let (error, cools) = failure(raw, on: tier)
            guard let fallback, askHandsOver(error, from: tier) else {
                refreshStatusAside(notingTransportFailureOn: cools)
                return try askAgain(turn, for: error)
            }
            let handsOver = tier == .onDevice
            // House rule 5's one exception takes the prose back only for an
            // attempt with time to draw its own. With less than
            // `restartFloor` left the fallback would more likely draw nothing
            // than something, so the failure renders under what was drawn,
            // as it does with no tier to hand down to.
            if turn.keepsWhatItDrew(at: clock.now()) {
                log.routing(handsOver
                    ? "\(tier.rawValue) outgrew its window with too little time left to hand over — keeping what it drew"
                    : "\(tier.rawValue) went out with too little time left to hand down — keeping what it drew")
                refreshStatusAside(notingTransportFailureOn: cools)
                throw error
            }
            // A session is bound to its model, so the conversation cannot move
            // with the turn: it is dropped and the question is asked on the
            // fallback as the first of a new one. What the thread had said goes
            // along, the way a restored thread's does — a follow-up or an
            // "Another pick" handed on still knows what it follows.
            // A standalone turn never held the thread's session, so it has none
            // to give up.
            if mode.joinsThread, isCurrent(chat) {
                restoredRecord = threadRecord
                restoredCollector = threadCollector
                conversation = nil
            }
            refreshStatusAside(notingTransportFailureOn: cools)
            if handsOver {
                log.routing("\(tier.rawValue) outgrew its window — handing over to \(fallback.rawValue)")
            } else {
                let outage = if case .quotaReached = error { "is out of quota" } else { "went out" }
                log.routing("\(tier.rawValue) \(outage) — handing down to \(fallback.rawValue)")
            }
            turn.restart(on: fallback)
            continuation.yield(.tier(fallback))
            do {
                try await attempt(turn, on: fallback)
            } catch let stop as CancellationError {
                throw stopped(stop, turn, on: fallback)
            } catch let unsaid as AskValueUnsaid {
                refreshStatusAside()
                return try askAgain(turn, on: fallback, for: unsaid)
            } catch let raw {
                // Read like the first tier's failures: the fallback builds a
                // session and plans the same way, and a raw error from either
                // would otherwise reach a caller such as `answerOnce` as the
                // SDK's own. Nothing is handed down twice.
                let (error, cools) = failure(raw, on: fallback)
                refreshStatusAside(notingTransportFailureOn: cools)
                return try askAgain(turn, for: error)
            }
        }
        // The mirror refreshed beside the turn: the turn is over when its
        // answer lands.
        refreshStatusAside()
    }

    // MARK: - An order

    /// The request the thread's turn asks again, where `question` says that it was
    /// for none of the actions it was offered as, with the changes that waited on
    /// it. The session then answers it as if none had been offered, so the exchange
    /// that did goes from the record. Nil where it says something else.
    private func asksAgain(_ question: String) -> (request: String, further: AskFurtherChanges?)? {
        guard let asked, let request = asked.declined(by: question) else {
            if question != declined { declined = nil }
            return nil
        }
        (self.asked, declined) = (nil, request)
        dropSession()
        if let last = restoredRecord.last?.tail, last.choices != nil, AskPrompt.asked(last.question) == request { restoredRecord.removeLast() }
        warms.forget()
        return (request, asked.further)
    }

    /// Whether the turn can be the answer to what the app asked: the reader's next
    /// words in the chat, and no photo.
    private func isAnswer(_ turn: AskEngineTurn<Row>) -> Bool {
        asked != nil && turn.mode == .conversation && !turn.notes.isStarter && turn.images.isEmpty && isCurrent(turn.chat)
    }

    private func answerTaker(for turn: AskEngineTurn<Row>) -> AskOrderTaker<Domain>? {
        domain.chatActions.map { taker(of: $0, for: turn, after: asked) }
    }

    /// What the request comes to where all of it is a value the app asked for
    /// (`AskOrderTaker.readAnswer()`).
    private func answer(in turn: AskEngineTurn<Row>) async throws -> (step: AskOrderStep, report: AskPickReport)? {
        isAnswer(turn) ? try await answerTaker(for: turn)?.readAnswer() : nil
    }

    /// Ends `turn`, whose request could be the answer to a value the app asked for,
    /// with the question once more: where `error` says that no model could read it,
    /// or that the card one made of it had a value the answer doesn't say. Throws
    /// any other error, and each one of a turn that answers nothing.
    ///
    /// The prose a model wrote beside such a card goes with it (house rule 5): it
    /// says what the card did.
    private func askAgain(_ turn: AskEngineTurn<Row>, on tier: AskTier? = nil, for error: any Error) throws {
        guard let question = turn.answering?.question else { throw error }
        if error is AskValueUnsaid {
            log.routing("a card had a value the answer doesn't say — asking for it again")
            if let tier, !turn.drawn.prose.isEmpty { turn.restart(on: tier) }
        } else {
            guard (error as? AskError)?.leavesTheRequestUnread == true, turn.drawn.prose.isEmpty else { throw error }
            log.routing("no model could read the answer to what the app asked — asking for it again")
        }
        settle(turn.goingOn(from: question, to: .asks(question)), of: turn)
    }

    /// What the request comes to where it is the title of one of the domain's
    /// cards (`AskOrderTaker.readTitle()`), in a domain that has them told so
    /// (`AskChatActions.readsTitles`). Nil for a turn that isn't read for an
    /// order for the kind of turn it is (`AskPickReport.Skip`).
    ///
    /// Where it is a few of them in one request (`AskChatActions.readsSeveral`),
    /// the turn goes on as the one for the first, which the others come after.
    private func orderByTitle(in turn: inout AskEngineTurn<Row>) async throws -> (step: AskOrderStep, report: AskPickReport)? {
        guard turn.mode == .conversation, !turn.notes.isStarter, turn.images.isEmpty, turn.question != declined,
              let actions = domain.chatActions, actions.readsTitles,
              let (titled, report) = try await taker(of: actions, for: turn, after: asked).readTitle() else { return nil }
        switch titled {
        case .order(let step): return (step, report)
        case .several(let changes):
            log.pick(report)
            turn = turn.taking(up: changes)
            if let further = turn.notes.further { turn.continuation.yield(.furtherChanges(further)) }
            // It is no answer to what the app asked before it.
            if isCurrent(turn.chat) { asked = nil }
            return try await orderByTitle(in: &turn)
        }
    }

    private func taker(of actions: AskChatActions, for turn: AskEngineTurn<Row>, after question: AskOrderQuestion?) -> AskOrderTaker<Domain> {
        AskOrderTaker(
            setup: setup, turn: turn, actions: actions, parts: actions.parts(), filler: filler, question: question,
            last: threadRecord.last?.tail
        )
    }

    /// What the request comes to where it is an order (`AskOrderTaker`), or nil
    /// where it is the session's to answer. Nil at once for a domain with no
    /// actions, and for one that has no order read in the reader's language.
    ///
    /// - Parameter titled: what it came to by its title, with something left to
    ///   ask (`orderByTitle(in:)`): that is then what it comes to.
    private func order(
        in turn: AskEngineTurn<Row>, titled: (step: AskOrderStep, report: AskPickReport)?, onDevice: Bool
    ) async throws -> AskOrderStep? {
        // What the app asked is asked of the chat's next request alone, however
        // that one is read.
        let question = turn.mode.joinsThread ? asked : nil
        if turn.mode.joinsThread { asked = nil }
        guard let actions = domain.chatActions, !actions.isEmpty else { return nil }
        // The language each form's instructions would open with (`AskPicker.instructions`).
        let language = (setup.locale ?? .current).language
        if let why = AskPickReport.Skip(of: turn, for: actions, language: language, onDevice: onDevice) {
            log.pick(AskPickReport(outcome: .skipped(why), duration: .zero))
            return nil
        }
        guard !turn.mode.joinsThread || turn.question != declined else {
            log.pick(AskPickReport(outcome: .skipped(.choice), duration: .zero))
            return nil
        }
        if let titled {
            log.pick(titled.report)
            return titled.step
        }
        do {
            return try await taker(of: actions, for: turn, after: question).run()
        } catch {
            // Stopped or out of time, it is sent again, and Try Again sends the
            // same: it is still the answer to what was asked.
            if let question, isCurrent(turn.chat) { asked = question }
            throw error
        }
    }

    /// Ends the turn with what its order came to, and puts that in the
    /// thread's record.
    ///
    /// The kept session heard none of it, so it goes, as it does after a card
    /// a tool put up, and the next question's is seeded with the record while
    /// the reader reads.
    private func settle(_ step: AskOrderStep, of turn: AskEngineTurn<Row>) {
        var answer = AskAnswer<Row>(text: "")
        var titles: [String] = []
        var question: AskOrderQuestion?
        switch step {
        case .card(let card, let about): (answer, titles) = (AskAnswer(text: "", proposal: card), about)
        case .asks(let asks):
            (answer, question) = (AskAnswer(text: asks.text, followUps: asks.choices.map(\.title)), asks)
            (answer.choices, answer.form, answer.asksBack) = (asks.kept, asks.form, true)
            titles = (asks.offered ?? []).flatMap(\.titles).uniqued()
            question?.further = asks.further ?? turn.notes.further
        case .says(let line): answer = AskAnswer(text: line)
        case .unfound(let name): answer = AskAnswer(text: AskOrderLines.notFound(name))
        case .cannot(let line): (answer, answer.leadsToActions) = (AskAnswer(text: line), true)
        }
        answer = setup.heldToTheCollectorsLimits(answer, from: "an order's card")
        if isCurrent(turn.chat) {
            asked = question
            dropSession(adding: (AskRecordedExchange(ordering: turn.question, answer: answer, shape: setup.replyShape), titles))
            warms.forget()
        }
        turn.continuation.yield(.answer(answer))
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
    private func stopped(_ stop: CancellationError, _ turn: AskEngineTurn<Row>, on tier: AskTier) -> CancellationError {
        logIfCancelledFromBelow(stop, on: tier)
        if turn.mode.joinsThread, isCurrent(turn.chat) {
            dropSession(adding: stoppedExchange(turn, on: tier), collector: turn.drawn.asked?.collector)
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
    /// the stream's in `AskGeneration`, because a follow-up's overflow has to
    /// be a typed `.contextTooLarge` before `goOn` can roll it over, and the
    /// grounded retry's planner in `AskAppSearch`. A router's on-device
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
        let error = setup.triaged(raw, on: tier)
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
            restoredCollector = collector ?? kept.open.collector
        } else if let stopped {
            restoredRecord = AskContinuation.appending(stopped.exchange, widenedWith: stopped.referent, to: restoredRecord)
            if let collector { restoredCollector = collector }
        }
        conversation = nil
    }

    /// The exchange a stopped turn leaves in the record: its question, the
    /// prompt its generation was sent and the prose it had drawn, which the
    /// reader keeps as its answer, with no tiles and no chips, which they
    /// were never shown, and the domain's referent of that prose among the
    /// rows it had read, as AskUI's store keeps the stopped answer. Its tool
    /// entries are its session's, read when a seed is written. Nil when it
    /// drew nothing.
    private func stoppedExchange(
        _ turn: AskEngineTurn<Row>, on tier: AskTier
    ) -> (exchange: AskRecordedExchange, referent: [String])? {
        let (question, drawn) = (turn.question, turn.drawn)
        let prose = drawn.prose
        guard AskContinuation.entersTail(tier: tier, prose: prose) else { return nil }
        let answer = AskAnswer<Row>(text: prose, matches: drawn.rows, isTruncated: true)
        let asked = drawn.asked
        let exchange = AskRecordedExchange(
            tail: AskThreadTail(question: question, answer: prose, rowTitles: []),
            exchange: AskExchange(
                prompt: asked?.prompt ?? AskPrompt.fencedQuestion(question),
                reply: AskExchange.shown(answer, showsEveryMatch: false),
                shape: setup.replyShape
            ),
            session: asked?.session,
            appRetrieved: asked?.appRetrieved ?? false
        )
        return (exchange, domain.referent(from: answer))
    }

    /// The least of the turn's deadline a hand-down, a hand-over or a
    /// rollover needs left before it takes back prose already drawn: ten
    /// seconds.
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
    public nonisolated static var restartFloor: Duration { AskContinuation.restartFloor }

    // MARK: - An attempt

    /// One attempt on one tier: continue the kept conversation, or build a
    /// new session, seed it with the thread's record or open it with a recap,
    /// and stream it. `seeds` false opens it with a recap whatever the
    /// session can do: the second try of a seed that overflowed.
    private func attempt(_ turn: AskEngineTurn<Row>, on tier: AskTier, seeds: Bool = true) async throws {
        let scopeLine = turn.scope.flatMap { domain.scopeLine(for: $0) }
        // A standalone turn always builds its own session.
        let joinsThread = turn.mode.joinsThread
        if joinsThread, let kept = conversation, await kept.canGoOn(
            on: tier, deadline: turn.deadline, setup: setup, knowing: cardOutcomes
        ) {
            // A warm built to replace this conversation (`warmThread`) is
            // let go: the conversation goes on after all.
            warms.forget()
            if try await goOn(with: kept, for: turn, on: tier, scopeLine: scopeLine) { return }
        }

        // A new session on this tier (`AskFreshAttempt`). The record survives
        // the session it was said on, and a thread read back from disk
        // carries the one it had before this process began.
        let carried = joinsThread ? threadRecord : []
        let carriedRows = joinsThread ? threadCollector : nil
        // The session goes before the new one is built, and the record it
        // carried waits in `restoredRecord`: if the new one fails, Try Again
        // still starts from what the thread said.
        if joinsThread, isCurrent(turn.chat) { dropSession() }

        let open: AskOpenSession<Row>
        var warmed: AskSeed?
        if joinsThread, isCurrent(turn.chat), let warm = warms.take(for: tier, seeds: seeds, at: clock.now()) {
            // With the collector and the relay its tools hold. Minting new
            // ones here would leave every tool reporting into an object
            // nobody listens to.
            (open, warmed) = (warm.open, warm.seed)
        } else {
            guard let made = try await maker.make(for: tier, isConversation: joinsThread, deadline: turn.deadline) else {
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
            open = made
        }
        let fresh = AskFreshAttempt(
            setup: setup, maker: maker, seeder: seeder, turn: turn, tier: tier, scopeLine: scopeLine,
            open: open, warmed: warmed, carried: carried, carriedRows: carriedRows, seeds: seeds
        )
        guard let answered = try await fresh.run() else { return try await attempt(turn, on: tier, seeds: false) }

        if joinsThread, isCurrent(turn.chat) {
            let (generation, generated) = (answered.generation, answered.generated)
            // Kept for its record even when the deadline gave up on a
            // generation on it: the next question builds a new session and
            // seeds it. Kept under the tier asked for, which is what the next
            // turn asks for and continues by; the box says what the session
            // runs on.
            var kept = AskConversation(
                tier: tier, open: generation.open, turns: 1, record: carried, appRetrieved: answered.appRetrieved,
                needsFreshSession: generated.session != .goesOn, holdsItsAnswer: generated.session != .isLost,
                lastReferent: domain.referent(from: generated.answer), toldCards: carried.map(\.tail).filter { $0.card != nil }
            )
            kept.remember(await generation.exchange(of: generated, appRetrieved: answered.appRetrieved))
            // Asked again, as `goOn` asks after its own: New Chat can end the
            // chat while the exchange is read.
            guard isCurrent(turn.chat) else { return }
            conversation = kept
            // The restored record lives on in this conversation's own now.
            restoredRecord = []
            restoredCollector = nil
        }
    }

    /// The question asked on `kept`'s own session, as its next follow-up, or
    /// false where the conversation outgrew the window, for `attempt` to ask
    /// it again on a new session.
    private func goOn(
        with kept: AskConversation<Row>, for turn: AskEngineTurn<Row>, on tier: AskTier, scopeLine: String?
    ) async throws -> Bool {
        var kept = kept
        let open = kept.open
        // The caption names the model the kept session runs on, as the turn
        // that built it did, and its photos go by that model too.
        if open.tier != tier { turn.continuation.yield(.tier(open.tier)) }
        let photos = turn.photos(for: open.tier, log: log)
        let generation = AskGeneration(
            setup: setup, turn: turn, open: open,
            prompt: .followUp(
                turn, scopeLine: scopeLine, referent: kept.lastReferent, photoLines: photos.lines,
                languageLine: open.languageLine
            ),
            photos: photos.sent, isFollowUp: true, appRetrieved: kept.appRetrieved
        )
        do {
            let generated = try await generation.run()
            kept.turns += 1
            kept.lastReferent = domain.referent(from: generated.answer)
            kept.remember(await generation.exchange(of: generated, appRetrieved: false))
            // A generation the deadline gave up on may still be writing on
            // this session, and a second request on it throws
            // `concurrentRequests`; a runaway's is on it, or, stopped, rolled
            // back out of it with the turn it answered (`AskRunaway`): the
            // next question builds a new session and seeds it with the
            // record, which holds the reply the reader saw and never the
            // runaway.
            if generated.session != .goesOn { kept.needsFreshSession = true }
            kept.holdsItsAnswer = generated.session != .isLost
            if isCurrent(turn.chat) { conversation = kept }
            return true
        } catch is CancellationError {
            // `turn` drops the session and keeps the thread's record.
            throw CancellationError()
        } catch let error as AskError where error == .contextTooLarge {
            // Reactive rollover: the transcript outgrew the window. `attempt`
            // starts over with this question on a new session, seeded with
            // what of the record fits, once, unasked. What the overflowing
            // generation drew is thrown away with it, so the stream says so,
            // as the grounded retry does: unsaid, that prose would stay on
            // screen until the fresh session's first words replaced it, and be
            // what a Stop before them kept.
            // With too little time left to draw a new answer, the overflow is
            // the turn's error and renders under the prose, as for a hand-down
            // (`restartFloor`).
            if turn.keepsWhatItDrew(at: clock.now()) {
                log.routing("conversation outgrew \(tier.rawValue)'s window with too little time left to roll over — keeping what it drew")
                if isCurrent(turn.chat) { conversation?.needsFreshSession = true }
                throw error
            }
            log.routing("conversation outgrew \(tier.rawValue)'s window — rolling over")
            turn.restart(on: tier)
            return false
        } catch {
            // A failed follow-up leaves the conversation standing, marked so
            // the next turn starts a new session seeded with its record. A
            // tier outage goes further: `turn` drops the conversation to hand
            // the turn down.
            if isCurrent(turn.chat) { conversation?.needsFreshSession = true }
            throw error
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
    /// asked on it yet, a stopped turn, an answer whose exchange its session
    /// rolled back or may still be writing (a card, a runaway the engine
    /// stopped, a generation or a refine pass the deadline let go of), an
    /// older turn, an answer the domain gave without a model or a caller
    /// where no attachment is kept (the caller says those last three through
    /// `isLatestTurn`), and a verdict that arrives once the next question is
    /// already running.
    public func recordFeedback(_ feedback: AskFeedback, isLatestTurn: Bool) async -> Data? {
        log.feedback(feedback)
        guard isLatestTurn, inFlight == nil, let conversation, conversation.holdsItsAnswer else { return nil }
        return await conversation.open.session.feedbackAttachment(sentiment: feedback.sentiment)
    }
}

#endif
