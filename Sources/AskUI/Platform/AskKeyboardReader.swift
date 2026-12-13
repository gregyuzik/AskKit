#if os(iOS)

import SwiftUI

/// Tells the screen it is drawn behind when the software keyboard comes over
/// its foot, and when it goes.
///
/// **Two clear views, one of which ignores the keyboard**: while the keyboard
/// is up the other is the shorter (`SafeAreaRegions.keyboard` is "the safe area
/// matching the current extent of any software keyboard displayed over the view
/// content").
///
/// **Read from the layout, not from the keyboard's notifications**, because of
/// when the answer comes. SwiftUI lays the screen out for the keyboard inside
/// the keyboard's own animation, and `onGeometryChange` runs its action in that
/// pass, so what the screen changes in answer is laid out there too. UIKit then
/// moves the first screen's scroll view and the composer's bar from where they
/// are to where they end up on the keyboard's animation: one start, one curve,
/// and one hand-over if the reader turns the keyboard round half-way. The show
/// and hide notifications reach an observer after that pass. A change made from
/// one is a second layout with no animation of UIKit's around it, and what it
/// moves jumps, or follows on a clock of its own.
struct AskKeyboardReader: View {
    /// The window to lay out, the screen's own (`AskScreenWindow`).
    let window: AskScreenWindow
    /// Told true as the keyboard comes and false as it goes.
    let action: (Bool) -> Void

    @State private var heights = Heights()

    var body: some View {
        ZStack {
            Color.clear
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights.overKeyboard = $0 }
            Color.clear
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights.whole = $0 }
                .ignoresSafeArea(.keyboard)
        }
        .onChange(of: heights.keyboardIsUp) { _, isUp in action(isUp) }
        // A scroll view settles on its offset one layout pass after the one that
        // changed its size, so that pass is run here: this message comes after
        // the first and still inside the keyboard's animation.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { _ in
            window.window?.layoutIfNeeded()
        }
        .accessibilityHidden(true)
    }

    nonisolated private struct Heights: Equatable {
        var overKeyboard: CGFloat = 0
        var whole: CGFloat = 0

        var keyboardIsUp: Bool { overKeyboard < whole - 1 }
    }
}

#endif
