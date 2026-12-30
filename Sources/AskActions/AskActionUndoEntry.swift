import Foundation

/// One change on an undo manager's stacks: Undo takes it back, Redo makes it
/// again.
///
/// An undo manager doesn't wait for what it sets going, so each undo or redo
/// waits here for the one before it. One that came to nothing takes its entry
/// off, since the other stack would offer to reverse what didn't happen.
@MainActor
final class AskActionUndoEntry {
    private let request: AskActionRequest
    private let actions: AskActionList
    private weak var manager: UndoManager?
    private let onUndo: (@MainActor (AskUndoOutcome) -> Void)?
    private var undo: AskActionUndo?
    private var latest: Task<Void, Never>?

    init(
        of request: AskActionRequest, in actions: AskActionList, undo: AskActionUndo, on manager: UndoManager,
        onUndo: (@MainActor (AskUndoOutcome) -> Void)?
    ) {
        self.request = request
        self.actions = actions
        self.undo = undo
        self.manager = manager
        self.onUndo = onUndo
    }

    /// Puts the entry on its stack: Undo's, or from inside an undo, Redo's.
    ///
    /// In a group of its own: a manager that groups by event would make one
    /// undo of two changes that land in the same turn of the run loop. The
    /// action holds the entry, since a manager doesn't retain its target
    /// ("registerUndo(withTarget:handler:)", Apple).
    func register() {
        guard let manager else { return }
        let groupsByEvent = manager.groupsByEvent
        manager.groupsByEvent = false
        defer { manager.groupsByEvent = groupsByEvent }
        manager.beginUndoGrouping()
        manager.registerUndo(withTarget: self) { [self] _ in
            guard let manager = self.manager else { return }
            let isUndoing = manager.isUndoing
            register()
            choose(undoing: isUndoing)
        }
        if let title = actions[request.action]?.title { manager.setActionName(title) }
        manager.endUndoGrouping()
    }

    private func choose(undoing: Bool) {
        latest = Task { [before = latest] in
            await before?.value
            let isDone = undoing ? await takeBack() : await runAgain()
            if !isDone { manager?.removeAllActions(withTarget: self) }
        }
    }

    private func takeBack() async -> Bool {
        guard let undo else { return false }
        let outcome = await actions.undo(undo)
        if outcome == .undone { self.undo = nil }
        onUndo?(outcome)
        return outcome == .undone
    }

    /// Only once the change has been taken back: a Redo can be asked for while
    /// its Undo is still out, and that Undo can be refused.
    private func runAgain() async -> Bool {
        guard undo == nil else { return false }
        undo = try? await actions.run(request).undo
        return undo != nil
    }
}
