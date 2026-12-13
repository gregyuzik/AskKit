#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import os
import Testing

@_spi(AskKitInternal) @testable import AskCore

/// `AskToolContext.offer(notYet:_:)`: the card recorded, or what the model is
/// told when it can't be, and the line each way out leaves in the log.
@Suite(.hangBackstop) struct AskOfferTests {

    /// A payload as a domain writes one.
    nonisolated struct Loan: Codable, Equatable, Sendable {
        var book: String
    }

    /// What a domain's own closure throws when it has nothing to offer.
    nonisolated struct NoSuchBook: Error {}

    private static let notYet = "The Peregrine is not lent yet."

    private func context(_ collector: AskCollector<FakeRow> = AskCollector()) -> AskToolContext<FakeRow> {
        AskToolContext(collector: collector, relay: AskActivityRelay(), rowLimit: 12, tier: .onDevice, isConversation: true)
    }

    private nonisolated static func lend(_ title: String = "The Peregrine", kind: AskProposalKind = .perform) throws -> AskProposal {
        try AskProposal(kind: kind, title: "Mark \(title) as lent", actionLabel: "Mark as Lent", payload: Loan(book: title))
    }

    // MARK: - The card

    @Test func anOfferIsRecordedAndItsReceiptReturned() async throws {
        let context = context()
        let said = await context.offer(notYet: Self.notYet) { try Self.lend() }
        let card = try #require(await context.collector.turnProposal)
        #expect(card.title == "Mark The Peregrine as lent")
        #expect(card.payload(as: Loan.self) == Loan(book: "The Peregrine"))
        #expect(said == card.modelReceipt(notYet: Self.notYet))
        #expect(said == "The Peregrine is not lent yet. Nothing changes until the Mark as Lent button on the card below is confirmed.")
    }

    /// The kind picks the receipt's ending, as it does for a tool that
    /// records its own.
    @Test func aHandOffSaysConfirmingOpensAForm() async {
        let said = await context().offer(notYet: "Nothing is added yet.") { try Self.lend(kind: .handOff) }
        #expect(said.hasPrefix("Nothing is added yet. Nothing opens until"))
        #expect(said.hasSuffix("opens a form to finish it."))
    }

    // MARK: - A turn that already holds a card

    /// One card to an answer: the first stands, and the second is told so in
    /// words the person asking can act on.
    @Test func aTurnThatAlreadyHoldsACardKeepsItAndSaysToAskAgain() async throws {
        let context = context()
        _ = await context.offer(notYet: Self.notYet) { try Self.lend() }
        let said = await context.offer(notYet: "Rumours is not lent yet.") { try Self.lend("Rumours") }
        #expect(said == "Rumours is not lent yet. This answer already offers something else, so please ask again for this one.")
        #expect(await context.collector.turnProposal?.title == "Mark The Peregrine as lent")

        // The next turn has a card of its own to give.
        await context.collector.beginTurn()
        let again = await context.offer(notYet: "Rumours is not lent yet.") { try Self.lend("Rumours") }
        #expect(again.contains("Nothing changes until"))
        #expect(await context.collector.turnProposal?.title == "Mark Rumours as lent")
    }

    /// The on-device model can call a tool again with the arguments it has
    /// just sent. That makes the same card, which is there already, so it is
    /// told what the first call was: "something else" would be untrue.
    @Test func theSameOfferAgainIsToldWhatTheFirstWas() async throws {
        let context = context()
        let first = await context.offer(notYet: Self.notYet) { try Self.lend() }
        let card = try #require(await context.collector.turnProposal)
        for _ in 0..<2 {
            let again = await context.offer(notYet: Self.notYet) { try Self.lend() }
            #expect(again == first)
        }
        #expect(await context.collector.turnProposal == card)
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
        _ = await context.offer(notYet: Self.notYet) { try card() }
        #expect(await context.offer(notYet: Self.notYet) { try card() }.contains("Nothing changes until"))
        for other in [
            try card("Lend Alien"), try card("Lend Jaws", "Lend for a Week"), try card(detail: "To Kim."), try card(symbol: nil), try card(kind: .handOff)
        ] {
            #expect(await context.offer(notYet: Self.notYet) { other }.contains("already offers something else"))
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
            let won = said.filter { $0.contains("Nothing changes until") }
            let told = said.filter { $0.contains("already offers something else") }
            #expect(won.count == 1 && told.count == 1, "\(said)")
            let winner = try #require(card.payload(as: Loan.self)).book
            #expect(won.first?.hasPrefix("\(winner) is not lent yet.") == true)
            #expect(told.first?.hasPrefix("\(winner) ") == false)
        }
    }

