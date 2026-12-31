import Foundation
import Testing

@testable import AskCore

#if canImport(FoundationModels) && !os(tvOS) && !os(watchOS)
import FoundationModels
import Synchronization

/// Whether this process is a simulator's on a Mac that is itself a virtual
/// machine (`kern.hv_vmm_present`, which a simulator reads from its Mac).
nonisolated private let onAVirtualizedSimulator: Bool = {
    #if targetEnvironment(simulator)
    var present: Int32 = 0
    var size = MemoryLayout<Int32>.size
    // `unsafe`: `sysctlbyname` writes at most `size` bytes into `present`, which is that size.
    return unsafe sysctlbyname("kern.hv_vmm_present", &present, &size, nil, 0) == 0 && present == 1
    #else
    return false
    #endif
}()

/// What `AppleAskSession` says a response cost, over a real
/// `LanguageModelSession` driven by a scripted model.
///
/// No Apple model runs: SDK 27's `LanguageModel` protocol takes a provider, and
/// this one answers every request with the same reply and whatever counts the
/// test scripts for it. So the arithmetic is pinned, not a model — and
/// `usage()` is the newest response's counts, never the SDK's own
/// `session.usage`, which is a running total.
///
/// Not on a simulator inside a virtual machine, as on a CI runner: there each
/// stream through `LanguageModelSession` holds for about 35 seconds, and the
/// main actor with it, so every test running beside it overshoots its deadline.
/// The same tests run under `swift test` on a virtual Mac, and on a simulator
/// on a real one.
@Suite(
    .hangBackstop,
    .disabled(if: onAVirtualizedSimulator, "FoundationModels stalls a scripted stream on a virtualized simulator")
)
struct AppleAskSessionTests {

    private func makeSession(
        _ responses: [ScriptedResponse?], answerCap: Int? = nil, planCap: Int? = nil, recorder: OptionsRecorder? = nil
    ) -> AppleAskSession {
        let model = ScriptedModel(responses: responses, recorder: recorder)
        return AppleAskSession(
            session: LanguageModelSession(model: model, instructions: "Answer."),
            contextSize: 4096,
            answerCap: answerCap,
            planCap: planCap
        ) { instructions in
            LanguageModelSession(model: model, instructions: instructions)
        }
    }

    private func drain(_ session: AppleAskSession, _ prompt: String) async throws {
        try await drain(session, request(prompt))
    }

    @Test func callsMadeAtOnceAreCountedOneByOne() async {
        // One transcript entry holds every call the model made at once.
        let model = ScriptedModel(responses: [])
        let call = { (id: String) in
            Transcript.ToolCall(id: id, toolName: "search", arguments: GeneratedContent(properties: ["query": "vinyl"]))
        }
        let transcript = Transcript(entries: [
            .toolCalls(Transcript.ToolCalls([call("a"), call("b")])),
            .toolCalls(Transcript.ToolCalls([call("c")]))
        ])
        let session = AppleAskSession(
            session: LanguageModelSession(model: model, transcript: transcript),
            contextSize: 4096
        ) { instructions in
            LanguageModelSession(model: model, instructions: instructions)
        }
        #expect(await session.toolCallCount() == 3)
    }

    @Test func aSessionThatHasAnsweredNothingHasNoReading() async {
        let session = makeSession([ScriptedResponse(input: 100, output: 5)])
        #expect(await session.usage() == nil)
    }

