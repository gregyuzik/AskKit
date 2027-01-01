#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import SwiftUI

/// AskKit's words over a card that is the whole answer, while it waits for the
/// reader's yes: nothing has happened yet, and which button makes it happen. And
/// where their request asked for more than that, what comes after it.
///
/// **AskKit's and not the model's**, so it is true of every card in every
/// language, and the turn ends as the card goes up. It names the button and
/// never how to press it, since a reader may tap, click or look at it. Gone
/// with the reader's answer, when it is no longer so, and never saved: it
/// follows from the card.
struct AskProposalLine: View {
    /// What it says (`words(over:)`).
    let words: String
    /// Whether the line takes VoiceOver's focus now that it is there: the wait
    /// row had it as the turn ended (`AskWaitRowHandoff.card`).
    let takesFocus: Bool
    let onFocusTaken: () -> Void
    /// VoiceOver's focus has landed on the line, from the wait row or the
    /// reader's own swipe: VoiceOver reads it then, so the screen has nothing
    /// left to announce (`AskSpeechLedger`).
    let onLineFocused: () -> Void

    /// VoiceOver's focus on the line.
    @AccessibilityFocusState private var isFocused: Bool

    var body: some View {
        AskDirectedText(words)
            .font(.subheadline)
            // Whole at every text size: it is what says nothing has changed.
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityFocused($isFocused)
            .accessibilityIdentifier(AskAccessibility.proposalLine)
            // In a task, once the line is in the accessibility tree
            // (`AskThinkingRow` says why). Not watched under VoiceOver: no
            // simulator runs it.
            .task(id: takesFocus) {
                guard takesFocus else { return }
                isFocused = true
                onFocusTaken()
            }
            // The focus landing, not the ask (`AskFailureRow` says how that was
            // measured). A move that misses claims nothing, and the screen
            // says the line a beat later (`AskUnclaimedEnding`). The arrival
            // drawing the line clear at first is no reason to miss: SwiftUI
            // keeps what is at zero opacity in the accessibility tree.
            .onChange(of: isFocused) { _, focused in
                if focused { onLineFocused() }
            }
    }

    /// Whether the line shows over `answer`'s card, which is at `phase`: while
    /// it waits for the reader, under an answer with no words of its own. A
    /// chat saved before the card was the whole answer keeps its sentence, and
    /// so does an answer the app gave itself.
    nonisolated static func shows<Row: AskRow>(over answer: AskAnswer<Row>?, at phase: AskProposalPhase?) -> Bool {
        answer?.isCard == true && phase == .awaiting
    }

    /// What it says over the card of `turn`, or nil where it has none: what becomes
    /// of the card, and then of the other changes the request asked for. So
    /// VoiceOver says both as its focus lands there, ahead of the card.
    nonisolated static func words<Row: AskRow>(over turn: AskTurn<Row>) -> String? {
        guard let proposal = turn.answer?.proposal else { return nil }
        guard let further = AskFurtherChangesNote.lines(toCome: turn.toCome, leftOut: turn.leftOut) else { return words(for: proposal) }
        return waits(for: proposal) + "\n" + further
    }

    /// What it says over `proposal`, with nothing else known of its request.
    nonisolated static func words(for proposal: AskProposal) -> String {
        guard proposal.isFirstOfSeveral == true else { return waits(for: proposal) }
        let another = String(
            localized: "This card is for one change. To make another, ask again.",
            bundle: #bundle,
            comment: "Second line over the card under an Ask answer, when the reader asked for more than one change at once: the card offers only the first, and the reader can ask for the next one separately."
        )
        return waits(for: proposal) + "\n" + another
    }

    private nonisolated static func waits(for proposal: AskProposal) -> String {
        let button = proposal.actionLabel
        return switch proposal.kind {
        case .handOff:
            String(
                localized: "Choose “\(button)” to open this in the app. Nothing changes just by opening it.",
                bundle: #bundle,
                comment: "Line over the card under an Ask answer that offers to open something of the app's own, such as a form, the camera or a page of statistics, while the card waits for the reader. The argument is the label of the card's button, in the app's words, such as Add, Edit or Show. \"This\" is what the card offers. Choose, and not tap or click: the reader may be on iPhone, Mac or Apple Vision Pro."
            )
        case .perform:
            String(
                localized: "Nothing changes until you choose “\(button)”.",
                bundle: #bundle,
                comment: "Line over the card under an Ask answer that offers to change something, while the card waits for the reader. The argument is the label of the card's button, in the app's words, such as Turn On or Mark as Lent. Choose, and not tap or click: the reader may be on iPhone, Mac or Apple Vision Pro."
            )
        }
    }
}

#endif
