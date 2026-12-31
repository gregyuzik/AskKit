import Synchronization
import Testing
@testable import AskCore

/// A turn holds the generation gate until it has answered, and lends its
/// place there to the tools its model calls. Here a turn is a body under the
/// gate, and each call goes through `lending(_:)`, as `AskLimitedTool`'s do:
/// `AppleAskSessionTests` has the same through a session. No turn and no
/// generation a test holds is presumed wedged, unless that is the test, as in
/// `AskGenerationGateTests`.
@Suite("A turn lends its tools its place at the generation gate", .hangBackstop)
struct AskGenerationLoanTests {
    /// A model can call several tools at once, and the runtime takes one
    /// generation at a time from them as from anyone.
    @Test func aTurnsToolsAskTheModelOneAtATime() async throws {
        let gate = AskGenerationGate()
        let first = GateTestHold()
        let order = Mutex<[String]>([])
        try await AskGenerationGate.run(gate: gate, deadline: .pastTheTimeLimit) {
            let turn = try #require(AskGenerationHolder.current)
            let one = Task {
                try await turn.lending {
                    try await AskGenerationGate.run(gate: gate, deadline: .pastTheTimeLimit) {
                        await first.hold()
                        order.withLock { $0.append("first") }
                    }
                }
            }
            try await spin("the first tool's generation to start") { first.hasArrived }
            let two = Task {
                try await turn.lending {
                    try await AskGenerationGate.run(gate: gate) { order.withLock { $0.append("second") } }
                }
            }
            // Or until it went straight in, which the expectation below catches.
            try await spin("the second tool's generation to queue") {
                await turn.toolQueue.queueDepth == 1 || !order.withLock { $0 }.isEmpty
            }
            first.release()
            try await one.value
            try await two.value
        }
        #expect(order.withLock { $0 } == ["first", "second"])
    }

    @Test func aCancelledToolLeavesItsTurnsQueue() async throws {
        let gate = AskGenerationGate()
        let first = GateTestHold()
        try await AskGenerationGate.run(gate: gate, deadline: .pastTheTimeLimit) {
            let turn = try #require(AskGenerationHolder.current)
            let one = Task {
                try await turn.lending { try await AskGenerationGate.run(gate: gate, deadline: .pastTheTimeLimit) { await first.hold() } }
            }
            try await spin("the first tool's generation to start") { first.hasArrived }
            let two = Task {
                try await turn.lending { try await AskGenerationGate.run(gate: gate) { "ran" } }
            }
            try await spin("the second tool's generation to queue") { await turn.toolQueue.queueDepth == 1 }
            two.cancel()
            await #expect(throws: CancellationError.self) { try await two.value }
            first.release()
            try await one.value
        }
    }

    /// The model goes on once it has the tool's answer, so a tool that gives
    /// up on its own generation, and answers without it, doesn't hand over
    /// while that one is still unwinding.
    @Test func aCallReturnsOnceTheGenerationItLetGoOfHasEnded() async throws {
        let gate = AskGenerationGate()
        let unwinding = GateTestHold()
        // Whether the generation had ended when the model went on.
        let wentOn = Mutex<[Bool]>([])
        try await AskGenerationGate.run(gate: gate, deadline: .pastTheTimeLimit) {
            let turn = try #require(AskGenerationHolder.current)
            let call = Task {
                try await turn.lending {
                    let generation = Task {
                        try await AskGenerationGate.run(gate: gate, deadline: .pastTheTimeLimit) { await unwinding.hold() }
                    }
                    try await spin("the generation to start") { unwinding.hasArrived }
                    generation.cancel()
                }
                wentOn.withLock { $0.append(unwinding.hasLeft) }
            }
            try await spin("the tool's generation to start") { unwinding.hasArrived }
            // Room for a return that must not happen.
            try await Task.sleep(for: .milliseconds(200))
            #expect(wentOn.withLock { $0 }.isEmpty)
            unwinding.release()
            try await call.value
        }
        #expect(wentOn.withLock { $0 } == [true])
    }

    /// Work a tool started and left running has no place in the turn once the
    /// call has returned, since the model is writing again.
    @Test func workThatOutlivesItsCallWaitsAtTheGate() async throws {
        let gate = AskGenerationGate()
        let afterTheCall = GateTestHold()
        let order = Mutex<[String]>([])
        let late = try await AskGenerationGate.run(gate: gate, deadline: .pastTheTimeLimit) {
            let turn = try #require(AskGenerationHolder.current)
            let late = await turn.lending {
                Task {
                    await afterTheCall.hold()
                    try await AskGenerationGate.run(gate: gate) { order.withLock { $0.append("late") } }
                }
            }
            afterTheCall.release()
            try await spin("the late generation to queue") {
                await gate.queueDepth == 1 || !order.withLock { $0 }.isEmpty
            }
            order.withLock { $0.append("turn") }
            return late
        }
        try await late.value
        #expect(order.withLock { $0 } == ["turn", "late"])
    }

