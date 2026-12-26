#if canImport(FoundationModels) && !os(tvOS)

public import Foundation
public import FoundationModels
import Synchronization

/// `AskSession` over a real `LanguageModelSession`.
///
/// One request at a time on the session, which the engine's own
/// serialization keeps true. Plain `Sendable`: on SDK 27 `LanguageModelSession`
/// is `Sendable`, and every stored property here is a `let` of a `Sendable`
/// type.
///
/// Public for a host whose own model router builds its sessions: its
/// `AskModelSeam.makeSession` wraps each one in this and keeps the streaming,
/// the photo prompt, the planner, the usage reading and the feedback
/// attachment `AppleModelSeam` uses.
///
/// **The tool calling a request asks is held only on a session the seam
/// built.** On either tier, with a tool to call, `AppleModelSeam` builds its
/// session from `AskToolCallingProfile`, which holds a request to a tool call
/// until its first (`AskGenerationRequest.requiresToolCall`), turns its
/// tools off at its `maximumToolCalls`, and runs no call past them, a step's
/// parallel calls included (`AskLimitedTool`). A session wrapped through the
/// public initializer, a host router's, streams every request without them,
/// as before.
///
/// Behind the Foundation Models platform gate alone, not the seam's stricter
/// one: it names nothing the watch's SDK marks unavailable, so it builds on
/// watchOS too, where `AppleModelSeam` doesn't.
nonisolated public final class AppleAskSession: AskSession, Sendable {
    private let session: LanguageModelSession
    /// The model's context window, read by the seam when it built this
    /// session — see `contextSize()`.
    private let window: Int?
    /// Builds a tool-free planner on the model this session runs on. Supplied by
    /// the seam, which owns model construction and the entitlement check.
    private let makePlanner: @Sendable (String) -> LanguageModelSession
    /// Hands every raw failure back to the seam that built this session, before
    /// the engine triages it: a spent quota's reset and a rate limit's are on
    /// the SDK's error and nowhere else. Nil for an on-device session.
    private let noteFailure: (@Sendable (any Error) async -> Void)?
    /// The most tokens one answer — a streamed turn or a refine pass — may run
    /// to, or nil for the model's whole window. The on-device session's is
    /// `AskContinuation.onDeviceAnswerCap`; Private Cloud Compute's is nil.
    private let answerCap: Int?
    /// The same for the planner's reply (`AskContinuation.onDevicePlanCap`).
    private let planCap: Int?
    /// The newest response's token counts — see `usage()`.
    private let newestUsage = Mutex<AskUsage?>(nil)
    /// The tool calls and outputs of the newest streamed generation, as its
    /// snapshots carried them — see `newestToolEntries()`. Emptied as each
    /// generation starts.
    private let toolEntries = Mutex<[Transcript.Entry]>([])
    /// Where the calls of a session built from `AskToolCallingProfile` are
    /// counted against their request's limit (`AskToolCallBudget`): non-nil
    /// only for such a session, so a request's tool calling
    /// (`AskGenerationRequest.requiresToolCall` and `maximumToolCalls`) is
    /// asked of the model, and held, only on a session the seam built, on
    /// either tier. One built any other way, a host router's, streams every
    /// request as it did before.
    private let toolCalls: AskToolCallBudget?
    /// How this session's tokens are counted, by its model's own tokenizer:
    /// non-nil only for an on-device session `AppleModelSeam` built, which
    /// knows the instructions and tools it was built with. A Private Cloud
    /// Compute session, or one wrapped through the public initializer, a
    /// host router's, counts nothing (`tokenCount(of:)`).
    private let counter: AskTokenCounter?

    /// The on-device answer cap `AppleModelSeam` gives its sessions, in
    /// tokens: a guard against a runaway answer in the device's small window,
    /// which the engine's rollover allows for. The SDK stops an answer there
    /// without throwing, so a streamed one that reaches it says so on its last
    /// snapshot (`AskReplySnapshot.reachedTokenCap`), and the engine keeps it,
    /// truncated only where the cap cut its prose with nothing to say the
    /// model ended it; a refine pass's response that reaches it throws. Most
    /// runaways never reach it: the engine stops them where they show
    /// (`AskRunaway`).
    public static let onDeviceAnswerCap = AskContinuation.onDeviceAnswerCap

    /// The on-device planner cap `AppleModelSeam` gives its sessions, in
    /// tokens: a plan is a handful of search arguments. A plan that reaches it
    /// throws, since cut inside its last field it can decode as a finished one.
    public static let onDevicePlanCap = AskContinuation.onDevicePlanCap

    /// A session the engine can run turns on.
    ///
    /// - Parameters:
    ///   - session: the session the turns stream on, built with the tools and
    ///     instructions the seam's `makeSession` was handed.
    ///   - contextSize: the model's context window, read when the session was
    ///     built. Nil leaves the domain's turn count as the only budget.
    ///   - answerCap: the most tokens one answer may run to, or nil for the
    ///     model's whole window. An on-device session takes
    ///     `onDeviceAnswerCap`, which says what reaching it does.
    ///   - planCap: the same for the grounded retry's planner. An on-device
    ///     session takes `onDevicePlanCap`.
    ///   - noteFailure: hears every raw failure before the engine triages it,
    ///     which drops a quota's or a rate limit's reset date
    ///     (`AskTriage.retryAfter(from:)` reads it).
    ///   - makePlanner: a session with no tools, on the same model, with the
    ///     instructions it is handed: the grounded retry plans its search on
    ///     it.
    public init(
        session: LanguageModelSession,
        contextSize: Int?,
        answerCap: Int? = nil,
        planCap: Int? = nil,
        noteFailure: (@Sendable (any Error) async -> Void)? = nil,
        makePlanner: @escaping @Sendable (String) -> LanguageModelSession
    ) {
        self.session = session
        self.window = contextSize
        self.answerCap = answerCap
        self.planCap = planCap
        self.noteFailure = noteFailure
        self.makePlanner = makePlanner
        self.toolCalls = nil
        self.counter = nil
    }

    /// A session the seam built, with the count of its calls where it was
    /// built from `AskToolCallingProfile` (`makeLanguageModelSession`), its
    /// token counter where its model can count (`counter`), and, on Private
    /// Cloud Compute, the seam's ear for its failures (`noteFailure`).
    init(
        session: LanguageModelSession,
        toolCalls: AskToolCallBudget?,
        counter: AskTokenCounter? = nil,
        contextSize: Int?,
        answerCap: Int?,
        planCap: Int?,
        noteFailure: (@Sendable (any Error) async -> Void)? = nil,
        makePlanner: @escaping @Sendable (String) -> LanguageModelSession
    ) {
        self.session = session
        self.window = contextSize
        self.answerCap = answerCap
        self.planCap = planCap
        self.noteFailure = noteFailure
        self.makePlanner = makePlanner
        self.toolCalls = toolCalls
        self.counter = counter
    }

    /// A session on `model` with `tools` and `instructions`, built from
    /// `AskToolCallingProfile` where it applies (a tool to call, on a model
    /// that calls tools), and, where it was, the count its tools take their
    /// places from, for the session that wraps it; nil where it wasn't.
    ///
    /// **A request that fails leaves the transcript as it was**, which the
    /// engine relies on, and which the framework does unless it is told not to:
    /// "`.revertTranscript` (the default) rolls back partial entries from the
    /// failed request, restoring the transcript to its pre-request state"
    /// ("FoundationModels Extended API Documentation", *Tool Calling Mode and
    /// Transcript Error Handling*). So nothing here sets
    /// `transcriptErrorHandlingPolicy`, nor does the profile.
    nonisolated static func makeLanguageModelSession(
        model: some LanguageModel, tools: [any Tool], instructions: String
    ) -> (session: LanguageModelSession, toolCalls: AskToolCallBudget?) {
        guard AskToolCallingProfile.applies(to: model, tools: tools) else {
            return (LanguageModelSession(model: model, tools: tools, instructions: instructions), nil)
        }
        let budget = AskToolCallBudget()
        let profile = AskToolCallingProfile(model: model, tools: tools, instructions: instructions, budget: budget)
        return (LanguageModelSession(profile: profile), budget)
    }

    /// One generation of `AskReply`, with no photos.
    public func stream(
        prompt: String,
        temperature: Double,
        reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        stream(
            prompt: prompt,
            images: [],
            temperature: temperature,
            reasoningLevel: reasoningLevel,
            includeSchemaInPrompt: includeSchemaInPrompt
        )
    }

    /// One generation of `AskReply`, with `images` after the prompt's words:
    /// the shaped stream below, in the full shape.
    public func stream(
        prompt: String,
        images: [AskImageAttachment],
        temperature: Double,
        reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        stream(
            prompt: prompt,
            images: images,
            temperature: temperature,
            reasoningLevel: reasoningLevel,
            includeSchemaInPrompt: includeSchemaInPrompt,
            shape: .full
        )
    }

    /// One generation of the reply `shape` names, `AskReply` or
    /// `AskProseReply`, with `images` after the prompt's words, capped at
    /// `answerCap` tokens: a generation that reaches the cap, which the SDK
    /// ends without an error, says so on its last snapshot
    /// (`AskReplySnapshot.reachedTokenCap`). The snapshots update `usage()` as
    /// they arrive, and a failure goes to `noteFailure` before the stream
    /// throws it. Letting the stream go cancels the generation. Read inside
    /// `AskGenerationGate.run`, the generation gate moves on only once the
    /// generation has returned, not when the reader lets go.
    public func stream(
        prompt: String,
        images: [AskImageAttachment],
        temperature: Double,
        reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool,
        shape: AskReplyShape
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        stream(AskGenerationRequest(
            prompt: prompt,
            images: images,
            temperature: temperature,
            reasoningLevel: reasoningLevel,
            includeSchemaInPrompt: includeSchemaInPrompt,
            shape: shape
        ))
    }

    /// The generation `request` describes, as the shaped stream says, with
    /// its tool calling asked of the model where this session was built from
    /// `AskToolCallingProfile`: required until the request's first call
    /// where it requires one, off from its `maximumToolCalls`-th call on, and
    /// the stream ended at the step that puts a card up where it asks
    /// (`AskGenerationRequest.endsAtCard`). Every request starts its tool calling afresh, so nothing one asked
    /// carries into the next. A session built any other way streams it
    /// without them.
    public func stream(_ request: AskGenerationRequest) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        switch request.shape {
        case .full:
            generate(AskReply.self, request) { reply in
                AskReplySnapshot(
                    answer: reply.answer,
                    questionKind: reply.questionKind,
                    showsEveryMatch: reply.showsEveryMatch,
                    tiles: reply.tiles,
                    followUps: reply.followUps
                )
            }
        case .prose:
            generate(AskProseReply.self, request) { reply in
                AskReplySnapshot(answer: reply.answer, followUps: reply.followUps)
            }
        }
    }

    /// One streamed generation of `type`, each snapshot of it turned into an
    /// `AskReplySnapshot` by `snapshot`.
    private func generate<Reply: Generable>(
        _ type: Reply.Type,
        _ request: AskGenerationRequest,
        snapshot: @escaping @Sendable (Reply.PartiallyGenerated) -> AskReplySnapshot
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        let (prompt, images) = (request.prompt, request.images)
        // The generation gate's holder this stream is read under, if any:
        // read here, in the reader's task, where the holder bound it.
        let holder = AskGenerationHolder.current
        return AsyncThrowingStream { continuation in
            let task = Task { [session, answerCap, self] in
                do {
                    // Nothing of the generation before: this one's entries
                    // come with its own snapshots.
                    self.toolEntries.withLock { $0 = [] }
                    self.beginToolCalling(AskToolCalling(
                        requiresToolCall: request.requiresToolCall, maximumToolCalls: request.maximumToolCalls,
                        toolsAfterFirstCalls: request.toolsAfterFirstCalls, endsAtCard: request.endsAtCard
                    ))
                    let options = GenerationOptions(temperature: request.temperature, maximumResponseTokens: answerCap)
                    let context = ContextOptions(
                        includeSchemaInPrompt: request.includeSchemaInPrompt,
                        reasoningLevel: Self.level(request.reasoningLevel)
                    )
                    // A question with no photo goes as a plain string, so
                    // what a warm session cached is what arrives. One with a
                    // photo puts the words first, for the same cache
                    // (`AskSession` says so).
                    let stream: LanguageModelSession.ResponseStream<Reply>
                    if images.isEmpty {
                        stream = session.streamResponse(
                            to: prompt,
                            generating: type,
                            options: options,
                            contextOptions: context
                        )
                    } else {
                        stream = session.streamResponse(
                            to: Prompt {
                                prompt
                                for attachment in images {
                                    Attachment(attachment.image).label(attachment.label)
                                }
                            },
                            generating: type,
                            options: options,
                            contextOptions: context
                        )
                    }
                    var entriesRead = 0
                    for try await partial in stream {
                        // The exchange's tool calls and outputs, from the
                        // snapshot, which carries this response's entries:
                        // "FoundationModels Extended API Documentation",
                        // *Streaming Responses*:
                        // "`transcriptEntries` is a cumulative
                        // `ArraySlice<Transcript.Entry>` containing all entries
                        // produced so far in this response." Kept here, since
                        // a generation let go of is rolled back out of the
                        // session's transcript, tool entries and all, and read
                        // again only when the response has grown, with no copy
                        // of the session's whole transcript a snapshot.
                        let produced = partial.transcriptEntries
                        if produced.count != entriesRead {
                            entriesRead = produced.count
                            let entries = Self.toolEntries(of: produced)
                            self.toolEntries.withLock { $0 = entries }
                        }
                        // Every snapshot, not only the last: on the device each
                        // one already carries the request's whole input and the
                        // output so far, so a stream the deadline abandons still
                        // leaves its size behind.
                        self.noteUsage(partial.usage)
                        var reply = snapshot(partial.content)
                        // From the output count alone, not `noteUsage`'s
                        // reading: the SDK counts the output as it arrives,
                        // before a provider has reported the input. The last
                        // snapshot carries the count the response ended on.
                        reply.reachedTokenCap = Self.reachedCap(partial.usage.output.totalTokenCount, cap: answerCap)
                        continuation.yield(reply)
                    }
                    continuation.finish()
                } catch let end as AskCardIsUp {
                    // Finished, not failed: the card is the answer. The
                    // session rolls the exchange back, so its entries are kept
                    // here, and no reading of its size is.
                    self.toolEntries.withLock { $0 = end.toolEntries }
                    self.newestUsage.withLock { $0 = nil }
                    continuation.finish()
                } catch {
                    // Before the throw, so the tier is held before the next
                    // read of the tiers can find it servable.
                    await self.noteFailure?(error)
                    continuation.finish(throwing: error)
                }
            }
            // Letting the stream go only cancels this task, and the reader's
            // loop ends at once while `streamResponse` is still unwinding. So
            // the holder waits for the task itself before the generation gate
            // lets the next generation in (`AskGenerationHolder`).
            holder?.adopt(task)
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// A request's tool calling, written where the profile reads it before
    /// the request is sent, and its counts begun at zero under its limit, with
    /// the generation gate's holder it runs under (`AskToolCallBudget`): only
    /// on a session built from `AskToolCallingProfile`.
    private func beginToolCalling(_ calling: AskToolCalling) {
        guard let toolCalls else { return }
        session.properties.askToolCalling = calling
        toolCalls.begin(limit: calling.maximumToolCalls, holder: .current, endsAtCard: calling.endsAtCard)
    }

    private static func level(_ level: AskReasoningLevel?) -> ContextOptions.ReasoningLevel? {
        switch level {
        case .light: .light
        case .moderate: .moderate
        case .deep: .deep
        case nil: nil
        }
    }

    /// The grounded retry's plan: one response of `type` from a new session
    /// with no tools, on this session's model, capped at `planCap` tokens.
    ///
    /// **A plan that reaches the cap throws**, its tag `planCap`
    /// (`AskTriage.tag(for:)`). The SDK ends it there without an error, and
    /// cut inside its last field it can decode as a finished plan:
    /// `{"query":"vinyl reco` decodes as a search for "vinyl reco" (measured
    /// with a scripted provider), which the grounded retry would run as the
    /// planner's choice.
    public func plan<Arguments: Generable & Sendable>(
        _ type: Arguments.Type,
        instructions: String,
        prompt: String
    ) async throws -> Arguments {
        // A session of its own, with NO tools, so the model's only possible
        // reply is the search arguments. On the tier's own model, since the
        // answer it plans for is the one that model will write.
        let planner = makePlanner(instructions)
        let response: LanguageModelSession.Response<Arguments>
        do {
            response = try await planner.respond(
                to: prompt, generating: type, options: GenerationOptions(maximumResponseTokens: planCap)
            )
        } catch {
            await noteFailure?(error)
            throw error
        }
        if Self.reachedCap(response.usage.output.totalTokenCount, cap: planCap) {
            throw AskTokenCapReached.planCap
        }
        return response.content
    }

    /// One response of `type` on this session, with `images` ahead of the
    /// prompt, capped at `answerCap` tokens. Its usage becomes `usage()`'s
    /// reading.
    ///
    /// A response that reaches the cap throws, its tag `answerCap`, for
    /// `plan(_:instructions:prompt:)`'s reason: what it wrote can decode as a
    /// finished reply. Its usage is still read first, since what it wrote is
    /// on the session.
    public func respond<Content: Generable & Sendable>(
        _ type: Content.Type,
        images: [AskImageAttachment],
        prompt: String,
        temperature: Double,
        reasoningLevel: AskReasoningLevel?
    ) async throws -> Content {
        let response: LanguageModelSession.Response<Content>
        // Nothing asked of its tools: a refine pass never takes on the tool
        // calling the turn's stream asked for.
        beginToolCalling(AskToolCalling())
        do {
            response = try await session.respond(
                to: Prompt {
                    for attachment in images {
                        Attachment(attachment.image).label(attachment.label)
                    }
                    prompt
                },
                generating: type,
                options: GenerationOptions(temperature: temperature, maximumResponseTokens: answerCap),
                contextOptions: ContextOptions(reasoningLevel: Self.level(reasoningLevel))
            )
        } catch {
            await noteFailure?(error)
            throw error
        }
        // The refine pass is a response on THIS session, and the newest one:
        // what the next turn's request starts from includes it.
        noteUsage(response.usage)
        if Self.reachedCap(response.usage.output.totalTokenCount, cap: answerCap) {
            throw AskTokenCapReached.answerCap
        }
        return response.content
    }

    /// Whether a response that wrote `outputTokens` stopped at `cap`.
    ///
    /// **The count is all there is to go on.** The SDK stops a response at its
    /// cap without throwing, SDK 27 gives no finish reason, and the reply's
    /// own `GeneratedContent.isComplete` reads true on a stream's last
    /// snapshot whether or not its JSON closed (measured with a scripted
    /// provider). At or past the cap, never one token under it: a reply that
    /// long is a runaway, and the cap is what stopped it. Nil `cap`, as
    /// Private Cloud Compute's sessions have, is never reached.
    nonisolated static func reachedCap(_ outputTokens: Int, cap: Int?) -> Bool {
        guard let cap else { return false }
        return outputTokens >= cap
    }

    /// The tool calls and outputs of the generation this session streamed
    /// last, as its newest snapshot carried them: kept once the SDK rolls a
    /// generation the engine let go of back out of the transcript
    /// (`AskRunaway`), so a stopped exchange's rows reach the seed, and its
    /// calls the engine's count, too. Empty before the first, never nil.
    public func newestToolEntries() async -> [Transcript.Entry]? {
        toolEntries.withLock { $0 }
    }

    /// The tool calls in `entries`: one entry holds every call the model
    /// made at once, so the calls in each are counted, not the entries.
    nonisolated static func callCount(of entries: some Sequence<Transcript.Entry>) -> Int {
        entries.reduce(into: 0) { count, entry in
            if case .toolCalls(let calls) = entry { count += calls.count }
        }
    }

    /// The tool calls and outputs among `entries`, in order.
    nonisolated static func toolEntries(of entries: some Sequence<Transcript.Entry>) -> [Transcript.Entry] {
        entries.filter { entry in
            switch entry {
            case .toolCalls, .toolOutput: true
            default: false
            }
        }
    }

    /// Writes `record` after this session's instructions, and says whether
    /// it did: only into a session with no request yet, whose transcript holds
    /// its instructions alone (house rule 6: the engine never edits a session
    /// that has answered).
    ///
    /// Each exchange is a prompt, its text as the engine sent it in the
    /// response format of its shape, then, for the newest, its tool entries,
    /// then its reply as the model's response, every field of the shape in
    /// the schema's order (`AskExchange.reply`). One that ended at a card has
    /// the call that offered it and no response, as the model wrote none
    /// (`AskExchange.telling(_:)`). The first prompt carries the
    /// schema, as a session's first request does, and no other: the
    /// engine's request after the seed is a follow-up's, which doesn't send
    /// it again (`AskGenerationRequest.includeSchemaInPrompt`).
    public func seed(_ record: [AskExchange]) async -> Bool {
        guard !record.isEmpty, isUnasked else { return false }
        session.transcript = Transcript(entries: Array(session.transcript) + Self.entries(seeding: record))
        return true
    }

    /// Whether the session is answering nothing and its transcript holds its
    /// instructions alone.
    private var isUnasked: Bool {
        !session.isResponding && session.transcript.allSatisfy { if case .instructions = $0 { true } else { false } }
    }

    /// The transcript entries `seed(_:)` writes for `record`, the first
    /// prompt with the reply's schema where `schemaOnFirstPrompt`: the engine
    /// counts an exchange without it (`AskSession.tokenCount(of:)`), since
    /// the session's fixed cost counts the schema once
    /// (`fixedTokenCost(for:)`).
    nonisolated static func entries(
        seeding record: [AskExchange], schemaOnFirstPrompt: Bool = true
    ) -> [Transcript.Entry] {
        var entries: [Transcript.Entry] = []
        for (index, exchange) in record.enumerated() {
            entries.append(prompt(exchange.prompt, shape: exchange.shape, includeSchemaInPrompt: schemaOnFirstPrompt && index == 0))
            if index == record.count - 1 || exchange.card != nil { entries += toolEntries(of: exchange.toolEntries) }
            // The card was the answer, and its tool's output says the rest.
            if exchange.card != nil { continue }
            // The schema's name as a streamed response records it.
            let schemaName = switch exchange.shape {
            case .full: String(describing: AskReply.self)
            case .prose: String(describing: AskProseReply.self)
            }
            entries.append(.response(response(exchange.reply, schemaName: schemaName)))
        }
        return entries
    }

    /// `text` as a prompt entry asking for `shape`'s reply, as a seed
    /// writes one and as the engine counts a request's prompt before it
    /// sends it (`AskSession.tokenCount(of:)`).
    nonisolated static func prompt(_ text: String, shape: AskReplyShape, includeSchemaInPrompt: Bool) -> Transcript.Entry {
        let format = switch shape {
        case .full: Transcript.ResponseFormat(type: AskReply.self)
        case .prose: Transcript.ResponseFormat(type: AskProseReply.self)
        }
        return .prompt(Transcript.Prompt(
            segments: [.text(Transcript.TextSegment(content: text))],
            responseFormat: format,
            contextOptions: ContextOptions(includeSchemaInPrompt: includeSchemaInPrompt)
        ))
    }

    /// `reply` as a response in the schema named `schemaName`: the fields the
    /// reply has, in the schema's order, as the model writes them.
    nonisolated static func response(_ reply: AskReplySnapshot, schemaName: String) -> Transcript.Response {
        var fields: [(String, any ConvertibleToGeneratedContent)] = []
        if let answer = reply.answer { fields.append(("answer", answer)) }
        if let kind = reply.questionKind { fields.append(("questionKind", kind)) }
        if let every = reply.showsEveryMatch { fields.append(("showsEveryMatch", every)) }
        if let tiles = reply.tiles { fields.append(("tiles", tiles)) }
        if let followUps = reply.followUps { fields.append(("followUps", followUps)) }
        let content = GeneratedContent(properties: fields) { first, _ in first }
        return Transcript.Response(assetIDs: [], segments: [
            .structure(Transcript.StructuredSegment(schemaName: schemaName, content: content))
        ])
    }

    /// `entries`' tokens, counted by the on-device model's tokenizer where
    /// `AppleModelSeam` built this session on device, off the caller's
    /// actor; nil for any other session, on watchOS, and where the count
    /// throws.
    public func tokenCount(of entries: [Transcript.Entry]) async -> Int? {
        await counter?.entries(entries)
    }

    /// The instructions, tools and `shape`'s schema this session holds
    /// before its first prompt, counted as `tokenCount(of:)` counts, once a
    /// process for each set of instructions, tools and shape; nil where that
    /// doesn't count.
    public func fixedTokenCost(for shape: AskReplyShape) async -> Int? {
        await counter?.fixedCost(shape)
    }

    /// The tool calls in the session's transcript, across all its turns. One
    /// transcript entry holds every call the model made at once, so this counts
    /// the calls in each entry, not the entries.
    public func toolCallCount() async -> Int {
        Self.callCount(of: session.transcript)
    }

    /// The newest response's counts, never the session's.
    ///
    /// **`session.usage` is a running total**: every request's input, added
    /// up, and each request's input is the whole transcript so far, so the
    /// total counts the thread once per turn. Measured on the on-device model,
    /// four short turns read 70, 160, 270 and 400 input tokens while
    /// `tokenCount(for:)` put the transcript at 72, 92, 112 and 132. Set
    /// against the window, the running total would roll a conversation over,
    /// onto a cold cache and a recap, long before the window filled, and each
    /// turn's `[usage]` line would report it as that turn's cost.
    ///
    /// A response's own usage is what the next request starts from: its input
    /// was the transcript, its output is the newest entry. Nil until this
    /// session has answered anything.
    public func usage() async -> AskUsage? {
        newestUsage.withLock { $0 }
    }

    /// Keep a response's counts, unless it has not reported its input yet.
    ///
    /// **The input, not the total.** The SDK counts output as the text
    /// arrives, so a provider that sends the request's size only once it has
    /// finished streams snapshots with an output count and an input of zero
    /// (measured with a scripted provider), and a reading of zero input is an
    /// empty window to the rollover check. Until the input arrives, the last
    /// response's reading stands.
    private func noteUsage(_ usage: LanguageModelSession.Usage) {
        guard usage.input.totalTokenCount > 0 else { return }
        newestUsage.withLock { $0 = Self.askUsage(from: usage) }
    }

    nonisolated static func askUsage(from usage: LanguageModelSession.Usage) -> AskUsage {
        AskUsage(
            inputTokens: usage.input.totalTokenCount,
            cachedTokens: usage.input.cachedTokenCount,
            outputTokens: usage.output.totalTokenCount,
            reasoningTokens: usage.output.reasoningTokenCount
        )
    }

    /// The window the seam read when it built this session: 8,192 tokens on
    /// device and 32,768 on Private Cloud Compute in the 27 releases, read
    /// rather than hardcoded because both move with the OS.
    public func contextSize() async -> Int? {
        window
    }

    /// An empty prefix warms the model with nothing cached ahead of the
    /// question, rather than caching an empty prompt. Nothing is warmed while
    /// the host holds inference (`AskInferenceHold`).
    public func prewarm(promptPrefix: String) async {
        guard !AskInferenceHold.isHeld else { return }
        await Self.prewarm(session, promptPrefix: promptPrefix)
    }

    /// The warm itself, off the caller's actor: under
    /// `NonisolatedNonsendingByDefault` `prewarm` runs on the engine's.
    /// `@concurrent` rather than a detached task, so it keeps its caller's
    /// priority and cancellation.
    @concurrent nonisolated private static func prewarm(_ session: LanguageModelSession, promptPrefix: String) async {
        session.prewarm(promptPrefix: promptPrefix.isEmpty ? nil : Prompt(promptPrefix))
    }

    /// `logFeedbackAttachment` records the verdict against this session's
    /// transcript and hands back the attachment a Feedback Assistant report
    /// takes.
    public func feedbackAttachment(sentiment: AskFeedback.Sentiment) async -> Data? {
        let verdict: LanguageModelFeedback.Sentiment = switch sentiment {
        case .positive: .positive
        case .negative: .negative
        }
        return session.logFeedbackAttachment(sentiment: verdict)
    }
}

/// How an on-device session's tokens are counted (`AskSession.tokenCount(of:)`
/// and `fixedTokenCost(for:)`), handed to `AppleAskSession` by the seam that
/// built it, which knows its instructions and tools and calls the model's
/// tokenizer (`SystemLanguageModel.tokenCount(for:)`). Closures, so this
/// file names nothing the watch's SDK lacks: the tokenizer is unavailable on
/// watchOS, where `AppleModelSeam` doesn't build.
nonisolated struct AskTokenCounter: Sendable {
    /// The instructions, tools and a shape's schema, or nil where the count
    /// failed.
    let fixedCost: @Sendable (AskReplyShape) async -> Int?
    /// Transcript entries' tokens, or nil where the count failed.
    let entries: @Sendable ([Transcript.Entry]) async -> Int?
}

/// A response that stopped at the token cap its request set, where what it
/// wrote could pass for a finished reply: `AppleAskSession` throws this from
/// `plan` and `respond` rather than return it. A streamed answer is never
/// thrown: its last snapshot says it (`AskReplySnapshot.reachedTokenCap`), and
/// the engine keeps it, truncated unless the cap came in its follow-ups.
///
/// Its case names are its tags (`AskTriage.tag(for:)`), and a turn it fails
/// reads as `AskError.model(tag:)`, which offers Try Again.
nonisolated enum AskTokenCapReached: Error, Equatable {
    /// An answer, or a refine pass's response, reached the session's answer
    /// cap.
    case answerCap
    /// The grounded retry's plan reached the session's planner cap.
    case planCap
}

#endif
