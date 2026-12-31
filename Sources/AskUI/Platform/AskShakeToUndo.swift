#if os(iOS)

import SwiftUI
import UIKit

/// Has a shake of an iPhone ask whether to undo the change a card made, as it
/// does while the reader is in a text field.
///
/// **A shake goes to the first responder** and on up the chain from it
/// (`UIResponder.motionBegan(_:with:)`, Apple), and UIKit asks about the undo
/// manager it finds there. With no first responder, which is how a card's Yes
/// leaves the screen, a shake did nothing (iOS 27.3 simulator), though the
/// three-finger swipe undid the change.
///
/// So this view, behind the screen and nothing to see, touch or hear, is the
/// first responder while the chat has a change to undo or redo and nobody else
/// is. It takes no text, so it brings up no keyboard. It never takes over from
/// a responder, and any that wants its place gets it. A host's own responders
/// above it hear the shake first, as they would from a field. The question,
/// Settings' Shake to Undo switch and `applicationSupportsShakeToEdit` stay
/// UIKit's.
struct AskShakeToUndo: UIViewRepresentable {
    /// Whether the chat has a change on the window's undo stack.
    let hasChange: Bool

    func makeUIView(context: Context) -> Responder { Responder() }

    func updateUIView(_ responder: Responder, context: Context) {
        responder.hasChange = hasChange
    }

    final class Responder: UIView {
        var hasChange = false {
            didSet {
                if hasChange { offer() } else if isFirstResponder { _ = resignFirstResponder() }
            }
        }

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            // Whoever was the first responder may have left nobody in its place.
            for name in [
                UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification,
                UIWindow.didBecomeKeyNotification
            ] {
                NotificationCenter.default.addObserver(self, selector: #selector(offer), name: name, object: nil)
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override var canBecomeFirstResponder: Bool {
            hasChange && traitCollection.userInterfaceIdiom == .phone
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            offer()
        }

        /// Be the first responder if nobody is, on the main queue's next turn:
        /// a field that ends its editing is still handing over.
        @objc private func offer() {
            Task { [weak self] in
                guard let self, canBecomeFirstResponder, let window, window.isKeyWindow,
                      AskMarkedText.firstResponder(in: window) == nil else { return }
                _ = becomeFirstResponder()
            }
        }
    }
}

#endif
