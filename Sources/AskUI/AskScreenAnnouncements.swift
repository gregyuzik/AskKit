#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import SwiftUI

/// What VoiceOver hears as the thread and what stands over it change: how each
/// question ended, the quota's banner, the notice over a chat that couldn't be
/// read, a photo that came to wait, and what came of a proposal. Each line once
/// for the app, however many screens show the store (`AskSpeechLedger`).
struct AskScreenAnnouncements<Domain: AskDomain>: ViewModifier {
    let store: AskConversationStore<Domain>

    func body(content: Content) -> some View {
        content
            // Keyed on which turn ended, not on what the line says: two grounded
            // answers in a row produce the same string, and `onChange` on the
            // string alone would announce the first and go silent for the second.
            // House rule 8 wants every terminal state spoken. The line is
            // `AskAnnouncement`'s for the turn the store says ended, looked up by
            // its id rather than taken from `turns.last`.
            //
            // **Once for the app, and not over a line VoiceOver is reading**
            // (`AskSpeechLedger`): a failure, or a card that is the whole answer,
            // a beat later, and only if its line hasn't claimed it as VoiceOver's
            // focus landed there from the wait row, and every other ending a
            // main-actor turn later
            // (`AskUnclaimedEnding`). A second window's screen finds it claimed.
            .onChange(of: store.lastTerminalTurn) { _, ended in
                guard let ended, let turn = store.turns.first(where: { $0.id == ended }),
                      let line = AskAnnouncement.terminal(for: turn) else { return }
                let shown = store.shown(ended)
                Task { @MainActor in
                    await AskUnclaimedEnding.speak(
                        .ending(ended), after: AskUnclaimedEnding.wait(before: turn),
                        // Left and opened again within the beat, its chat has
                        // the turn, whose ending is over.
                        stands: { store.stillShows(shown) },
                        // `.high`, and an `AttributedString` because that is the
                        // only shape the priority can ride on. At default priority
                        // VoiceOver speaks the refocused send button over this —
                        // the announcement house rule 8 asks for, lost to the
                        // focus change that follows it.
                        announce: { AskSpeech.announce(line, priority: .high) }
                    )
                }
            }
            // **The quota banner says its line once as it arrives**, at low
            // priority, so a reader who can't see it learns when Private Cloud
            // Compute comes back without having to come across the banner. It
            // arrives with the failure it explains, whose own line the ending
            // speaks at high priority; this one adds the reset. Once for the app
            // however many screens show it, and again only once the banner has
            // gone, with the reset or the chat, and a question has failed on the
            // quota again (`AskSpeechLedger`).
            .onChange(of: store.showsQuotaBanner, initial: true) { _, shows in
                guard AskSpeech.ledger.claim(.quotaReached, while: shows) else { return }
                AskSpeech.announce(AskQuotaBanner.line(resetDate: store.status.resetDate), priority: .low)
            }
            // And so does the banner over a first screen whose saved chat couldn't
            // be read: without it, a reader who can't see the banner finds their
            // chat gone and nothing to say why.
            .onChange(of: store.showsUnreadableThreadNotice, initial: true) { _, shows in
                guard AskSpeech.ledger.claim(.unreadableThread, while: shows) else { return }
                AskSpeech.announce(AskUnreadableThreadBanner.line, priority: .low)
            }
            // **A photo that comes to wait in the composer is said once**, picked,
            // pasted or put back by Edit & Resend: it lands over the field, where
            // the reader's focus isn't. At high priority, since a picker closing or
            // the field taking the focus is spoken at the same moment.
            .onChange(of: store.pendingPhoto?.id) { _, id in
                guard let id, AskSpeech.ledger.claim(.photoAttached(id)) else { return }
                AskSpeech.announce(AskPhotoChip.attached, priority: .high)
            }
            // **What came of a proposal the reader waited on is spoken once: by
            // the card, or here a beat later where the card's line didn't take
            // the focus.** A yes or a not now on the card moves VoiceOver's focus
            // to the line where the buttons were (`AskConfirmationCard`), and
            // focus landing reads that line, which is the line
            // `proposalAnnouncement` holds, and claims it. Announced at once as
            // well, the reader heard it twice, or the announcement cut into the
            // focus's reading of it; left to the card alone, a move that missed
            // left the reader never hearing whether their tap took
            // (`AskUnclaimedEnding`). A hand-off speaks nothing here as it
            // opens: what opened takes the focus, and is what the reader hears.
            // What came of it comes once that has gone. Nor does an outcome no
            // card waited on, a host's own control's, which the host speaks
            // from `proposalAnnouncement` itself. The system's Undo and Redo have no
            // control on the screen, so what came of one is spoken here.
            .onChange(
                of: AskUnclaimedEnding.ProposalWatch(
                    announcement: store.proposalAnnouncement, awaitedTurn: store.proposalOutcomeFocus
                )
            ) { old, new in
                guard let outcome = AskUnclaimedEnding.outcomeToSpeak(from: old, to: new) else { return }
                Task { @MainActor in
                    await AskUnclaimedEnding.speak(
                        .proposalOutcome(outcome.id), after: AskUnclaimedEnding.beat,
                        // Still on a card on the thread: New Chat, or another
                        // chat opening, takes the line away.
                        stands: { store.turns.contains { $0.proposalState.flatMap(AskAnnouncement.proposal) == outcome.line } },
                        // `.high`, as an ending is: the focus the line missed went
                        // somewhere VoiceOver is reading.
                        announce: { AskSpeech.announce(outcome.line, priority: .high) }
                    )
                }
            }
    }
}

#endif
