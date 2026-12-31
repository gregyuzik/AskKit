#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import SwiftUI

/// The actions a request was offered as, under the question that asks which of
/// them it was for (`AskAnswer.choices`), and a last row that it was none.
///
/// **A row each, best first**, and not a bank that wraps: there are at most
/// three, and the first is the likeliest. The look is that of the chips every
/// other question of the app's is answered by (`AskChipRow`), with the action's
/// own symbol.
///
/// Choosing one does nothing yet: it comes to a card or a form like any order.
/// Once the chat has moved on the actions stay to be read, since nothing the
/// thread has shown is taken back, and the last row goes, as a card's buttons
/// do.
struct AskActionChoices: View {
    let choices: [AskActionChoice]
    /// Whether one can still be chosen (`AskConversationStore.takesAChoice`).
    let takesATap: Bool
    /// The geometry a chosen row shares with the question it becomes.
    let morph: Namespace.ID
    let onChoose: (AskActionChoice) -> Void
    let onNone: () -> Void

    @Namespace private var glass

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // By their words, which tell each from the others
            // (`AskOrderDesk.question(offering:)`).
            ForEach(choices.enumerated(), id: \.element.title) { place, choice in
                if takesATap {
                    row(choice.title, systemImage: choice.systemImage, place: place) { onChoose(choice) }
                        .askChipMorph(choice.title, in: morph)
                        .accessibilityHint(Text("Nothing changes until you confirm.", bundle: #bundle, comment: "VoiceOver hint on one of up to three actions under “Did you mean one of these?” in Ask, such as “Mark as Lent: Dune”. Choosing it puts up a card to confirm, or a form to fill in first."))
                        .accessibilityIdentifier(AskAccessibility.choice)
                } else {
                    Label {
                        AskDirectedText(choice.title)
                    } icon: {
                        Image(systemName: choice.systemImage)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AskAccessibility.choice)
                }
            }
            if takesATap {
                row(AskOrderLines.none(of: choices.count), systemImage: "text.bubble", place: choices.count, perform: onNone)
                    .accessibilityHint(Text("Answers what you wrote in the chat instead", bundle: #bundle, comment: "VoiceOver hint on the last row under “Did you mean one of these?” in Ask, which says “None of these” or “Not this one”: the chat then answers what the reader wrote, as it answers any question."))
                    .accessibilityIdentifier(AskAccessibility.noChoice)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AskAccessibility.choices)
    }

    private func row(_ words: String, systemImage: String, place: Int, perform: @escaping () -> Void) -> some View {
        AskSymbolChip(
            systemImage: systemImage, position: place, surface: .fill, id: words, namespace: glass, perform: perform
        ) {
            AskDirectedText(words)
        }
    }
}

#endif
