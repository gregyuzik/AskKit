#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI
import Testing

@testable import AskUI

/// When the composer is up and when it rests in a host's slot, from what the
/// screen hears: the field's focus, the keyboard, and no keyboard where one
/// was due (`AskComposerRaise`).
@MainActor @Suite(.hangBackstop) struct AskComposerRaiseTests {
    // MARK: In a host's slot

    /// A tap on the face focuses the field before the keyboard comes: the
    /// composer stays down, drawn behind the face, and comes up with the
    /// keyboard and not before.
    @Test func theComposerRisesOutOfTheSlotWithTheKeyboard() {
        let raise = AskComposerRaise()
        #expect(raise.rests(inSlot: true))
        #expect(!raise.isDrawn(inSlot: true))

        raise.focusChanged(true, inSlot: true, animation: .default)
        #expect(raise.rests(inSlot: true), "Focus alone raises nothing.")
        #expect(raise.isDrawn(inSlot: true), "Whole before the rise starts, so nothing fades in on the way.")
        #expect(raise.showsDone)

        raise.keyboardMoved(isUp: true, fieldIsFocused: true)
        #expect(!raise.rests(inSlot: true))
        #expect(raise.isOverKeyboard)
        #expect(raise.isRaised)
        #expect(raise.isDrawn(inSlot: true))
    }

    /// The keyboard leaves before the field has let its focus go, and the
    /// composer goes down with the keyboard, not with the focus.
    @Test func theComposerGoesBackToTheSlotWithTheKeyboardAndNotWithTheFocus() {
        let raise = raisedByTheKeyboard()
        raise.keyboardMoved(isUp: false, fieldIsFocused: true)
        #expect(raise.rests(inSlot: true))
        #expect(!raise.isDrawn(inSlot: true))
        #expect(!raise.isOverKeyboard)
        #expect(raise.showsDone, "Done goes with the focus.")

        raise.focusChanged(false, inSlot: true, animation: .default)
        #expect(raise.rests(inSlot: true))
        #expect(!raise.isDrawn(inSlot: true))
        #expect(!raise.showsDone)
    }

    /// The composer coming into sight behind the face takes no animation from
    /// the event that brings it, and going back down takes the keyboard's.
    @Test func onlyTheKeyboardAnimatesTheComposersOpacity() {
        let raise = AskComposerRaise()
        raise.focusChanged(true, inSlot: true, animation: .default)
        #expect(raise.appearsAtOnce)
        raise.keyboardMoved(isUp: true, fieldIsFocused: true)
        #expect(!raise.appearsAtOnce)
        raise.keyboardMoved(isUp: false, fieldIsFocused: true)
        raise.focusChanged(false, inSlot: true, animation: .default)
        #expect(!raise.appearsAtOnce, "The focus leaving a composer already down changes nothing it draws.")
    }

    /// Focus that goes before any keyboard came takes the composer out of
    /// sight again, at once.
    @Test func aFocusLetGoBeforeTheKeyboardComesTakesTheComposerFromBehindTheFace() {
        let raise = AskComposerRaise()
        raise.focusChanged(true, inSlot: true, animation: .default)
        raise.focusChanged(false, inSlot: true, animation: .default)
        #expect(raise.rests(inSlot: true))
        #expect(!raise.isDrawn(inSlot: true))
        #expect(raise.appearsAtOnce)
    }

    // MARK: Whose keyboard

    /// A keyboard up for a host's field moves nothing here, and does once the
    /// reader comes to the composer from that field, with no show to hear.
    @Test(arguments: [true, false])
    func aKeyboardUpForAnotherFieldRaisesTheComposerOnlyOnceTheReaderComesToIt(inSlot: Bool) {
        let raise = AskComposerRaise()
        raise.keyboardMoved(isUp: true, fieldIsFocused: false)
        #expect(!raise.isOverKeyboard)
        #expect(raise.rests(inSlot: inSlot) == inSlot)

        raise.focusChanged(true, inSlot: inSlot, animation: .default)
        #expect(raise.isOverKeyboard)
        #expect(!raise.rests(inSlot: inSlot))
        #expect(raise.isDrawn(inSlot: inSlot))
        #expect(raise.appearsAtOnce == inSlot, "The bar rides the animation, and the opacity doesn't.")
    }