    /// A stopped turn's body can return while a tool its model called is
    /// still asking the model: the gate waits for that generation too.
    @Test func aTurnThatEndsKeepsTheGateUntilItsToolsGenerationReturns() async throws {
        let gate = AskGenerationGate()
        let unwinding = GateTestHold()
        let turn = Task {
            try await AskGenerationGate.run(gate: gate, deadline: .pastTheTimeLimit) {
                let turn = try #require(AskGenerationHolder.current)
                let tool = Task {
                    try await turn.lending { try await AskGenerationGate.run(gate: gate, deadline: .pastTheTimeLimit) { await unwinding.hold() } }
                }
                try await spin("the tool's generation to start") { unwinding.hasArrived }
                return tool
            }
        }
        try await spin("the tool's generation to start") { unwinding.hasArrived }
        // Whether the tool's generation had ended when the next one went in.
        let entered = Mutex<[Bool]>([])
        let next = Task {
            try await AskGenerationGate.run(gate: gate) { entered.withLock { $0.append(unwinding.hasLeft) } }
        }
        // Room for a release that must not happen.
        try await Task.sleep(for: .milliseconds(200))
        #expect(entered.withLock { $0 }.isEmpty)
        unwinding.release()
        try await next.value
        try await turn.value.value
        #expect(entered.withLock { $0 } == [true])
    }

    /// A tool still running once its turn has ended asks for its generation
    /// as anyone does: behind whoever holds the gate now. So does one whose
    /// call only starts then.
    @Test(arguments: [true, false]) func aToolThatOutlivesItsTurnWaitsAtTheGate(calledDuringTheTurn: Bool) async throws {
        let gate = AskGenerationGate()
        let afterTheTurn = GateTestHold()
        let order = Mutex<[String]>([])
        let tool = try await AskGenerationGate.run(gate: gate, deadline: .pastTheTimeLimit) {
            let turn = try #require(AskGenerationHolder.current)
            let tool = Task {
                if !calledDuringTheTurn { await afterTheTurn.hold() }
                try await turn.lending {
                    if calledDuringTheTurn { await afterTheTurn.hold() }
                    try await AskGenerationGate.run(gate: gate) { order.withLock { $0.append("tool") } }
                }
            }
            try await spin("the tool to start") { afterTheTurn.hasArrived }
            return tool
        }
        try await letTheToolGoOn(behindAHolderOf: gate, order) { afterTheTurn.release() }
        try await tool.value
        #expect(order.withLock { $0 } == ["next", "tool"])
    }

    /// The gate has moved on without a turn presumed wedged, so that turn has
    /// no place left to lend.
    @Test func aTurnPastItsDeadlineLendsNothing() async throws {
        let gate = AskGenerationGate()
        let pastTheDeadline = GateTestHold()
        let order = Mutex<[String]>([])
        let turn = Task {
            try await AskGenerationGate.run(gate: gate, deadline: .milliseconds(50)) {
                let turn = try #require(AskGenerationHolder.current)
                try await turn.lending {
                    await pastTheDeadline.hold()
                    try await AskGenerationGate.run(gate: gate) { order.withLock { $0.append("tool") } }
                }
            }
        }
        try await spin("the tool to start") { pastTheDeadline.hasArrived }
        try await letTheToolGoOn(behindAHolderOf: gate, order) { pastTheDeadline.release() }
        try await turn.value
        #expect(order.withLock { $0 } == ["next", "tool"])
    }

    /// Takes `gate`, lets the tool go on to ask for its generation, and gives
    /// the gate up once that generation has queued there, or gone in beside
    /// it, which `order` shows.
    private func letTheToolGoOn(
        behindAHolderOf gate: AskGenerationGate, _ order: borrowing Mutex<[String]>, _ release: () -> Void
    ) async throws {
        let next = GateTestHold()
        let holder = Task { try await AskGenerationGate.run(gate: gate, deadline: .pastTheTimeLimit) { await next.hold() } }
        try await spin("the next holder to take the gate") { next.hasArrived }
        release()
        while await gate.queueDepth == 0, order.withLock({ $0 }).isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        order.withLock { $0.append("next") }
        next.release()
        try await holder.value
    }
}
