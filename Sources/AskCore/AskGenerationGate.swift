import Foundation
import os
import Synchronization

/// The generation gate: on-device generation, serialized across the process,
/// first in, first out.
///
/// The on-device runtime is one resource per process, and overlapping gains
/// nothing: sessions can run in several tasks, "but for on-device models
/// they'll end up running sequentially so it might not be a savings" (Apple's
/// Foundation Models skill, *LanguageModelSession*). It costs, though: two
/// `respond` or `streamResponse` calls in flight at once can race inside the
/// framework and trip an internal trap, which takes the app down. And the
/// framework says nothing of whose request goes first, or of one that never
/// returns. A host generates from more than one place, such as an Ask turn's
/// streamed answer, a background summary or a classifier, so at most one
/// on-device generation runs at a time, in the order they asked, and
/// everything else waits.
///
/// **Private Cloud Compute passes straight through.** It runs on Apple's
/// servers and contends for none of the on-device runtime, so the seam runs
/// its generations without the generation gate
/// (`AskModelSeam.withGeneration(onDevice:_:)`). Serializing them would only
/// make two questions queue behind each other for nothing.
///
/// Two liveness guards, because a session can hang forever mid-request (after
/// an OS suspend, for one). A queued waiter whose task is cancelled leaves the
/// queue and throws `CancellationError` rather than waiting behind a hung
/// holder. A holder that runs past `holderDeadline` is presumed wedged, and
/// the generation gate moves on without it: the wedged task stays suspended
/// on its own call, but every caller after it proceeds.
///
/// **A tool can ask the model.** An on-device turn holds the generation gate
/// until it has answered, its tools' calls included, and lends its place to
/// those calls: a generation a tool runs through `run` goes ahead inside the
/// turn, one at a time among the turn's tools, while the app's other
/// generations wait as ever (`AskGenerationLoan`).
///
/// Not re-entrant otherwise: a `run` body that itself calls `run` waits behind
/// itself until its own deadline presumes it wedged.
public actor AskGenerationGate {
    /// The process's one generation gate, where `run` and every
    /// `AppleModelSeam` wait. There is no other: the initializer isn't
    /// public, so Ask's on-device generations and a host's own queue here
    /// together, and none runs beside another. An `AppleModelSeam`'s
    /// generation presumed wedged here is logged under the seam's
    /// `logSubsystem`, and a host's own under the app's bundle identifier.
    ///
    /// **Not public either.** The gate has no member a host could call: a
    /// host's generation reaches it through the static `run`, which always
    /// waits here.
    ///
    /// Readable from any actor or none, as `AppleModelSeam`'s initializer
    /// reads it. That holds without the `nonisolated`: the package's
    /// main-actor default isolation reaches a struct's static members but
    /// never an actor's, so the spelling only states what is already true.
    nonisolated static let shared = AskGenerationGate()

    /// How long a holder may keep the generation gate before it is presumed
    /// wedged and the next caller is let in: 90 s, far above any legitimate
    /// generation. `run`'s default.
    public static let holderDeadline: Duration = .seconds(90)

    private var currentOwner: UInt64?
    private var waiters: [(id: UInt64, continuation: CheckedContinuation<Void, any Error>)] = []
    private var nextID: UInt64 = 0
    /// The subsystem a wedged holder is logged under when its caller named
    /// none of its own.
    private let logSubsystem: String
    /// Writes the line for a holder presumed wedged, under the subsystem
    /// given: `os.Logger` at error level, unless a test records it.
    private let logWedge: @Sendable (_ subsystem: String, _ deadline: Duration) -> Void

    /// A generation gate of its own, which serializes only what runs through
    /// it: `shared`, and a test's.
    ///
    /// **Not public.** A generation waiting at one gate never waits for one
    /// holding another, so a gate a host built would let its generations run
    /// beside those at `shared`, the overlap the gate exists to prevent.
    ///
    /// - Parameter logSubsystem: the subsystem a wedged holder is logged
    ///   under when its caller named none, as a host's own generation through
    ///   `run` does. Nil logs under the app's bundle identifier.
    init(logSubsystem: String? = nil) {
        self.init(logSubsystem: logSubsystem) { subsystem, deadline in
            Logger(subsystem: subsystem, category: "gate").error(
                "generation held the gate past \(deadline.components.seconds, privacy: .public)s — presumed wedged; releasing"
            )
        }
    }

    /// A generation gate whose wedged holders' lines go to `logWedge`: the
    /// log in the other initializer, a test's record here.
    init(
        logSubsystem: String?,
        logWedge: @escaping @Sendable (_ subsystem: String, _ deadline: Duration) -> Void
    ) {
        self.logSubsystem = AskBrand.subsystem(logSubsystem)
        self.logWedge = logWedge
    }

    private func acquire() async throws -> UInt64 {
        nextID &+= 1
        let id = nextID
        if currentOwner == nil {
            currentOwner = id
            return id
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                waiters.append((id, continuation))
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: id) }
        }
        return id
    }

    private func cancelWaiter(id: UInt64) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = waiters.remove(at: index)
        waiter.continuation.resume(throwing: CancellationError())
    }

    private func release(owner id: UInt64) {
        guard currentOwner == id else { return }
        admitNext()
    }

    /// Let the next caller in past a holder presumed wedged, and log it under
    /// the subsystem its caller named, or the generation gate's own.
    private func expire(owner id: UInt64, after deadline: Duration, loggingUnder subsystem: String?) {
        guard currentOwner == id else { return }
        logWedge(subsystem ?? logSubsystem, deadline)
        admitNext()
    }

    /// Let the longest waiter in, or leave the generation gate free when
    /// nobody waits.
    private func admitNext() {
        if waiters.isEmpty {
            currentOwner = nil
        } else {
            let next = waiters.removeFirst()
            currentOwner = next.id
            next.continuation.resume()
        }
    }

    /// How many callers are waiting behind the holder. Test-facing: the FIFO
    /// order is the property worth pinning, and it is otherwise invisible.
    var queueDepth: Int { waiters.count }

    /// Run `body` with exclusive access to the on-device runtime, once the
    /// callers queued before it have had their turn, and return what it
    /// returns.
    ///
    /// The body runs in the caller's isolation: the generation gate only
    /// serializes, and never moves work elsewhere.
    ///
    /// The generation gate moves on once the body has returned and so has
    /// every generation it started in a task of its own
    /// (`AskGenerationHolder`): an `AppleAskSession` stream the body let
    /// go of holds it until the task running `streamResponse` has returned.
    ///
    /// **In a tool that an on-device turn's model called, `body` runs inside
    /// the turn**, which holds the gate and is waiting for the tool. Call
    /// this from the tool's own task, or from one it starts with `Task { }`:
    /// a `Task.detached` doesn't carry the turn's loan, so it waits at the
    /// gate for a turn that is waiting for it. So does a tool of a session
    /// `AppleModelSeam` didn't make, whose calls AskKit never sees.
    ///
    /// The body waits at the process's one generation gate, where every
    /// `AppleModelSeam`'s on-device generations wait too, and a holder
    /// presumed wedged is logged under the app's bundle identifier.
    ///
    /// - Parameters:
    ///   - isolation: the caller's actor, which the body runs on.
    ///   - deadline: how long the body, and the generations it started, may
    ///     hold the generation gate before the holder is presumed wedged and
    ///     the next caller is let in. Neither is stopped, but the call returns
    ///     by then once the body has.
    ///   - body: the generation.
    /// - Throws: `AskInferenceHold.HeldError`, without running `body`, while
    ///   the host holds inference; `CancellationError` when the caller's task
    ///   is cancelled while it waits; or whatever `body` throws.
    public static func run<T>(
        isolation: isolated (any Actor)? = #isolation,
        deadline: Duration = holderDeadline,
        _ body: () async throws -> T
    ) async throws -> T {
        try await run(isolation: isolation, gate: .shared, deadline: deadline, logSubsystem: nil, body)
    }

    /// `run`, at `gate`, for a caller that names the gate and perhaps the
    /// subsystem its wedged holder is logged under: `AppleModelSeam` names
    /// `shared` and its own `logSubsystem`, so a host that logs the seam
    /// under its brand finds the line there; a test names a gate of its own.
    ///
    /// `gate` has no default, so a call that names none is the public `run`.
    /// A nil `logSubsystem` logs under the generation gate's own subsystem.
    /// `held` is `AskInferenceHold.isHeld`, read as the call begins, unless a
    /// test says.
    static func run<T>(
        isolation: isolated (any Actor)? = #isolation,
        gate: AskGenerationGate,
        deadline: Duration = holderDeadline,
        logSubsystem: String? = nil,
        held: Bool = AskInferenceHold.isHeld,
        _ body: () async throws -> T
    ) async throws -> T {
        // Before the queue, so a held generation neither runs nor waits for
        // one that does.
        if held {
            Logger(subsystem: AskBrand.subsystem(logSubsystem), category: "gate").notice(
                "generation refused: the host holds inference (AskInferenceHold)"
            )
            throw AskInferenceHold.HeldError()
        }
        // A tool's generation goes ahead inside the turn whose model called
        // the tool: the turn holds the gate until the tool has answered.
        if let loan = AskGenerationLoan.current, let place = loan.take() {
            defer { loan.giveBack() }
            return try await hold(
                place.queue, deadline: min(deadline, place.remaining), logSubsystem: logSubsystem, body
            )
        }
        return try await hold(gate, deadline: deadline, logSubsystem: logSubsystem, body)
    }

    /// Runs `body` once `queue`, the generation gate or a turn's queue for its
    /// tools (`AskGenerationHolder.toolQueue`), lets it in.
    private static func hold<T>(
        isolation: isolated (any Actor)? = #isolation,
        _ queue: AskGenerationGate,
        deadline: Duration,
        logSubsystem: String?,
        _ body: () async throws -> T
    ) async throws -> T {
        let id = try await queue.acquire()
        // The holder's time starts here, for the watchdog and for the wait on
        // its generations alike.
        let holder = AskGenerationHolder(until: .now + deadline)
        // Detached, so the watchdog takes neither the caller's actor nor its
        // priority: it only sleeps, then tells the generation gate this
        // holder's time is up.
        let watchdog = Task.detached(priority: .utility) {
            try? await Task.sleep(for: deadline)
            guard !Task.isCancelled else { return }
            await queue.expire(owner: id, after: deadline, loggingUnder: logSubsystem)
        }
        // However the body ends, in this order: the generations it started
        // return, the generation gate moves on, then the watchdog stands
        // down. One `defer` rather than a release on each path: Swift 6.4
        // lets a `defer` await (SE-0493).
        defer {
            await holder.settle()
            await queue.release(owner: id)
            watchdog.cancel()
        }
        return try await AskGenerationHolder.$current.withValue(holder) { try await body() }
    }
}

