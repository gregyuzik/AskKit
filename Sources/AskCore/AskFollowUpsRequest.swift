#if canImport(FoundationModels) && !os(tvOS)

import FoundationModels

/// The follow-ups of an answer a runaway left with none, asked of a fresh
/// session once the answer is kept (#145).
///
/// **When.** On device the engine stops a runaway where it shows, and the
/// answer cap ends one that stalls, and either keeps a finished answer with
/// the follow-ups the model had finished (`AskRunaway`). Stopped or capped in
/// its prose, or in its first follow-up, it finished none, and an answer with
/// no chips leaves the reader nothing to tap next. So the engine asks for
/// them on their own: two questions, from a new session with no tools and
/// none of the conversation (`AskSession.plan(_:instructions:prompt:)`),
/// told only the question and the answer as kept. Private Cloud Compute has
/// no cap, and its runaways aren't stopped, so it never asks.
///
/// **Measured before it was built.** In #145's first rule run, asked so after
/// every Japanese answer a runaway left with no chips, it took 1.1 s on
/// average and gave two clean follow-ups in Japanese in 52 of 60.
///
/// **Nothing is taken back** (house rule 5): it runs once the answer's prose
/// is drawn, the answer lands with what it gave, and a request that fails,
/// or that the turn's deadline ends, leaves the answer as it was, with none.
nonisolated enum AskFollowUpsRequest {
    /// The request's instructions, in English as the domain's are, after
    /// Apple's opening for the answer's language (`AskPrompt.instructions`).
    static let instructions = """
        You suggest follow-up questions. Write exactly two short questions that the reader could ask next \
        about the answer they were given.
        """

    /// The request's prompt: the reader's question and the answer they were
    /// given, each with any of AskKit's fence tags redacted.
    static func prompt(question: String, answer: String) -> String {
        "The reader asked: \(AskPrompt.sanitizeForFence(question))\n"
            + "They were told: \(AskPrompt.sanitizeForFence(answer))"
    }
}

/// What `AskFollowUpsRequest` asks the model to write. MODEL OUTPUT, read as
/// any reply's follow-ups are (`AskReplyReader.chips(_:)`).
@Generable
nonisolated struct AskFollowUpsReply: Sendable {
    /// Exactly two, as `AskReply.followUps` are. "Managing the context window",
    /// *Ask the model for less content*: "For `Generable` arrays, add an
    /// `@Guide` macro that specifies a `maximumCount(_:)` to limit the number of
    /// items the model produces." Its instructions ask for two as well.
    @Guide(description: "Two short questions the reader could ask next", .count(2))
    var followUps: [String]
}

#endif