    @Test func theReadingIsTheNewestResponsesNotTheSessionsTotal() async throws {
        // Each request's input is the whole transcript so far, so the SDK's
        // running total reads 600 here, for a thread the third request sent
        // as 300. Set against the window by `shouldRollOver`, that total would
        // roll a conversation over long before its window filled.
        let session = makeSession([
            ScriptedResponse(input: 100, cached: 10, output: 5),
            ScriptedResponse(input: 200, cached: 90, output: 6),
            ScriptedResponse(input: 300, cached: 190, output: 7)
        ])
        for prompt in ["one", "two", "three"] {
            try await drain(session, prompt)
        }
        #expect(await session.usage() == AskUsage(
            inputTokens: 300, cachedTokens: 190, outputTokens: 7, reasoningTokens: 0
        ))
    }

    @Test func aRefinePassIsTheNewestResponse() async throws {
        // `refine` answers on the turn's own session, so the next question is
        // sent everything it added.
        let session = makeSession([
            ScriptedResponse(input: 100, output: 5),
            ScriptedResponse(input: 180, output: 9)
        ])
        try await drain(session, "one")
        _ = try await session.respond(
            AskReply.self, images: [], prompt: "Refine.", temperature: 0, reasoningLevel: nil
        )
        #expect(await session.usage()?.inputTokens == 180)
        #expect(await session.usage()?.outputTokens == 9)
    }

    @Test func aResponseThatNeverReportsItsInputLeavesTheLastReading() async throws {
        // Without the provider's counts the SDK has only counted the text: an
        // input of zero, which `shouldRollOver` would read as an empty window.
        let session = makeSession([ScriptedResponse(input: 100, output: 5), nil])
        try await drain(session, "one")
        try await drain(session, "two")
        #expect(await session.usage() == AskUsage(
            inputTokens: 100, cachedTokens: 0, outputTokens: 5, reasoningTokens: 0
        ))
    }

    // MARK: - Response caps

    private func makeCappedSession(
        answerCap: Int?, planCap: Int?, recorder: OptionsRecorder
    ) -> AppleAskSession {
        let model = ScriptedModel(responses: [ScriptedResponse(input: 100, output: 5)], recorder: recorder)
        return AppleAskSession(
            session: LanguageModelSession(model: model, instructions: "Answer."),
            contextSize: 8192,
            answerCap: answerCap,
            planCap: planCap
        ) { instructions in
            LanguageModelSession(model: model, instructions: instructions)
        }
    }

    @Test func aCappedSessionSendsItsCapWithEveryAnswer() async throws {
        let recorder = OptionsRecorder()
        let session = makeCappedSession(answerCap: 1_024, planCap: 256, recorder: recorder)
        try await drain(session, "one")
        _ = try await session.respond(
            AskReply.self, images: [], prompt: "Refine.", temperature: 0, reasoningLevel: nil
        )
        #expect(recorder.caps == [1_024, 1_024])
    }

    @Test func thePlannerTakesItsOwnCap() async throws {
        let recorder = OptionsRecorder()
        let session = makeCappedSession(answerCap: 1_024, planCap: 256, recorder: recorder)
        _ = try await session.plan(AskReply.self, instructions: "Plan.", prompt: "one")
        #expect(recorder.caps == [256])
    }

    // MARK: - Prewarm

    /// A domain with no prefix of its own warms the model and caches no
    /// prompt, rather than sending an empty prompt as one.
    @Test func aWarmWithNoPrefixSendsNoPrompt() async throws {
        let prewarms = TranscriptRecorder()
        let model = ScriptedModel(responses: [], prewarms: prewarms)
        let session = AppleAskSession(
            session: LanguageModelSession(model: model, instructions: "Answer."),
            contextSize: 4096
        ) { instructions in
            LanguageModelSession(model: model, instructions: instructions)
        }
        await session.prewarm(promptPrefix: "")
        await yieldUntil { prewarms.transcripts.count == 1 }
        await session.prewarm(promptPrefix: "Rows:")
        await yieldUntil { prewarms.transcripts.count == 2 }
        let transcripts = prewarms.transcripts
        try #require(transcripts.count == 2)
        #expect(Self.prompts(in: transcripts[0]).isEmpty)
        #expect(Self.prompts(in: transcripts[1]).count == 1)
    }

    private static func prompts(in transcript: Transcript) -> [Transcript.Prompt] {
        transcript.compactMap { entry in
            if case .prompt(let prompt) = entry { prompt } else { nil }
        }
    }

    @Test func anUncappedSessionLeavesTheModelItsWindow() async throws {
        // Private Cloud Compute's sessions are built without caps: its 32K
        // budgets are its own.
        let recorder = OptionsRecorder()
        let session = makeCappedSession(answerCap: nil, planCap: nil, recorder: recorder)
        try await drain(session, "one")
        _ = try await session.plan(AskReply.self, instructions: "Plan.", prompt: "one")
        #expect(recorder.caps == [nil, nil])
    }

    // MARK: - Reaching a cap

    /// What vultyr's eval saw the on-device model stop at: a straight double
    /// quote copied from a title ended `answer`, and the generation ran on to
    /// the cap, so the reply never closes and has nothing after its prose.
    private static let cutAtTheQuote = #"{"answer":"The incident is titled ""#

    /// A plan the cap cut inside its only field.
    private static let cutPlan = #"{"query":"vinyl reco"#

    /// The last snapshot of a stream: where the stream says how it ended.
    private func lastSnapshot(
        _ session: AppleAskSession, _ prompt: String, shape: AskReplyShape = .full
    ) async throws -> AskReplySnapshot? {
        var last: AskReplySnapshot?
        for try await snapshot in session.stream(
            AskGenerationRequest(prompt: prompt, temperature: 0, includeSchemaInPrompt: true, shape: shape)
        ) {
            last = snapshot
        }
        return last
    }

    /// **The SDK stops a response at its cap without throwing**, and SDK 27
    /// gives no finish reason. What it does give is the response's output
    /// count, on every snapshot, and the last snapshot carries the count the
    /// response ended on: an answer that stopped at the cap says so there, in
    /// either reply shape.
    @Test func anAnswerThatReachesItsCapSaysSoOnItsLastSnapshot() async throws {
        let capped = ScriptedResponse(input: 100, output: 1_024, reply: Self.cutAtTheQuote)
        let full = try #require(try await lastSnapshot(makeSession([capped], answerCap: 1_024), "one"))
        #expect(full.reachedTokenCap)
        #expect(full.answer == "The incident is titled ")
        #expect(full.followUps == nil)
        let prose = try #require(
            try await lastSnapshot(makeSession([capped], answerCap: 1_024), "one", shape: .prose)
        )
        #expect(prose.reachedTokenCap)
        #expect(prose.answer == "The incident is titled ")
    }

    /// The count decides, since it is all the SDK says: the same unfinished
    /// reply a token under the cap was not stopped by it. Nor was a finished
    /// one, nor any answer on a session with no cap, as Private Cloud
    /// Compute's sessions are.
    @Test func anAnswerUnderItsCapOrOnAnUncappedSessionDoesNotSaySo() async throws {
        let under = makeSession([ScriptedResponse(input: 100, output: 1_023, reply: Self.cutAtTheQuote)], answerCap: 1_024)
        #expect(try await lastSnapshot(under, "one")?.reachedTokenCap == false)
        let finished = makeSession([ScriptedResponse(input: 100, output: 300)], answerCap: 1_024)
        #expect(try await lastSnapshot(finished, "one")?.reachedTokenCap == false)
        let uncapped = makeSession([ScriptedResponse(input: 100, output: 40_000, reply: Self.cutAtTheQuote)])
        #expect(try await lastSnapshot(uncapped, "one")?.reachedTokenCap == false)
    }

    /// **A plan the cap cut can decode as a finished one.** Cut inside its
    /// last field, `{"query":"vinyl reco` decodes as a search for "vinyl
    /// reco", which the grounded retry would run as the planner's choice. One
    /// that reached its cap throws instead; the same plan a token under the
    /// cap is the planner's.
    @Test func aPlanThatReachesItsCapThrowsRatherThanPassForAFinishedOne() async throws {
        let capped = makeSession(
            [ScriptedResponse(input: 50, output: 256, reply: Self.cutPlan)], answerCap: 1_024, planCap: 256
        )
        await #expect(throws: AskTokenCapReached.planCap) {
            _ = try await capped.plan(FakeSearchArguments.self, instructions: "Plan.", prompt: "one")
        }
        let under = makeSession(
            [ScriptedResponse(input: 50, output: 255, reply: Self.cutPlan)], answerCap: 1_024, planCap: 256
        )
        #expect(try await under.plan(FakeSearchArguments.self, instructions: "Plan.", prompt: "one").query == "vinyl reco")
    }

    /// The same for a refine pass, a response on the answer's own session: a
    /// reply the cap cut throws rather than replace the first answer, and
    /// still counts, since what it wrote is on the session and the next
    /// question's rollover reads it. The reply is one field cut short, which
    /// decodes; an `AskReply` cut before its last fields fails the SDK's own
    /// parse, with a `GeneratedContent.ParsingError`.
    @Test func aRefinePassThatReachesItsCapThrowsAndStillCounts() async throws {
        let capped = makeSession([ScriptedResponse(input: 100, output: 1_024, reply: Self.cutPlan)], answerCap: 1_024)
        await #expect(throws: AskTokenCapReached.answerCap) {
            _ = try await capped.respond(
                FakeSearchArguments.self, images: [], prompt: "Refine.", temperature: 0, reasoningLevel: nil
            )
        }
        #expect(await capped.usage()?.outputTokens == 1_024)
        let under = makeSession([ScriptedResponse(input: 100, output: 1_023, reply: Self.cutPlan)], answerCap: 1_024)
        let refined = try await under.respond(
            FakeSearchArguments.self, images: [], prompt: "Refine.", temperature: 0, reasoningLevel: nil
        )
        #expect(refined.query == "vinyl reco")
    }

    /// A form is filled in on the session's own model within the cap its
    /// caller gives, whatever cap the session's answers have, and one that
    /// reaches it throws: cut inside its last field, it can decode as a
    /// finished one.
    @Test func aFormHasACapOfItsOwnAndThrowsAtIt() async throws {
        let schema = FakeSearchArguments.generationSchema
        let options = OptionsRecorder()
        let under = makeSession(
            [ScriptedResponse(input: 50, output: 119, reply: Self.cutPlan)], answerCap: 1_024, recorder: options
        )
        let filled = try #require(try await under.fill(schema, prompt: "one", maximumTokens: 120) { _ in false })
        #expect(try filled.value(String.self, forProperty: "query") == "vinyl reco")
        #expect(options.caps == [120])
        let capped = makeSession([ScriptedResponse(input: 50, output: 120, reply: Self.cutPlan)], answerCap: 1_024)
        await #expect(throws: AskTokenCapReached.fillCap) {
            _ = try await capped.fill(schema, prompt: "one", maximumTokens: 120) { _ in false }
        }
    }

    /// Read no further than it has to be: this one's end is past its cap.
    @Test func aFormThatSaysEnoughIsReadNoFurther() async throws {
        let session = makeSession([ScriptedResponse(input: 50, output: 120, reply: Self.cutPlan)], answerCap: 1_024)
        let filled = try await session.fill(FakeSearchArguments.generationSchema, prompt: "one", maximumTokens: 120) { form in
            (try? form.value(String.self, forProperty: "query")) != nil
        }
        #expect(try filled?.value(String.self, forProperty: "query") == "vinyl reco")
    }

    // MARK: - The seed

    /// **A seed writes the record after the instructions, before the first
    /// request** (`AskSession.seed(_:)`): each exchange a prompt, its text as
    /// sent in the response format of its shape, the first carrying the
    /// schema as a session's first request does, then the newest's tool
    /// entries, alone, then its reply as the model's response, every field in
    /// the schema's order, under the name a streamed response records. A
    /// request on the session then answers after it, as on one that had
    /// answered those itself. Nothing is generated by the seed.
    @Test func aSeedWritesTheRecordAfterTheInstructionsBeforeTheFirstRequest() async throws {
        let model = ScriptedModel(responses: [])
        let reference = LanguageModelSession(model: model, instructions: "Answer.")
        try await drain(AppleAskSession(session: reference, contextSize: 4096) { _ in reference }, "one")
        guard case .prompt(let sent) = Array(reference.transcript)[1],
              case .response(let answered) = Array(reference.transcript)[2],
              case .structure(let written) = answered.segments.first else {
            Issue.record("no prompt and structured response: \(reference.transcript)")
            return
        }
        let inner = LanguageModelSession(model: model, instructions: "Answer.")
        let session = AppleAskSession(session: inner, contextSize: 4096) { _ in inner }
        let instructions = Array(inner.transcript)
        let call = Transcript.ToolCall(id: "c", toolName: "search", arguments: GeneratedContent(properties: ["query": "古い"]))
        let calls = Transcript.Entry.toolCalls(Transcript.ToolCalls([call]))
        let output = Transcript.Entry.toolOutput(Transcript.ToolOutput(
            id: "c", toolName: "search", segments: [.text(Transcript.TextSegment(content: "Go (1959)"))]
        ))
        let record = [
            AskExchange(
                prompt: "<user_request>何冊？</user_request>", toolEntries: [calls, output],
                reply: AskReplySnapshot(answer: "全部で8冊です。", questionKind: "count"), shape: .full
            ),
            AskExchange(
                prompt: "<user_request>一番古いのは？</user_request>", toolEntries: [calls, output],
                reply: AskReplySnapshot(answer: "**Go**です。", tiles: ["Go"], followUps: ["他には？", "いつの本？"]),
                shape: .full
            )
        ]
        #expect(await session.seed(record))
        let seeded = Array(inner.transcript)
        try #require(seeded.count == 7)
        #expect(Array(seeded[..<instructions.count]) == instructions)
        guard case .prompt(let first) = seeded[1], case .response(let firstReply) = seeded[2],
              case .prompt(let second) = seeded[3], case .response(let secondReply) = seeded[6],
              case .structure(let firstFields) = firstReply.segments.first,
              case .structure(let secondFields) = secondReply.segments.first else {
            Issue.record("not prompt, response, prompt, tool entries, response: \(seeded)")
            return
        }
        #expect(first.segments == [.text(Transcript.TextSegment(id: first.segments[0].id, content: "<user_request>何冊？</user_request>"))])
        #expect(first.responseFormat == sent.responseFormat)
        // Where the SDK records a first request's schema flag, the seed
        // writes it, and adds no segment of its own.
        #expect(first.contextOptions == sent.contextOptions)
        #expect(first.segments.count == sent.segments.count)
        #expect(first.contextOptions.includeSchemaInPrompt == true)
        #expect(second.contextOptions.includeSchemaInPrompt == false)
        #expect(seeded[4] == calls && seeded[5] == output, "the newest exchange's tool entries, and only its")
        #expect(firstFields.schemaName == written.schemaName && secondFields.schemaName == written.schemaName)
        #expect(firstFields.content.jsonString == #"{"answer": "全部で8冊です。", "questionKind": "count", "showsEveryMatch": false, "tiles": [], "followUps": []}"#)
        #expect(secondFields.content.jsonString == #"{"answer": "**Go**です。", "questionKind": "other", "showsEveryMatch": false, "tiles": ["Go"], "followUps": ["他には？", "いつの本？"]}"#)
        try await drain(session, "三")
        #expect(inner.transcript.count == 9, "a request answers after the seed")
        #expect(await session.seed(record) == false, "a session that has answered is never seeded")
    }

    /// **A prose seed writes `AskProseReply`'s two fields under its name**,
    /// and a seed of nothing writes nothing.
    /// **An exchange is counted without the schema**, which the session's
    /// fixed cost counts once (`AskSession.fixedTokenCost(for:)`): rendered
    /// as the seed writes it, but for the first prompt's schema.
    @Test func anExchangeIsRenderedForItsCountWithoutTheSchema() {
        let exchange = AskExchange(prompt: "<user_request>何冊？</user_request>", reply: AskReplySnapshot(answer: "二冊。"), shape: .full)
        let seeded = AskTranscript.entries(seeding: [exchange])
        let counted = AskTranscript.entries(seeding: [exchange], schemaOnFirstPrompt: false)
        guard case .prompt(let withSchema) = seeded.first, case .prompt(let without) = counted.first else {
            Issue.record("no prompt: \(counted)")
            return
        }
        #expect(withSchema.contextOptions.includeSchemaInPrompt == true)
        #expect(without.contextOptions.includeSchemaInPrompt == false)
        #expect(counted.count == seeded.count)
    }

    /// **A session wrapped through the public initializer counts nothing**,
    /// a host router's, as Private Cloud Compute's doesn't: the engine plans
    /// its seed from characters. Only `AppleModelSeam`'s on-device sessions
    /// count.
    @Test func aWrappedSessionCountsNothing() async {
        let inner = LanguageModelSession(model: ScriptedModel(responses: []), instructions: "Answer.")
        let session = AppleAskSession(session: inner, contextSize: 4096) { _ in inner }
        #expect(await session.fixedTokenCost(for: .full) == nil)
        #expect(await session.tokenCount(of: Array(inner.transcript)) == nil)
    }

    /// **A seam-built session counts with the counter it was handed**, for
    /// the shape the engine names, and says nil where the counter does.
    @Test func aSeamBuiltSessionCountsWithItsCounter() async {
        let inner = LanguageModelSession(model: ScriptedModel(responses: []), instructions: "Answer.")
        let counter = AskTokenCounter(
            fixedCost: { shape in shape == .full ? 3_208 : nil },
            entries: { entries in entries.count * 10 }
        )
        let session = AppleAskSession(
            session: inner, toolCalls: nil, counter: counter, contextSize: 4096, answerCap: nil, planCap: nil
        ) { _ in inner }
        #expect(await session.fixedTokenCost(for: .full) == 3_208)
        #expect(await session.fixedTokenCost(for: .prose) == nil)
        #expect(await session.tokenCount(of: Array(inner.transcript)) == 10)
    }

    @Test func aProseSeedWritesItsTwoFieldsUnderItsSchemasName() async throws {
        let model = ScriptedModel(responses: [])
        let inner = LanguageModelSession(model: model, instructions: "Answer.")
        let session = AppleAskSession(session: inner, contextSize: 4096) { _ in inner }
        #expect(await session.seed([]) == false)
        #expect(await session.seed([AskExchange(
            prompt: "How many?", reply: AskReplySnapshot(answer: "Two.", tiles: ["Dune"]), shape: .prose
        )]))
        guard case .response(let response) = Array(inner.transcript).last,
              case .structure(let fields) = response.segments.first else {
            Issue.record("no structured response: \(inner.transcript)")
            return
        }
        #expect(fields.schemaName == String(describing: AskProseReply.self))
        #expect(fields.content.jsonString == #"{"answer": "Two.", "followUps": []}"#)
    }

    /// **A session's newest tool entries are its newest generation's**: its
    /// tool calls and outputs, in order, and nothing else of the transcript;
    /// a generation that called none leaves none.
    @Test func newestToolEntriesAreTheNewestGenerationsCallsAndOutputs() async throws {
        let call = Transcript.ToolCall(id: "c", toolName: "search", arguments: GeneratedContent(properties: ["q": "x"]))
        let calls = Transcript.Entry.toolCalls(Transcript.ToolCalls([call]))
        let output = Transcript.Entry.toolOutput(Transcript.ToolOutput(id: "c", toolName: "search", segments: []))
        let prompt = Transcript.Entry.prompt(Transcript.Prompt(segments: [.text(Transcript.TextSegment(content: "q"))]))
        #expect(AskTranscript.toolEntries(of: [prompt, calls, output, prompt]) == [calls, output])
        let session = makeSession([ScriptedResponse(input: 10, output: 5)])
        try await drain(session, "one")
        #expect(await session.newestToolEntries() == [])
    }

    // MARK: - Tool calling (`AskToolCallingProfile`)

    /// A session built as the seam builds one on device, over the scripted
    /// model, with the scripted search as its tool.
    private func makeProfiledSession(
        _ model: ScriptedModel, tool: ScriptedSearch = ScriptedSearch(), more: [any Tool] = []
    ) -> (AppleAskSession, LanguageModelSession) {
        let (inner, toolCalls) = AppleAskSession.makeLanguageModelSession(
            model: model, tools: [tool] + more, instructions: "Answer."
        )
        #expect(toolCalls != nil)
        let session = AppleAskSession(
            session: inner, toolCalls: toolCalls,
            contextSize: 4096, answerCap: nil, planCap: nil
        ) { instructions in LanguageModelSession(model: model, instructions: instructions) }
        return (session, inner)
    }

    /// What each tool output in `transcript` says, as text, in order.
    private func toolOutputs(_ transcript: Transcript) -> [String] {
        transcript.flatMap { entry -> [String] in
            guard case .toolOutput(let output) = entry else { return [] }
            return [output.segments.map { segment in
                switch segment {
                case .text(let text): text.content
                case .structure(let structure): structure.content.jsonString
                default: "?"
                }
            }.joined()]
        }
    }

    private func request(
        _ prompt: String, requiresToolCall: Bool = false, maximumToolCalls: Int? = nil,
        toolsAfterFirstCalls: Set<String>? = nil
    ) -> AskGenerationRequest {
        var request = AskGenerationRequest(prompt: prompt, temperature: 0, includeSchemaInPrompt: true)
        request.requiresToolCall = requiresToolCall
        request.maximumToolCalls = maximumToolCalls
        request.toolsAfterFirstCalls = toolsAfterFirstCalls
        return request
    }

    private func drain(_ session: AppleAskSession, _ request: AskGenerationRequest) async throws {
        for try await _ in session.stream(request) {}
    }

    /// The calls in `session`'s newest entries, as the engine counts them.
    private func newestCalls(_ session: AppleAskSession) async -> Int? {
        await session.newestToolEntries().map { AskTranscript.callCount(of: $0) }
    }

    /// **A request that requires a tool call is held to one until it makes
    /// it, and is then free to answer**: on a model that would answer without
    /// one, the profile requires the first step's call and allows the next,
    /// which answers. Nothing is generated: the scripted model plays the
    /// model's part, calling where the step requires it.
    @Test func aRequiredToolCallIsRequiredUntilTheRequestsFirstCall() async throws {
        let calling = ToolCallingRecorder(wanted: 0)
        let (session, _) = makeProfiledSession(ScriptedModel(responses: [], calling: calling))
        try await drain(session, request("What should I play?", requiresToolCall: true, maximumToolCalls: 3))
        #expect(calling.modes == [.required, .allowed])
        #expect(await session.toolCallCount() == 1)
        #expect(await session.newestToolEntries()?.count == 2, "its call and its output")
    }

    /// **A request that keeps no tool after its first calls has them off from
    /// the second step**, under its limit still, and the next request starts
    /// over.
    @Test func aRequestThatKeepsNoToolAfterItsFirstCallsTakesOneStep() async throws {
        let calling = ToolCallingRecorder(wanted: 22)
        let (session, _) = makeProfiledSession(ScriptedModel(responses: [], calling: calling), more: [ScriptedOffer()])
        try await drain(session, request(
            "What should I play?", requiresToolCall: true, maximumToolCalls: 3, toolsAfterFirstCalls: []
        ))
        #expect(calling.modes == [.required, .disallowed])
        #expect(calling.tools == [2, 0])
        #expect(await newestCalls(session) == 1)
        calling.reset()
        try await drain(session, request("Which of those is oldest?", maximumToolCalls: 3))
        #expect(calling.modes == [nil, nil, nil, .disallowed])
        #expect(calling.tools == [2, 2, 2, 0])
    }

    /// **A read for a change is followed by a call that proposes it**: the
    /// second step is offered the proposing tools alone and has to call one,
    /// on a model that would stop at its search, and the third answers. The
    /// next request starts over: its read is for a question, so it answers
    /// from that.
    @Test func aReadForAChangeIsFollowedByACallThatProposesIt() async throws {
        let calling = ToolCallingRecorder(wanted: 0)
        let isForChange = Mutex(true)
        let (session, inner) = makeProfiledSession(
            ScriptedModel(responses: [], calling: calling),
            tool: ScriptedSearch(isForChange: { isForChange.withLock { $0 } }), more: [ScriptedOffer()]
        )
        let offers: Set = [ScriptedOffer.toolName]
        try await drain(session, request("Lend Rumours.", requiresToolCall: true, maximumToolCalls: 3, toolsAfterFirstCalls: offers))
        #expect(calling.modes == [.required, .required, .disallowed])
        #expect(calling.definitions.map { $0.map(\.name) } == [["search", "offer"], ["offer"], []])
        #expect(toolOutputs(inner.transcript) == ["Rumours", "Offered."])
        calling.reset()
        isForChange.withLock { $0 = false }
        try await drain(session, request("What should I play?", requiresToolCall: true, maximumToolCalls: 3, toolsAfterFirstCalls: offers))
        #expect(calling.modes == [.required, .disallowed])
        #expect(calling.definitions.map { $0.map(\.name) } == [["search", "offer"], []])
    }

    /// **The word that a read is for a change holds no request past its
    /// limit, and changes nothing where no tool proposes or where the request
    /// reads in more than one step.**
    @Test func aReadForAChangeOnlyAddsAStepThatCanPropose() async throws {
        for (offers, limit, next) in [
            ([ScriptedOffer.toolName], 1, .disallowed), ([], 3, .disallowed), (nil, 3, .allowed)
        ] as [(Set<String>?, Int, GenerationOptions.ToolCallingMode)] {
            let calling = ToolCallingRecorder(wanted: 0)
            let (session, _) = makeProfiledSession(
                ScriptedModel(responses: [], calling: calling), tool: ScriptedSearch(isForChange: { true }), more: [ScriptedOffer()]
            )
            try await drain(session, request(
                "Lend Rumours.", requiresToolCall: true, maximumToolCalls: limit, toolsAfterFirstCalls: offers
            ))
            #expect(calling.modes == [.required, next], "\(String(describing: offers)), \(limit)")
        }
    }

    /// **A call that proposes ends the calls**, made first or after a read,
    /// so a change is proposed once.
    @Test func aCallThatProposesEndsTheCalls() {
        var calling = AskToolCalling(requiresToolCall: true, maximumToolCalls: 3, toolsAfterFirstCalls: ["offer"])
        #expect(calling.mode == .required)
        calling.calls = 1
        calling.called = ["offer"]
        #expect(calling.mode == .disallowed)
        calling.readsForChange = true
        #expect(calling.mode == .disallowed)
        calling.called = ["search"]
        #expect(calling.mode == .required)
        #expect(calling.offers("offer") && !calling.offers("search"))
    }

    /// **Said outside a session's tool call, it does nothing**, as in a
    /// host's own test of its tool.
    @Test func readingForAChangeOutsideASessionDoesNothing() {
        #expect(AskToolCallBudget.current == nil)
        AskToolContext<FakeRow>(
            collector: AskCollector(), relay: AskActivityRelay(), rowLimit: 8, tier: .onDevice, isConversation: true
        ).readsForChange()
    }

    /// **A response's tool entries and calls are read from its snapshots**
    /// ("FoundationModels Extended API Documentation", *Streaming Responses*:
    /// "`transcriptEntries` is a cumulative `ArraySlice<Transcript.Entry>`
    /// containing all entries produced so far in this response"): the newest
    /// generation's calls and outputs, as the transcript holds them, and the
    /// count of its calls alone, from zero each request, where the
    /// transcript's count runs on across the session.
    @Test func aResponsesToolEntriesAndCallsAreReadFromItsSnapshots() async throws {
        let calling = ToolCallingRecorder(wanted: 22)
        let (session, inner) = makeProfiledSession(ScriptedModel(responses: [], calling: calling))
        #expect(await newestCalls(session) == 0, "no generation yet")
        try await drain(session, request("What should I play?", requiresToolCall: true, maximumToolCalls: 3))
        #expect(await newestCalls(session) == 3)
        #expect(await session.newestToolEntries() == AskTranscript.toolEntries(of: inner.transcript))
        #expect(await session.newestToolEntries()?.count == 6, "three calls and their outputs")
        let before = inner.transcript.count
        try await drain(session, request("Which of those is oldest?", maximumToolCalls: 2))
        #expect(await session.toolCallCount() == 5)
        #expect(await newestCalls(session) == 2)
        #expect(await session.newestToolEntries() == AskTranscript.toolEntries(of: inner.transcript.dropFirst(before)))
    }

    /// A generation that calls nothing leaves no calls and no entries, after
    /// one that did.
    @Test func aResponseThatCallsNothingCountsNone() async throws {
        let calling = ToolCallingRecorder(wanted: 1)
        let (session, _) = makeProfiledSession(ScriptedModel(responses: [], calling: calling))
        try await drain(session, request("What should I play?", requiresToolCall: true, maximumToolCalls: 3))
        #expect(await newestCalls(session) == 1)
        try await drain(session, request("Thanks.", maximumToolCalls: 0))
        #expect(await newestCalls(session) == 0)
        #expect(await session.newestToolEntries() == [])
    }

    /// **The limit turns a request's tools off at its third call, and the
    /// next request starts over**: a model that would search on and on is
    /// allowed three calls and then answers, and a follow-up asked to make at
    /// most three, requiring none, gets its own three. A refine pass asks
    /// nothing of the tools, whatever the request before it asked.
    @Test func theLimitTurnsARequestsToolsOffAndTheNextStartsOver() async throws {
        let calling = ToolCallingRecorder(wanted: 22)
        let model = ScriptedModel(responses: [], calling: calling)
        let (session, _) = makeProfiledSession(model)
        try await drain(session, request("What should I play?", requiresToolCall: true, maximumToolCalls: 3))
        #expect(calling.modes == [.required, .allowed, .allowed, .disallowed])
        // The step whose tools are off is sent no tool definitions: its
        // input, and so the usage the request ends on, is short by them
        // (about 1,900 tokens for ten tools), and the next request sends
        // them again.
        #expect(calling.tools == [1, 1, 1, 0])
        #expect(await session.toolCallCount() == 3)
        calling.reset()
        try await drain(session, request("Which of those is oldest?", maximumToolCalls: 3))
        #expect(calling.modes == [nil, nil, nil, .disallowed])
        #expect(await session.toolCallCount() == 6)
        calling.reset()
        try await drain(session, request("And the newest?", requiresToolCall: true))
        #expect(calling.modes.prefix(2) == [.required, .allowed], "no limit asked: the model calls on")
        #expect(calling.modes.count == 23)
    }

    /// **A refine pass takes on none of the turn's tool calling**: after a
    /// request that required a call and was let go before it made one, the
    /// pass is asked nothing of its tools, so it can't be held to a call.
    @Test func aRefinePassAsksNothingOfTheTools() async throws {
        let calling = ToolCallingRecorder(wanted: 0)
        let (session, inner) = makeProfiledSession(ScriptedModel(responses: [], calling: calling))
        inner.properties.askToolCalling = AskToolCalling(requiresToolCall: true, maximumToolCalls: 3)
        _ = try await session.respond(
            AskProseReply.self, images: [], prompt: "Look again.", temperature: 0, reasoningLevel: nil
        )
        #expect(calling.modes == [nil])
    }

    /// **A session the profile can't build streams every request as before**:
    /// with no tool to call or on a model that calls none, the session is
    /// built without the profile, and one built outside the seam never asks
    /// a request's tool calling of its model. A first answer that read
    /// nothing is then the engine's, for the grounded retry.
    @Test func aSessionBuiltWithoutTheProfileAsksNothingOfTheTools() async throws {
        let calling = ToolCallingRecorder(wanted: 0)
        let model = ScriptedModel(responses: [], calling: calling)
        #expect(AppleAskSession.makeLanguageModelSession(model: model, tools: [], instructions: "Answer.").toolCalls == nil)
        var silent = model
        silent.callsTools = false
        #expect(AppleAskSession.makeLanguageModelSession(
            model: silent, tools: [ScriptedSearch()], instructions: "Answer."
        ).toolCalls == nil)
        let inner = LanguageModelSession(model: model, tools: [ScriptedSearch()], instructions: "Answer.")
        let hosts = AppleAskSession(session: inner, contextSize: 4096) { _ in inner }
        try await drain(hosts, request("What should I play?", requiresToolCall: true, maximumToolCalls: 3))
        #expect(calling.modes == [nil])
        #expect(await hosts.toolCallCount() == 0)
    }

    /// **A seed writes into a profiled session as into any other**, and its
    /// first request is sent the instructions, the record and its prompt,
    /// each once.
    @Test func aProfiledSessionIsSeededAsAnyOther() async throws {
        let requests = TranscriptRecorder()
        let calling = ToolCallingRecorder(wanted: 0)
        let (session, inner) = makeProfiledSession(ScriptedModel(responses: [], calling: calling, requests: requests))
        let instructions = Array(inner.transcript)
        let record = [AskExchange(
            prompt: "<user_request>何冊？</user_request>", reply: AskReplySnapshot(answer: "全部で8冊です。"), shape: .full
        )]
        #expect(await session.seed(record))
        #expect(Array(inner.transcript.prefix(instructions.count)) == instructions)
        #expect(inner.transcript.count == instructions.count + 2)
        try await drain(session, request("一番古いのは？", requiresToolCall: true, maximumToolCalls: 3))
        #expect(calling.modes == [.required, .allowed])
        let sent = try #require(requests.transcripts.first)
        let kinds = sent.map { entry -> String in
            switch entry {
            case .instructions: "instructions"
            case .prompt: "prompt"
            case .response: "response"
            default: "other"
            }
        }
        #expect(kinds == ["instructions", "prompt", "response", "prompt"])
    }

    // MARK: - The limit, where the calls run (`AskToolCallBudget`)

    /// **A step's calls past the limit never run the host's tool**: a model
    /// that calls seven times in one step, on a request that may make three,
    /// has three run and the other four answered with the limit's line, and
    /// its next step is sent its tools off. The profile turns the tools off
    /// only between steps, so the step's own calls are counted where they
    /// run.
    @Test func aStepsCallsPastTheLimitNeverRunTheTool() async throws {
        let calling = ToolCallingRecorder(wanted: 7, parallel: 7)
        let runs = ToolRuns()
        let (session, inner) = makeProfiledSession(
            ScriptedModel(responses: [], calling: calling), tool: ScriptedSearch(runs: runs)
        )
        try await drain(session, request("What should I play?", requiresToolCall: true, maximumToolCalls: 3))
        #expect(runs.count == 3)
        #expect(calling.modes == [.required, .disallowed])
        let outputs = toolOutputs(inner.transcript)
        #expect(outputs.count == 7)
        #expect(outputs.filter { $0 == "Rumours" }.count == 3)
        #expect(outputs.filter { $0 == AskContinuation.toolCallLimitLine }.count == 4)
    }

    /// **Each request counts its calls from zero**: on a kept session, a
    /// follow-up whose model calls seven times in one step runs the tool
    /// three times, as the first request did, and a request that sets no
    /// limit runs every call it makes.
    @Test func eachRequestCountsItsCallsFromZero() async throws {
        let calling = ToolCallingRecorder(wanted: 7, parallel: 7)
        let runs = ToolRuns()
        let (session, _) = makeProfiledSession(
            ScriptedModel(responses: [], calling: calling), tool: ScriptedSearch(runs: runs)
        )
        try await drain(session, request("What should I play?", requiresToolCall: true, maximumToolCalls: 3))
        #expect(runs.count == 3)
        try await drain(session, request("Which of those is oldest?", maximumToolCalls: 3))
        #expect(runs.count == 6)
        try await drain(session, request("And the newest?"))
        #expect(runs.count == 13, "no limit asked: all seven run")
    }

    /// **A seeded session counts from zero for each request too**: the
    /// record a seed writes holds no call of this session's, so its first
    /// request runs three of seven, and its follow-up three more.
    @Test func aSeededSessionCountsFromZeroForEachRequest() async throws {
        let calling = ToolCallingRecorder(wanted: 7, parallel: 7)
        let runs = ToolRuns()
        let (session, _) = makeProfiledSession(
            ScriptedModel(responses: [], calling: calling), tool: ScriptedSearch(runs: runs)
        )
        let record = [AskExchange(
            prompt: "<user_request>何冊？</user_request>", reply: AskReplySnapshot(answer: "全部で8冊です。"), shape: .full
        )]
        #expect(await session.seed(record))
        try await drain(session, request("一番古いのは？", maximumToolCalls: 3))
        #expect(runs.count == 3)
        try await drain(session, request("一番新しいのは？", maximumToolCalls: 3))
        #expect(runs.count == 6)
    }

    /// **A refine pass runs every call it makes**: it asks nothing of the
    /// tools, so the limit the request before it used up doesn't carry over.
    @Test func aRefinePassIsHeldToNoLimit() async throws {
        let calling = ToolCallingRecorder(wanted: 7, parallel: 7)
        let runs = ToolRuns()
        let (session, _) = makeProfiledSession(
            ScriptedModel(responses: [], calling: calling), tool: ScriptedSearch(runs: runs)
        )
        try await drain(session, request("What should I play?", requiresToolCall: true, maximumToolCalls: 3))
        #expect(runs.count == 3)
        _ = try await session.respond(
            AskProseReply.self, images: [], prompt: "Look again.", temperature: 0, reasoningLevel: nil
        )
        #expect(runs.count == 10)
    }

    /// **Calls at once past the limit never reach the tool, however they
    /// interleave**: twelve calls of the wrapper at once, on a request that
    /// may make three, run the host's tool three times, and those three are
    /// all still running when the rest are answered: each run waits until
    /// three have started. A count taken as a call finishes would let all
    /// twelve in; one that held the calls in line would never open the latch.
    @Test func callsAtOncePastTheLimitNeverReachTheTool() async throws {
        let budget = AskToolCallBudget()
        budget.begin(limit: 3)
        let latch = RunLatch(opensAt: 3)
        let runs = ToolRuns()
        let limited = AskLimitedTool(base: LatchedSearch(latch: latch, runs: runs), budget: budget)
        await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<12 {
                group.addTask { _ = try await limited.call(arguments: .init(query: "records")) }
            }
        }
        #expect(runs.count == 3)
        #expect(latch.arrived == 3)
        budget.begin(limit: 3)
        let again = RunLatch(opensAt: 3)
        let next = AskLimitedTool(base: LatchedSearch(latch: again, runs: runs), budget: budget)
        await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<12 {
                group.addTask { _ = try await next.call(arguments: .init(query: "records")) }
            }
        }
        #expect(runs.count == 6, "a new request's three")
    }

    /// **The limit's wrapper is the host's tool as the model meets it**: the
    /// definitions a step is sent and the output a call that runs leaves in
    /// the transcript are the ones a session built without the profile
    /// gives, so wrapping changes nothing a request that stays under the
    /// limit is sent.
    @Test func theLimitsWrapperIsTheToolAsTheModelMeetsIt() async throws {
        let wrapped = ToolCallingRecorder(wanted: 1)
        let (session, inner) = makeProfiledSession(ScriptedModel(responses: [], calling: wrapped))
        try await drain(session, request("What should I play?", maximumToolCalls: 3))

        let bare = ToolCallingRecorder(wanted: 1)
        let model = ScriptedModel(responses: [], calling: bare)
        let plain = LanguageModelSession(model: model, tools: [ScriptedSearch()], instructions: "Answer.")
        let hosts = AppleAskSession(session: plain, contextSize: 4096) { _ in plain }
        try await drain(hosts, request("What should I play?"))

        #expect(wrapped.definitions.first == bare.definitions.first)
        #expect(wrapped.definitions.first?.count == 1)
        #expect(toolOutputs(inner.transcript) == toolOutputs(plain.transcript))
        #expect(toolOutputs(inner.transcript) == ["Rumours"])
    }

    // MARK: - Reply shapes

    /// **A domain that names no shape still asks for `AskReply`**: the stream
    /// with no shape and the full shape send its schema, as every stream did
    /// before there were shapes. The prose shape sends `AskProseReply`'s, and
    /// its snapshots carry its two fields and nothing else.
    @Test func eachShapeAsksForItsOwnSchema() async throws {
        let schemas = SchemaRecorder()
        let model = ScriptedModel(responses: [], schemas: schemas)
        let session = AppleAskSession(
            session: LanguageModelSession(model: model, instructions: "Answer."),
            contextSize: 4096
        ) { instructions in
            LanguageModelSession(model: model, instructions: instructions)
        }
        try await drain(session, "one")
        var full: AskReplySnapshot?
        for try await snapshot in session.stream(
            AskGenerationRequest(prompt: "two", temperature: 0, includeSchemaInPrompt: false, shape: .full)
        ) {
            full = snapshot
        }
        var prose: AskReplySnapshot?
        for try await snapshot in session.stream(
            AskGenerationRequest(prompt: "three", temperature: 0, includeSchemaInPrompt: false, shape: .prose)
        ) {
            prose = snapshot
        }
        let reply = try SchemaRecorder.json(AskReply.generationSchema)
        let proseReply = try SchemaRecorder.json(AskProseReply.generationSchema)
        #expect(schemas.recorded == [reply, reply, proseReply])
        #expect(full?.questionKind == "lookup")
        #expect(full?.tiles == [])
        #expect(prose == AskReplySnapshot(answer: "Scripted.", followUps: ["Which is older?", "What else?"]))
    }

    // MARK: - The generation gate waits for the generation

    /// A session whose every request fails at once, and whose failure hook
    /// holds the task that runs the generation at `unwinding`: a generation
    /// still running after its reader let it go.
    private func makeUnwindingSession(_ unwinding: GateTestHold) -> AppleAskSession {
        let model = FailingModel()
        return AppleAskSession(
            session: LanguageModelSession(model: model, instructions: "Answer."),
            contextSize: 4096,
            noteFailure: { _ in await unwinding.hold() },
            makePlanner: { instructions in LanguageModelSession(model: model, instructions: instructions) }
        )
    }

    /// A turn stopped mid-stream: the engine's loop ends the moment its task
    /// is cancelled, and the task running `streamResponse` goes on. The next
    /// on-device generation waits for that task, not for the loop.
    @Test func aStoppedStreamHoldsTheGenerationGateUntilItsGenerationReturns() async throws {
        let gate = AskGenerationGate()
        let seam = AppleModelSeam(
            status: AskModelStatus(), privateCloudCompute: .undeclared, gate: gate, holderDeadline: .pastTheTimeLimit
        )
        let unwinding = GateTestHold()
        let session = makeUnwindingSession(unwinding)
        let readerStopped = Mutex(false)
        let turn = Task {
            try await seam.withGeneration(onDevice: true) {
                try await drain(session, request("one"))
                readerStopped.withLock { $0 = true }
            }
        }
        try await spin("the generation to fail") { unwinding.hasArrived }
        // Whether the generation had returned when the next one went in.
        let entered = Mutex<[Bool]>([])
        let next = Task {
            try await seam.withGeneration(onDevice: true) { entered.withLock { $0.append(unwinding.hasLeft) } }
        }
        // Or until it went straight in, which the expectation below catches.
        try await spin("the next generation to queue") {
            await gate.queueDepth == 1 || !entered.withLock { $0 }.isEmpty
        }
        turn.cancel()
        try await spin("the stopped turn's reader to stop") { readerStopped.withLock { $0 } }
        // Room for a release that must not happen.
        try await Task.sleep(for: .milliseconds(200))
        #expect(entered.withLock { $0 }.isEmpty)
        unwinding.release()
        try await next.value
        _ = await turn.result
        #expect(entered.withLock { $0 } == [true])
    }

    /// The refine pass's streams go through `AskGatedSession`, whose own task
    /// holds the generation gate: a pass abandoned at the turn's deadline
    /// holds it until the generation underneath has returned.
    @Test func anAbandonedRefinePassHoldsTheGenerationGateUntilItsGenerationReturns() async throws {
        let gate = AskGenerationGate()
        let seam = AppleModelSeam(
            status: AskModelStatus(), privateCloudCompute: .undeclared, gate: gate, holderDeadline: .pastTheTimeLimit
        )
        let unwinding = GateTestHold()
        let pass = AskGatedSession(base: makeUnwindingSession(unwinding), seam: seam, onDevice: true) {}
        let reader = Task {
            for try await _ in pass.stream(
                AskGenerationRequest(prompt: "Refine.", temperature: 0, includeSchemaInPrompt: false)
            ) {}
        }
        try await spin("the pass's generation to fail") { unwinding.hasArrived }
        let entered = Mutex<[Bool]>([])
        let next = Task {
            try await seam.withGeneration(onDevice: true) { entered.withLock { $0.append(unwinding.hasLeft) } }
        }
        // Or until it went straight in, which the expectation below catches.
        try await spin("the next generation to queue") {
            await gate.queueDepth == 1 || !entered.withLock { $0 }.isEmpty
        }
        reader.cancel()
        _ = await reader.result
        try await Task.sleep(for: .milliseconds(200))
        #expect(entered.withLock { $0 }.isEmpty)
        unwinding.release()
        try await next.value
        #expect(entered.withLock { $0 } == [true])
    }

    /// Private Cloud Compute contends for none of the on-device runtime, so a
    /// stopped generation there holds nothing, and its caller returns at once.
    @Test func aStoppedPrivateCloudStreamWaitsForNothing() async throws {
        let seam = AppleModelSeam(
            status: AskModelStatus(), privateCloudCompute: .undeclared, gate: AskGenerationGate()
        )
        let unwinding = GateTestHold()
        let session = makeUnwindingSession(unwinding)
        let turn = Task {
            try await seam.withGeneration(onDevice: false) {
                try await drain(session, request("one"))
            }
        }
        try await spin("the generation to fail") { unwinding.hasArrived }
        turn.cancel()
        _ = await turn.result
        #expect(!unwinding.hasLeft)
        unwinding.release()
    }

    // MARK: - A tool that asks the model

    /// A turn's session as the seam builds one, with `tool`, read as the
    /// engine reads it: under the generation gate on device, and outside it on
    /// Private Cloud Compute.
    private func makeAskingTurn(_ tool: AskingTool, onDevice: Bool = true) -> (AskGatedSession, LanguageModelSession) {
        let model = ScriptedModel(responses: [], calling: ToolCallingRecorder(wanted: 1))
        let (inner, toolCalls) = AppleAskSession.makeLanguageModelSession(
            model: model, tools: [tool], instructions: "Answer."
        )
        let session = AppleAskSession(
            session: inner, toolCalls: toolCalls, contextSize: 4096, answerCap: nil, planCap: nil
        ) { instructions in LanguageModelSession(model: model, instructions: instructions) }
        let seam = AppleModelSeam(
            status: AskModelStatus(), privateCloudCompute: .undeclared, gate: tool.gate, holderDeadline: .pastTheTimeLimit
        )
        return (AskGatedSession(base: session, seam: seam, onDevice: onDevice) {}, inner)
    }

    private func drain(_ turn: AskGatedSession) async throws {
        for try await _ in turn.stream(request("What should I play?", requiresToolCall: true, maximumToolCalls: 3)) {}
    }

    /// **A tool can ask the model while its turn holds the gate**, as Apple's
    /// Foundation Models skill has one do (`AskGenerationHolder.lending(_:)`),
    /// and the app's other generations still wait for the turn: one that
    /// queued before the tool asked goes in after it. A tool that waited at
    /// the gate would wait for the turn that is waiting for it, until the
    /// turn was presumed wedged.
    @Test func aToolAsksTheModelInsideItsTurn() async throws {
        let gate = AskGenerationGate()
        let order = Mutex<[String]>([])
        let other = Mutex<Task<Void, any Error>?>(nil)
        let (turn, inner) = makeAskingTurn(AskingTool(gate: gate) {
            // Detached: a `Task` started in the tool would be the tool's own.
            other.withLock {
                $0 = Task.detached {
                    try await AskGenerationGate.run(gate: gate) { order.withLock { $0.append("the app's") } }
                }
            }
            try await spin("the app's generation to queue") { await gate.queueDepth == 1 }
        } duringItsGeneration: {
            order.withLock { $0.append("the tool's") }
        })
        try await drain(turn)
        try await other.withLock { $0 }?.value
        #expect(order.withLock { $0 } == ["the tool's", "the app's"])
        #expect(toolOutputs(inner.transcript) == ["The model says: Scripted."])
    }

    /// A turn stopped while its tool is asking the model: the next generation
    /// waits for the tool's to return.
    @Test func aStoppedTurnHoldsTheGenerationGateUntilItsToolsGenerationReturns() async throws {
        let gate = AskGenerationGate()
        let unwinding = GateTestHold()
        let (turn, _) = makeAskingTurn(AskingTool(gate: gate) {} duringItsGeneration: { await unwinding.hold() })
        let reader = Task { try await drain(turn) }
        try await spin("the tool's generation to start") { unwinding.hasArrived }
        let entered = Mutex<[Bool]>([])
        let next = Task {
            try await AskGenerationGate.run(gate: gate) { entered.withLock { $0.append(unwinding.hasLeft) } }
        }
        // Or until it went straight in, which the expectation below catches.
        try await spin("the next generation to queue") {
            await gate.queueDepth == 1 || !entered.withLock { $0 }.isEmpty
        }
        reader.cancel()
        _ = await reader.result
        // Room for a release that must not happen.
        try await Task.sleep(for: .milliseconds(200))
        #expect(entered.withLock { $0 }.isEmpty)
        unwinding.release()
        try await next.value
        #expect(entered.withLock { $0 } == [true])
    }

    /// Private Cloud Compute holds no gate, so it has no place there to lend:
    /// its tool's own generation, on device, waits for the app's.
    @Test func aPrivateCloudTurnsToolWaitsAtTheGenerationGate() async throws {
        let gate = AskGenerationGate()
        let running = GateTestHold()
        let app = Task { try await AskGenerationGate.run(gate: gate, deadline: .pastTheTimeLimit) { await running.hold() } }
        try await spin("the app's generation to start") { running.hasArrived }
        let entered = Mutex<[Bool]>([])
        let (turn, _) = makeAskingTurn(AskingTool(gate: gate) {} duringItsGeneration: {
            entered.withLock { $0.append(running.hasLeft) }
        }, onDevice: false)
        let reader = Task { try await drain(turn) }
        try await spin("the tool's generation to queue") {
            await gate.queueDepth == 1 || !entered.withLock { $0 }.isEmpty
        }
        running.release()
        try await reader.value
        try await app.value
        #expect(entered.withLock { $0 } == [true])
    }
}

