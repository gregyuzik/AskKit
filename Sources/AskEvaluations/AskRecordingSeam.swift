#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

@_spi(AskKitInternal) import AskCore
import Foundation
import FoundationModels
import Synchronization

/// Takes down what a turn asks of a model and what comes back, for
/// `AskTurnRecord`.
///
/// The engine is the app's own, unchanged. It is handed a seam that passes
/// everything on to the real one and notes it on the way
/// (`AskRecordingSeam`), and a log that keeps its lines.
nonisolated final class AskTurnRecorder: AskReasonedLogSink {
    /// What a turn did, as it was taken down.
    struct Notes: Sendable {
        var generations: [AskTurnRecord.Generation] = []
        /// The tool calls of those generations, as the framework gave them,
        /// which Apple's evaluator reads.
        var calls: [Transcript.ToolCall] = []
        var outputs: [Transcript.ToolOutput] = []
        var stats: AskTurnStats?
        var log: [String] = []
        /// The line on the tier the turn runs on, which every turn has.
        var tierChoice: String?
        /// The line that says the instructions name a tool the session lacks.
        var missingTool: String?
    }

    private struct State {
        var notes = Notes()
        /// The tasks passing a stream on, which end just after the engine has
        /// read what it wants.
        var relays: [Task<Void, Never>] = []
    }

    private let state = Mutex(State())

    /// What the turn that just ended did. The next turn starts with nothing.
    func take() async -> Notes {
        // A stream the engine let go of, at a deadline or a runaway, is still
        // being closed here, and its tool calls noted.
        for relay in state.withLock({ $0.relays }) { await relay.value }
        return state.withLock { state in
            defer { state = State() }
            return state.notes
        }
    }

    /// Notes a request, and gives the place it has among the turn's.
    func begin(_ generation: AskTurnRecord.Generation) -> Int {
        state.withLock { state in
            state.notes.generations.append(generation)
            return state.notes.generations.count - 1
        }
    }

    /// Notes how the request at `index` ended.
    func end(_ index: Int, entries: [Transcript.Entry] = [], reply: String? = nil, error: (any Error)? = nil) {
        var calls: [Transcript.ToolCall] = []
        var outputs: [Transcript.ToolOutput] = []
        for entry in entries {
            switch entry {
            case .toolCalls(let made): calls += Array(made)
            case .toolOutput(let output): outputs.append(output)
            default: break
            }
        }
        state.withLock { state in
            guard state.notes.generations.indices.contains(index) else { return }
            state.notes.calls += calls
            state.notes.outputs += outputs
            state.notes.generations[index].toolCalls = Self.pair(calls, with: outputs)
            state.notes.generations[index].reply = reply
            state.notes.generations[index].error = error.map { AskTriage.tag(for: $0) }
        }
    }

    func keep(_ relay: Task<Void, Never>) {
        state.withLock { $0.relays.append(relay) }
    }

    /// Each call with what it returned: by the call's own id, or, where an
    /// output has an id of its own, the next one the same tool returned.
    private static func pair(
        _ calls: [Transcript.ToolCall], with outputs: [Transcript.ToolOutput]
    ) -> [AskTurnRecord.ToolCall] {
        var left = outputs
        let ids = Set(calls.map(\.id))
        return calls.map { call in
            let index = left.firstIndex { $0.id == call.id }
                ?? left.firstIndex { $0.toolName == call.toolName && !ids.contains($0.id) }
            let output = index.map { left.remove(at: $0) }
            return AskTurnRecord.ToolCall(
                name: call.toolName, arguments: call.arguments.jsonString, output: output.map(Self.text(of:))
            )
        }
    }

    private static func text(of output: Transcript.ToolOutput) -> String {
        output.segments.map { segment in
            switch segment {
            case .text(let text): text.content
            case .structure(let structure): structure.content.jsonString
            default: "(not text)"
            }
        }.joined(separator: "\n")
    }

    // MARK: - The engine's log

    func turn(_ stats: AskTurnStats) {
        state.withLock { $0.notes.stats = stats }
    }

    func routing(_ line: String) {
        state.withLock { $0.notes.log.append(line) }
    }

    func routing(_ line: String, reason: AskRoutingReason) {
        state.withLock { state in
            switch reason {
            case .tierChosen: state.notes.tierChoice = line
            case .missingTool:
                state.notes.missingTool = line
                state.notes.log.append(line)
            }
        }
    }

    func discard(_ discard: AskDiscard) {
        let said = discard.text.isEmpty ? "" : ": \(discard.text)"
        state.withLock { $0.notes.log.append("threw an answer away, \(discard.reason.rawValue)\(said)") }
    }
}

