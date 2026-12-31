public import AskActions
public import SwiftUI

extension View {
    /// Has the window this view is in undo what Siri or a shortcut did, with
    /// Command-Z, a shake and the three-finger swipe, as if it had been done
    /// there. For the root of each of the app's windows:
    ///
    ///     WindowGroup {
    ///         ContentView().askUndoesIntents()
    ///     }
    ///
    /// What was done while the app had no window goes on the first that comes
    /// in front (`AskIntentUndo`).
    ///
    /// An undo that puts nothing back says why in an alert, over a sheet too:
    /// it was changed since, or it is gone (`AskUndoOutcome.line`).
    ///
    /// - Parameter onRefusal: Says it the app's own way, in place of the alert.
    public func askUndoesIntents(_ onRefusal: (@MainActor (AskUndoOutcome) -> Void)? = nil) -> some View {
        modifier(AskUndoesIntents(onRefusal: onRefusal))
    }
}

private struct AskUndoesIntents: ViewModifier {
    let onRefusal: (@MainActor (AskUndoOutcome) -> Void)?

    @State private var alert = AskIntentAlert()
    @Environment(\.undoManager) private var undoManager
    @Environment(\.scenePhase) private var scenePhase

    /// When the window may have something to take: each time an undo comes to
    /// wait, and each time the window comes in front.
    private struct Due: Equatable {
        let arrivals: Int
        let isInFront: Bool
        let manager: ObjectIdentifier?
    }

    private var undo: AskIntentUndo { .shared }

    func body(content: Content) -> some View {
        content
            .background { AskIntentAlertAnchor(alert: alert) }
            .onChange(of: undoManager.map { ObjectIdentifier($0) }, initial: true) {
                guard let undoManager else { return }
                undo.add(undoManager, onRefusal: onRefusal ?? { [alert] in alert.say($0) })
            }
            .onChange(
                of: Due(arrivals: undo.arrivals, isInFront: scenePhase == .active, manager: undoManager.map { ObjectIdentifier($0) }),
                initial: true
            ) { _, due in
                if due.isInFront, let undoManager { undo.handOver(to: undoManager) }
            }
    }
}
