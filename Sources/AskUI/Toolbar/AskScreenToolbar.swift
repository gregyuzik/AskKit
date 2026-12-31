#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI

/// The screen's items in the navigation bar, or the window's toolbar on the
/// Mac.
///
/// **New Chat always, Done while the keyboard is up, and the subtitle is
/// what pays for the second one.**
///
/// Done costs the title its center unless the subtitle is short: a
/// navigation bar centers a title *stack* only while the subtitle clears
/// the items on both sides. A caption such as "Answering with Private Cloud
/// Compute" is 213 pt against 361 pt of usable bar on an iPhone 17 Pro, a
/// budget of one narrow item on one side. The caption is the tier's name
/// alone (`AskTierCaption` says why), 128 pt, and two items fit on either
/// side of it. **That is a measurement, not an inference**: driven on an
/// iPhone 17 Pro with the keyboard up, both items present and the caption
/// forced to its longest string, the title's center sits within a point of
/// the screen's. Measure again before widening the caption: the words and
/// the item are the same budget.
///
/// **Done is a symbol as well as a word**: the composer's own
/// `keyboard.chevron.compact.down`. iPhone Duo moves the bars into a strip
/// down the side of the display, and a title-only item never goes there,
/// so with the keyboard up on the Duo's outer display the word alone would
/// move into the overflow menu at best. A bar along the top shows the
/// symbol too, so there the glyph stands where the word would, and "Done"
/// is what VoiceOver and the overflow menu call it. The glyph is narrower
/// than the word, which the title's centering can only gain from.
///
/// Why not the keyboard's own toolbar (`placement: .keyboard`):
/// ARCHITECTURE.md, Rejected designs.
///
/// Done isn't the only way out, and isn't what makes the keyboard tolerable: a
/// turn starting drops focus (see `AskScreen`'s `onChange(of:
/// store.isThinking)`), so no answer is read behind one. It is the bar's share
/// of the same job, and the one for a reader with a half-typed draft they don't
/// want to send: the composer's circle is a chevron only while the field is
/// empty, so with text in it Done is the control that says the keyboard can go.
///
/// iOS only. The Mac has no software keyboard to dismiss, and on visionOS
/// the leading placement is already taken: `AskTierCaption` puts the tier
/// there, because an ornament has no subtitle to put it in.
struct AskScreenToolbar: ToolbarContent {
    /// Whether there is a chat to end.
    let hasTurns: Bool
    /// Whether the composer has the focus (`AskScreen.showsDoneItem`).
    let isTyping: Bool
    /// Whether the History item is there (`AskHistoryItem.shows`).
    let showsHistory: Bool
    /// Whether the app has a list of what the chat can do.
    let showsActions: Bool
    let onDone: () -> Void
    let onHistory: () -> Void
    let onActions: () -> Void
    let onNewChat: () -> Void

    var body: some ToolbarContent {
        #if os(iOS)
        if isTyping {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: onDone) {
                    Label {
                        Text("Done", bundle: #bundle, comment: "Navigation bar button that puts the keyboard away while the reader is typing an Ask question. Apple's own term for this button in each language.")
                    } icon: {
                        Image(systemName: "keyboard.chevron.compact.down")
                    }
                }
                // Monochrome for the reason `AskNewChatButton` gives.
                .symbolRenderingMode(.monochrome)
                .accessibilityIdentifier(AskAccessibility.done)
            }
            // The last of the screen's items to go into the overflow menu when
            // the bar runs out of room, as iPhone Duo's bar strip does with the
            // keyboard up on its outer display turned: it is how the keyboard
            // goes away, and it shows only while the keyboard is up.
            .visibilityPriority(.high)
        } else if showsActions {
            // Where Done comes while the reader types, so the title has two
            // items on one side and one on the other either way, the width it
            // was measured with above.
            ToolbarItem(placement: .topBarLeading) { AskActionsButton(action: onActions) }
        }
        #endif
        // SDK 27 moves toolbar overflow into a trailing menu, and AskUI adds
        // items to a bar it doesn't own, beside the tier caption and whatever
        // the host puts there. New Chat is the only way to end a conversation,
        // so it is never the item that moves into the overflow menu: pinned
        // where the platform has a pin (`.topBarPinnedTrailing`, iOS and
        // visionOS alone), and on the Mac, which has none, the item the
        // overflow menu takes last.
        //
        // The priority is the Mac's alone: `ToolbarItemVisibilityPriority.high`
        // is unavailable on visionOS, and outside a platform gate it fails the
        // visionOS build, which the push gate builds.
        #if os(macOS)
        ToolbarItem(placement: .primaryAction) { AskNewChatButton(isEnabled: hasTurns, action: onNewChat) }
            .visibilityPriority(.high)
        #else
        ToolbarItem(placement: .topBarPinnedTrailing) { AskNewChatButton(isEnabled: hasTurns, action: onNewChat) }
        #endif
        // Beside New Chat, at the default priority: when the bar runs out of
        // room, this is the item that moves into the overflow menu. New Chat is
        // the only way to end a chat; the list is a way back, and it can wait
        // one more tap.
        //
        // Not while the chats are on screen in the pane beside iPhone Duo's
        // fold, and not while the reader types with the bars in its strip,
        // where the keyboard's predictive bar covers the item
        // (`AskHistoryItem`). It goes and comes back with Done, on the same
        // animated flip.
        if showsHistory {
            ToolbarItem(placement: .primaryAction) {
                AskHistoryButton(action: onHistory)
            }
        }
        // visionOS has the tier at the leading edge, and the Mac's toolbar the
        // window's title.
        #if !os(iOS)
        if showsActions {
            ToolbarItem(placement: .primaryAction) { AskActionsButton(action: onActions) }
        }
        #endif
    }
}

#endif
