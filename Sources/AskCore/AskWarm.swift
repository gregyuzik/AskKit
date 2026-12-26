#if canImport(FoundationModels) && !os(tvOS)

/// What asked for a warm (`AskEngine.warmThread`): the draft beginning
/// (`prewarm()`), which builds on either tier, or a turn's end or a thread
/// read back (`resume(from:)`), which build on the device alone.
nonisolated enum AskWarmTrigger {
    case draft, turnEnd, resume
}

/// A session built ahead of the question that takes it (`AskWarmer`), and the
/// seed it holds.
nonisolated struct AskWarm<Row: AskRow>: Sendable {
    let startedAt: ContinuousClock.Instant
    /// The tier asked for, which the next question asks for and takes it by.
    let tier: AskTier
    let open: AskOpenSession<Row>
    /// What of the thread's record the session was seeded with, the thread's
    /// rows carried into its collector. Nil for a thread that had said
    /// nothing, whose session the question that takes it seeds as any new one.
    let seed: AskSeed?

    /// A warm session is worth taking for this long. Past it the KV cache has
    /// likely been evicted anyway and a fresh build is honest.
    static var maxAge: Duration { .seconds(300) }

    /// Whether the warm is still worth taking.
    func isYoung(at now: ContinuousClock.Instant) -> Bool { now - startedAt < Self.maxAge }
}

/// The thread's warms: the one waiting for its question, the one being made,
/// and whether a screen wants one. The engine's state, and the rules each is
/// kept or let go by; whether a warm may go on is the engine's to say, which
/// has the turn in flight (`AskEngine.warmMayGoOn`).
nonisolated struct AskWarms<Row: AskRow> {
    /// A warm being made: its task, which a question, New Chat and
    /// `AskEngine.settledWarm()` reach; its number, so one replaced or stopped
    /// never writes over what came after it; and what asked for it, which
    /// `prewarm()` makes the draft.
    struct Making {
        let id: Int
        fileprivate(set) var trigger: AskWarmTrigger
        let task: Task<Void, Never>
    }

    /// The warm session waiting, if any.
    private(set) var waiting: AskWarm<Row>?
    /// The warm being made, if any, cleared as it ends.
    private(set) var making: Making?
    /// The number the last warm took.
    private var count = 0
    /// Whether a screen wants a warm: `prewarm()` says so and
    /// `forgetWarmIfEmpty()` takes it back. A warm for a thread that has
    /// said nothing, landing once nobody wants it, is dropped.
    var isWanted = false

    // MARK: - The one waiting

    /// The warm a new session on `tier` takes, or nil; the warm is let go
    /// either way. `seeds` false (a seed that overflowed, opened with a recap
    /// instead) takes no seeded warm.
    ///
    /// **Always for the thread's record as it stands.** Whatever changes the
    /// record lets the warm go, or stops the one being made: a question
    /// (here, or as a kept conversation goes on), a thread read back
    /// (`AskEngine.resume(from:)`) and New Chat (`AskEngine.reset()`).
    mutating func take(for tier: AskTier, seeds: Bool, at now: ContinuousClock.Instant) -> AskWarm<Row>? {
        defer { self.waiting = nil }
        guard let waiting, waiting.tier == tier, waiting.isYoung(at: now), waiting.seed == nil || seeds else { return nil }
        return waiting
    }

    mutating func keep(_ warm: AskWarm<Row>) { waiting = warm }

    mutating func forget() { waiting = nil }

    // MARK: - The one being made

    /// The warm being made is the draft's from here, or false where there is
    /// none, or only one already stopped.
    mutating func takeUpForTheDraft() -> Bool {
        guard let making, !making.task.isCancelled else { return false }
        self.making?.trigger = .draft
        return true
    }

    /// The number of a new warm, which replaces any being made.
    mutating func number() -> Int {
        stopMaking()
        count &+= 1
        return count
    }

    /// The warm numbered `id` is being made in `task`.
    mutating func started(_ id: Int, for trigger: AskWarmTrigger, in task: Task<Void, Never>) {
        making = Making(id: id, trigger: trigger, task: task)
    }

    /// Stops the warm being made, without waiting for it. It keeps nothing.
    func stopMaking() { making?.task.cancel() }

    /// The warm numbered `id` has ended.
    mutating func ended(_ id: Int) {
        if making?.id == id { making = nil }
    }
}

