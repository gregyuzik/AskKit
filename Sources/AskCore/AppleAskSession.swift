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
    /// The newest generation's exchange, whose response
    /// `replaceNewestReply(with:)` replaces.
    private let newestExchange = Mutex<Exchange?>(nil)

    /// A streamed generation's exchange, as `replaceNewestReply(with:)` needs
    /// it.
    struct Exchange: Sendable {
        /// The transcript before it.
        var before: [Transcript.Entry]
        /// Its prompt as the SDK wrote it, photos and response format
        /// included, then any tool calls and their outputs, as the newest
        /// snapshot found them: what a rollback takes out with the response.
        var entries: [Transcript.Entry] = []
        /// The schema it answered in.
        var schemaName: String
        /// Whether the SDK's stream ended on its own, at the reply's end or
        /// the cap, so the SDK keeps the exchange. One let go of is rolled
        /// back.
        var ended = false

        /// The prompt that opens `entries`.
        var prompt: Transcript.Prompt? {
            if case .prompt(let prompt) = entries.first { prompt } else { nil }
        }
    }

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
        switch shape {
        case .full:
            generate(
                AskReply.self, prompt: prompt, images: images, temperature: temperature,
                reasoningLevel: reasoningLevel, includeSchemaInPrompt: includeSchemaInPrompt
            ) { reply in
                AskReplySnapshot(
                    answer: reply.answer,
                    questionKind: reply.questionKind,
                    showsEveryMatch: reply.showsEveryMatch,
                    tiles: reply.tiles,
                    followUps: reply.followUps
                )
            }
        case .prose:
            generate(
                AskProseReply.self, prompt: prompt, images: images, temperature: temperature,
                reasoningLevel: reasoningLevel, includeSchemaInPrompt: includeSchemaInPrompt
            ) { reply in
                AskReplySnapshot(answer: reply.answer, followUps: reply.followUps)
            }
        }
    }

    /// One streamed generation of `type`, each snapshot of it turned into an
    /// `AskReplySnapshot` by `snapshot`.
    private func generate<Reply: Generable>(
        _ type: Reply.Type,
        prompt: String,
        images: [AskImageAttachment],
        temperature: Double,
        reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool,
        snapshot: @escaping @Sendable (Reply.PartiallyGenerated) -> AskReplySnapshot
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        // The generation gate's holder this stream is read under, if any:
        // read here, in the reader's task, where the holder bound it.
        let producers = AskGenerationProducers.current
        return AsyncThrowingStream { continuation in
            let task = Task { [session, answerCap, self] in
                do {
                    // The transcript before this exchange, so its response
                    // can be replaced where it was (`replaceNewestReply`).
                    let before = Array(session.transcript)
                    self.newestExchange.withLock {
                        $0 = Exchange(before: before, schemaName: String(describing: Reply.self))
                    }
                    let options = GenerationOptions(temperature: temperature, maximumResponseTokens: answerCap)
                    let context = ContextOptions(
                        includeSchemaInPrompt: includeSchemaInPrompt,
                        reasoningLevel: Self.level(reasoningLevel)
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
                    var entriesRead = before.count
                    for try await partial in stream {
                        // The exchange as the SDK wrote it into the
                        // transcript, read while it is there, again whenever
                        // it has grown: a rollback takes it all out.
                        let live = session.transcript
                        if live.count != entriesRead {
                            entriesRead = live.count
                            let entries = Self.exchangeEntries(Array(live.dropFirst(before.count)))
                            self.newestExchange.withLock { $0?.entries = entries }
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
                    // A stream let go of can end quietly as its task is
                    // cancelled, and the SDK rolls that exchange back.
                    if !Task.isCancelled { self.newestExchange.withLock { $0?.ended = true } }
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
            // lets the next generation in (`AskGenerationProducers`).
            producers?.adopt(task)
            continuation.onTermination = { _ in task.cancel() }
        }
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

    /// Makes `reply` the newest generation's response in the transcript,
    /// after its prompt as the SDK wrote it, photos and all, and any tool
    /// calls and their outputs. False where there is no generation to answer
    /// for, or the SDK hasn't settled it within a second.
    ///
    /// **A generation the cap ended stays in the transcript,** its response
    /// the runaway, so the response is swapped where it is.
    ///
    /// **One let go of is rolled back on the SDK's own time.** Measured on
    /// device (#145), the stopped prompt and response leave the transcript
    /// within about 100 ms of the generation returning, and a transcript set
    /// before then was rolled back with them in one trial of three. So the
    /// exchange goes back only once its prompt is gone, and then it stays: a
    /// request on the session sees it, a second later as at once.
    public func replaceNewestReply(with reply: AskReplySnapshot) async -> Bool {
        await replaceNewestReply(with: reply, waitingAtMost: .seconds(1))
    }

    /// `replaceNewestReply(with:)`, waiting at most `limit` for the SDK.
    func replaceNewestReply(with reply: AskReplySnapshot, waitingAtMost limit: Duration) async -> Bool {
        guard let exchange = newestExchange.withLock({ $0 }), exchange.prompt != nil else { return false }
        let session = session
        let replaced = Mutex<Transcript?>(nil)
        guard await Self.waits(until: {
            guard let transcript = Self.transcript(Array(session.transcript), replacing: exchange, with: reply) else {
                return false
            }
            replaced.withLock { $0 = transcript }
            return true
        }, atMost: limit), let transcript = replaced.withLock({ $0 }) else { return false }
        session.transcript = transcript
        newestExchange.withLock { $0 = nil }
        return true
    }

    /// Whether `condition` holds within `limit`, read every 10 ms, and never
    /// once the task is cancelled. The SDK says nothing when it rolls an
    /// exchange back, so its transcript is read until it has.
    nonisolated static func waits(
        until condition: @Sendable () -> Bool, atMost limit: Duration
    ) async -> Bool {
        let clock = ContinuousClock()
        let end = clock.now + limit
        while !condition() {
            guard clock.now < end, !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    /// `live`, the transcript as it stands, with `exchange`'s response
    /// replaced by `reply`, or nil while the SDK hasn't settled it.
    ///
    /// - The exchange still there, which the SDK keeps once its stream ended
    ///   on its own: everything after its prompt but the responses stays, the
    ///   SDK's own entries, and `reply` replaces them. Nil until a response
    ///   follows the prompt, and for one let go of, whose rollback is coming.
    /// - The exchange rolled out: its entries go back after the transcript the
    ///   SDK left, then `reply`.
    nonisolated static func transcript(
        _ live: [Transcript.Entry], replacing exchange: Exchange, with reply: AskReplySnapshot
    ) -> Transcript? {
        guard let prompt = exchange.prompt else { return nil }
        let response = Transcript.Entry.response(Self.response(reply, schemaName: exchange.schemaName))
        guard let start = live.lastIndex(where: { if case .prompt(let entry) = $0 { entry.id == prompt.id } else { false } })
        else { return Transcript(entries: live + exchange.entries + [response]) }
        guard exchange.ended, case .response = live.last else { return nil }
        return Transcript(entries: live[..<start] + exchangeEntries(Array(live[start...])) + [response])
    }

    /// An exchange's entries without the response that ends it, or the part
    /// of one a stream has drawn so far.
    nonisolated static func exchangeEntries(_ entries: [Transcript.Entry]) -> [Transcript.Entry] {
        var entries = entries
        while case .response = entries.last { entries.removeLast() }
        return entries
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

    /// The tool calls in the session's transcript, across all its turns. One
    /// transcript entry holds every call the model made at once, so this counts
    /// the calls in each entry, not the entries.
    public func toolCallCount() async -> Int {
        session.transcript.reduce(into: 0) { count, entry in
            if case .toolCalls(let calls) = entry { count += calls.count }
        }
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
