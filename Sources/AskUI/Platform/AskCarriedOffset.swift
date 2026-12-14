#if os(iOS)

import SwiftUI
import UIKit

/// Draws its content down from its place by as much of `offset` as `progress`
/// says, and lets UIKit move it there with the keyboard.
///
/// **Because UIKit moves what it goes with.** The keyboard's animation carries
/// the first screen's scroll view (`AskKeyboardReader`), and a SwiftUI offset
/// inside that, on the same spring, started two to three frames late: SwiftUI's
/// animations "don't have a backing `CAAnimation`" (Apple, "Unifying your app's
/// animations"). A UIKit view moved in the same layout pass is on the keyboard's
/// own animation, with its first frame, its last and its turning back.
///
/// So in a pass that UIKit animates (`UIView.inheritedAnimationDuration`), the
/// progress goes to its end at once and UIKit draws the way there. In any other,
/// SwiftUI animates it, as it animates what moves the column then.
///
/// **The progress is animated and the offset never is.** The offset follows the
/// room over the starters, which changes frame by frame as a photo comes or
/// goes: a second animation on it would fall behind the room and end in a jump.
struct AskCarriedOffset<Content: View>: View {
    /// How much of `offset` is taken: zero at rest, one with the keyboard up.
    let progress: CGFloat
    /// How far down from its place the content goes.
    let offset: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        Placed(progress: progress, offset: offset, content: content)
            .transaction { if UIView.inheritedAnimationDuration > 0 { $0.animation = nil } }
    }

    private struct Placed: View, Animatable {
        var progress: CGFloat
        let offset: CGFloat
        let content: Content

        nonisolated var animatableData: CGFloat {
            get { progress }
            set { progress = newValue }
        }

        var body: some View {
            Carried(offset: progress * offset, content: content)
        }
    }

    /// The content in a hosting controller, whose view is what UIKit moves. It
    /// keeps its environment, whole: it is a host's own view.
    private struct Carried: UIViewControllerRepresentable {
        let offset: CGFloat
        let content: Content

        func makeUIViewController(context: Context) -> Carrier {
            Carrier(rootView: Hosted(content: content, environment: context.environment))
        }

        func updateUIViewController(_ carrier: Carrier, context: Context) {
            carrier.host.rootView = Hosted(content: content, environment: context.environment)
            carrier.offset = offset
        }
    }

    private struct Hosted: View {
        let content: Content
        let environment: EnvironmentValues

        var body: some View {
            content.environment(\.self, environment)
        }
    }

    /// Keeps the content's view its own size and `offset` under its middle.
    ///
    /// **A view inside the one SwiftUI places**, whose frame and transform are
    /// SwiftUI's alone to set (`UIViewControllerRepresentable`).
    private final class Carrier: UIViewController {
        let host: UIHostingController<Hosted>
        var offset: CGFloat = 0 {
            didSet { if offset != oldValue { place() } }
        }

        init(rootView: Hosted) {
            host = UIHostingController(rootView: rootView)
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        override func viewDidLoad() {
            super.viewDidLoad()
            // The bar and the keyboard are the screen's to keep clear of.
            host.safeAreaRegions = []
            host.view.backgroundColor = .clear
            addChild(host)
            view.addSubview(host.view)
            host.didMove(toParent: self)
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            place()
        }

        private func place() {
            guard isViewLoaded else { return }
            // To the pixel, so what is drawn sharp at its place is as sharp here.
            let scale = max(1, traitCollection.displayScale)
            host.view.bounds.size = view.bounds.size
            host.view.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY + (offset * scale).rounded() / scale)
        }
    }
}

#endif