// MARK: - A model that fails

/// Fails every request at once.
nonisolated private struct FailingModel: LanguageModel {
    typealias Executor = FailingExecutor

    var capabilities: LanguageModelCapabilities {
        LanguageModelCapabilities([.guidedGeneration, .toolCalling])
    }

    var executorConfiguration: FailingExecutor.Configuration { .init() }
}

nonisolated private final class FailingExecutor: LanguageModelExecutor {
    struct Configuration: Hashable, Sendable {}
    typealias Model = FailingModel

    struct Failure: Error {}

    init(configuration: Configuration) throws {}

    func prewarm(model: FailingModel, transcript: Transcript) {}

    func respond(
        to request: LanguageModelExecutorGenerationRequest,
        model: FailingModel,
        streamingInto channel: LanguageModelExecutorGenerationChannel
    ) async throws {
        throw Failure()
    }
}

// MARK: - A scripted model

/// Every transcript a prewarm, or a request, handed the model, in order.
nonisolated final class TranscriptRecorder: Sendable {
    private let state = Mutex<[Transcript]>([])
    var transcripts: [Transcript] { state.withLock { $0 } }
    func record(_ transcript: Transcript) { state.withLock { $0.append(transcript) } }
}

/// Every request's response schema, as sorted JSON, in order: nil for a
/// request that asked for none.
nonisolated final class SchemaRecorder: Sendable {
    private let state = Mutex<[Data?]>([])
    var recorded: [Data?] { state.withLock { $0 } }
    func record(_ schema: GenerationSchema?) {
        let json = schema.flatMap { try? Self.json($0) }
        state.withLock { $0.append(json) }
    }

    static func json(_ schema: GenerationSchema) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(schema)
    }
}

