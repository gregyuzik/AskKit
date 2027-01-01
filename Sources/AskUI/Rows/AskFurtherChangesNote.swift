#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import SwiftUI

/// The note under a turn whose request asked for more changes than its own
/// (`AskTurn.further`): those that were left out, and those still to come where
/// the turn waits for an answer.
///
/// **While a card waits, the line over it says both** (`AskProposalLine`), ahead
/// of the button, so that a reader knows that a yes is to the one change. Once
/// the card is answered what was to come comes, and says itself. What was left
/// out stays said, here, as long as the turn is on the thread: a chat opened
/// again has it too.
struct AskFurtherChangesNote: View {
    let words: String

    var body: some View {
        AskDirectedText(words)
            .font(.caption)
            .askDeemphasizedText()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(AskAccessibility.furtherChanges)
    }

    /// What the note under `turn` says, or nil where there is nothing to say, or
    /// the line over its card says it.
    nonisolated static func words<Row: AskRow>(under turn: AskTurn<Row>, showsProposalLine: Bool) -> String? {
        guard turn.isComplete, !showsProposalLine else { return nil }
        let waits = turn.answer?.asksBack == true
        return lines(toCome: waits ? turn.toCome : [], leftOut: turn.leftOut)
    }

    /// What is said of the changes `toCome` and of those `leftOut`, each on a line
    /// of its own, or nil where there are none.
    nonisolated static func lines(toCome: [String], leftOut: [String]) -> String? {
        var lines: [String] = []
        if !toCome.isEmpty {
            lines.append(String(
                localized: "Still to come: \(AskOrderLines.quoted(toCome)).",
                bundle: #bundle,
                comment: "Line over a card in Ask, and under a question Ask asks back, when the reader asked for two or three changes in one message: Ask shows a card for the first, and the others follow one after another once they have answered it. The argument is one or two of the reader's own requests in quotation marks, such as “rate Emma five stars”. Word it so that it fits one as well as two."
            ))
        }
        if !leftOut.isEmpty {
            lines.append(String(
                localized: "Left out: \(AskOrderLines.quoted(leftOut)). Ask again for what you still want.",
                bundle: #bundle,
                comment: "Note in Ask when the reader asked for several changes in one message and some of them won't be shown: they asked for more than three, or wrote something else before all had come. Nothing was done for them. The argument is one or more of the reader's own requests in quotation marks, such as “rate Emma five stars”. Word it so that it fits one as well as several."
            ))
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

#endif
