#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import AskActions
import AskCore
import CoreGraphics
import Evaluations
import Foundation
import FoundationModels
import ImageIO
import Synchronization

@testable import AskEvaluations

// A bookshelf to ask about, and a model that answers as a test scripts it. The
// tools are the domain's own and really run, so a scripted turn reads rows,
// records a payload and offers a card as a live one does.

// MARK: - The shelf

nonisolated struct Book: AskRow {
    let id: String
    let title: String
    let author: String

    var displayTitle: String { title }

    static let shelf = [
        Book(id: "b1", title: "The Dispossessed", author: "Ursula K. Le Guin"),
        Book(id: "b2", title: "Housekeeping", author: "Marilynne Robinson"),
        Book(id: "b3", title: "A Pattern Language", author: "Christopher Alexander"),
        Book(id: "b4", title: "1984", author: "George Orwell")
    ]
}

@Generable
nonisolated struct FindBooks: Sendable {
    @Guide(description: "A word of the title or the author, or an empty text for every book.")
    var query: String
}

nonisolated struct SearchBooks: Tool {
    let name = "search_books"
    let description = "Search the reader's books."
    let context: AskToolContext<Book>

    @concurrent func call(arguments: FindBooks) async throws -> String {
        try await context.withToolCall(.searching(scope: "books")) { collector in
            let found = Book.shelf.filter {
                arguments.query.isEmpty || "\($0.title) \($0.author)".localizedCaseInsensitiveContains(arguments.query)
            }
            await collector.record(rows: found)
            try await collector.record(payload: ["found": found.count])
            return (found.isEmpty ? "No book." : found.map(\.title).joined(separator: "\n"), report: nil)
        }
    }
}

@Generable
nonisolated struct LendBook: Codable, Sendable {
    @Guide(description: "The book's title.")
    var title: String
    @Guide(description: "Who borrows it.")
    var to: String
}

nonisolated struct OfferLoan: Tool {
    let name = "lend_book"
    let description = "Offer to lend a book."
    let context: AskToolContext<Book>

    @concurrent func call(arguments: LendBook) async throws -> String {
        try await context.withToolCall { collector in
            let offer = try AskProposal(
                title: "Lend \(arguments.title)", detail: "To \(arguments.to)", actionLabel: "Lend", payload: arguments
            )
            await collector.record(proposal: offer)
            await collector.record(rows: Book.shelf.filter { $0.title == arguments.title })
            return (AskProposal.modelReceipt, report: nil)
        }
    }
}

nonisolated struct ShelfDomain: AskDomain {
    typealias Row = Book
    typealias SearchArguments = FindBooks

    let brand = AskBrand(
        title: "Ask the Shelf", appDirectory: "AskKitTests", logSubsystem: "AskKit.tests", help: "help",
        firstScreenHeadline: "headline", firstScreenSentence: "sentence", nothingToAskCopy: "nothing",
        disclosureSentence: "disclosure", scopeCaveat: "caveat"
    )
    /// The question the app answers itself, if any.
    var answersItself: String?
    /// Names `lend_book` in the instructions of every session, the one-shot
    /// ones that don't have it among them.
    var namesAMissingTool = false
    /// Run as the overview is read.
    var onOverview: @Sendable () -> Void = {}
    /// What the chat can do, in place of `lend_book`'s offer.
    var chatActions: AskChatActions?

    func overview() async -> AskOverview {
        onOverview()
        return AskOverview(scopes: [.init(id: "books", name: "Books", count: Book.shelf.count)], total: Book.shelf.count)
    }

    func makeTools(_ context: AskToolContext<Book>) -> [any Tool] {
        toolGroups(context).flatMap(\.tools)
    }

    func toolGroups(_ context: AskToolContext<Book>) -> [AskToolGroup] {
        [
            AskToolGroup(tools: [SearchBooks(context: context)]),
            AskToolGroup("Offer a loan when asked to lend a book.", conversationOnly: true, tools: [OfferLoan(context: context)])
        ]
    }

    func instructions(tier: AskTier, isConversation: Bool, answerLanguage: String?) -> String {
        "Answer about the books." + (namesAMissingTool ? " Call lend_book to lend one." : "")
    }

    func scopeLine(for scope: String) -> String? { "Asked from the shelf \(scope)." }

    func search(_ arguments: FindBooks, context: AskToolContext<Book>) async throws -> String {
        try await SearchBooks(context: context).call(arguments: arguments)
    }

    func deterministicAnswer(for question: String) async throws -> AskAnswer<Book>? {
        question == answersItself ? AskAnswer(text: "You own 4 books.") : nil
    }
}

// MARK: - The model

/// What a scripted model is asked.
nonisolated struct ScriptedRequest: Sendable {
    let prompt: String
    let instructions: String
    let tools: [String]
    let photos: [String]
    /// How many requests the seam had before this one.
    let number: Int
}