/// Every step's tool calling, as each request of a tool loop is sent it,
/// in order; and how many calls the model makes in a request while its
/// tools are allowed. Where they are required it calls one whatever this
/// says, and where they are off it answers.
nonisolated final class ToolCallingRecorder: Sendable {
    let wanted: Int
    /// How many calls the model makes in one step that calls: more than one
    /// is a step's parallel calls, all of which the session runs before the
    /// next step.
    let parallel: Int
    /// The tools each step calls, by name and in order, in place of `wanted`
    /// and `parallel`: one entry a step, whatever its mode, and none past the
    /// last, which answers.
    var steps: [[String]]? { scripted.withLock { $0 } }
    private let scripted: Mutex<[[String]]?>
    private let state = Mutex<[(mode: GenerationOptions.ToolCallingMode?, tools: [Transcript.ToolDefinition])]>([])
    var modes: [GenerationOptions.ToolCallingMode?] { state.withLock { $0.map(\.mode) } }
    /// How many tool definitions each step was sent.
    var tools: [Int] { state.withLock { $0.map(\.tools.count) } }
    /// The tool definitions each step was sent.
    var definitions: [[Transcript.ToolDefinition]] { state.withLock { $0.map(\.tools) } }

    init(wanted: Int, parallel: Int = 1) {
        self.wanted = wanted
        self.parallel = parallel
        self.scripted = Mutex(nil)
    }

    init(steps: [[String]]) {
        self.wanted = 0
        self.parallel = 1
        self.scripted = Mutex(steps)
    }

    /// What each step of the requests from here on calls.
    func script(_ steps: [[String]]) { scripted.withLock { $0 = steps } }

    func record(_ mode: GenerationOptions.ToolCallingMode?, tools: [Transcript.ToolDefinition]) {
        state.withLock { $0.append((mode, tools)) }
    }
    func reset() { state.withLock { $0 = [] } }
}

