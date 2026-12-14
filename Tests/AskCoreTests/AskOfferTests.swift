#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import os
import Testing

@_spi(AskKitInternal) @testable import AskCore

/// `AskToolContext.offer(_:)`: the card recorded, or what the model is
/// told when it can't be, and the line each way out leaves in the log.
@Suite(.hangBackstop) struct AskOfferTests {

    /// A payload as a domain writes one.
    nonisolated struct Loan: Codable, Equatable, Sendable {
        var book: String
    }

    /// What a domain's own closure throws when it has nothing to offer.
    nonisolated struct NoSuchBook: Error {}

    private func context(_ collector: AskCollector<FakeRow> = AskCollector()) -> AskToolContext<FakeRow> {
        AskToolContext(collector: collector, relay: AskActivityRelay(), rowLimit: 12, tier: .onDevice, isConversation: true)
    }

    private nonisolated static func lend(_ title: String = "The Peregrine", kind: AskProposalKind = .perform) throws -> AskProposal {
        try AskProposal(kind: kind, title: "Mark \(title) as lent", actionLabel: "Mark as Lent", payload: Loan(book: title))
    }

    // MARK: - The card

    @Test func anOfferIsRecordedAndItsReceiptReturned() async throws {
        let context = context()
        let said = await context.offer { try Self.lend() }
        let card = try #require(await context.collector.turnProposal)
        #expect(card.title == "Mark The Peregrine as lent")
        #expect(card.payload(as: Loan.self) == Loan(book: "The Peregrine"))
        #expect(said == AskProposal.modelReceipt)
    }

    @Test func aHandOffSaysConfirmingOpensAForm() async {
        #expect(await context().offer { try Self.lend(kind: .handOff) } == AskProposal.handOffReceipt)
    }

    // MARK: - A turn that already holds a card

    /// One card to an answer: the first stands, and the second is told so in
    /// words the person asking can act on.
    @Test func aTurnThatAlreadyHoldsACardKeepsItAndSaysToAskAgain() async throws {
        let context = context()
        _ = await context.offer { try Self.lend() }
        let said = await context.offer { try Self.lend("Rumours") }
        #expect(said == Self.askAgain)
        #expect(await context.collector.turnProposal?.title == "Mark The Peregrine as lent")
        #expect(await context.collector.turnProposal?.isFirstOfSeveral == true)

        // The next turn has a card of its own to give.
        await context.collector.beginTurn()
        let again = await context.offer { try Self.lend("Rumours") }
        #expect(again == AskProposal.modelReceipt)
        #expect(await context.collector.turnProposal?.title == "Mark Rumours as lent")
        #expect(await context.collector.turnProposal?.isFirstOfSeveral == nil)
    }

    private static let askAgain = "This answer already offers something else, so please ask again for this one."

    /// The on-device model can call a tool again with the arguments it has
    /// just sent. That makes the same card, which is there already, so it is
    /// told what the first call was: "something else" would be untrue.
    @Test func theSameOfferAgainIsToldWhatTheFirstWas() async throws {
        let context = context()
        let first = await context.offer { try Self.lend() }
        let card = try #require(await context.collector.turnProposal)
        for _ in 0..<2 {
            let again = await context.offer { try Self.lend() }
            #expect(again == first)
        }
        #expect(await context.collector.turnProposal == card)
        #expect(card.isFirstOfSeveral == nil)
    }

    /// The same card is one whose every word is the same. Its payload may
    /// differ, as one that holds an id made for each call does, and equal
    /// values can encode their keys in another order.
    @Test func aCardIsTheSameByWhatTheReaderSees() async throws {
        func card(_ title: String = "Lend Jaws", _ label: String = "Lend", detail: String? = "To Sam.", symbol: String? = "book",
                  kind: AskProposalKind = .perform) throws -> AskProposal {
            try AskProposal(kind: kind, title: title, detail: detail, actionLabel: label, systemImage: symbol, payload: UUID())
        }
        let context = context()
        _ = await context.offer { try card() }
        #expect(await context.offer { try card() } == AskProposal.modelReceipt)
        for other in [
            try card("Lend Alien"), try card("Lend Jaws", "Lend for a Week"), try card(detail: "To Kim."), try card(symbol: nil), try card(kind: .handOff)
        ] {
            #expect(await context.offer { other } == Self.askAgain)
        }
    }

    /// A step's parallel calls offer at once. Exactly one card is recorded,
    /// and the tool whose card it isn't never says that it is.
    @Test func twoOffersAtOnceLeaveOneCardAndTellTheOther() async throws {
        for _ in 0..<50 {
            let context = context()
            async let first = Self.offering("The Peregrine", in: context)
            async let second = Self.offering("Rumours", in: context)
            let said = await [first, second]
            let card = try #require(await context.collector.turnProposal)
            let winner = try #require(card.payload(as: Loan.self)).book
            #expect(said == (winner == "Rumours" ? [Self.askAgain, AskProposal.modelReceipt] : [AskProposal.modelReceipt, Self.askAgain]))
        }
    }

