#if canImport(FoundationModels) && !os(tvOS)

public import CoreGraphics
public import Foundation
public import FoundationModels

/// What a session's newest response cost, as the tier reports it: its input
/// (the whole transcript it was sent, and how much of that was cached) and its
/// output. Never the session's running total: `AskSession.usage()` says why.
nonisolated public struct AskUsage: Sendable, Equatable {
    /// The tokens the response was sent: the whole transcript so far.
    public var inputTokens: Int?
    /// How many of the input tokens the tier had cached.
    public var cachedTokens: Int?
    /// The tokens the response wrote.
    public var outputTokens: Int?
    /// How many of the output tokens went to reasoning.
    public var reasoningTokens: Int?

    /// A reading, with nil for each count the tier doesn't report.
    public init(
        inputTokens: Int? = nil,
        cachedTokens: Int? = nil,
        outputTokens: Int? = nil,
        reasoningTokens: Int? = nil
    ) {
        self.inputTokens = inputTokens
        self.cachedTokens = cachedTokens
        self.outputTokens = outputTokens
        self.reasoningTokens = reasoningTokens
    }
}

/// A model session, as the engine needs it.
///
/// **This exists so the engine never names `LanguageModelSession`.** Everything
/// the turn loop does (hold prose back until the policy keeps it, count tool
/// calls, race a deadline, hand a turn to the other tier, roll over on overflow) is
/// logic that must be tested without a model, and a `swift test` runner can't
/// reach Private Cloud Compute at all. The seam builds one of these; the tests
/// build one that emits scripted snapshots.
///
/// One request at a time, per session: `LanguageModelSession` throws
/// `concurrentRequests` otherwise, and the engine's own serialization is what
/// keeps that true.
nonisolated public protocol AskSession: Sendable {
    /// Stream one generation of `AskReply`.
    ///
    /// Snapshots are cumulative, not deltas: replace state, never append. The
    /// same holds for the two streams below.
    ///
    /// A generation that stops at a token cap, which the SDK ends without an
    /// error, says so on its last snapshot (`AskReplySnapshot.reachedTokenCap`),
    /// and the engine keeps what it wrote, truncated only where the cap cut
    /// the prose with nothing to say the model ended it. Unsaid, the cut-off
    /// reply reads as a finished one.
    ///
    /// Letting go of the stream ends the generation behind it: the engine
    /// lets go of a turn that is stopped, and of an on-device runaway where
    /// it shows (`AskRunaway`), and goes on from its own record of the
    /// thread on a session it builds and seeds (`seed(_:)`), since the
    /// on-device session rolls a stopped exchange back out of its transcript.
    func stream(
        prompt: String,
        temperature: Double,
        reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error>

    /// The same generation with labelled photos in the prompt: a question the
    /// reader asked with a picture.
    ///
    /// **The words go first and the pictures after them.** The words open with
    /// the domain's byte-stable prefix, which is what `prewarm(promptPrefix:)`
    /// cached, and a picture ahead of it would throw that cache away.
    ///
    /// Defaulted, so a session built outside AskKit needs no change, and the
    /// default refuses a photo rather than dropping it. With no images it is
    /// the stream above; with any, it fails with `AskError.photosNotSupported`,
    /// because a session that can't see a picture must not answer as though it
    /// had.
    func stream(
        prompt: String,
        images: [AskImageAttachment],
        temperature: Double,
        reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error>

    /// The same generation in the reply shape the domain asks for
    /// (`AskDomain.replyShape`): `AskReply` for `.full`, `AskProseReply` for
    /// `.prose`.
    ///
    /// Defaulted, so a session built outside AskKit needs no change, and the
    /// default streams the full reply whatever the shape: it is the stream
    /// above, with the photos as that one takes them. Under `.prose` that is
    /// harmless, since `AskReply` holds both of `AskProseReply`'s fields and
    /// the engine reads nothing else of a prose turn: the answer and its
    /// follow-ups are the same, and only the window the other fields cost is
    /// spent anyway.
    func stream(
        prompt: String,
        images: [AskImageAttachment],
        temperature: Double,
        reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool,
        shape: AskReplyShape
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error>

    /// The generation `request` describes: the stream above, with the tool
    /// calling the engine asks of it. The engine streams every turn through
    /// this one.
    ///
    /// **The tool calling is asked, not required.** Under the `.retrieval`
    /// and `.toolCall` policies, the engine asks a fresh session's first
    /// request to call a tool before it answers, on either tier
    /// (`AskGenerationRequest.requiresToolCall`), so the answer is grounded
    /// as it is written, and every on-device request there to make at most
    /// `maximumToolCalls` calls. A session that can't hold a request to
    /// either streams it as it would without them: a first answer that read
    /// nothing then gets the grounded retry, as it always has.
    ///
    /// Defaulted, so a session built outside AskKit needs no change: the
    /// default is the shaped stream above, and asks the model for no tool
    /// call and no limit.
    func stream(_ request: AskGenerationRequest) -> AsyncThrowingStream<AskReplySnapshot, any Error>

    /// One structured response with no tools offered: the grounded retry's
    /// planner step, which asks for the domain's search arguments directly,
    /// because a tool is an offer and a response schema is the shape of the
    /// reply. On device the engine asks it, too, for the follow-ups of an
    /// answer it stopped or capped before them (`AskFollowUpsRequest`),
    /// another response that wants no tools and none of the conversation.
    func plan<Arguments: Generable & Sendable>(
        _ type: Arguments.Type,
        instructions: String,
        prompt: String
    ) async throws -> Arguments

    /// How many tool calls this session's transcript holds, across all its
    /// turns. The engine reads it before and after a generation, so a turn
    /// whose tool never reported to the collector still counts as having
    /// called one, and is grounded, unless the session keeps its newest
    /// generation's tool entries, whose calls are counted instead
    /// (`newestToolEntries()`).
    func toolCallCount() async -> Int

    /// The newest response's token counts, when the tier reports them, and nil
    /// before the session has answered anything.
    ///
    /// **The newest response's, never the session's total.** A request's
    /// input is the whole transcript so far, so a running total counts the
    /// thread once per turn and reads far past what the window holds.
    /// `AskEngine` sets this against `contextSize()` to decide a rollover, and
    /// logs it as the turn's `[usage]` line.
    ///
    /// Nil by default. A session that reports no usage never rolls over early,
    /// so its conversation runs to the domain's `maxTurns(for:)`, or to an
    /// overflow, which rolls it over then.
    func usage() async -> AskUsage?

    /// The model's context window, so budgets are read at runtime rather than
    /// hardcoded: 8,192 tokens on device and 32,768 on Private Cloud Compute in
    /// the 27 releases, and both move with the OS.
    ///
    /// Nil by default, which has the same effect as no usage: nothing to set
    /// the usage against, so the turn count is the budget.
    func contextSize() async -> Int?

    /// One structured response with labelled images attached, **on this
    /// session**: a second pass that can see what the turn already said.
    ///
    /// It has to be the same session, not a fresh one. A pass that asks the
    /// model to look at pictures of the rows it named, and revise its
    /// recommendation, needs the transcript in which it named them. A new
    /// session has named nothing and read nothing, so its revision would be
    /// incoherent, and it would be an answer with no retrieval behind it,
    /// which a domain that retrieves never shows (house rule 2).
    ///
    /// Not part of `stream`: this pass is short, its result is small, and
    /// nothing on screen animates on it, since the prose it may replace has
    /// already landed.
    func respond<Content: Generable & Sendable>(
        _ type: Content.Type,
        images: [AskImageAttachment],
        prompt: String,
        temperature: Double,
        reasoningLevel: AskReasoningLevel?
    ) async throws -> Content

    /// Warm the session against a byte-stable prefix. An empty prefix warms
    /// the model with nothing cached ahead of the question.
    ///
    /// Does nothing by default: the session's first request then pays the
    /// cold start, and nothing else changes.
    func prewarm(promptPrefix: String) async

    /// The attachment a model-quality report carries (this session's
    /// transcript, with the reader's verdict), or nil where there is none to
    /// give. Defaulted, so a session built outside AskKit needs no change.
    func feedbackAttachment(sentiment: AskFeedback.Sentiment) async -> Data?

    /// Writes `record` into this session's transcript, after its
    /// instructions, and says whether it did: each exchange's prompt as the
    /// engine sent it, the newest one's tool entries, and its reply, every
    /// field of its shape, as the model's response. An exchange that ended at a
    /// card carries the call that offered it wherever it stands, and its reply
    /// says again what became of the card, for a session that writes one.
    /// Asked only of a session the engine has just built, before its first
    /// request.
    ///
    /// **Why the engine asks.** A session that can't be continued (after a
    /// runaway, a stop, the token cap, a failure, the deadline, a rollover, a
    /// hand-down or a relaunch) used to be replaced by one whose first prompt
    /// held a recap of the thread, which loses what "those" refers to (#159).
    /// A seeded session goes on from the thread as the reader saw it, and the
    /// next prompt is a follow-up's (`AskExchange` says what each holds).
    ///
    /// **The schema goes with the first prompt alone.** A session that writes
    /// a schema with a prompt writes it with the first exchange's, as its
    /// first request would have. The engine's request after a seed is a
    /// follow-up's, which doesn't send the reply's schema again
    /// (`AskGenerationRequest.includeSchemaInPrompt`).
    ///
    /// False by default: a session of a host's own starts empty, and the
    /// engine's first prompt carries a recap of the thread, as it always has.
    func seed(_ record: [AskExchange]) async -> Bool

    /// The tool calls and outputs of the generation this session streamed
    /// last, so far, in its transcript's order, kept even once a generation
    /// the engine let go of is rolled back out of it, or nil for a session
    /// that keeps none.
    ///
    /// **Why the engine asks.** They are the rows the newest exchange read,
    /// which a seed carries (`AskExchange.toolEntries`). And the engine
    /// judges a turn grounded by whether the model called a tool, and a
    /// host's tool that never reports to the collector is seen only in the
    /// session's count. Read from the transcript before and after, that count
    /// races the SDK's rollback of a generation the engine let go of, which
    /// takes the exchange's calls back out (`AskRunaway`). Entries a session
    /// keeps as they stream, as `AppleAskSession` keeps them from its
    /// response's snapshots, hold the calls once the exchange is rolled back,
    /// and need no count before the generation to subtract. The engine counts
    /// the calls in them ahead of `toolCallCount()` wherever they aren't nil.
    ///
    /// Nil by default: a session of a host's own seeds no rows, and is
    /// counted by its transcript, before and after, as it always was.
    func newestToolEntries() async -> [Transcript.Entry]?

    /// `entries`' tokens as this session's model counts them, or nil where it
    /// can't count, or the count failed. The engine counts each exchange a
    /// seed may write (`seed(_:)`), rendered as the seed writes it, without
    /// the reply's schema, which `fixedTokenCost(for:)` counts once.
    ///
    /// **Why the engine asks.** A seed has to fit the window the session has
    /// left once its instructions, tools and schema are in: "every session
    /// interaction with the model consumes input and output tokens from this
    /// window. This includes all prompts, instructions, tool definitions and
    /// their input and output, generable type schemas, and all of the
    /// model's responses", and "Use `tokenCount(for:)` to understand how many
    /// tokens your prompt, instruction, or tool uses" ("Managing the context
    /// window"). The engine plans a seed from these counts only when every
    /// one it needs comes back, inside the turn's deadline.
    ///
    /// Nil by default, as is `fixedTokenCost(for:)`: the engine then plans
    /// the seed from characters (`AskContinuation.estimatedTokens`) against a
    /// fixed cost measured on a domain with ten tools. `AppleAskSession`
    /// counts on device, where `AppleModelSeam` built it; Private Cloud
    /// Compute's model has no tokenizer AskKit can ask, and
    /// `SystemLanguageModel.tokenCount(for:)` is unavailable on watchOS.
    func tokenCount(of entries: [Transcript.Entry]) async -> Int?

    /// What this session holds before its first prompt, in tokens, as its
    /// model counts them: its instructions, its tools' definitions and the
    /// schema of `shape`'s reply, which a seed's first prompt carries. Nil
    /// where it can't count, or the count failed; nil by default
    /// (`tokenCount(of:)` says what the engine does then).
    ///
    /// The shape is the engine's to say (`AskDomain.replyShape`): a session
    /// is built with its tools and instructions, and learns the shape only
    /// from each request.
    func fixedTokenCost(for shape: AskReplyShape) async -> Int?
}

nonisolated extension AskSession {
    /// Nil: no attachment.
    public func feedbackAttachment(sentiment: AskFeedback.Sentiment) async -> Data? { nil }

    /// Nothing reported, so no early rollover.
    public func usage() async -> AskUsage? { nil }

    /// No window known, so the turn count is the budget.
    public func contextSize() async -> Int? { nil }

    /// Nothing warmed.
    public func prewarm(promptPrefix: String) async {}

    /// Nothing written: the engine's first prompt carries a recap.
    public func seed(_ record: [AskExchange]) async -> Bool { false }

    /// None kept: no rows seeded, and the engine counts by the transcript.
    public func newestToolEntries() async -> [Transcript.Entry]? { nil }

    /// Nothing counted: the engine estimates the seed from characters.
    public func tokenCount(of entries: [Transcript.Entry]) async -> Int? { nil }

    /// Nothing counted: the engine takes the measured fixed cost.
    public func fixedTokenCost(for shape: AskReplyShape) async -> Int? { nil }

    /// The words alone when there are no photos, and a refusal when there are.
    public func stream(
        prompt: String,
        images: [AskImageAttachment],
        temperature: Double,
        reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        guard images.isEmpty else {
            return AsyncThrowingStream { $0.finish(throwing: AskError.photosNotSupported) }
        }
        return stream(
            prompt: prompt,
            temperature: temperature,
            reasoningLevel: reasoningLevel,
            includeSchemaInPrompt: includeSchemaInPrompt
        )
    }

    /// The full reply whatever the shape: the stream with photos, `shape`
    /// left unread.
    public func stream(
        prompt: String,
        images: [AskImageAttachment],
        temperature: Double,
        reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool,
        shape: AskReplyShape
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        stream(
            prompt: prompt,
            images: images,
            temperature: temperature,
            reasoningLevel: reasoningLevel,
            includeSchemaInPrompt: includeSchemaInPrompt
        )
    }

    /// The shaped stream, its tool calling left unread.
    public func stream(_ request: AskGenerationRequest) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        stream(
            prompt: request.prompt,
            images: request.images,
            temperature: request.temperature,
            reasoningLevel: request.reasoningLevel,
            includeSchemaInPrompt: request.includeSchemaInPrompt,
            shape: request.shape
        )
    }
}

/// One generation the engine asks of a session (`AskSession.stream(_:)`):
/// the prompt and its photos, how it is sampled, the reply's shape, and the
/// tool calling it asks for.
///
/// The tool calling is set after the request is made, and a request made
/// with none asks for none, as the streams with no request don't.
nonisolated public struct AskGenerationRequest: Sendable {
    /// The prompt's words, which open with the domain's byte-stable prefix.
    public var prompt: String
    /// The labelled photos, sent after the words: `AskSession`'s photo
    /// stream says why.
    public var images: [AskImageAttachment]
    /// The sampling temperature.
    public var temperature: Double
    /// How much the tier should reason, or nil for none asked.
    public var reasoningLevel: AskReasoningLevel?
    /// Whether the prompt carries the reply's schema: a session's first
    /// request does, and a follow-up on it, or a seeded session's request,
    /// whose seed's first prompt carries it, doesn't send it again. "If
    /// you've already made a similar request or provided examples in your
    /// instructions, you can exclude the schema in subsequent requests"
    /// ("Analyzing the runtime performance of your Foundation Models app",
    /// *Reduce token consumption*).
    public var includeSchemaInPrompt: Bool
    /// The reply the request asks for: `AskReply` for `.full`,
    /// `AskProseReply` for `.prose`.
    public var shape: AskReplyShape
    /// The request has to call a tool before it may answer: its tools are
    /// required until its first call and allowed after it, so the model
    /// writes once something is read. False by default.
    ///
    /// **Never required for the whole request.** A request whose tools stay
    /// required calls them until the turn's deadline, writing nothing (23
    /// and 26 calls in the architecture trial), so a session that holds a
    /// request to this lets its tools go once one is called.
    public var requiresToolCall = false
    /// The most tool calls the request may make: from that many on, its
    /// tools are off and the model answers from what they found, and a call
    /// past it, one of a step's parallel calls included, doesn't run. Nil,
    /// the default, sets no limit.
    public var maximumToolCalls: Int?
    /// The names of the tools that propose a change, for a request that reads
    /// in one step (`AskDomain.answersAfterFirstCalls`). Nil, the default,
    /// keeps every tool on. Otherwise its tools go off once its first step has
    /// called any, and the model answers from what that step found. The one
    /// exception is a read that said it was for a change
    /// (`AskToolContext.readsForChange()`): the next step has to call one of
    /// these. The calls one step makes at once all run, up to
    /// `maximumToolCalls`.
    public var toolsAfterFirstCalls: Set<String>?
    /// The request ends at the step that puts a card up
    /// (`AskToolContext.offer(_:)`): that step's calls all finish, and the
    /// stream ends with no more snapshots and no error, since the card is the
    /// answer. False by default. A session that can't end there goes on, and
    /// the engine lets it go at its next snapshot.
    public var endsAtCard = false

    /// A request with no tool calling asked: `requiresToolCall`,
    /// `maximumToolCalls`, `toolsAfterFirstCalls` and `endsAtCard` are set
    /// after.
    public init(
        prompt: String,
        images: [AskImageAttachment] = [],
        temperature: Double,
        reasoningLevel: AskReasoningLevel? = nil,
        includeSchemaInPrompt: Bool,
        shape: AskReplyShape = .full
    ) {
        self.prompt = prompt
        self.images = images
        self.temperature = temperature
        self.reasoningLevel = reasoningLevel
        self.includeSchemaInPrompt = includeSchemaInPrompt
        self.shape = shape
    }
}

/// One labelled image on its way to a model.
///
/// The label is what the model is told the picture shows, such as a row's
/// title, so it can name it back.
///
/// Plain `Sendable`, checked: `CGImage` is `Sendable` on SDK 27, and
/// `@unchecked` on a public value type would let through any stored property
/// added later that isn't.
nonisolated public struct AskImageAttachment: Sendable {
    /// What the model is told the picture shows.
    public let label: String
    /// The picture the model is sent, under `label`.
    public let image: CGImage

    /// A picture, and what the model is told it shows.
    public init(label: String, image: CGImage) {
        self.label = label
        self.image = image
    }
}

/// How much the tier should reason before answering:
/// `ContextOptions.ReasoningLevel`'s levels, in a type of AskKit's own so a
/// test's session needs no SDK type.
///
/// **Open** (`@nonexhaustive`): a later version may add a case, so a host's
/// `switch` over it takes `@unknown default`.
@nonexhaustive
nonisolated public enum AskReasoningLevel: String, Sendable, Equatable {
    /// Brief reasoning. The engine asks for it on Private Cloud Compute, and
    /// for no level on device.
    case light
    /// More reasoning than `light`.
    case moderate
    /// The most reasoning the tier offers.
    case deep
}

/// A session and the tier it's bound to, as `AskModelSeam.makeSession`
/// returns it.
nonisolated public struct AskSessionBox: Sendable {
    /// The session the engine runs turns on.
    public let session: any AskSession
    /// The tier the session is bound to. A session can't move between tiers,
    /// which is why an outage drops the conversation rather than moving it.
    ///
    /// The engine runs a turn on this tier, whatever tier it asked the seam
    /// for: a router that answers a request for Private Cloud Compute with an
    /// on-device session says so here, and that generation goes through the
    /// generation gate and the caption names the on-device model.
    public let tier: AskTier
    /// The session's tools that propose a change, by name: the ones a request
    /// goes on to after a read for a change, under
    /// `AskDomain.answersAfterFirstCalls`. The engine sets them as it builds
    /// the session and reads them here, since each session has its own: a
    /// standalone one has none (`AskToolGroup.conversationOnly`), and it can be
    /// built while the chat keeps another.
    var proposingTools: Set<String> = []

    /// A box for `session`, bound to `tier`.
    public init(session: any AskSession, tier: AskTier) {
        self.session = session
        self.tier = tier
    }
}

#endif
