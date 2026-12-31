#if os(iOS) || os(macOS) || os(visionOS)

import Foundation
import Observation

/// The changes this chat made that the system's Undo and Redo reach: Command-Z,
/// Edit > Undo, the three-finger gestures and an iPhone's shake
/// (`AskShakeToUndo`), through the window's own `UndoManager`.
///
/// **One entry a turn, whichever way it is undone.** The card's Undo goes
/// through the window's stack too (`undo(_:named:on:)`), so the entry it
/// leaves is a Redo, as Command-Z's is. The store hears of either in
/// `carryOut`, does the work, and says how it ended (`settled(_:on:)`): an
/// entry on the wrong side of what the card says is taken out, so the next
/// Command-Z is for something that can be undone.
///
/// **Nothing of a chat outlives it here.** `removeAll()` takes every entry out
/// as the chat leaves the screen, so none acts on a turn that isn't there.
///
/// `UndoManager` keeps an unowned reference to a target ("registerUndo
/// (withTarget:handler:)", Apple), so each action holds its entry itself.
@Observable
final class AskUndoStack {
    /// What choosing the entry does next, which is the stack it is on.
    enum Side {
        case undo
        case redo
    }

    /// An undo or a redo the reader chose.
    struct Choice {
        let turn: UUID
        let side: Side
        /// The window's undo manager, where the system's own Undo or Redo
        /// chose it, and nil where `undo(_:named:on:)` did.
        let system: UndoManager?
    }

    private final class Entry {
        let turn: UUID
        /// What the menu says after Undo and Redo: the card's button, "Mark as
        /// lent".
        let name: String
        private(set) weak var manager: UndoManager?
        private(set) var side = Side.undo

        init(turn: UUID, name: String, manager: UndoManager) {
            self.turn = turn
            self.name = name
            self.manager = manager
        }

        /// Whether the entry is what the manager's next undo would be.
        var isNext: Bool {
            guard side == .undo, let manager, manager.canUndo else { return false }
            return manager.undoActionUserInfoValue(forKey: Self.turnKey) as? UUID == turn
        }

        private static let turnKey = UndoManager.UserInfoKey(rawValue: "AskKit.turn")

        /// Put the entry on its stack: the undo stack, or, from inside an undo
        /// or a redo, the opposite one.
        ///
        /// In a group of its own. An undo manager that groups by event would
        /// put it in the event's, with whatever else is registered before the
        /// run loop comes round: two changes that land together would then be
        /// one undo.
        func register(choosing: @escaping (Entry, UndoManager) -> Void) {
            guard let manager else { return }
            let groupsByEvent = manager.groupsByEvent
            manager.groupsByEvent = false
            defer { manager.groupsByEvent = groupsByEvent }
            manager.beginUndoGrouping()
            manager.registerUndo(withTarget: self) { [self] _ in
                guard let manager = self.manager else { return }
                side = manager.isUndoing ? .redo : .undo
                register(choosing: choosing)
                choosing(self, manager)
            }
            manager.setActionName(name)
            manager.setActionUserInfoValue(turn, forKey: Self.turnKey)
            manager.endUndoGrouping()
        }

        func remove() {
            manager?.removeAllActions(withTarget: self)
        }
    }

    private var entries: [UUID: Entry] = [:]
    /// Whether nothing of the chat's is there for the system to undo or redo.
    var isEmpty: Bool { entries.isEmpty }
    @ObservationIgnored private let carryOut: (Choice) -> Void
    /// The turn whose undo is being chosen from here, not by the system.
    @ObservationIgnored private var choosing: UUID?

    init(carryOut: @escaping (Choice) -> Void) {
        self.carryOut = carryOut
    }

    isolated deinit {
        for entry in entries.values { entry.remove() }
    }

    /// Put the change `turn` made on `manager`'s undo stack, in place of any
    /// entry it has.
    func add(_ turn: UUID, named name: String, on manager: UndoManager) {
        remove(turn)
        let entry = Entry(turn: turn, name: name, manager: manager)
        entries[turn] = entry
        entry.register { [weak self] entry, manager in
            // The side it was on: it is on the other by now.
            let side: Side = entry.side == .redo ? .undo : .redo
            self?.carryOut(Choice(turn: entry.turn, side: side, system: self?.choosing == entry.turn ? nil : manager))
        }
    }

    /// Undo the change `turn` made through `manager`'s stack, or through the
    /// one its entry is on, so Redo can do it again, and say whether that
    /// could be done. Where it couldn't, the caller undoes it without a stack.
    ///
    /// The entry goes to the top first, from under whatever was done since and
    /// from another window's stack: an undo manager undoes its newest alone.
    func undo(_ turn: UUID, named name: String, on manager: UndoManager?) -> Bool {
        guard let manager = manager ?? entries[turn]?.manager,
              manager.groupingLevel <= 1, !manager.isUndoing, !manager.isRedoing else {
            remove(turn)
            return false
        }
        if entries[turn]?.manager !== manager || entries[turn]?.isNext != true { add(turn, named: name, on: manager) }
        // Not there where the host has switched registration off, and the undo
        // would be of something else.
        guard entries[turn]?.isNext == true else {
            remove(turn)
            return false
        }
        choosing = turn
        defer { choosing = nil }
        manager.undo()
        return true
    }

    /// What was asked of `turn` has ended, and `side` is what its change can
    /// have next, or nil for neither. An entry on the other side goes: an undo
    /// the app refused is no Redo.
    func settled(_ turn: UUID, on side: Side?) {
        if entries[turn]?.side != side { remove(turn) }
    }

    func remove(_ turn: UUID) {
        entries.removeValue(forKey: turn)?.remove()
    }

    func removeAll() {
        for turn in entries.keys { remove(turn) }
    }
}

#endif
