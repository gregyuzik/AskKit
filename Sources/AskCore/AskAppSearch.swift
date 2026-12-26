#if canImport(FoundationModels) && !os(tvOS)

/// The search the app runs for a model that would not, in a grounded retry:
/// the planner picks the search arguments, or none is asked when the domain's
/// are `AskNoSearchArguments`, and the app runs the search through the
/// domain's own code path. Inside what is left of the turn's deadline, with
/// the wait row hearing the search the way it hears a tool the model calls.
nonisolated struct AskAppSearch<Domain: AskDomain>: Sendable {
    let setup: AskEngineSetup<Domain>
    let turn: AskEngineTurn<Domain.Row>
    /// The session the first answer was written on, or the one it was seeded
    /// into: its planner picks the arguments, and its collector and relay hear
    /// the search.
    let open: AskOpenSession<Domain.Row>

    /// The rows the domain's search found for the question, as it wrote them
    /// for a model to read.
    ///
    /// `domainLines` are the attempt's own `promptLines`, and its scope's line
    /// when it has one, without what else its first prompt carried: the
    /// planner is a session of its own that wants none of that.
    ///
    /// `referentLine` is what the thread's last answer was about
    /// (`AskContinuation.referentLine(_:)`), nil for a thread with none. The
    /// planner takes it ahead of the question: it sees no transcript, and
    /// without it a "which of those…" plans a search of everything the
    /// reader owns, and the re-ask answers about all of it (#159).
    func rows(domainLines: [String], referentLine: String?) async throws -> String {
        let (domain, seam, session, collector) = (setup.domain, setup.seam, open.session, open.collector)
        let (tier, continuation) = (open.tier, turn.continuation)
        let context = AskToolContext(
            collector: collector, relay: open.relay,
            // The flag the turn's session was built with, so the search keeps
            // the rules its tools keep: a standalone answer has no card to
            // show a proposal on.
            rowLimit: domain.rowLimit(for: tier), tier: tier, isConversation: turn.mode.joinsThread
        )
        let planPrompt = AskPrompt.promptText(
            prefix: "", lines: domainLines + [referentLine].compactMap(\.self), question: turn.question
        )
        let planInstructions = domain.searchPlanInstructions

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
            defer { await open.relay.end() }
            await open.relay.begin { continuation.yield(.activity($0)) }
            rows = try await AskDeadline.run(until: turn.deadline, on: setup.clock) {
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
                    } catch {
                        // Triaged here, by the tier the session runs on,
                        // which is what `tier` is: on a router's on-device
                        // session answering for Private Cloud Compute, the
                        // planner's rate limit is the on-device model's, and
                        // read as Private Cloud Compute's it would cool that
                        // tier and hand the turn down to the model that just
                        // failed.
                        throw setup.read(error, from: tier, "the grounded retry's planner failed on \(tier.rawValue)")
                    }
                }
                // The rows this records ARE this turn's, and they are recorded
                // before the prompt that carries them exists — so the
                // generation it is sent on is told to skip its own
                // `beginTurn` (`AskGeneration.rowsAlreadyRecorded`).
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
                } catch {
                    throw setup.read(error, from: nil, "the domain's search failed on \(tier.rawValue)")
                }
            }
        }
        // The first answer read nothing, and under `.retrieval`, the one
        // policy with a retry, it is never shown, so a search that runs out
        // of time leaves nothing to keep.
        guard let rows else {
            setup.log.routing("\(tier.rawValue) ran out of time searching for the model")
            throw AskError.couldNotAnswer
        }
        return rows
    }

    /// `rows` as the re-ask's prompt carries them: fenced, as data.
    static func line(for rows: String) -> String {
        "Answer only from these, without searching again: <tool_result>"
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
    }
}

#endif