/// Makes the next question's session ready ahead of it: the building, the
/// seeding and the prewarming, each inside a deadline of the caller's. What to
/// make ready, and whether to keep it, is the engine's (`AskEngine.warmThread`).
nonisolated struct AskWarmer<Domain: AskDomain>: Sendable {
    typealias Row = Domain.Row

    let setup: AskEngineSetup<Domain>
    let maker: AskSessionMaker<Domain>
    let seeder: AskSeeder

    /// Warms `kept`'s own session with the opening its next follow-up's
    /// prompt has. Nothing is built beside it.
    func warm(_ kept: AskConversation<Row>, deadline: ContinuousClock.Instant) async {
        let prefix = AskContinuation.followUpPromptOpening(recap: nil, lead: "", referentTitles: kept.lastReferent)
        if !(await prewarm(kept.open.session, prefix: prefix, deadline: deadline)), !Task.isCancelled {
            setup.log.routing("prewarm ran out of time warming the kept \(kept.tier.rawValue) session")
        }
    }

    /// A new session for a question on `tier`, seeded with `record` where the
    /// thread has said something, and warmed with the opening of the prompt
    /// the question will send on it; or nil, where it couldn't be built, or
    /// refused the seed, or ran out of time.
    ///
    /// `mayGoOn` is asked after every suspension that writes to the session
    /// next, and a warm that may not is given up. The caller asks once more
    /// before it keeps what this returns. `threadCollector` is read as the
    /// thread's rows are carried over, not before: it is the caller's state,
    /// and both closures run on its actor.
    func make(
        on tier: AskTier,
        seededWith record: [AskRecordedExchange],
        started: ContinuousClock.Instant,
        deadline: ContinuousClock.Instant,
        threadCollector: () -> AskCollector<Row>?,
        mayGoOn: () -> Bool
    ) async -> AskWarm<Row>? {
        let made: AskOpenSession<Row>?
        do {
            made = try await maker.make(for: tier, isConversation: true, deadline: deadline)
        } catch {
            // A prewarm that can't build a session is not the reader's
            // problem: the first real turn builds its own and reports
            // properly. It is still worth a line: a prewarm failing every
            // time means every turn pays the cold cost, silently.
            if !Task.isCancelled {
                setup.log.routing("prewarm could not make a \(tier.rawValue) session: \(AskTriage.tag(for: error))")
            }
            return nil
        }
        guard let open = made, mayGoOn() else { return nil }

        var seed: AskSeed?
        var prefix = setup.domain.promptPrefix
        if !record.isEmpty {
            // **The record as it stands**, each exchange's reply as the
            // reader was shown it: one shown with no chips (stopped, cut by
            // the deadline, or read back from a thread saved before chips
            // were kept) is seeded with none, since the session is told what
            // the thread said and nothing else.
            guard let seeded = await seeder.seed(open, with: record, deadline: deadline), mayGoOn() else { return nil }
            if let threadCollector = threadCollector() {
                await open.collector.carry(threadRows: await threadCollector.rows)
            }
            seed = seeded
            // The opening a seeded session's first prompt is sent with, built
            // by the same code from the same record: the recap of what the
            // seed left out, then the referent's line
            // (`AskWrittenPrompt.followUp`).
            prefix = AskContinuation.followUpPromptOpening(
                recap: AskContinuation.recap(from: seeded.recapped, tier: tier), lead: "",
                referentTitles: record.last?.tail.rowTitles ?? []
            )
        }

        // The session's own warm, inside the same deadline: a host session
        // whose `prewarm` never returns would leave this warm forever being
        // made. One given up on is no warm to hand the next question, which
        // builds its own.
        guard await prewarm(open.session, prefix: prefix, deadline: deadline) else {
            if !Task.isCancelled { setup.log.routing("prewarm ran out of time warming its \(tier.rawValue) session") }
            return nil
        }
        return AskWarm(startedAt: started, tier: tier, open: open, seed: seed)
    }

    /// Whether `session` was prewarmed with `prefix` before the deadline, and
    /// before the caller let go.
    private func prewarm(_ session: any AskSession, prefix: String, deadline: ContinuousClock.Instant) async -> Bool {
        await AskDeadline.read(until: deadline, on: setup.clock) { await session.prewarm(promptPrefix: prefix) } != nil
    }
}

#endif
