public import AppIntents
public import AskActions

extension UndoableIntent {
    /// Does what `request` asks for, one of the app's actions, from the
    /// intent's `perform()`:
    ///
    ///     let done = try await run(actions.lend.request(book.id, borrower), of: actions.all)
    ///
    /// The action's own check decides, and what it says in refusing is the
    /// error's words, which Siri and Shortcuts say: let it go on out of
    /// `perform()`. An action that asks before it is done
    /// (`AskAnyAction.isConfirmedFirst`) is asked about here, in its own words.
    ///
    /// **Its undo is the app's Undo**, on the undo manager the system gave the
    /// intent, and on the next window's where that is no window's: the system
    /// launches an app with none to run an intent (`AskIntentUndo`). The app's
    /// windows take it with `askUndoesIntents(_:)`.
    ///
    /// - Parameters:
    ///   - actions: The app's list, which the request's action is in.
    ///   - onUndo: Told what came of each undo, for what the app has to do
    ///     besides. Saying why one did nothing is the window's.
    /// - Throws: `AskActionFailure`, or what the system throws where the person
    ///   says no.
    @MainActor
    @discardableResult
    public func run(
        _ request: AskActionRequest, of actions: AskActionList, onUndo: (@MainActor (AskUndoOutcome) -> Void)? = nil
    ) async throws -> AskActionDone {
        try await run([request], of: actions, onUndo: onUndo)[0]
    }

    /// Does what `requests` ask for, in order, as one change: one Undo takes
    /// back all that an intent did to several things.
    ///
    ///     try await run(books.map { actions.lend.request($0.id, borrower) }, of: actions.all)
    ///
    /// Each is checked before the first is done, so that one refused leaves
    /// nothing done. Where the app's store refuses one on the way, what was
    /// done by then stays, and can be undone. An undo takes back each that
    /// still stands, and says why where one doesn't.
    ///
    /// - Returns: What each did. Nothing for no request, which is no failure: a
    ///   search in a shortcut can find nothing.
    @MainActor
    @discardableResult
    public func run(
        _ requests: [AskActionRequest], of actions: AskActionList, onUndo: (@MainActor (AskUndoOutcome) -> Void)? = nil
    ) async throws -> [AskActionDone] {
        if let question = try await actions.question(about: requests) {
            try await requestConfirmation(actionName: question.answer, dialog: question.dialog)
        }
        return try await AskIntentUndo.shared.run(requests, of: actions, undoManager: undoManager, onUndo: onUndo)
    }
}

/// What to ask before an intent does what it was asked to.
nonisolated struct AskIntentQuestion: Equatable {
    let words: String
    /// What the button that does it says, or nil for the system's own word.
    let button: String?

    /// As they are, looked up in no catalog: they are the app's own words by now.
    var dialog: IntentDialog { IntentDialog(LocalizedStringResource(stringLiteral: words)) }

    /// `destructive`, since only what an app would rather have confirmed is
    /// asked about at all.
    var answer: ConfirmationActionName {
        guard let button else { return .continue }
        return .custom(
            acceptLabel: LocalizedStringResource(stringLiteral: button), acceptAlternatives: [],
            denyLabel: LocalizedStringResource(stringLiteral: AskActionWords.cancel), denyAlternatives: [], destructive: true
        )
    }
}

extension AskActionList {
    /// The question for those of `requests` that are asked about first, or nil
    /// where none is. Nobody is asked about what can't be done: that is thrown.
    @MainActor
    func question(about requests: [AskActionRequest]) async throws(AskActionFailure) -> AskIntentQuestion? {
        let asked = requests.filter { self[$0.action]?.isConfirmedFirst == true }
        guard !asked.isEmpty else { return nil }
        for request in requests { if let refusal = await refusal(of: request) { throw refusal } }
        var does: [String] = [], follows: [String] = [], buttons: Set<String?> = []
        for request in asked {
            buttons.insert(await button(of: request))
            if let line = await summary(of: request) { does.append(line) }
            if let line = await consequence(of: request), !follows.contains(line) { follows.append(line) }
        }
        // On one line: Shortcuts drops a line break and runs the two together.
        let words = (does + follows).joined(separator: " · ")
        // One can name its thing, which says too little for several.
        return AskIntentQuestion(words: words, button: buttons.count == 1 ? buttons.first ?? nil : nil)
    }
}
