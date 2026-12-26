#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
public import SwiftUI

/// The "Jump to Latest" pill: a glass capsule offering to take the reader
/// back to the newest text when it is out of view. `AskScreen` decides when
/// it shows.
public struct AskJumpToLatestPill: View {
    private let action: () -> Void

    /// Creates the pill.
    ///
    /// - Parameter action: What a tap does, such as scrolling the thread to
    ///   its end.
    public init(action: @escaping () -> Void) {
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            // A `Label` rather than a hand-built `HStack`: it hides the icon
            // from VoiceOver for free, which is what the arrow needs, since
            // the words beside it already say where the button goes.
            Label {
                Text("Jump to latest", bundle: #bundle, comment: "Button that scrolls the Ask thread down to the answer being written, shown when the reader has scrolled away from it.")
            } icon: {
                Image(systemName: "arrow.down")
            }
            .labelStyle(.titleAndIcon)
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 14)
            // A touch target, 60 pt on visionOS (`AskGrowth.touchTarget`).
            .frame(minHeight: AskGrowth.touchTarget)
            // A `.plain` button hit-tests its label's content, so without
            // this naming the capsule, the padding and the `minHeight` slack
            // around the words would be dead. `AskChipRow` says the rest.
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        // Lit in its capsule: on visionOS the glass under it is a fill that
        // answers no gaze (`askGlass`).
        .askHoverEffect(in: .capsule)
        .askGlass(.interactive, in: .capsule)
        .accessibilityIdentifier(AskAccessibility.jumpToLatest)
    }
}

/// The pill over the foot of the screen, as it comes and goes
/// (`AskScreen.conversation`).
///
/// In a glass group of its own, which outlives the pill, so the pill's glass
/// materializes as it comes and goes (`askGlassTransition`).
///
/// **Animated on whether it shows, in here alone.** It flips on the follow's
/// reading of a scroll, in an update with no animation of its own, and past
/// the Stage's `.animation`: in a screen recording it came and went between one
/// frame and the next, so the glass had no transaction to materialize in.
/// Animated here, recorded on an iPhone 18 Pro simulator, it materialized over
/// six frames and went over five, after a drag and after a tap. The animation
/// reaches the pill and nothing under it, so no frame of the thread or the
/// composer moves with it (house rule 4).
struct AskJumpPill<Domain: AskDomain>: View {
    let store: AskConversationStore<Domain>
    let follow: AskScrollFollow
    let raise: AskComposerRaise
    /// Whether the host rests the composer in its tab bar's slot.
    let restsInSlot: Bool
    let reduceMotion: Bool
    /// Takes the thread to its end.
    let onJump: () -> Void

    var body: some View {
        AskGlassGroup {
            if shows {
                AskJumpToLatestPill {
                    follow.jumped()
                    onJump()
                }
                // Measured, not a constant: the field grows to four lines
                // (`.lineLimit(1...4)` at `.font(.body)`), and a padding tuned
                // to one line lands the pill's glass capsule on the composer's
                // under a multi-line draft or a large text size.
                .padding(.bottom, raise.barHeight(inSlot: restsInSlot, photoWaits: store.pendingPhoto != nil) + 12)
                .askGlassTransition(reduceMotion: reduceMotion)
            }
        }
        .animation(reduceMotion ? .none : AskStage.animation, value: shows)
    }

    /// When the follow says so, on the thread alone. After New Chat from a
    /// thread scrolled up a screen, the pill would float over the first screen
    /// as a button that does nothing, for VoiceOver too.
    private var shows: Bool {
        if case .thread = store.stage.phase { return follow.showsJumpPill }
        return false
    }
}

#endif
