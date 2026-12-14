#if canImport(FoundationModels) && !os(tvOS)

import FoundationModels
import Synchronization

/// The tool calling one request asks of the model on a session built from
/// `AskToolCallingProfile`: whether it has to call a tool before it may
/// answer, how many calls it may make, and how many it has made. The profile
/// reads it before each step of the request, so the mode can change inside
/// one request, after a tool call, which `GenerationOptions.toolCallingMode`
/// can't: a request asked `.required` that way calls tools until the turn's
/// deadline (the architecture trial's arm T, 23 and 26 calls and no answer).
///
/// `AppleAskSession` writes a new one before each request, from
/// `AskGenerationRequest.requiresToolCall`, `maximumToolCalls` and
/// `toolsAfterFirstCalls`, so nothing a request asked carries over into the
/// next, and the profile counts the request's calls into it as they are made.
///
/// **The mode changes only between steps.** A step's calls are all made
/// before the profile reads the mode again, so a step that calls seven times
/// at once makes seven: the limit itself binds where the calls run, in
/// `AskLimitedTool`.
nonisolated struct AskToolCalling: Sendable, Equatable {
    /// The request has to call a tool before it may answer: `.required`
    /// until its first call, `.allowed` after it.
    var requiresToolCall = false
    /// The most tool calls the request may make: from that many on its tools
    /// are `.disallowed`, so the model answers from what they found. Nil: no
    /// limit.
    var maximumToolCalls: Int?
    /// The tools that propose a change, by name, when the request reads in one
    /// step: after the step that first calls a tool, the rest are off. Nil:
    /// every tool stays on.
    ///
    /// These stay for one more step, `.required`, where a read said it was for
    /// a change (`readsForChange`) and none of them has been called. Otherwise
    /// they are `.disallowed` too, and the model answers from what it has.
    var toolsAfterFirstCalls: Set<String>?
    /// The request ends at the step that puts a card up
    /// (`AskGenerationRequest.endsAtCard`).
    var endsAtCard = false
    /// The tool calls the request has made so far: the profile sets it, and
    /// the two below, from its `AskToolCallBudget` before it reads `mode`, and
    /// never stores them back.
    var calls = 0
    /// The tools those calls were to, by name.
    var called: Set<String> = []
    /// A call said it read for a change (`AskToolContext.readsForChange()`).
    var readsForChange = false

    /// The mode the model's next step is offered its tools in. Nil where the
    /// request asked neither a call nor a limit, so such a request runs as a
    /// session with no profile does.
    var mode: GenerationOptions.ToolCallingMode? {
        if let maximumToolCalls, calls >= maximumToolCalls { return .disallowed }
        if calls > 0, let toolsAfterFirstCalls {
            let canOffer = !toolsAfterFirstCalls.isEmpty && toolsAfterFirstCalls.isDisjoint(with: called)
            return readsForChange && canOffer ? .required : .disallowed
        }
        if requiresToolCall { return calls == 0 ? .required : .allowed }
        return nil
    }

    /// Whether the model's next step is offered the tool named `name`.
    func offers(_ name: String) -> Bool {
        calls == 0 || toolsAfterFirstCalls?.contains(name) ?? true
    }
}

nonisolated extension SessionPropertyValues {
    /// The newest request's tool calling (`AskToolCalling`).
    @SessionPropertyEntry var askToolCalling: AskToolCalling = AskToolCalling()
}

