public import Foundation
import os

/// What an app can do: its actions, found by their ids, and the one way to run
/// them and take them back.
///
///     static let all = AskActionList {
///         lend
///         rename
///         for setting in Setting.offered { setting.action }
///     }
///
/// Every front goes through it: a screen, an App Intent, a chat's card, a list
/// of commands, a test. So a check, a line or an undo is written once.
nonisolated public struct AskActionList: Sendable {
    /// The actions, in the order they were listed.
    public let actions: [AskAnyAction]
    /// What is wrong with the list, in English, for a test to find empty: two
    /// actions with one id, of which the first is kept, or an action that needs
    /// two values of one name.
    public let mistakes: [String]

    /// A list of `actions`, each with an id of its own.
    public init(@AskActionListBuilder _ actions: () -> [AskAnyAction]) {
        var kept: [AskAnyAction] = [], mistakes: [String] = []
        for action in actions() {
            let names = action.needs.map(\.name)
            for name in Set(names).sorted() where names.count(where: { $0 == name }) > 1 {
                mistakes.append("\(action.id) needs two values called \(name)")
            }
            if kept.contains(where: { $0.id == action.id }) {
                mistakes.append("two actions are called \(action.id)")
            } else {
                kept.append(action)
            }
        }
        self.actions = kept
        self.mistakes = mistakes
        for mistake in mistakes { Logger.actions.fault("A list of actions has a mistake: \(mistake, privacy: .public)") }
    }

    /// The action with this id.
    public subscript(id: String) -> AskAnyAction? { actions.first { $0.id == id } }

    // MARK: Before

    /// The actions that can be offered now, before anything is chosen for
    /// them: a menu, a list of commands.
    nonisolated(nonsending) public func offered() async -> [AskAnyAction] {
        var offered: [AskAnyAction] = []
        for action in actions where await action.refuse(nil) == nil { offered.append(action) }
        return offered
    }

    /// Why `request` can't be run now, in the reader's language, or nil where
    /// it can.
    nonisolated(nonsending) public func refusal(of request: AskActionRequest) async -> String? {
        guard let action = self[request.action] else { return AskActionFailure(.unknown).line }
        return await action.problem(with: request)?.line
    }

    /// What running `request` would do, in a few words: a card's title, or what
    /// to ask before running it (`AskAnyAction.isConfirmedFirst`).
    nonisolated(nonsending) public func summary(of request: AskActionRequest) async -> String? {
        guard let action = self[request.action] else { return nil }
        return await action.sumUp(request) ?? action.title
    }

    // MARK: Doing it

    /// Runs `request`, once its action's own check has let it.
    ///
    /// It needs no window. One whose action opens something is the caller's to
    /// open, and fails here (`AskActionFailure.Reason.opens`).
    @discardableResult
    nonisolated(nonsending) public func run(_ request: AskActionRequest) async throws(AskActionFailure) -> AskActionDone {
        guard let action = self[request.action] else { throw AskActionFailure(.unknown) }
        if let problem = await action.problem(with: request) { throw problem }
        guard let work = action.work else { throw AskActionFailure(.opens) }
        do {
            return try await work(request)
        } catch {
            throw AskActionFailure(error, from: action.id)
        }
    }

    /// Runs `request`, and puts what takes it back on `undoManager`: a window's,
    /// for Command-Z, or an `UndoableIntent`'s. Redo runs it again.
    ///
    /// - Parameters:
    ///   - undoManager: nil runs it all the same.
    ///   - onUndo: told what came of each undo, for a screen to say why one did
    ///     nothing.
    @MainActor
    @discardableResult
    public func run(
        _ request: AskActionRequest, undoManager: UndoManager?, onUndo: (@MainActor (AskUndoOutcome) -> Void)? = nil
    ) async throws(AskActionFailure) -> AskActionDone {
        let done = try await run(request)
        if let undoManager, let undo = done.undo {
            AskActionUndoEntry(of: request, in: self, undo: undo, on: undoManager, onUndo: onUndo).register()
        }
        return done
    }

    /// Takes back what an action did, if what it wrote is still there.
    nonisolated(nonsending) public func undo(_ undo: AskActionUndo) async -> AskUndoOutcome {
        guard let action = self[undo.action], let takeBack = action.takeBack else { return .unknown }
        do {
            return try await takeBack(undo)
        } catch let failure as AskActionFailure {
            return .refused(failure.line)
        } catch {
            _ = AskActionFailure(error, from: action.id)
            return .notSaved
        }
    }
}

