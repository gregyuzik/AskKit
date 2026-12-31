public import AskActions

/// One request to try an action with, and how what it changes could change
/// again before anyone undoes it.
///
///     AskActionSample(lend.request("dune", "Ana")) { @MainActor in library.takeBack("dune") }
nonisolated public struct AskActionSample: Sendable {
    let request: AskActionRequest
    let finish: (nonisolated(nonsending) @Sendable () async throws -> AskActionDone)?
    let changeSince: (nonisolated(nonsending) @Sendable () async throws -> Void)?
    /// Whether running it has to leave everything as it was.
    let changesNothing: Bool

    /// A sample of an action that changes something.
    ///
    /// - Parameters:
    ///   - request: what to run. Give each sample a thing of its own: it starts
    ///     from what the one before it left.
    ///   - changedSince: changes the same thing another way, as the reader or
    ///     another device could between the change and its undo.
    public init(_ request: AskActionRequest, changedSince: nonisolated(nonsending) @escaping @Sendable () async throws -> Void) {
        self.request = request
        finish = nil
        changeSince = changedSince
        changesNothing = false
    }

    /// A sample of an action that opens a sheet whose work can be undone.
    ///
    /// - Parameters:
    ///   - request: what opens it.
    ///   - finish: does what the sheet does as it finishes, and returns what
    ///     the sheet says (`AskAction.done(_:undo:)`).
    ///   - changedSince: changes the same thing another way.
    public init(
        _ request: AskActionRequest,
        finish: nonisolated(nonsending) @escaping @Sendable () async throws -> AskActionDone,
        changedSince: nonisolated(nonsending) @escaping @Sendable () async throws -> Void
    ) {
        self.request = request
        self.finish = finish
        changeSince = changedSince
        changesNothing = false
    }

    /// A sample of an action that opens something with nothing to undo.
    public init(opening request: AskActionRequest) {
        self.request = request
        finish = nil
        changeSince = nil
        changesNothing = false
    }

    /// A sample of an action that runs and changes nothing the app keeps: one
    /// that checks something, or opens a page on the web.
    ///
    /// It is run once. Nothing the test reads may have changed, and it may keep
    /// no undo.
    public init(changingNothing request: AskActionRequest) {
        self.request = request
        finish = nil
        changeSince = nil
        changesNothing = true
    }
}

/// Something a list of actions gets wrong.
nonisolated public struct AskActionProblem: Sendable, Equatable, CustomStringConvertible {
    /// What is wrong.
    ///
    /// **Open** (`@nonexhaustive`): a later version may add a case, so a
    /// `switch` over it takes `@unknown default`.
    @nonexhaustive
    nonisolated public enum Kind: Sendable, Equatable {
        /// The list itself has a mistake (`AskActionList.mistakes`).
        case list
        /// No sample runs the action.
        case noSample
        /// The sample doesn't suit its action: it can't be read back, is
        /// refused, or fails.
        case sample
        /// It can be done, and says that it can't while some of what it needs
        /// isn't known, so no menu offers it.
        case refusedEarly
        /// It ran and nothing the test reads was changed.
        case changedNothing
        /// Its sample says that it changes nothing, and it changed something or
        /// kept an undo.
        case changedSomething
        /// It changed something and kept nothing to undo it with.
        case noUndo
        /// Its undo didn't put things back as they were.
        case notPutBack
        /// Asked for a second time, its undo was made again.
        case undoneTwice
        /// Its undo wrote over a later change.
        case overwrote
    }

    /// The action's id, or nil for the list's own.
    public let action: String?
    public let kind: Kind
    /// What happened, in English.
    public let description: String
}
