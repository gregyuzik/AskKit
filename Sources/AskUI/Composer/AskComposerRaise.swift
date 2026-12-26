#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI

/// When the screen's composer is up and when it rests in a host's tab bar
/// slot, and what the screen does as the field takes the focus and the
/// keyboard comes and goes: the state `AskScreen` draws its composer bar, its
/// first screen and its Done item from.
///
/// **It hears events and holds what they come to; the screen owns the
/// focus.** `@FocusState` can live only in a view, so each event is handed
/// whether the field has it. Apart from the screen, so what the events come to
/// is tested without one (`AskComposerRaiseTests`).
///
/// **One animation to an event.** A view that reads two flags here reads the
/// newest of both in the first update either asks for, so two writes in one
/// action, one animated and one not, would both land under whichever came
/// first. Each event writes everything under one animation, and what must not
/// ride it is said by name (`appearsAtOnce`).
@Observable
final class AskComposerRaise {
    /// Whether this screen's own keyboard is up, for the first screen to make
    /// room for: `AskScreen.firstScreenIsMakingRoom` says where it does, and
    /// `AskFirstScreen` how.
    ///
    /// **Changed by the keyboard reaching the screen
    /// (`keyboardMoved(isUp:fieldIsFocused:)`), and not mirrored from focus**,
    /// which lands 59 to 438 ms before the keyboard starts to move and leaves
    /// after it has started back. Only for this screen's own field: a keyboard
    /// raised for a host's field moves nothing here but what it covers.
    ///
    /// On the thread as well as the first screen: that is what lets New Chat,
    /// tapped with the keyboard up, build the first screen already making room,
    /// and what raises the composer out of a host's tab bar slot on either
    /// screen (`rests(inSlot:)`). On iOS alone: the Mac has no keyboard to make
    /// room for, and visionOS draws its own outside the window.
    private(set) var isOverKeyboard = false

    /// Whether the composer is drawn in its place behind a host's slot's face,
    /// from the focus that brings the keyboard until the keyboard comes: opaque
    /// before the rise starts, so it comes up whole rather than fading in on
    /// the way.
    private(set) var awaitsKeyboard = false

    /// Whether the composer's last coming into sight or going from it was the
    /// focus's doing (`awaitsKeyboard`), which has no animation of its own,
    /// rather than the keyboard's, whose animation its opacity rides.
    /// `AskComposerBar` takes the animation off the opacity alone on this: the
    /// event that sets it can move the bar too.
    private(set) var appearsAtOnce = false

    /// Whether the composer is up for a reader typing with no keyboard on
    /// screen (a hardware keyboard, Full Keyboard Access, a braille display),
    /// where no show arrives to raise it out of a host's tab bar slot. Set once
    /// focus has held for `keyboardWait` without a keyboard
    /// (`awaitKeyboard(inSlot:)`). The slot empties while it's up, so the
    /// composer comes up in the face's place rather than over it
    /// (`askComposerSlotHeldUp`), and it's put down as the screen goes.
    private(set) var isHeldUp = false

    /// Whether the bar is showing Done.
    ///
    /// **A mirror of the field's focus, set inside `withAnimation`.** A
    /// `@FocusState` flip arrives from the system outside any transaction, so
    /// a toolbar item keyed on it appears and disappears with no animation
    /// while the bar's own layout animates around it.
    private(set) var showsDone = false

    /// The composer bar's measured height, so the jump pill and the space under
    /// the first screen clear the bar as it is now: the field grows to four
    /// lines. 72 is a placeholder until the bar's first layout is measured.
    var measuredBarHeight: CGFloat = 72

    /// Whether the software keyboard is over the foot of the screen, whichever
    /// field it is up for (`AskKeyboardReader`). Always false off iOS. Nothing
    /// is drawn from it, so nothing observes it.
    @ObservationIgnored private var keyboardIsUp = false

    /// How long the field holds the focus with no keyboard before the composer
    /// is held up. Focus was logged 59 to 438 ms before the keyboard's show, so
    /// this long with no show is a reader with no keyboard on screen.
    static let keyboardWait = Duration.milliseconds(600)

    /// `keyboardWait`, or a test's own.
    @ObservationIgnored private let wait: @MainActor () async -> Void

