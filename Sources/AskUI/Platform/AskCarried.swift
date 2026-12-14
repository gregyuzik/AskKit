#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Draws its content down from its place by as much of `offset` as `progress`
/// says, or fades it by as much, and lets UIKit draw the change with the
/// keyboard.
///
/// **Because UIKit moves what it goes with.** The keyboard's animation carries
/// the first screen's scroll view (`AskKeyboardReader`), and a SwiftUI offset or
/// fade inside that, on the same spring, started two to three frames late:
/// SwiftUI's animations "don't have a backing `CAAnimation`" (Apple, "Unifying
/// your app's animations"). A UIKit view changed in the same layout pass is on
/// the keyboard's own animation, with its first frame, its last and its turning
/// back.
///
/// So in a pass that UIKit animates (`UIView.inheritedAnimationDuration`), the
/// progress goes to its end at once and UIKit draws the way there. In any other,
/// SwiftUI animates it, as it animates what moves the column then. Off iOS, where
/// no keyboard comes, it is always SwiftUI's.
///
/// **The progress is animated and the offset never is.** The offset follows the
/// room over the starters, which changes frame by frame as a photo comes or
/// goes: a second animation on it would fall behind the room and end in a jump.
struct AskCarried<Content: View>: View {
    /// How far the change has come: zero at rest, one with the keyboard up.
    let progress: CGFloat
    /// How far down from its place the content goes.
    var offset: CGFloat = 0
    /// Whether it fades out on the way (`AskCarriedFade`).
    var fades = false
    @ViewBuilder let content: Content

    var body: some View {
        #if os(iOS)
        Placed(progress: progress, offset: offset, fades: fades, content: content)
            .transaction { if UIView.inheritedAnimationDuration > 0 { $0.animation = nil } }
        #else
        content
            .offset(y: progress * offset)
            .opacity(fades ? AskCarriedFade.opacity(progress) : 1)
        #endif
    }
}

/// The fade of what `AskCarried` fades, quicker than the move it goes with:
/// the words over the starters have to be all but gone by the time the mark
/// reaches them, about a fifth of the way along.
///
/// **On the move's own progress, not for a time of its own**, so the words are as
/// faint at a given place whichever way the keyboard goes, however late a frame
/// is, and when it turns back half-way: coming down, they return as the mark
/// leaves them.
///
/// **Views one inside the other, because an alpha is animated in a straight
/// line.** Each fades as the move goes, and alphas multiply down a hierarchy, so
/// together they fade by that power.
nonisolated enum AskCarriedFade {
    /// How many views fade, each inside the last.
    static let depth = 6

    /// How much is left of the content at `progress`.
    static func opacity(_ progress: CGFloat) -> CGFloat {
        pow(each(progress), CGFloat(depth))
    }

    /// The alpha of each view.
    static func each(_ progress: CGFloat) -> CGFloat {
        min(1, max(0, 1 - progress))
    }
}

#if os(iOS)
extension AskCarried {
    private struct Placed: View, Animatable {
        var progress: CGFloat
        let offset: CGFloat
        let fades: Bool
        let content: Content

        nonisolated var animatableData: CGFloat {
            get { progress }
            set { progress = newValue }
        }

        var body: some View {
            Carried(offset: progress * offset, alpha: fades ? AskCarriedFade.each(progress) : 1, content: content)
        }
    }

    /// The content in a hosting controller, whose view is what UIKit changes. It
    /// keeps its environment, whole.
    private struct Carried: UIViewControllerRepresentable {
        let offset: CGFloat
        let alpha: CGFloat
        let content: Content

        func makeUIViewController(context: Context) -> Carrier {
            Carrier(rootView: Hosted(content: content, environment: context.environment))
        }

        func updateUIViewController(_ carrier: Carrier, context: Context) {
            carrier.host.rootView = Hosted(content: content, environment: context.environment)
            carrier.offset = offset
            carrier.alpha = alpha
        }

        func sizeThatFits(_ proposal: ProposedViewSize, uiViewController carrier: Carrier, context: Context) -> CGSize? {
            carrier.host.sizeThatFits(in: proposal.replacingUnspecifiedDimensions(by: CGSize(width: CGFloat.infinity, height: .infinity)))
        }
    }

    private struct Hosted: View {
        let content: Content
        let environment: EnvironmentValues

        var body: some View {
            content.environment(\.self, environment)
        }
    }

    /// Keeps the content's view its own size, `offset` under its middle, inside
    /// the views that fade it.
    ///
    /// **All of them inside the one SwiftUI places**, whose frame and transform
    /// are SwiftUI's alone to set (`UIViewControllerRepresentable`).
    private final class Carrier: UIViewController {
        let host: UIHostingController<Hosted>
        private let faders = (0..<AskCarriedFade.depth).map { _ in UIView() }

        var offset: CGFloat = 0 {
            didSet { if offset != oldValue { place() } }
        }
        var alpha: CGFloat = 1 {
            didSet { if alpha != oldValue { fade() } }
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
            let innermost = faders.reduce(into: view!) { outer, fader in
                fader.frame = outer.bounds
                fader.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                outer.addSubview(fader)
                outer = fader
            }
            innermost.addSubview(host.view)
            host.didMove(toParent: self)
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            place()
        }

        /// **From where the fade is, not from where it was last sent**, so the words
        /// don't jump as the keyboard turns back half-way: UIKit adds one move to
        /// another, but an alpha starts again from its last value. With no
        /// animation around it, this has no duration and is a plain change; with
        /// one, it inherits that animation's duration and curve.
        private func fade() {
            UIView.animate(withDuration: UIView.inheritedAnimationDuration, delay: 0, options: .beginFromCurrentState) {
                self.faders.forEach { $0.alpha = self.alpha }
            }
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

#endif