/// One holder of the generation gate, and what the gate waits for before it
/// lets the next caller in: the generations the holder's body started that run
/// in a task of their own, and those of the tools its model called.
///
/// **A reader that stops reading doesn't stop the generation.** A streamed
/// generation runs in a task of its own (`AppleAskSession`'s `stream`), which
/// letting the stream go only cancels. A turn that is stopped, or abandoned
/// at its deadline, ends its loop at once, and its body returns while
/// `streamResponse` is still unwinding. Released then, the generation gate
/// would let the next generation in beside it: the overlap it exists to
/// prevent. So the session hands that task to the holder it was started
/// under (`current`), and `AskGenerationGate.run` waits for it to return,
/// for no longer than the holder's deadline.
nonisolated final class AskGenerationHolder: Sendable {
    /// The holder whose body this task runs in, or nil outside one: a Private
    /// Cloud Compute generation, and a stream read outside the generation
    /// gate, hand their task to nobody, and lend their tools nothing.
    @TaskLocal static var current: AskGenerationHolder?

    /// Where the generations of the tools its model called take turns: one
    /// queue for them all, since a model can call several tools at once.
    let toolQueue = AskGenerationGate()
    /// When the holder is presumed wedged, and the generation gate moves on
    /// without it. It waits for nothing, and lends nothing, past this.
    let deadline: ContinuousClock.Instant

    private struct State {
        /// The generations it started in a task of their own.
        var tasks: [Task<Void, Never>] = []
        /// Its model's tool calls that haven't ended.
        var loans: [AskGenerationLoan] = []
        /// It is letting the generation gate go.
        var hasEnded = false
    }
    private let state = Mutex(State())

    init(until deadline: ContinuousClock.Instant) {
        self.deadline = deadline
    }

    /// Hold the generation gate until `task` has returned too.
    func adopt(_ task: Task<Void, Never>) {
        state.withLock { $0.tasks.append(task) }
    }

    /// Runs `call`, a call its model made to a tool, with the holder's place
    /// lent to the generations the tool asks for, and returns once those have
    /// ended too.
    ///
    /// **The runtime is free while a tool runs.** Apple's Foundation Models
    /// skill gives a second session as a use of a tool (`tool-calling.md`):
    /// "You can run a new `LanguageModelSession` with a different model
    /// _inside a tool body_ and original model will wait for the tool to
    /// return the result". It is free only until then, so a generation the
    /// call let go of, as a tool that gives up on one does, is waited for
    /// before the model is given the result and goes on.
    nonisolated(nonsending) func lending<T>(
        _ call: nonisolated(nonsending) () async throws -> T
    ) async rethrows -> T {
        let loan = AskGenerationLoan(from: self)
        let isLent = state.withLock { state in
            if !state.hasEnded { state.loans.append(loan) }
            return !state.hasEnded
        }
        guard isLent else { return try await AskGenerationLoan.$current.withValue(nil) { try await call() } }
        defer {
            if !loan.end() { await wait { await loan.becomeIdle() } }
            state.withLock { state in state.loans.removeAll { $0 === loan } }
        }
        return try await AskGenerationLoan.$current.withValue(loan) { try await call() }
    }

    /// Wait until every generation the holder answers for has ended, or its
    /// deadline passes. The tasks it adopted come first: one may be waiting
    /// for a tool, which goes on borrowing until that task has returned. A
    /// tool still running after them waits at the generation gate for its
    /// next generation, as anyone does.
    func settle() async {
        let tasks = state.withLock { state in
            defer { state.tasks = [] }
            return state.tasks
        }
        if !tasks.isEmpty {
            await wait { for task in tasks { await task.value } }
        }
        let busy = state.withLock { state in
            state.hasEnded = true
            return state.loans
        }.filter { !$0.end() }
        if !busy.isEmpty {
            await wait { for loan in busy { await loan.becomeIdle() } }
        }
    }

    /// Waits for `work`, or until the holder's deadline passes, since a
    /// generation stuck on a hung framework call never returns.
    ///
    /// **Deaf to the caller's cancellation**, since a cancelled caller is the
    /// case it exists for: a stopped turn's generation is cancelled, not
    /// awaited. So the wait runs in a task of its own, which inherits no
    /// cancellation, and awaiting that task's value doesn't answer to it
    /// either.
    private func wait(for work: @escaping @Sendable () async -> Void) async {
        await Task { [deadline] in _ = try? await AskDeadline.run(until: deadline, on: .continuous, work) }.value
    }
}

