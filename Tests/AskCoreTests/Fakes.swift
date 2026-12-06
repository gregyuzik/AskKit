#if canImport(FoundationModels) && !os(tvOS)

import CoreGraphics
import Foundation
import FoundationModels
import Synchronization
import Testing

@_spi(AskKitInternal) @testable import AskCore

// MARK: - Rows

nonisolated struct FakeRow: AskRow {
    let id: String
    let displayTitle: String

    init(_ title: String) {
        id = title
        displayTitle = title
    }

    init(id: String, displayTitle: String) {
        self.id = id
        self.displayTitle = displayTitle
    }
}

extension FakeRow {
    /// Six rows, deliberately including a punctuation trap and a two-letter
    /// title, because those are the two cases tile resolution gets wrong.
    static let six = [
        FakeRow("Kind of Blue"),
        FakeRow("...And Justice For All"),
        FakeRow("Abbey Road"),
        FakeRow("Rumours"),
        FakeRow("Go"),
        FakeRow("The Dark Side of the Moon")
    ]
}

// MARK: - The collector bridge

/// A real tool records rows into the collector the engine built. The fake seam
/// never sees that collector — only `AskDomain.makeTools` does — so the domain
/// publishes it here and the fake session records through it at the moment a
/// generation starts, which is where a tool call really happens.
nonisolated final class CollectorBridge: @unchecked Sendable {
    let collector = Mutex<AskCollector<FakeRow>?>(nil)
    /// The relay the domain's tools were handed — the same object for a
    /// session's life, which is the whole point of it.
    let relay = Mutex<AskActivityRelay?>(nil)
    let rows = Mutex<[FakeRow]>(FakeRow.six)

    func publish(_ collector: AskCollector<FakeRow>, relay: AskActivityRelay) {
        self.collector.withLock { $0 = collector }
        self.relay.withLock { $0 = relay }
    }

    /// Called at the start of each scripted generation, for scripts that say a
    /// tool was called.
    func recordAToolCall(reporting activity: AskActivity = .searching(scope: "records")) async {
        guard let collector = collector.withLock({ $0 }) else { return }
        await collector.noteToolCall(activity)
        await collector.record(rows: rows.withLock { $0 })
        await collector.noteToolFinished()
    }

    /// A tool call that begins and never returns: the host's tool, slow
    /// enough to use up the turn's deadline. Only its start is reported.
    func openAToolCallThatNeverReturns(reporting activity: AskActivity = .searching(scope: "records")) async {
        guard let collector = collector.withLock({ $0 }) else { return }
        await collector.noteToolCall(activity)
        openToolCalls.withLock { $0 += 1 }
        try? await Task.sleep(for: .seconds(600))
    }

    /// How many tool calls `openAToolCallThatNeverReturns` has begun, each
    /// counted once the collector has heard of it.
    let openToolCalls = Mutex(0)

    /// What a tool also knew this turn, recorded where a real tool records it.
    func recordPayload(_ payload: Data) async {
        guard let collector = collector.withLock({ $0 }) else { return }
        await collector.record(encodedPayload: payload)
    }

    /// A narration the collector knows nothing about, reported with no tool
    /// of its own open — the reason the relay exists.
    func reportThroughRelay(_ activity: AskActivity) async {
        guard let relay = relay.withLock({ $0 }) else { return }
        await relay.report(activity)
    }

    /// The same narration made from *inside* the tool, before it reports
    /// finished — the ordering `AskToolContext` warns against, kept here so the
    /// engine's side of that warning is pinned rather than described.
    func reportThroughRelayMidTool(_ activity: AskActivity) async {
        guard let collector = collector.withLock({ $0 }),
              let relay = relay.withLock({ $0 }) else { return }
        await collector.noteToolCall(.searching(scope: "records"))
        await collector.record(rows: rows.withLock { $0 })
        await relay.report(activity)
        await collector.noteToolFinished()
    }
}

// MARK: - Holds and hooks

/// A place a fake can stop until the test lets it go. Armed, every call that
/// reaches it waits there; armed once, only the first does. Released, every
/// waiter goes on, and later calls pass straight through.
///
/// A checked continuation rather than a sleep, so a waiter can't notice
/// cancellation: it is the stand-in for a call that hangs on the network,
/// which is exactly the kind of call that doesn't.
nonisolated final class TestHold: Sendable {
    private struct State {
        var armed = false
        var once = false
        var skipping = 0
        var waiting: [CheckedContinuation<Void, Never>] = []
        var cancellations = 0
    }

    private let state = Mutex(State())

    /// How many waiters' tasks were cancelled while they waited here, which
    /// is all a waiter that can't notice cancellation lets anyone see of it.
    var cancellations: Int { state.withLock { $0.cancellations } }

    /// Hold the calls that pass from here, or, `once`, the first, after
    /// letting the first `skipping` go by.
    func arm(once: Bool = false, skipping: Int = 0) {
        state.withLock {
            $0.armed = true
            $0.once = once
            $0.skipping = skipping
        }
    }

    /// How many calls are waiting here.
    var waiters: Int { state.withLock { $0.waiting.count } }

    func release() {
        let waiting = state.withLock { state in
            state.armed = false
            defer { state.waiting = [] }
            return state.waiting
        }
        for waiter in waiting { waiter.resume() }
    }

    /// Wait here while armed, or go straight on.
    func pass() async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
                let goes = state.withLock { state -> Bool in
                    guard state.armed else { return true }
                    if state.skipping > 0 {
                        state.skipping -= 1
                        return true
                    }
                    if state.once { state.armed = false }
                    state.waiting.append(waiter)
                    return false
                }
                if goes { waiter.resume() }
            }
        } onCancel: {
            state.withLock { $0.cancellations += 1 }
        }
    }

    /// Returns once a call is waiting here, or once `yieldUntil` gives up.
    func isReached() async {
        await yieldUntil { waiters > 0 }
    }
}

/// A `TestHold` that hears cancellation: a waiter whose task is cancelled
/// goes on at once, as a model call the framework stops on cancellation
/// does, where `TestHold` stands in for the network call that doesn't.
nonisolated final class CancellableHold: Sendable {
    private struct State {
        var armed = false
        var waiting: [Int: CheckedContinuation<Void, Never>] = [:]
        /// Waits cancelled before they were stored, so their arrival goes on.
        var cancelledEarly: Set<Int> = []
        var nextID = 0
        var cancellations = 0
    }

    private let state = Mutex(State())

    /// How many waiters were let go by their task's cancellation.
    var cancellations: Int { state.withLock { $0.cancellations } }

    /// How many calls are waiting here.
    var waiters: Int { state.withLock { $0.waiting.count } }

    func arm() {
        state.withLock { $0.armed = true }
    }

    func release() {
        let waiting = state.withLock { state in
            state.armed = false
            defer { state.waiting = [:] }
            return Array(state.waiting.values)
        }
        for waiter in waiting { waiter.resume() }
    }

    /// Wait here while armed, until released or cancelled, or go straight on.
    func pass() async {
        let id = state.withLock { state in
            defer { state.nextID += 1 }
            return state.nextID
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
                let goes = state.withLock { state -> Bool in
                    if state.cancelledEarly.remove(id) != nil { return true }
                    guard state.armed else { return true }
                    state.waiting[id] = waiter
                    return false
                }
                if goes { waiter.resume() }
            }
        } onCancel: {
            let waiter = state.withLock { state -> CheckedContinuation<Void, Never>? in
                state.cancellations += 1
                if let waiter = state.waiting.removeValue(forKey: id) { return waiter }
                state.cancelledEarly.insert(id)
                return nil
            }
            waiter?.resume()
        }
    }

    /// Returns once a call is waiting here, or once `yieldUntil` gives up.
    func isReached() async {
        await yieldUntil { waiters > 0 }
    }
}

