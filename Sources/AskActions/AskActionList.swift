public import Foundation
import os

/// What an app can do: its actions, found by their ids, and the one way to run
/// them and take them back.
///
///     static let all = AskActionList {
///         lend
///         rename
///         AskActionSection(String(localized: "Settings")) {
///             for setting in Setting.offered { setting.action }
///         }
///     }
///
/// Every front goes through it: a screen, an App Intent, a chat's card, a list
/// of commands, a test. So a check, a line or an undo is written once.
nonisolated public struct AskActionList: Sendable {
    /// The actions, in the order they were listed.
    public let actions: [AskAnyAction]
    /// What is wrong with the list, in English, for a test to find empty: two
    /// actions with one id, of which the first is kept, two that share a name
    /// and can't be told apart by what a reader names (`AskAction.known(as:)`),
    /// an action that needs two values of one name, one that offers choices for
    /// a text it doesn't need, one said to open an item that opens nothing or
    /// needs no thing, or one with a title for a thing it doesn't need,
    /// or for a value that isn't the only one it could be, or with more titles
    /// than a few, or with one that another action has (`AskAction.titled(_:)`). An
    /// empty title is none, and no two share it.
    public let mistakes: [String]

    /// A list of `actions`, each with an id of its own.
    public init(@AskActionListBuilder _ actions: () -> [AskAnyAction]) {
        var kept: [AskAnyAction] = [], mistakes: [String] = [], claimed: [[String?]: (id: String, isOwn: Bool)] = [:]
        for action in actions() {
            let names = action.needs.map(\.name)
            for name in Set(names).sorted() where names.count(where: { $0 == name }) > 1 {
                mistakes.append("\(action.id) needs two values called \(name)")
            }
            for name in action.offers.keys.sorted() where !action.needs.contains(where: { $0.name == name && $0.isText }) {
                mistakes.append("\(action.id) offers choices for \(name), and needs no text of that name")
            }
            if kept.contains(where: { $0.id == action.id }) {
                mistakes.append("two actions are called \(action.id)")
                continue
            }
            if action.isForNothingNamed, action.subject != nil {
                mistakes.append("\(action.id) is for when nothing is named, and needs a thing")
            }
            if action.opensOneItem, action.opens == nil || action.subject == nil {
                mistakes.append("\(action.id) is said to open one item, and \(action.opens == nil ? "opens nothing" : "needs no thing")")
            }
            if !action.titled.isEmpty, action.subject == nil {
                mistakes.append("\(action.id) has a title for a thing, and needs none")
            }
            if !action.titledValue.isEmpty, action.placeable.count != 1 {
                let why = action.placeable.isEmpty ? "none that can be read there" : "more than one that could be it"
                mistakes.append("\(action.id) has a title with a value in it, and needs \(why)")
            }
            if let most = [action.titled.count, action.titledValue.count, action.titledSwitch.count].max(), most > AskAnyAction.mostTitles {
                mistakes.append("\(action.id) has \(most) titles of one kind, and \(AskAnyAction.mostTitles) are the most")
            }
            for claim in action.claims {
                guard let other = claimed[claim.key] else { claimed[claim.key] = (action.id, claim.isOwn); continue }
                guard other.id != action.id, other.isOwn || claim.isOwn else { continue }
                mistakes.append("\(other.id) and \(action.id) are both titled “\(claim.title)”, and no request tells them apart by it")
            }
            for other in kept where other.name == action.name && other.told == action.told {
                mistakes.append(
                    "\(other.id) and \(action.id) are both known as \(action.name), and no request tells them apart: \(action.told.said)"
                )
            }
            kept.append(action)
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
        for action in actions where await action.refuse([:], false) == nil { offered.append(action) }
        return offered
    }

    /// Why `request` can't be run now, with the line to say, or nil where it
    /// can.
    nonisolated(nonsending) public func refusal(of request: AskActionRequest) async -> AskActionFailure? {
        guard let action = self[request.action] else { return AskActionFailure(.unknown) }
        guard action.fits(request.values) else { return AskActionFailure(.unreadable) }
        return await action.refuse(request.values, true)
    }

    /// Why `request`, which may leave out values that aren't known yet, can't
    /// be run whatever they turn out to be, or nil where it can: whether to
    /// offer the action on a thing, before asking for the rest.
    ///
    /// `AskAction.refusal(knowing:)` asks it with the thing itself.
    nonisolated(nonsending) public func refusal(knowing request: AskActionRequest) async -> AskActionFailure? {
        guard let action = self[request.action] else { return AskActionFailure(.unknown) }
        return await action.refuse(request.values, action.fits(request.values))
    }

    /// What running `request` would do, in a few words: a card's title, or what
    /// to ask before running it (`AskAnyAction.isConfirmedFirst`).
    nonisolated(nonsending) public func summary(of request: AskActionRequest) async -> String? {
        guard let action = self[request.action] else { return nil }
        return await action.says.summary(request.values) ?? action.title
    }

    /// What the button that runs `request` says: "Mute for 4 Hours", or the
    /// action's title where that says enough.
    nonisolated(nonsending) public func button(of request: AskActionRequest) async -> String? {
        guard let action = self[request.action] else { return nil }
        return await action.says.button(request.values) ?? action.title
    }

    /// What follows from running `request`, or nil where the action has nothing
    /// to say of it.
    nonisolated(nonsending) public func consequence(of request: AskActionRequest) async -> String? {
        guard let action = self[request.action] else { return nil }
        return await action.says.consequence(request.values) ?? action.detail
    }

    // MARK: Doing it

    /// Runs `request`, once its action's own check has let it.
    ///
    /// It needs no window. One whose action opens something is the caller's to
    /// open, and fails here (`AskActionFailure.Reason.opens`).
    @discardableResult
    nonisolated(nonsending) public func run(_ request: AskActionRequest) async throws(AskActionFailure) -> AskActionDone {
        if let refusal = await refusal(of: request) { throw refusal }
        guard let action = self[request.action], let work = action.work else { throw AskActionFailure(.opens) }
        do {
            return try await work(request.values)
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
        let done = try await run(
            [request], onUndo: { outcome, _ in onUndo?(outcome) },
            keeping: { entry in if let undoManager { entry.register(on: undoManager) } }
        )
        return done[0]
    }

    /// Runs `requests` in order as one change, which one undo takes back whole.
    ///
    /// Each is checked before the first is run, so that one refused leaves
    /// nothing done. One can still be refused on the way, by what those before
    /// it did or by the app's store: what was done by then stays, and can be
    /// undone.
    ///
    /// - Parameter keep: handed the change, for the undo stacks to put it on,
    ///   unless nothing was changed.
    @MainActor
    package func run(
        _ requests: [AskActionRequest], onUndo: @escaping @MainActor (AskUndoOutcome, UndoManager?) -> Void,
        keeping keep: @MainActor (AskActionUndoEntry) -> Void
    ) async throws(AskActionFailure) -> [AskActionDone] {
        if requests.count > 1 {
            for request in requests { if let refusal = await refusal(of: request) { throw refusal } }
        }
        let entry = AskActionUndoEntry(in: self, onUndo: onUndo)
        defer { if entry.canUndo { keep(entry) } }
        var all: [AskActionDone] = []
        for request in requests {
            let done = try await run(request)
            entry.add(request, done.undo)
            all.append(done)
        }
        return all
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
    /// What a model chooses it by: its `id`, unless the app gave it another name
    /// (`AskAction.known(as:)`), which other actions may have too.
    public internal(set) var name: String
    /// Whether it is the one of its name for a request that names nothing.
    package internal(set) var isForNothingNamed = false
    /// Whether what it opens is one item, and no kind or collection of them
    /// (`AskAction.openingOneItem()`).
    package internal(set) var opensOneItem = false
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
    /// The title of the section it is listed under (`AskActionSection`), in
    /// the reader's language, or nil for one listed in none.
    public internal(set) var section: String?
    /// What a model is told of that section (`AskActionSection.guide`).
    var sectionGuide: String?

    /// What it says of itself.
    struct Words {
        let id: String
        let title: String
        let detail: String?
        var guide: String?
        let systemImage: String
    }

    /// What it says of being run with these values, or nil where the app wrote
    /// nothing of its own for them.
    struct Says: Sendable {
        typealias Line = nonisolated(nonsending) @Sendable ([String: AskActionValue]) async -> String?

        let summary: Line
        let button: Line
        let consequence: Line
    }

    /// Where a form starts: values for the rest of what the action needs, for
    /// those chosen.
    struct Start: Sendable {
        typealias Read = nonisolated(nonsending) @Sendable ([String: AskActionValue]) async -> [String: AskActionValue]?

        /// The names of the values it is read for, which the action is about
        /// and doesn't change.
        let after: Set<String>
        let read: Read

        init(after: Set<String> = [], _ read: @escaping Read) {
            self.after = after
            self.read = read
        }
    }

    private var words: Words
    let says: Says
    /// What an order for it about one of the app's things is called, by the
    /// thing's title, in each way the app wrote (`AskAction.titled(_:)`).
    package internal(set) var titled: [@Sendable (String) -> String] = []
    /// The same with a place for one value, by the thing's title, or nothing
    /// where it is about none, and the value's words.
    package internal(set) var titledValue: [@Sendable (_ thing: String, _ value: String) -> String] = []
    /// What an order to turn it on is called, and one to turn it off.
    package internal(set) var titledSwitch: [(on: String, off: String)] = []
    let fits: @Sendable ([String: AskActionValue]) -> Bool
    /// Why it can't be run with these values: all it needs, or, where the flag
    /// is false, those known so far.
    var refuse: nonisolated(nonsending) @Sendable ([String: AskActionValue], Bool) async -> AskActionFailure?
    let work: (nonisolated(nonsending) @Sendable ([String: AskActionValue]) async throws -> AskActionDone)?
    let takeBack: (nonisolated(nonsending) @Sendable (AskActionUndo) async throws -> AskUndoOutcome)?
    /// What the rest of its values are now, as far as those chosen say
    /// (`AskAction.startingFrom(_:)`).
    var now: Start?
    /// What the app suggests for them where nothing is there now
    /// (`AskAction.suggesting(_:)`).
    var suggestion: Start?
    /// What a text can be chosen from, by its need's name, as far as the values
    /// chosen say (`AskAction.offering(_:from:)`).
    var offers: [String: nonisolated(nonsending) @Sendable ([String: AskActionValue]) async -> [AskChoice]] = [:]

    init(
        words: Words, isConfirmedFirst: Bool, needs: [AskAnyNeed], opens: AskActionOpening?, says: Says,
        fits: @escaping @Sendable ([String: AskActionValue]) -> Bool,
        refuse: nonisolated(nonsending) @escaping @Sendable ([String: AskActionValue], Bool) async -> AskActionFailure?,
        work: (nonisolated(nonsending) @Sendable ([String: AskActionValue]) async throws -> AskActionDone)?,
        takeBack: (nonisolated(nonsending) @Sendable (AskActionUndo) async throws -> AskUndoOutcome)?
    ) {
        self.words = words
        name = words.id
        self.isConfirmedFirst = isConfirmedFirst
        self.needs = needs
        self.opens = opens
        self.says = says
        self.fits = fits
        self.refuse = refuse
        self.work = work
        self.takeBack = takeBack
    }

    /// The same, known by `name` to a model that chooses among actions, and by
    /// `guide` where it has one: for an action whose types are gone, such as one
    /// taken from a list to be named for a chat (`AskChatActions`).
    ///
    ///     AskChatActions(actions, inWords: AskActionList {
    ///         actions.actions.map { $0.id == "renameShelf" ? $0.known(as: "rename", guide: "rename a book or a shelf") : $0 }
    ///     })
    ///
    /// It is `AskAction.known(as:whenNothingIsNamed:)`, which says what a name is
    /// for and when several actions may share one. The `id`, the title and what
    /// it does stay as they are.
    ///
    /// - Parameters:
    ///   - guide: What it does, in a short English phrase, in place of its own.
    ///     Nil leaves that.
    ///   - whenNothingIsNamed: Whether it is the one meant where a request names
    ///     nothing the others of its name could be about.
    public func known(as name: String, guide: String? = nil, whenNothingIsNamed: Bool = false) -> AskAnyAction {
        var action = self
        action.name = name
        action.isForNothingNamed = whenNothingIsNamed
        if let guide { action.words.guide = guide }
        return action
    }

    /// The same, as an action that opens one item, and no kind or collection of
    /// them: `AskAction.openingOneItem()`, for an action taken from a list.
    public func openingOneItem() -> AskAnyAction {
        var action = self
        action.opensOneItem = true
        return action
    }
}

/// Lists actions of different types, with `if`, `for` and `AskActionSection`
/// among them.
@resultBuilder
nonisolated public enum AskActionListBuilder {
    public static func buildExpression<Input, Undo>(_ action: AskAction<Input, Undo>) -> [AskAnyAction] { [action.erased] }

    public static func buildExpression(_ actions: [AskAnyAction]) -> [AskAnyAction] { actions }

    public static func buildExpression(_ section: AskActionSection) -> [AskAnyAction] { section.actions }

    public static func buildBlock(_ actions: [AskAnyAction]...) -> [AskAnyAction] { actions.flatMap(\.self) }

    public static func buildArray(_ actions: [[AskAnyAction]]) -> [AskAnyAction] { actions.flatMap(\.self) }

    public static func buildOptional(_ actions: [AskAnyAction]?) -> [AskAnyAction] { actions ?? [] }

    public static func buildEither(first actions: [AskAnyAction]) -> [AskAnyAction] { actions }

    public static func buildEither(second actions: [AskAnyAction]) -> [AskAnyAction] { actions }
}
