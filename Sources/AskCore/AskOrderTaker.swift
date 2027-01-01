#if canImport(FoundationModels) && !os(tvOS)

import AskActions

/// Reads one request ahead of the chat's session, and takes an order to its
/// card.
///
/// **Before the session sees it**, by generations of their own with no tools,
/// and on the device whatever tier answers: what kind of request it is
/// (`AskKindForm`), and for an order, which one (`AskPicker`). A failure there
/// is never the turn's: it is logged by its tag, and the request goes on as it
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
    /// question, what the chat answers itself however it is said, or one that
    /// couldn't be read.
    nonisolated(nonsending) func run() async throws -> AskOrderStep? {
        let started = setup.clock.now()
        func report(_ outcome: AskPickReport.Outcome) { self.report(outcome, after: setup.clock.now() - started) }
        let request = turn.question, desk = self.desk
        if let question, let choice = question.choice(request) {
            report(.skipped(.choice))
            return goingOn(from: question, to: try await inTime {
                let step = try await desk.take(choice, for: question)
                // The action is the reader's own choice, so what it still needs
                // has a form too, with the rest of what they said in it.
                guard question.offered != nil, case .asks(var asks) = step else { return step }
                asks.form = asks.formRequest
                return .asks(asks)
            })
        }

        var picker = AskPicker(actions: actions, asked: question?.text, locale: setup.locale)
        let prompt = AskPickWords.pickPrompt(request, offered: last?.card?.title, about: last?.rowTitles ?? [], asked: question?.text)
        // Whether it was told for an order ahead of the pick. One change of
        // several was, with the others, and the pick says whether it is one by
        // itself.
        var isTold = question == nil && turn.notes.isOneOfSeveral
        var first: AskPick
        do {
            if question == nil, !isTold {
                let kind = try await self.kind(of: prompt)
                isTold = kind == .asksSomething ? try await isAnOrderWithoutTheCard(prompt) : kind.isOrder
                guard isTold else {
                    report(kind == .asksHow ? .howTo : .question)
                    return nil
                }
                // A request to go and look, and a report for the app to write
                // down, are near to a question: "tell me whether my hold has come
                // in", "did I lend it to Sam". So the next form tells them again,
                // and what is a question only beside the last card.
                picker.isOrder = kind == .wantsItDone
            }
            first = try picker.read(try await filler.fill(try picker.form(), for: prompt, deadline: turn.deadline))
            // Told with the others, one change of several has had no form of its own
            // for that. So where the pick takes it for a question, it is told as any
            // request is, and read again if it is an order.
            if question == nil, turn.notes.isOneOfSeveral, first.kind == .question, try await self.kind(of: prompt) == .wantsItDone {
                picker.isOrder = true
                first = try picker.read(try await filler.fill(try picker.form(), for: prompt, deadline: turn.deadline))
            }
        } catch {
            // The turn's own stop, and never one from below, which is a
            // failure of the form's.
            try Task.checkCancellation()
            // The guardrails check all that a prompt holds, so they can refuse
            // the long list and not the short ones. Where the kind itself
            // couldn't be told, nothing says that it is an order.
            if isTold, !(error is AskFormFiller.Failure),
               let taken = try await readTheOtherWay(prompt, desk, isOrder: picker.isOrder, since: started) { return taken.step }
            report(AskPickReport.Outcome(failure: error))
            return nil
        }
        var named = isTold ? try await named(beside: first, desk) : nil
        if let things = named, mayAskForSeveral(first, things) {
            named = nil
            switch try await changes(naming: things) {
            case .several(let changes):
                report(.several(changes.count))
                return .several(changes)
            case .unclear: first.isFirstOfSeveral = true
            case .one: break
            }
        }
        let pick = first
        if isTold, pick.kind == .order(nil), let taken = try await readTheOtherWay(prompt, desk, isOrder: true, since: started) { return taken.step }
        var kind = pick.kind
        if case .order(let id?) = kind, let question,
           try await inTime({ await desk.isAnswer(pick, for: id, in: request, to: question) }) { kind = .answer }
        if case .order(let id?) = kind, actions.names.contains(id), !parts.isEmpty {
            return try await readAgain(pick, for: id, prompt, desk, unasked: named, since: started)
        }
        if case .order(let id?) = kind {
            let found = try await checked(id, for: prompt)
            if found != id, actions.answersInChat(found) { return try await offer(pick, for: id, or: found, desk, since: started) }
            kind = .order(found)
        }
        switch (kind, question) {
        case (.answer, let question?):
            guard let offered = question.offered else {
                report(.order(question.name))
                return goingOn(from: question, to: try await inTime { try await desk.take(request, naming: pick.thing, for: question) })
            }
            let step = try await inTime { Taken(step: try await desk.take(request, choosingFrom: offered, in: question)) }.step
            report(step == nil ? .question : .skipped(.choice))
            return step.map { goingOn(from: question, to: $0) }
        case (.order(let id?), _) where actions.answersInChat(id): return leave(id, since: started)
        case (.order(let id), _):
            let isKnown = id.map { actions.names.contains($0) || AskPickWords.undoIDs.contains($0) } ?? false
            report(id.flatMap { isKnown ? .order($0) : nil } ?? .uncovered(id))
            return try await inTime { try await desk.take(pick, for: id, of: request) }
        case (.question, _), (.answer, nil):
            report(.question)
            return nil
        }
    }

    private var desk: AskOrderDesk {
        AskOrderDesk(
            actions: actions, filler: filler, log: setup.log, locale: setup.locale, deadline: turn.deadline,
            thread: ([last?.card?.title].compactMap(\.self) + (last?.rowTitles ?? [])).joined(separator: "\n"),
            undoable: turn.notes.undoable, isOneOfSeveral: turn.notes.isOneOfSeveral
        )
    }

    /// What an order written word for word as its card has it comes to, and the
    /// report of it, with no model: nil for any other request (`AskTitleReader`),
    /// and where the app's lookups take longer than every request can wait.
    ///
    /// Not while the app has asked for a text, which can be any words.
    nonisolated(nonsending) func readTitle() async throws -> (step: AskOrderStep, report: AskPickReport)? {
        guard question?.choice(turn.question) == nil, question?.isForText != true else { return nil }
        let started = setup.clock.now(), desk = self.desk, request = turn.question
        let read = try await AskDeadline.run(until: min(turn.deadline, started + AskTitleReader.limit), on: setup.clock) {
            await AskTitleReader(desk: desk, request: request)?.order()
        }
        guard let read else {
            setup.log.routing("ran out of time looking for an order by its title")
            return nil
        }
        guard let titled = read else { return nil }
        let report = AskPickReport(outcome: .order(titled.name), duration: setup.clock.now() - started, isByTitle: true)
        return (try await inTime { try await desk.take(titled) }, report)
    }

    private nonisolated(nonsending) func kind(of prompt: String) async throws -> AskPickWords.Kind {
        let form = AskKindForm(actions: actions, locale: setup.locale)
        return try form.read(try await filler.fill(try form.form(), for: prompt, deadline: turn.deadline))
    }

    /// Whether a request told for a question beside the last card is an order
    /// without it. Not where there is no card, nor where it couldn't be told again.
    ///
    /// The card is there so that "it" has something to be. Beside it, "I want to
    /// write a review of it" is told for a question about the card's thing.
    private nonisolated(nonsending) func isAnOrderWithoutTheCard(_ prompt: String) async throws -> Bool {
        let bare = withoutTheCard(prompt)
        guard bare != prompt else { return false }
        let kind = try await tried("what a request is without the last card couldn't be told") { try await self.kind(of: bare) }
        return kind?.isOrder == true
    }

    /// What came of a typed answer to a few actions, or of a second reading
    /// alone: nil within, where the chat reads it.
    private struct Taken: Sendable { let step: AskOrderStep? }

    /// Leaves the request to the session: it is `id`, which the chat answers
    /// itself.
    private func leave(_ id: String, since started: ContinuousClock.Instant) -> AskOrderStep? {
        report(.answeredInChat(id), after: setup.clock.now() - started)
        return nil
    }

    /// What an order comes to that one reading has for `id`, an action, and
    /// another for `other`, which the chat answers itself: that action to say yes
    /// or no to where something says that it was meant, and else the session's
    /// (`AskOrderDesk.Candidate.isMeant(by:)`).
    ///
    /// "Show me something for a rainy evening" is a reading for an action about
    /// "rainy evening", which the app has nothing of. "Write a review of Emma" has
    /// its book, and given to the chat it would be an order lost. No to the one
    /// offered is the chat's answer. "Show me who has Emma", read for lending a
    /// book that is lent, is no order that could be lost.
    private nonisolated(nonsending) func offer(
        _ pick: AskPick, for id: String, or other: String, _ desk: AskOrderDesk, since started: ContinuousClock.Instant
    ) async throws -> AskOrderStep? {
        try await offer(try await inTime { [await desk.candidates(pick, for: id, of: turn.question)] }, or: other, desk, since: started)
    }

    /// The same, where `readings` have it for more than one action.
    private nonisolated(nonsending) func offer(
        _ readings: [[AskOrderDesk.Candidate]], or other: String, _ desk: AskOrderDesk, since started: ContinuousClock.Instant
    ) async throws -> AskOrderStep? {
        let meant = readings.map { $0.filter { $0.isMeant(by: turn.question) } }
        let few = try await inTime { try await desk.few(of: meant, or: nil, for: turn.question) }
        return few.isEmpty ? leave(other, since: started) : try await choice(of: few, desk, since: started)
    }

    // MARK: - Several changes

    /// Whether the request can be for several changes: the app has them read, and
    /// it isn't one of several itself.
    private var readsSeveral: Bool { actions.readsSeveral && !turn.notes.isOneOfSeveral }

    /// The app's things that the request names beside `pick`, or nil where it can't
    /// be for several changes, and nobody has to know.
    private nonisolated(nonsending) func named(beside pick: AskPick, _ desk: AskOrderDesk) async throws -> AskOrderDesk.NamedThings? {
        guard readsSeveral, case .order(let id) = pick.kind else { return nil }
        let request = turn.question, meant = actions.offerable.filter { $0.name == id }
        return try await inTime { await desk.named(beside: pick, for: meant, in: request) }
    }

    /// The changes the request asks for, each as a request of its own. Where they
    /// couldn't be written out it is one order, and its card says that it is for
    /// one.
    private nonisolated(nonsending) func changes(naming named: AskOrderDesk.NamedThings) async throws -> AskChangesForm.Written {
        let form = AskChangesForm(locale: setup.locale, named: named), request = turn.question
        return try await tried("the changes an order asks for couldn't be written out") {
            try form.read(try await filler.fill(try form.form(), for: AskPrompt.fencedQuestion(request), deadline: turn.deadline), of: request)
        } ?? .unclear
    }

    /// Whether the first reading is a reason to ask what the changes are: it has a
    /// second action, or the same one twice, or there is something in the
    /// request that it has no place for (`AskOrderDesk.NamedThings.leavesSomethingOut`).
    /// An order for one change has none and waits for nothing. The other reason is
    /// two readings that differ (`readAgain(_:for:_:_:unasked:since:)`).
    private func mayAskForSeveral(_ pick: AskPick, _ named: AskOrderDesk.NamedThings) -> Bool {
        guard pick.isTwice else { return pick.isFirstOfSeveral || named.leavesSomethingOut }
        // Once more for another of its things: an action that takes several has them
        // all on its one card. And one that writes something down is as readily
        // written twice for a text with two things in it, "side A and then side B".
        let subjects = actions.offerable.filter { pick.kind == .order($0.name) }.map { (need: $0.subject, writes: $0.needs.contains(where: \.isText)) }
        return !subjects.contains { $0.need?.takesSeveral == true } && (named.leavesSomethingOut || !subjects.contains { $0.need != nil && $0.writes })
    }

    /// `step`, which is what the answer to `question` comes to, with the changes
    /// that waited for it: they come after this turn now.
    private func goingOn(from question: AskOrderQuestion, to step: AskOrderStep) -> AskOrderStep {
        guard let further = question.further else { return step }
        turn.continuation.yield(.furtherChanges(further))
        guard case .asks(var asks) = step else { return step }
        asks.further = further
        return .asks(asks)
    }

    private func report(_ outcome: AskPickReport.Outcome, after took: Duration) {
        setup.log.pick(AskPickReport(outcome: outcome, duration: took))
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
    ///
    /// **What the second has for the chat to answer gets no card**, and no check,
    /// which has the two for the action as readily (`offer(_:for:or:_:since:)`).
    ///
    /// **A name nothing has is asked about too**, where the order can be for
    /// something else (`AskOrderDesk.few(besides:for:or:of:)`).
    ///
    /// - Parameter unasked: what the request names, where nobody has asked yet
    ///   whether it is for several changes. Two readings that differ can each have one
    ///   of two, unless both are about one thing.
    private nonisolated(nonsending) func readAgain(
        _ pick: AskPick, for id: String, _ prompt: String, _ desk: AskOrderDesk, unasked: AskOrderDesk.NamedThings?,
        since started: ContinuousClock.Instant
    ) async throws -> AskOrderStep? {
        let again = try await promptAgain(pick, for: id, prompt, desk)
        let second = try await second(for: again, isOrder: question == nil, isFirstOfSeveral: pick.isFirstOfSeveral)
        if case .order(let other?) = second?.kind, actions.answersInChat(other) {
            return try await offer(pick, for: id, or: other, desk, since: started)
        }
        let isUncovered = if case .order(let other?) = second?.kind { actions.uncovered.contains { $0.id == other } } else { false }
        let found = second == nil || isUncovered ? try await checked(id, for: prompt) : id
        let took = setup.clock.now() - started
        guard found == id else {
            guard !actions.answersInChat(found) else { return try await offer(pick, for: id, or: found, desk, since: started) }
            report(.uncovered(found), after: took)
            return try await inTime { try await desk.take(pick, for: found, of: turn.question) }
        }
        switch try await inTime({ await desk.weigh(pick, second, of: turn.question) }) {
        case .agreed(let pick, let id):
            let step = try await inTime { try await desk.take(pick, for: id, of: turn.question) }
            if case .unfound(pick.thing) = step, let other = try await other(than: [id], for: withoutTheCard(prompt)) {
                if case .order(let other?) = other.kind, actions.answersInChat(other) { return leave(other, since: started) }
                if let few = try await inTime({ await desk.few(besides: pick, for: id, or: other, of: turn.question) }) {
                    return try await choice(of: few, desk, since: started)
                }
            }
            report(.order(id), after: took)
            return step
        case .settled(let only): return try await take(only, desk, since: started)
        case .settledByNow(let only, let refused):
            // How it is now tells a thing from its opposite, unless what they
            // want is so already: "take the star off" something with none. So
            // it is the card where one more reading, of the two alone, has it
            // for that, and where it doesn't they are told and asked. Where
            // neither can be done, that reading says whose reason to give.
            let names = [only, refused].map(\.order.action.name), between = try await reading(among: names, for: again)
            if only.refusal != nil { return try await take(between?.kind == .order(names[1]) ? refused : only, desk, since: started) }
            if between?.kind == .order(names[0]) { return try await take(only, desk, since: started) }
            return try await choice(of: [only], ratherThan: refused, desk, since: started)
        case .unsure(let readings):
            if let unasked, second != nil, !AskOrderDesk.areAboutOneThing(readings),
               case .several(let changes) = try await changes(naming: unasked) {
                report(.several(changes.count), after: setup.clock.now() - started)
                return .several(changes)
            }
            // A second reading that couldn't be made says the model is busy or
            // won't have the request: the first's is enough to ask about. And
            // two that are about one thing have the order half right: it is for
            // one of them.
            let isEnough = second == nil || AskOrderDesk.areAboutOneThing(readings)
            let other = isEnough ? nil : try await other(than: readings.joined().map(\.order.action.name) + [id], for: again)
            if case .order(let other?) = other?.kind, actions.answersInChat(other) { return try await offer(readings, or: other, desk, since: started) }
            return try await choice(of: try await inTime { try await desk.few(of: readings, or: other, for: turn.question) }, desk, since: started)
        }
    }

    /// What an order comes to that the first reading has for nothing the app can
    /// do, or that it couldn't be made of: what the second alone has it for, to
    /// ask about, since one reading isn't sure. Nil where that is nothing the app
    /// can do either, or where the list is too short for a second. What the chat
    /// answers itself is the session's here too.
    ///
    /// It goes without the last card (`withoutTheCard(_:)`). With no first
    /// reading to hold against it, what the card drew it to would be offered.
    ///
    /// - Parameter isOrder: it has been told for one, and for one that isn't
    ///   near to a question. Otherwise the second reading tells it again.
    private nonisolated(nonsending) func readTheOtherWay(
        _ prompt: String, _ desk: AskOrderDesk, isOrder: Bool, since started: ContinuousClock.Instant
    ) async throws -> Taken? {
        let prompt = withoutTheCard(prompt)
        guard !parts.isEmpty, let pick = try await second(for: prompt, isOrder: isOrder), case .order(let id?) = pick.kind else { return nil }
        guard !actions.answersInChat(id) else { return Taken(step: leave(id, since: started)) }
        let found = try await checked(id, for: prompt)
        guard !actions.answersInChat(found) else { return Taken(step: try await offer(pick, for: id, or: found, desk, since: started)) }
        guard found == id, actions.names.contains(id) else { return nil }
        let few = try await inTime { try await desk.few(of: [await desk.candidates(pick, for: id, of: turn.question)], or: nil, for: turn.question) }
        return few.isEmpty ? nil : Taken(step: try await choice(of: few, desk, since: started))
    }

    /// Takes `order`, all that is left of what the readings came to, to its card
    /// or to why it can't be done.
    private nonisolated(nonsending) func take(
        _ order: AskOrderDesk.Candidate, _ desk: AskOrderDesk, since started: ContinuousClock.Instant
    ) async throws -> AskOrderStep {
        let took = setup.clock.now() - started
        let step = try await inTime { try await desk.start(over: order.order) }
        report(.order(order.order.action.name), after: took)
        return step
    }

    /// Has the reader choose from `few`, what an order can be for. Where none of
    /// it can be done now, the first says why: there is nothing to choose.
    ///
    /// - Parameter refused: what it can be for too and can't be done now, which
    ///   the question opens by saying.
    private nonisolated(nonsending) func choice(
        of few: [AskOrderDesk.Candidate], ratherThan refused: AskOrderDesk.Candidate? = nil, _ desk: AskOrderDesk, since started: ContinuousClock.Instant
    ) async throws -> AskOrderStep {
        if let first = few.first, first.refusal != nil { return try await take(first, desk, since: started) }
        let question = try await inTime { await desk.question(offering: few, ratherThan: refused) }
        report(.unsure(few.map(\.order.action.name).uniqued()), after: setup.clock.now() - started)
        return .asks(question)
    }

    /// The prompt for reading an order again that `pick` read as one for `id`:
    /// the first reading's `prompt`, or that without the last card where the
    /// request names nothing.
    ///
    /// Two readings beside the card can be drawn alike. Without it the second has
    /// only what was said: where that comes to the same action, the order is
    /// about the card's thing as before, and where it doesn't, the reader
    /// chooses.
    private nonisolated(nonsending) func promptAgain(_ pick: AskPick, for id: String, _ prompt: String, _ desk: AskOrderDesk) async throws -> String {
        let bare = withoutTheCard(prompt)
        guard bare != prompt, try await inTime({ await desk.namesNothing(pick, for: id, in: turn.question) }) else { return prompt }
        return bare
    }

    /// The first reading's `prompt`, without the last card where that is about
    /// something.
    ///
    /// The card is there for "mute it too". But it draws an order that names
    /// nothing, or nothing the app has, to its own thing, and to an action that
    /// goes with one.
    private func withoutTheCard(_ prompt: String) -> String {
        guard let last, last.card != nil, !last.rowTitles.isEmpty else { return prompt }
        return AskPickWords.pickPrompt(turn.question, offered: nil, about: [], asked: question?.text)
    }

    /// The order read the other way (`AskPartPicker`), within the time one form
    /// may take, or nil where it couldn't be. The two run one after the other,
    /// as every generation does (`AskGenerationGate`).
    private nonisolated(nonsending) func second(for prompt: String, isOrder: Bool, isFirstOfSeveral: Bool = false) async throws -> AskPick? {
        let picker = AskPartPicker(actions: actions, parts: parts, locale: setup.locale, isOrder: isOrder)
        let deadline = min(turn.deadline, setup.clock.now() + AskFormFiller.limit)
        return try await tried("an order couldn't be read a second time") {
            guard let part = try picker.part(in: try await filler.fill(try picker.partForm(), for: prompt, deadline: deadline)) else {
                return AskPick(kind: .question, thing: "", isFirstOfSeveral: false)
            }
            let filled = try await filler.fill(try picker.form(among: part.names), for: prompt, deadline: deadline)
            return try picker.read(filled, isFirstOfSeveral: isFirstOfSeveral)
        }
    }

    /// What the order is for if it is for none of `names`, all that two readings
    /// came to: one more to choose from. Nil where it is for nothing else either.
    private nonisolated(nonsending) func other(than names: [String], for prompt: String) async throws -> AskPick? {
        let rest = actions.names.filter { !names.contains($0) }
        return rest.isEmpty ? nil : try await reading(among: rest, for: prompt)
    }

    /// What the order is for with nothing but `names` of the app's to choose
    /// from, or nil where that couldn't be read.
    private nonisolated(nonsending) func reading(among names: [String], for prompt: String) async throws -> AskPick? {
        let picker = AskPartPicker(actions: actions, parts: parts, locale: setup.locale)
        return try await tried("which of \(names.count) actions an order is for couldn't be read") {
            try picker.read(try await filler.fill(try picker.form(among: names), for: prompt, deadline: turn.deadline), isFirstOfSeveral: false)
        }
    }

    /// What an order the pick read as one for `id` is for, once it has been
    /// looked at beside what none of its actions does (`AskPickCheck`). A check that
    /// fails says nothing against the order, and it stands.
    private nonisolated(nonsending) func checked(_ id: String, for prompt: String) async throws -> String {
        guard let check = AskPickCheck(of: id, in: actions, locale: setup.locale) else { return id }
        let found = try await tried("an order for \(id) couldn't be checked") {
            try AskForm.chosen(in: try await filler.fill(try check.form(), for: prompt, deadline: turn.deadline))
        }
        if let found, found != id {
            setup.log.routing("[pick] an order for \(id) is one for \(found), which \(actions.answersInChat(found) ? "the chat answers" : "can't be done")")
        }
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
