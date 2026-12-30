#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import Synchronization
import Testing

@_spi(AskKitInternal) @testable import AskCore

/// A closure read out of a lock again and again runs no deeper in the stack
/// the last time than the first (`AskLockedClosure`).
///
/// They compare depths rather than overflow a small thread's stack, so a
/// failure is a failed test and not a crash that takes the run with it. Two
/// more frames a read, which is what a closure straight in a `Mutex` costs,
/// show from the second read on.
@Suite(.hangBackstop) struct AskLockedClosureTests {
    nonisolated private static let reads = 100

    // The hold's closure and the park's are the process's. Each one here
    // answers as the default does, so no other test sees a change, and
    // `StackDepths` leaves out a call another test makes. The cross-posture
    // tests set both too: then fewer calls are compared.

    @Test func readingTheHoldLeavesItsClosureAsItWas() {
        let depths = StackDepths()
        AskInferenceHold.setHeld { depths.note() }
        defer { AskInferenceHold.setHeld { false } }
        for _ in 0..<Self.reads { _ = AskInferenceHold.isHeld }
        #expect(depths.distinct.count <= 1)
    }

    @Test func readingTheParkLeavesTheAppsOptInAsItWas() {
        let depths = StackDepths()
        AskDevelopmentPark.setAppOptIn { depths.note() }
        defer { AskDevelopmentPark.setAppOptIn { false } }
        for _ in 0..<Self.reads { _ = AskDevelopmentPark.reason }
        #expect(depths.distinct.count <= 1)
    }

    @Test func reportingAToolCallLeavesTheObserverAsItWas() async {
        #expect(await depthsReporting(to: AskCollector<FakeRow>()).count == 1)
    }

    /// On the collector, so every call runs on one thread, from one frame.
    private func depthsReporting(to collector: isolated AskCollector<FakeRow>) -> Set<Int> {
        let depths = StackDepths()
        collector.setObserver { _ in _ = depths.note() }
        for _ in 0..<Self.reads {
            collector.noteToolCall(.searching(scope: nil))
            collector.noteToolFinished()
        }
        return depths.distinct
    }
}

/// How deep in the stack a closure ran, each time the thread that made this
/// called it.
nonisolated private final class StackDepths: Sendable {
    private let thread = ObjectIdentifier(Thread.current)
    private let seen = Mutex<Set<Int>>([])

    /// Notes the caller's depth. False, for a closure that answers "no".
    func note() -> Bool {
        guard ObjectIdentifier(Thread.current) == thread else { return false }
        let depth = Thread.callStackReturnAddresses.count
        seen.withLock { _ = $0.insert(depth) }
        return false
    }

    var distinct: Set<Int> { seen.withLock { $0 } }
}

#endif