/// The app's seam, or AskKit's, with every session it makes taken down.
nonisolated struct AskRecordingSeam: AskModelSeam {
    let base: any AskModelSeam
    let recorder: AskTurnRecorder
    /// Whose phone or Mac the question is asked on (`AskSample.locale`). The
    /// engine has it too, for the instructions' opening.
    let locale: Locale?

    var status: AskModelStatus { base.status }

    /// The base's states, with each tier asked whether it writes the reader's
    /// language and not the tests' own. A language no tier writes is a
    /// question no model can serve.
    func tierStates() async -> [AskTierState] {
        let states = await base.tierStates()
        guard let locale else { return states }
        var read: [AskTierState] = []
        for state in states {
            let named = await answerLanguage(for: state.tier)
            read.append(AskTierState(
                tier: state.tier, speaksLanguage: Self.isEnglish(locale) || named != nil,
                quotaReached: state.quotaReached, isCooled: state.isCooled, unavailability: state.unavailability
            ))
        }
        return read
    }

    func makeSession(tier: AskTier, tools: [any Tool], instructions: String) async throws -> AskSessionBox? {
        guard let box = try await base.makeSession(tier: tier, tools: tools, instructions: instructions) else { return nil }
        let request = AskTurnRecord.Generation(
            purpose: .answer, tier: box.tier, instructions: instructions, tools: tools.map(\.name), prompt: ""
        )
        return AskSessionBox(
            session: AskRecordingSession(base: box.session, recorder: recorder, request: request), tier: box.tier
        )
    }

    func noteTransportFailure(on tier: AskTier) async { await base.noteTransportFailure(on: tier) }

    func withGeneration<T: Sendable>(
        onDevice: Bool, _ body: nonisolated(nonsending) @Sendable () async throws -> T
    ) async throws -> T {
        try await base.withGeneration(onDevice: onDevice, body)
    }

    func refreshStatus() async { await base.refreshStatus() }

    func showLimitIncrease() async { await base.showLimitIncrease() }

    // MARK: - The reader's locale

    func answerLanguage(for tier: AskTier) async -> String? {
        guard let locale else { return await base.answerLanguage(for: tier) }
        #if os(watchOS)
        // The seam that knows the languages isn't on the watch, where no
        // question is answered.
        return await base.answerLanguage(for: tier)
        #else
        // Only AskKit's own seam can be asked for another locale. An app's is
        // taken to write the language: `AskModelSeam` has no such question.
        if let apple = base as? AppleModelSeam { return await apple.answerLanguage(for: tier, locale: locale) }
        return AppleModelSeam.languageName(for: locale)
        #endif
    }

    private static func isEnglish(_ locale: Locale) -> Bool { locale.language.languageCode?.identifier == "en" }
}

