#if canImport(FoundationModels) && !os(tvOS)

import Foundation

/// What an engine is built with and never changes, as every part of a turn
/// reads it: the domain and what it says once, the seam, the log and the
/// clock. The engine's own state, the thread's, is never in it, so a part
/// that is handed this alone can't write the thread.
nonisolated struct AskEngineSetup<Domain: AskDomain>: Sendable {
    typealias Row = Domain.Row

    let domain: Domain
    /// The domain's grounding policy, read once as the engine is built: it is
    /// the domain's for its life, never a turn's (`AskDomain.grounding`).
    let grounding: AskGroundingPolicy
    /// The reply the domain's turns ask the model for, read once as the
    /// engine is built, for `grounding`'s reason: a session answers in the
    /// shape its first turn asked for (`AskDomain.replyShape`).
    let replyShape: AskReplyShape
    /// The locale each session's instructions are opened for
    /// (`AskPrompt.instructions`), where it isn't the app's own: an
    /// evaluation's (`AskEngine.init(domain:seam:log:locale:)`). Nil reads
    /// `Locale.current` as each session is made.
    let locale: Locale?
    let seam: any AskModelSeam
    let log: any AskLogSink
    /// What a warm session's age (`AskWarm.maxAge`) and a turn's deadline are
    /// read against, and what the deadline waits on: the continuous clock, or
    /// a test's.
    let clock: AskClock

    init(domain: Domain, seam: any AskModelSeam, log: any AskLogSink, clock: AskClock, locale: Locale? = nil) {
        self.domain = domain
        self.grounding = domain.grounding
        self.replyShape = domain.replyShape
        self.locale = locale
        self.seam = seam
        self.log = log
        self.clock = clock
    }

    // MARK: - Failures

    /// A failure as the turn's: an `AskError` and a stop as they are, and
    /// anything else as the `AskError` it reads as, its tag logged after
    /// `what`. From `tier`, that is what `AskTriage` makes of it; from no tier
    /// (nil), the host's own code threw it, so it says nothing of a tier and is
    /// `.model(tag:)`.
    ///
    /// The tag, never the error: a Foundation Models error's description can
    /// quote the reader's data, and `AskTriage.tag` reads the case name by
    /// reflection, so no SDK prose is materialized. An `AskError` isn't logged
    /// again: whoever triaged it or threw it logged it there.
    func read(_ raw: any Error, from tier: AskTier?, _ what: String) -> any Error {
        if raw is AskError || raw is CancellationError { return raw }
        let tag = AskTriage.tag(for: raw)
        log.routing("\(what): \(tag)")
        guard let tier else { return AskError.model(tag: tag) }
        return AskTriage.askError(from: raw, tier: tier)
    }

    /// A failed attempt's error as the reader may be shown it
    /// (`read(_:from:_:)`), an answer nothing grounded included.
    func triaged(_ raw: any Error, on tier: AskTier) -> AskError {
        if raw is AskUngroundedAnswer { return .ungrounded }
        let read = read(raw, from: tier, "\(tier.rawValue) failed")
        return read as? AskError ?? .stopped
    }

    // MARK: - Answers

    /// The domain's basis line for an answer that chose something to show —
    /// never for one whose number or yes-or-no is the answer, since there is
    /// no choice for a basis to explain, the rows a yes-or-no shows included.
    /// `kind` is the question's, for a truncated answer, which keeps none.
    func basis(for answer: AskAnswer<Row>, of kind: AskQuestionKind? = nil) -> String? {
        guard !answer.tiles.isEmpty else { return nil }
        if let kind = kind ?? answer.questionKind, AskQuestionKind.numberOrYesNo.contains(kind) { return nil }
        return domain.basis(for: answer)
    }

    /// An answer the domain built itself, held to what a tool could have
    /// recorded for one the model wrote: a payload past
    /// `AskCollector.maxPayloadBytes` goes, as does a proposal whose payload
    /// is past `AskProposal.maxPayloadBytes`, and its rows stop at
    /// `AskCollector.maxThreadRows`. `source` names it in the line that says
    /// what went.
    ///
    /// The answer rides into the thread file with every turn kept, and the
    /// file is rewritten after every turn: a 1 MB payload a turn would make
    /// that tens of megabytes. A card missing is the smaller failure, as it
    /// is when the collector refuses a tool. The rows stop at the thread's
    /// cap, not the turn's: a follow-up that read nothing stands on the
    /// thread's rows, and a refine pass built from it carries them on.
    func heldToTheCollectorsLimits(_ answer: AskAnswer<Row>, from source: String) -> AskAnswer<Row> {
        var held = answer
        var dropped: [String] = []
        if let size = answer.payload?.count, size > AskCollector<Row>.maxPayloadBytes {
            held.payload = nil
            dropped.append("its \(size)-byte payload dropped")
        }
        if let size = answer.proposal?.payload.count, size > AskProposal.maxPayloadBytes {
            held.proposal = nil
            dropped.append("its proposal, with a \(size)-byte payload, dropped")
        }
        if answer.matches.count > AskCollector<Row>.maxThreadRows {
            dropped.append("its \(answer.matches.count) rows cut to \(AskCollector<Row>.maxThreadRows)")
            held.matches = Array(answer.matches.prefix(AskCollector<Row>.maxThreadRows))
        }
        if !dropped.isEmpty {
            log.routing("\(source) was held to what a tool can record: \(dropped.joined(separator: ", "))")
        }
        return held
    }
}

#endif
