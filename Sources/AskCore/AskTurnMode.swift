#if canImport(FoundationModels) && !os(tvOS)

/// How the engine runs one turn: on the thread, on the thread for another
/// pick, or apart from it.
///
/// Where the question came from is the screen's to know (AskUI's
/// `AskOrigin`). The store runs Another pick as `.reroll` and every other
/// question on the thread as `.conversation`.
nonisolated public enum AskTurnMode: Sendable, Equatable {
    /// On the thread's kept conversation, the default.
    case conversation
    /// On the thread too: "Another pick", the last question again, asking for
    /// something other than what the last answer chose. The prompt names what
    /// not to choose again, and the turn runs at a higher temperature, so the
    /// model has room to choose differently.
    case reroll
    /// A one-shot turn, such as a Siri intent's (`AskEngine.answerOnce(_:)`),
    /// that neither reads nor replaces the kept conversation.
    case standalone

    /// Whether the turn joins the thread: every mode but `.standalone`. A
    /// turn that joins it continues the kept conversation, keeps what it
    /// says for the next, and waits for the turn in flight.
    public var joinsThread: Bool { self != .standalone }
}

#endif
