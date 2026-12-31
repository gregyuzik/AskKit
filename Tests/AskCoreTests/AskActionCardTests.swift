import AskActions
import Foundation
import Testing

@testable import AskCore

/// An action on a card: offered, confirmed and undone through its list.
@Suite(.hangBackstop) struct AskActionCardTests {
    /// A shelf of one book.
    @MainActor private final class Shelf {
        var borrower: String?
        var isClosed = false

        nonisolated var lend: AskAction<(String, String), AskRewrite<String?>> {
            AskAction(
                id: "lend", title: "Mark as Lent", detail: "It stays with your books.", systemImage: "book.closed",
                needs: .all(.thing("book"), .text("borrower")),
                summary: { _, borrower in "Lend Dune to \(borrower)" },
                refusal: { @MainActor [self] _ in isClosed ? "The shelf is closed." : nil },
                change: { @MainActor [self] _, borrower in
                    defer { self.borrower = borrower }
                    return .changed("Lent.", undo: AskRewrite(before: self.borrower, after: borrower))
                },
                undo: { @MainActor [self] (loan: AskRewrite<String?>) in loan.putBack(over: borrower) { borrower = $0 } }
            )
        }

        nonisolated var review: AskAction<String, AskRewrite<String?>> {
            AskAction(
                id: "review", title: "Write a Review", systemImage: "square.and.pencil", needs: .thing("book"), opens: .sheet,
                undo: { (_: AskRewrite<String?>) in .undone })
        }

        nonisolated var actions: AskActionList { AskActionList { lend; review } }
    }

    private let shelf = Shelf()

    /// As a chat's file keeps it.
    private func kept(_ proposal: AskProposal) throws -> AskProposal {
        try JSONDecoder().decode(AskProposal.self, from: JSONEncoder().encode(proposal))
    }

    @Test func aCardIsAnActionsOwnWords() async throws {
        let card = try await shelf.actions.proposal(for: shelf.lend.request("dune", "Ana"))
        #expect(card.kind == .perform)
        #expect(card.title == "Lend Dune to Ana")
        #expect(card.detail == "It stays with your books.")
        #expect(card.actionLabel == "Mark as Lent")
        #expect(card.systemImage == "book.closed")
        #expect(shelf.borrower == nil)
    }

