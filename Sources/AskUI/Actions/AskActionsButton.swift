#if os(iOS) || os(macOS) || os(visionOS)

import SwiftUI

/// Everything the chat can do, in the bar: `AskScreen` offers it only for a
/// domain with actions to choose from (`AskDomain.chatActions`), on the first
/// screen and in a chat alike. Monochrome for the reason `AskNewChatButton`
/// gives.
struct AskActionsButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                AskActionLines.title
            } icon: {
                Image(systemName: AskActionLines.symbol)
            }
        }
        .symbolRenderingMode(.monochrome)
        .accessibilityHint(AskActionLines.hint)
        .accessibilityIdentifier(AskAccessibility.actions)
    }
}

#endif
