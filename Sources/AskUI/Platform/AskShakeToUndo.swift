#if os(iOS)

import AskActions
import SwiftUI
import UIKit

/// Has a shake and the first three-finger swipe undo the change a card made:
/// AskKit's hidden first responder, behind the screen (`AskUndoResponder`).
struct AskShakeToUndo: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { AskUndoResponder() }
    func updateUIView(_ view: UIView, context: Context) {}
}

#endif