/// What a scripted model does with a request.
nonisolated struct ScriptedReply: Sendable {
    /// The tools it calls first, each with its arguments as JSON.
    var calls: [(tool: String, arguments: String)] = []
    var answer = ""
    var kind: String?
    var tiles: [String] = []
    var followUps: [String] = []
    /// Thrown in place of the rest of the answer: what is written of it, if
    /// anything, comes first.
    var error: (any Error)?
    /// Never ends, until its reader lets it go.
    var hangs = false
    /// Loses its place in the reply: writes the reply's structure into the
    /// answer, and no field after it.
    var losesItsPlace = false

    /// Searches the books for `query`, every book without one, and answers.
    static func reading(_ answer: String, searching query: String = "", tiles: [String] = []) -> ScriptedReply {
        ScriptedReply(calls: [("search_books", #"{"query": "\#(query)"}"#)], answer: answer, tiles: tiles)
    }
}

/// A seam whose model answers as `script` says.
nonisolated final class ScriptedSeam: AskModelSeam {
    let status: AskModelStatus
    let states: [AskTierState]
    private let script: @Sendable (ScriptedRequest) -> ScriptedReply
    private let log = Mutex<[ScriptedRequest]>([])
    private let reads = Mutex(0)

    /// Every request so far, in order.
    var requests: [ScriptedRequest] { log.withLock(\.self) }
    /// How many times the model's status has been read.
    var statusReads: Int { reads.withLock(\.self) }

    init(
        status: AskModelStatus, states: [AskTierState] = [AskTierState(tier: .onDevice, speaksLanguage: true)],
        _ script: @escaping @Sendable (ScriptedRequest) -> ScriptedReply
    ) {
        self.status = status
        self.states = states
        self.script = script
    }

    fileprivate func reply(prompt: String, instructions: String, tools: [String], photos: [String]) -> ScriptedReply {
        script(log.withLock { log in
            let request = ScriptedRequest(
                prompt: prompt, instructions: instructions, tools: tools, photos: photos, number: log.count
            )
            log.append(request)
            return request
        })
    }

    func tierStates() async -> [AskTierState] { states }

    func makeSession(tier: AskTier, tools: [any Tool], instructions: String) async throws -> AskSessionBox? {
        AskSessionBox(session: ScriptedSession(seam: self, tools: tools, instructions: instructions), tier: tier)
    }

    func noteTransportFailure(on tier: AskTier) async {}

    func withGeneration<T: Sendable>(
        onDevice: Bool, _ body: nonisolated(nonsending) @Sendable () async throws -> T
    ) async throws -> T {
        try await body()
    }

    func refreshStatus() async { reads.withLock { $0 += 1 } }

    func answerLanguage(for tier: AskTier) async -> String? { nil }
}

/// A session of a scripted model. It runs the tools it calls, and keeps its
/// newest request's calls, as `AppleAskSession` does.
nonisolated final class ScriptedSession: AskSession {
    private let seam: ScriptedSeam
    private let tools: [any Tool]
    private let instructions: String
    private let entries = Mutex<[Transcript.Entry]>([])
    private let callCount = Mutex(0)

    init(seam: ScriptedSeam, tools: [any Tool], instructions: String) {
        self.seam = seam
        self.tools = tools
        self.instructions = instructions
    }

    func stream(_ request: AskGenerationRequest) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        let reply = seam.reply(
            prompt: request.prompt, instructions: instructions, tools: tools.map(\.name),
            photos: request.images.map(\.label)
        )
        entries.withLock { $0 = [] }
        let (snapshots, continuation) = AsyncThrowingStream<AskReplySnapshot, any Error>.makeStream()
        let task = Task {
            do {
                for call in reply.calls { try await self.call(call.tool, with: call.arguments) }
                if reply.losesItsPlace {
                    continuation.yield(AskReplySnapshot(answer: reply.answer + #""}ctrl46```json"#))
                } else if reply.error == nil || !reply.answer.isEmpty {
                    continuation.yield(AskReplySnapshot(
                        answer: reply.answer, questionKind: reply.kind, showsEveryMatch: false, tiles: reply.tiles,
                        followUps: reply.followUps
                    ))
                }
                if let error = reply.error { throw error }
                // Its reader lets it go by ending the stream.
                if !reply.hangs { continuation.finish() }
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return snapshots
    }

    private func call(_ name: String, with arguments: String) async throws {
        let tool = try tools.first { $0.name == name }.orThrow("the session has no tool \(name)")
        let id = "call-\(callCount.withLock { count in count += 1; return count })"
        let content = try GeneratedContent(json: arguments)
        entries.withLock {
            $0.append(.toolCalls(Transcript.ToolCalls([Transcript.ToolCall(id: id, toolName: name, arguments: content)])))
        }
        let output = try await Self.run(tool, with: content)
        entries.withLock {
            $0.append(.toolOutput(Transcript.ToolOutput(
                id: id, toolName: name, segments: [.text(Transcript.TextSegment(content: output))]
            )))
        }
    }

    private static func run<T: Tool>(_ tool: T, with content: GeneratedContent) async throws -> String {
        let output = try await tool.call(arguments: try T.Arguments(content))
        return try (output as? String).orThrow("\(tool.name) returned no text")
    }

    func fill(
        _ schema: GenerationSchema, prompt: String, maximumTokens: Int, until isEnough: @escaping @Sendable (GeneratedContent) -> Bool
    ) async throws -> GeneratedContent? {
        let reply = seam.reply(prompt: prompt, instructions: instructions, tools: [], photos: [])
        if let error = reply.error { throw error }
        return try GeneratedContent(json: reply.answer)
    }

    func plan<Arguments: Generable & Sendable>(
        _ type: Arguments.Type, instructions: String, prompt: String
    ) async throws -> Arguments {
        let reply = seam.reply(prompt: prompt, instructions: instructions, tools: [], photos: [])
        if let error = reply.error { throw error }
        return try Arguments(GeneratedContent(json: reply.answer))
    }

    func respond<Content: Generable & Sendable>(
        _ type: Content.Type, images: [AskImageAttachment], prompt: String, temperature: Double,
        reasoningLevel: AskReasoningLevel?
    ) async throws -> Content {
        throw AskError.couldNotAnswer
    }

    func toolCallCount() async -> Int { callCount.withLock(\.self) }

    func newestToolEntries() async -> [Transcript.Entry]? { entries.withLock(\.self) }
}

nonisolated struct ScriptError: Error {
    let what: String
}

nonisolated extension Optional {
    func orThrow(_ what: String) throws -> Wrapped {
        guard let self else { throw ScriptError(what: what) }
        return self
    }
}

// MARK: - An evaluation over them

/// A folder of a test's own, deleted when the test lets go of it. It isn't
/// there until something is kept in it, or `make()` is called.
nonisolated final class TestFolder: Sendable {
    let url = URL.temporaryDirectory.appending(path: "AskEvaluationsTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    func make() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// The files in it.
    func files() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

/// A clock that stands still: no deadline counted on it passes, however long
/// a busy machine takes.
nonisolated struct StillClock: Clock {
    let now = ContinuousClock().now
    var minimumResolution: Duration { .zero }

    func sleep(until deadline: ContinuousClock.Instant, tolerance: Duration?) async throws {
        guard deadline > now else { return }
        // Until it is cancelled, as the timer of a race the work won is.
        try await Task.sleep(for: .seconds(86_400))
    }
}

/// An evaluation of the shelf, its answers scripted, with no lock and nothing
/// printed, and what it needs kept alive.
nonisolated struct Scripted {
    var evaluation: AskEvaluation<ShelfDomain>
    let seam: ScriptedSeam
    let folder: TestFolder

    init(
        _ samples: [AskSample], label: String? = "test", runs: Int = 1, only: [String] = [], asksHeldOut: Bool = false,
        in folder: TestFolder = TestFolder(), domain: ShelfDomain = ShelfDomain(),
        states: [AskTierState] = [AskTierState(tier: .onDevice, speaksLanguage: true)],
        _ script: @escaping @Sendable (ScriptedRequest) -> ScriptedReply
    ) async throws {
        let seam = ScriptedSeam(status: await AskModelStatus(), states: states, script)
        self.folder = folder
        self.seam = seam
        evaluation = AskEvaluation(
            "Shelf", samples: samples,
            run: AskEvaluationRun(label: label, runs: runs, only: only, asksHeldOut: asksHeldOut, folder: folder.url)
        ) { _ in domain }
        evaluation.seam = { seam }
        evaluation.lock = nil
        evaluation.output = { _ in }
    }

    /// The record one sample comes to.
    func record(of sample: AskSample) async throws -> AskRecord {
        try await evaluation.subject(from: sample).value
    }
}

/// One opaque pixel, for a photo nobody looks at.
nonisolated func onePixel() throws -> CGImage {
    // `unsafe`: `data:` is a raw pointer even when nil, and nil has Core
    // Graphics allocate the buffer.
    let context = unsafe CGContext(
        data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(alpha: .premultipliedLast)
    )
    return try context?.makeImage().orThrow("no bitmap") ?? { throw ScriptError(what: "no context") }()
}

nonisolated func png(_ image: CGImage) throws -> Data {
    let data = NSMutableData()
    let file = try CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil).orThrow("no destination")
    CGImageDestinationAddImage(file, image, nil)
    guard CGImageDestinationFinalize(file) else { throw ScriptError(what: "no file") }
    return data as Data
}

#endif
