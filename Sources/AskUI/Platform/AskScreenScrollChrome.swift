#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI

extension View {
    /// A tap on the screen puts the keyboard away: for the reader who tapped
    /// the field and changed their mind, which is the only reader left with a
    /// keyboard up once a turn starting drops focus.
    ///
    /// **Simultaneous**, so whatever is under the finger still fires: a chip,
    /// a tile, the evidence line's button. A starter tapped with the keyboard
    /// up is a send, and a send dismisses on its own, so the two never fight.
    ///
    /// Not on the Mac: focus is where a Mac reader keeps it between questions,
    /// and a click on the thread, whose text has selection enabled, must not
    /// take it away.
    ///
    /// **On the scroll content, never on the `ScrollView`.** Attached to the
    /// scroll view itself, the gesture never fires on iOS 27: not on a tap over
    /// text, not on a tap over empty space. Measured on the demo with a log
    /// line in the closure, which stayed silent through every tap until the
    /// modifier moved inside, onto the content stack, where it fired and focus
    /// dropped. The content shape is what makes the gaps between chips count
    /// as the content and not as nothing, and it runs past the content's edges
    /// so that the space around a column shorter than the scroll view counts
    /// too. The scroll view takes no touch outside itself.
    ///
    /// The keyboard goes through `AskKeyboard`, as it does for the chevron and
    /// Done, and not through the binding: `putAway` is the screen's
    /// `AskScreen.putKeyboardAway()`, which puts away the composer's keyboard and no
    /// other. So a tap that focuses a host's field in the content, such as
    /// one in an answer's footer, leaves it the keyboard, as does a tap on the
    /// prose while one has it.
    @ViewBuilder
    func askDismissesKeyboardOnTap(_ putAway: @escaping @MainActor () -> Void) -> some View {
        #if os(iOS) || os(visionOS)
        contentShape(.rect.inset(by: -2000))
            .simultaneousGesture(TapGesture().onEnded { putAway() })
        #else
        self
        #endif
    }

    /// What the thread's scroll view and the first screen's take alike, each
    /// platform's own: the edge effect under the bar, and the keyboard on a
    /// drag.
    ///
    /// **The edge effect: nothing on iOS**, where both take SDK 27's
    /// automatic one, which is what a native bar wants for content passing
    /// under it. Why not `.hard`: ARCHITECTURE.md, Rejected designs. **Hidden
    /// on the Mac.** A Mac window's toolbar is already a glass surface with
    /// its own separator, and the thread's top inset there is the toolbar's,
    /// 52 pt on the demo once the window's opening animation has ended. So a
    /// `.hard` effect paints a block over exactly that band and rules a second
    /// line across the content under it: the line under an iOS navigation
    /// bar, on a platform with no navigation bar. Hidden rather than left to
    /// `.automatic`, whose look under a Mac toolbar wasn't measured, since the
    /// toolbar's own glass is already the separation.
    ///
    /// **The keyboard: gone the instant a drag begins**, on the keyboard's own
    /// animation. It serves the reader who tapped the field and changed their
    /// mind; a turn starting already drops focus (see
    /// `AskScreen`'s `onChange(of: store.isThinking)`), so no answer is read behind a
    /// keyboard. Why not `.interactively`: ARCHITECTURE.md, Rejected designs.
    ///
    /// **On iOS the composer's keyboard goes as a tap puts it away**
    /// (`AskScreen.putKeyboardAway()`), not by `.immediately`. There the scroll view
    /// takes the keyboard away first and resigns the field when it has gone:
    /// recorded, the composer dropped to the bottom edge at once, behind a
    /// keyboard still on its way down, and Done stayed in the bar until the
    /// keyboard was away. `.immediately` still serves a host's own field, in an
    /// answer's footer or beside the screen.
    ///
    /// **Neither on visionOS**, where both modifiers are unavailable, as
    /// `ToolbarItemVisibilityPriority.high` is. Its keyboard floats outside
    /// the window, and the composer stands below the scroll view rather than
    /// in a bar over it, so nothing passes under it (`AskScreen.withComposer(_:)`); the
    /// tap on the content is what visionOS has instead of the drag
    /// (`askDismissesKeyboardOnTap(_:)`). The push gate's visionOS build
    /// fails on either left outside a platform gate.
    @ViewBuilder
    func askScreenScrollChrome(composerHasFocus: Bool, putKeyboardAway: @escaping () -> Void) -> some View {
        #if os(macOS)
        scrollEdgeEffectHidden(true, for: .top)
            .scrollDismissesKeyboard(.immediately)
        #elseif os(iOS)
        scrollDismissesKeyboard(composerHasFocus ? .never : .immediately)
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { putKeyboardAway() }
            }
        #else
        self
        #endif
    }
}

#endif
