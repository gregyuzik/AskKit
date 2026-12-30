#if canImport(FoundationModels) && !os(tvOS)

import os

nonisolated extension AskToolContext {
    /// Offer something on a card, and get back what the tool returns to the
    /// model about it.
    ///
    ///     await context.withToolCall { _ in
    ///         let said = await context.offer {
    ///             try AskProposal(title: "Lend Jaws", actionLabel: "Lend", payload: Loan(film: jaws.id))
    ///         }
    ///         return (said, report: nil)
    ///     }
    ///
    /// Call it inside the tool's own `withToolCall(_:_:)`, once the tool knows
    /// there is something to offer. It changes nothing of the app's: the card
    /// waits for the reader's tap, which reaches
    /// `AskDomain.performWithUndo(_:)`.
    ///
    /// **In a conversation the card is the whole answer.** The model writes
    /// nothing once one is up, and AskKit puts a line of its own above it,
    /// saying that nothing changes until its button is chosen. So the model
    /// reads this text only in a later question, or where there is no card:
    /// - **The card is recorded.** The text is the proposal's receipt
    ///   (`AskProposal.modelReceipt` or `handOffReceipt`). A call that makes
    ///   the same card again is told the same.
    /// - **The turn already holds another card.** An answer has one, and the
    ///   first stands, so the text says to ask again for this one, as the line
    ///   above the card does.
    /// - **The card couldn't be made**: `proposal` threw, as `AskProposal`'s
    ///   initializer does for a payload that doesn't encode, or the payload is
    ///   over `AskProposal.maxPayloadBytes`. The text says nothing is offered,
    ///   and the model answers.
    ///
    /// Each is logged in the `ask` category under the app's bundle identifier,
    /// by the proposal's kind and never its words, with the cause as an error
    /// where the card couldn't be made. A tool that has to know which it was
    /// reads the turn's card, `context.collector.turnProposal`, after this
    /// returns.
    ///
    /// - Parameter proposal: makes the card. It runs at once, where the caller
    ///   runs.
    /// - Returns: the text for the model, in English, which a tool can add a
    ///   line to.
    nonisolated(nonsending) public func offer(_ proposal: () throws -> AskProposal) async -> String {
        let outcome = await outcome(ofOffering: proposal)
        Logger(subsystem: AskBrand.subsystem(nil), category: "ask")
            .log(level: outcome.logLevel, "[offer] \(outcome.logLine, privacy: .public)")
        return outcome.text
    }

    /// Makes the card and records it, and says what became of it.
    ///
    /// The payload is weighed here, ahead of `AskCollector.record(proposal:)`,
    /// which refuses a heavy one and a second one alike: told apart, only the
    /// second is worth asking for again.
    ///
    /// **The same card again is no second one.** The on-device model can call
    /// a tool twice with the same arguments. The card is there already, so it
    /// is told what the first call was: "something else" would be untrue.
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
        if await collector.record(proposal: card) { return .recorded(card.kind) }
        let held = await collector.turnProposal
        return held?.isSameCard(as: card) == true ? .repeated(card.kind) : .second(card.kind)
    }
}

/// What became of one `AskToolContext.offer(_:)`: what the model is told, and
/// what the log says.
nonisolated enum AskOfferOutcome: Sendable {
    /// The card is up.
    case recorded(AskProposalKind)
    /// The card the turn holds is this one, from an earlier call.
    case repeated(AskProposalKind)
    /// The turn already holds another card, so this one was dropped.
    case second(AskProposalKind)
    /// The payload is over `AskProposal.maxPayloadBytes`.
    case tooLarge(AskProposalKind, bytes: Int)
    /// Making the card threw, with the error's tag (`AskTriage.tag(for:)`).
    case notMade(tag: String)

    /// What the tool returns to the model.
    ///
    /// Written to the person asking, since an answer may repeat it: never "the
    /// user", and never "tell the user", which an answer would say to them.
    var text: String {
        switch self {
        case .recorded(.handOff), .repeated(.handOff): AskProposal.handOffReceipt
        case .recorded, .repeated: AskProposal.modelReceipt
        case .second: "This answer already offers something else, so please ask again for this one."
        case .tooLarge, .notMade: "Something went wrong, so nothing is offered and there is no card to confirm."
        }
    }

    /// The line for the log: the kind and what happened. None of the card's
    /// words, which can be the reader's own data.
    var logLine: String {
        switch self {
        case .recorded(let kind):
            "a \(kind.rawValue) proposal is on its card"
        case .repeated(let kind):
            "a \(kind.rawValue) proposal was offered again: its card is already there"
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
