#if os(iOS) || os(visionOS)
public import SwiftUI
public import UIKit

/// Reports the height of the window the screen is in, for the first screen to
/// arrange itself by (`AskFirstScreen.isSideBySide`), and keeps that window
/// for the keyboard and the composer's Return (`AskScreenWindow`). On
/// visionOS only the window is wanted.
///
/// **UIKit, because nothing in SwiftUI gives a height the keyboard leaves
/// alone.** A view behind the screen that ignored every safe area, the
/// keyboard's included, still shrank with the keyboard: in a maximized iPad
/// window it read 1270 at rest and 887 with the keyboard up, since the
/// container above it shrinks, not only its safe area. It also stopped at the
/// navigation bar, and as the demo launched it reported 54, then 683, before
/// coming to rest at 799, which would have put a tall window's first screen
/// side by side for a frame. A window's bounds change only when the window
/// does.
///
/// The height is reported from a main-actor task, on a later turn of the
/// main queue and never from inside a layout pass, and only when it changes.
/// The window is kept at once, since nothing redraws on it.
struct AskWindowHeightReader: UIViewRepresentable {
    /// Where the window the screen is in is kept, or nil to keep it nowhere.
    var window: AskScreenWindow?
    let onChange: (CGFloat) -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.onChange = onChange
        probe.screenWindow = window
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {
        probe.onChange = onChange
        probe.screenWindow = window
    }

    /// Asks its window for its height whenever it joins one or is laid out,
    /// which a window's resize always causes: this view is the size of the
    /// screen it sits behind.
    final class Probe: UIView {
        var onChange: ((CGFloat) -> Void)?
        /// Handed the window this view joins, and nil as it leaves one.
        var screenWindow: AskScreenWindow? {
            didSet { keepWindow() }
        }
        private var reported: CGFloat = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            keepWindow()
            report()
        }

        private func keepWindow() {
            screenWindow?.window = window
            screenWindow?.probe = self
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        private func report() {
            guard let height = window?.bounds.height, height != reported else { return }
            reported = height
            Task { [weak self] in self?.onChange?(height) }
        }
    }
}

/// The window an `AskScreen` is in, as `AskWindowHeightReader`'s probe finds
/// it: what the keyboard's reader lays out (`AskKeyboardReader`) and where the
/// screen puts its keyboard away (`AskKeyboard.putAway(_:in:)`), both on iOS
/// alone, and where its composer looks for the first responder's marked text
/// as a hardware Return comes in (`AskMarkedText`).
///
/// **A reference**, so each reads the window as it is when the keyboard moves
/// or a key comes in, and nothing redraws on it. **Weak**, because the window holds
/// the screen's hosting view, and so the state that holds this: held
/// strongly, a closed window would never go.
final class AskScreenWindow {
    weak var window: UIWindow?
    /// The view behind the screen that found the window.
    weak var probe: UIView?

    /// Whether something is presented over the screen: a sheet of its own or of
    /// the app's. `presentedViewController` reads the view controller's
    /// ancestors too, and a screen that is in a sheet itself has none over it.
    var isCovered: Bool { presented != nil }

    private var presented: UIViewController? {
        sequence(first: probe as UIResponder?, next: { $0?.next })
            .lazy.compactMap { $0 as? UIViewController }.first?.presentedViewController
    }

    /// What there is in the way of a presentation over the screen
    /// (`AskPresentation`).
    var way: AskPresentation.Way {
        guard probe?.window != nil else { return .gone }
        guard let presented else { return .clear }
        return presented.transitionCoordinator == nil ? .covered : .changing
    }
}
#endif
