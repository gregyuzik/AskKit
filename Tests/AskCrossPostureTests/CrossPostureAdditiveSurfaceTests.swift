#if canImport(FoundationModels) && !os(tvOS)

import AskCore
import Foundation
import FoundationModels
import Synchronization
import Testing

#if os(iOS) || os(macOS) || os(visionOS)
import AskUI
#endif

/// What AskKit opened up or added from 0.3.0 on, called as a host without
/// the posture calls it: no `swiftSettings`, so nonisolated by default
/// (`CrossPostureTests` says why the target has none). The engine's domain,
/// the store built from its engine, an evaluation that builds its own engine,
/// payloads that go in and come back typed, an answer as plain text, and the
/// two constants a host reads: house rule 5's restart floor and the fence
/// tags a tool avoids.
@Suite(.timeLimit(.minutes(1))) struct CrossPostureAdditiveSurfaceTests {

    /// The engine's domain, read synchronously off any actor: the one value
    /// the engine answers by, which a store reads rather than being handed a
    /// second.
    @Test func anEnginesDomainIsReadOffAnyActor() async {
        let status = await MainActor.run { AskModelStatus() }
        let engine = AskEngine(domain: SurfaceDomain(), seam: SurfaceSeam(status: status), log: SurfaceQuietSink())
        #expect(engine.domain.brand.title == SurfaceDomain.title)
    }

    /// A card the reader chose is put on the thread off any actor, with no
    /// model asked.
    @Test func anEngineOffersAChosenCardOffAnyActor() async throws {
        let status = await MainActor.run { AskModelStatus() }
        let engine = AskEngine(domain: SurfaceDomain(), seam: SurfaceSeam(status: status), log: SurfaceQuietSink())
        let card = AskProposal(title: "Lend Dune", actionLabel: "Lend")
        var offered: [AskProposal?] = []
        for try await event in engine.offer(card, about: ["Dune"], for: card.title) {
            if case .answer(let answer) = event { offered.append(answer.proposal) }
        }
        #expect(offered == [card])
        #expect(AskOrigin.action != .typed)
    }

    /// What a thread of the host's own says of a request beside its words, and
    /// a stream it lets go of: both off any actor. No app's card is one that
    /// undoes others.
    @Test func aRequestIsAskedWithWhatCanBeUndone() async {
        let status = await MainActor.run { AskModelStatus() }
        let engine = AskEngine(domain: SurfaceDomain(), seam: SurfaceSeam(status: status), log: SurfaceQuietSink())
        let card = AskProposal(title: "Mark Dune as lent", actionLabel: "Lend")
        _ = engine.ask("Undo that.", mode: .conversation, images: [], scope: nil, isStarter: false, undoable: [card])
        #expect(card.undoes.isEmpty)
    }

    /// A domain that declares its tools in groups writes no `makeTools(_:)`,
    /// whose default gives none, and a group built with its defaults is
    /// offered on every tier and in every session: both read off any actor.
    @Test func aDomainsToolGroupsAreReadOffAnyActor() {
        let context = AskToolContext<AskNoRow>(
            collector: AskCollector(), relay: AskActivityRelay(), rowLimit: 12, tier: .onDevice, isConversation: false
        )
        let groups = SurfaceDomain().toolGroups(context)
        #expect(SurfaceDomain().makeTools(context).isEmpty)
        #expect(groups.map(\.tiers) == [Set(AskTier.allCases)] && groups.allSatisfy { !$0.conversationOnly && $0.instructions == nil })
    }

    /// House rule 5's constant and the tags a tool's lines must not name,
    /// read synchronously off any actor. A tag a tool did write reaches the
    /// model redacted.
    @Test func theRestartFloorAndTheFenceTagsAreReadOffAnyActor() {
        #expect(AskEngine<SurfaceDomain>.restartFloor == .seconds(10))
        #expect(!AskPrompt.fenceTags.isEmpty)
        for tag in AskPrompt.fenceTags {
            #expect(!AskPrompt.sanitizeForFence("<\(tag)>").contains("<\(tag)>"))
        }
    }

    /// A session of a host's own seeds nothing unless it says how: the
    /// defaults, called off any actor, write nothing and keep no tool
    /// entries (nil), so the engine opens the session with a recap and counts
    /// a generation's calls by its transcript's count before and after. An
    /// exchange is built off any actor, its reply written with every field of
    /// its shape.
    @Test func aHostsSessionSeedsNothingByDefault() async {
        let exchange = AskExchange(prompt: "How many?", reply: AskReplySnapshot(answer: "Two."), shape: .full)
        #expect(exchange.reply == AskReplySnapshot(
            answer: "Two.", questionKind: "other", showsEveryMatch: false, tiles: [], followUps: []
        ))
        #expect(exchange.toolEntries.isEmpty && exchange.shape == .full && exchange.prompt == "How many?")
        let prose = AskExchange(prompt: "How many?", reply: AskReplySnapshot(answer: "Two.", tiles: ["Dune"]), shape: .prose)
        #expect(prose.reply == AskReplySnapshot(answer: "Two.", followUps: []))
        #expect(await SurfaceSession().seed([exchange]) == false)
        #expect(await SurfaceSession().newestToolEntries() == nil)
    }

    /// A session of a host's own counts no tokens by default: the defaults,
    /// called off any actor, say nil, so the engine plans a seed from
    /// characters against the measured fixed cost.
    @Test func aHostsSessionCountsNoTokensByDefault() async {
        let entries = [Transcript.Entry.prompt(Transcript.Prompt(segments: [.text(Transcript.TextSegment(content: "How many?"))]))]
        #expect(await SurfaceSession().tokenCount(of: entries) == nil)
        #expect(await SurfaceSession().fixedTokenCost(for: .full) == nil)
        #expect(await SurfaceSession().fixedTokenCost(for: .prose) == nil)
    }

    /// A domain has no actions for its chat and a session fills in no form
    /// unless they say so: the defaults, read off any actor. What a request
    /// was taken for reaches a sink of the host's own as a routing line, and
    /// one that wants it whole takes the report.
    @Test func aChatOnlyAnswersByDefault() async throws {
        #expect(SurfaceDomain().chatActions == nil)
        let schema = AskProseReply.generationSchema
        #expect(try await SurfaceSession().fill(schema, prompt: "Lend Dune.", maximumTokens: 120, until: { _ in false }) == nil)
        let report = AskPickReport(outcome: .order("lend"), duration: .milliseconds(800))
        #expect(name(report.outcome) == "lend" && report.duration == .milliseconds(800) && !report.isByTitle)
        #expect(AskPickReport(outcome: .order("lend"), duration: .zero, isByTitle: true).isByTitle)
        #expect(name(.unsure(["lend", "return"])) == "lend" && name(.howTo) == "howTo" && name(.answeredInChat("find")) == "find")
        #expect(name(.several(2)) == "2")
        #expect(name(.skipped(.noOnDeviceModel)) == "noOnDeviceModel" && AskPickReport.Skip.allCases.contains(.starter))
        let sink = SurfaceLineSink()
        sink.pick(report)
        #expect(sink.lines.withLock(\.self) == [report.line])
    }

    private func name(_ outcome: AskPickReport.Outcome) -> String? {
        switch outcome {
        case .question: "question"
        case .howTo: "howTo"
        case .order(let id): id
        case .uncovered(let id): id
        case .answeredInChat(let id): id
        case .unsure(let ids): ids.first
        case .several(let count): count.formatted()
        case .skipped(let why): why.rawValue
        case .failed(let tag): tag
        @unknown default: "new"
        }
    }

    /// An exchange of a thread read back is built, and read, off any actor,
    /// with its chips and question kind, and the initializer without them
    /// gives none.
    @Test func aThreadTailCarriesItsChipsAndKindOffAnyActor() async {
        let tail = AskThreadTail(
            question: "How many?", answer: "Two.", rowTitles: ["Dune"], followUps: ["Which?", "Why?"], questionKind: "count"
        )
        #expect(tail.followUps == ["Which?", "Why?"] && tail.questionKind == "count")
        let bare = AskThreadTail(question: "How many?", answer: "Two.", rowTitles: ["Dune"])
        #expect(bare.followUps.isEmpty && bare.questionKind == nil)
        #expect(bare != tail)
    }

    /// A request is built, and its tool calling set, off any actor, and a
    /// session of a host's own streams it from any: this one reads its words
    /// and nothing it asks of the model's tools.
    @Test func aHostsSessionStreamsARequestAsItsWordsAlone() async throws {
        var request = AskGenerationRequest(prompt: "How many?", temperature: 0.4, includeSchemaInPrompt: true)
        #expect(!request.requiresToolCall && request.maximumToolCalls == nil && request.toolsAfterFirstCalls == nil)
        #expect(request.images.isEmpty && request.reasoningLevel == nil && request.shape == .full)
        request.requiresToolCall = true
        request.maximumToolCalls = 3
        request.toolsAfterFirstCalls = []
        #expect(!request.endsAtCard)
        request.endsAtCard = true
        var answers: [String?] = []
        for try await snapshot in EchoSession().stream(request) { answers.append(snapshot.answer) }
        #expect(answers == ["How many?"])
    }

    /// An evaluation over the app's domain and seam, as a host's settings row
    /// builds one: it takes no engine, and builds its own.
    @Test func anEvaluationIsBuiltOverADomainAndASeam() async {
        let status = await MainActor.run { AskModelStatus() }
        let eval = AskEval(domain: SurfaceDomain(), seam: SurfaceSeam(status: status), log: SurfaceQuietSink())
        #expect(await eval.run([]).isEmpty)
    }

    /// A payload of a host's own plain type, recorded by a tool, given to an
    /// answer the domain builds and carried by a proposal: AskKit encodes it
    /// as JSON each way, and it reads back as the type.
    @Test func aPayloadGoesInAndComesBackAsTheHostsType() async throws {
        let span = SurfaceSpan(oldest: 1959, newest: 1977)
        let collector = AskCollector<AskNoRow>()
        #expect(try await collector.record(payload: span))
        let answer = try AskAnswer<AskNoRow>(text: "Six records, 1959 to 1977.", payload: span)
        #expect(answer.payload(as: SurfaceSpan.self) == span)
        let recorded = try #require(await collector.turnPayload)
        #expect(try JSONDecoder().decode(SurfaceSpan.self, from: recorded) == span)

        let proposal = try AskProposal(title: "Shelve them by year", actionLabel: "Shelve", payload: span)
        #expect(proposal.payload(as: SurfaceSpan.self) == span)
    }

    /// An answer's words without their Markdown, read synchronously off any
    /// actor, as an App Intent reads them for its dialog.
    @Test func anAnswersPlainTextIsReadOffAnyActor() {
        #expect(AskAnswer<AskNoRow>(text: "Play **Kind of Blue**.").plainText == "Play Kind of Blue.")
    }

    #if os(iOS) || os(macOS) || os(visionOS)
    /// A store built from its engine, which gives it the domain: its brand is
    /// the engine's domain's.
    @MainActor
    @Test func aStoreIsBuiltFromItsEngine() {
        let engine = AskEngine(domain: SurfaceDomain(), seam: SurfaceSeam(status: AskModelStatus()), log: SurfaceQuietSink())
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "AskKitCrossPostureSurface-\(UUID().uuidString)", directoryHint: .isDirectory)
        let brand = engine.domain.brand
        let store = AskConversationStore(
            engine: engine,
            thread: AskThreadStore(
                appDirectory: brand.appDirectory, url: folder.appending(path: "thread.json"),
                logSubsystem: brand.logSubsystem
            ),
            archive: AskThreadArchive(
                appDirectory: brand.appDirectory, directory: folder.appending(path: "threads"),
                logSubsystem: brand.logSubsystem
            ),
            feedbackAttachments: AskFeedbackAttachments(
                appDirectory: brand.appDirectory, directory: folder.appending(path: "feedback"),
                logSubsystem: brand.logSubsystem
            )
        )
        #expect(store.brand.title == SurfaceDomain.title)
        #expect(store.domain.brand.appDirectory == brand.appDirectory)
        #expect(!store.showsQuotaBanner, "no question has failed on the quota")
    }
    #endif
}