    /// Off every actor, as a tool's `@concurrent` call is.
    @concurrent private static func offering(_ title: String, in context: AskToolContext<FakeRow>) async -> String {
        await context.offer { try lend(title) }
    }

    // MARK: - A card that can't be made

    private static let notOffered = "Something went wrong, so nothing is offered and there is no card to confirm."

    @Test func aPayloadTooLargeIsNotOffered() async {
        let context = context()
        let said = await context.offer {
            try AskProposal(
                title: "Lend it", actionLabel: "Lend",
                payload: Loan(book: String(repeating: "a", count: AskProposal.maxPayloadBytes))
            )
        }
        #expect(said == Self.notOffered)
        #expect(await context.collector.turnProposal == nil)

        // Nothing was recorded, so the turn still has its card to give.
        _ = await context.offer { try Self.lend() }
        #expect(await context.collector.turnProposal != nil)
    }

    /// Too large is too large whatever the turn holds: asking again wouldn't
    /// help, so the text doesn't say to.
    @Test func aPayloadTooLargeNeverSaysToAskAgain() async {
        let context = context()
        _ = await context.offer { try Self.lend("Rumours") }
        let said = await context.offer {
            AskProposal(title: "Lend it", actionLabel: "Lend", encodedPayload: Data(count: AskProposal.maxPayloadBytes + 1))
        }
        #expect(said == Self.notOffered)
    }

    @Test func aPayloadThatDoesNotEncodeIsNotOffered() async {
        let context = context()
        let said = await context.offer {
            try AskProposal(title: "Lend it", actionLabel: "Lend", payload: Double.nan)
        }
        #expect(said == Self.notOffered)
        #expect(await context.collector.turnProposal == nil)
    }

    @Test func whatTheClosureThrowsIsNotOfferedEither() async {
        let context = context()
        let said = await context.offer { throw NoSuchBook() }
        #expect(said == Self.notOffered)
        #expect(await context.collector.turnProposal == nil)
    }

    // MARK: - The words

    /// An answer can repeat what a tool says, to the person asking, so no text
    /// speaks about them, and none carries a straight double quote, which
    /// would end the answer's string.
    @Test func everyTextIsWrittenToThePersonAsking() {
        for outcome: AskOfferOutcome in [.recorded(.perform), .recorded(.handOff), .second(.perform), .notMade(tag: "t")] {
            for word in ["user", "reader", "tell ", "\""] {
                #expect(!outcome.text.lowercased().contains(word), "\(outcome.text) says \(word)")
            }
        }
    }

    // MARK: - The log

    /// Every way out has its line, which names the kind and what happened,
    /// and never a word of the card: a title can be the reader's own data.
    @Test func everyWayOutIsLoggedWithoutTheReadersData() async throws {
        let context = context()
        let offered = await context.outcome(ofOffering: { try Self.lend() })
        let again = await context.outcome(ofOffering: { try Self.lend() })
        let second = await context.outcome(ofOffering: { try Self.lend(kind: .handOff) })
        let heavy = await context.outcome(ofOffering: {
            AskProposal(title: "Mark The Peregrine as lent", actionLabel: "Lend", encodedPayload: Data(count: 5_000))
        })
        let unencodable = await context.outcome(ofOffering: {
            try AskProposal(title: "Mark The Peregrine as lent", actionLabel: "Lend", payload: Double.nan)
        })
        let thrown = await context.outcome(ofOffering: { throw NoSuchBook() })
        #expect(offered.logLine == "a perform proposal is on its card")
        #expect(again.logLine == "a perform proposal was offered again: its card is already there")
        #expect(second.logLine == "a handOff proposal was not offered: the turn already holds one")
        #expect(heavy.logLine == "a perform proposal was not offered: its payload is 5000 bytes, over the 4096 a proposal may carry")
        #expect(unencodable.logLine == "a proposal was not offered: building it threw invalidValue")
        #expect(thrown.logLine == "a proposal was not offered: building it threw NoSuchBook")
        for outcome in [offered, again, second, heavy, unencodable, thrown] {
            #expect(!outcome.logLine.contains("Peregrine") && !outcome.logLine.contains("Lend"))
        }
        // A mistake in the app's code is an error in the log; a second offer
        // in a turn is the model's doing, and no mistake.
        #expect([offered, again, second].allSatisfy { $0.logLevel == .default })
        #expect([heavy, unencodable, thrown].allSatisfy { $0.logLevel == .error })
    }
}

#endif
