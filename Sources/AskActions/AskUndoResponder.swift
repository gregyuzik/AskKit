#if os(iOS)
package import UIKit

/// The first responder of a window that has something to undo, while nobody
/// else is, so that a shake and the first three-finger swipe find an Undo.
///
/// **A shake goes to the first responder** and on up the chain from it
/// (`UIResponder.motionBegan(_:with:)`, Apple), and UIKit asks about the undo
/// manager it finds there. With no first responder, which is how a button
/// leaves a screen, a shake does nothing.
///
/// **UIKit's undo swipe is in a window of its own**, which it makes with a
/// scene's first first responder, or else at the first three-finger touch: too
/// late for that touch, so the first swipe did nothing and the next one undid.
/// Seen in iOS 27.3's simulator, where nothing but a first responder of the
/// app's made it sooner (docs/ARCHITECTURE.md, Actions).
///
/// This view has nothing to see, touch or hear, and takes no text, so it
/// brings up no keyboard. It never takes over from a responder, and any that
/// wants its place gets it: in a text field a shake is about what was typed
/// there, as in any app. A host's own responders above this view hear the
/// shake on its way up. The question, Settings' Shake to Undo switch and
/// `applicationSupportsShakeToEdit` stay UIKit's, which asks nothing once the
/// undo manager has nothing left.
package final class AskUndoResponder: UIView {
    /// Posted as one of these goes: another in the window can take its place.
    private static let didLeave = Notification.Name("AskUndoResponder.didLeave")

    package init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        for name in [
            // There may be something to undo now, or to redo.
            .NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange,
            // Whoever was the first responder may have left nobody in its place.
            UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification,
            UIWindow.didBecomeKeyNotification, Self.didLeave
        ] {
            NotificationCenter.default.addObserver(self, selector: #selector(offer), name: name, object: nil)
        }
    }

    @available(*, unavailable)
    package required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override package var canBecomeFirstResponder: Bool {
        undoManager.map { $0.canUndo || $0.canRedo } ?? false
    }

    override package func didMoveToWindow() {
        super.didMoveToWindow()
        offer()
    }

    override package func resignFirstResponder() -> Bool {
        defer { NotificationCenter.default.post(name: Self.didLeave, object: nil) }
        return super.resignFirstResponder()
    }

    /// Be the first responder if nobody is, on the main queue's next turn:
    /// a field that ends its editing is still handing over.
    ///
    /// On an iPad for a moment only, which is all the swipe takes. Kept there,
    /// a hardware keyboard's arrows no longer scrolled a list, which on an
    /// iPhone they don't do anyway.
    ///
    /// `nonisolated`, since an undo manager posts where it is used: an app's
    /// own on another queue, such as a Core Data context's, is heard here too.
    @objc nonisolated private func offer() {
        Task { @MainActor [weak self] in
            guard let self, let window, window.isKeyWindow, canBecomeFirstResponder,
                  window.askFirstResponder == nil else { return }
            _ = becomeFirstResponder()
            if traitCollection.userInterfaceIdiom != .phone { giveBack() }
        }
    }

    /// With no `didLeave`: two of these would hand it to and fro.
    private func giveBack() { _ = super.resignFirstResponder() }
}
#endif

#if os(iOS) || os(visionOS)
package import UIKit

extension UIView {
    /// The first responder in this view's tree, a view controller of one of
    /// its views included, depth first: a window has one at most.
    package var askFirstResponder: UIResponder? {
        if isFirstResponder { return self }
        if let controller = next as? UIViewController, controller.isFirstResponder { return controller }
        for subview in subviews {
            if let found = subview.askFirstResponder { return found }
        }
        return nil
    }
}
#endif
