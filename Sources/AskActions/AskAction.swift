/// One thing an app can do, written once and run by whatever asks for it: a
/// screen, an App Intent, a chat, a list of commands, a test.
///
///     static let lend = AskAction(
///         id: "lend",
///         title: String(localized: "Mark as Lent"),
///         systemImage: "book.closed",
///         needs: .all(.thing("book"), .text("borrower")),
///         change: { @MainActor book, borrower in
///             .changed("Lent to \(borrower).", undo: try Library.shared.lend(book, to: borrower))
///         },
///         undo: { @MainActor (loan: Loan) in Library.shared.takeBack(loan) }
///     )
///
/// Typed here, where it is written: `Input` is what it needs, one value or a
/// tuple of them, and `Undo` what takes it back. Put it in an `AskActionList`
/// to run it.
///
/// **A change comes with its undo.** There is no initializer for a change
/// without one, and its work can only say `.changed` with a value that takes
/// it back. What can't be taken back belongs on a page of the app's
/// (`init(…opens:)`), behind that page's own confirmation.
///
/// **It knows of no view.** A change can run with no window and the device
/// locked, as an App Intent does. One that opens something says so
/// (`needsApp`), and the screen that asked opens it.
///
/// **Its closures run where they are called from.** One that touches the main
/// actor's state opens with `{ @MainActor in`, and one that has to stay off it,
/// such as reading a large file, with `{ @concurrent in`.
///
/// What it says of itself reads as the erased action's: `lend.title`,
/// `lend.needsApp` (`AskAnyAction`).
@dynamicMemberLookup
nonisolated public struct AskAction<Input: Sendable, Undo: Codable & Sendable>: Sendable, Identifiable {
    /// The action as a list holds it, with its types gone.
    public internal(set) var erased: AskAnyAction
    let needs: AskNeed<Input>

    /// The action's own id (`AskAnyAction.id`).
    public var id: String { erased.id }

    /// What the action says of itself.
    public subscript<Value>(dynamicMember member: KeyPath<AskAnyAction, Value>) -> Value { erased[keyPath: member] }

    // MARK: Writing one

    /// An action that changes something, and what takes the change back.
    ///
    /// - Parameters:
    ///   - id: the action's name in code and in what is saved. Keep it for the
    ///     action's life: a saved request whose id is gone can't be run or
    ///     undone.
    ///   - title: what its button or command says, in the reader's language.
    ///   - detail: one line on what follows from it, if there is something to
    ///     say, such as how long the trash is kept.
    ///   - guide: a short English phrase for a reader that isn't a person, such
    ///     as "mark a book as lent out", where the id doesn't say.
    ///   - systemImage: its SF Symbol.
    ///   - isConfirmedFirst: whether to ask before running it even though it
    ///     can be undone, for a front that wouldn't: an App Intent does.
    ///   - needs: what it is run with.
    ///   - summary: what running it with this would do, in a few words naming
    ///     the thing: "Lend Dune to Ana". Nil, as when the thing is gone, reads
    ///     the title.
    ///   - button: what the button that runs it with this says, where `title`
    ///     says too little: "Mute for 4 Hours". Nil reads the title.
    ///   - consequence: what follows from running it with this, where that
    ///     depends on it: "Its three photos go too." Nil reads `detail`.
    ///   - refusal: why it can't be done now, in the reader's language, or nil
    ///     where it can. Asked before each offer, with nil where not everything
    ///     has been chosen yet, and again as it is run, so it holds for every
    ///     front. What depends on one value alone, such as whether that book
    ///     can be lent at all, goes with that value (`AskNeed.refusing(_:)`).
    ///   - change: does it, and says what it did. Throw `AskActionFailure` for
    ///     a line of the app's own.
    ///   - undo: takes it back: whole or not at all, and only where what it
    ///     wrote is still there (`AskRewrite`). Name its parameter's type. What
    ///     it throws is `.notSaved`, or `.refused` with an `AskActionFailure`'s
    ///     line.
    public init(
        id: String,
        title: String,
        detail: String? = nil,
        guide: String? = nil,
        systemImage: String,
        isConfirmedFirst: Bool = false,
        needs: AskNeed<Input>,
        summary: (nonisolated(nonsending) @Sendable (Input) async -> String?)? = nil,
        button: (nonisolated(nonsending) @Sendable (Input) async -> String?)? = nil,
        consequence: (nonisolated(nonsending) @Sendable (Input) async -> String?)? = nil,
        refusal: (nonisolated(nonsending) @Sendable (Input?) async -> String?)? = nil,
        change: nonisolated(nonsending) @escaping @Sendable (Input) async throws -> AskChange<Undo>,
        undo: nonisolated(nonsending) @escaping @Sendable (Undo) async throws -> AskUndoOutcome
    ) {
        self.init(
            AskAnyAction.Words(id: id, title: title, detail: detail, guide: guide, systemImage: systemImage),
            isConfirmedFirst: isConfirmedFirst, needs: needs, opens: nil,
            says: Says(summary: summary, button: button, consequence: consequence), refusal: refusal,
            change: change, undo: undo
        )
    }

    /// An action that opens a sheet or a page of the app's, whose own work can
    /// be undone: the sheet says what it did with `done(_:undo:)`.
    ///
    /// The other parameters are the change's.
    public init(
        id: String,
        title: String,
        detail: String? = nil,
        guide: String? = nil,
        systemImage: String,
        needs: AskNeed<Input>,
        summary: (nonisolated(nonsending) @Sendable (Input) async -> String?)? = nil,
        button: (nonisolated(nonsending) @Sendable (Input) async -> String?)? = nil,
        consequence: (nonisolated(nonsending) @Sendable (Input) async -> String?)? = nil,
        refusal: (nonisolated(nonsending) @Sendable (Input?) async -> String?)? = nil,
        opens: AskActionOpening,
        undo: nonisolated(nonsending) @escaping @Sendable (Undo) async throws -> AskUndoOutcome
    ) {
        self.init(
            AskAnyAction.Words(id: id, title: title, detail: detail, guide: guide, systemImage: systemImage),
            isConfirmedFirst: false, needs: needs, opens: opens,
            says: Says(summary: summary, button: button, consequence: consequence), refusal: refusal, change: nil, undo: undo
        )
    }

    /// What it says of being run with one input, where the app wrote that.
    fileprivate struct Says {
        let summary: (nonisolated(nonsending) @Sendable (Input) async -> String?)?
        let button: (nonisolated(nonsending) @Sendable (Input) async -> String?)?
        let consequence: (nonisolated(nonsending) @Sendable (Input) async -> String?)?
    }

    fileprivate init(
        _ words: AskAnyAction.Words,
        isConfirmedFirst: Bool,
        needs: AskNeed<Input>,
        opens: AskActionOpening?,
        says: Says,
        refusal: (nonisolated(nonsending) @Sendable (Input?) async -> String?)?,
        change: (nonisolated(nonsending) @Sendable (Input) async throws -> AskChange<Undo>)?,
        undo: (nonisolated(nonsending) @Sendable (Undo) async throws -> AskUndoOutcome)?
    ) {
        self.needs = needs
        erased = AskAnyAction(
            words: words, isConfirmedFirst: isConfirmedFirst, needs: needs.parts, opens: opens,
            says: AskAnyAction.Says(
                summary: Self.reading(says.summary, from: needs), button: Self.reading(says.button, from: needs),
                consequence: Self.reading(says.consequence, from: needs)
            ),
            fits: { needs.input(of: $0) != nil },
            refuse: { values, isWhole in
                if let failure = await needs.refusal(knowing: values) { return failure }
                return await refusal?(isWhole ? needs.input(of: values) : nil).map { AskActionFailure(.refused, line: $0) }
            },
            work: change.map { change in
                { @Sendable values in
                    guard let input = needs.input(of: values) else { throw AskActionFailure(.unreadable) }
                    return switch try await change(input) {
                    case .changed(let line, let undo): AskActionDone(line, undo: undo, of: words.id)
                    case .unchanged(let line): AskActionDone(line)
                    }
                }
            },
            takeBack: undo.map { undo in
                { @Sendable kept in
                    guard let value = kept.value(as: Undo.self) else { return .unknown }
                    return try await undo(value)
                }
            }
        )
    }

    /// `words` over the values of a request, or nil where they don't fit.
    private static func reading(
        _ words: (nonisolated(nonsending) @Sendable (Input) async -> String?)?, from needs: AskNeed<Input>
    ) -> AskAnyAction.Says.Line {
        { values in
            guard let words, let input = needs.input(of: values) else { return nil }
            return await words(input)
        }
    }

    // MARK: Asking for one

    /// A request to run the action with `input`, which an `AskActionList`
    /// runs, and which can be saved and run later.
    ///
    /// What doesn't fit, such as a number out of its range, is refused as it is
    /// run.
    public func request(_ input: Input) -> AskActionRequest {
        AskActionRequest(action: id, values: needs.values(of: input))
    }

    /// A request for an action that needs two values.
    public func request<First, Second>(_ first: First, _ second: Second) -> AskActionRequest where Input == (First, Second) {
        request((first, second))
    }

    /// A request for an action that needs three values.
    public func request<First, Second, Third>(
        _ first: First, _ second: Second, _ third: Third
    ) -> AskActionRequest where Input == (First, Second, Third) {
        request((first, second, third))
    }

    /// A request for an action that needs nothing.
    public func request() -> AskActionRequest where Input == Void { request(()) }

    /// What `request` asks this action to run with, or nil for another
    /// action's request, or one that doesn't fit: how a screen reads what to
    /// open.
    public func input(of request: AskActionRequest) -> Input? {
        request.action == id ? needs.input(of: request.values) : nil
    }

    /// Why the action can't be done to `first`, the first of the values it
    /// needs, whatever the others turn out to be, or nil where it can: for a
    /// menu on one thing, or an intent or a tool that has yet to ask for the
    /// rest.
    ///
    /// It asks the action's `refusal` with nothing chosen, and what is refused
    /// of that value (`AskNeed.refusing(_:)`).
    nonisolated(nonsending) public func refusal<First, Second>(
        knowing first: First
    ) async -> AskActionFailure? where Input == (First, Second) {
        await erased.refuse(needs.values(of: [first]) ?? [:], false)
    }

    /// The same, for an action that needs three values.
    nonisolated(nonsending) public func refusal<First, Second, Third>(
        knowing first: First
    ) async -> AskActionFailure? where Input == (First, Second, Third) {
        await erased.refuse(needs.values(of: [first]) ?? [:], false)
    }

    /// What a sheet the action opened did, with what takes it back.
    public func done(_ line: String, undo: Undo) -> AskActionDone { AskActionDone(line, undo: undo, of: id) }
}