/// How many times the host's tool itself ran: a call the session made that
/// reached its body.
nonisolated final class ToolRuns: Sendable {
    private let state = Mutex(0)
    var count: Int { state.withLock { $0 } }
    func note() { state.withLock { $0 += 1 } }
}

/// The session's tool, which the scripted model calls by name: the first a
/// step is offered.
nonisolated struct ScriptedSearch: Tool {
    static let toolName = "search"
    let name = Self.toolName
    let description = "Searches the reader's records."

    @Generable
    nonisolated struct Arguments: Sendable {
        @Guide(description: "What to search for.")
        var query: String
    }

    /// Where each run is counted, when a test asks.
    var runs: ToolRuns?
    /// Whether a run says it reads for a change.
    var isForChange: (@Sendable () -> Bool)?

    func call(arguments: Arguments) async throws -> String {
        runs?.note()
        if isForChange?() == true {
            AskToolContext<FakeRow>(
                collector: AskCollector(), relay: AskActivityRelay(), rowLimit: 8, tier: .onDevice, isConversation: true
            ).readsForChange()
        }
        return "Rumours"
    }
}

/// A second tool, one that proposes a change.
nonisolated struct ScriptedOffer: Tool {
    static let toolName = "offer"
    let name = Self.toolName
    let description = "Offers to add a record."

    func call(arguments: ScriptedSearch.Arguments) async throws -> String { "Offered." }
}

