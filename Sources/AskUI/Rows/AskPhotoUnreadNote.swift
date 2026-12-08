#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
public import SwiftUI

/// The line under a question asked with a photo when the answer read only its
/// words: the app answered without a model, or a turn read back says its
/// answer didn't see the photo (`AskTurn.answeredWithoutPhoto`).
///
/// **Under the question and trailing, with it.** It says something about what
/// the reader sent, the way Messages says a message wasn't delivered, so it
/// sits with the bubble rather than with the answer. It appears no later than
/// the answer does, so nothing under it moves when it arrives.
///
/// **It says what the answer read, never whether the photo was sent**: the
/// reader sent it either way.
struct AskPhotoUnreadNote: View {
    var body: some View {
        HStack {
            Spacer(minLength: 48)
            Text("This answer read your words only.", bundle: #bundle, comment: "Note under a question the reader asked with a photo, when what answered did not see the photo: the app answering on its own, without a model.")
                .font(.caption)
                .askDeemphasizedText()
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AskAccessibility.photoUnread)
    }
}

#endif