/// Something a test runs inside a fake's synchronous callback.
nonisolated final class TestHook: Sendable {
    private let body = Mutex<(@Sendable () -> Void)?>(nil)

    func set(_ newBody: (@Sendable () -> Void)?) {
        body.withLock { $0 = newBody }
    }

    func run() {
        body.withLock { $0 }?()
    }
}

// MARK: - Session

/// A session that emits whatever the test scripted, and records what it was
/// asked.
nonisolated final class FakeSession: AskSession, @unchecked Sendable {
    struct Script: Sendable {
        var snapshots: [AskReplySnapshot] = []
        /// Thrown instead of emitting, or after the snapshots run out.
        var error: (any Error)?
        /// Never finishes — for testing the deadline.
        var hangs = false
        /// Waits this long before its first snapshot: a generation that takes
        /// its time, for a deadline one turn's generations share.
        var delay: Duration?
        /// Emits every snapshot and THEN never finishes: the ceiling arriving
        /// on a turn that has already written prose, which is the only way
        /// truncation happens.
        var hangsAfterSnapshots = false
        /// Emits every snapshot, then waits for `releaseGeneration()` before it
        /// finishes, whatever was cancelled meanwhile: a generation that can't
        /// notice cancellation, which is the kind a turn has to stop from its
        /// own side.
        var holdsAfterSnapshots = false
        /// Opens a tool call at the generation's start that never returns,
        /// and sends nothing: a slow host tool using up the deadline.
        var toolNeverReturns = false
        /// Tool calls the transcript will report after this generation.
        var toolCallsAfter = 0
        /// Tool calls the transcript reports that no collector hears of: a
        /// host's own tool, which grounds the turn only through the count.
        var hostToolCalls = 0
        /// Takes this generation's tool calls back out of the transcript's
        /// count when the generation is let go, as an on-device session rolls
        /// a stopped exchange back (`AskRunaway`).
        var rollsBackWhenLetGo = false
        /// What the scripted tool call tells the collector it is doing. Not
        /// always a search: a host's tool may report `.custom` for every call.
        var toolActivity: AskActivity = .searching(scope: "records")
        /// Reported through the relay at generation start — a tool the
        /// collector never hears about.
        var relayReports: [AskActivity] = []
        /// Reported through the relay from *inside* an open collector tool, the
        /// shape `AskToolContext` warns against. Replaces the plain scripted
        /// tool call, so `toolCallsAfter` still drives grounding.
        var relayReportsMidTool: [AskActivity] = []
        /// Recorded into the collector at generation start, the way a tool
        /// records a turn's payload.
        var payload: Data?
        /// Recorded into the collector at generation start, the way a
        /// proposing tool records what the turn offers to do.
        var proposal: AskProposal?
        var usage: AskUsage?
        var contextSize: Int?
        /// Holds the next read of the transcript's tool-call count, the one the
        /// engine makes as it judges the first snapshot, until the test
        /// releases `countRead`: a snapshot loop caught between two hops when
        /// the deadline gives up on it.
        var holdsCountReadMidStream = false
        /// The tool calls and outputs this generation's transcript holds,
        /// which `newestToolEntries()` reports from its start, as
        /// `AppleAskSession` keeps the newest generation's.
        var toolEntries: [Transcript.Entry] = []
    }

    private let state = Mutex(Script())
    /// Consumed one per generation, ahead of `state` — for the turns that need
    /// a different script the second time round (a rollover, a retry).
    private let queued = Mutex<[Script]>([])
    let prompts = Mutex<[String]>([])
    let schemaFlags = Mutex<[Bool]>([])
    let reasoningLevels = Mutex<[AskReasoningLevel?]>([])
    let temperatures = Mutex<[Double]>([])
    let feedbackRequests = Mutex<[AskFeedback.Sentiment]>([])
    let planCalls = Mutex(0)
    let prewarmCalls = Mutex<[String]>([])
    /// Generations let go before they finished: the turn that asked for one
    /// was stopped.
    let generationsCancelled = Mutex(0)
    private let heldGeneration = TestPark()
    /// Where a scripted tool call records its rows.
    let bridge: CollectorBridge
    /// The transcript's tool-call count, which grows when a generation runs —
    /// as a real session's does, so a turn's `before` read is honestly zero.
    private let observedCalls = Mutex(0)
    /// Whether `newestToolCallCount()` counts each generation's calls, as
    /// `AppleAskSession` does from its response's snapshots. False by
    /// default, as a host's session that keeps no such count, which says nil.
    let countsNewestCalls = Mutex(false)
    /// Whether the transcript's count (`toolCallCount()`) leaves every call
    /// out, as a transcript the SDK rolled back before each read would, so
    /// only the newest count can say a generation called.
    let transcriptHidesCalls = Mutex(false)
    /// The newest generation's calls, never rolled back.
    private let newestCalls = Mutex(0)

    init(bridge: CollectorBridge = CollectorBridge(), _ script: Script = Script()) {
        self.bridge = bridge
        state.withLock { $0 = script }
    }

    func script(_ script: Script) {
        state.withLock { $0 = script }
    }

    /// Scripts consumed in order, one per generation; `state` answers once they
    /// run out.
    func scripts(_ list: [Script]) {
        queued.withLock { $0 = list }
    }

    var toolCalls: Int { state.withLock { $0.toolCallsAfter } }

    /// Whether this session holds a request to the tool calling it asks, as
    /// one `AppleAskSession` builds from `AskToolCallingProfile` does. False
    /// by default, as a host's session that can't is.
    let followsToolCalling = Mutex(false)
    /// The tool calling each request asked, in order: one entry a request
    /// that came in by `stream(_:)`, whether or not this session follows it.
    let toolCallingAsked = Mutex<[AskToolCalling]>([])
    /// Each generation's tool calling, step by step, as the profile gives it
    /// to the model: one entry a generation of a session that follows it.
    let toolCallingModes = Mutex<[[GenerationOptions.ToolCallingMode?]]>([])
    /// The tool calling the next generation is held to, handed from
    /// `stream(_:)` to the generation it starts.
    private let pendingToolCalling = Mutex<AskToolCalling?>(nil)

    /// The tool calls a generation makes, and the mode of each of its steps,
    /// held to `calling` as the profile holds the model: a step whose tools
    /// are required calls one, one whose tools are off answers, and one
    /// whose tools are allowed calls one while the script's model `wants`
    /// more.
    static func steps(wanting wants: Int, held calling: AskToolCalling) -> (calls: Int, modes: [GenerationOptions.ToolCallingMode?]) {
        var state = calling
        var modes: [GenerationOptions.ToolCallingMode?] = []
        while true {
            let mode = state.mode
            modes.append(mode)
            guard mode == .required || (mode != .disallowed && state.calls < wants) else { break }
            state.calls += 1
        }
        return (state.calls, modes)
    }

    /// The request's generation, held to its tool calling where this session
    /// follows it.
    func stream(_ request: AskGenerationRequest) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        stream(request, on: nil)
    }

    /// The request's generation on `build`, one session `FakeSeam` built, or
    /// on this one used directly.
    func stream(_ request: AskGenerationRequest, on build: FakeBuiltSession?) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        let calling = AskToolCalling(requiresToolCall: request.requiresToolCall, maximumToolCalls: request.maximumToolCalls)
        toolCallingAsked.withLock { $0.append(calling) }
        if followsToolCalling.withLock({ $0 }) { pendingToolCalling.withLock { $0 = calling } }
        return stream(
            prompt: request.prompt, images: request.images, temperature: request.temperature,
            reasoningLevel: request.reasoningLevel, includeSchemaInPrompt: request.includeSchemaInPrompt,
            shape: request.shape, on: build
        )
    }

    func stream(
        prompt: String,
        temperature: Double,
        reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        stream(
            prompt: prompt, images: [], temperature: temperature,
            reasoningLevel: reasoningLevel, includeSchemaInPrompt: includeSchemaInPrompt
        )
    }

    /// The labels of the photos each generation was sent, in order — empty for
    /// a generation sent none.
    let imageLabels = Mutex<[[String]]>([])
    /// The reply shape each generation asked for, in order. A generation that
    /// came in by a stream with no shape, as `AskSession`'s default sends one,
    /// adds nothing here.
    let shapes = Mutex<[AskReplyShape]>([])

    /// The scripted generation in the shape asked for. A prose reply has no
    /// kind and no tiles, as `AppleAskSession`'s doesn't, so each snapshot
    /// goes out without them, whatever the script wrote, and with the token
    /// cap it set.
    func stream(
        prompt: String,
        images: [AskImageAttachment],
        temperature: Double,
        reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool,
        shape: AskReplyShape
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        stream(
            prompt: prompt, images: images, temperature: temperature, reasoningLevel: reasoningLevel,
            includeSchemaInPrompt: includeSchemaInPrompt, shape: shape, on: nil
        )
    }

    func stream(
        prompt: String,
        images: [AskImageAttachment],
        temperature: Double,
        reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool,
        shape: AskReplyShape,
        on build: FakeBuiltSession?
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        shapes.withLock { $0.append(shape) }
        let full = stream(
            prompt: prompt, images: images, temperature: temperature,
            reasoningLevel: reasoningLevel, includeSchemaInPrompt: includeSchemaInPrompt, on: build
        )
        guard shape == .prose else { return full }
        let (prose, continuation) = AsyncThrowingStream<AskReplySnapshot, any Error>.makeStream()
        let task = Task {
            do {
                for try await snapshot in full {
                    var prose = AskReplySnapshot(answer: snapshot.answer, followUps: snapshot.followUps)
                    prose.reachedTokenCap = snapshot.reachedTokenCap
                    continuation.yield(prose)
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return prose
    }

    func stream(
        prompt: String,
        images: [AskImageAttachment],
        temperature: Double,
        reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        stream(
            prompt: prompt, images: images, temperature: temperature, reasoningLevel: reasoningLevel,
            includeSchemaInPrompt: includeSchemaInPrompt, on: nil
        )
    }

    /// The scripted generation, logged here for every build of the tier and,
    /// on `build`, kept as that session's own: its prompt, its transcript's
    /// tool calls and its newest tool entries.
    func stream(
        prompt: String,
        images: [AskImageAttachment],
        temperature: Double,
        reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool,
        on build: FakeBuiltSession?
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        build?.prompts.withLock { $0.append(prompt) }
        imageLabels.withLock { $0.append(images.map(\.label)) }
        prompts.withLock { $0.append(prompt) }
        schemaFlags.withLock { $0.append(includeSchemaInPrompt) }
        reasoningLevels.withLock { $0.append(reasoningLevel) }
        temperatures.withLock { $0.append(temperature) }
        var scripted = queued.withLock { $0.isEmpty ? nil : $0.removeFirst() } ?? state.withLock { $0 }
        // The script's tool calls are the ones its model wants: held to a
        // request's tool calling, it makes the ones the profile lets it.
        if let calling = pendingToolCalling.withLock({ held in defer { held = nil }; return held }) {
            let (calls, modes) = Self.steps(wanting: scripted.toolCallsAfter, held: calling)
            scripted.toolCallsAfter = calls
            toolCallingModes.withLock { $0.append(modes) }
        }
        let script = scripted
        observedCalls.withLock { $0 += script.toolCallsAfter + script.hostToolCalls }
        newestCalls.withLock { $0 = script.toolCallsAfter + script.hostToolCalls }
        toolEntries.withLock { $0 = script.toolEntries }
        build?.observedCalls.withLock { $0 += script.toolCallsAfter + script.hostToolCalls }
        build?.newestCalls.withLock { $0 = script.toolCallsAfter + script.hostToolCalls }
        build?.toolEntries.withLock { $0 = script.toolEntries }
        return AsyncThrowingStream { [bridge] continuation in
            let task = Task {
                if let payload = script.payload { await bridge.recordPayload(payload) }
                if let proposal = script.proposal, let collector = bridge.collector.withLock({ $0 }) {
                    await collector.record(proposal: proposal)
                }
                // The rows land where a real tool would put them: after the
                // turn's `beginTurn`, before the first snapshot.
                if script.toolCallsAfter > 0 {
                    if script.relayReportsMidTool.isEmpty {
                        await bridge.recordAToolCall(reporting: script.toolActivity)
                    } else {
                        for activity in script.relayReportsMidTool {
                            await bridge.reportThroughRelayMidTool(activity)
                        }
                    }
                }
                for activity in script.relayReports { await bridge.reportThroughRelay(activity) }
                if script.toolNeverReturns {
                    await bridge.openAToolCallThatNeverReturns(reporting: script.toolActivity)
                    continuation.finish()
                    return
                }
                if let delay = script.delay { try? await Task.sleep(for: delay) }
                // Before the first snapshot is out, so the read it holds is
                // the one the engine makes as it judges that snapshot.
                if script.holdsCountReadMidStream { self.countRead.arm(once: true) }
                if script.hangs {
                    // Long enough that any test deadline wins first.
                    try? await Task.sleep(for: .seconds(600))
                    continuation.finish()
                    return
                }
                for snapshot in script.snapshots {
                    if Task.isCancelled { break }
                    continuation.yield(snapshot)
                    await Task.yield()
                }
                if script.holdsAfterSnapshots {
                    await self.heldGeneration.wait()
                }
                if script.hangsAfterSnapshots {
                    try? await Task.sleep(for: .seconds(600))
                    continuation.finish()
                    return
                }
                if let error = script.error {
                    continuation.finish(throwing: error)
                } else {
                    continuation.finish()
                }
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination {
                    self.generationsCancelled.withLock { $0 += 1 }
                    if script.rollsBackWhenLetGo {
                        self.observedCalls.withLock { $0 -= script.toolCallsAfter + script.hostToolCalls }
                        build?.observedCalls.withLock { $0 -= script.toolCallsAfter + script.hostToolCalls }
                    }
                }
                task.cancel()
            }
        }
    }

    /// Whether this session writes a record it is seeded with
    /// (`seed(_:)`), as `AppleAskSession` does. False by default, as a host's
    /// session that can't is, so the engine opens it with a recap.
    let seeds = Mutex(false)
    /// Each record the engine seeded a session of this tier with, with how
    /// many generations the tier had asked for by then. `FakeSeam` builds a
    /// session a build (`FakeBuiltSession`), each logging here, so a seed
    /// is told from a continuation by this or by the build's own
    /// (`FakeBuiltSession.wasSeeded`), and a build by
    /// `FakeSeam.instructionsSeen` or `FakeSeam.built(_:)`.
    let seededRecords = Mutex<[(record: [AskExchange], afterGenerations: Int)]>([])
    /// What `newestToolEntries()` reports: the rows the newest generation
    /// read, as a transcript holds them, its script's from its start.
    let toolEntries = Mutex<[Transcript.Entry]>([])

    func seed(_ record: [AskExchange]) async -> Bool {
        seededRecords.withLock { $0.append((record, prompts.withLock { $0.count })) }
        return seeds.withLock { $0 }
    }

    /// What `seeds` says: a test's session that seeds says so before it is
    /// offered a record, as `AppleAskSession` does.
    func canSeed() async -> Bool {
        seeds.withLock { $0 }
    }

    func newestToolEntries() async -> [Transcript.Entry] {
        toolEntries.withLock { $0 }
    }

    /// Returns once a held generation is waiting, however long a loaded run
    /// takes to start it (`spin`).
    func generationIsHeld() async throws {
        try await spin("the generation to be held") { [heldGeneration] in heldGeneration.isWaiting }
    }

    /// Let a held generation finish, or the next one go on unheld.
    func releaseGeneration() {
        heldGeneration.letGo()
    }

    /// What the refinement pass was shown, so a test can assert it reached
    /// THIS session rather than a new one.
    let respondCalls = Mutex<[(labels: [String], prompt: String)]>([])

    func respond<Content: Generable & Sendable>(
        _ type: Content.Type,
        images: [AskImageAttachment],
        prompt: String,
        temperature: Double,
        reasoningLevel: AskReasoningLevel?
    ) async throws -> Content {
        respondCalls.withLock { $0.append((images.map(\.label), prompt)) }
        throw AskError.couldNotAnswer
    }

    /// What each grounded retry's planner was asked, in order.
    let planPrompts = Mutex<[String]>([])
    /// Where the planner can be made to wait before it chooses, deaf to
    /// cancellation: a stalled planner the turn's deadline has to abandon.
    let planHold = TestHold()
    /// Thrown by the planner, raw, the way a session's failure arrives.
    let planError = Mutex<(any Error)?>(nil)

    /// The follow-ups the request for an answer a runaway left with none
    /// gives (`AskFollowUpsReply`), or nil to fail it as a session can.
    let followUpsReply = Mutex<[String]?>(nil)
    /// What each such request was told, in order. Not counted in
    /// `planCalls`, which counts the grounded retry's planner.
    let followUpsRequests = Mutex<[(instructions: String, prompt: String)]>([])
    /// Where such a request can be made to wait, and a cancelled one stops
    /// as the framework stops a generation whose task is cancelled.
    let followUpsHold = CancellableHold()

    func plan<Arguments: Generable & Sendable>(
        _ type: Arguments.Type,
        instructions: String,
        prompt: String
    ) async throws -> Arguments {
        if type == AskFollowUpsReply.self {
            followUpsRequests.withLock { $0.append((instructions, prompt)) }
            await followUpsHold.pass()
            try Task.checkCancellation()
            guard let followUps = followUpsReply.withLock({ $0 }),
                  let reply = AskFollowUpsReply(followUps: followUps) as? Arguments else {
                throw AskError.couldNotAnswer
            }
            return reply
        }
        planCalls.withLock { $0 += 1 }
        planPrompts.withLock { $0.append(prompt) }
        await planHold.pass()
        if let error = planError.withLock({ $0 }) { throw error }
        // A rowless domain's planner has nothing to choose, and chooses it.
        if let nothing = AskNoSearchArguments() as? Arguments { return nothing }
        guard let arguments = FakeSearchArguments(query: "planned") as? Arguments else {
            throw AskError.couldNotAnswer
        }
        return arguments
    }

    /// Where a script's `holdsCountReadMidStream` stops a transcript read.
    let countRead = TestHold()

    func toolCallCount() async -> Int {
        await countRead.pass()
        return transcriptHidesCalls.withLock { $0 } ? 0 : observedCalls.withLock { $0 }
    }

    func newestToolCallCount() async -> Int? {
        countsNewestCalls.withLock { $0 } ? newestCalls.withLock { $0 } : nil
    }
    /// Where `usage()` and `contextSize()` can be made to wait, as a host's
    /// session that never answers them would.
    let usageHold = TestHold()
    let contextSizeHold = TestHold()

    func usage() async -> AskUsage? {
        await usageHold.pass()
        return state.withLock { $0.usage }
    }
    func contextSize() async -> Int? {
        await contextSizeHold.pass()
        return state.withLock { $0.contextSize }
    }
    /// What `fixedTokenCost(for:)` says: nil, as a host's session says,
    /// unless a test counts.
    let fixedCost = Mutex<Int?>(nil)
    /// How `tokenCount(of:)` counts the entries it is handed: nil for every
    /// count, as a host's session says, unless a test counts.
    let tokenCounter = Mutex<(@Sendable ([Transcript.Entry]) -> Int?)?>(nil)
    /// The entries each `tokenCount(of:)` was handed, in order.
    let countedEntries = Mutex<[[Transcript.Entry]]>([])
    /// Where `tokenCount(of:)` can be made to wait, as a count that takes
    /// longer than the turn's deadline.
    let tokenCountHold = TestHold()

    func tokenCount(of entries: [Transcript.Entry]) async -> Int? {
        countedEntries.withLock { $0.append(entries) }
        await tokenCountHold.pass()
        return tokenCounter.withLock { $0 }?(entries)
    }

    func fixedTokenCost(for shape: AskReplyShape) async -> Int? {
        fixedCost.withLock { $0 }
    }

    /// The text of the first prompt among `entries`: which exchange a count
    /// was asked for.
    static func promptText(of entries: [Transcript.Entry]) -> String? {
        for case .prompt(let prompt) in entries {
            for case .text(let text) in prompt.segments { return text.content }
        }
        return nil
    }
    /// Holds `prewarm` until `releasePrewarm()`, so a test can ask a question
    /// while a warm is still being made.
    let holdsPrewarm = Mutex(false)
    private let heldPrewarm = TestPark()

    func prewarm(promptPrefix: String) async {
        prewarmCalls.withLock { $0.append(promptPrefix) }
        guard holdsPrewarm.withLock({ $0 }) else { return }
        await heldPrewarm.wait()
    }

    /// Returns once a held prewarm is waiting, or once `yieldUntil` gives up.
    func prewarmIsHeld() async {
        await yieldUntil { heldPrewarm.isWaiting }
    }

    /// Let a held prewarm finish, or the next one go on unheld.
    func releasePrewarm() {
        heldPrewarm.letGo()
    }

    func feedbackAttachment(sentiment: AskFeedback.Sentiment) async -> Data? {
        feedbackRequests.withLock { $0.append(sentiment) }
        return Data("attachment-\(sentiment.rawValue)".utf8)
    }
}

/// One session `FakeSeam` built: its tier's `FakeSession` answers for it, the
/// scripts and the logs a test reads shared by every build of the tier, and
/// what a real session keeps of its own is kept here. A new build's
/// transcript is empty: its tool-call count is its own, it reports no usage
/// until it has answered, and it takes a seed once, before it answers, as
/// `AppleAskSession` does.
nonisolated final class FakeBuiltSession: AskSession, @unchecked Sendable {
    let base: FakeSession
    /// Which of its tier's builds this is, from 0.
    let index: Int
    /// The prompts this session streamed, in order.
    let prompts = Mutex<[String]>([])
    /// The prefixes this session was warmed with, in order.
    let prewarmCalls = Mutex<[String]>([])
    /// Whether a seed was written into it.
    let wasSeeded = Mutex(false)
    /// The transcript's tool-call count, this session's alone, which a
    /// stopped generation's rollback takes back (`Script.rollsBackWhenLetGo`).
    let observedCalls = Mutex(0)
    let newestCalls = Mutex(0)
    let toolEntries = Mutex<[Transcript.Entry]>([])

    init(base: FakeSession, index: Int) {
        self.base = base
        self.index = index
    }

    func stream(
        prompt: String, temperature: Double, reasoningLevel: AskReasoningLevel?, includeSchemaInPrompt: Bool
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        base.stream(
            prompt: prompt, images: [], temperature: temperature, reasoningLevel: reasoningLevel,
            includeSchemaInPrompt: includeSchemaInPrompt, on: self
        )
    }

    func stream(
        prompt: String, images: [AskImageAttachment], temperature: Double, reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        base.stream(
            prompt: prompt, images: images, temperature: temperature, reasoningLevel: reasoningLevel,
            includeSchemaInPrompt: includeSchemaInPrompt, on: self
        )
    }

    func stream(
        prompt: String, images: [AskImageAttachment], temperature: Double, reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool, shape: AskReplyShape
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        base.stream(
            prompt: prompt, images: images, temperature: temperature, reasoningLevel: reasoningLevel,
            includeSchemaInPrompt: includeSchemaInPrompt, shape: shape, on: self
        )
    }

    func stream(_ request: AskGenerationRequest) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        base.stream(request, on: self)
    }

    func plan<Arguments: Generable & Sendable>(
        _ type: Arguments.Type, instructions: String, prompt: String
    ) async throws -> Arguments {
        try await base.plan(type, instructions: instructions, prompt: prompt)
    }

    func toolCallCount() async -> Int {
        await base.countRead.pass()
        return base.transcriptHidesCalls.withLock { $0 } ? 0 : observedCalls.withLock { $0 }
    }

    func newestToolCallCount() async -> Int? {
        base.countsNewestCalls.withLock { $0 } ? newestCalls.withLock { $0 } : nil
    }

    /// The tier's scripted usage once this session has answered; nil before,
    /// as a session that has answered nothing reports none.
    func usage() async -> AskUsage? {
        let usage = await base.usage()
        return prompts.withLock { $0.isEmpty } ? nil : usage
    }

    func contextSize() async -> Int? { await base.contextSize() }

    func respond<Content: Generable & Sendable>(
        _ type: Content.Type, images: [AskImageAttachment], prompt: String, temperature: Double,
        reasoningLevel: AskReasoningLevel?
    ) async throws -> Content {
        try await base.respond(type, images: images, prompt: prompt, temperature: temperature, reasoningLevel: reasoningLevel)
    }

    func prewarm(promptPrefix: String) async {
        prewarmCalls.withLock { $0.append(promptPrefix) }
        await base.prewarm(promptPrefix: promptPrefix)
    }

    func feedbackAttachment(sentiment: AskFeedback.Sentiment) async -> Data? {
        await base.feedbackAttachment(sentiment: sentiment)
    }

    /// Written only into a session that has neither answered nor been
    /// seeded, as `AppleAskSession.seed(_:)` writes one: a seed into a
    /// session that has is refused here, unlogged, so the engine's mistake
    /// shows as a seed missing from the tier's log.
    func seed(_ record: [AskExchange]) async -> Bool {
        guard !wasSeeded.withLock({ $0 }), prompts.withLock({ $0.isEmpty }) else { return false }
        let seeded = await base.seed(record)
        if seeded { wasSeeded.withLock { $0 = true } }
        return seeded
    }

    /// True while `seed(_:)` would write: the tier's sessions seed, and this
    /// one has neither answered nor been seeded.
    func canSeed() async -> Bool {
        guard !wasSeeded.withLock({ $0 }), prompts.withLock({ $0.isEmpty }) else { return false }
        return await base.canSeed()
    }

    func newestToolEntries() async -> [Transcript.Entry] { toolEntries.withLock { $0 } }
    func tokenCount(of entries: [Transcript.Entry]) async -> Int? { await base.tokenCount(of: entries) }
    func fixedTokenCost(for shape: AskReplyShape) async -> Int? { await base.fixedTokenCost(for: shape) }
}

@Generable
nonisolated struct FakeSearchArguments: Sendable {
    @Guide(description: "What to search for.")
    var query: String
}

/// A session that writes the words-only stream and leaves the photo stream to
/// `AskSession`'s default, as a session built outside AskKit may.
nonisolated struct WordsOnlySession: AskSession {
    func stream(
        prompt: String,
        temperature: Double,
        reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(AskReplySnapshot(
                answer: "Words.", questionKind: nil, showsEveryMatch: nil, tiles: nil, followUps: nil
            ))
            continuation.finish()
        }
    }

    func plan<Arguments: Generable & Sendable>(
        _ type: Arguments.Type, instructions: String, prompt: String
    ) async throws -> Arguments {
        throw AskError.couldNotAnswer
    }

    func toolCallCount() async -> Int { 0 }
    func usage() async -> AskUsage? { nil }
    func contextSize() async -> Int? { nil }

    func respond<Content: Generable & Sendable>(
        _ type: Content.Type,
        images: [AskImageAttachment],
        prompt: String,
        temperature: Double,
        reasoningLevel: AskReasoningLevel?
    ) async throws -> Content {
        throw AskError.couldNotAnswer
    }

    func prewarm(promptPrefix: String) async {}
}

