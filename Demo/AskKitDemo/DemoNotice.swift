#if os(iOS)
import SwiftUI
import UIKit

/// A notice of the host's own that comes up under the reader's next touch
/// (`DemoLaunchArgument.notice`): a popover presented with UIKit, which SwiftUI
/// has no part in. It is on its way in as the finger lifts, so a list that touch
/// asks for finds it in the way.
struct DemoNotice: UIViewRepresentable {
    func makeUIView(context: Context) -> Presenter { Presenter() }
    func updateUIView(_ presenter: Presenter, context: Context) {}

    final class Presenter: UIView, UIPopoverPresentationControllerDelegate {
        private var touch: Touch?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard touch == nil, let window else { return }
            let touch = Touch { [weak self] in self?.present() }
            window.addGestureRecognizer(touch)
            self.touch = touch
        }

        private func present() {
            touch?.isEnabled = false
            guard let host = sequence(first: self as UIResponder, next: \.next).lazy.compactMap({ $0 as? UIViewController }).first else { return }
            let label = UILabel()
            label.text = "A notice of the app's"
            label.textAlignment = .center
            let notice = UIViewController()
            notice.view = label
            notice.preferredContentSize = CGSize(width: 220, height: 60)
            notice.modalPresentationStyle = .popover
            notice.popoverPresentationController?.delegate = self
            notice.popoverPresentationController?.sourceView = self
            host.present(notice, animated: true)
        }

        func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle {
            .none
        }
    }

    /// Hears a touch begin, and lets it go on to what it is on.
    final class Touch: UIGestureRecognizer {
        private let began: () -> Void

        init(began: @escaping () -> Void) {
            self.began = began
            super.init(target: nil, action: nil)
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            state = .failed
            began()
        }
    }
}
#endif
