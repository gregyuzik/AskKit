#if canImport(FoundationModels) && !os(tvOS)

import AskActions

/// Reads one request ahead of the chat's session, and takes an order to its
/// card.
///
/// **Before the session sees it**, by a generation of its own with no tools
/// (`AskPicker`), and on the device whatever tier answers. A failure there is
/// never the turn's: it is logged by its tag, and the request goes on as it
/// would have without actions. A stop is the turn's, and leaves the thread as
/// it was, since nothing here can write it.
nonisolated struct AskOrderTaker<Domain: AskDomain>: Sendable {
    let setup: AskEngineSetup<Domain>
    let turn: AskEngineTurn<Domain.Row>
    let actions: AskChatActions
    let filler: AskFormFiller
    /// What the app asked in place of the last order's card.
    let question: AskOrderQuestion?
    /// The thread's last exchange, which "it" and "the other one" are about.
    let last: AskThreadTail?

    /// What the order comes to, or nil where the request is the session's: a
    /// question, or one that couldn't be read.
    nonisolated(nonsending) func run() async throws -> AskOrderStep? {
        let started = setup.clock.now()
        func report(_ outcome: AskPickReport.Outcome) {
            setup.log.pick(AskPickReport(outcome: outcome, duration: setup.clock.now() - started))
        }
        let request = turn.question
        let desk = AskOrderDesk(
            actions: actions, filler: filler, log: setup.log, locale: setup.locale, deadline: turn.deadline,
            thread: ([last?.card?.title].compactMap(\.self) + (last?.rowTitles ?? [])).joined(separator: "\n"),
            undoable: turn.notes.undoable
        )
        if let question, let choice = question.choice(request) {
            report(.skipped(.choice))
            return try await inTime { try await desk.take(choice, for: question) }
        }

        let picker = AskPicker(actions: actions, asked: question?.text, locale: setup.locale)
        let pick: AskPick
        do {
            pick = try picker.read(try await filler.fill(
                try picker.form(),
                for: AskPickWords.pickPrompt(request, offered: last?.card?.title, about: last?.rowTitles ?? [], asked: question?.text),
                deadline: turn.deadline
            ))
        } catch {
            // The turn's own stop, and never one from below, which is a
            // failure of the pick's.
            try Task.checkCancellation()
            report(AskPickReport.Outcome(failure: error))
            return nil
        }
        var kind = pick.kind
        if case .order(let id?) = kind, let question,
           try await inTime({ await desk.isAnswer(pick, for: id, in: request, to: question) }) { kind = .answer }
        switch (kind, question) {
        case (.answer, let question?):
            report(.order(question.order.action.id))
            return try await inTime { try await desk.take(request, naming: pick.thing, for: question) }
        case (.order(let id), _):
            let isKnown = id.map { actions.list[$0] != nil || AskPickWords.undoIDs.contains($0) } ?? false
            report(id.flatMap { isKnown ? .order($0) : nil } ?? .uncovered(id))
            return try await inTime { try await desk.take(pick, for: id, of: request) }
        case (.question, _), (.answer, nil):
            report(.question)
            return nil
        }
    }

    /// `work`, inside the turn's deadline: the app's own lookups and checks are
    /// awaited in it, and one can fail to return.
    private nonisolated(nonsending) func inTime<Step: Sendable>(_ work: @escaping @Sendable () async throws -> Step) async throws -> Step {
        do {
            if let step = try await AskDeadline.run(until: turn.deadline, on: setup.clock, work) { return step }
        } catch {
            throw setup.read(error, from: nil, "an order's card couldn't be made")
        }
        setup.log.routing("ran out of time taking an order to its card")
        throw AskError.couldNotAnswer
    }
}

#endif
