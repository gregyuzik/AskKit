#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import SwiftUI

/// The bar at the foot of the screen (`AskScreen.withComposer(_:)`): the
/// composer, with the photo waiting for the next question over it, up in its
/// place or at rest in a host's tab bar slot (`AskComposerRaise`).
///
/// **A view of its own, so a keystroke builds the bar and nothing else.** The
/// field's binding reads the draft where it is made, and made beside the
/// thread (`AskScreen.conversation`) it would build the thread's scroll view or
/// the first screen again with every character.
struct AskComposerBar<Domain: AskDomain>: View {
    @Bindable var store: AskConversationStore<Domain>
    let raise: AskComposerRaise
    /// Whether the host rests the composer in its tab bar's slot
    /// (`askComposerRestsInSlot`).
    let restsInSlot: Bool
    @FocusState.Binding var isFocused: Bool
    /// The screen's request for VoiceOver's focus (`AskVoiceOverTarget`).
    @Binding var voiceOverTarget: AskVoiceOverTarget?
    let accent: Color
    let accessory: AskComposerAccessory?
    let onAttach: (() -> Void)?
    /// What the composer keeps between its capsule and the screen's edges
    /// (`AskScreen.composerMargin`).
    let margin: CGFloat
    let reduceMotion: Bool
    #if os(iOS) || os(visionOS)
    /// The window the screen is in (`AskScreen.screenWindow`).
    let window: AskScreenWindow
    #endif

    /// The room between the photo waiting for the next question and the
    /// composer under it.
    private static var photoChipGap: CGFloat { 8 }

    var body: some View {
        let rests = raise.rests(inSlot: restsInSlot)
        VStack(spacing: 0) {
            // The photo waiting for the next question, over the field it goes
            // with. The gap under it is its own, so the stack adds nothing to
            // the bar while it's empty.
            //
            // It comes and goes on the screen's animation
            // (`AskScreen.conversation`), not one of its own, so the first
            // screen's column moves with it. The bar grows up from the
            // composer, which stays where it is.
            ZStack {
                if let pending = store.pendingPhoto {
                    // Its button goes with the photo, so VoiceOver's focus goes
                    // to the field the photo was waiting over.
                    AskPhotoChip(pending: pending) {
                        store.removePhoto()
                        voiceOverTarget = .field
                    }
                        .padding(.bottom, Self.photoChipGap)
                        .transition(reduceMotion ? AnyTransition(.opacity) : AnyTransition(.blurReplace))
                }
            }
            composer(rests: rests)
        }
        .padding(.horizontal, margin)
        .askReadingColumn()
        .padding(.bottom, rests && store.pendingPhoto == nil ? 0 : 6)
        .disabled(store.composerIsDisabled)
        // **The composer rising out of a host's slot is the keyboard's to
        // animate**: the bar is UIKit's, and its new place, height and opacity
        // are laid out inside the keyboard's animation (`AskKeyboardReader`).
        // Where no keyboard comes, it takes the face's place at once
        // (`AskComposerRaise.isHeldUp`).
        // A change to the slot itself lands in place: a tab switch takes the
        // slot down as Ask goes and brings it back as Ask returns, and shows
        // the tab as it was left.
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { raise.measuredBarHeight = $0 }
    }

    private func composer(rests: Bool) -> some View {
        AskComposer(
            draft: $store.draft,
            isFocused: $isFocused,
            placeholder: store.brand.help,
            accent: accent,
            isThinking: store.isThinking,
            acceptsAttachments: store.domain.acceptsPhotoAttachments,
            onSend: { store.ask(store.draft) },
            onStop: { store.stop(byReader: true) },
            onAttach: onAttach,
            accessory: accessory,
            hasPhoto: store.pendingPhoto != nil,
            onPastePhoto: pastedPhoto
        )
        // The field takes VoiceOver's focus after Edit & Resend, after a
        // tap on the face in a host's slot, once the waiting photo is taken
        // out, and after New Chat where the first screen has no words to
        // take it. Not while the composer rests in the slot, hidden from
        // VoiceOver: the request waits until the composer comes up.
        .environment(\.askVoiceOverTarget, rests ? nil : $voiceOverTarget)
        // Its buttons hide by name while it rests (`askComposerRests`).
        .environment(\.askComposerRests, rests)
        #if os(iOS) || os(visionOS)
        // A hardware Return asks this window's field whether an input
        // method is composing, and on iOS the chevron puts the keyboard
        // away here, as the screen's own ways out do
        // (`AskScreen.putKeyboardAway()`).
        .environment(\.askScreenWindow, window)
        #endif
        // Resting in the slot: no height, so the bar adds nothing to the
        // inset the slot already takes, and nothing to see or touch.
        // Aligned to its top, so it hangs from the bar's edge behind the
        // face, and rises from there.
        //
        // Opaque at once behind the face, before the keyboard brings it up,
        // whatever the focus moves with it
        // (`AskComposerRaise.appearsAtOnce`). On the opacity alone: with a
        // keyboard already up, the bar rises on that same change.
        .transaction { [appearsAtOnce = raise.appearsAtOnce] transaction in
            if appearsAtOnce { transaction.animation = nil }
        } body: { [isDrawn = raise.isDrawn(inSlot: restsInSlot)] in
            $0.opacity(isDrawn ? 1 : 0)
        }
        .frame(height: rests ? 0 : nil, alignment: .top)
        // **Not out of touch while the field has focus.** Hit testing off
        // turns the text view's `isUserInteractionEnabled` off, and UIKit,
        // finding it first responder, resigns it and marks it to become
        // first responder again when it can. The composer goes to rest in
        // the keyboard's hide, which arrives while the field is still
        // resigning, so every way the keyboard left marked the field, and
        // the next time the Ask tab came back UIKit put it back in the
        // field: the keyboard came up over the tab bar on its own. Traced
        // in lldb on the demo on the iOS 27.0 simulator, through
        // `-[UIView _promoteSelfOrDescendantToFirstResponderIfNecessary]`
        // as the tab bar controller put the tab's view back. Keyed on
        // focus too, hit testing goes once the field has resigned.
        .allowsHitTesting(!rests || isFocused)
        // By name both ways, not `askAccessibilityHidden`, whose new
        // identity at each flip would take the field's focus with it as
        // the composer rose. The buttons hide by name inside it
        // (`askComposerRests`).
        .accessibilityHidden(rests)
    }

    /// What an image pasted into the composer's field does (`askPastesPhoto`):
    /// it waits for the next question as a photo the host's picker returns
    /// does, through `attachPhoto`, so its chip, its thumbnail over the
    /// question and the model that reads it are a picked photo's. It has no
    /// label of the host's, so VoiceOver calls it "Photo attached" and the
    /// model is told only that a photo is attached, as for any photo a host
    /// labels with nothing; and it is kept nowhere. Nil for a domain that
    /// takes no photos, whose field pastes as it always has.
    private var pastedPhoto: ((CGImage) -> Void)? {
        guard store.domain.acceptsPhotoAttachments else { return nil }
        return { image in store.attachPhoto(image, label: "") }
    }
}

#endif
