package import Foundation

/// One change on the undo stacks it was put on: Undo takes it back, Redo makes
/// it again. What several requests did in one go is one change.
///
/// **It can be on several stacks**, an App Intent's and then a window's. Undone
/// from one it leaves the others, where it isn't on top either.
///
/// An undo manager doesn't wait for what it sets going, so each undo or redo
/// waits here for the one before it. What came to nothing is taken off, since
/// the other stack would offer to reverse what didn't happen.
@MainActor
package final class AskActionUndoEntry {
    /// What one request did. `undo` is nil while it is taken back.
    private struct Step {
        let request: AskActionRequest
        var undo: AskActionUndo?
    }

    private let actions: AskActionList
    /// Told what came of each undo of the whole, and which stack it was asked of.
    private let onUndo: @MainActor (AskUndoOutcome, UndoManager?) -> Void
    private var steps: [Step] = []
    private let managers = NSHashTable<UndoManager>.weakObjects()
    /// Whether the stacks have it to undo, rather than to redo: turned as either
    /// is chosen, before it is carried out.
    private var isDone = true
    private var latest: Task<Void, Never>?

    init(in actions: AskActionList, onUndo: @escaping @MainActor (AskUndoOutcome, UndoManager?) -> Void) {
        self.actions = actions
        self.onUndo = onUndo
    }

    /// Whether it is there to be undone.
    package var canUndo: Bool { isDone && !steps.isEmpty }

    /// Adds what `request` did, where that changed something.
    func add(_ request: AskActionRequest, _ undo: AskActionUndo?) {
        if let undo { steps.append(Step(request: request, undo: undo)) }
    }

    /// Puts the entry on `manager`'s stack: Undo's, or from inside an undo,
    /// Redo's. One that is on it already stays where it is.
    ///
    /// In a group of its own: a manager that groups by event would make one
    /// undo of two changes that land in the same turn of the run loop. The
    /// action holds the entry, since a manager doesn't retain its target
    /// ("registerUndo(withTarget:handler:)", Apple).
    package func register(on manager: UndoManager) {
        guard !managers.contains(manager) else { return }
        managers.add(manager)
        let groupsByEvent = manager.groupsByEvent
        manager.groupsByEvent = false
        defer { manager.groupsByEvent = groupsByEvent }
        manager.beginUndoGrouping()
        manager.registerUndo(withTarget: self) { [self, weak manager] _ in
            guard let manager else { return }
            let isUndoing = manager.isUndoing
            leave(but: manager)
            managers.remove(manager)
            register(on: manager)
            isDone = !isUndoing
            choose(undoing: isUndoing, on: manager)
        }
        if let title { manager.setActionName(title) }
        manager.endUndoGrouping()
    }

    /// The action's, or none where the change was made by different ones.
    private var title: String? {
        let ids = Set(steps.map(\.request.action))
        return ids.count == 1 ? ids.first.flatMap { actions[$0]?.title } : nil
    }

    private func leave(but kept: UndoManager? = nil) {
        for manager in managers.allObjects where manager !== kept {
            manager.removeAllActions(withTarget: self)
            managers.remove(manager)
        }
    }

    private func choose(undoing: Bool, on manager: UndoManager) {
        latest = Task { [before = latest, weak manager] in
            await before?.value
            let stands = undoing ? await takeBack(on: manager) : await runAgain()
            if !stands { leave() }
        }
    }

    /// Takes back the last step first. One that can't be stays as it is and
    /// leaves the entry, and the rest go back all the same.
    private func takeBack(on manager: UndoManager?) async -> Bool {
        guard steps.contains(where: { $0.undo != nil }) else { return false }
        var outcome = AskUndoOutcome.undone
        for index in steps.indices.reversed() {
            guard let undo = steps[index].undo else { continue }
            let came = await actions.undo(undo)
            if came == .undone { steps[index].undo = nil } else if outcome == .undone { outcome = came }
        }
        steps.removeAll { $0.undo != nil }
        onUndo(outcome, manager)
        return !steps.isEmpty
    }

    /// Only once the change has been taken back: a Redo can be asked for while
    /// its Undo is still out, and that Undo can be refused.
    private func runAgain() async -> Bool {
        guard steps.allSatisfy({ $0.undo == nil }) else { return false }
        for index in steps.indices { steps[index].undo = try? await actions.run(steps[index].request).undo }
        steps.removeAll { $0.undo == nil }
        return !steps.isEmpty
    }
}