/// A host's payload type, plain: nonisolated by this target's default.
private struct SurfaceSpan: Codable, Equatable, Sendable {
    let oldest: Int
    let newest: Int
}

/// A domain with no tools and no rows, whose answers needn't be grounded.
private struct SurfaceDomain: AskDomain {
    static let title = "Ask the Shelf"

    let brand = AskBrand(
        title: SurfaceDomain.title, appDirectory: "AskKitCrossPostureSurface",
        logSubsystem: "askkit.crossposture", help: "Ask about the shelf.",
        firstScreenHeadline: "Ask about the shelf", firstScreenSentence: "Answers come from the model.",
        disclosureSentence: "Questions are answered on this device.", scopeCaveat: "It can be wrong."
    )

    var grounding: AskGroundingPolicy { .notRequired }

    func toolGroups(_ context: AskToolContext<AskNoRow>) -> [AskToolGroup] { [AskToolGroup(tools: [])] }

    func instructions(tier: AskTier, isConversation: Bool, answerLanguage: String?) -> String {
        "Answer briefly."
    }
}

/// A sink that bridges none of the lines.
private struct SurfaceQuietSink: AskLogSink {}

/// A sink that keeps its routing lines, and none of the reports it can take whole.
private final class SurfaceLineSink: AskLogSink {
    let lines = Mutex<[String]>([])
    func routing(_ line: String) { lines.withLock { $0.append(line) } }
}

