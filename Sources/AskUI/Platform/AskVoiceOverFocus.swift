#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI

/// Where `AskScreen` sends VoiceOver's focus after a tap that takes away the
/// element that had it: New Chat takes the thread, Jump to latest its own
/// pill, and Edit & Resend puts the reader back in the composer from a menu
/// that closes.
///
/// **A request the element takes as it can, not a focus set from the
/// screen.** The element is often not on screen yet when the reader taps (the
/// first screen comes in as the thread goes), and a focus set on an element
/// that isn't in the accessibility tree goes nowhere. So the screen leaves the
/// request in its state, and the element it names takes it once it is there
/// and clears it, from a task as `AskThinkingRow` takes the wait row's focus.
/// Not watched under VoiceOver: no simulator runs it.
nonisolated enum AskVoiceOverTarget: Equatable {
    /// The first screen's headline, after New Chat or once "Don't suggest
    /// this" has taken its last starter, or the reason in its place on the
    /// screen that can't serve. The composer's field where the first screen
    /// draws neither: the one with nothing to ask about.
    case headline
    /// The composer's field, after Edit & Resend, a tap on the face in a
    /// host's slot, or the waiting photo taken out.
    case field
    /// What the thread's newest turn has to read (`AskWaitRowHandoff.landing`),
    /// after Jump to latest or once "Don't suggest this" has taken the last
    /// chip under it. The turn's row takes it, once the thread has built it.
    case newestTurn
}

extension EnvironmentValues {
    /// The screen's request for VoiceOver's focus (`AskVoiceOverTarget`),
    /// handed to the first screen and to the composer, as the thread is handed
    /// it by name (`AskThreadList`). Nil outside
    /// `AskScreen`, and on the composer while it rests in a host's slot,
    /// hidden from VoiceOver, until it comes up.
    @Entry var askVoiceOverTarget: Binding<AskVoiceOverTarget?>?
}

#endif
