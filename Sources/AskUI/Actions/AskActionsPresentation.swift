#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import SwiftUI

/// The list of what the chat can do, over the screen, and what follows once it
/// has gone.
///
/// **What an action opens, opens then**: two sheets can't be up at once, and a
/// page pushed under a sheet comes and goes unseen. For any other the card is
/// what the reader has next, and VoiceOver's focus goes to it.
struct AskActionsPresentation<Domain: AskDomain>: ViewModifier {
    let store: AskConversationStore<Domain>
    @Binding var isPresented: Bool
    @Binding var voiceOverTarget: AskVoiceOverTarget?

    /// The turn with the card the list ended in, until the sheet has gone.
    @State private var chosen: AskTurn<Domain.Row>?
    @Environment(\.askDraftOpener) private var opener
    @Environment(\.undoManager) private var undoManager

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented, onDismiss: sheetHasGone) {
            AskActionsSheet(store: store, opens: opener != nil) { chosen = $0 }
        }
    }

    private func sheetHasGone() {
        guard let turn = chosen else { return }
        chosen = nil
        if turn.answer?.proposal?.kind == .handOff, let opener {
            store.openProposal(turn, with: opener, again: false, awaitingTheOutcome: true, undoManager: undoManager)
        } else {
            voiceOverTarget = .newestTurn
        }
    }
}

#endif
