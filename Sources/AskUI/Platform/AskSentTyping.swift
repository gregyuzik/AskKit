#if os(macOS)

import AppKit

/// The Mac composer's own undo stack, emptied once its words are sent.
///
/// The field keeps the focus between questions, and AppKit gives it an undo
/// manager of its own for what is typed in it, in front of the window's. Sent
/// words stayed on it: after a card's yes Edit > Undo said "Undo Typing", for
/// words the field no longer held, and the first Command-Z did nothing anyone
/// could see. Emptied, it passes on to the window's, where the card's change is
/// (`AskUndoStack`).
///
/// Checked by hand in a Mac app, and by no test: an `NSApplication` in the test
/// process changes what the drawing tests draw, and they fail.
enum AskSentTyping {
    /// Forget what was typed in the focused field of `manager`'s window, whose
    /// own stack keeps what it holds.
    static func forget(in manager: UndoManager?) {
        guard let manager,
              let window = NSApplication.shared.windows.first(where: { $0.undoManager === manager }),
              let typing = window.firstResponder?.undoManager, typing !== manager else { return }
        typing.removeAllActions()
    }
}

#endif