/// A `FakeSession` behind a session written before reply shapes, as one
/// built outside AskKit may be: it passes on every member but the shaped
/// stream and the request's, so `AskSession`'s defaults answer those, the
/// script's kind and tiles reach the engine whatever shape it asked for, and
/// no tool calling it asked reaches the fake.
nonisolated struct ShapelessSession: AskSession {
    let base: FakeBuiltSession

    func stream(
        prompt: String,
        temperature: Double,
        reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        base.stream(
            prompt: prompt, temperature: temperature,
            reasoningLevel: reasoningLevel, includeSchemaInPrompt: includeSchemaInPrompt
        )
    }

    func stream(
        prompt: String,
        images: [AskImageAttachment],
        temperature: Double,
        reasoningLevel: AskReasoningLevel?,
        includeSchemaInPrompt: Bool
    ) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        base.stream(
            prompt: prompt, images: images, temperature: temperature,
            reasoningLevel: reasoningLevel, includeSchemaInPrompt: includeSchemaInPrompt
        )
    }

    func plan<Arguments: Generable & Sendable>(
        _ type: Arguments.Type, instructions: String, prompt: String
    ) async throws -> Arguments {
        try await base.plan(type, instructions: instructions, prompt: prompt)
    }

    func toolCallCount() async -> Int { await base.toolCallCount() }
    func usage() async -> AskUsage? { await base.usage() }
    func contextSize() async -> Int? { await base.contextSize() }
    func seed(_ record: [AskExchange]) async -> Bool { await base.seed(record) }
    func canSeed() async -> Bool { await base.canSeed() }
    func newestToolEntries() async -> [Transcript.Entry] { await base.newestToolEntries() }
    func newestToolCallCount() async -> Int? { await base.newestToolCallCount() }
    func tokenCount(of entries: [Transcript.Entry]) async -> Int? { await base.tokenCount(of: entries) }
    func fixedTokenCost(for shape: AskReplyShape) async -> Int? { await base.fixedTokenCost(for: shape) }

    func respond<Content: Generable & Sendable>(
        _ type: Content.Type,
        images: [AskImageAttachment],
        prompt: String,
        temperature: Double,
        reasoningLevel: AskReasoningLevel?
    ) async throws -> Content {
        try await base.respond(type, images: images, prompt: prompt, temperature: temperature, reasoningLevel: reasoningLevel)
    }

    func prewarm(promptPrefix: String) async { await base.prewarm(promptPrefix: promptPrefix) }
}

