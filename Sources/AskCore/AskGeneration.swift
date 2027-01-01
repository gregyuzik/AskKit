#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import Synchronization

/// One generation of a turn: a prompt on a session, streamed to the reader as
/// far as it is grounded, judged, and turned into the answer they are handed
/// (`run()`).
///
/// A value of everything a generation depends on, and none of the thread's
/// state: what it gives its turn is what `run()` returns, or throws, and what
/// it did to its session is part of that (`AskGenerated.Session`). The engine
/// makes one for a kept conversation's follow-up, and a new session's attempt
/// one for its first question and one for the grounded retry's re-ask
/// (`AskFreshAttempt`).
nonisolated struct AskGeneration<Domain: AskDomain>: Sendable {
    typealias Row = Domain.Row

    let setup: AskEngineSetup<Domain>
    let turn: AskEngineTurn<Row>
    /// The session it runs on. Its tier is the one it generates on, whatever
    /// tier was asked for.
    let open: AskOpenSession<Row>
    let prompt: AskWrittenPrompt
    /// The photos sent after the prompt's words.
    var photos: [AskImageAttachment] = []
    /// The session goes on from what the thread said: the thread's rows are in
    /// its collector, and can ground an answer that names one, and it has seen
    /// the reply's schema.
    var isFollowUp = false
    /// The app retrieved for this conversation (`AskConversation.appRetrieved`).
    var appRetrieved = false
    /// The request has to call a tool before it answers
    /// (`AskGenerationRequest.requiresToolCall`), under a policy that keeps no
    /// ungrounded answer.
    var requiresToolCall = false
    /// The prompt carries rows the app found, which its search recorded: the
    /// grounded retry's re-ask, whose collector's turn has begun.
    var rowsAlreadyRecorded = false
    /// The session has the reply's schema already, from a seed's first prompt
    /// or the request a re-ask follows, so the request doesn't send it again.
    var schemaSent = false
    /// The turn asked the tier before, and this asks again.
    var retried = false

    private var tier: AskTier { open.tier }
    private var isPCC: Bool { tier == .privateCloud }
    private var collector: AskCollector<Row> { open.collector }
    private var verdict: AskVerdict {
        AskVerdict(policy: setup.grounding, appRetrieved: appRetrieved, isFollowUp: isFollowUp)
    }

    /// What one run of it holds, for the closures that stream it and for what
    /// reads the stream once it is over.
    private struct Run: Sendable {
        let outlet: AskAnswerOutlet<Row>
        let progress = AskStreamProgress()
        let calls: AskCallCount<Row>
    }

    /// Streams the generation and hands the reader its answer.
    ///
    /// Throws an `AskError` where it failed, `CancellationError` where it was
    /// stopped, `AskUngroundedAnswer` for an answer the policy doesn't keep,
    /// and `AskSilentGeneration` for a tier the deadline found silent.
    func run() async throws -> AskGenerated<Row> {
        let clock = setup.clock
        let log = setup.log
        // The rows a re-ask carries are recorded before its prompt exists,
        // and only its prompt carries the app's rows.
        turn.drawn.ask(.init(
            prompt: prompt.recorded, session: open.session, collector: collector, appRetrieved: rowsAlreadyRecorded
        ))
        if !rowsAlreadyRecorded { await collector.beginTurn() }
        let run = Run(
            // Everything this generation tells the reader goes out through
            // here, and nothing after its answer. The deadline abandons the
            // snapshot loop rather than waiting for it, and a loop caught
            // between two hops wakes with a snapshot still to send, and goes
            // on to the ones its session had buffered, which a cancelled
            // reader is still handed; the tools' observer is cleared before
            // the refine pass and as this returns, so on the ceiling it stays
            // to the end. The lock that lets the answer out shuts the rest, as
            // the refine pass shuts its announcement, and on the ceiling the
            // outlet is shut before the answer's text is taken.
            outlet: AskAnswerOutlet(turn.continuation, drawn: turn.drawn),
            calls: await AskCallCount.begin(collector: collector, box: open.box, deadline: turn.deadline, setup: setup)
        )
        var stats = AskTurnStats(tier: tier)
        stats.retried = retried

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
        collector.setObserver { [run] event in
            switch event {
            case .tool(let activity):
                run.progress.heardATool(at: clock.now())
                run.outlet.send(.activity(activity))
            case .toolsIdle:
                // Passed on, not dropped: the engine is the only observer (it
                // installs and clears it per turn), and without this the wait
                // row would hold the last tool's phrase while the model
                // composes.
                run.outlet.send(.activityEnded)
            }
        }
        defer { collector.setObserver(nil) }
        await open.relay.begin { [run] activity in
            run.progress.heardATool(at: clock.now())
            run.outlet.send(.activity(activity))
        }
        // **A follow-up on a session that holds the thread's rows** (a kept
        // conversation's, or a seed's that carried them, unless the app
        // retrieved for it) runs in Apple's default mode: "By default, the
        // model decides whether to call a tool based on the prompt", and
        // `.allowed` "is the default behavior" ("Expanding generation with
        // tool calling", *Configure the tool calling mode*). An answer from it
        // that calls nothing and names none of the thread's rows is asked
        // again with a call (below), so a follow-up that changes the subject
        // still reads.
        let holdsThreadRows = !(await collector.rows.isEmpty)
        let onThreadRows = setup.grounding != .notRequired && isFollowUp && !appRetrieved
            && !requiresToolCall && holdsThreadRows
        let request = self.request

        let outcome: AskReplySnapshot?
        do {
            // However the race ends — an answer, the ceiling, a throw — the
            // relay closes with it: before the catch below triages anything,
            // and before a word of the result is read.
            defer { await open.relay.end() }
            // The race starts the generation before it can see a cancelled
            // caller, so a turn stopped by now sends nothing.
            try Task.checkCancellation()
            // What the turn has left: a retry or a hand-down races the time the
            // generations before it did not use.
            outcome = try await AskDeadline.run(until: turn.deadline, on: clock) {
                try await setup.seam.withGeneration(onDevice: !isPCC) { try await stream(request, in: run) }
            }
        } catch {
            // The card outlives a failure, but not the reader's Stop.
            if !Task.isCancelled, let card = try await card(in: run) { return card }
            // A raw SDK error becomes an `AskError` here, where the generation
            // threw it, and not in `AskEngine.turn`: a follow-up is rolled
            // over only on `AskError.contextTooLarge`, so a raw
            // `contextSizeExceeded` has to be triaged before it gets there, or
            // it fails the turn. Logged by its tag here, once: the turn logs
            // only what reaches it raw.
            if error is CancellationError { throw error }
            let ask = setup.triaged(error, on: tier)
            // **A stop from below once prose is drawn is a stop**, as a bare
            // `CancellationError` from below is: `AskError.stopped` is a turn
            // stopped before its first words, and one stopped after them
            // keeps them as its answer, which the turn's stop path puts in the
            // tail. A tool's own cancellation, such as its own timeout's,
            // arrives inside the session's `ToolCallError` and is triaged as
            // `.stopped`.
            if ask == .stopped, !turn.drawn.prose.isEmpty { throw CancellationError() }
            // **A failed generation logs its stats too**, its calls among
            // them: without a line its turn has no stats (`AskDrawn.stats`),
            // and an eval's step that made fourteen calls reads none.
            stats = await measured(
                stats, calls: await callsMade(in: run, readingAgain: true), rows: await collector.groundingRows.count, in: run
            )
            stats.grounding = verdict.source(calls: stats.toolCalls, isGrounded: false)
            report(stats)
            throw ask
        }

        if let card = try await card(in: run) { return card }

        // How the generation was stopped, if it was (`AskRunaway`).
        let stop = run.progress.ranAway
        // Read again in what is left of the deadline, or, once it has passed,
        // as the snapshots last left it. A stopped generation's exchange is
        // rolled back out of the transcript, tool calls and all, so a
        // transcript's count is the one read as it stopped, or the latch's
        // last; a session's own entries for its newest generation keep its
        // calls through the rollback, and are read again.
        let calls = await callsMade(in: run, readingAgain: stop == nil || run.calls.keepsItsEntries)
        if let limit = request.maximumToolCalls, calls >= limit {
            log.routing("\(tier.rawValue) made \(calls) tool calls, its limit for one request \(limit) — answering without its tools")
        }
        let rows = AskReadRows(
            grounding: await collector.groundingRows, turn: await collector.turnRows, thread: await collector.rows
        )
        // **The reply as the answer keeps it**
        // (`AskReplyReader.reply(_:stoppedAt:)`): its prose without what the
        // reply's structure left after it, and where the cap or a stop ended
        // it, whether it is finished. Nil where the deadline cut the stream,
        // which keeps its last partial.
        let reading = outcome.map { AskReplyReader.reply($0, stoppedAt: stop) }
        // The verdict reads the prose the turn keeps, never the raw field: a
        // title only in what the reply's structure left names nothing shown.
        let kept = reading?.text ?? AskReplyReader.partial(run.progress.latest.answer ?? "")
        let isGrounded = verdict.isGrounded(kept, calls: calls, turnRows: rows.turn, rows: rows.grounding)
        let isKept = verdict.keeps(grounded: isGrounded)

        stats = await measured(stats, calls: calls, rows: rows.grounding.count, in: run)
        // The answer records the same.
        stats.grounding = verdict.source(calls: calls, isGrounded: isGrounded)

        guard let outcome, let reading else {
            return try await cutByTheDeadline(in: run, isKept: isKept, calls: calls, rows: rows, stats: stats)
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
        // instead. One that stalled ran on to the cap, which shows the
        // structure in its last snapshot.
        if outcome.reachedTokenCap {
            log.routing("\(tier.rawValue) stopped at its token cap: \(AskTriage.tag(for: AskTokenCapReached.answerCap))")
        }
        if let site = stop {
            log.routing("\(tier.rawValue) lost its place in the reply's \(site == .answer ? "answer" : "follow-ups") — stopped it")
        }

        // A field that held only the reply's structure held no answer.
        guard !reading.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            log.discard(AskDiscard(tier: tier, reason: .empty, text: ""))
            report(stats)
            throw AskError.couldNotAnswer
        }
        guard isKept else {
            log.discard(AskDiscard(tier: tier, reason: .ungrounded, text: outcome.answer ?? ""))
            report(stats)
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
                turn.restart(on: tier)
                var again = self
                again.photos = []
                again.requiresToolCall = true
                again.retried = true
                return try await again.run()
            }
            throw AskUngroundedAnswer(stopped: stop == nil ? nil : AskReplyReader.keptReply(outcome, read: reading))
        }
        return try await answered(outcome, read: reading, stopped: stop != nil, rows: rows, stats: stats, in: run)
    }

    // MARK: - The request

    /// What the session is asked.
    private var request: AskGenerationRequest {
        var asked = AskGenerationRequest(
            prompt: prompt.sent,
            images: photos,
            temperature: turn.mode.temperature,
            // Light reasoning on Private Cloud Compute, the level its
            // grounding was measured at; none is asked of the on-device model.
            reasoningLevel: isPCC ? .light : nil,
            // The reply's schema goes with a session's first request alone: a
            // follow-up rides a session that has already seen it, and so does a
            // seeded one, whose seed's first prompt carries it. "If you've
            // already made a similar request or provided examples in your
            // instructions, you can exclude the schema in subsequent requests"
            // ("Analyzing the runtime performance of your Foundation Models app",
            // *Reduce token consumption*).
            includeSchemaInPrompt: !isFollowUp && !schemaSent,
            // The domain's, the same on every turn of the session, so the
            // schema it saw is the one it answers in.
            shape: setup.replyShape
        )
        // **Retrieval before the answer** (house rule 2): under a policy that
        // keeps no ungrounded answer, a request on a session that has read
        // nothing has to call a tool before it writes, on either tier, so its
        // answer is grounded as it is written and there is no first answer to
        // throw away: Apple's `RecipeDynamicProfile`, `.required` until the
        // first call and `.allowed` after it (`AskToolCallingProfile`), which
        // `AppleModelSeam` builds every tier's session from, its model the
        // tier's, as Origami's `OrchestratorProfile` does. A session that
        // can't hold a request to it, a host's own or one built without a
        // tool, streams it as before, and a first answer that read nothing
        // still gets the grounded retry.
        //
        // **The call limit is the device's alone.** An on-device request may
        // make at most `onDeviceToolCallsPerRequest` calls, measured on the
        // device's model, whose follow-ups looked titles up one at a time (up
        // to 22 calls and 23 s), in an 8,192-token window. Private Cloud
        // Compute is asked none, as before: past its first call its request
        // runs in Apple's default, `.allowed`, as every one there did, and
        // the turn's deadline bounds it. `answersAfterFirstCalls`, a domain's
        // own stricter limit, is the device's alone too.
        if setup.grounding != .notRequired {
            asked.requiresToolCall = requiresToolCall && !appRetrieved
            asked.maximumToolCalls = isPCC ? nil : AskContinuation.onDeviceToolCallsPerRequest
            asked.toolsAfterFirstCalls = !isPCC && setup.domain.answersAfterFirstCalls ? open.box.proposingTools : nil
        }
        // A standalone turn has nowhere to show a card, so its model answers.
        asked.endsAtCard = turn.mode.joinsThread
        return asked
    }

    // MARK: - The stream

    /// Reads the session's snapshots to the end, or to where a runaway or a
    /// card ends them, and draws the prose once it is grounded. The last
    /// snapshot read.
    ///
    /// The deadline can let go of it part-way, so whatever is read of it after
    /// is kept in `run` as it goes: its prose above all, since the words the
    /// reader has been watching arrive are what a truncated answer is made of.
    private func stream(_ request: AskGenerationRequest, in run: Run) async throws -> AskReplySnapshot {
        let (progress, outlet) = (run.progress, run.outlet)
        var latest = AskReplySnapshot()
        // Grounding is latched: once true it stays true for the turn, and the
        // actor hops to ask are not worth paying per snapshot.
        var grounded = verdict.startsGrounded
        // The thread's rows, read once: the set a follow-up's prose is checked
        // against is the one an earlier turn read, and a tool reading more
        // during this turn grounds it through its call before this list could
        // go stale.
        let threadRows = await collector.rows
        var shown = 0
        // Stamped before the session is handed the prompt, so once a session
        // has the prompt the ask is stamped: the sign a test passes the
        // deadline at.
        progress.asked(at: setup.clock.now())
        let stream = open.session.stream(request)
        for try await snapshot in stream {
            // A session that can't end at a card, a host's own, is let go of
            // before it draws a word.
            if turn.mode.joinsThread, turn.drawn.prose.isEmpty, await collector.turnProposal != nil { break }
            latest = snapshot
            progress.read(snapshot)
            // The prose as far as it can be drawn, read once
            // (`AskReplyReader.partial(_:)`): what is measured, judged and
            // drawn below.
            let partial = snapshot.answer.map(AskReplyReader.partial)
            progress.measure(characters: partial?.count ?? 0, at: setup.clock.now())
            // Only when the set GREW: rows are cumulative within a turn, so
            // yielding them per snapshot is the same list redrawn once per
            // token.
            let rows = await collector.turnRows
            if rows.count > shown {
                shown = rows.count
                outlet.send(.rowsRead(rows))
            }
            if !grounded {
                let recorded = await run.calls.byCollector() > 0
                var called = false
                if let count = await run.calls.bySession() {
                    progress.calls = count
                    called = count > 0
                }
                grounded = verdict.latches(
                    on: partial, called: recorded || called, turnRows: rows, threadRows: threadRows
                )
            } else if run.calls.keepsItsEntries, let count = await run.calls.bySession() {
                // **Past the latch, the count still follows the snapshots**
                // where the session keeps this generation's own entries: a
                // read of its copy, not of a transcript. Once the deadline has
                // passed nothing of the session is read again, so a generation
                // it cuts counts the calls its snapshots carried as they came,
                // not those at the latch, or none for one that started
                // grounded.
                progress.calls = count
            }
            // **A runaway is stopped where it shows** (`AskRunaway`), on
            // device, where the answer cap is: by its structure, in the answer
            // or the last follow-up. Its prose is drawn first, as far as any
            // partial draws it, which ends before the structure. The session
            // rolls the stopped exchange back once it is let go, tool calls
            // and all, so a transcript's count is read now, while it still
            // holds them.
            let site = isPCC ? nil : AskRunaway.site(of: snapshot)
            if site != nil, let count = await run.calls.bySession() { progress.calls = count }
            // **Prose that could be discarded is never drawn.** Nothing
            // reaches the thread until the turn has read something, unless the
            // domain keeps answers nothing grounded (`.notRequired`), so a
            // discarded answer has nothing on screen to take back.
            if grounded, let partial, !partial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                outlet.send(.partial(partial))
            }
            if let site {
                progress.ranAway = site
                break
            }
        }
        return latest
    }

    // MARK: - What it cost

    /// This generation's calls, by the larger of its two counts
    /// (`AskCallCount`): the collector's growth, and the session's, read again
    /// in what is left of the deadline when `readingAgain`, else, or once it
    /// has passed, as the snapshots last left it (`AskStreamProgress.calls`).
    private func callsMade(in run: Run, readingAgain: Bool) async -> Int {
        let calls = run.calls
        let read = readingAgain
            ? await AskDeadline.read(until: turn.deadline, on: setup.clock) { await calls.bySession() } ?? nil : nil
        let bySession = read ?? run.progress.calls
        return max(await calls.byCollector(), bySession ?? 0)
    }

    /// `stats` with what every ending logs of the generation: its calls
    /// and the rows they read, the stream's measurements, and its usage,
    /// read inside the deadline too, and once it has passed not read at
    /// all, so a cut generation goes without its `[usage]` line rather
    /// than waiting on a session that may never say.
    private func measured(_ stats: AskTurnStats, calls: Int, rows: Int, in run: Run) async -> AskTurnStats {
        var stats = stats
        stats.toolCalls = calls
        stats.rowsRead = rows
        let measured = run.progress.measured
        stats.snapshots = measured.snapshots
        stats.growths = measured.growths
        stats.timeToFirstWord = measured.firstWord.map { $0 - turn.started }
        stats.timeToLastWord = measured.lastWord.map { $0 - turn.started }
        stats.timeToFirstTool = run.progress.firstTool.map { $0 - turn.started }
        stats.duration = setup.clock.now() - turn.started
        let session = open.session
        if let usage = await AskDeadline.read(until: turn.deadline, on: setup.clock, { await session.usage() }) ?? nil {
            stats.inputTokens = usage.inputTokens
            stats.cachedTokens = usage.cachedTokens
            stats.outputTokens = usage.outputTokens
            stats.reasoningTokens = usage.reasoningTokens
        }
        return stats
    }

    /// The generation's stats, to the log and to its turn (`AskDrawn.stats`).
    private func report(_ stats: AskTurnStats) {
        turn.drawn.finished(with: stats)
        setup.log.turn(stats)
    }

    // MARK: - Its answer

    /// **A card that went up before the first word is the answer**, or nil
    /// where there is none: no words, so nothing it says can be untrue, no
    /// kind and no follow-ups, and the tiles its own title names, by the
    /// rule an answer's words choose them by. Whatever ended the
    /// generation after it, the deadline or a failure too, the card is
    /// whole, and nothing is done until the reader confirms it.
    ///
    /// The next question starts a new session seeded with the record: the
    /// session rolled this exchange back.
    ///
    /// **After a value the app asked for, one with a value the answer doesn't say is
    /// no answer**, before the first word or after it: this throws `AskValueUnsaid`.
    private func card(in run: Run) async throws -> AskGenerated<Row>? {
        let proposal = await proposal()
        if proposal == nil, await collector.turnProposal != nil {
            run.outlet.shut()
            throw AskValueUnsaid()
        }
        guard turn.mode.joinsThread, turn.drawn.prose.isEmpty, let proposal else { return nil }
        // A loop the deadline let go of may still be running.
        run.outlet.shut()
        let rows = await collector.groundingRows
        var stats = AskTurnStats(tier: tier)
        stats.retried = retried
        stats = await measured(stats, calls: await callsMade(in: run, readingAgain: true), rows: rows.count, in: run)
        stats.grounding = appRetrieved ? .appRetrieved : .toolCall
        report(stats)
        let answer = AskAnswer<Row>(
            text: "", matches: rows,
            tiles: setup.replyShape == .full ? AskAnswer<Row>.tiles(
                named: [], text: proposal.title, matches: await collector.rows,
                turnMatches: await collector.turnRows
            ) : [],
            encodedPayload: await collector.turnPayload, proposal: proposal, grounding: stats.grounding
        )
        run.outlet.answer(answer)
        return AskGenerated(answer: answer, session: .isLost)
    }

    /// The card the turn offers, unless it can't be for what the app asked
    /// (`AskAnswerReader.allows(_:)`).
    private func proposal() async -> AskProposal? {
        guard let proposal = await collector.turnProposal, await turn.answering?.allows(proposal) != false else { return nil }
        return proposal
    }

    /// The tiles the question's kind, the model's titles and its prose
    /// come to (`AskAnswer.tiles(named:for:…)`), among this turn's rows and
    /// then the thread's, so a follow-up can show a row an earlier turn
    /// read.
    ///
    /// **Every match is every row THIS turn read.** A follow-up answered
    /// from the thread read none, so it found no set to show whole, and
    /// the thread's rows in its place would stand every row since the
    /// first turn under it: the bank of every row read that `AskCollector`
    /// keeps two row sets to prevent. It shows the rows it named.
    ///
    /// **None under `.prose`**, whatever the snapshot holds: the model was
    /// asked for no kind and no tile choice, and a session that streamed
    /// the full reply anyway (`AskSession.stream(_:)`) chose them for a
    /// shape nobody asked for. Nor do the rows its prose names stand in
    /// for a choice the domain never asks the model to make.
    private func tiles(
        chosenBy snapshot: AskReplySnapshot, kind: AskQuestionKind?, text: String, among rows: AskReadRows<Row>
    ) -> [Row] {
        guard setup.replyShape == .full else { return [] }
        return AskAnswer<Row>.tiles(
            named: snapshot.tiles ?? [], for: kind,
            showsEveryMatch: (snapshot.showsEveryMatch ?? false) && !rows.turn.isEmpty,
            text: text, matches: rows.thread, turnMatches: rows.turn
        )
    }

    /// An answer cut part-way, by the ceiling, or by the token cap before
    /// its follow-ups, from the last snapshot it reached, its prose
    /// `partial`. A stream the policy keeps that had written something is
    /// worth more truncated than erased: grounded, it is the reader's own
    /// data, correctly, just unfinished (house rule 5). The ceiling keeps
    /// its tiles once the model has begun its follow-ups, which it writes
    /// after them, so the list is finished, and explains them with the
    /// basis line as any answer with tiles is. Before that the list may be
    /// cut short, and none is kept. The follow-ups themselves are
    /// unfinished, and go. (The cap keeps a reply it cut in its follow-ups
    /// as a finished one, `answered`.) The proposal
    /// stays: the cut took the prose, not the tool that proposed, and
    /// nothing is done until the reader confirms.
    private func truncated(
        _ snapshot: AskReplySnapshot, text partial: String, rows: AskReadRows<Row>, grounding: AskGrounding
    ) async -> AskAnswer<Row> {
        let kind = setup.domain.normalizedKind(snapshot.questionKind)
        let answer = AskAnswer<Row>(
            text: partial, matches: rows.grounding,
            tiles: snapshot.followUps == nil ? [] : tiles(chosenBy: snapshot, kind: kind, text: partial, among: rows),
            followUps: [], questionKind: nil, isTruncated: true,
            encodedPayload: await collector.turnPayload,
            proposal: await proposal(),
            grounding: grounding
        )
        // The answer keeps no kind, and a cut yes-or-no still has no line.
        return answer.replacing(basis: setup.basis(for: answer, of: kind))
    }

    /// The ceiling: the deadline cut the stream where `run`'s progress got to.
    private func cutByTheDeadline(
        in run: Run, isKept: Bool, calls: Int, rows: AskReadRows<Row>, stats: AskTurnStats
    ) async throws -> AskGenerated<Row> {
        // **Shut before the snapshot is taken.** The loop the deadline let
        // go of may still be running, and notes a snapshot before it sends
        // what it read: shut first, every partial that got out is of a
        // snapshot this read reaches, so the truncated answer holds all
        // the reader saw, and none drawn after it can outrun it (house
        // rule 5).
        run.outlet.shut()
        let snapshot = run.progress.latest
        let partial = AskReplyReader.partial(snapshot.answer ?? "")
        guard isKept, !partial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            setup.log.discard(AskDiscard(tier: tier, reason: .deadlineWithNothingToKeep, text: partial))
            report(stats)
            // **A Private Cloud Compute that said nothing cools**
            // (`AskSilentGeneration.cools`). Its snapshots are counted again
            // here, after the shut: the loop the deadline let go of may have
            // had one since.
            let heard = run.progress.measured.snapshots > 0 || calls > 0 || run.progress.firstTool != nil
            if AskSilentGeneration.cools(
                tier: tier, retried: retried, heard: heard,
                askedAt: run.progress.askedAt, started: turn.started, deadline: turn.deadline
            ) {
                setup.log.routing("\(tier.rawValue) said nothing before the deadline — noting a transport failure")
                throw AskSilentGeneration(tier: tier)
            }
            throw AskError.couldNotAnswer
        }
        var stats = stats
        stats.characters = partial.count
        report(stats)
        let answer = await truncated(snapshot, text: partial, rows: rows, grounding: stats.grounding)
        run.outlet.answer(answer)
        // Abandoned, not stopped: the generation may still be writing on
        // the session.
        return AskGenerated(
            answer: answer, session: .isLost,
            showsEveryMatch: !answer.tiles.isEmpty && snapshot.showsEveryMatch == true
        )
    }

    /// The answer of a generation that ended with one the policy keeps, `read`
    /// from its last snapshot: whole, truncated where the cap cut its prose,
    /// or with the follow-ups it was cut before asked for on their own.
    /// `stopped` says the engine stopped it as a runaway.
    private func answered(
        _ outcome: AskReplySnapshot, read reading: AskReplyReader.Reading, stopped: Bool, rows: AskReadRows<Row>,
        stats: AskTurnStats, in run: Run
    ) async throws -> AskGenerated<Row> {
        var stats = stats
        stats.characters = reading.text.count
        report(stats)
        // What a reply that ended short leaves of its session: a stop rolled
        // the exchange back, and at the cap the runaway is on it.
        let leftShort: AskGenerated<Row>.Session = stopped ? .isLost : .endsAtTheAnswer

        // A capped answer the policy keeps that the cap cut in its prose, with
        // nothing to say the model ended it, is truncated by the ceiling's
        // rules, and it is the answer: no refine pass revises it. Its
        // generation has returned, so the rollover reads what it cost, but
        // the runaway is on the session, and the next question starts a fresh
        // one.
        if reading.isTruncated {
            let answer = await truncated(outcome, text: reading.text, rows: rows, grounding: stats.grounding)
            run.outlet.answer(answer)
            return AskGenerated(answer: answer, session: leftShort)
        }

        let text = reading.text
        let shape = setup.replyShape
        // A prose reply says no kind, so the answer's is `other`, which
        // decides nothing: no tiles to hold back, and no "Another pick". One
        // that ended in its prose chose neither.
        let kind = shape == .prose
            ? AskQuestionKind.other : (reading.choseTheRest ? setup.domain.normalizedKind(outcome.questionKind) : nil)
        let tiles = reading.choseTheRest ? tiles(chosenBy: outcome, kind: kind, text: text, among: rows) : []

        // Whether the answer shows every match, as its exchange in the record
        // says: the model's choice, where it made one the answer keeps.
        let showsEveryMatch = shape == .full && reading.choseTheRest && outcome.showsEveryMatch == true
            && !tiles.isEmpty
        // **A reply that ended short of its follow-ups has a finished
        // answer.** The model writes them last, so its prose, its kind and its
        // tiles were done, and the answer is kept whole, not truncated, with
        // the follow-ups it finished.
        var answer = AskAnswer<Row>(
            text: text, matches: rows.grounding, tiles: tiles,
            followUps: reading.followUps,
            questionKind: kind,
            encodedPayload: await collector.turnPayload,
            proposal: await proposal(),
            grounding: stats.grounding
        )
        answer = answer.replacing(basis: setup.basis(for: answer))

        // Not refined, as a truncated one isn't: the pass would run on the
        // session the runaway is in, or, stopped, on one that no longer holds
        // this turn, and one that reaches the cap only keeps this answer,
        // after spending the time a runaway takes. Either way the next
        // question starts a new session seeded with the record. One the stop or the
        // cap left with no follow-ups asks for them on their own, on device,
        // where the stop and the cap are (`AskFollowUpsRequest`).
        if reading.endedShort {
            if answer.followUps.isEmpty, !isPCC { answer = try await askingForFollowUps(of: answer) }
            run.outlet.answer(answer)
            return AskGenerated(answer: answer, session: leftShort, showsEveryMatch: showsEveryMatch)
        }

        let refined = try await refined(answer)
        run.outlet.answer(refined.answer)
        // A refine pass that changed the tiles chose them itself.
        return AskGenerated(
            answer: refined.answer, session: refined.abandoned ? .isLost : .goesOn,
            showsEveryMatch: showsEveryMatch && refined.answer.tiles.map(\.id) == tiles.map(\.id)
        )
    }

    // MARK: - After the answer

    /// `answer` with the follow-ups `AskFollowUpsRequest` gives it, for one a
    /// runaway left with none, or as it was where the request gave none, whose
    /// reason, if it failed, is logged; a stop is rethrown.
    private func askingForFollowUps(of answer: AskAnswer<Row>) async throws -> AskAnswer<Row> {
        let followUps = try await followUps(to: answer.text)
        setup.log.routing("\(AskTier.onDevice.rawValue) asked for the follow-ups the runaway left out: \(followUps.count)")
        return followUps.isEmpty ? answer : answer.replacing(followUps: followUps)
    }

    /// The follow-ups `AskFollowUpsRequest` gives the question's `answer`, on
    /// the device's model, through the session's planner, inside the turn's
    /// deadline, through the generation gate as every generation goes. None
    /// where the request fails or the deadline ends it, each logged, so
    /// neither reads in the log as a model that gave none; a stop is rethrown.
    private func followUps(to answer: String) async throws -> [String] {
        let (seam, locale, session, log) = (setup.seam, setup.locale, open.session, setup.log)
        let prompt = AskFollowUpsRequest.prompt(question: turn.question, answer: answer)
        let reply: AskFollowUpsReply?
        do {
            reply = try await AskDeadline.run(until: turn.deadline, on: setup.clock) {
                let instructions = AskPrompt.instructions(
                    AskFollowUpsRequest.instructions, answerLanguage: await seam.answerLanguage(for: .onDevice),
                    locale: locale ?? .current
                )
                return try await seam.withGeneration(onDevice: true) {
                    // A caller stopped while it queued can still be let in
                    // before it leaves the queue: it asks nothing.
                    try Task.checkCancellation()
                    return try await session.plan(AskFollowUpsReply.self, instructions: instructions, prompt: prompt)
                }
            }
            if reply == nil { log.routing("ran out of time asking for the follow-ups the runaway left out") }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            log.routing("the request for the follow-ups the runaway left out failed: \(AskTriage.tag(for: error))")
            reply = nil
        }
        // Model output, so read as a reply's follow-ups are
        // (`AskReplyReader.chips(_:)`).
        return AskReplyReader.chips(reply?.followUps ?? [])
    }

    /// A second pass the domain may want, such as a look at photos of the
    /// rows the answer chose. A failure keeps the first answer, which is
    /// already a good one, and so does a pass the turn's deadline ends, which
    /// is `abandoned` on the answer's session, where it may still be writing.
    ///
    /// Not `try?`, which would swallow two different things: a pass failing
    /// on every turn, after `.refining` was sent,
    /// and a stop, which would fall through to keeping a session whose
    /// transcript can't be trusted. A failure is logged, and a stop is
    /// rethrown, so the stopped turn keeps no session.
    private func refined(_ answer: AskAnswer<Row>) async throws -> (answer: AskAnswer<Row>, abandoned: Bool) {
        let log = setup.log
        // **The pass's tools say nothing.** Its model calls them on this
        // session, and they report to this turn's collector: passed on, a
        // tool's idle would clear `.refining` for the rest of the pass, and
        // its narration finds the relay already ended. `.refining` is what
        // the turn is doing until its answer.
        collector.setObserver(nil)
        do {
            switch try await domainsRefinePass(over: answer) {
            case .none:
                log.routing("the domain's refine pass ran out of time — the first answer kept")
                return (answer, true)
            case .some(.none):
                return (answer, false)
            case .some(.some(let refined)) where refined.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
                // A pass that hands back no words, as a blank revision from
                // the model would be, would put an empty bubble where a good
                // answer was. Read as a model's empty answer is: not kept.
                log.routing("the domain's refine pass returned no text — the first answer kept")
                return (answer, false)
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
                let refined = setup.heldToTheCollectorsLimits(refined, from: "the domain's refine pass")
                var kept = refined.payload == nil ? refined.replacing(encodedPayload: answer.payload) : refined
                if kept.proposal == nil { kept = kept.replacing(proposal: answer.proposal) }
                if kept.grounding == nil { kept = kept.replacing(grounding: answer.grounding) }
                kept = kept.replacing(followUps: AskAnswer<Row>.cleanedFollowUps(kept.followUps)).cappingTiles()
                return (kept.replacing(basis: kept.basis ?? setup.basis(for: kept)), false)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            log.routing("the domain's refine pass failed: \(AskTriage.tag(for: error))")
            return (answer, false)
        }
    }

    /// The domain's refine pass, inside what is left of the turn's deadline:
    /// nil when the deadline ended it, `.some(nil)` when the domain kept the
    /// answer it had, or when no time was left to ask it.
    private func domainsRefinePass(over answer: AskAnswer<Row>) async throws -> AskAnswer<Row>?? {
        guard setup.clock.now() < turn.deadline else {
            setup.log.routing("no time left for the domain's refine pass — the first answer kept")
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
        // the model after `run` has yielded the first answer. So the
        // announcement closes under the same lock it is made under, before this
        // returns, and a pass that asks later announces nothing.
        let announcement = Mutex((made: false, closed: false))
        let (continuation, tier) = (turn.continuation, tier)
        let gated = AskSessionBox(
            session: AskGatedSession(base: open.session, seam: setup.seam, onDevice: !isPCC) {
                announcement.withLock { state in
                    guard !state.made, !state.closed else { return }
                    state.made = true
                    continuation.yield(.refining)
                }
            },
            tier: tier
        )
        defer { announcement.withLock { $0.closed = true } }
        let (domain, question) = (setup.domain, turn.question)
        return try await AskDeadline.run(until: turn.deadline, on: setup.clock) {
            try await domain.refine(answer, question: question, tier: tier, session: gated)
        }
    }

    // MARK: - Its exchange

    /// The exchange `generated`, what this gave its turn, leaves in the
    /// thread's record (`AskRecordedExchange`):
    /// its question, prose and tiles' titles for a recap, and for a seed the
    /// prompt it was given, as the record keeps prompts, and the reply the
    /// reader was shown, every field of the domain's shape, and its tool
    /// entries, read from its session now, while its newest generation is the
    /// one that answered: a later one, a follow-up that fails or a Stop
    /// before any prose, would replace them. Read inside the turn's
    /// deadline; past it, read from the session when a seed is written.
    func exchange(of generated: AskGenerated<Row>, appRetrieved: Bool) async -> AskRecordedExchange {
        let session = open.session
        let entries = await AskDeadline.read(until: turn.deadline, on: setup.clock) { await session.newestToolEntries() ?? [] }
        let answer = generated.answer
        let tail = AskThreadTail(question: turn.question, answer: answer)
        return AskRecordedExchange(
            tail: tail,
            exchange: AskExchange(
                prompt: prompt.recorded, toolEntries: entries ?? [],
                reply: AskExchange.shown(answer.replacing(text: tail.answer), showsEveryMatch: generated.showsEveryMatch),
                shape: setup.replyShape
            ),
            session: entries == nil ? session : nil,
            appRetrieved: appRetrieved
        )
    }
}

/// What one generation gave its turn (`AskGeneration.run()`).
nonisolated struct AskGenerated<Row: AskRow>: Sendable {
    /// What the generation's session can still be used for.
    enum Session {
        /// The next question goes on on it.
        case goesOn
        /// It ends at the answer, and the next question starts a new one: the
        /// reply reached its token cap, so a runaway is on it.
        case endsAtTheAnswer
        /// It doesn't hold the answer, or may still be written on, and the
        /// next question starts a new one: the exchange was rolled back, as a
        /// card's and a stopped runaway's are, or the deadline let go of the
        /// generation, or of a refine pass on it.
        case isLost
    }

    /// The answer the reader was handed.
    let answer: AskAnswer<Row>
    let session: Session
    /// Whether the answer shows every match, which its exchange in the record
    /// says (`AskExchange.shown`).
    var showsEveryMatch = false
}

/// A generation the deadline gave up on having heard nothing from its tier,
/// one that cools it (`cools`). Only `AskEngine.turn` sees
/// it, which fails the turn as `AskError.couldNotAnswer`, the deadline's
/// error, and notes a transport failure on `tier`.
nonisolated struct AskSilentGeneration: Error {
    let tier: AskTier

    /// Whether a generation on `tier` that the deadline gave up on, asked at
    /// `askedAt` if it was asked at all, cools the tier for its silence, as a
    /// transport failure does.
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
    static func cools(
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
}

/// A generation whose answer nothing grounded, under a policy that keeps no
/// such answer. Under `.retrieval` a new session's gets the grounded retry
/// (`AskFreshAttempt`); any other fails the turn as `AskError.ungrounded`
/// (`AskEngineSetup.triaged`).
nonisolated struct AskUngroundedAnswer: Error {
    /// The reply as the reader kept it (`AskReplyReader.keptReply(_:read:)`),
    /// where the engine stopped it as a runaway, and nil where it ended by
    /// itself. A stopped one's session rolled its exchange back, so the retry
    /// takes the reply into the record and re-asks on a new session seeded
    /// with it (`AskSession.seed(_:)`), or, on a session that can't be
    /// seeded, sends again what its prompt carried.
    let stopped: AskReplySnapshot?
}

// MARK: - A run's parts

/// The rows a finished generation is judged by, and shown with.
nonisolated private struct AskReadRows<Row: AskRow> {
    /// The turn's, or the thread's where the turn read none
    /// (`AskCollector.groundingRows`).
    let grounding: [Row]
    let turn: [Row]
    let thread: [Row]
}

/// A generation's tool calls so far, by two counters, the session's the
/// authority.
///
/// The collector only knows what the domain's tools told it, so a tool
/// that runs its work outside `withToolCall` would silently make every
/// turn ungrounded — and the retry would fire on a turn that really did
/// retrieve. The session counts what the MODEL did, which is the fact
/// the grounding rule is about; the collector is the faster read that
/// usually agrees.
nonisolated private struct AskCallCount<Row: AskRow>: Sendable {
    let collector: AskCollector<Row>
    let session: any AskSession
    private let collectorBefore: Int
    /// The transcript's count before the generation, zero where it isn't
    /// needed (`keepsItsEntries`), and nil where it couldn't be read, so the
    /// generation is judged by the collector alone.
    private let sessionBefore: Int?
    /// Whether the session keeps this generation's own entries
    /// (`AskSession.newestToolEntries()`): `AppleAskSession` keeps them from
    /// the response's snapshots ("FoundationModels Extended API
    /// Documentation", *Streaming Responses*: "`transcriptEntries` is a
    /// cumulative `ArraySlice<Transcript.Entry>` containing all entries
    /// produced so far in this response"), so the calls in them need no count
    /// before to subtract, and a stopped generation's are read after the stop,
    /// unraced by the SDK's rollback of the exchange. A session that keeps
    /// none, a host's own, says nil, and is read by its transcript's count
    /// before and after.
    let keepsItsEntries: Bool

    /// The counts as a generation on `box`'s session begins, the session's
    /// inside the turn's deadline like everything else the turn waits on.
    /// Without them the race the generation runs in, with no time left, ends
    /// it at once.
    static func begin<Domain: AskDomain>(
        collector: AskCollector<Row>, box: AskSessionBox, deadline: ContinuousClock.Instant, setup: AskEngineSetup<Domain>
    ) async -> AskCallCount {
        let (session, clock) = (box.session, setup.clock)
        let collectorBefore = await collector.toolCallCount
        // Logged only for a read that had time to start: one entered with
        // none left, as after a search that took the whole deadline, is the
        // discard's to say.
        let hadTime = clock.now() < deadline
        let keepsItsEntries = (await AskDeadline.read(until: deadline, on: clock) {
            await session.newestToolEntries()
        } ?? nil) != nil
        let sessionBefore = keepsItsEntries
            ? 0 : await AskDeadline.read(until: deadline, on: clock) { await session.toolCallCount() }
        if sessionBefore == nil, hadTime, !Task.isCancelled {
            setup.log.routing("ran out of time reading \(box.tier.rawValue)'s tool calls")
        }
        return AskCallCount(
            collector: collector, session: session, collectorBefore: collectorBefore, sessionBefore: sessionBefore,
            keepsItsEntries: keepsItsEntries
        )
    }

    /// The generation's calls by the session's count: the calls in its newest
    /// generation's entries where it keeps them, else its transcript's growth;
    /// nil where neither can say.
    func bySession() async -> Int? {
        if keepsItsEntries {
            return await session.newestToolEntries().map { AskTranscript.callCount(of: $0) }
        }
        guard let sessionBefore else { return nil }
        return await session.toolCallCount() - sessionBefore
    }

    /// The generation's calls by the collector's.
    func byCollector() async -> Int { await collector.toolCallCount - collectorBefore }
}

/// How far a generation's stream got, noted as it goes: read from outside the
/// closure the deadline races, which it abandons where it stands.
nonisolated private final class AskStreamProgress: Sendable {
    private struct State {
        var latest = AskReplySnapshot()
        var calls: Int?
        var askedAt: ContinuousClock.Instant?
        var ranAway: AskRunaway.Site?
        var firstTool: ContinuousClock.Instant?
        var measured = StreamMeasurements()
    }

    private let state = Mutex(State())

    /// The last snapshot read, whose prose a truncated answer is made of.
    var latest: AskReplySnapshot { state.withLock { $0.latest } }

    func read(_ snapshot: AskReplySnapshot) {
        state.withLock { $0.latest = snapshot }
    }

    /// The generation's calls by the session's count (`AskCallCount`), as the
    /// snapshots last left it: on the ceiling the deadline leaves no time to
    /// read it again, and a truncated answer only the session's count grounds
    /// is still grounded.
    var calls: Int? {
        get { state.withLock { $0.calls } }
        set { state.withLock { $0.calls = newValue } }
    }

    /// When the generation was asked, if it was: the race starts nothing
    /// once the deadline has passed, and a tier asked nothing, or asked
    /// with too little of the deadline left, has said nothing for a reason
    /// of the turn's own.
    var askedAt: ContinuousClock.Instant? { state.withLock { $0.askedAt } }

    func asked(at now: ContinuousClock.Instant) {
        state.withLock { $0.askedAt = now }
    }

    /// Where the generation was stopped as a runaway, if it was.
    var ranAway: AskRunaway.Site? {
        get { state.withLock { $0.ranAway } }
        set { state.withLock { $0.ranAway = newValue } }
    }

    /// When a tool first said anything, by either of its two routes.
    var firstTool: ContinuousClock.Instant? { state.withLock { $0.firstTool } }

    func heardATool(at now: ContinuousClock.Instant) {
        state.withLock { if $0.firstTool == nil { $0.firstTool = now } }
    }

    /// What the turn's `[stream]` log line is made of: snapshots, growths, the
    /// first word and the prose's span.
    var measured: StreamMeasurements { state.withLock { $0.measured } }

    /// Every snapshot; a *growth* is one that added prose.
    func measure(characters: Int, at now: ContinuousClock.Instant) {
        state.withLock {
            $0.measured.snapshots += 1
            guard characters > $0.measured.characters else { return }
            $0.measured.characters = characters
            $0.measured.growths += 1
            if $0.measured.firstWord == nil { $0.measured.firstWord = now }
            $0.measured.lastWord = now
        }
    }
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

#endif
