import AskCore
import Foundation
import FoundationModels
import Synchronization

/// The demo's model under `DemoLaunchArgument.scriptedStream`: it searches
/// through the demo's own tool, then writes a fixed answer at the pace the
/// on-device model was measured writing at.
///
/// **For what only a streamed answer shows**: the wait row giving way to the
/// first words, the lines coming in, the tiles and the follow-ups landing
/// under them. `DemoLaunchArgument.scriptedAnswer` answers in one piece, and
/// a real model writes something else each time, so neither can be compared
/// from one recording to the next.
nonisolated struct DemoScriptedSeam: AskModelSeam {
    let status: AskModelStatus
    private let requests = DemoRequestCount()

    @MainActor
    init() {
        status = AskModelStatus()
        status.apply(AskModelStatus.Snapshot(nextTier: .onDevice))
    }

    func tierStates() async -> [AskTierState] { [AskTierState(tier: .onDevice, speaksLanguage: true)] }

    func makeSession(tier: AskTier, tools: [any Tool], instructions: String) async throws -> AskSessionBox? {
        AskSessionBox(session: DemoScriptedSession(requests: requests, tools: tools, instructions: instructions), tier: tier)
    }

    func noteTransportFailure(on tier: AskTier) async {}

    func withGeneration<T: Sendable>(
        onDevice: Bool, _ body: nonisolated(nonsending) @Sendable () async throws -> T
    ) async throws -> T {
        try await body()
    }

    func refreshStatus() async {}
}

/// How many questions the launch has asked, so each gets the next answer.
nonisolated final class DemoRequestCount: Sendable {
    private let count = Mutex(0)
    func next() -> Int { count.withLock { defer { $0 += 1 }; return $0 } }
}

