#if os(iOS) || os(macOS) || os(visionOS)

import Foundation
import Testing

@testable import AskUI

/// The chat's changes on a window's own undo stack, over real undo managers.
@MainActor @Suite(.hangBackstop) struct AskUndoStackTests {
    /// What the stack said was chosen, in order.
    private final class Chosen {
        struct Choice: Equatable {
            let turn: UUID
            let side: AskUndoStack.Side
            let bySystem: Bool
        }

        var choices: [Choice] = []
        lazy var stack = AskUndoStack { [unowned self] in
            choices.append(Choice(turn: $0.turn, side: $0.side, bySystem: $0.system != nil))
        }

        func take() -> [Choice] {
            defer { choices = [] }
            return choices
        }
    }

    private let chosen = Chosen()
    private var stack: AskUndoStack { chosen.stack }
    private let first = UUID()
    private let second = UUID()

    /// A window's undo manager, with a word the reader typed on it. A window's
    /// groups by event, and a host's own may not.
    private func window(groupsByEvent: Bool = true) -> (manager: UndoManager, typed: Typed) {
        let manager = UndoManager()
        manager.groupsByEvent = groupsByEvent
        let typed = Typed()
        typed.type("a", on: manager)
        return (manager, typed)
    }

    /// A text field's undo, which AskKit's entries sit among. Its actions
    /// hold it, as an undo manager doesn't.
    private final class Typed {
        private(set) var undone: [String] = []
        func type(_ word: String, on manager: UndoManager) {
            // An event of its own, which has ended: the test's event hasn't.
            let groupsByEvent = manager.groupsByEvent
            manager.groupsByEvent = false
            defer { manager.groupsByEvent = groupsByEvent }
            manager.beginUndoGrouping()
            manager.registerUndo(withTarget: self) { [self] _ in undone.append(word) }
            manager.setActionName("Typing")
            manager.endUndoGrouping()
        }
    }

    private func choice(_ turn: UUID, _ side: AskUndoStack.Side, bySystem: Bool = true) -> Chosen.Choice {
        Chosen.Choice(turn: turn, side: side, bySystem: bySystem)
    }

    @Test(arguments: [true, false]) func theSystemsUndoAndRedoGoBackAndForth(groupsByEvent: Bool) {
        let (manager, typed) = window(groupsByEvent: groupsByEvent)
        stack.add(first, named: "Mark as lent", on: manager)
        #expect(manager.undoActionName == "Mark as lent")
        manager.undo()
        #expect(chosen.take() == [choice(first, .undo)])
        #expect(manager.canRedo && manager.redoActionName == "Mark as lent" && manager.undoActionName == "Typing")
        manager.redo()
        #expect(chosen.take() == [choice(first, .redo)])
        manager.undo()
        #expect(chosen.take() == [choice(first, .undo)])
        manager.undo()
        #expect(typed.undone == ["a"] && chosen.take().isEmpty, "the reader's own typing is next, untouched")
    }

    /// Two changes, undone newest first and done again oldest first.
    @Test func severalChangesUnwindInOrder() {
        let (manager, _) = window()
        stack.add(first, named: "Mark as lent", on: manager)
        stack.add(second, named: "Remind me", on: manager)
        manager.undo()
        manager.undo()
        manager.redo()
        manager.redo()
        #expect(chosen.take() == [choice(second, .undo), choice(first, .undo), choice(first, .redo), choice(second, .redo)])
    }

    /// The card's Undo is on whichever turn the reader chose, under whatever
    /// was done since, and leaves a Redo as the system's does.
    @Test(arguments: [true, false]) func theCardsUndoReachesUnderWhatCameSince(groupsByEvent: Bool) {
        let (manager, typed) = window(groupsByEvent: groupsByEvent)
        stack.add(first, named: "Mark as lent", on: manager)
        stack.add(second, named: "Remind me", on: manager)
        typed.type("b", on: manager)
        #expect(stack.undo(first, named: "Mark as lent", on: manager))
        #expect(chosen.take() == [choice(first, .undo, bySystem: false)])
        #expect(typed.undone.isEmpty && manager.redoActionName == "Mark as lent")
        manager.redo()
        #expect(chosen.take() == [choice(first, .redo)])
        // Redone, it is the newest, and the rest are under it as they were.
        #expect(manager.undoActionName == "Mark as lent")
        manager.undo()
        manager.undo()
        #expect(typed.undone == ["b"])
        manager.undo()
        #expect(chosen.take() == [choice(first, .undo), choice(second, .undo)])
    }

