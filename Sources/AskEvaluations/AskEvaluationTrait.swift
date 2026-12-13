#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

public import AskCore
import Evaluations
public import Testing

/// Runs an evaluation before a test's body, so the body can say what the
/// answers have to come to:
///
///     @Test(.asks(answers)) func theLibraryIsAnswered() {
///         let result = EvaluationContext.current.result
///         #expect(result.aggregateValue(.mean(of: AskMetric.right)) >= 0.8)
///     }
///
/// It is Apple's `.evaluates(_:info:recordTranscripts:)`, given the run's
/// labels, with three things around it:
///
/// - The test is skipped unless a run was asked for
///   (`AskEvaluation.isAskedFor`), so it costs nothing in the app's everyday
///   tests.
/// - The report is written out, this run beside the ones before it.
/// - Where no model can serve, the test is cancelled, and reads as not run. Its
///   body is left out: with nothing answered it would find a rate of -1, and
///   fail.
nonisolated public struct AskEvaluationTrait: TestTrait, TestScoping {
    private let evaluates: EvaluationTrait
    private let whyNotAsked: @Sendable () -> String?
    private let begin: @Sendable () -> Void
    private let end: @Sendable () -> Void
    private let finish: @Sendable () -> Bool

    fileprivate init<Domain: AskDomain>(_ evaluation: AskEvaluation<Domain>) {
        evaluates = .evaluates(evaluation, info: evaluation.info, recordTranscripts: true)
        whyNotAsked = { evaluation.whyNotAsked }
        begin = { evaluation.begin() }
        end = { evaluation.end() }
        finish = { evaluation.finish() }
    }

    public func prepare(for test: Test) async throws {
        let reason = whyNotAsked()
        try await ConditionTrait.enabled(if: reason == nil, reason.map(Comment.init(rawValue:))).prepare(for: test)
    }

    public func provideScope(
        for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void
    ) async throws {
        begin()
        defer { end() }
        try await evaluates.provideScope(for: test, testCase: testCase) {
            // Before the body, which can take as long as it likes.
            end()
            if finish() { try await function() }
        }
    }
}

nonisolated extension Trait where Self == AskEvaluationTrait {
    /// Asks `evaluation`'s questions before the test's body runs.
    public static func asks<Domain: AskDomain>(_ evaluation: AskEvaluation<Domain>) -> Self {
        AskEvaluationTrait(evaluation)
    }
}

#endif
