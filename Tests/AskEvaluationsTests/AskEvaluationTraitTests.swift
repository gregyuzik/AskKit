#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import AskCore
import Evaluations
import Foundation
import Synchronization
import Testing

@testable import AskEvaluations

/// An evaluation run from a test's traits, as an app runs one.
///
/// That a test with no label is skipped is seen in `LibraryAnswers`
/// (AskCrossPostureTests), which is one: skipping is the testing library's to
/// do, and a test that made it skip another would be skipped itself.
@Suite(.timeLimit(.minutes(1))) struct AskEvaluationTraitTests {
    private nonisolated static let sample = AskSample("How many books do I own?", expecting: AskExpectation(says: ["4"]))

    /// An evaluation made with the test's traits, before there is a test to
    /// make anything in.
    private nonisolated static func evaluation(
        label: String?, state: AskTierState = AskTierState(tier: .onDevice, speaksLanguage: true),
        lock: AskEvaluationLock? = nil,
        output: @escaping @Sendable (String) -> Void = { _ in }
    ) -> AskEvaluation<ShelfDomain> {
        let folder = TestFolder()
        var evaluation = AskEvaluation("Shelf", samples: [sample], run: AskEvaluationRun(label: label, folder: folder.url)) { _ in ShelfDomain() }
        evaluation.seam = { [folder] in
            _ = folder
            return ScriptedSeam(status: await AskModelStatus(), states: [state]) { _ in .reading("You own 4 books.") }
        }
        evaluation.lock = lock
        evaluation.output = output
        return evaluation
    }

    /// The evaluation has run when the body does, and Apple's context holds
    /// its result.
    @Test(.asks(evaluation(label: "test"))) func theBodyReadsTheResult() {
        let result = EvaluationContext.current.result
        #expect(result.aggregateValue(.mean(of: AskMetric.right)) == 1)
        #expect(result.evaluationInfo["label"] == "test")
    }

    /// With no model to ask, the body is left out, and the report says why.
    @Test func withoutAModelTheBodyIsLeftOut() async throws {
        let off = AskTierState(tier: .onDevice, speaksLanguage: true, unavailability: .appleIntelligenceOff)
        let written = Mutex<[String]>([])
        let ran = Mutex(false)
        let test = try #require(Test.current)
        let trait = AskEvaluationTrait.asks(Self.evaluation(label: "test", state: off) { line in written.withLock { $0.append(line) } })
        // Outside a test, where there is none to cancel: here it would be this
        // one.
        try await Task.detached {
            try await trait.provideScope(for: test, testCase: nil) { ran.withLock { $0 = true } }
        }.value
        #expect(!ran.withLock { $0 })
        #expect(written.withLock { $0.last }?.contains("not run: appleIntelligenceOff") == true, "\(written.withLock { $0 })")
    }

    /// The lock is given back once the questions are in, before the body, which
    /// can take as long as it likes.
    @Test func theBodyRunsWithoutTheLock() async throws {
        let folder = TestFolder()
        let lock = AskEvaluationLock(file: folder.url.appending(path: "one.lock"))
        let ran = Mutex(false)
        let test = try #require(Test.current)
        try await AskEvaluationTrait.asks(Self.evaluation(label: "test", lock: lock)).provideScope(for: test, testCase: nil) {
            try await lock.withLock(onWait: { Issue.record("the run still has the lock") }, {})
            ran.withLock { $0 = true }
        }
        #expect(ran.withLock { $0 })
    }

    /// The report is written out once every question is in.
    @Test func theReportIsWrittenOut() async throws {
        let written = Mutex<[String]>([])
        let test = try #require(Test.current)
        let trait = AskEvaluationTrait.asks(Self.evaluation(label: "main") { line in written.withLock { $0.append(line) } })
        try await trait.provideScope(for: test, testCase: nil) {}
        let lines = written.withLock { $0 }
        #expect(lines.first?.contains("Shelf, “main”: 1 question. Kept in ") == true, "\(lines)")
        #expect(lines.last?.contains("| All ") == true && lines.last?.contains("100% · 1/1") == true, "\(lines)")
    }
}

#endif