/// A session, with each request it is sent and each tool call it makes taken
/// down. Everything else passes straight through.
///
/// A requirement added to `AskSession` with a default has to be passed on here
/// by hand, as in `AskGatedSession`: the compiler doesn't ask for it, and the
/// default would answer for the session underneath.
nonisolated struct AskRecordingSession: AskSession {
    let base: any AskSession
    let recorder: AskTurnRecorder
    /// A request of this session with its prompt left out: the tier, the
    /// instructions and the tools are the session's, the same every time.
    let request: AskTurnRecord.Generation

    func stream(_ request: AskGenerationRequest) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        relay(base.stream(request), prompt: request.prompt, images: request.images)
    }

    func stream(
        prompt: String, images: [AskImageAttachment], temperature: Double, reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool, shape: AskReplyShape
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        relay(base.stream(
            prompt: prompt, images: images, temperature: temperature, reasoningLevel: reasoningLevel,
            includeSchemaInPrompt: includeSchemaInPrompt, shape: shape
        ), prompt: prompt, images: images)
    }

    func stream(
        prompt: String, images: [AskImageAttachment], temperature: Double, reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        relay(base.stream(
            prompt: prompt, images: images, temperature: temperature, reasoningLevel: reasoningLevel,
            includeSchemaInPrompt: includeSchemaInPrompt
        ), prompt: prompt, images: images)
    }

    func stream(
        prompt: String, temperature: Double, reasoningLevel: AskReasoningLevel?, includeSchemaInPrompt: Bool
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        relay(base.stream(
            prompt: prompt, temperature: temperature, reasoningLevel: reasoningLevel,
            includeSchemaInPrompt: includeSchemaInPrompt
        ), prompt: prompt, images: [])
    }

    /// Passes `snapshots` on, then notes the tool calls behind them.
    ///
    /// The stream is made by the caller, in the task that reads it, because
    /// that is where `AppleAskSession` looks for the generation gate it runs
    /// under. The calls are read as each stream ends, since a session keeps
    /// only its newest request's.
    private func relay(
        _ snapshots: AsyncThrowingStream<AskReplySnapshot, any Error>, prompt: String, images: [AskImageAttachment]
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        let index = begin(.answer, prompt: prompt, images: images)
        let (passedOn, continuation) = AsyncThrowingStream<AskReplySnapshot, any Error>.makeStream()
        let relay = Task {
            do {
                for try await snapshot in snapshots { continuation.yield(snapshot) }
                recorder.end(index, entries: await base.newestToolEntries() ?? [])
                continuation.finish()
            } catch {
                recorder.end(index, entries: await base.newestToolEntries() ?? [], error: error)
                continuation.finish(throwing: error)
            }
        }
        recorder.keep(relay)
        continuation.onTermination = { _ in relay.cancel() }
        return passedOn
    }

    private func begin(
        _ purpose: AskTurnRecord.Generation.Purpose, instructions: String? = nil, prompt: String,
        images: [AskImageAttachment] = []
    ) -> Int {
        var generation = request
        generation.purpose = purpose
        generation.prompt = prompt
        generation.photos = images.map(\.label)
        if let instructions {
            // A planner is a session of its own, and has no tools.
            generation.instructions = instructions
            generation.tools = []
        }
        return recorder.begin(generation)
    }

    func plan<Arguments: Generable & Sendable>(
        _ type: Arguments.Type, instructions: String, prompt: String
    ) async throws -> Arguments {
        let index = begin(.plan, instructions: instructions, prompt: prompt)
        return try await noting(index) { try await base.plan(type, instructions: instructions, prompt: prompt) }
    }

    func respond<Content: Generable & Sendable>(
        _ type: Content.Type, images: [AskImageAttachment], prompt: String, temperature: Double,
        reasoningLevel: AskReasoningLevel?
    ) async throws -> Content {
        let index = begin(.refine, prompt: prompt, images: images)
        return try await noting(index) {
            try await base.respond(
                type, images: images, prompt: prompt, temperature: temperature, reasoningLevel: reasoningLevel
            )
        }
    }

    private func noting<Content: Generable & Sendable>(
        _ index: Int, _ request: () async throws -> Content
    ) async throws -> Content {
        do {
            let reply = try await request()
            recorder.end(index, reply: reply.generatedContent.jsonString)
            return reply
        } catch {
            recorder.end(index, error: error)
            throw error
        }
    }

    // MARK: - Passed straight through

    func toolCallCount() async -> Int { await base.toolCallCount() }

    func usage() async -> AskUsage? { await base.usage() }

    func contextSize() async -> Int? { await base.contextSize() }

    func prewarm(promptPrefix: String) async { await base.prewarm(promptPrefix: promptPrefix) }

    func feedbackAttachment(sentiment: AskFeedback.Sentiment) async -> Data? {
        await base.feedbackAttachment(sentiment: sentiment)
    }

    func seed(_ record: [AskExchange]) async -> Bool { await base.seed(record) }

    func newestToolEntries() async -> [Transcript.Entry]? { await base.newestToolEntries() }

    func tokenCount(of entries: [Transcript.Entry]) async -> Int? { await base.tokenCount(of: entries) }

    func fixedTokenCost(for shape: AskReplyShape) async -> Int? { await base.fixedTokenCost(for: shape) }
}

#if os(watchOS)
/// A seam with no model behind it, for a watch, where AskKit has none.
nonisolated struct AskNoModelSeam: AskModelSeam {
    let status: AskModelStatus

    func tierStates() async -> [AskTierState] { [] }

    func makeSession(tier: AskTier, tools: [any Tool], instructions: String) async throws -> AskSessionBox? { nil }

    func noteTransportFailure(on tier: AskTier) async {}

    func withGeneration<T: Sendable>(
        onDevice: Bool, _ body: nonisolated(nonsending) @Sendable () async throws -> T
    ) async throws -> T {
        try await body()
    }

    func refreshStatus() async {}
}
#endif

#endif