// MARK: - Photos

/// One opaque pixel, for the paths that need a `CGImage` and never look at it.
func onePixel() -> CGImage {
    // `unsafe`: `data:` is a raw pointer even when nil, and nil has Core Graphics allocate the buffer.
    let context = unsafe CGContext(
        data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(alpha: .premultipliedLast)
    )
    context?.setFillColor(red: 0.2, green: 0.3, blue: 0.5, alpha: 1)
    context?.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
    guard let image = context?.makeImage() else { preconditionFailure("a one-pixel bitmap always makes an image") }
    return image
}

func testPhoto(_ label: String = "Blue record sleeve") -> AskImageAttachment {
    AskImageAttachment(label: label, image: onePixel())
}

// MARK: - Seam

/// A seam whose tier states, session and failures are all scripted.
nonisolated final class FakeSeam: AskModelSeam, @unchecked Sendable {
    let status: AskModelStatus

    let bridge: CollectorBridge
    private let states = Mutex<[AskTierState]>([])
    private let sessions = Mutex<[AskTier: FakeSession]>([:])
    /// Every session `makeSession` built, by tier, in order.
    private let builds = Mutex<[AskTier: [FakeBuiltSession]]>([:])
    let transportFailures = Mutex<[AskTier]>([])
    let refreshes = Mutex(0)
    let generationsGated = Mutex(0)
    /// Signalled as each generation's body ends, by returning or throwing,
    /// one the deadline let go of included (`awaitAGenerationsEnd()`).
    private let generationEnds = DispatchSemaphore(value: 0)
    /// `makeSession` returns nil for these tiers.
    let refusesSession = Mutex<Set<AskTier>>([])
    /// `makeSession` throws for these tiers: a session build that fails as
    /// the network does.
    let sessionFailures = Mutex<[AskTier: URLError]>([:])
    /// `makeSession` answers a request for a key's tier with its session in
    /// a box bound to the value's: a host's router handing back another
    /// tier's session.
    let boxesAs = Mutex<[AskTier: AskTier]>([:])
    /// Whether `makeSession` hands back each tier's session behind a
    /// `ShapelessSession`, which leaves the shaped stream to `AskSession`'s
    /// default.
    let buildsShapelessSessions = Mutex(false)
    /// The instructions each session was built with: Apple's opening for the
    /// answer language, which the engine adds, then the domain's words.
    let instructionsSeen = Mutex<[String]>([])
    /// What `answerLanguage(for:)` reports.
    let language = Mutex<String?>(nil)
    /// A real generation gate for on-device generations, as `AppleModelSeam`
    /// has, for a test about what a turn leaves holding it. Nil passes every
    /// generation straight through.
    let gate: AskGenerationGate?
    /// Where `refreshStatus`, `tierStates` and `answerLanguage` can be made to
    /// hang, as Private Cloud Compute's probes can on a stalled network.
    let refreshHold = TestHold()
    let tierStatesHold = TestHold()
    let languageHold = TestHold()

    init(
        status: AskModelStatus,
        states: [AskTierState] = [],
        bridge: CollectorBridge = CollectorBridge(),
        gate: AskGenerationGate? = nil
    ) {
        self.status = status
        self.bridge = bridge
        self.gate = gate
        self.states.withLock { $0 = states }
    }

    func set(_ newStates: [AskTierState]) { states.withLock { $0 = newStates } }

    /// The sessions built for `tier`, in order: each answered by
    /// `session(for:)`'s scripts, with a transcript of its own.
    func built(_ tier: AskTier) -> [FakeBuiltSession] {
        builds.withLock { $0[tier] ?? [] }
    }

    /// The scripts and logs every session built for `tier` shares.
    func session(for tier: AskTier) -> FakeSession {
        sessions.withLock { table in
            if let existing = table[tier] { return existing }
            let fresh = FakeSession(bridge: bridge)
            table[tier] = fresh
            return fresh
        }
    }

    func tierStates() async -> [AskTierState] {
        await tierStatesHold.pass()
        return states.withLock { $0 }
    }

    func makeSession(
        tier: AskTier,
        tools: [any Tool],
        instructions: String
    ) async throws -> AskSessionBox? {
        instructionsSeen.withLock { $0.append(instructions) }
        if let failure = sessionFailures.withLock({ $0[tier] }) { throw failure }
        guard !refusesSession.withLock({ $0.contains(tier) }) else { return nil }
        let boxed = boxesAs.withLock { $0[tier] } ?? tier
        let base = session(for: tier)
        let built = builds.withLock { table in
            let built = FakeBuiltSession(base: base, index: table[tier]?.count ?? 0)
            table[tier, default: []].append(built)
            return built
        }
        if buildsShapelessSessions.withLock({ $0 }) {
            return AskSessionBox(session: ShapelessSession(base: built), tier: boxed)
        }
        return AskSessionBox(session: built, tier: boxed)
    }

    func answerLanguage(for tier: AskTier) async -> String? {
        await languageHold.pass()
        return language.withLock { $0 }
    }

    func noteTransportFailure(on tier: AskTier) async {
        transportFailures.withLock { $0.append(tier) }
    }

    func withGeneration<T: Sendable>(
        onDevice: Bool,
        _ body: @Sendable () async throws -> T
    ) async throws -> T {
        defer { generationEnds.signal() }
        if onDevice { generationsGated.withLock { $0 += 1 } }
        guard onDevice, let gate else { return try await body() }
        return try await AskGenerationGate.run(gate: gate) { try await body() }
    }

    /// Wait, blocking the caller's thread, until a generation's body has
    /// ended, and say whether one did before `testWaitDeadline`, which only a
    /// failing test waits out. For a hook the engine runs synchronously on its
    /// own actor, so the snapshot loop the deadline let go of, which needs
    /// nothing of that actor, runs out while the turn is held there, rather
    /// than for a guessed time.
    func awaitAGenerationsEnd() -> Bool {
        generationEnds.wait(timeout: .now() + .seconds(Int(testWaitDeadline.components.seconds))) == .success
    }

    func refreshStatus() async {
        refreshes.withLock { $0 += 1 }
        await refreshHold.pass()
    }

    func showLimitIncrease() async {}
}

