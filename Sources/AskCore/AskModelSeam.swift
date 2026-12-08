#if canImport(FoundationModels) && !os(tvOS)

import Foundation
public import FoundationModels

/// The process's model facts, behind one protocol: which tiers can serve and
/// why not, building sessions, the cooldown after a transport failure, the
/// quota, the generation gate, and the mirror the screen reads.
///
/// **One per process, not one per Ask.** A host's other model features, such
/// as a summary, a classifier or a photo lookup, share these facts with Ask:
/// on the on-device model they wait at the same generation gate, and on
/// Private Cloud Compute they sit out the same cooldown and quota hold.
/// `AppleModelSeam` implements this on Foundation Models. A host that already
/// routes its own model calls bridges its router to this protocol, wrapping
/// each session in `AppleAskSession`, rather than running `AppleModelSeam`
/// beside it: two seams mean two cooldowns and two quota holds on one
/// Private Cloud Compute, though they share the process's one generation
/// gate.
nonisolated public protocol AskModelSeam: Sendable {
    /// Every tier's state, most preferred first, from one read, so the tier a
    /// turn runs on, the one it would hand the turn on to and the reason the
    /// reader is told can't disagree. `AppleModelSeam` lists the on-device
    /// model first (house rule 1).
    func tierStates() async -> [AskTierState]

    /// A session on `tier` with `tools` registered and `instructions` set, or
    /// nil when the tier can't serve. Build it off the main actor: the first
    /// availability read can load a manifest. An error it throws is triaged
    /// like a generation's.
    func makeSession(
        tier: AskTier,
        tools: [any Tool],
        instructions: String
    ) async throws -> AskSessionBox?

    /// A network or service failure, or a generation that said nothing
    /// through the half or more of the turn's deadline it was given: sit the
    /// tier out for a while and let the one below answer. The mirror learns
    /// of it now, and again when the cooldown lifts, so the tier caption comes
    /// and goes with it.
    func noteTransportFailure(on tier: AskTier) async

    /// Run `body` at the generation gate when `onDevice` is true, so on-device
    /// generations run one at a time. Private Cloud Compute passes straight
    /// through, since it contends for none of the on-device runtime.
    ///
    /// `body` runs in the isolation of the code that calls it, as
    /// `nonisolated(nonsending)` says: a seam that is an actor and calls it
    /// from its own isolation holds every other caller through each
    /// synchronous stretch of the generation, an engine's per-snapshot work
    /// among them, so `AppleModelSeam` calls it on no actor. That is spelled
    /// out rather than left to `NonisolatedNonsendingByDefault`,
    /// which AskKit builds with and a host may not: a conformance copied from
    /// this line conforms under either posture. Under the feature, a plain
    /// `@Sendable () async throws -> T` is the same type.
    func withGeneration<T: Sendable>(
        onDevice: Bool,
        _ body: nonisolated(nonsending) @Sendable () async throws -> T
    ) async throws -> T

    /// Read every tier's state again and publish it to `status`.
    func refreshStatus() async

    /// The mirror: the main-actor copy of this seam's state that the screen
    /// reads.
    var status: AskModelStatus { get }

    /// Open Apple's limit-increase route, when there is one.
    ///
    /// Does nothing by default. A seam with no route to offer never sets the
    /// mirror's `hasLimitIncreaseSuggestion`, so nothing offers the route to
    /// the reader.
    func showLimitIncrease() async

    /// The English name of the language this tier should answer in, or nil for
    /// English. Nil too when the tier can't write the app's language, so the
    /// answer degrades to English rather than spending a request that bounces
    /// `unsupportedLanguageOrLocale`.
    ///
    /// The engine tells the model, opening the session's instructions with
    /// Apple's "You MUST respond in …" ahead of the domain's own words, and
    /// passes it to `AskDomain.instructions(tier:isConversation:answerLanguage:)`
    /// as well.
    func answerLanguage(for tier: AskTier) async -> String?
}

nonisolated extension AskModelSeam {
    /// Nil, so the instructions name no language.
    public func answerLanguage(for tier: AskTier) async -> String? { nil }

    /// Does nothing.
    public func showLimitIncrease() async {}
}

#endif
