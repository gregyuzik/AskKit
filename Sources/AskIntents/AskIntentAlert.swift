import AskActions
import SwiftUI

/// Says why an undo put nothing back, over whatever is in front in a window.
///
/// The system's own alert, and not SwiftUI's: one of those comes up from the
/// view that has it, and from the window's root it takes down the sheet that
/// is over it.
@MainActor
final class AskIntentAlert {
    /// The app's own way to say it, or nil for the alert.
    var instead: (@MainActor (AskUndoOutcome) -> Void)?

    func say(_ outcome: AskUndoOutcome) {
        if let instead { return instead(outcome) }
        if let line = outcome.line { present(line) }
    }

    #if os(iOS) || os(visionOS) || os(tvOS)
    typealias Anchor = UIView
    weak var view: UIView?

    private func present(_ line: String) {
        let alert = UIAlertController(title: line, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: AskActionWords.ok, style: .cancel))
        Task(name: "ask.undo.refused") { [weak self] in
            // The system's own question, which the undo was chosen in, can still
            // be on its way out, and UIKit refuses a second presentation then.
            for _ in 0..<100 {
                guard var front = self?.view?.window?.rootViewController else { return }
                while let next = front.presentedViewController { front = next }
                if front.transitionCoordinator == nil { front.present(alert, animated: true) }
                guard alert.presentingViewController == nil else { return }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
    #elseif os(macOS)
    typealias Anchor = NSView
    weak var view: NSView?

    private func present(_ line: String) {
        // Sound: a view that is in a window is held by it, and one that has left
        // it reads nil.
        guard var window = unsafe view?.window else { return }
        while let sheet = window.attachedSheet { window = sheet }
        let alert = NSAlert()
        alert.messageText = line
        alert.beginSheetModal(for: window)
    }
    #else
    /// The watch has no gesture for Undo.
    private func present(_ line: String) {}
    #endif
}

/// Where the window is: a view of its own behind the window's root, with
/// nothing to see or touch. On iPhone and iPad it is what a shake and the first
/// three-finger swipe need (`AskUndoResponder`).
struct AskIntentAlertAnchor {
    let alert: AskIntentAlert
    let instead: (@MainActor (AskUndoOutcome) -> Void)?

    #if !os(watchOS)
    private func keep(_ view: AskIntentAlert.Anchor) {
        alert.view = view
        alert.instead = instead
    }
    #endif
}

#if os(iOS) || os(visionOS) || os(tvOS)
extension AskIntentAlertAnchor: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        #if os(iOS)
        let view = AskUndoResponder()
        #else
        let view = UIView()
        view.isUserInteractionEnabled = false
        #endif
        keep(view)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { keep(view) }
}
#elseif os(macOS)
extension AskIntentAlertAnchor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        keep(view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { keep(view) }
}
#else
extension AskIntentAlertAnchor: View {
    var body: some View { EmptyView() }
}
#endif