// MARK: - Domain

/// What a fake domain's `instructions` was asked for, in order.
nonisolated final class InstructionsLog: @unchecked Sendable {
    private let calls = Mutex<[(tier: AskTier, isConversation: Bool, answerLanguage: String?)]>([])

    func record(tier: AskTier, isConversation: Bool, answerLanguage: String?) {
        calls.withLock { $0.append((tier, isConversation, answerLanguage)) }
    }

    var recorded: [(tier: AskTier, isConversation: Bool, answerLanguage: String?)] { calls.withLock { $0 } }
}

/// Whether each of a fake domain's searches ran inside a conversation, in
/// order.
nonisolated final class SearchLog: @unchecked Sendable {
    private let flags = Mutex<[Bool]>([])

    func record(isConversation: Bool) {
        flags.withLock { $0.append(isConversation) }
    }

    var isConversation: [Bool] { flags.withLock { $0 } }
}

/// Which sessions a fake domain's `refine` was handed, in order.
nonisolated final class SessionIdentityLog: @unchecked Sendable {
    private let ids = Mutex<[ObjectIdentifier]>([])

    func record(_ session: any AskSession) {
        // The engine hands `refine` the turn's session behind the generation
        // gate. The identity that matters is the session underneath.
        let underneath = (session as? AskGatedSession)?.base ?? session
        ids.withLock { $0.append(ObjectIdentifier(underneath as AnyObject)) }
    }

    var recorded: [ObjectIdentifier] { ids.withLock { $0 } }
}