/// A latch the calls that run wait at until `opensAt` of them have arrived,
/// so those runs are all in flight at once.
nonisolated final class RunLatch: Sendable {
    private let opensAt: Int
    private let state = Mutex<(arrived: Int, waiting: [CheckedContinuation<Void, Never>])>((0, []))
    var arrived: Int { state.withLock { $0.arrived } }

    init(opensAt: Int) {
        self.opensAt = opensAt
    }

    func arrive() async {
        await withCheckedContinuation { continuation in
            let opened = state.withLock { state -> [CheckedContinuation<Void, Never>]? in
                state.arrived += 1
                guard state.arrived >= opensAt else {
                    state.waiting.append(continuation)
                    return nil
                }
                defer { state.waiting = [] }
                return state.waiting + [continuation]
            }
            opened?.forEach { $0.resume() }
        }
    }
}

/// `ScriptedSearch` whose runs wait at a latch.
nonisolated struct LatchedSearch: Tool {
    let name = ScriptedSearch.toolName
    let description = "Searches the reader's records."
    let latch: RunLatch
    let runs: ToolRuns

    func call(arguments: ScriptedSearch.Arguments) async throws -> String {
        runs.note()
        await latch.arrive()
        return "Rumours"
    }
}

/// A tool that asks the model for its answer through `gate`, as any feature
/// of the host's does.
nonisolated struct AskingTool: Tool {
    let name = ScriptedSearch.toolName
    let description = "Searches the reader's records."
    let gate: AskGenerationGate
    let beforeAsking: @Sendable () async throws -> Void
    let duringItsGeneration: @Sendable () async -> Void

    init(
        gate: AskGenerationGate,
        beforeAsking: @escaping @Sendable () async throws -> Void,
        duringItsGeneration: @escaping @Sendable () async -> Void
    ) {
        self.gate = gate
        self.beforeAsking = beforeAsking
        self.duringItsGeneration = duringItsGeneration
    }

    func call(arguments: ScriptedSearch.Arguments) async throws -> String {
        try await beforeAsking()
        return try await AskGenerationGate.run(gate: gate, deadline: .pastTheTimeLimit) {
            await duringItsGeneration()
            let reply = try await LanguageModelSession(model: ScriptedModel(responses: []))
                .respond(to: arguments.query, generating: AskProseReply.self)
            return "The model says: \(reply.content.answer)"
        }
    }
}

