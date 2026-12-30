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

    /// While what it opened is still open, neither: opening it again has a
    /// button of its own. Closed unfinished, or gone with the app, both.
    @Test func aHandOffThatIsOverOffersBothAgain() {
        func taps(_ phase: AskProposalPhase) -> AskConfirmationTaps {
            AskConfirmationTaps(phase: phase, kind: .handOff, hasDraftOpener: true)
        }
        for canOpenAgain in [true, false] {
            let open = AskProposalPhase.handingOff(canOpenAgain: canOpenAgain)
            #expect(!taps(open).confirms && !taps(open).declines && open.canOpenAgain == canOpenAgain)
        }
        for canRetry in [true, false] {
            for phase: AskProposalPhase in [.cancelled(canRetry: canRetry), .handOffUnknown(canRetry: canRetry)] {
                #expect(taps(phase).confirms == canRetry && taps(phase).declines == canRetry && !phase.canOpenAgain)
            }
        }
    }

    /// Opened is never done, closed is never a failure, and what the app quit
    /// with open is neither.
    @Test func aHandOffSaysWhereItStands() {
        func status(_ phase: AskProposalPhase) -> [String]? {
            AskConfirmationCard.status(for: phase).map { [$0.line, $0.systemImage] }
        }
        #expect(status(.handingOff(canOpenAgain: true)) == status(.handedOff(nil)))
        #expect(status(.handedOff(nil))?.first == "Opened in the app")
        #expect(status(.cancelled(canRetry: true)) == status(.declined))
        #expect(status(.handOffUnknown(canRetry: true)) == status(.outcomeUnknown))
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
        for phase: AskProposalPhase in [.awaiting, .performing] {
            #expect(AskConfirmationCard.status(for: phase) == nil, "\(phase)")
        }
    }

    /// **An undone card says so with a mark of its own**, and while an undo or
    /// a redo runs it still says what stood before the tap.
    @Test func aCardSaysWhatStandsThroughAnUndoAndARedo() throws {
        func status(_ phase: AskProposalPhase) throws -> [String] {
            let status = try #require(AskConfirmationCard.status(for: phase), "\(phase)")
            return [status.line, status.systemImage]
        }
        let done = try status(.done("Lent."))
        let undone = try status(.undone("Back."))
        #expect(done.first == "Lent." && undone.first == "Back.")
        #expect(done.last != undone.last)
        #expect(try status(.undoing("Lent.")) == done)
        #expect(try status(.undoFailed(nil, done: "Lent.")) == done)
        #expect(try status(.undoUnknown("Lent.")) == done)
        #expect(try status(.redoing("Back.")) == undone)
        #expect(try status(.redoFailed(nil, undone: "Back.")) == undone)
        // A host with no line of its own.
        #expect(try status(.undone(nil)).first == "Undone")
    }

    /// Why an undo or a redo came to nothing is said under what still stands,
    /// in the host's words where it had some, and nothing is said there else.
    @Test func whatCameToNothingIsSaidUnderWhatStands() {
        #expect(AskConfirmationCard.note(for: .undoFailed("Changed since.", done: nil))?.line == "Changed since.")
        #expect(AskConfirmationCard.note(for: .undoFailed(nil, done: nil))?.line == "Couldn’t undo that")
        #expect(AskConfirmationCard.note(for: .undoUnknown(nil))?.line == "Can’t tell whether this was undone")
        #expect(AskConfirmationCard.note(for: .redoFailed("It's gone.", undone: nil))?.line == "It's gone.")
        #expect(AskConfirmationCard.note(for: .redoFailed(nil, undone: nil)) != nil)
        for phase: AskProposalPhase in [
            .awaiting, .performing, .done(nil), .undoing(nil), .undone(nil), .redoing(nil), .outcomeUnknown
        ] {
            #expect(AskConfirmationCard.note(for: phase) == nil, "\(phase)")
        }
    }

    /// Once the card has done it, Undo is the one button: the action and Not
    /// Now take no tap in any phase of an undo.
    @Test func anUndoLeavesTheOfferAnswered() {
        for phase: AskProposalPhase in [
            .undoing(nil), .undone(nil), .undoFailed(nil, done: nil), .undoUnknown(nil),
            .redoing(nil), .redoFailed(nil, undone: nil)
        ] {
            let taps = AskConfirmationTaps(phase: phase, kind: .perform, hasDraftOpener: true)
            #expect(!taps.confirms && !taps.declines, "\(phase)")
        }
    }
}

#endif