    init(wait: @escaping @MainActor () async -> Void = { try? await Task.sleep(for: AskComposerRaise.keyboardWait) }) {
        self.wait = wait
    }

    // MARK: What the screen draws from it

    /// Whether the reader typing here raises the composer out of a host's
    /// slot: this screen's keyboard is up, or focus has held where none comes.
    var isRaised: Bool { isOverKeyboard || isHeldUp }

    /// Whether the composer is down in a host's tab bar slot rather than up in
    /// this screen's bar, `inSlot` being whether the host rests it there
    /// (`askComposerRestsInSlot`).
    ///
    /// **Down until this screen's own keyboard is up.** The slot holds the
    /// composer's face and cannot take typing (`askComposerSlot` has the
    /// measurements), so the face asks for focus and the composer here takes
    /// it. The field stays in the bar at no height the whole time, because
    /// focus goes to a field that exists; it is the keyboard arriving that
    /// raises it, on the flag the first screen makes room on, so the composer
    /// comes up with the keyboard and goes back down with it, from the face and
    /// to it. `isHeldUp` raises it where no keyboard comes.
    func rests(inSlot: Bool) -> Bool {
        inSlot && !isRaised
    }

    /// Whether the composer is drawn: up in the bar, or behind the face and
    /// about to rise from it (`awaitsKeyboard`).
    func isDrawn(inSlot: Bool) -> Bool {
        !rests(inSlot: inSlot) || awaitsKeyboard
    }

    /// The bar's height, for the space the first screen and the jump pill keep
    /// for it: none while the composer rests in a host's slot with no photo
    /// waiting over it, since the bar has none then, whatever was measured
    /// last. The measurement lags a layout pass behind the bar. The composer
    /// comes up while the Ask tab is away, because the slot goes down with the
    /// tab, so without this the tab's first layout on its return, and the
    /// first at launch, would keep space for a composer that isn't there.
    func barHeight(inSlot: Bool, photoWaits: Bool) -> CGFloat {
        rests(inSlot: inSlot) && !photoWaits ? 0 : measuredBarHeight
    }

    // MARK: What it hears

    /// The field took the focus, or let it go. `animation` is for what the
    /// screen moves in answer: the Done item, and the composer and the first
    /// screen with a keyboard already up.
    func focusChanged(_ isFocused: Bool, inSlot: Bool, animation: Animation?) {
        // Read before the keyboard below raises it: the composer comes up from
        // its place behind the face there too.
        let awaits = isFocused && rests(inSlot: inSlot)
        withAnimation(animation) {
            showsDone = isFocused
            if awaits != awaitsKeyboard { appearsAtOnce = true }
            awaitsKeyboard = awaits
            // The reader came to the composer from another field, with the
            // keyboard up already.
            if isFocused, keyboardIsUp { isOverKeyboard = true }
        }
    }

    /// The software keyboard came over the foot of the screen, or went. Called
    /// from inside its animation (`AskKeyboardReader`), so nothing here opens
    /// one.
    func keyboardMoved(isUp: Bool, fieldIsFocused: Bool) {
        keyboardIsUp = isUp
        awaitsKeyboard = false
        appearsAtOnce = false
        isOverKeyboard = isUp && fieldIsFocused
    }

    /// The fallback for raising the composer out of a host's slot where no
    /// keyboard comes (`isHeldUp`): run each time `showsDone` changes, and
    /// cancelled as it changes again. Focus dropping takes the composer down,
    /// keyboard or not.
    func awaitKeyboard(inSlot: Bool) async {
        guard showsDone else {
            isHeldUp = false
            return
        }
        await wait()
        guard !Task.isCancelled, showsDone, inSlot, !isOverKeyboard else { return }
        isHeldUp = true
    }

    /// The screen went. Focus goes with it, and the task that would put a
    /// held-up composer down is cancelled with it (`awaitKeyboard(inSlot:)`).
    /// Left up, the composer would come back raised over a slot that forgot it
    /// as the tab went (`askComposerSlotHeldUp`), two capsules again until the
    /// task ran.
    func screenDisappeared() {
        isHeldUp = false
        appearsAtOnce = false
    }
}

#endif