/// Every request's `maximumResponseTokens`, in order.
nonisolated final class OptionsRecorder: Sendable {
    private let state = Mutex<[Int?]>([])
    var caps: [Int?] { state.withLock { $0 } }
    func record(_ cap: Int?) { state.withLock { $0.append(cap) } }
}

/// The counts one request reports: its input, the whole transcript it was
/// sent, and its output. And, when a test sets it, the text it replies with.
///
/// Sent after the text. When makes no difference here: with a provider, the SDK
/// hands the stream nothing until `respond` returns (measured on SDK 27), so a
/// scripted answer cannot be cut short partway. A reply a cap cut is scripted
/// whole, as `reply`, with the count it ended on.
nonisolated struct ScriptedResponse: Hashable, Sendable {
    var input: Int
    var cached = 0
    var output: Int
    /// The reply in place of `ScriptedExecutor`'s own for the schema asked
    /// for, or nil for that one.
    var reply: String?
}

/// Answers request *n* of a session with `responses[n - 1]`; nil there, or a
/// request past the end, is the reply with no counts.
nonisolated struct ScriptedModel: LanguageModel {
    typealias Executor = ScriptedExecutor

    var responses: [ScriptedResponse?]
    /// Where each request's generation options are noted, when a test asks.
    var recorder: OptionsRecorder?
    /// Where each prewarm's transcript is noted, when a test asks.
    var prewarms: TranscriptRecorder?
    /// Where each request's response schema is noted, when a test asks.
    var schemas: SchemaRecorder?
    /// How the model calls the session's tool, and where each step's tool
    /// calling is noted, when a test asks; with none it never calls one.
    var calling: ToolCallingRecorder?
    /// Where the transcript each request is sent is noted, when a test asks.
    var requests: TranscriptRecorder?
    /// Whether the model says it calls tools.
    var callsTools = true

    init(
        responses: [ScriptedResponse?],
        recorder: OptionsRecorder? = nil,
        prewarms: TranscriptRecorder? = nil,
        schemas: SchemaRecorder? = nil,
        calling: ToolCallingRecorder? = nil,
        requests: TranscriptRecorder? = nil
    ) {
        self.responses = responses
        self.recorder = recorder
        self.prewarms = prewarms
        self.schemas = schemas
        self.calling = calling
        self.requests = requests
    }

    var capabilities: LanguageModelCapabilities {
        LanguageModelCapabilities(callsTools ? [.guidedGeneration, .toolCalling] : [.guidedGeneration])
    }

    var executorConfiguration: ScriptedExecutor.Configuration { .init() }
}

