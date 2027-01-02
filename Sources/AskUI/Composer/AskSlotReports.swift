#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI

/// What the screen tells a host's tab bar slot (`askComposerSlot`), through
/// what the slot put in the environment: how its face draws, whether the
/// screen's composer is up over it, what covers the screen, and where the tab
/// bar runs. In a host with no slot there is nothing in the environment to
/// tell, and none of this does anything.
///
/// Handed to this window's slot and no other's.
struct AskSlotReports: ViewModifier {
    let raise: AskComposerRaise
    let accent: Color
    /// The button the face draws before its field: the one this screen's
    /// composer draws (`AskComposerAccessory.leading`).
    let accessory: AskComposerAccessory?
    /// What the face's send asks from (`AskScreen.askedFrom(_:)`).
    let askedFrom: String?
    let itemIsPushed: Bool
    /// Whether the conversation is a pane beside iPhone Duo's fold.
    let foldNarrowsConversation: Bool
    let reduceMotion: Bool

    @Environment(\.askComposerRestsInSlot) private var restsInSlot
    /// Whether an item is pushed over this screen, for a host's slot to put
    /// its face away (`AskComposerSlotCover`). This screen reports it, and the
    /// slot sets it in the environment only while the Ask tab is up.
    @Environment(\.askComposerSlotCover) private var slotCover
    /// Where a host's slot hears this screen's accent and accessory button,
    /// for its face to draw with (`askComposerSlotFaceStyle`).
    @Environment(\.askComposerSlotFaceStyle) private var slotFaceStyle
    /// Where a host's slot hears that this screen's composer is up over its
    /// face (`askComposerSlotRaised`).
    @Environment(\.askComposerSlotRaised) private var slotRaised
    #if os(iOS)
    @Environment(\.tabBarPlacement) private var tabBarPlacement
    /// Where a host's slot hears whether the tab bar runs along the bottom,
    /// which this screen reports from inside its tab
    /// (`AskComposerSlotPolicy.tabBarRunsAlongBottom`).
    @Environment(\.askComposerSlotTabBar) private var slotTabBar
    /// Where a host's slot hears that this screen holds its composer up with
    /// no keyboard on screen (`AskComposerRaise.isHeldUp`), set in the
    /// environment only while the Ask tab is up.
    @Environment(\.askComposerSlotHeldUp) private var slotHeldUp
    #endif

    func body(content: Content) -> some View {
        content
            // The thread coming back from under a pushed item gives the slot
            // back its face (`AskComposerSlotCover`).
            .onAppear {
                writeFaceStyle()
                updateCover { $0.screenAppeared() }
            }
            // A host's accent can change on screen, such as one that dims with
            // its window, and so can its accessory button.
            .onChange(of: faceLook) { _, _ in
                writeFaceStyle()
            }
            // An item's page takes the face out of the slot as it comes in,
            // rather than once it has settled over it, and a push swiped back
            // before that brings the face back (`AskComposerSlotCover`).
            .onChange(of: itemIsPushed) { _, isPushed in
                updateCover { if isPushed { $0.itemPushed() } else { $0.itemClosed() } }
            }
            // A page pushed over the thread leaves the slot's cover with the
            // screen and marks the screen covered, so the face stays away, or
            // goes now where the host said nothing of the push. A tab switch
            // has already taken the cover away, and marks nothing.
            .onDisappear {
                updateCover { $0.screenDisappeared() }
            }
            // The slot's face is under the keyboard while the composer is
            // raised, and takes itself out of VoiceOver's way on this. Written
            // only when it changes, since the face reads it.
            .onChange(of: restsInSlot && !raise.rests(inSlot: restsInSlot), initial: true) { _, raised in
                guard let slotRaised, slotRaised.wrappedValue != raised else { return }
                slotRaised.wrappedValue = raised
            }
            #if os(iOS)
            // A host's slot sits on the tab view, outside the tab that hears
            // where the tab bar is, so this screen tells it, and the slot holds
            // the face wherever the bar runs along the bottom rather than in
            // compact width alone
            // (`AskComposerSlotPolicy.tabBarRunsAlongBottom`). Written only
            // when it changes, since the slot's whole body reads it.
            .onChange(of: barAlongBottom, initial: true) { _, runsAlongBottom in
                guard let slotTabBar, slotTabBar.wrappedValue != runsAlongBottom else { return }
                slotTabBar.wrappedValue = runsAlongBottom
            }
            // A composer held up where no keyboard came would sit over its own
            // face, so the slot empties while it's up, and the composer stands
            // in the face's place (`AskComposerSlotPolicy.showsFace`). At once,
            // with no animation, as the composer takes it: the one looks like
            // the other, so nothing has to move.
            .onChange(of: raise.isHeldUp) { _, heldUp in
                guard let slotHeldUp, slotHeldUp.wrappedValue != heldUp else { return }
                slotHeldUp.wrappedValue = heldUp
            }
            #endif
    }

    /// What the face in a host's slot draws of this screen, handing it on the
    /// way what its button does now and what its send asks from: read on every pass of the screen, so a tap
    /// on the face runs the closure the composer's own button would
    /// (`AskComposerFaceStyle`).
    private var faceLook: AskComposerFaceLook {
        slotFaceStyle?.holdAccessoryAction(accessory?.action)
        slotFaceStyle?.askedFrom = askedFrom
        return AskComposerFaceLook(accent: accent, accessory: accessory)
    }

    /// Hands the face in a host's slot this screen's accent and accessory
    /// button: as the screen appears, and whenever what the face draws of
    /// them changes (`AskComposerFaceLook`).
    private func writeFaceStyle() {
        slotFaceStyle?.update(accent: accent, accessory: accessory)
    }

    /// Hands the slot's cover what this screen's coming or going, or an item's,
    /// did to it, and animates the face in or out only when that changes
    /// whether the screen is covered. A tab switch changes nothing here, and
    /// must write nothing: a write inside `withAnimation` in the switch's
    /// update could lend the animation to the slot's swap between the face and
    /// a host's accessory.
    private func updateCover(_ change: (inout AskComposerSlotCover) -> Void) {
        guard let slotCover else { return }
        var cover = slotCover.wrappedValue
        change(&cover)
        guard cover != slotCover.wrappedValue else { return }
        if cover.isCovered == slotCover.wrappedValue.isCovered {
            slotCover.wrappedValue = cover
        } else {
            withAnimation(reduceMotion ? .none : AskStage.animation) { slotCover.wrappedValue = cover }
        }
    }

    #if os(iOS)
    /// What this screen tells a host's slot about the tab bar: whether it runs
    /// along the bottom, as this tab hears it, or nil outside a tab view.
    ///
    /// **No beside iPhone Duo's fold, whatever the tab hears**, so the
    /// composer stays in the conversation's pane rather than resting in the
    /// slot. The slot is the tab view's bottom accessory, laid out by the
    /// system against the window, not the pane: on the outer display it sat
    /// at the foot of the whole column beside the bar strip, and held like a
    /// book that column runs across the fold. Where it sits there wasn't seen.
    private var barAlongBottom: Bool? {
        if foldNarrowsConversation { return false }
        return tabBarPlacement.map { $0 == .bottomBar }
    }
    #endif
}

#endif
