#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import SwiftUI
import Testing

@testable import AskUI

/// What takes VoiceOver's focus on the first screen after New Chat
/// (`AskVoiceOverTarget.headline`).
@Suite(.hangBackstop) struct AskFirstScreenFocusTests {
    /// **The reason, where Ask can't serve.** The field, which took the focus
    /// there, is disabled on that screen unless the app answers without a
    /// model: the reader heard a dimmed field, and not why. The nothing-to-ask
    /// screen may have no words, and leaves it to the field.
    @Test func theScreenThatCantServeOpensOnItsReason() {
        typealias Screen = AskFirstScreen<EmptyView>
        #expect(Screen.opensOnWords(.ready))
        #expect(Screen.opensOnWords(.cannotServe(.deviceNotEligible)))
        #expect(!Screen.opensOnWords(.nothingToAskAbout))
        #expect(!Screen.opensOnWords(.thread))
    }
}

#endif
