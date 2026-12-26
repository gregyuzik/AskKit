#if canImport(FoundationModels) && !os(tvOS)

/// A turn's attempt on a new session: the thread's first, one whose window
/// filled, or one the thread can't go on from (a runaway, a stop, the cap, a
/// failure, the deadline, a hand-down, a relaunch). The session is seeded with
/// the thread's record where it can be, and otherwise told a recap of it, the
/// question is asked on it, and under `.retrieval` an answer that read nothing
/// gets the grounded retry.
///
/// A value of what the engine found as it opened the session, so nothing here
/// reads or writes the thread: the engine keeps what `run()` answered with.
nonisolated struct AskFreshAttempt<Domain: AskDomain>: Sendable {
    typealias Row = Domain.Row

    let setup: AskEngineSetup<Domain>
    let maker: AskSessionMaker<Domain>
    let seeder: AskSeeder
    let turn: AskEngineTurn<Row>
    /// The tier asked for, by whose budget a recap is written. The session's
    /// own is `open.tier`.
    let tier: AskTier
    /// The line the domain writes for the turn's scope (`AskDomain.scopeLine(for:)`).
    let scopeLine: String?
    let open: AskOpenSession<Row>
    /// What the warm that built `open` seeded it with, the thread's rows
    /// carried: it did both before the question came, and isn't seeded twice.
    let warmed: AskSeed?
    /// What the thread has said, and the collector that holds its rows.
    let carried: [AskRecordedExchange]
    let carriedRows: AskCollector<Row>?
    /// Whether the session may be seeded: not on the second try of a seed that
    /// overflowed, which is opened with a recap whatever the session can do.
    let seeds: Bool

    /// What an attempt answered with.
    struct Answered: Sendable {
        /// The generation that gave the answer, on the session that has it.
        let generation: AskGeneration<Domain>
        let generated: AskGenerated<Row>
        /// The app retrieved for it, or for an exchange its session was seeded
        /// with, so the conversation is grounded from here
        /// (`AskConversation.appRetrieved`).
        let appRetrieved: Bool
    }

    /// The session as the first question found it, for the grounded retry.
    private struct Opening {
        let seed: AskSeed?
        /// What of the thread the seed doesn't hold.
        let recap: String?
        /// What a follow-up's "those" is: the newest exchange's titles widened
        /// with its referent. A seeded prompt names it as a kept follow-up
        /// does, and the grounded retry's planner, which sees no transcript,
        /// is told it too (#159).
        let referent: [String]
        let photos: (lines: [String], sent: [AskImageAttachment])
        /// The domain's lines, where the first prompt carried them.
        let domainLines: [String]?
    }

    /// Asks the question. Nil where a seed its plan let past the window,
    /// counted or estimated (`AskContinuation.estimatedTokens`), outgrew it,
    /// for the engine to ask again at once, once, on a session opened with a
    /// recap, as an overflowing follow-up is.
    func run() async throws -> Answered? {
        let served = open.tier
        // The caption names the model that generates, not the one asked for
        // (`AskSessionMaker` logs the swap).
        if served != tier { turn.continuation.yield(.tier(served)) }
        let photos = turn.photos(for: served, log: setup.log)

        // **The seed** (`AskSession.seed(_:)`): what of the record fits the
        // window, the older exchanges recapped, and the thread's rows carried
        // into this session's collector, so it goes on as the session it
        // replaces would have. A session that doesn't seed, a host's own, or
        // one past the overflow's fallback, gets a recap instead.
        var seed = warmed
        if seed == nil, seeds, !carried.isEmpty {
            seed = await seeder.seed(open, with: carried, deadline: turn.deadline)
            if seed != nil, let carriedRows { await open.collector.carry(threadRows: await carriedRows.rows) }
        }
        // **Whether the first request has to call a tool before it answers**
        // (`AskGenerationRequest.requiresToolCall`): a fresh session's does,
        // having read nothing, and so does a seeded one's whose thread
        // carried no rows, as after a relaunch, since the record grounds
        // nothing a follow-up names. A seed that carried the thread's rows
        // grounds a follow-up that names one, as a kept conversation's
        // does, so its request isn't held to a call, and its model decides
        // whether to call (`AskGeneration`).
        let requiresToolCall = if seed == nil { true } else { await open.collector.rows.isEmpty }
        let tail = carried.map(\.tail)
        let recap = AskContinuation.recap(from: seed?.recapped ?? tail, tier: tier)
        let referent = tail.last?.rowTitles ?? []

        let prompt: AskWrittenPrompt
        var domainLines: [String]?
        if seed != nil {
            prompt = .followUp(
                turn, scopeLine: scopeLine, recap: recap, referent: referent, photoLines: photos.lines,
                languageLine: open.languageLine
            )
        } else {
            let lines = try await readDomainLines()
            domainLines = lines
            // "Another pick" on a session that could not be continued: the
            // steer rides the fresh prompt instead, naming what the last
            // answer chose — and still asking for another when nothing it
            // chose was carried.
            let steer = turn.mode == .reroll ? AskContinuation.rerollSteer(excluding: referent) : nil
            prompt = .whole(
                turn.question, prefix: setup.domain.promptPrefix,
                lines: [recap].compactMap(\.self) + lines + [steer].compactMap(\.self), photoLines: photos.lines,
                languageLine: open.languageLine
            )
        }
        let opening = Opening(seed: seed, recap: recap, referent: referent, photos: photos, domainLines: domainLines)

        // Said once the recap is in a prompt about to be sent, and not as it
        // is built: the session, the overview or the domain's lines can fail
        // the attempt first, and a turn whose recap no model saw would draw
        // the hairline saying the chat was summarized, and keep it on disk.
        // Ahead of the stream, so ahead of its first words; the grounded
        // retry re-asks on this session, whose transcript has the recap. A
        // seed that held the whole record told no recap.
        if recap != nil { turn.continuation.yield(.summarized) }
        let appRetrieved = seed?.exchanges.contains(where: \.appRetrieved) ?? false
        let first = AskGeneration(
            setup: setup, turn: turn, open: open, prompt: prompt, photos: photos.sent,
            // A seeded session's first request is a follow-up's: the
            // thread's rows, carried into its collector, ground what
            // names them, and the seed's first prompt has the schema.
            isFollowUp: seed != nil, appRetrieved: appRetrieved, requiresToolCall: requiresToolCall
        )
        do {
            return Answered(generation: first, generated: try await first.run(), appRetrieved: appRetrieved)
        } catch let error as AskError where error == .contextTooLarge && seed != nil {
            // Not over, unless it had drawn prose with too little time left
            // to draw new.
            if turn.keepsWhatItDrew(at: setup.clock.now()) {
                setup.log.routing("a seeded \(served.rawValue) session outgrew its window with too little time left to start over — keeping what it drew")
                throw error
            }
            setup.log.routing("a seeded \(served.rawValue) session outgrew its window — starting over with a recap")
            turn.restart(on: served)
            return nil
        } catch let ungrounded as AskUngroundedAnswer where setup.grounding == .retrieval {
            return try await groundedRetry(after: ungrounded, to: prompt, opening: opening)
        }
    }

    /// The domain's lines for a prompt (`AskDomain.promptLines`), from its
    /// overview, and the scope's line after them, so the planner choosing the
    /// search is told the shelf too: it is the choice the scope is there to
    /// steer.
    ///
    /// **Read only for a prompt that carries them.** A seeded session's
    /// prompt is a follow-up's, its question and its referent, and never
    /// reads the overview, so it shouldn't wait on one before its first
    /// token: a domain's overview can be a count of every category in its
    /// store. A fresh prompt reads them as it is written, and a seeded
    /// session's grounded retry when it plans. Inside the turn's
    /// deadline, as every hook of the host's that awaits is.
    private func readDomainLines() async throws -> [String] {
        let (domain, question) = (setup.domain, turn.question)
        guard let overview = try await AskDeadline.run(until: turn.deadline, on: setup.clock, { await domain.overview() }) else {
            setup.log.routing("ran out of time reading the domain's overview")
            throw AskError.couldNotAnswer
        }
        guard var lines = try await AskDeadline.run(until: turn.deadline, on: setup.clock, {
            await domain.promptLines(question: question, overview: overview)
        }) else {
            setup.log.routing("ran out of time reading the domain's prompt lines")
            throw AskError.couldNotAnswer
        }
        if let scopeLine { lines.append(scopeLine) }
        return lines
    }

    // MARK: - The grounded retry

    /// The grounded retry: the model would not search, so the app
    /// searches for it and re-asks with the rows fenced as data.
    ///
    /// A domain that retrieves alone has it. Under `.toolCall` the
    /// ungrounded answer fails the turn as it stands, with no planner
    /// and no second generation; under `.notRequired` no generation
    /// throws it.
    ///
    /// Two generations, and the first cannot be skipped while there is
    /// something to plan: a tool is an offer, a response schema is the
    /// shape of the reply, so the plan step asks for the domain's
    /// search arguments as structured output and the model has no move
    /// that returns nothing. A domain with no arguments has nothing to
    /// plan, and `AskAppSearch` asks no planner.
    private func groundedRetry(
        after ungrounded: AskUngroundedAnswer, to firstPrompt: AskWrittenPrompt, opening: Opening
    ) async throws -> Answered {
        let stopped = ungrounded.stopped
        setup.log.routing("\(open.tier.rawValue) answered without retrieving — searching for it")
        turn.restart(on: open.tier)
        let domainLines = if let lines = opening.domainLines { lines } else { try await readDomainLines() }

        // Where the re-ask runs, and what its prompt has to tell beyond the
        // rows: nothing on the session that still holds the first prompt,
        // whose own it is.
        var open = self.open
        var reseeded = opening.seed != nil
        var recap: String?
        var steer: String?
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
        if let stopped {
            if let made = try await maker.make(
                for: tier, isConversation: turn.mode.joinsThread, deadline: turn.deadline,
                collector: open.collector, relay: open.relay
            ), let seed = await seeder.seed(
                made, with: (opening.seed?.exchanges ?? []) + [exchange(stopped, to: firstPrompt)], deadline: turn.deadline
            ) {
                setup.log.routing("\(made.tier.rawValue) seeded a new session with the answer it stopped before re-asking")
                open = made
                reseeded = true
                // The stopped exchange takes room the first seed had, so
                // an older one that seed held can be left out of this one,
                // and is recapped. What the first seed left out is in the
                // stopped exchange's own prompt.
                recap = AskContinuation.recap(from: seed.recapped, tier: tier)
            } else {
                reseeded = false
                recap = opening.recap
                steer = turn.mode == .reroll ? AskContinuation.rerollSteer(excluding: opening.referent) : nil
            }
        }
        let rows = try await AskAppSearch(setup: setup, turn: turn, open: open)
            .rows(domainLines: domainLines, referentLine: AskContinuation.referentLine(opening.referent))
        // The recap, the domain's lines, the steer and the photo lines, in the
        // first prompt's order, and then the rows.
        let prompt = AskWrittenPrompt.whole(
            turn.question, prefix: setup.domain.promptPrefix,
            lines: [recap].compactMap(\.self) + domainLines + [steer].compactMap(\.self),
            photoLines: stopped == nil ? [] : opening.photos.lines,
            found: AskAppSearch<Domain>.line(for: rows), languageLine: open.languageLine
        )
        // The first recap of the turn, where the first prompt had none.
        if opening.recap == nil, recap != nil { turn.continuation.yield(.summarized) }
        let again = AskGeneration(
            setup: setup, turn: turn, open: open, prompt: prompt,
            // No photo this time, unless the first generation's exchange is
            // gone: this one runs on the session whose transcript took the
            // photo with the first, so it is not sent twice; whether the
            // model reads it back from there is measured on a device, not
            // here. A seeded session's prompts carry no photo, so its re-ask
            // after a stop sends it again, as a rolled-back one's does.
            photos: stopped == nil ? [] : opening.photos.sent,
            appRetrieved: true, rowsAlreadyRecorded: true,
            // A seeded session has the schema in its first prompt, and so
            // does one whose first request this re-asks.
            schemaSent: reseeded || stopped == nil,
            retried: true
        )
        return Answered(generation: again, generated: try await again.run(), appRetrieved: true)
    }

    /// The stopped first generation's exchange, its `reply` as the reader kept
    /// it, for a new session's seed.
    private func exchange(_ reply: AskReplySnapshot, to prompt: AskWrittenPrompt) -> AskRecordedExchange {
        AskRecordedExchange(
            tail: AskThreadTail(question: turn.question, answer: reply.answer ?? "", rowTitles: []),
            exchange: AskExchange(prompt: prompt.recorded, reply: reply, shape: setup.replyShape),
            session: open.session
        )
    }
}

#endif