    /// With no slot the composer is never down, and the first screen still
    /// makes room on the keyboard and not on the focus.
    @Test func withNoSlotTheComposerIsAlwaysUp() {
        let raise = AskComposerRaise()
        #expect(!raise.rests(inSlot: false))
        #expect(raise.isDrawn(inSlot: false))
        raise.focusChanged(true, inSlot: false, animation: .default)
        #expect(!raise.appearsAtOnce)
        #expect(!raise.isOverKeyboard)
        raise.keyboardMoved(isUp: true, fieldIsFocused: true)
        #expect(raise.isOverKeyboard)
    }

    // MARK: No keyboard

    /// A reader on a hardware keyboard gets the composer held up once the wait
    /// is over, and put down as the focus goes.
    @Test func focusThatHoldsWithNoKeyboardHoldsTheComposerUp() async {
        let raise = AskComposerRaise(wait: {})
        raise.focusChanged(true, inSlot: true, animation: .default)
        await raise.awaitKeyboard(inSlot: true)
        #expect(raise.isHeldUp)
        #expect(raise.isRaised)
        #expect(!raise.rests(inSlot: true))
        #expect(!raise.isOverKeyboard, "The first screen makes room for a keyboard, and there is none.")

        raise.focusChanged(false, inSlot: true, animation: .default)
        await raise.awaitKeyboard(inSlot: true)
        #expect(!raise.isHeldUp)
        #expect(raise.rests(inSlot: true))
        #expect(!raise.isDrawn(inSlot: true))
    }

    /// What happens during the wait decides: a keyboard that came, or a focus
    /// that went, holds nothing up.
    @Test(arguments: [Meanwhile.keyboardComes, .focusGoes])
    func whatHappensDuringTheWaitCallsTheHoldOff(_ meanwhile: Meanwhile) async {
        let box = Box()
        let raise = AskComposerRaise {
            switch meanwhile {
            case .keyboardComes: box.raise?.keyboardMoved(isUp: true, fieldIsFocused: true)
            case .focusGoes: box.raise?.focusChanged(false, inSlot: true, animation: .default)
            }
        }
        box.raise = raise
        raise.focusChanged(true, inSlot: true, animation: .default)
        await raise.awaitKeyboard(inSlot: true)
        #expect(!raise.isHeldUp)
    }

    /// The screen cancels the wait as Done comes or goes again, and a wait
    /// that ends by being cancelled holds nothing up.
    @Test func aCancelledWaitHoldsNothingUp() async {
        let raise = AskComposerRaise(wait: {})
        raise.focusChanged(true, inSlot: true, animation: .default)
        let waiting = Task { await raise.awaitKeyboard(inSlot: true) }
        waiting.cancel()
        await waiting.value
        #expect(!raise.isHeldUp)
    }

    /// Outside a slot there is no face to come out of, so nothing is held up
    /// and the tips' gates hear of no raise.
    @Test func withNoSlotNothingIsHeldUp() async {
        let raise = AskComposerRaise(wait: {})
        raise.focusChanged(true, inSlot: false, animation: .default)
        await raise.awaitKeyboard(inSlot: false)
        #expect(!raise.isHeldUp)
    }

    /// A screen that goes with its composer held up comes back with it down,
    /// before any task has run.
    @Test func theScreenGoingPutsAHeldUpComposerDown() async {
        let raise = AskComposerRaise(wait: {})
        raise.focusChanged(true, inSlot: true, animation: .default)
        await raise.awaitKeyboard(inSlot: true)
        raise.screenDisappeared()
        #expect(!raise.isHeldUp)
    }

    // MARK: The space kept for the bar

    /// None while the composer rests, whatever was measured with it up, unless
    /// a photo waits over it.
    @Test func theBarTakesNoSpaceWhileTheComposerRests() {
        let raise = raisedByTheKeyboard()
        raise.measuredBarHeight = 90
        #expect(raise.barHeight(inSlot: true, photoWaits: false) == 90)

        raise.keyboardMoved(isUp: false, fieldIsFocused: true)
        #expect(raise.barHeight(inSlot: true, photoWaits: false) == 0)
        #expect(raise.barHeight(inSlot: true, photoWaits: true) == 90)
        #expect(raise.barHeight(inSlot: false, photoWaits: false) == 90)
    }

    enum Meanwhile {
        case keyboardComes, focusGoes
    }

    /// The raise a wait's closure acts on, which exists only once the closure
    /// does.
    private final class Box {
        var raise: AskComposerRaise?
    }

    private func raisedByTheKeyboard() -> AskComposerRaise {
        let raise = AskComposerRaise()
        raise.focusChanged(true, inSlot: true, animation: .default)
        raise.keyboardMoved(isUp: true, fieldIsFocused: true)
        return raise
    }
}

#endif
