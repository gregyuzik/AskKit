#if os(iOS) || os(macOS) || os(visionOS)

import AskActions
import AskCore
import SwiftUI

/// The list of what the chat can do, over the screen, and what follows once it
/// has gone.
///
/// The form of an action chosen in the thread comes up here too, on its own
/// (`AskAnswer.form`), over the chat's question for what it still needs: a
/// reader who closes the form can answer that.
///
/// **What an action opens, opens then**: two sheets can't be up at once, and a
/// page pushed under a sheet comes and goes unseen. For any other the card is
/// what the reader has next, and VoiceOver's focus goes to it.
///
/// **It closes the sheet by its binding**, and not from inside by the
/// environment's `dismiss`, which "has no effect on a view that isn't currently
/// presented" (`EnvironmentValues.dismiss`): the content that went on to a card
/// can have been built again before the card is there. For the same reason the
/// reader has left once the sheet is closed or the screen under it goes, never
/// as the content does.
struct AskActionsPresentation<Domain: AskDomain>: ViewModifier {
    let store: AskConversationStore<Domain>
    @Binding var isPresented: Bool
    /// The turn an action chosen in the thread comes to, until it has ended.
    @Binding var chosenTurn: UUID?
    @Binding var voiceOverTarget: AskVoiceOverTarget?

    /// The reader's visit to the list, a new one each time it opens.
    @State private var visit = AskActionsVisit()
    /// The turn with the card the list ended in, until the sheet has gone.
    @State private var chosen: AskTurn<Domain.Row>?
    @Environment(\.askDraftOpener) private var opener
    @Environment(\.undoManager) private var undoManager

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented, onDismiss: sheetHasGone) {
                AskActionsSheet(store: store, opens: opener != nil, visit: visit) {
                    chosen = store.turns.last
                    isPresented = false
                }
            }
            .onChange(of: isPresented) {
                if !isPresented, chosen == nil { visit.leave() }
            }
            .onChange(of: store.lastTerminalTurn) { _, ended in
                guard let ended, ended == chosenTurn else { return }
                chosenTurn = nil
                openTheForm()
            }
            .onDisappear { visit.leave() }
    }

    private func openTheForm() {
        guard !isPresented, let request = store.turns.last?.answer?.form,
              let action = store.domain.chatActions?.holding(request.action)[request.action],
              opener != nil || !action.needsApp else { return }
        visit = AskActionsVisit(on: store.form(for: action, saying: request))
        isPresented = true
    }

    private func sheetHasGone() {
        visit.leave()
        visit = AskActionsVisit()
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