// MARK: - Refusing one

nonisolated extension AskAction {
    /// The same, refused also where `why` has something to say: for an action
    /// that wasn't written here, as a chat's setting is an action of its own.
    ///
    ///     setting.action.refusing { @MainActor on in
    ///         on == true && !Alerts.areAllowed ? String(localized: "Notifications are off for this app.") : nil
    ///     }
    ///
    /// It is asked after what the action refuses itself, and as `refusal:` is:
    /// with nil where not everything has been chosen yet, and again as the
    /// action is run.
    public func refusing(_ why: nonisolated(nonsending) @escaping @Sendable (Input?) async -> String?) -> AskAction {
        var action = self
        action.erased.refuse = { [needs, refuse = erased.refuse] values, isWhole in
            if let failure = await refuse(values, isWhole) { return failure }
            return await why(isWhole ? needs.input(of: values) : nil).map { AskActionFailure(.refused, line: $0) }
        }
        return action
    }
}

// MARK: - Naming one

nonisolated extension AskAction {
    /// The same, known by `name` to a model that chooses among actions, where its
    /// `id` serves that badly.
    ///
    ///     renameBook.known(as: "rename")
    ///     renameShelf.known(as: "rename")
    ///
    /// The `id` stays the action's own, and is what a request, a saved card and
    /// an undo keep. A name is for a short English verb phrase with underscores
    /// between its words, and can change with any version.
    ///
    /// **Several actions may share one**, where people ask for them in the same
    /// words: a model tells a verb well, and badly which kind of thing it is said
    /// of. Code then chooses among them by what the reader named: the thing,
    /// where only one action's lookup has it, and then whether they said a length
    /// of time or the hours. Where that leaves more than one, a chat asks which.
    /// Two that nothing can tell apart so are among the list's `mistakes`.
    ///
    /// **One can be for when nothing is named**, or for all of them at once, so
    /// that "stop watching everything" isn't asked which:
    ///
    ///     unwatch.known(as: "stop_watching")
    ///     unwatchAll.known(as: "stop_watching", whenNothingIsNamed: true)
    ///
    /// A name that nothing has is still said to be: "stop watching Ulysses".
    ///
    /// - Parameter whenNothingIsNamed: Whether it is the one meant where a
    ///   request names nothing the others could be about. It needs no thing
    ///   itself.
    public func known(as name: String, whenNothingIsNamed: Bool = false) -> AskAction {
        var action = self
        action.erased = erased.known(as: name, whenNothingIsNamed: whenNothingIsNamed)
        return action
    }

    /// The same, as an action that opens the page of one item, and not that of a
    /// kind or a collection of them:
    ///
    ///     openBook.known(as: "open").openingOneItem()
    ///     openShelf.known(as: "open")
    ///
    /// It says how much was meant by what was named, where a chat has something
    /// of its own for the same request (`AskUncoveredAction.answeredInChat(_:guide:)`).
    /// "Open Dune" names one book, so its page is offered. "Show me my novels"
    /// names a shelf, and what is on it is for the chat to answer.
    public func openingOneItem() -> AskAction {
        var action = self
        action.erased = erased.openingOneItem()
        return action
    }
}