/// A fake domain's `turnDeadline` while it is set: read at each question, so
/// one question can run out of time and the next have the whole of its own.
nonisolated final class DeadlineOverride: Sendable {
    private let value = Mutex<Duration?>(nil)

    func set(_ deadline: Duration?) {
        value.withLock { $0 = deadline }
    }

    var deadline: Duration? { value.withLock { $0 } }
}

/// How many times a fake domain's hook ran.
nonisolated final class CallCount: @unchecked Sendable {
    private let count = Mutex(0)

    func record() {
        count.withLock { $0 += 1 }
    }

    var recorded: Int { count.withLock { $0 } }
}

/// Six rows, one tool that records what it was asked for, and nothing clever.
/// A tool by `name` that a fake session never calls: what a domain's
/// `makeTools` hands the engine when a test counts or names its tools.
nonisolated struct FakeNamedTool: Tool {
    let name: String
    let description = "Finds nothing."

    @Generable
    nonisolated struct Arguments: Sendable {
        @Guide(description: "What to find.")
        var query: String
    }

    func call(arguments: Arguments) async throws -> String { "" }
}

nonisolated struct FakeDomain: AskDomain {
    typealias Row = FakeRow
    typealias SearchArguments = FakeSearchArguments

    /// Rows the tool hands back. The tool records into the collector, so a test
    /// that wants a grounded turn scripts the session's `toolCallsAfter` too.
    var rows: [FakeRow] = FakeRow.six
    var kinds: [AskQuestionKind] = AskQuestionKind.default
    var deadline: Duration = .seconds(45)
    /// Outranks `deadline` while set. A class, for `instructionsFor`'s reason.
    let deadlineOverride = DeadlineOverride()
    var deterministic: AskAnswer<FakeRow>?
    /// Thrown by `deterministicAnswer(for:)` in place of `deterministic`, as a
    /// domain's hook throws when the answer it builds doesn't encode.
    var deterministicError: (any Error)?
    /// Where `deterministicAnswer(for:)` can be made to wait, as `overviewHold`
    /// makes `overview()` wait.
    let deterministicHold = TestHold()
    var refinement: AskAnswer<FakeRow>?
    var refinementThrows = false
    /// Where `refine` can be made to wait before it answers, deaf to
    /// cancellation: a pass the turn's deadline has to abandon.
    let refinementHold = TestHold()
    /// Whether `refine` asks the model again, on the session it was handed,
    /// the way a pass that looks at photos of the rows it named does, rather
    /// than only reordering what it has.
    var refineAsksTheModel = false
    /// Whether the model the refine pass asks calls a tool, which reports
    /// to the collector the turn's tools report to.
    var refineCallsATool = false
    /// Identity of every session `refine` was handed — so a test can say
    /// it got the one the turn streamed on and not a fresh one. A class,
    /// because `Mutex` is non-Copyable and this domain is a struct.
    let refinedOn = SessionIdentityLog()
    var maxTurnsOverride: Int?
    /// Rows the app's own search returns during a grounded retry.
    var searchRows: [FakeRow] = FakeRow.six
    /// Thrown by the app's own search, raw, the way a domain's error arrives.
    var searchError: (any Error)?
    /// What `basis(for:)` says, when anything.
    var basisText: String?
    /// The kinds offering "Another pick": none, as the framework's default
    /// offers, unless a test lists some.
    var rerollKinds: Set<AskQuestionKind> = []
    /// Where `makeTools` publishes the collector the engine built.
    var bridge = CollectorBridge()
    /// The line each scope is asked with; a scope missing here gets none, as
    /// the framework's default gives none.
    var scopeLines: [String: String] = [:]
    /// The protocol's default, `.retrieval`, unless a test sets another. A
    /// test about the default itself uses a domain that names none.
    var grounding: AskGroundingPolicy = .retrieval
    /// The protocol's default, `.full`, unless a test sets another; as with
    /// `grounding`, a test about the default uses a domain that names none.
    var replyShape: AskReplyShape = .full

    /// The nothing-to-ask copy only while the domain retrieves: a domain
    /// that doesn't gives none, or the engine logs the copy as a mistake.
    var brand: AskBrand {
        AskBrand(
            title: "Ask Fake", appDirectory: "AskKitTests",
            logSubsystem: "AskKit.tests", help: "help",
            firstScreenHeadline: "headline", firstScreenSentence: "sentence",
            nothingToAskCopy: grounding == .retrieval ? "nothing" : nil, disclosureSentence: "disclosure",
            scopeCaveat: "caveat"
        )
    }

    var questionKinds: [AskQuestionKind] { kinds }
    var turnDeadline: Duration { deadlineOverride.deadline ?? deadline }

    func maxTurns(for tier: AskTier) -> Int {
        if let maxTurnsOverride { return maxTurnsOverride }
        return tier == .privateCloud ? 8 : 3
    }

    /// How often `overview()` and `promptLines` ran — so a test can say a
    /// follow-up never waits on the overview, and a grounded retry asks for
    /// its lines once. Classes, for `instructionsFor`'s reason.
    let overviewReads = CallCount()
    let promptLineReads = CallCount()
    /// Where `overview()` can be made to wait, for as long as the test likes:
    /// a host's hook that never returns and can't notice it was stopped.
    let overviewHold = TestHold()
    /// Where `promptLines(question:overview:)` can be made to wait, as
    /// `overviewHold` makes `overview()` wait.
    let promptLinesHold = TestHold()
    /// Run inside `referent(from:)`, which the engine calls on its own actor
    /// once a turn's answer is out.
    let referentHook = TestHook()
    /// Run inside `basis(for:)`, which the engine calls on its own actor as
    /// it builds an answer with tiles, before the answer is out.
    let basisHook = TestHook()

    func overview() async -> AskOverview {
        overviewReads.record()
        await overviewHold.pass()
        return AskOverview(scopes: [.init(id: "records", name: "Records", count: rows.count)], total: rows.count)
    }

    /// The names of the tools `makeTools` hands back, none unless a test
    /// lists some: tools the fake session never runs, there to be counted
    /// and named.
    var toolNames: [String] = []

    func makeTools(_ context: AskToolContext<FakeRow>) -> [any Tool] {
        bridge.publish(context.collector, relay: context.relay)
        return toolNames.map { FakeNamedTool(name: $0) }
    }

    /// Records what it was told, so a test can say the sentences and the tool
    /// set were built from the same flag, and which language it was handed.
    /// A class, because `Mutex` is non-Copyable and this domain is a struct.
    let instructionsFor = InstructionsLog()

    /// Names no language, as a domain's instructions don't: the engine opens
    /// them with Apple's sentences for it.
    func instructions(tier: AskTier, isConversation: Bool, answerLanguage: String?) -> String {
        instructionsFor.record(tier: tier, isConversation: isConversation, answerLanguage: answerLanguage)
        return "Answer from the tools." + (isConversation ? " You may use every tool." : "")
    }

    /// The domain's prompt prefix, when a test needs another than
    /// `PREFIX` and a line break.
    var promptPrefixOverride: String?
    var promptPrefix: String { promptPrefixOverride ?? "PREFIX\n" }

    func promptLines(question: String, overview: AskOverview) async -> [String] {
        promptLineReads.record()
        await promptLinesHold.pass()
        return ["You have \(overview.total) records."]
    }

    func scopeLine(for scope: String) -> String? { scopeLines[scope] }

    var searchPlanInstructions: String { "Choose a query." }

    /// Records each search's `isConversation`. A class, for the reason
    /// `instructionsFor` is one.
    let searches = SearchLog()

    func search(_ arguments: FakeSearchArguments, context: AskToolContext<FakeRow>) async throws -> String {
        searches.record(isConversation: context.isConversation)
        if let searchError { throw searchError }
        await context.collector.noteToolCall(.searching(scope: "records"))
        await context.collector.record(rows: searchRows)
        await context.collector.noteToolFinished()
        return searchRows.map(\.displayTitle).joined(separator: "\n")
    }

    func starters(overview: AskOverview, window: Int) -> [AskStarter] {
        [AskStarter(text: "What do I own?")]
    }

    func referent(from answer: AskAnswer<FakeRow>) -> [String] {
        referentHook.run()
        return answer.tiles.isEmpty ? answer.mentioned.map(\.displayTitle) : answer.tiles.map(\.displayTitle)
    }

    func deterministicAnswer(for question: String) async throws -> AskAnswer<FakeRow>? {
        await deterministicHold.pass()
        if let deterministicError { throw deterministicError }
        return deterministic
    }

    func basis(for answer: AskAnswer<FakeRow>) -> String? {
        basisHook.run()
        return basisText
    }

    var rerollableKinds: Set<AskQuestionKind> { rerollKinds }

    func refine(
        _ answer: AskAnswer<FakeRow>,
        question: String,
        tier: AskTier,
        session: AskSessionBox
    ) async throws -> AskAnswer<FakeRow>? {
        refinedOn.record(session.session)
        if refineAsksTheModel {
            // What comes back is not the point, and the fake session answers
            // nothing: only that the pass asked, on the session it was handed.
            _ = try? await session.session.respond(
                AskReply.self, images: [], prompt: "Revise.", temperature: 0.4, reasoningLevel: nil
            )
            if refineCallsATool { await bridge.recordAToolCall() }
        }
        await refinementHold.pass()
        if refinementThrows { throw AskError.couldNotAnswer }
        return refinement
    }
}