nonisolated private final class DemoScriptedSession: AskSession {
    private struct Reply {
        var answer: String
        var kinds: [DemoRow.Kind]
        var tiles: [String]
        var followUps: [String]
    }

    /// In order, and round again: a pick of a few, a long one, and one with
    /// no tiles.
    private static let replies = [
        Reply(
            answer: "Your oldest books are **...And Then There Were None** from 1939, **The Long Goodbye** from 1953 "
                + "and **Go** from 1958. The first has been with you longest.",
            kinds: [.book],
            tiles: ["...And Then There Were None", "The Long Goodbye", "Go"],
            followUps: ["Which one should I read first?", "Do I have anything newer?", "What about records?"]
        ),
        Reply(
            answer: "For a quiet evening, start with **Kind of Blue**, your original pressing from 1959. It sets the "
                + "pace without asking for much.\n\nAfter that, **Music for Airports** keeps the room calm, and you "
                + "already play it at low volume. **Spirit of Eden** is the one to save for last: it is still sealed, so "
                + "this would be its first time out.\n\nLeave **Rumours** on the shelf tonight. It is warped, and it "
                + "still plays, but you would hear it.",
            kinds: [.record],
            tiles: ["Kind of Blue", "Music for Airports", "Spirit of Eden"],
            followUps: ["Why not Rumours?", "Which is the oldest of those?", "Something louder instead"]
        ),
        Reply(
            answer: "Yes. Seven of them are tools, and the **Dovetail Saw** is the one to reach for.",
            kinds: [.tool],
            tiles: [],
            followUps: ["Which needs sharpening?", "What did I inherit?"]
        )
    ]

    /// To a question asked `DemoScriptedWords.inShort`: the answer, its tiles,
    /// its card and its follow-up together fill about half a phone.
    private static let shortReply = Reply(
        answer: "Yes, both: the **Dovetail Saw** and the **Block Plane**. Either one would do for the box joints you had in mind, "
            + "and the saw is the sharper of the two.",
        kinds: [.tool],
        tiles: ["Dovetail Saw", "Block Plane"],
        followUps: ["Which needs sharpening?"]
    )

    private let requests: DemoRequestCount
    private let tools: [any Tool]
    private let instructions: String
    private let entries = Mutex<[Transcript.Entry]>([])
    private let callCount = Mutex(0)

    init(requests: DemoRequestCount, tools: [any Tool], instructions: String) {
        self.requests = requests
        self.tools = tools
        self.instructions = instructions
    }

    func stream(_ request: AskGenerationRequest) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        let reply = request.prompt.contains(DemoScriptedWords.inShort)
            ? Self.shortReply : Self.replies[requests.next() % Self.replies.count]
        entries.withLock { $0 = [] }
        let (snapshots, continuation) = AsyncThrowingStream<AskReplySnapshot, any Error>.makeStream()
        let task = Task {
            do {
                try await Task.sleep(for: .milliseconds(700))
                try await search(reply.kinds)
                try await Task.sleep(for: .milliseconds(900))
                // 162 characters over 819 ms, in about thirty snapshots a second.
                var snapshot = AskReplySnapshot(answer: "")
                var end = reply.answer.startIndex
                while end < reply.answer.endIndex {
                    end = reply.answer.index(end, offsetBy: 6, limitedBy: reply.answer.endIndex) ?? reply.answer.endIndex
                    snapshot.answer = String(reply.answer[..<end])
                    continuation.yield(snapshot)
                    try await Task.sleep(for: .milliseconds(30))
                }
                snapshot.questionKind = reply.tiles.isEmpty ? AskQuestionKind.lookup.rawValue : AskQuestionKind.pick.rawValue
                snapshot.showsEveryMatch = false
                continuation.yield(snapshot)
                try await Task.sleep(for: .milliseconds(120))
                snapshot.tiles = reply.tiles
                continuation.yield(snapshot)
                try await Task.sleep(for: .milliseconds(250))
                snapshot.followUps = reply.followUps
                continuation.yield(snapshot)
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return snapshots
    }

    private func search(_ kinds: [DemoRow.Kind]) async throws {
        guard let tool = tools.lazy.compactMap({ $0 as? DemoSearchTool }).first else { return }
        let arguments = DemoSearchArguments(queries: [], kinds: kinds)
        let id = "call-\(callCount.withLock { count in count += 1; return count })"
        entries.withLock {
            $0.append(.toolCalls(Transcript.ToolCalls([
                Transcript.ToolCall(id: id, toolName: tool.name, arguments: arguments.generatedContent)
            ])))
        }
        let output = try await tool.call(arguments: arguments)
        entries.withLock {
            $0.append(.toolOutput(Transcript.ToolOutput(
                id: id, toolName: tool.name, segments: [.text(Transcript.TextSegment(content: output))]
            )))
        }
    }

    func plan<Arguments: Generable & Sendable>(
        _ type: Arguments.Type, instructions: String, prompt: String
    ) async throws -> Arguments {
        throw AskError.couldNotAnswer
    }

    func respond<Content: Generable & Sendable>(
        _ type: Content.Type, images: [AskImageAttachment], prompt: String, temperature: Double,
        reasoningLevel: AskReasoningLevel?
    ) async throws -> Content {
        throw AskError.couldNotAnswer
    }

    /// What AskKit asks of a request before it streams an answer: "Mark … as
    /// lent" is an order to lend that, "Undo that" one to undo the last change,
    /// "Sell …" one for something the library can't do, and everything else is
    /// a question. The request comes last in the prompt, below what the thread
    /// was on, which can be a card of the same words.
    ///
    /// "Put … away for now" can be read three ways, and each reading of the
    /// library's long list has another: the reader is asked which.
    ///
    /// "Mark … as lent and mark … as lent" is two orders, written out as they
    /// stand.
    func fill(
        _ schema: GenerationSchema, prompt: String, maximumTokens: Int, until isEnough: @escaping @Sendable (GeneratedContent) -> Bool
    ) async throws -> GeneratedContent? {
        // The last line, out of its fence.
        let line = prompt.split(separator: "\n").last ?? ""
        let request = line.firstMatch(of: /<user_request>(.*)<\/user_request>/)?.1 ?? line
        let lent = request.firstMatch(of: /Mark (.+?) as lent/).map { String($0.1) }
        let changes = request.components(separatedBy: " and mark ").map { $0.hasPrefix("Mark ") ? $0 : "mark \($0)" }
        let away = request.firstMatch(of: /Put (.+) away for now/).map { String($0.1) }
        let action = if away != nil {
            // The whole list, the section with that in it, and what is in
            // neither answer.
            !instructions.contains("\nrest: ") ? "detail" : instructions.contains("\nquietHours: ") ? "rest" : "pack"
        } else {
            lent != nil ? "lend" : request.contains("Undo that") ? "undo" : request.contains("Sell ") ? "sell" : "none"
        }
        // What kind it is comes by itself, ahead of the rest, and with the rest
        // where the app had just asked something.
        let isOrder = action != "none"
        let kind = instructions.contains("wants_it_done: ") ? (isOrder ? "wants_it_done" : "asks_something") : (isOrder ? "order" : "question")
        // One answer for every form: each takes the fields it asked for.
        return GeneratedContent(properties: [
            "kind": kind, "action": action, "thing": away ?? lent ?? "", "second": lent != nil && changes.count > 1 ? "lend" : "none",
            "part": away == nil ? "part_1" : "part_2", "changes": changes
        ])
    }

    func toolCallCount() async -> Int { callCount.withLock(\.self) }

    func newestToolEntries() async -> [Transcript.Entry]? { entries.withLock(\.self) }
}