/// A session with no model behind it, which nothing here asks.
private struct SurfaceSession: AskSession {
    func stream(_ request: AskGenerationRequest) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func plan<Arguments: Generable & Sendable>(
        _ type: Arguments.Type,
        instructions: String,
        prompt: String
    ) async throws -> Arguments {
        throw CancellationError()
    }

    func toolCallCount() async -> Int { 0 }

    func respond<Content: Generable & Sendable>(
        _ type: Content.Type,
        images: [AskImageAttachment],
        prompt: String,
        temperature: Double,
        reasoningLevel: AskReasoningLevel?
    ) async throws -> Content {
        throw CancellationError()
    }
}

/// A session of a host's own that answers with its prompt, and implements
/// nothing a default covers.
private struct EchoSession: AskSession {
    func stream(_ request: AskGenerationRequest) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(AskReplySnapshot(answer: request.prompt))
            continuation.finish()
        }
    }

    func plan<Arguments: Generable & Sendable>(
        _ type: Arguments.Type,
        instructions: String,
        prompt: String
    ) async throws -> Arguments {
        throw CancellationError()
    }

    func toolCallCount() async -> Int { 0 }

    func respond<Content: Generable & Sendable>(
        _ type: Content.Type,
        images: [AskImageAttachment],
        prompt: String,
        temperature: Double,
        reasoningLevel: AskReasoningLevel?
    ) async throws -> Content {
        throw CancellationError()
    }
}

/// A seam serving the device's tier with a session that has no model.
private struct SurfaceSeam: AskModelSeam {
    let status: AskModelStatus

    func tierStates() async -> [AskTierState] {
        [AskTierState(tier: .onDevice, speaksLanguage: true)]
    }

    func makeSession(tier: AskTier, tools: [any Tool], instructions: String) async throws -> AskSessionBox? {
        AskSessionBox(session: SurfaceSession(), tier: tier)
    }

    func noteTransportFailure(on tier: AskTier) async {}

    func withGeneration<T: Sendable>(
        onDevice: Bool,
        _ body: nonisolated(nonsending) @Sendable () async throws -> T
    ) async throws -> T {
        try await body()
    }

    func refreshStatus() async {}
}

#endif
