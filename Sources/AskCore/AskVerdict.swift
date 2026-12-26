#if canImport(FoundationModels) && !os(tvOS)

/// Whether an answer is grounded, by what, and whether the domain's policy
/// keeps it: one rule for the prose that draws, a finished answer and a
/// truncated one (house rule 2).
///
/// Asked of the finished answer (`isGrounded(_:calls:turnRows:rows:)`), and of
/// every streamed snapshot until one passes
/// (`latches(on:called:turnRows:threadRows:)`), so the prose that draws and
/// the prose that is kept are judged alike.
nonisolated struct AskVerdict: Sendable {
    /// The domain's policy.
    let policy: AskGroundingPolicy
    /// The app retrieved for this conversation (`AskConversation.appRetrieved`),
    /// so it is grounded before its first snapshot.
    let appRetrieved: Bool
    /// The question follows up on rows the thread has read, which can ground
    /// it with no call of its own.
    let isFollowUp: Bool

    /// Whether prose draws from its first snapshot: grounded already when the
    /// app retrieved for this conversation, and under a policy that keeps
    /// answers nothing grounded, since then no prose is discarded for want
    /// of grounding and none need wait for it.
    ///
    /// **A follow-up starts unlatched, like a first turn.** It draws from its
    /// first tool call, or from the first snapshot that names a row the
    /// thread has read. Started grounded on the strength of the kept
    /// transcript, its prose would stream from the first token and the verdict
    /// could still discard it, so the reader would watch an answer arrive and
    /// then a failure land under it. An answer that would be discarded never
    /// draws at all.
    var startsGrounded: Bool { appRetrieved || policy == .notRequired }

    /// Whether a streamed `partial` shows the answer will be grounded: a call
    /// was made, or a follow-up read a row or names one, by a mention the rest
    /// of the stream can't unmake.
    func latches<Row: AskRow>(on partial: String?, called: Bool, turnRows: [Row], threadRows: [Row]) -> Bool {
        called || (isFollowUp && (!turnRows.isEmpty || Self.partial(partial, namesOneOf: threadRows)))
    }

    /// Whether the finished `prose` is grounded: by the app's search, by one
    /// of the generation's `calls`, or, for a follow-up, by a row it read or
    /// one of `rows` it names, `rows` being the turn's, or the thread's where
    /// it read none (`AskCollector.groundingRows`).
    func isGrounded<Row: AskRow>(_ prose: String, calls: Int, turnRows: [Row], rows: [Row]) -> Bool {
        appRetrieved || calls > 0 || (isFollowUp && (!turnRows.isEmpty || Self.prose(prose, namesOneOf: rows)))
    }

    /// What the domain's policy keeps: a grounded answer, or under
    /// `.notRequired` any answer, which then records that nothing grounded it.
    func keeps(grounded: Bool) -> Bool { grounded || policy == .notRequired }

    /// What grounded an answer, as the log says and the answer records. A
    /// follow-up is grounded by the thread only when the verdict says so: one
    /// discarded as ungrounded says `.nothing`, as does one `.notRequired`
    /// keeps that nothing grounded.
    func source(calls: Int, isGrounded: Bool) -> AskGrounding {
        if appRetrieved { return .appRetrieved }
        if calls > 0 { return .toolCall }
        return isFollowUp && isGrounded ? .followUp : .nothing
    }

    /// Whether a follow-up's prose names something the thread has read — the
    /// weaker of the two ways a follow-up can be grounded, and the one that
    /// lets "which of those is on vinyl?" pass without a second search.
    private static func prose<Row: AskRow>(_ text: String, namesOneOf rows: [Row]) -> Bool {
        guard !text.isEmpty else { return false }
        return !AskAnswer<Row>.mentioned(in: text, among: rows).isEmpty
    }

    /// `prose(_:namesOneOf:)` asked of a streamed partial, counting only
    /// a mention no later snapshot can unmake.
    ///
    /// A title shorter than `AskAnswer.wholeWordBelow` is a mention only as a
    /// whole word, and a partial's end is not yet the end of a word: "Go"
    /// ends "You might like Go", and a snapshot later it is inside "Gothic",
    /// where the verdict on the finished answer finds nothing. Latched on the
    /// first, the prose would draw and then fail as ungrounded under it
    /// (house rule 2). So the partial is read twice, as it stands and with a
    /// letter after it, and a row counts only when both reads name it: a
    /// mention the letter unmakes is one the next snapshot can, and one the
    /// letter completes is in the second read alone. Every other mention
    /// has both its neighbours already, and keeps them.
    private static func partial<Row: AskRow>(_ partial: String?, namesOneOf rows: [Row]) -> Bool {
        guard let partial, !partial.isEmpty else { return false }
        let named = AskAnswer<Row>.mentioned(in: partial, among: rows)
        // Nothing named as it stands, nothing to settle: the second read is
        // spent only on a partial that might latch.
        guard !named.isEmpty else { return false }
        let settled = Set(AskAnswer<Row>.mentioned(in: partial + "x", among: rows).map(\.id))
        return named.contains { settled.contains($0.id) }
    }
}

#endif