    @Test func aSavedCardIsCarriedOutAndUndone() async throws {
        let card = try kept(await shelf.actions.proposal(for: shelf.lend.request("dune", "Ana")))
        let performed = try await shelf.actions.perform(card)
        #expect(performed.line == "Lent.")
        #expect(shelf.borrower == "Ana")
        // The undo is kept with the turn as its bytes.
        let restored = AskPerformed(performed.line, encodedUndo: performed.encodedUndo)
        #expect(try await shelf.actions.undo(restored, of: card) == nil)
        #expect(shelf.borrower == nil)
        await #expect(throws: AskProposalFailure(line: AskUndoOutcome.changedSince.line)) {
            try await shelf.actions.undo(restored, of: card)
        }
    }

    @Test func aCardForWhatAScreenOpensHandsOff() async throws {
        let card = try kept(await shelf.actions.proposal(for: shelf.review.request("dune")))
        #expect(card.kind == .handOff)
        #expect(card.title == "Write a Review")
        let request = try #require(card.payload(as: AskActionRequest.self))
        #expect(shelf.review.input(of: request) == "dune")
        #expect(shelf.lend.input(of: request) == nil)
        // What the sheet reports, and its Undo.
        let performed = AskPerformed(shelf.review.done("Saved.", undo: AskRewrite(before: nil, after: "Good.")))
        #expect(performed.line == "Saved.")
        #expect(try await shelf.actions.undo(performed, of: card) == nil)
        #expect(!AskPerformed(AskActionDone("Seen.")).hasUndo)
    }

    /// Refused as it is offered, and refused as it is confirmed where it was
    /// offered before.
    @Test func whatCantBeDoneNowSaysWhy() async throws {
        let card = try await shelf.actions.proposal(for: shelf.lend.request("dune", "Ana"))
        shelf.isClosed = true
        let refused = await #expect(throws: AskActionFailure.self) {
            try await shelf.actions.proposal(for: shelf.lend.request("dune", "Ana"))
        }
        #expect(refused?.line == "The shelf is closed.")
        await #expect(throws: AskProposalFailure(line: "The shelf is closed.")) { try await shelf.actions.perform(card) }
    }

    /// An app has other cards, and one of theirs is never an action's.
    @Test func anotherKindOfCardIsNotAnActions() async throws {
        let setting = try AskProposal(title: "Daily Pick", actionLabel: "Turn On", payload: AskSettingRequest(setting: "lend", on: true))
        await #expect(throws: AskProposalFailure()) { try await shelf.actions.perform(setting) }
        await #expect(throws: AskProposalFailure()) {
            try await shelf.actions.undo(AskPerformed("Lent.", undo: AskRewrite<String?>(before: nil, after: nil)), of: setting)
        }
        #expect(try await shelf.actions.proposal(for: shelf.lend.request("dune", "Ana")).payload(as: AskSettingRequest.self) == nil)
    }

    /// A card in a chat saved before the app had actions holds what that
    /// version wrote, which the app reads as the action's request.
    @Test func aCardSavedBeforeTheActionIsCarriedOutAndUndone() async throws {
        struct OldLoan: Codable { let lentTo: String }
        let card = try kept(AskProposal(title: "Lend Dune", actionLabel: "Lend", payload: OldLoan(lentTo: "Ana")))
        await #expect(throws: AskProposalFailure()) { try await shelf.actions.perform(card) }
        let request = shelf.lend.request("dune", try #require(card.payload(as: OldLoan.self)).lentTo)
        let performed = try await shelf.actions.perform(request)
        #expect(shelf.borrower == "Ana")
        #expect(try await shelf.actions.undo(performed, of: request) == nil)
        #expect(shelf.borrower == nil)
        await #expect(throws: AskProposalFailure()) { try await shelf.actions.undo(AskPerformed("Lent."), of: request) }
        shelf.isClosed = true
        await #expect(throws: AskProposalFailure(line: "The shelf is closed.")) { try await shelf.actions.perform(request) }
    }

    /// An action whose undo fits is one whose card has an Undo.
    @Test func aCardKeepsWhateverUndoAnActionDoes() {
        #expect(AskPerformed.maxUndoBytes == AskActionUndo.maxBytes)
        #expect(AskPerformed.maxUndoBytes < AskStoredFile.maxBytes, "And its file reads back.")
    }

    // MARK: A card from before its action changed

    /// Muting a service, as one version of the app has it. The next takes other
    /// lengths, and one after that has no such action.
    @MainActor private final class Muted {
        /// For how many seconds each is muted.
        var services: [String: Double] = [:]

        nonisolated func actions(_ length: AskNeed<Duration>) -> AskActionList { AskActionList { mute(length) } }

        nonisolated func mute(_ length: AskNeed<Duration>) -> AskAction<(String, Duration), AskRewrite<Double?>> {
            AskAction(
                id: "mute", title: "Mute", detail: "Its alerts wait.", systemImage: "bell.slash", needs: .all(.thing("service"), length),
                button: { "Mute for \($1.components.seconds / 3_600) Hours" }, consequence: { service, _ in "\(service)'s badge goes too." },
                change: { @MainActor [self] service, length in
                    let seconds = Double(length.components.seconds)
                    return .changed("Muted.", undo: AskRewrite(before: services.updateValue(seconds, forKey: service), after: seconds))
                },
                undo: { @MainActor [self] (mute: AskRewrite<Double?>) in
                    mute.putBack(over: services["mail"]) { services["mail"] = $0 }
                }
            )
        }
    }

    @Test func aCardsButtonAndWhatFollowsAreForWhatItOffers() async throws {
        let muted = Muted(), hours = AskNeed<Duration>.length("seconds", in: .seconds(3_600)...(.seconds(86_400)))
        let card = try await muted.actions(hours).proposal(for: muted.mute(hours).request("mail", .seconds(14_400)))
        #expect(card.title == "Mute" && card.actionLabel == "Mute for 4 Hours" && card.detail == "mail's badge goes too.")
    }

    /// A range narrowed or an option dropped since the card was offered: it is
    /// refused whole, changing nothing, and what it did before is still undone,
    /// since that rests on the action's id and its undo value alone.
    @Test(arguments: [
        AskNeed<Duration>.length("seconds", in: .seconds(60)...(.seconds(3_600))), .length("seconds", oneOf: [.seconds(3_600)]),
        .length("minutes", in: .seconds(60)...(.seconds(86_400)))
    ]) func aCardWhoseRequestNoLongerFitsDoesNothingAndIsStillUndone(now narrowed: AskNeed<Duration>) async throws {
        let muted = Muted(), before = AskNeed<Duration>.length("seconds", in: .seconds(60)...(.seconds(86_400)))
        let card = try kept(await muted.actions(before).proposal(for: muted.mute(before).request("mail", .seconds(14_400))))
        let done = try await muted.actions(before).perform(card)

        let newer = muted.actions(narrowed)
        #expect(try await newer.undo(done, of: card) == nil)
        #expect(muted.services.isEmpty)
        await #expect(throws: AskProposalFailure(line: "This app can no longer do that.")) { try await newer.perform(card) }
        #expect(muted.services.isEmpty)
        #expect(try muted.mute(narrowed).input(of: #require(card.payload(as: AskActionRequest.self))) == nil)

        // And one the app has dropped is neither done nor undone.
        await #expect(throws: AskProposalFailure(line: "This app can no longer do that.")) { try await AskActionList {}.perform(card) }
        await #expect(throws: AskProposalFailure(line: "This app can no longer do that.")) { try await AskActionList {}.undo(done, of: card) }
    }

    #if canImport(FoundationModels) && !os(tvOS)
    /// A tool offers an action in one call: on the turn's card, or, where it
    /// can't be done now, with the line that says why and no card.
    @Test func aToolOffersAnAction() async throws {
        let context = AskToolContext<AskNoRow>(
            collector: AskCollector(), relay: AskActivityRelay(), rowLimit: 12, tier: .onDevice, isConversation: true)
        shelf.isClosed = true
        #expect(await context.offer(shelf.lend.request("dune", "Ana"), from: shelf.actions) == "The shelf is closed.")
        #expect(await context.collector.turnProposal == nil)
        shelf.isClosed = false
        #expect(await context.offer(shelf.lend.request("dune", "Ana"), from: shelf.actions) == AskProposal.modelReceipt)
        #expect(await context.collector.turnProposal?.title == "Lend Dune to Ana")
        #expect(shelf.borrower == nil)
    }
    #endif
}
