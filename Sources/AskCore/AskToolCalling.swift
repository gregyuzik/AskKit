#if canImport(FoundationModels) && !os(tvOS)

import FoundationModels

/// The tool calling one request asks of the model on a session built from
/// `AskToolCallingProfile`: whether it has to call a tool before it may
/// answer, how many calls it may make, and how many it has made. The profile
/// reads it before each step of the request, so the mode can change inside
/// one request, after a tool call, which `GenerationOptions.toolCallingMode`
/// can't: a request asked `.required` that way calls tools until the turn's
/// deadline (the architecture trial's arm T, 23 and 26 calls and no answer).
///
/// `AppleAskSession` writes a new one before each request, from
/// `AskGenerationRequest.requiresToolCall` and `maximumToolCalls`, so nothing
/// a request asked carries over into the next, and the profile counts the
/// request's calls into it as they are made.
nonisolated struct AskToolCalling: Sendable, Equatable {
    /// The request has to call a tool before it may answer: `.required`
    /// until its first call, `.allowed` after it.
    var requiresToolCall = false
    /// The most tool calls the request may make: from that many on its tools
    /// are `.disallowed`, so the model answers from what they found. Nil: no
    /// limit.
    var maximumToolCalls: Int?
    /// The tool calls the request has made so far.
    var calls = 0

    /// The mode the model's next step is offered its tools in. Nil where the
    /// request asked neither a call nor a limit, so such a request runs as a
    /// session with no profile does.
    var mode: GenerationOptions.ToolCallingMode? {
        if let maximumToolCalls, calls >= maximumToolCalls { return .disallowed }
        if requiresToolCall { return calls == 0 ? .required : .allowed }
        return nil
    }
}

nonisolated extension SessionPropertyValues {
    /// The newest request's tool calling (`AskToolCalling`).
    @SessionPropertyEntry var askToolCalling: AskToolCalling = AskToolCalling()
}

/// An on-device session's profile: its instructions and tools on `model`,
/// with the tool calling each request asks (`AskToolCalling`), switched as
/// the request's calls are made.
///
/// **Why a profile.** Under `.retrieval` and `.toolCall` a fresh session's
/// first answer used to be written before anything was read, then thrown
/// away and asked again with rows the app found (the grounded retry), about
/// 8 s for a Japanese question. A request that has to call a tool before it
/// answers is grounded by the time it writes, at 0.58× that time in Japanese
/// and 0.95× in English, 60 of 60 first asks grounded and ended by themselves
/// (the architecture trial's arm Tp and its re-measure).
nonisolated struct AskToolCallingProfile: LanguageModelSession.DynamicProfile {
    let model: any LanguageModel
    let tools: [any Tool]
    let instructions: String
    private let state = LanguageModelSession.SessionProperty(\.askToolCalling)

    init(model: any LanguageModel, tools: [any Tool], instructions: String) {
        self.model = model
        self.tools = tools
        self.instructions = instructions
    }

    var body: some LanguageModelSession.DynamicProfile {
        LanguageModelSession.Profile {
            Instructions(instructions)
            tools
        }
        .model(model)
        .toolCallingMode(state.wrappedValue.mode)
        .onToolCall { state.wrappedValue.calls += 1 }
    }

    /// Whether a session for `model` and `tools` is built from this profile:
    /// only with a tool to call, on a model that calls tools. Otherwise the
    /// session is built as before, and a request's tool calling is never
    /// asked of it, so a first answer that reads nothing gets the grounded
    /// retry as it always has.
    static func applies(to model: some LanguageModel, tools: [any Tool]) -> Bool {
        !tools.isEmpty && model.capabilities.contains(.toolCalling)
    }
}

#endif
