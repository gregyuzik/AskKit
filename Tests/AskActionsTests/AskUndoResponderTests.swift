#if os(iOS)
@testable import AskActions
import Foundation
import Testing
import UIKit

/// The hidden first responder, short of a window to be it in: the demo's UI
/// tests shake one that is (`testAWindowUndoesWhatAShortcutDidWithoutOne`).
@MainActor
struct AskUndoResponderTests {
    /// An app's own undo manager can be a Core Data context's, on a queue of
    /// its own, and posts there.
    @Test func anUndoManagerOnAnotherThreadIsHeard() async {
        let responder = AskUndoResponder()
        await Task.detached {
            let manager = UndoManager()
            manager.groupsByEvent = false
            manager.beginUndoGrouping()
            manager.endUndoGrouping()
        }.value
        #expect(!responder.isFirstResponder)
    }

    @Test func withNothingToUndoItIsNobodysFirstResponder() {
        #expect(!AskUndoResponder().canBecomeFirstResponder)
    }
}
#endif