/// One request's tool calls, counted under one lock: the calls the model
/// made, which set the profile's mode for the next step, and the places the
/// calls that ran took, which every tool of a session built from
/// `AskToolCallingProfile` takes before it runs the host's tool
/// (`AskLimitedTool`).
///
/// **Why the limit binds here, and not in the profile.** The profile turns a
/// request's tools off only between steps, and a step's parallel calls all
/// run: in the final rule run 33 of 314 asks passed the limit of 3, with a
/// median of 4 calls, and one English follow-up made 19 in one step and took
/// 21.9 s.
///
/// **Why the calls are counted here, and not in the session property.** A
/// step's parallel calls reach the profile's `onToolCall` at once, and an
/// increment of the property from each loses some: seven calls at once were
/// counted as two, and the next step was offered its tools again (measured
/// with a scripted model on SDK 27.2). They are counted by their IDs, so a
/// call reported twice counts once.
///
/// One per session, begun again before each request
/// (`AppleAskSession.stream(_:)`, and a refine pass with no limit), which the
/// engine's one-request-at-a-time order keeps from overlapping. Taking a
/// place is one check and one count under one lock, so calls that run at
/// once can't all pass the check before any counts.
nonisolated final class AskToolCallBudget: Sendable {
    private struct State {
        var limit: Int?
        var taken = 0
        var made: Set<String> = []
        var called: Set<String> = []
        var readsForChange = false
        var holder: AskGenerationHolder?
        var endsAtCard = false
        var cardIsUp = false
        var outputs: [Transcript.ToolOutput] = []
    }
    private let state = Mutex(State())

    /// A new request's counts, at zero, under `limit`: nil runs every call.
    /// `holder` is the generation gate's holder the request runs under, which
    /// lends its place to the tools' own generations, and nil on Private Cloud
    /// Compute, which holds no gate. `endsAtCard` ends the request at the step
    /// that puts a card up (`noteOutput(_:history:)`).
    func begin(limit: Int?, holder: AskGenerationHolder? = nil, endsAtCard: Bool = false) {
        state.withLock { $0 = State(limit: limit, holder: holder, endsAtCard: endsAtCard) }
    }

    /// The generation gate's holder the request runs under.
    var holder: AskGenerationHolder? {
        state.withLock { $0.holder }
    }

    /// The budget of the tool call this task runs in, or nil outside one: how
    /// a tool's word that it reads for a change reaches its request.
    @TaskLocal static var current: AskToolCallBudget?

    /// The call with this ID, to the tool named `name`, was made: what the
    /// profile's `onToolCall` hears.
    func noteCall(_ id: String, to name: String) {
        state.withLock { state in
            state.made.insert(id)
            state.called.insert(name)
        }
    }

    /// The call running now reads for a change (`AskToolContext.readsForChange()`).
    func noteReadForChange() {
        state.withLock { $0.readsForChange = true }
    }

    /// The call running now put the turn's card up
    /// (`AskCollector.record(proposal:)`).
    func noteCard() {
        state.withLock { $0.cardIsUp = true }
    }

    /// One call of the newest step has its output: what the profile's
    /// `onToolOutput` hears, with the session's history. Throws
    /// `AskCardIsUp` once the step that put a card up has its last.
    ///
    /// **Every call of the step, not the one that offered.** The others may
    /// have read what the card is about, or offered a second one. The history
    /// holds the step's calls before any of them runs, and its outputs only
    /// after this has heard them all (measured with a scripted model on SDK
    /// 27.3), so they are kept here as they come.
    func noteOutput(_ output: Transcript.ToolOutput, history: some Sequence<Transcript.Entry>) throws {
        try state.withLock { state in
            state.outputs.append(output)
            let entries = Array(history)
            guard state.endsAtCard, state.cardIsUp, case .toolCalls(let step)? = entries.last else { return }
            let outputs = state.outputs.filter { output in step.contains { $0.id == output.id } }
            guard outputs.count == step.count else { return }
            let prompt = entries.lastIndex { if case .prompt = $0 { true } else { false } } ?? entries.startIndex
            throw AskCardIsUp(
                toolEntries: AppleAskSession.toolEntries(of: entries[prompt...]) + outputs.map(Transcript.Entry.toolOutput)
            )
        }
    }

    /// `calling` with what the request has done so far.
    func reading(_ calling: AskToolCalling) -> AskToolCalling {
        state.withLock { state in
            var calling = calling
            calling.calls = state.made.count
            calling.called = state.called
            calling.readsForChange = state.readsForChange
            return calling
        }
    }

    /// Takes one call's place: true when the request may still run one,
    /// false once it has run `limit`.
    func take() -> Bool {
        state.withLock { state in
            if let limit = state.limit, state.taken >= limit { return false }
            state.taken += 1
            return true
        }
    }

    /// `tool`, its calls counted here.
    func limiting(_ tool: some Tool) -> any Tool {
        AskLimitedTool(base: tool, budget: self)
    }
}

/// What ends a request at the step that put a card up: `AppleAskSession`
/// catches it and ends the stream with no error.
///
/// Apple's way to end a request at a tool is an error. "Composing dynamic
/// sessions with instructions and profiles", *Respond to life cycle events*:
/// "Throwing an error inside a life cycle callback propagates to the caller's"
/// call. Its other exit, a tool that throws ("FoundationModels Extended API
/// Documentation", *Tool Calling Mode and Transcript Error Handling*), would
/// cut off the calls made beside it.
nonisolated struct AskCardIsUp: Error {
    /// The request's tool calls and outputs, which no snapshot carries: the
    /// session sends its first once the model writes.
    let toolEntries: [Transcript.Entry]
}