/// An action in a list, with its types gone: what it says of itself, for a
/// button, a list of commands, a form, a shortcut or a model.
nonisolated public struct AskAnyAction: Sendable, Identifiable {
    /// Its name in code and in what is saved.
    public var id: String { words.id }
    /// What its button or command says, in the reader's language.
    public var title: String { words.title }
    /// One line on what follows from it.
    public var detail: String? { words.detail }
    /// What it does, in a short English phrase, where its id doesn't say.
    public var guide: String? { words.guide }
    /// Its SF Symbol.
    public var systemImage: String { words.systemImage }
    /// Whether to ask before running it, though it can be undone. An App
    /// Intent does; a card, which waits for a yes, has asked already.
    public let isConfirmedFirst: Bool
    /// The values it is run with, in order.
    public let needs: [AskAnyNeed]
    /// What it opens, or nil for one that changes something itself.
    public let opens: AskActionOpening?
    /// Whether the app has to be in front: it opens something. One that
    /// doesn't can run in the background.
    public var needsApp: Bool { opens != nil }

    struct Words {
        let id: String
        let title: String
        let detail: String?
        let guide: String?
        let systemImage: String
    }

    private let words: Words
    private let fits: @Sendable (AskActionRequest) -> Bool
    let sumUp: nonisolated(nonsending) @Sendable (AskActionRequest) async -> String?
    let refuse: nonisolated(nonsending) @Sendable (AskActionRequest?) async -> String?
    let work: (nonisolated(nonsending) @Sendable (AskActionRequest) async throws -> AskActionDone)?
    let takeBack: (nonisolated(nonsending) @Sendable (AskActionUndo) async throws -> AskUndoOutcome)?

    init(
        words: Words, isConfirmedFirst: Bool, needs: [AskAnyNeed], opens: AskActionOpening?,
        fits: @escaping @Sendable (AskActionRequest) -> Bool,
        sumUp: nonisolated(nonsending) @escaping @Sendable (AskActionRequest) async -> String?,
        refuse: nonisolated(nonsending) @escaping @Sendable (AskActionRequest?) async -> String?,
        work: (nonisolated(nonsending) @Sendable (AskActionRequest) async throws -> AskActionDone)?,
        takeBack: (nonisolated(nonsending) @Sendable (AskActionUndo) async throws -> AskUndoOutcome)?
    ) {
        self.words = words
        self.isConfirmedFirst = isConfirmedFirst
        self.needs = needs
        self.opens = opens
        self.fits = fits
        self.sumUp = sumUp
        self.refuse = refuse
        self.work = work
        self.takeBack = takeBack
    }

    nonisolated(nonsending) func problem(with request: AskActionRequest) async -> AskActionFailure? {
        guard fits(request) else { return AskActionFailure(.unreadable) }
        return await refuse(request).map { AskActionFailure(.refused, line: $0) }
    }
}

/// Lists actions of different types, with `if` and `for` among them.
@resultBuilder
nonisolated public enum AskActionListBuilder {
    public static func buildExpression<Input, Undo>(_ action: AskAction<Input, Undo>) -> [AskAnyAction] { [action.erased] }

    public static func buildExpression(_ actions: [AskAnyAction]) -> [AskAnyAction] { actions }

    public static func buildBlock(_ actions: [AskAnyAction]...) -> [AskAnyAction] { actions.flatMap(\.self) }

    public static func buildArray(_ actions: [[AskAnyAction]]) -> [AskAnyAction] { actions.flatMap(\.self) }

    public static func buildOptional(_ actions: [AskAnyAction]?) -> [AskAnyAction] { actions ?? [] }

    public static func buildEither(first actions: [AskAnyAction]) -> [AskAnyAction] { actions }

    public static func buildEither(second actions: [AskAnyAction]) -> [AskAnyAction] { actions }
}