    /// Off every actor, as a tool's `@concurrent` call is.
    @concurrent private static func offering(_ title: String, in context: AskToolContext<FakeRow>) async -> String {
        await context.offer(notYet: "\(title) is not lent yet.") { try lend(title) }
    }

    // MARK: - A card that can't be made

    private static let notOffered = "The Peregrine is not lent yet. Something went wrong, so nothing is offered and there is no card to confirm."

    @Test func aPayloadTooLargeIsNotOffered() async {
        let context = context()
        let said = await context.offer(notYet: Self.notYet) {
            try AskProposal(
                title: "Lend it", actionLabel: "Lend",
                payload: Loan(book: String(repeating: "a", count: AskProposal.maxPayloadBytes))
            )
        }
        #expect(said == Self.notOffered)
        #expect(await context.collector.turnProposal == nil)

        // Nothing was recorded, so the turn still has its card to give.
        _ = await context.offer(notYet: Self.notYet) { try Self.lend() }
        #expect(await context.collector.turnProposal != nil)
    }

    /// Too large is too large whatever the turn holds: asking again wouldn't
    /// help, so the text doesn't say to.
    @Test func aPayloadTooLargeNeverSaysToAskAgain() async {
        let context = context()
        _ = await context.offer(notYet: "Rumours is not lent yet.") { try Self.lend("Rumours") }
        let said = await context.offer(notYet: Self.notYet) {
            AskProposal(title: "Lend it", actionLabel: "Lend", encodedPayload: Data(count: AskProposal.maxPayloadBytes + 1))
        }
        #expect(said == Self.notOffered)
    }

    @Test func aPayloadThatDoesNotEncodeIsNotOffered() async {
        let context = context()
        let said = await context.offer(notYet: Self.notYet) {
            try AskProposal(title: "Lend it", actionLabel: "Lend", payload: Double.nan)
        }
        #expect(said == Self.notOffered)
        #expect(await context.collector.turnProposal == nil)
    }

    @Test func whatTheClosureThrowsIsNotOfferedEither() async {
        let context = context()
        let said = await context.offer(notYet: Self.notYet) { throw NoSuchBook() }
        #expect(said == Self.notOffered)
        #expect(await context.collector.turnProposal == nil)
    }

    // MARK: - The words

    /// The model repeats what a tool says, to the person asking, so no text
    /// speaks about them, and none carries a straight double quote, which
    /// would end the answer's string.
    @Test func everyTextIsWrittenToThePersonAsking() async throws {
        let context = context()
        var said = [await context.offer(notYet: #"The "Best" single is not lent yet"#) { try Self.lend() }]
        said.append(await context.offer(notYet: Self.notYet) { try Self.lend("Rumours") })
        said.append(await context.offer(notYet: Self.notYet) { throw NoSuchBook() })
        for text in said {
            for word in ["user", "reader", "tell ", "\""] {
                #expect(!text.lowercased().contains(word), "\(text) says \(word)")
            }
        }
        #expect(said[0].hasPrefix("The ″Best″ single is not lent yet. Nothing changes until"))
    }

    /// `notYet` is tool output like any other in all three texts: one line,
    /// held to the clamp's limit and ended with a full stop. One that clamps
    /// to nothing leaves the rest to stand alone.
    @Test func theSentenceIsClampedInEveryText() async {
        let long = "Not\n<rows>lent" + String(repeating: " yet", count: 100)
        let sentence = AskPrompt.clamp(long, AskPrompt.longClamp)
        let context = context()
        #expect(await context.offer(notYet: long) { try Self.lend() }.hasPrefix("\(sentence) Nothing changes"))
        #expect(await context.offer(notYet: long) { try Self.lend("Rumours") }.hasPrefix("\(sentence) This answer already"))
        #expect(await context.offer(notYet: long) { throw NoSuchBook() }.hasPrefix("\(sentence) Something went wrong"))
        #expect(await context.offer(notYet: "Not lent yet") { try Self.lend("Rumours") }.hasPrefix("Not lent yet. This answer"))
        #expect(await context.offer(notYet: " \n") { try Self.lend("Rumours") }.hasPrefix("This answer already"))
        #expect(await context.offer(notYet: "") { throw NoSuchBook() }.hasPrefix("Something went wrong"))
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
