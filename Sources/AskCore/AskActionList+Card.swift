public import AskActions

/// An app's actions on a chat's cards.
///
/// Write what the app can do once (`AskActionList`), and a card offers one,
/// carries it out and takes it back:
///
///     func performWithUndo(_ proposal: AskProposal) async throws -> AskPerformed {
///         try await actions.perform(proposal)
///     }
///
///     func undo(_ performed: AskPerformed, of proposal: AskProposal) async throws -> String? {
///         try await actions.undo(performed, of: proposal)
///     }
///
/// A domain with cards of another kind too, such as `AskSettingRequest`'s,
/// reads those payloads first.
nonisolated extension AskActionList {
    /// The card that offers `request`: titled with what it would do, and
    /// confirmed with the action's own title. One that opens a sheet or a page
    /// hands off to it (`AskProposalKind.handOff`), where the app's
    /// `AskHandOffRouter` reads what to open with `AskAction.input(of:)`.
    ///
    /// Throws the `AskActionFailure` that says why, where it can't be done now:
    /// say its line in place of the offer.
    nonisolated(nonsending) public func proposal(for request: AskActionRequest) async throws -> AskProposal {
        if let refusal = await refusal(of: request) { throw refusal }
        guard let action = self[request.action] else { throw AskProposalFailure() }
        return try AskProposal(
            kind: action.needsApp ? .handOff : .perform,
            title: await summary(of: request) ?? action.title,
            detail: action.detail,
            actionLabel: action.title,
            systemImage: action.systemImage,
            payload: request
        )
    }

    /// Runs what the reader confirmed on `proposal`'s card, for
    /// `AskDomain.performWithUndo(_:)`.
    nonisolated(nonsending) public func perform(_ proposal: AskProposal) async throws(AskProposalFailure) -> AskPerformed {
        guard let request = proposal.payload(as: AskActionRequest.self) else { throw AskProposalFailure() }
        do {
            return AskPerformed(try await run(request))
        } catch {
            throw AskProposalFailure(line: error.line)
        }
    }

    /// Takes back what `proposal`'s card did, for `AskDomain.undo(_:of:)`: nil
    /// where it was, for the card to say "Undone", and otherwise a failure with
    /// the line that says why not.
    nonisolated(nonsending) public func undo(
        _ performed: AskPerformed, of proposal: AskProposal
    ) async throws(AskProposalFailure) -> String? {
        guard let request = proposal.payload(as: AskActionRequest.self), let value = performed.encodedUndo else {
            throw AskProposalFailure()
        }
        let outcome = await undo(AskActionUndo(action: request.action, value: value))
        guard outcome == .undone else { throw AskProposalFailure(line: outcome.line) }
        return nil
    }
}

nonisolated extension AskPerformed {
    /// What an action did, for its card: what a sheet reports as it finishes
    /// (`AskAction.done(_:undo:)`, AskUI's `AskHandOffReport`).
    public init(_ done: AskActionDone) {
        self.init(done.line, encodedUndo: done.undo?.value)
    }
}

#if canImport(FoundationModels) && !os(tvOS)

nonisolated extension AskToolContext {
    /// Offer one of the app's actions on a card, and get back what the tool
    /// returns to the model about it: what `offer(_:)` does, or, for an action
    /// that can't be done now, the line that says why, with no card.
    ///
    ///     return (await context.offer(actions.lend.request(book.id, borrower), from: actions.all), report: nil)
    nonisolated(nonsending) public func offer(_ request: AskActionRequest, from actions: AskActionList) async -> String {
        do {
            let card = try await actions.proposal(for: request)
            return await offer { card }
        } catch let refusal as AskActionFailure {
            return refusal.line
        } catch {
            return await offer { throw error }
        }
    }
}

#endif
