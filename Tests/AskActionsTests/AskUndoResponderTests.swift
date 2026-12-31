#if os(iOS)
@testable import AskActions
import Foundation
import Testing
import UIKit

/// The hidden first responder, short of a window to be it in: the demo's UI
/// tests shake one that is (`testAWindowUndoesWhatAShortcutDidWithoutOne`).
@MainActor
struct AskUndoResponderTests {
    /// Core Data undoes on its context's own queue, and the undo manager posts
    /// there.
    @Test func whatAnUndoManagerPostsOffTheMainThreadIsHeard() async {
        let responder = AskUndoResponder()
        await Task.detached {
            NotificationCenter.default.post(name: .NSUndoManagerDidCloseUndoGroup, object: nil)
        }.value
        #expect(!responder.isFirstResponder)
    }

    @Test func withNothingToUndoItIsNobodysFirstResponder() {
        #expect(!AskUndoResponder().canBecomeFirstResponder)
    }
}
#endif
