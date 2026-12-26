#if canImport(FoundationModels) && !os(tvOS)

import Foundation

/// A session a turn can run on, with what goes wherever it goes: the
/// language it answers in, and the collector and relay its tools were built
/// around. The kept conversation has one, and so does a warm session waiting
/// for the next question.
nonisolated struct AskOpenSession<Row: AskRow>: Sendable {
    let box: AskSessionBox
    /// The language `box`'s session's instructions tell it to answer in
    /// (`AskModelSeam.answerLanguage(for:)`), nil where the seam named none.
    /// Read where the session is built (`AskSessionMaker`) and carried with
    /// its box, so a session taken up later is read as it was built.
    let answerLanguage: String?
    let collector: AskCollector<Row>
    /// The relay THIS session's tools were built around. It can't be minted per
    /// turn: the tool set is fixed for the session's life, so a fresh relay is
    /// one no tool holds and a follow-up's wait row goes silent.
    let relay: AskActivityRelay

    var session: any AskSession { box.session }
    /// **The box's tier is the one a turn on this session runs on.** A host's
    /// seam may answer a request for one tier with a session on another, and
    /// the generation gate, the reasoning level and the caption follow the
    /// model that generates, not the one asked for.
    var tier: AskTier { box.tier }
    /// What every prompt on this session ends with, on device: the answer
    /// language its instructions name (`AskContinuation.languageLine(_:tier:)`).
    var languageLine: String { AskContinuation.languageLine(answerLanguage, tier: tier) }
}

/// Builds sessions with the domain's tools and instructions, through the seam.
nonisolated struct AskSessionMaker<Domain: AskDomain>: Sendable {
    let setup: AskEngineSetup<Domain>
    /// What the domain's tools and instructions are checked for as each
    /// session is built.
    let checks: AskDomainChecks

    /// A session for `tier` with the domain's tools built around
    /// `collector` and `relay`, a new pair unless the caller has one to go on
    /// with, built inside what is left of `deadline`: the answer language can
    /// wait on Private Cloud Compute's locale probe, a network call. A turn
    /// passes its own, since whatever a turn waits on before its answer shares
    /// the turn's one deadline, and a prewarm passes the domain's turn
    /// deadline counted from its call. Nil where the seam built none.
    func make(
        for tier: AskTier,
        isConversation: Bool,
        deadline: ContinuousClock.Instant,
        collector: AskCollector<Domain.Row> = AskCollector(),
        relay: AskActivityRelay = AskActivityRelay()
    ) async throws -> AskOpenSession<Domain.Row>? {
        let (domain, seam, locale) = (setup.domain, setup.seam, setup.locale)
        let context = AskToolContext(
            collector: collector, relay: relay,
            rowLimit: domain.rowLimit(for: tier), tier: tier, isConversation: isConversation
        )
        // The tools and the sentences come from one choice, so they cannot
        // disagree about what is registered (`AskToolGroup`).
        let selection = AskToolGroup.selection(domain.toolGroups(context), tier: tier, isConversation: isConversation)
        checks.checkTools(selection, on: tier)
        let tools = selection.tools
        let build: @Sendable () async throws -> (box: AskSessionBox?, language: String?, text: String) = {
            // Asked of the seam, not of the locale: a tier that cannot write
            // the app's language answers in English rather than spending a
            // request that bounces `unsupportedLanguageOrLocale`, and only the
            // seam knows which.
            let language = await seam.answerLanguage(for: tier)
            // The same `isConversation` the tool set was just chosen with,
            // and ended with the kept groups' sentences. Opened with Apple's
            // sentences for the locale and the language
            // (`AskPrompt.instructions`), so the domain's own words name
            // neither.
            let text = selection.instructions(
                after: domain.instructions(tier: tier, isConversation: isConversation, answerLanguage: language)
            )
            let instructions = AskPrompt.instructions(text, answerLanguage: language, locale: locale ?? .current)
            return (try await seam.makeSession(tier: tier, tools: tools, instructions: instructions), language, text)
        }
        guard let (made, language, text) = try await AskDeadline.run(until: deadline, on: setup.clock, build) else {
            setup.log.routing("ran out of time building a \(tier.rawValue) session")
            throw AskError.couldNotAnswer
        }
        checks.checkInstructions(text, of: domain, selection: selection, tier: tier, isConversation: isConversation)
        guard var made else { return nil }
        made.proposingTools = selection.proposing
        // A seam bridging a host's router may answer with another tier's
        // session. The engine runs the turn on the box's tier, and says so
        // here, since tools and instructions were built for the one asked.
        if made.tier != tier {
            setup.log.routing("asked for a \(tier.rawValue) session and was given a \(made.tier.rawValue) one")
        }
        return AskOpenSession(box: made, answerLanguage: language, collector: collector, relay: relay)
    }
}

#endif
