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
    /// The parts of what the app can do that an order is read a second time by,
    /// or none where once is enough (`AskChatActions.parts(from:)`).
    let parts: [AskActionPart]
    let filler: AskFormFiller
    /// What the app asked in place of the last order's card.
    let question: AskOrderQuestion?
    /// The thread's last exchange, which "it" and "the other one" are about.
    let last: AskThreadTail?

    /// What the order comes to, or nil where the request is the session's: a
    /// question, or one that couldn't be read.
    nonisolated(nonsending) func run() async throws -> AskOrderStep? {
        let started = setup.clock.now()
        func report(_ outcome: AskPickReport.Outcome) { self.report(outcome, after: setup.clock.now() - started) }
        let request = turn.question
        let desk = AskOrderDesk(
            actions: actions, filler: filler, log: setup.log, locale: setup.locale, deadline: turn.deadline,
            thread: ([last?.card?.title].compactMap(\.self) + (last?.rowTitles ?? [])).joined(separator: "\n"),
            undoable: turn.notes.undoable
        )
        if let question, let choice = question.choice(request) {
            report(.skipped(.choice))
            return try await inTime {
                let step = try await desk.take(choice, for: question)
                // The action is the reader's own choice, so what it still needs
                // has a form too, with the rest of what they said in it.
                guard question.offered != nil, case .asks(var asks) = step else { return step }
                asks.form = asks.formRequest
                return .asks(asks)
            }
        }

        let picker = AskPicker(actions: actions, asked: question?.text, locale: setup.locale)
        var prompt = AskPickWords.pickPrompt(request, offered: last?.card?.title, about: last?.rowTitles ?? [], asked: question?.text)
        var pick: AskPick
        do {
            pick = try picker.read(try await filler.fill(try picker.form(), for: prompt, deadline: turn.deadline))
        } catch {
            // The turn's own stop, and never one from below, which is a
            // failure of the pick's.
            try Task.checkCancellation()
            report(AskPickReport.Outcome(failure: error))
            return nil
        }
        var kind = pick.kind
        if case .order(let id?) = kind, let question,
           try await inTime({ [pick] in await desk.isAnswer(pick, for: id, in: request, to: question) }) { kind = .answer }
        if case .order(let id?) = kind, last?.card != nil, actions.names.contains(id) {
            (pick, prompt) = try await afterTheCard(pick, for: id, by: picker, prompt, desk)
            kind = pick.kind
        }
        if case .order(let id?) = kind, actions.names.contains(id), !parts.isEmpty {
            return try await readAgain(pick, for: id, prompt, desk, since: started)
        }
        if case .order(let id?) = kind { kind = .order(try await checked(id, for: prompt)) }
        switch (kind, question) {
        case (.answer, let question?):
            guard let offered = question.offered else {
                report(.order(question.name))
                return try await inTime { [pick] in try await desk.take(request, naming: pick.thing, for: question) }
            }
            let step = try await inTime { Taken(step: try await desk.take(request, choosingFrom: offered, in: question)) }.step
            report(step == nil ? .question : .skipped(.choice))
            return step
        case (.order(let id), _):
            let isKnown = id.map { actions.names.contains($0) || AskPickWords.undoIDs.contains($0) } ?? false
            report(id.flatMap { isKnown ? .order($0) : nil } ?? .uncovered(id))
            return try await inTime { [pick] in try await desk.take(pick, for: id, of: request) }
        case (.question, _), (.answer, nil):
            report(.question)
            return nil
        }
    }

    /// What came of a typed answer to a few actions: nil within, where it is
    /// for none of them and the chat reads it.
    private struct Taken: Sendable { let step: AskOrderStep? }

    private func report(_ outcome: AskPickReport.Outcome, after took: Duration) {
        setup.log.pick(AskPickReport(outcome: outcome, duration: took))
    }

    // MARK: - After a card

    /// `pick`, an order for `id` read beside the card the chat last offered, and
    /// the prompt for what is still to be read of it: those it was read by, or
    /// both without the card where the order has nothing to do with it.
    ///
    /// The card is there for "mute it too", and a request that names nothing
    /// and doesn't point back is given its thing as readily, and an action to go
    /// with it. So where only the thread can have said what the order is about
    /// (`AskOrderDesk.namer(of:for:in:)`), the model is asked whether it points
    /// back, and one that doesn't is read as in a new chat. That takes an order
    /// that points back one short generation, and every other none. Where it
    /// can't be told, the order stands.
    private nonisolated(nonsending) func afterTheCard(
        _ pick: AskPick, for id: String, by picker: AskPicker, _ prompt: String, _ desk: AskOrderDesk
    ) async throws -> (AskPick, String) {
        let request = turn.question, titles = last?.rowTitles ?? []
        // With no titles either: they are the card's own things.
        let bare = AskPickWords.pickPrompt(request, offered: nil, about: [], asked: nil)
        switch try await inTime({ await desk.namer(of: pick, for: id, in: request) }) {
        case .request: return (pick, prompt)
        // An order that needs no thing isn't about the card's, where it has one.
        case .nobody: return (pick, titles.isEmpty ? prompt : bare)
        case .thread: break
        }
        let isNew = try await tried("whether an order is about the last card's thing couldn't be told") {
            let form = try AskForm(choosing: [AskPickWords.onTheCard, AskPickWords.notSaid], by: AskPickWords.backInstructions, locale: setup.locale)
            return try AskForm.chosen(in: try await filler.fill(form, for: prompt, deadline: turn.deadline)) == AskPickWords.notSaid
        }
        guard isNew == true else { return (pick, prompt) }
        setup.log.routing("[pick] an order for \(id) names nothing, and isn't about the last card's thing")
        let again = try await tried("an order couldn't be read without the last card") {
            try picker.read(try await filler.fill(try picker.form(), for: bare, deadline: turn.deadline))
        }
        // Beside the card it was an order, and it still is: one for nothing named.
        guard let again, case .order = again.kind else {
            return (AskPick(kind: pick.kind, thing: "", isFirstOfSeveral: pick.isFirstOfSeveral), bare)
        }
        return (again, bare)
    }

    // MARK: - A second reading

    /// What an order comes to that `pick` read as one for `id`, from a list long
    /// enough to be read twice: a card where both readings have it for that, and
    /// where they don't, the few that either has, for the reader to choose from.
    ///
    /// **What the app can't do gets neither.** The second reading has it in its
    /// own short list, so an action both chose has been checked. Where that one
    /// reads the order as something that can't be done, or couldn't be made, the
    /// check has the last word (`AskPickCheck`): one reading that says so alone
    /// is as often wrong as right.
    private nonisolated(nonsending) func readAgain(
        _ pick: AskPick, for id: String, _ prompt: String, _ desk: AskOrderDesk,
        since started: ContinuousClock.Instant
    ) async throws -> AskOrderStep? {
        let second = try await second(pick, for: prompt)
        let isUncovered = if case .order(let other?) = second?.kind { actions.uncovered.contains { $0.id == other } } else { false }
        let found = second == nil || isUncovered ? try await checked(id, for: prompt) : id
        let took = setup.clock.now() - started
        guard found == id else {
            report(.uncovered(found), after: took)
            return try await inTime { try await desk.take(pick, for: found, of: turn.question) }
        }
        switch try await inTime({ await desk.weigh(pick, second, of: turn.question) }) {
        case .agreed(let pick, let id):
            report(.order(id), after: took)
            return try await inTime { try await desk.take(pick, for: id, of: turn.question) }
        case .unsure(let readings):
            // A second reading that couldn't be made says the model is busy or
            // won't have the request: the first's is enough to ask about.
            let other = second == nil ? nil : try await other(than: readings.joined().map(\.order.action.name) + [id], for: prompt)
            let question = try await inTime { await desk.question(offering: try await desk.few(of: readings, or: other, for: turn.question)) }
            report(.unsure((question.offered ?? []).map(\.action.name).uniqued()), after: setup.clock.now() - started)
            return .asks(question)
        }
    }

    /// The order read the other way (`AskPartPicker`), within the time one form
    /// may take, or nil where it couldn't be. The two run one after the other:
    /// the on-device model serves one request at a time, so side by side they
    /// take as long, and a question would pay for both.
    private nonisolated(nonsending) func second(_ pick: AskPick, for prompt: String) async throws -> AskPick? {
        let picker = AskPartPicker(actions: actions, parts: parts, locale: setup.locale)
        let deadline = min(turn.deadline, setup.clock.now() + AskFormFiller.limit)
        return try await tried("an order couldn't be read a second time") {
            guard let part = try picker.part(in: try await filler.fill(try picker.partForm(), for: prompt, deadline: deadline)) else {
                return AskPick(kind: .question, thing: "", isFirstOfSeveral: false)
            }
            let filled = try await filler.fill(try picker.form(among: part.names), for: prompt, deadline: deadline)
            return try picker.read(filled, isFirstOfSeveral: pick.isFirstOfSeveral)
        }
    }

    /// What the order is for if it is for none of `names`, all that two readings
    /// came to: one more to choose from. Nil where it is for nothing else either.
    private nonisolated(nonsending) func other(than names: [String], for prompt: String) async throws -> AskPick? {
        let rest = actions.names.filter { !names.contains($0) }, picker = AskPartPicker(actions: actions, parts: parts, locale: setup.locale)
        guard !rest.isEmpty else { return nil }
        return try await tried("what else an order can be for couldn't be read") {
            try picker.read(try await filler.fill(try picker.form(among: rest), for: prompt, deadline: turn.deadline), isFirstOfSeveral: false)
        }
    }

    /// What an order the pick read as one for `id` is for, once it has been
    /// looked at beside what the app can't do (`AskPickCheck`). A check that
    /// fails says nothing against the order, and it stands.
    private nonisolated(nonsending) func checked(_ id: String, for prompt: String) async throws -> String {
        guard let check = AskPickCheck(of: id, in: actions, locale: setup.locale) else { return id }
        let found = try await tried("an order for \(id) couldn't be checked") {
            try AskForm.chosen(in: try await filler.fill(try check.form(), for: prompt, deadline: turn.deadline))
        }
        if let found, found != id { setup.log.routing("[pick] an order for \(id) is one for \(found), which can't be done") }
        return found ?? id
    }

    /// What `read` makes of an order that has been read once, or nil where it
    /// couldn't, which the log says as `failure`: the first reading stands. The
    /// turn's own stop is no failure of a reading's.
    private nonisolated(nonsending) func tried<Reading>(_ failure: String, _ read: () async throws -> Reading) async throws -> Reading? {
        do {
            return try await read()
        } catch {
            try Task.checkCancellation()
            setup.log.routing("[pick] \(failure): \(AskTriage.tag(for: error))")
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
