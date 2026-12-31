import Foundation
import Testing

@testable import AskCore

#if canImport(FoundationModels) && !os(tvOS) && !os(watchOS)
import FoundationModels
import Observation
import Synchronization

/// A model a test changes: observable as Apple's are, and `Sendable`, which
/// the `@Observable` macro's classes aren't.
nonisolated final class ObservedModel: Observable, Sendable {
    private struct State {
        var availability: SystemLanguageModel.Availability
        var reads = 0
    }

    private let registrar = ObservationRegistrar()
    private let state: Mutex<State>

    init(_ availability: SystemLanguageModel.Availability) {
        state = Mutex(State(availability: availability))
    }

    var availability: SystemLanguageModel.Availability {
        get {
            registrar.access(self, keyPath: \.availability)
            return state.withLock {
                $0.reads += 1
                return $0.availability
            }
        }
        set {
            registrar.withMutation(of: self, keyPath: \.availability) {
                state.withLock { $0.availability = newValue }
            }
        }
    }

    /// How many times `availability` was read.
    var reads: Int { state.withLock { $0.reads } }
}

/// `AskModelWatch`: what counts as a change, and when it stops.
@Suite(.hangBackstop) struct AskModelWatchTests {
    /// What a watch on `model` reported so far, and the task that runs it.
    private func watch(_ model: ObservedModel) -> (heard: CallCount, task: Task<Void, Never>) {
        let heard = CallCount()
        return (heard, Task { await AskModelWatch.run({ model.availability }, onChange: { heard.record() }) })
    }

    /// The first reading is reported, since a change can come between the
    /// caller's own and the watch's, and then each that differs from the last.
    @Test func eachChangeIsReportedOnceAndTheFirstReadingWithThem() async throws {
        let model = ObservedModel(.unavailable(.modelNotReady))
        let latest = Mutex<SystemLanguageModel.Availability?>(nil)
        let reported = Mutex<[SystemLanguageModel.Availability?]>([])
        let task = Task {
            await AskModelWatch.run({
                let availability = model.availability
                latest.withLock { $0 = availability }
                return availability
            }, onChange: {
                let availability = latest.withLock { $0 }
                reported.withLock { $0.append(availability) }
            })
        }
        defer { task.cancel() }
        try await spin("the first reading") { reported.withLock { $0.count } == 1 }
        // Set to what it was: read again, and nothing new.
        let reads = model.reads
        model.availability = .unavailable(.modelNotReady)
        try await spin("the same value to be read again") { model.reads > reads }
        model.availability = .available
        try await spin("the change") { reported.withLock { $0.last } == .available }
        model.availability = .unavailable(.appleIntelligenceNotEnabled)
        try await spin("the change after it") {
            reported.withLock { $0.last } == .unavailable(.appleIntelligenceNotEnabled)
        }
        #expect(reported.withLock { $0 } == [
            .unavailable(.modelNotReady), .available, .unavailable(.appleIntelligenceNotEnabled)
        ])
    }

    /// A change that comes as the model is read, before anything listens for
    /// the next, isn't lost.
    @Test func aChangeDuringTheReadIsReported() async throws {
        let model = ObservedModel(.unavailable(.modelNotReady))
        let changesNext = Mutex(false)
        let heard = CallCount()
        let task = Task {
            await AskModelWatch.run({
                let availability = model.availability
                let changes = changesNext.withLock { next in
                    defer { next = false }
                    return next
                }
                if changes { model.availability = .available }
                return availability
            }, onChange: { heard.record() })
        }
        defer { task.cancel() }
        try await spin("the first reading") { heard.recorded == 1 }
        changesNext.withLock { $0 = true }
        // Set to what it was, for the read that the change comes in.
        model.availability = .unavailable(.modelNotReady)
        try await spin("the change") { heard.recorded == 2 }
    }

    /// A change that comes while the last is being handled isn't lost.
    @Test func aChangeDuringTheLastOnesHandlingIsReported() async throws {
        let model = ObservedModel(.unavailable(.modelNotReady))
        let handling = TestHold()
        handling.arm(once: true)
        defer { handling.release() }
        let heard = CallCount()
        let task = Task {
            await AskModelWatch.run({ model.availability }, onChange: {
                heard.record()
                await handling.pass()
            })
        }
        defer { task.cancel() }
        await handling.isReached()
        model.availability = .available
        handling.release()
        try await spin("the change") { heard.recorded == 2 }
    }

    @Test func aCancelledWatchEnds() async throws {
        let (heard, task) = watch(ObservedModel(.available))
        try await spin("the first reading") { heard.recorded == 1 }
        task.cancel()
        await valueOf(task)
    }
}

#endif
