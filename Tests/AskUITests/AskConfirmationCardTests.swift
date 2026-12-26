#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Testing

@testable import AskUI

/// Which of the card's two buttons take a tap: the action, and Not Now.
@Suite(.hangBackstop) struct AskConfirmationCardTests {
    /// **Not Now does not depend on the host.** A hand-off in a host that
    /// wired no editor has nowhere to go, so its action is off. Switched off
    /// with it, Not Now would leave the card under the answer with nothing the
    /// reader could tap, not even to say no.
    @Test func aHandOffWithNowhereToGoCanStillBeDeclined() {
        let taps = AskConfirmationTaps(phase: .awaiting, kind: .handOff, hasDraftOpener: false)
        #expect(!taps.confirms)
        #expect(taps.declines)
    }

    @Test func aHandOffWithAnEditorAndAPerformOfferBoth() {
        let handOff = AskConfirmationTaps(phase: .awaiting, kind: .handOff, hasDraftOpener: true)
        #expect(handOff.confirms && handOff.declines)
        // A perform always has the domain to go to, wired opener or not.
        let perform = AskConfirmationTaps(phase: .awaiting, kind: .perform, hasDraftOpener: false)
        #expect(perform.confirms && perform.declines)
    }

    /// A failure that offers the action again offers Not Now with it, and a
    /// hand-off with nowhere to go still offers only Not Now.
    @Test func aFailureThatOffersTheActionAgainOffersNotNowWithIt() {
        let perform = AskConfirmationTaps(phase: .failed(nil, canRetry: true), kind: .perform, hasDraftOpener: false)
        #expect(perform.confirms && perform.declines)
        let handOff = AskConfirmationTaps(phase: .failed(nil, canRetry: true), kind: .handOff, hasDraftOpener: false)
        #expect(!handOff.confirms)
        #expect(handOff.declines)
    }

    /// A host's editor, counting what it is asked to open.
    @MainActor private final class Editor: AskDraftRouter {
        private(set) var opened: [AskProposal] = []
        func open(_ proposal: AskProposal) { opened.append(proposal) }
    }

    /// **The editor opens for the tap the turn took, and only for it.** A
    /// second tap can land before the buttons have gone, and a host that
    /// pushes its editor, or gives it a window, would open two.
    @Test @MainActor func aHandOffTappedTwiceOpensTheEditorOnce() async throws {
        let add = AskProposal(kind: .handOff, title: "Add Kind of Blue", actionLabel: "Add")
        let store = makeStore(asker: ScriptedAsker(.init(events: [
            .tier(.privateCloud), .answer(AskAnswer(text: "Not in your library.", proposal: add))
        ])))
        store.ask("Add Kind of Blue")
        await settle(store)
        let turn = try #require(store.turns.last)
        let editor = Editor()
        for _ in 0..<2 {
            AskConfirmationCard.handOff(add, to: AskDraftOpenAction(editor)) { store.takeHandOff(turn) }
        }
        #expect(editor.opened == [add])
        #expect(store.proposalPhase(for: turn) == .handedOff(nil))
    }

    /// While the app carries it out, neither: the store ignores a decline
    /// then too (`AskConversationStore.declineProposal`).
    @Test func nothingTakesATapWhileTheAppCarriesItOut() {
        let taps = AskConfirmationTaps(phase: .performing, kind: .perform, hasDraftOpener: false)
        #expect(!taps.confirms)
        #expect(!taps.declines)
    }

    /// **A yes whose outcome nobody knows says so**, in place of the buttons:
    /// even switched off one reads as something still to do, and none of the
    /// other lines is true of it.
    @Test func aCardWhoseOutcomeIsUnknownSaysSoAndTakesNoTap() throws {
        #expect(!AskProposalPhase.outcomeUnknown.takesATap)
        let line = try #require(AskConfirmationCard.status(for: .outcomeUnknown)).line
        #expect(line == "Can’t tell whether this was done")
        let said: [AskProposalPhase] = [
            .done(nil), .handedOff(nil), .declined, .notDone, .failed(nil, canRetry: false)
        ]
        #expect(!said.contains { AskConfirmationCard.status(for: $0)?.line == line })
        let taps = AskConfirmationTaps(phase: .outcomeUnknown, kind: .perform, hasDraftOpener: true)
        #expect(!taps.confirms && !taps.declines)
        // A phase with no line keeps its buttons.
        for phase: AskProposalPhase in [.awaiting, .performing, .failed(nil, canRetry: true)] {
            #expect(AskConfirmationCard.status(for: phase) == nil, "\(phase)")
        }
    }
}

#endif