/// A domain whose tools read no rows, written as a host without rows writes
/// one: it names neither associated type, and leaves `overview()` and
/// `search(_:context:)` to their defaults. It has no tools, so a turn grounds
/// only through a script's `toolCallsAfter`.
nonisolated struct RowlessDomain: AskDomain {
    var nothingToAskCopy: String?
    var grounding: AskGroundingPolicy = .retrieval

    var brand: AskBrand {
        AskBrand(
            title: "Ask Rowless", appDirectory: "AskKitTests",
            logSubsystem: "AskKit.tests", help: "help",
            firstScreenHeadline: "headline", firstScreenSentence: "sentence",
            nothingToAskCopy: nothingToAskCopy, disclosureSentence: "disclosure",
            scopeCaveat: "caveat"
        )
    }

    func makeTools(_ context: AskToolContext<AskNoRow>) -> [any Tool] { [] }

    func instructions(tier: AskTier, isConversation: Bool, answerLanguage: String?) -> String { "" }
}

// MARK: - Log sink

nonisolated final class FakeLogSink: AskLogSink, @unchecked Sendable {
    let turns = Mutex<[AskTurnStats]>([])
    let routings = Mutex<[String]>([])
    let discards = Mutex<[AskDiscard]>([])
    let feedbacks = Mutex<[AskFeedback]>([])

    func turn(_ stats: AskTurnStats) { turns.withLock { $0.append(stats) } }
    func routing(_ line: String) { routings.withLock { $0.append(line) } }
    func discard(_ discard: AskDiscard) { discards.withLock { $0.append(discard) } }
    func feedback(_ feedback: AskFeedback) { feedbacks.withLock { $0.append(feedback) } }
}