/// A host's tool as the model meets it, held to its request's limit: its
/// name, description and arguments are the host's tool's, and a call within
/// the limit runs it and returns what it returns. A call past the limit,
/// one of a step's parallel calls included, never runs it, and returns
/// `AskContinuation.toolCallLimitLine` instead, so the model answers from
/// what the calls before it found.
///
/// Its output is a `Prompt`, since the line and the host's output can be of
/// different types: the host's output goes in as its own
/// `promptRepresentation`, the form every tool output reaches the
/// transcript in, so a call that runs leaves the same text there
/// (`AppleAskSessionTests`).
///
/// **The host's tool is held by reference** (`Held`). Stored in a property
/// of this one, the session finds it as a tool of its own: every call then
/// reached the profile's `onToolCall` twice, under the one call's ID
/// (measured with a scripted model on SDK 27.2). Held in a class, it is
/// found only as this tool, and each call is reported once.
nonisolated struct AskLimitedTool<Base: Tool>: Tool {
    typealias Arguments = Base.Arguments
    typealias Output = Prompt

    /// The host's tool, in a class the session doesn't look into.
    nonisolated final class Held: Sendable {
        let tool: Base
        init(_ tool: Base) { self.tool = tool }
    }

    private let held: Held
    let budget: AskToolCallBudget

    init(base: Base, budget: AskToolCallBudget) {
        self.held = Held(base)
        self.budget = budget
    }

    var name: String { held.tool.name }
    var description: String { held.tool.description }
    var parameters: GenerationSchema { held.tool.parameters }
    var includesSchemaInInstructions: Bool { held.tool.includesSchemaInInstructions }

    /// A call within the limit borrows the turn's place at the generation
    /// gate, for a tool that asks the model (`AskGenerationHolder.lending(_:)`),
    /// and runs where it can say what it reads for (`AskToolContext.readsForChange()`).
    @concurrent func call(arguments: Base.Arguments) async throws -> Prompt {
        guard budget.take() else { return Prompt(AskContinuation.toolCallLimitLine) }
        return try await AskToolCallBudget.$current.withValue(budget) {
            guard let holder = budget.holder else {
                return try await held.tool.call(arguments: arguments).promptRepresentation
            }
            return try await holder.lending { try await held.tool.call(arguments: arguments).promptRepresentation }
        }
    }
}

/// A session's profile, on either tier: its instructions and tools on `model`,
/// with the tool calling each request asks (`AskToolCalling`), switched as
/// the request's calls are made, and each tool held to the request's limit
/// where its calls run (`AskLimitedTool`). Both counts are `budget`'s.
///
/// **Apple's sample, in its shape.** "Expanding generation with tool
/// calling", *Configure the tool calling mode*: "The following changes the
/// mode from `required` to `allowed` after the first tool call, which lets
/// the model produce a final response", with `RecipeDynamicProfile`'s
/// `Profile { … }.toolCallingMode(toolCallCount < 1 ? .required : .allowed)`
/// and `.onToolCall { toolCallCount += 1 }`. Two departures, each measured:
/// the calls are counted in `budget`, not the session property (parallel
/// calls lost increments), and the request's limit turns the mode to
/// `.disallowed`, the page's other exit ("changing the mode dynamically").
/// A request that asks neither runs in the default, `.allowed`: "By
/// default, the model decides whether to call a tool based on the prompt".
///
/// **Why a profile.** Under `.retrieval` and `.toolCall` a fresh session's
/// first answer used to be written before anything was read, then thrown
/// away and asked again with rows the app found (the grounded retry), about
/// 8 s for a Japanese question. A request that has to call a tool before it
/// answers is grounded by the time it writes, at 0.58× that time in Japanese
/// and 0.95× in English, 60 of 60 first asks grounded and ended by themselves
/// (the architecture trial's arm Tp and its re-measure).
///
/// **On both tiers.** `model` is the tier's, as Apple's Origami sample builds
/// every mode from one `DynamicProfile` and picks the model per profile
/// (`OrchestratorProfile`'s `.model(serverModel)`); `RecipeDynamicProfile`
/// names no tier. Private Cloud Compute's requests ask no limit
/// (`maximumToolCalls`), so there the tools stay allowed after the first
/// call, as they always were.
nonisolated struct AskToolCallingProfile: LanguageModelSession.DynamicProfile {
    let model: any LanguageModel
    let tools: [any Tool]
    let instructions: String
    let budget: AskToolCallBudget
    private let state = LanguageModelSession.SessionProperty(\.askToolCalling)
    private let history = LanguageModelSession.SessionProperty(\.history)

    init(model: any LanguageModel, tools: [any Tool], instructions: String, budget: AskToolCallBudget) {
        self.model = model
        self.tools = tools.map { budget.limiting($0) }
        self.instructions = instructions
        self.budget = budget
    }

    /// Read before each step: the request's asks from the session property,
    /// what it has called so far from the budget.
    var body: some LanguageModelSession.DynamicProfile {
        let calling = budget.reading(state.wrappedValue)
        return LanguageModelSession.Profile {
            Instructions(instructions)
            tools.filter { calling.offers($0.name) }
        }
        .model(model)
        .toolCallingMode(calling.mode)
        .onToolCall { [budget] call in budget.noteCall(call.id, to: call.toolName) }
        .onToolOutput { [budget, history] _, output in
            try budget.noteOutput(output, history: history.wrappedValue)
        }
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
