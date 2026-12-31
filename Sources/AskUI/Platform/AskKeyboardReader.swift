#if os(iOS)

import SwiftUI

/// Tells the screen it is drawn behind when the software keyboard comes over
/// its foot, and when it goes, and when the bars there take more of it.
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
///
/// **The bars are read from the view that ignores the keyboard**, whose safe
/// area is theirs alone, so a keyboard never reads as a bar. A scroll view's
/// own insets hold the two in one number.
struct AskKeyboardReader: View {
    /// The window to lay out, the screen's own (`AskScreenWindow`).
    let window: AskScreenWindow
    /// Told true as the keyboard comes and false as it goes.
    let action: (Bool) -> Void
    /// Told as the bars at the foot take more of it, with no keyboard up and
    /// the width unchanged: a host's tab bar opening again under its slot.
    let barsRose: () -> Void

    @State private var heights = Heights()

    var body: some View {
        ZStack {
            Color.clear
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights.overKeyboard = $0 }
            Color.clear
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights.whole = $0 }
                .onGeometryChange(for: Bars.self) { Bars(height: $0.safeAreaInsets.bottom, width: $0.size.width) } action: { heights.bars = $0 }
                .ignoresSafeArea(.keyboard)
        }
        .onChange(of: heights.keyboardIsUp) { _, isUp in action(isUp) }
        .onChange(of: heights) { before, now in
            if now.barsRose(from: before) { barsRose() }
        }
        // A scroll view settles on its offset one layout pass after the one that
        // changed its size, so that pass is run here: this message comes after
        // the first and still inside the keyboard's animation.
        //
        // **Not under a sheet, whose keyboard it then is.** The message can come
        // in the middle of an update, as when a form disables the field being
        // typed in, and a layout there had SwiftUI build the sheet's content
        // again: the list of actions went back to its top and never closed
        // (`AskActionsSheet`), in an app with tabs and the composer's slot.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            lrLog("keyboard \(note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] ?? ""), covered \(window.isCovered)")
            if !window.isCovered { window.window?.layoutIfNeeded() }
        }
        .accessibilityHidden(true)
    }

    nonisolated struct Heights: Equatable {
        var overKeyboard: CGFloat = 0
        var whole: CGFloat = 0
        var bars = Bars()

        var keyboardIsUp: Bool { overKeyboard < whole - 1 }

        /// Another width is another layout: a phone turned, a window resized
        /// or iPhone Duo folded has other bars.
        func barsRose(from before: Self) -> Bool {
            !keyboardIsUp && bars.width == before.bars.width && bars.height > before.bars.height
        }
    }

    /// What the bars at the foot take of it, and the width they took it at.
    nonisolated struct Bars: Equatable {
        var height: CGFloat = 0
        var width: CGFloat = 0
    }
}

#endif