/// One tool call's loan of its turn's place at the generation gate
/// (`AskGenerationHolder.lending(_:)`).
///
/// **It ends with the call.** A tool can start work that outlives it, and by
/// then the turn's model is writing again, so a generation that work asks for
/// waits at the generation gate.
nonisolated final class AskGenerationLoan: Sendable {
    /// The loan of the tool call this task runs in, or nil outside one.
    @TaskLocal static var current: AskGenerationLoan?

    private struct State {
        var hasEnded = false
        /// The generations asked for under the loan that haven't ended.
        var running = 0
        /// Who waits for `running` to reach zero, once the loan has ended.
        var waiting: [CheckedContinuation<Void, Never>] = []
    }
    private let state = Mutex(State())
    private let holder: AskGenerationHolder

    init(from holder: AskGenerationHolder) {
        self.holder = holder
    }

    /// A generation's place inside the turn: the queue it waits in, and how
    /// long the turn may still hold the generation gate. Nil once the loan
    /// has ended or that time is up, and the generation waits at the gate
    /// instead. A place taken is given back (`giveBack()`).
    func take() -> (queue: AskGenerationGate, remaining: Duration)? {
        let remaining = holder.deadline - .now
        guard remaining > .zero else { return nil }
        let isOpen = state.withLock { state in
            if !state.hasEnded { state.running += 1 }
            return !state.hasEnded
        }
        return isOpen ? (holder.toolQueue, remaining) : nil
    }

    func giveBack() {
        let waiting = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.running -= 1
            guard state.running == 0 else { return [] }
            defer { state.waiting = [] }
            return state.waiting
        }
        for waiter in waiting { waiter.resume() }
    }

    /// Ends the loan: nothing starts under it from here on. False while a
    /// generation is still running under it (`becomeIdle()`).
    func end() -> Bool {
        state.withLock { state in
            state.hasEnded = true
            return state.running == 0
        }
    }

    /// Returns once the generations under an ended loan have ended.
    func becomeIdle() async {
        await withCheckedContinuation { continuation in
            let isIdle = state.withLock { state in
                if state.running > 0 { state.waiting.append(continuation) }
                return state.running == 0
            }
            if isIdle { continuation.resume() }
        }
    }
}