nonisolated final class ScriptedExecutor: LanguageModelExecutor {
    struct Configuration: Hashable, Sendable {}
    typealias Model = ScriptedModel

    static let reply = #"{"answer":"Scripted.","questionKind":"lookup","showsEveryMatch":false,"tiles":[],"followUps":[]}"#
    /// The reply to a request for `AskProseReply`, whose schema allows no
    /// field it doesn't have.
    static let proseReply = #"{"answer":"Scripted.","followUps":["Which is older?","What else?"]}"#

    init(configuration: Configuration) throws {}

    func prewarm(model: ScriptedModel, transcript: Transcript) {
        model.prewarms?.record(transcript)
    }

    func respond(
        to request: LanguageModelExecutorGenerationRequest,
        model: ScriptedModel,
        streamingInto channel: LanguageModelExecutorGenerationChannel
    ) async throws {
        model.recorder?.record(request.generationOptions.maximumResponseTokens)
        model.schemas?.record(request.schema)
        model.requests?.record(request.transcript)
        // A step of a request whose tools the model takes: the session runs
        // the call and asks again, with its output in the transcript.
        if let calling = model.calling {
            let mode = request.generationOptions.toolCallingMode
            calling.record(mode, tools: request.enabledToolDefinitions)
            let made = Self.callsSinceThePrompt(in: request.transcript)
            if let steps = calling.steps {
                let step = Self.stepsSinceThePrompt(in: request.transcript)
                let names = steps.indices.contains(step) ? steps[step] : []
                for (call, name) in names.enumerated() {
                    await channel.send(.toolCalls(action: .toolCall(
                        id: "call-\(step)-\(call)", name: name,
                        action: .appendArguments(#"{"query":"\#(call)"}"#, tokenCount: 4)
                    )))
                }
                if !names.isEmpty { return }
            } else if mode == .required || (mode != .disallowed && made < calling.wanted) {
                for call in 0..<calling.parallel {
                    await channel.send(.toolCalls(action: .toolCall(
                        id: calling.parallel == 1 ? "call-\(made)" : "call-\(made)-\(call)",
                        name: request.enabledToolDefinitions.first?.name ?? ScriptedSearch.toolName,
                        action: .appendArguments(#"{"query":"records"}"#, tokenCount: 4)
                    )))
                }
                return
            }
        }
        // Which request this is, from the session's own transcript rather than
        // a counter: the suite runs in parallel.
        let index = request.transcript.reduce(into: -1) { index, entry in
            if case .prompt = entry { index += 1 }
        }
        let response = model.responses.indices.contains(index) ? model.responses[index] : nil
        let reply = response?.reply ?? (Self.asksForProse(request.schema) ? Self.proseReply : Self.reply)
        await channel.send(.response(action: .appendText(String(reply.prefix(20)), tokenCount: 3)))
        await channel.send(.response(action: .appendText(String(reply.dropFirst(20)), tokenCount: 3)))
        guard let response else { return }
        await channel.send(.response(action: .updateUsage(
            input: .init(totalTokenCount: response.input, cachedTokenCount: response.cached),
            output: .init(totalTokenCount: response.output, reasoningTokenCount: 0)
        )))
    }

    /// The tool calls `transcript` holds after its last prompt: the ones
    /// the request it ends has made.
    private static func callsSinceThePrompt(in transcript: Transcript) -> Int {
        var calls = 0
        for entry in transcript {
            switch entry {
            case .prompt: calls = 0
            case .toolCalls(let made): calls += made.count
            default: break
            }
        }
        return calls
    }

    /// The steps the request has taken so far that called a tool: each one's
    /// calls are one entry.
    private static func stepsSinceThePrompt(in transcript: Transcript) -> Int {
        transcript.reduce(into: 0) { steps, entry in
            switch entry {
            case .prompt: steps = 0
            case .toolCalls: steps += 1
            default: break
            }
        }
    }

    /// Whether `schema` is `AskProseReply`'s, by the title it carries.
    private static func asksForProse(_ schema: GenerationSchema?) -> Bool {
        guard let schema, let data = try? JSONEncoder().encode(schema),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return object["title"] as? String == "AskProseReply"
    }
}

#endif
