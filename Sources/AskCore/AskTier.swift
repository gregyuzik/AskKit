/// Which model served a turn.
///
/// Behind no platform gate, on purpose: the types that carry it, such as
/// `AskThreadEntry`, `AskTierState` and `AskTurnStats`, are behind none
/// either, and a host's shared code names them on tvOS and watchOS, where
/// Foundation Models is absent or has no on-device model. Everything that
/// names `LanguageModelSession` lives behind
/// `#if canImport(FoundationModels) && !os(tvOS)`.
///
/// The raw values are spelled out because they are written into
/// `ask-thread.json`: renaming a case must not silently change what is on disk.
///
/// `nonisolated`, like every value type in AskCore. Its `Codable`
/// conformance is usable off the main actor either way, because a raw-value
/// enum takes it from the standard library. A synthesized one, such as
/// `AskError`'s, would not (measured on Swift 6.4).
///
/// **Open** (`@nonexhaustive`): a later version may add a case, so a host's
/// `switch` over it takes `@unknown default`.
///
/// **Both read photos.** A question's photo goes to whichever tier takes the
/// turn: Apple's "Analyzing images with multimodal prompting" analyzes images
/// "with the on-device model first". A model that can't see fails the turn as
/// `AskError.photosNotSupported` (`AskTriage`).
@nonexhaustive
nonisolated public enum AskTier: String, Codable, Sendable, CaseIterable {
    /// Apple's Private Cloud Compute: the larger model, with a context window
    /// four times the device's and a daily quota. Asked only when a turn needs
    /// it (house rule 1): when the on-device model can't serve at the start
    /// of a turn, or for the rest of a turn the device's window couldn't
    /// hold, handed over from it. Apple's "Adding server-side intelligence
    /// with Private Cloud Compute": "Start with the on-device model."
    case privateCloud = "privateCloud"
    /// The on-device system model: the one a turn runs on wherever it can
    /// serve, with no quota.
    case onDevice = "onDevice"
}
