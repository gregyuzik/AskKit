#if canImport(FoundationModels) && !os(tvOS)

import os

nonisolated extension AskToolContext {
    /// Offer something on a card under the answer, and get back what the tool
    /// returns to the model about it.
    ///
    ///     await context.withToolCall { _ in
    ///         let said = await context.offer(notYet: "Jaws is not lent yet.") {
    ///             try AskProposal(title: "Lend Jaws", actionLabel: "Lend", payload: Loan(film: jaws.id))
    ///         }
    ///         return (said, report: nil)
    ///     }
    ///
    /// Call it inside the tool's own `withToolCall(_:_:)`, once the tool knows
    /// there is something to offer. It changes nothing of the app's: the card
    /// waits for the reader's tap, which reaches `AskDomain.perform(_:)`.
    ///
    /// **The text always opens with `notYet`**, because the model repeats what
    /// a tool says, and without it answers as if the change were made
    /// (`AskProposal.modelReceipt(notYet:)` says how to write the sentence,
    /// and has the numbers). What follows says which of three things happened:
    /// - **The card is recorded.** The rest is the proposal's receipt: nothing
    ///   changes until its button is confirmed. A call that makes the same
    ///   card again is told the same.
    /// - **The turn already holds another card.** An answer has one, and the
    ///   first stands, so the text says to ask again for this one.
    /// - **The card couldn't be made**: `proposal` threw, as `AskProposal`'s
    ///   initializer does for a payload that doesn't encode, or the payload is
    ///   over `AskProposal.maxPayloadBytes`. The text says nothing is offered.
    ///
    /// Each is logged in the `ask` category under the app's bundle identifier,
    /// by the proposal's kind and never its words, with the cause as an error
    /// where the card couldn't be made.
    ///
    /// - Parameters:
    ///   - notYet: the change an answer would claim, said not to have
    ///     happened: one English sentence, written to the person asking.
    ///   - proposal: makes the card. It runs at once, where the caller runs.
    /// - Returns: the text for the model, which a tool can add a line to.
    nonisolated(nonsending) public func offer(
        notYet: String, _ proposal: () throws -> AskProposal
    ) async -> String {
        let outcome = await outcome(ofOffering: proposal)
        Logger(subsystem: AskBrand.subsystem(nil), category: "ask")
            .log(level: outcome.logLevel, "[offer] \(outcome.logLine, privacy: .public)")
        return outcome.text(notYet: notYet)
    }

    /// Makes the card and records it, and says what became of it.
    ///
    /// The payload is weighed here, ahead of `AskCollector.record(proposal:)`,
    /// which refuses a heavy one and a second one alike: told apart, only the
    /// second is worth asking for again.
    ///
    /// **The same card again is no second one.** The on-device model can call
    /// a tool again with the arguments it has just sent. The card is there
    /// already, so it is told what the first call was: "something else" would
    /// be untrue. That is all this is for. It doesn't stop an answer saying
    /// the change was made (`AskProposal.modelReceipt(notYet:)`).
    nonisolated(nonsending) func outcome(ofOffering proposal: () throws -> AskProposal) async -> AskOfferOutcome {
        let card: AskProposal
        do {
            card = try proposal()
        } catch {
            return .notMade(tag: AskTriage.tag(for: error))
        }
        guard card.payload.count <= AskProposal.maxPayloadBytes else {
            return .tooLarge(card.kind, bytes: card.payload.count)
        }
        if await collector.record(proposal: card) { return .recorded(card) }
        guard let held = await collector.turnProposal, held.isSameCard(as: card) else { return .second(card.kind) }
        return .repeated(held)
    }
}

/// What became of one `AskToolContext.offer(notYet:_:)`: what the model is
/// told, and what the log says.
nonisolated enum AskOfferOutcome: Sendable {
    /// The card is under the answer.
    case recorded(AskProposal)
    /// The card the turn holds is this one, from an earlier call.
    case repeated(AskProposal)
    /// The turn already holds another card, so this one was dropped.
    case second(AskProposalKind)
    /// The payload is over `AskProposal.maxPayloadBytes`.
    case tooLarge(AskProposalKind, bytes: Int)
    /// Making the card threw, with the error's tag (`AskTriage.tag(for:)`).
    case notMade(tag: String)

    /// What the tool returns to the model, opened with `notYet`.
    ///
    /// Written to the person asking, since the answer repeats it: never "the
    /// user", and never "tell the user", which an answer would say to them.
    func text(notYet: String) -> String {
        let why: String
        switch self {
        case .recorded(let card), .repeated(let card):
            return card.modelReceipt(notYet: notYet)
        case .second:
            why = "This answer already offers something else, so please ask again for this one."
        case .tooLarge, .notMade:
            why = "Something went wrong, so nothing is offered and there is no card to confirm."
        }
        return AskProposal.sentence(notYet).map { "\($0) \(why)" } ?? why
    }

    /// The line for the log: the kind and what happened. None of the card's
    /// words, which can be the reader's own data.
    var logLine: String {
        switch self {
        case .recorded(let card):
            "a \(card.kind.rawValue) proposal is on its card"
        case .repeated(let card):
            "a \(card.kind.rawValue) proposal was offered again: its card is already there"
        case .second(let kind):
            "a \(kind.rawValue) proposal was not offered: the turn already holds one"
        case .tooLarge(let kind, let bytes):
            "a \(kind.rawValue) proposal was not offered: its payload is \(bytes) bytes, over the \(AskProposal.maxPayloadBytes) a proposal may carry"
        case .notMade(let tag):
            "a proposal was not offered: building it threw \(tag)"
        }
    }

    /// An error where the app's code couldn't make its card, which the reader
    /// asked for and will not see. Notice for the rest, which the log store
    /// keeps too.
    var logLevel: OSLogType {
        switch self {
        case .recorded, .repeated, .second: .default
        case .tooLarge, .notMade: .error
        }
    }
}

#endif