    /// A change read back from disk is on no stack until its card undoes it.
    @Test func aChangeWithNoEntryIsUndoneAndCanBeRedone() {
        let (manager, _) = window()
        #expect(stack.undo(first, named: "Mark as lent", on: manager))
        #expect(chosen.take() == [choice(first, .undo, bySystem: false)])
        manager.redo()
        #expect(chosen.take() == [choice(first, .redo)])
    }

    /// Undone from another window's card, the change leaves the first
    /// window's stack, and its Redo is where it was undone.
    @Test func theOtherWindowsStackLosesTheEntry() {
        let (one, _) = window()
        let (other, _) = window()
        stack.add(first, named: "Mark as lent", on: one)
        #expect(stack.undo(first, named: "Mark as lent", on: other))
        #expect(one.undoActionName == "Typing" && !one.canRedo)
        #expect(other.canRedo)
        // And with no window named, in the one its entry is on.
        stack.add(second, named: "Remind me", on: one)
        #expect(stack.undo(second, named: "Remind me", on: nil))
        #expect(one.canRedo)
    }

    /// Where it can't go through a stack, the caller undoes it without one,
    /// and nothing else on the stack is undone in its place.
    @Test func anUndoWithNoStackToGoThroughSaysSo() {
        #expect(!stack.undo(first, named: "Mark as lent", on: nil))
        let (manager, typed) = window()
        manager.disableUndoRegistration()
        #expect(!stack.undo(first, named: "Mark as lent", on: manager))
        manager.enableUndoRegistration()
        manager.beginUndoGrouping()
        manager.beginUndoGrouping()
        #expect(!stack.undo(first, named: "Mark as lent", on: manager), "inside a group the host has open")
        manager.endUndoGrouping()
        manager.endUndoGrouping()
        #expect(typed.undone.isEmpty && chosen.take().isEmpty)
    }

    /// An entry whose undo or redo came to nothing goes, so the next Undo is
    /// for the change under it.
    @Test func anEntryOnTheWrongSideOfTheCardGoes() {
        let (manager, _) = window()
        stack.add(first, named: "Mark as lent", on: manager)
        stack.add(second, named: "Remind me", on: manager)
        manager.undo()
        stack.settled(second, on: .undo)
        #expect(!manager.canRedo && manager.undoActionName == "Mark as lent")
        manager.undo()
        stack.settled(first, on: .redo)
        #expect(manager.canRedo, "undone, so it can be done again")
        stack.settled(first, on: nil)
        #expect(!manager.canRedo)
    }

    /// Refused from inside the undo itself, as one of a turn that has gone is.
    @Test func anEntryCanGoFromInsideItsOwnUndo() {
        let (manager, typed) = window()
        var stack: AskUndoStack?
        stack = AskUndoStack { stack?.settled($0.turn, on: nil) }
        stack?.add(first, named: "Mark as lent", on: manager)
        manager.undo()
        #expect(!manager.canRedo && manager.undoActionName == "Typing")
        manager.undo()
        #expect(typed.undone == ["a"])
    }

    @Test func aChatThatGoesTakesItsEntriesAndNothingElse() {
        let (manager, _) = window()
        stack.add(first, named: "Mark as lent", on: manager)
        stack.add(second, named: "Remind me", on: manager)
        manager.undo()
        stack.removeAll()
        #expect(manager.undoActionName == "Typing" && !manager.canRedo)

        // And so does a store let go with its chat.
        var letGo: AskUndoStack? = AskUndoStack { _ in }
        letGo?.add(first, named: "Mark as lent", on: manager)
        #expect(manager.undoActionName == "Mark as lent")
        letGo = nil
        #expect(manager.undoActionName == "Typing")
    }
}

#endif