// MARK: - Convenience

extension AskTierState {
    static func serving(_ tier: AskTier) -> AskTierState {
        AskTierState(tier: tier, speaksLanguage: true)
    }

    static func down(_ tier: AskTier, _ why: AskUnavailability) -> AskTierState {
        AskTierState(tier: tier, speaksLanguage: true, unavailability: why)
    }
}

extension AskReplySnapshot {
    /// A snapshot with each field as given. `reachedTokenCap` makes it the
    /// last of a generation the token cap stopped.
    static func answering(
        _ text: String,
        kind: AskQuestionKind? = nil,
        tiles: [String]? = nil,
        showsEveryMatch: Bool? = nil,
        followUps: [String]? = nil,
        reachedTokenCap: Bool = false
    ) -> AskReplySnapshot {
        var snapshot = AskReplySnapshot(
            answer: text, questionKind: kind?.rawValue, showsEveryMatch: showsEveryMatch,
            tiles: tiles, followUps: followUps
        )
        snapshot.reachedTokenCap = reachedTokenCap
        return snapshot
    }
}

/// Drain a turn's events, keeping everything for assertion.
struct TurnRecording: Sendable {
    var events: [AskTurnEvent<FakeRow>] = []
    var error: (any Error)?

    var tiers: [AskTier] {
        events.compactMap { if case .tier(let tier) = $0 { return tier } else { return nil } }
    }
    var partials: [String] {
        events.compactMap { if case .partial(let text) = $0 { return text } else { return nil } }
    }
    var restarts: [AskTier] {
        events.compactMap { if case .restarted(let tier) = $0 { return tier } else { return nil } }
    }
    var activities: [AskActivity] {
        events.compactMap { if case .activity(let value) = $0 { return value } else { return nil } }
    }
    /// Everything the wait row was told, in order — the phrases *and* the
    /// clears. `activities` alone cannot see a phrase that was taken straight
    /// back, which is exactly the bug the ordering rule is about.
    var waitTrail: [AskTurnEvent<FakeRow>] {
        events.filter {
            switch $0 {
            case .activity, .activityEnded: return true
            default: return false
            }
        }
    }
    var rowsReadEvents: [[FakeRow]] {
        events.compactMap { if case .rowsRead(let rows) = $0 { return rows } else { return nil } }
    }
    var answer: AskAnswer<FakeRow>? {
        events.compactMap { if case .answer(let value) = $0 { return value } else { return nil } }.last
    }
    var summarizedCount: Int {
        events.filter { if case .summarized = $0 { return true } else { return false } }.count
    }
    /// Whether what this turn drew on `tier` reads back from disk as it was
    /// drawn, even read as a turn a build before the reader's stamp saved
    /// (`AskReplyReader.readBack(_:)`), as a build that drops the stamp
    /// writes it: every partial as the prose of a turn that failed under it,
    /// and the answer, truncated or finished, as the store saves it. The read
    /// cuts what an earlier build saved, so it must change nothing this
    /// engine draws.
    func readsBackAsDrawn(on tier: AskTier) -> Bool {
        func read(_ text: String, _ answer: AskAnswer<FakeRow>?) -> AskReplyReader.SavedTurn<FakeRow> {
            AskReplyReader.readBack(AskReplyReader.SavedTurn(
                text: text, answer: answer, failureMessage: nil, failure: answer == nil ? .couldNotAnswer : nil,
                failureIsRetryable: answer == nil, stopped: false, tier: tier
            ))
        }
        let partialsKept = partials.allSatisfy { read($0, nil).text == $0 }
        guard let answer else { return partialsKept }
        let saved = read(answer.text, answer)
        return partialsKept && saved.text == answer.text && saved.answer == answer
    }
    /// What the stream said once it had given its first answer.
    var afterAnswer: [AskTurnEvent<FakeRow>] {
        guard let first = events.firstIndex(where: { if case .answer = $0 { return true } else { return false } })
        else { return [] }
        return Array(events[(first + 1)...])
    }
    var askError: AskError? { error as? AskError }
}

func record(_ stream: AsyncThrowingStream<AskTurnEvent<FakeRow>, any Error>) async -> TurnRecording {
    var recording = TurnRecording()
    do {
        for try await event in stream { recording.events.append(event) }
    } catch {
        recording.error = error
    }
    return recording
}

// MARK: - Waiting

/// How long `yieldUntil` waits before it gives up. Long, because only a failing
/// test is meant to wait it out. A loaded run outlasted it while a generation
/// was still starting, so the waits for a generation to start or be let go
/// are `spin`s instead.
nonisolated let testWaitDeadline: Duration = .seconds(15)

/// Yield until `condition` holds — a warm is being held, a park has its
/// waiter — or give up. The caller still asserts: this only stops waiting.
///
/// **Yielding, not sleeping,** because the test acts the moment the condition
/// holds. **Bounded and cancellable,** because a bare
/// `while … { await Task.yield() }` whose condition never comes true hangs the
/// run: the suite's time limit cancels the test, and a loop that never looks
/// at cancellation spins on past it, the process with it.
nonisolated func yieldUntil(_ condition: () -> Bool) async {
    let deadline = ContinuousClock().now + testWaitDeadline
    while !condition(), !Task.isCancelled, ContinuousClock().now < deadline {
        await Task.yield()
    }
}

/// Wait until `condition` holds, polling a millisecond apart so a wait holds
/// no core: a generation has started, a stopped one has been let go.
///
/// **No bound of its own.** A count of rounds or a deadline is a guess at how
/// long the work takes, and a loaded run outlasts it while the work is still
/// coming. A test that goes on past a wait that gave up tests something else:
/// `aReaderLettingTheStreamGoStopsTheTurn`, on a gate at a load average in the
/// hundreds, cancelled a turn whose generation hadn't started, then waited out
/// a second bound for a count that could no longer come, and ran past its
/// suite's time limit. That limit is the safety net: it cancels the test,
/// which ends the poll's sleep, and the throw stops the test there, under the
/// name of what it waited for.
nonisolated func spin(_ what: String, until condition: @Sendable () async -> Bool) async throws {
    while !(await condition()) {
        await Task.yield()
        do {
            try await Task.sleep(for: .milliseconds(1))
        } catch {
            Issue.record("stopped waiting for \(what)")
            throw error
        }
    }
}

#endif
