#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

public import AskCore
public import Evaluations

/// A check of the app's own, made beside AskKit's on every scored turn.
///
/// It is handed its metric, and gives it back passing, failing, with a score,
/// or ignored where the check doesn't apply, as an `Evaluator` of Apple's does:
///
///     AskCheck("Lists the author") { metric, turn in
///         guard let book = turn.answer.tiles.first else { return metric.ignore() }
///         return turn.answer.basis?.contains(book.author) == true
///             ? metric.passing()
///             : metric.failing(rationale: "the basis leaves out \(book.author)")
///     }
///
/// Unlike an `Evaluator`, it reads the answer itself, with the app's own rows
/// and payloads, and what it finds is kept in the turn's record. A failure
/// makes the answer wrong (`AskMetric.right`). A score doesn't.
nonisolated public struct AskCheck<Row: AskRow>: Sendable {
    /// The check's metric, whose mean is its pass rate.
    public let metric: Metric
    private let verdict: @Sendable (Metric, AskAnsweredTurn<Row>) async throws -> Metric

    /// A check called `name`, which no other check of the evaluation is
    /// called, AskKit's included (`AskMetric`).
    public init(
        _ name: String,
        description: String? = nil,
        _ verdict: @escaping @Sendable (Metric, AskAnsweredTurn<Row>) async throws -> Metric
    ) {
        metric = Metric(name, description: description)
        self.verdict = verdict
    }

    /// What it finds, or nil where it doesn't apply.
    func found(on turn: AskAnsweredTurn<Row>) async -> AskTurnRecord.Check? {
        do {
            let found = try await verdict(metric, turn)
            return switch found.value {
            case .passing: AskTurnRecord.Check(name: metric.name, passed: true)
            case .failing: AskTurnRecord.Check(name: metric.name, passed: false, reason: found.rationale)
            case .scoring(let score): AskTurnRecord.Check(name: metric.name, score: score, reason: found.rationale)
            default: nil
            }
        } catch {
            // A check that couldn't be made is not an answer that held.
            return AskTurnRecord.Check(
                name: metric.name, passed: false, reason: "couldn't be checked: \(AskTriage.tag(for: error))"
            )
        }
    }
}

/// An answered turn, as a check of the app's own reads it.
nonisolated public struct AskAnsweredTurn<Row: AskRow>: Sendable {
    /// The sample the question is from.
    public let sample: AskSample
    /// Everything the turn did.
    public let record: AskTurnRecord
    /// The answer, with the app's own rows.
    public let answer: AskAnswer<Row>
    /// The turns answered before it in the same chat, in order.
    public let earlier: [AskAnsweredTurn<Row>]
}

#endif