nonisolated extension AskAction where Undo == Never {
    /// An action that opens a sheet or a page of the app's, and has nothing to
    /// undo.
    ///
    /// A permanent change goes here too: it opens the page it is made on,
    /// which asks first.
    public init(
        id: String,
        title: String,
        detail: String? = nil,
        guide: String? = nil,
        systemImage: String,
        needs: AskNeed<Input>,
        summary: (nonisolated(nonsending) @Sendable (Input) async -> String?)? = nil,
        button: (nonisolated(nonsending) @Sendable (Input) async -> String?)? = nil,
        consequence: (nonisolated(nonsending) @Sendable (Input) async -> String?)? = nil,
        refusal: (nonisolated(nonsending) @Sendable (Input?) async -> String?)? = nil,
        opens: AskActionOpening
    ) {
        self.init(
            AskAnyAction.Words(id: id, title: title, detail: detail, guide: guide, systemImage: systemImage),
            isConfirmedFirst: false, needs: needs, opens: opens,
            says: Says(summary: summary, button: button, consequence: consequence), refusal: refusal, change: nil, undo: nil
        )
    }
}

nonisolated extension AskAction where Input: Codable & Equatable, Undo == AskRewrite<Input> {
    /// An action that sets one of the app's settings: a switch, a choice, a
    /// number. It goes back to what it was, unless it was set again since.
    ///
    ///     AskAction(
    ///         id: "theme", title: String(localized: "Change Theme"), systemImage: "paintpalette",
    ///         needs: .choice("theme", Theme.allCases) { $0.name },
    ///         get: { @MainActor in Settings.shared.theme },
    ///         set: { @MainActor in Settings.shared.setTheme($0) },
    ///         line: { "The theme is \($0.name)." }
    ///     )
    ///
    /// - Parameters:
    ///   - get: the setting as it is now.
    ///   - set: sets it, with everything the app's own control does. One that
    ///     leaves it reading as it did is a failure.
    ///   - line: what it says once it is set.
    public init(
        id: String,
        title: String,
        detail: String? = nil,
        guide: String? = nil,
        systemImage: String,
        isConfirmedFirst: Bool = false,
        needs: AskNeed<Input>,
        summary: (nonisolated(nonsending) @Sendable (Input) async -> String?)? = nil,
        button: (nonisolated(nonsending) @Sendable (Input) async -> String?)? = nil,
        consequence: (nonisolated(nonsending) @Sendable (Input) async -> String?)? = nil,
        refusal: (nonisolated(nonsending) @Sendable (Input?) async -> String?)? = nil,
        get: nonisolated(nonsending) @escaping @Sendable () async throws -> Input,
        set: nonisolated(nonsending) @escaping @Sendable (Input) async throws -> Void,
        line: @escaping @Sendable (Input) -> String
    ) {
        self.init(
            id: id, title: title, detail: detail, guide: guide, systemImage: systemImage, isConfirmedFirst: isConfirmedFirst,
            needs: needs, summary: summary, button: button, consequence: consequence, refusal: refusal,
            change: { wanted in
                let before = try await get()
                // Set even where it reads so already: one that failed half
                // done can read as asked, and only setting it again finishes it.
                try await set(wanted)
                guard try await get() == wanted else { throw AskActionFailure(.failed) }
                return before == wanted ? .unchanged(line(wanted)) : .changed(line(wanted), undo: AskRewrite(before: before, after: wanted))
            },
            undo: { rewrite in
                guard try await get() == rewrite.after else { return .changedSince }
                try await set(rewrite.before)
                return try await get() == rewrite.before ? .undone : .notSaved
            }
        )
        erased.now = AskAnyAction.Start { _ in (try? await get()).map(needs.values(of:)) }
    }
}

/// What an action's work came to: something changed, with what takes it back,
/// or nothing did.
///
/// Closed: a change that can't be taken back has no case.
nonisolated public enum AskChange<Undo: Codable & Sendable>: Sendable {
    /// It was changed. The line says so in the reader's language, and `undo` is
    /// what takes it back: ids, what was there and what was written, in no more
    /// than `AskActionUndo.maxBytes` as JSON.
    case changed(String, undo: Undo)
    /// It was so already, and nothing was changed.
    case unchanged(String)
}

/// What an action opens in the app, in place of changing something itself.
///
/// **Open** (`@nonexhaustive`): a later version may add a case, so a `switch`
/// over it takes `@unknown default`.
@nonexhaustive
nonisolated public enum AskActionOpening: Sendable, Equatable {
    /// A sheet over what is on screen: an editor, the camera, a file picker, a
    /// paywall.
    case sheet
    /// A page: a list, statistics, a permanent change with its own
    /// confirmation.
    case page
}
