#if canImport(FoundationModels) && !os(tvOS)

/// What was written into a new session of a thread's record, and what is left
/// for a recap to tell.
nonisolated struct AskSeed: Sendable {
    let exchanges: [AskRecordedExchange]
    let recapped: [AskThreadTail]
}

/// Seeds new sessions with what a thread has said (`AskSession.seed(_:)`):
/// for a question whose thread has no session to go on on, and for the warm
/// ahead of it.
nonisolated struct AskSeeder: Sendable {
    /// The reply shape the session answers in, whose schema its fixed cost
    /// holds.
    let replyShape: AskReplyShape
    let clock: AskClock
    let log: any AskLogSink

    /// `open`, a session just built, seeded with what of `record` fits its
    /// window (`AskContinuation.seeding(_:budget:)`): the newest exchange's
    /// tool entries read from the session it ran on
    /// where they weren't read as it was remembered (a stopped turn's), the
    /// window from the new one, and both, and the seed, inside the turn's
    /// deadline, as every read of a session is. An exchange read back from
    /// disk is written with its prompt ended as the session's prompts end
    /// (`AskRecordedExchange.seeded(endingWith:)`), so the seed's prompts
    /// follow the pattern the live ones do. The exchanges seeded and the
    /// tails left to a recap, or nil where nothing was seeded: the record
    /// fits nothing, or the session doesn't seed (`AskSession.seed(_:)`'s
    /// default).
    func seed(
        _ open: AskOpenSession<some AskRow>, with record: [AskRecordedExchange], deadline: ContinuousClock.Instant
    ) async -> AskSeed? {
        guard !record.isEmpty else { return nil }
        let (session, tier, languageLine) = (open.session, open.tier, open.languageLine)
        var record = record.map { $0.seeded(endingWith: languageLine) }
        if let source = record[record.count - 1].session {
            let entries = await AskDeadline.read(until: deadline, on: clock) { await source.newestToolEntries() ?? [] } ?? []
            record[record.count - 1].exchange = record[record.count - 1].exchange.carrying(entries)
        }
        record = record.map { $0.tellingItsCard() }
        let window = await AskDeadline.read(until: deadline, on: clock) { await session.contextSize() } ?? nil
        // **Counted where the session's model can count, estimated where it
        // can't, never a mix** (`AskSession.tokenCount(of:)`): on device,
        // with a window to plan against, the fixed cost and every exchange
        // the plan may cost, each as the seed writes it; a fixed cost or a
        // count that is nil, or past the deadline, plans the whole seed from
        // characters against the measured fixed cost
        // (`AskContinuation.onDeviceSessionCost`).
        let counted = tier == .onDevice && window != nil
            ? await countedCosts(session, record: record, deadline: deadline) : nil
        let sessionCost = counted?.fixedCost ?? AskContinuation.onDeviceSessionCost
        // The one place the engine holds a counted fixed cost: a seed on
        // device. An advisory, once a process, at notice level: the turn
        // limit and the seed's fallback were measured at
        // `onDeviceSessionCost`, and a session that starts above it reaches
        // its window sooner.
        if let counted, counted.fixedCost > AskContinuation.onDeviceSessionCost,
           AskOncePerProcess.first(.largeFixedCost) {
            log.routing(
                "an on-device session's instructions, tools and reply schema count \(counted.fixedCost) tokens, past the \(AskContinuation.onDeviceSessionCost) AskKit's on-device budgets were measured with: each turn starts that much nearer the window's end"
            )
        }
        let budget = AskContinuation.seedBudget(contextSize: window, tier: tier, sessionCost: sessionCost)
        let cost: (AskExchange) -> Int = if let counted {
            { counted.cost(of: $0) }
        } else {
            { AskContinuation.estimatedTokens($0, withToolEntries: true) }
        }
        let plan = AskContinuation.seeding(record, budget: budget, cost: cost)
        if tier == .onDevice, window != nil {
            // For the probe: the fixed cost counted against
            // `AskContinuation.onDeviceSessionCost`, and what counting cost
            // the turn.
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
        guard await AskDeadline.read(until: deadline, on: clock, { await session.seed(exchanges) }) == true else { return nil }
        let rows = exchanges.last?.toolEntries.isEmpty == false ? " and its rows" : ""
        log.routing("\(tier.rawValue) seeded a new session with \(exchanges.count) exchanges\(rows), \(plan.recapped.count) recapped")
        return AskSeed(exchanges: plan.seeded, recapped: plan.recapped)
    }

    /// What `session`'s model counts of a seed of `record`: its fixed cost
    /// (`AskSession.fixedTokenCost(for:)`) and every exchange the plan may
    /// cost (`AskContinuation.candidates(seeding:)`), each rendered as the
    /// seed writes it, without the schema the fixed cost holds
    /// (`AskTranscript.entries(seeding:schemaOnFirstPrompt:)`). Nil unless
    /// every count comes back inside the turn's deadline: the fixed cost
    /// first, and the exchanges only once it has, at once, in one read.
    private func countedCosts(
        _ session: any AskSession, record: [AskRecordedExchange], deadline: ContinuousClock.Instant
    ) async -> AskSeedCosts? {
        let started = clock.now()
        let shape = replyShape
        guard let fixedCost = await AskDeadline.read(until: deadline, on: clock, {
            await session.fixedTokenCost(for: shape)
        }) ?? nil else { return nil }
        let candidates = AskContinuation.candidates(seeding: record)
        let rendered = candidates.map { AskTranscript.entries(seeding: [$0], schemaOnFirstPrompt: false) }
        let counts = await AskDeadline.read(until: deadline, on: clock) { () async -> [Int]? in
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
}

#endif
