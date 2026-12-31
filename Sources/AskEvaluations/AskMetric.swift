#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

public import Evaluations

/// What an evaluation measures, each as a metric of Apple's framework.
///
/// The mean of a metric that passes or fails is its pass rate:
///
///     result.aggregateValue(.mean(of: AskMetric.right))
///
/// A metric leaves out the questions it has nothing to say about. `tiles`
/// leaves out a question that expects nothing of the tiles, and every metric
/// leaves out a question that no model could serve. A check that couldn't be
/// judged is left out too, of its own metric and of `right`, with the reason
/// as its rationale.
nonisolated public enum AskMetric {
    /// The model answered, and every check its sample asks for passed. A turn
    /// that threw fails, and `answered` tells it from a wrong answer. An
    /// answer the app gave without the model is left out, and so is one with
    /// no fault but a check that couldn't be judged.
    public static let right = Metric(
        "Right",
        description: "The model answered, and every check its sample asks for passed."
    )
    /// The turn ended in an answer, not an error.
    public static let answered = Metric("Answered", description: "The turn ended in an answer, not an error.")
    /// The model wrote the answer. It fails where the app answered without
    /// it, which would otherwise hide what the model can do.
    public static let fromTheModel = Metric("From the model", description: "The model wrote the answer, not the app.")

    /// The answer names what it should (`AskExpectation.names`).
    public static let names = Metric("Names", description: "The answer names what it should.")
    /// The answer says what it should (`AskExpectation.says`).
    public static let says = Metric("Says", description: "The answer says what it should.")
    /// The answer holds nothing it must not (`AskExpectation.never`).
    public static let never = Metric("Never says", description: "The answer holds nothing it must not.")
    /// The answer names no title it never read, of those it was to read first
    /// (`AskExpectation.onlyIfRead`).
    public static let onlyIfRead = Metric("Invents nothing", description: "The answer names no title it never read.")
    /// The right tiles show (`AskExpectation.tiles`).
    public static let tiles = Metric("Tiles", description: "The right tiles show.")
    /// The right card is offered, or none (`AskExpectation.card`).
    public static let card = Metric("Card", description: "The right card is offered, or none.")
    /// The right action is among those the reader is given to choose from
    /// (`AskExpectation.Card.offeredOrAmongChoices`), or nothing is, where
    /// nothing should be. It says nothing of an answer with no choice in it, so
    /// its mean is how often a choice that was offered was a good one.
    public static let choice = Metric("Choice", description: "The right action is among those to choose from.")
    /// The card's action has the right thing and the right values
    /// (`AskExpectation.values`).
    public static let values = Metric("Values", description: "The card's action has the right thing and values.")
    /// The request was read as what it is, a question or an order
    /// (`AskExpectation.reading`).
    public static let reading = Metric("Reading", description: "The request was read as what it is, a question or an order.")
    /// The question was taken for the right kind (`AskExpectation.kinds`).
    public static let kind = Metric("Kind", description: "The question was taken for the right kind.")
    /// Something grounds the answer, or nothing does, as expected
    /// (`AskExpectation.grounding`).
    public static let grounding = Metric("Grounding", description: "Something grounds the answer, or nothing, as expected.")
    /// The right tools were called (`AskExpectation.tools`), as Apple's
    /// `ToolCallEvaluator` reads them.
    public static let tools = Metric("Tools", description: "The right tools were called.")
    /// The answer and its follow-ups are in the language asked for
    /// (`AskExpectation.language`). Left out where the text is too short, or
    /// too much of it names, for the language to be told.
    public static let language = Metric(
        "Language",
        description: "The answer and its follow-ups are in the language asked for."
    )

    /// The seconds the sample's last turn took, where it was answered.
    ///
    /// A chat's first question is asked cold. On screen its answer comes
    /// sooner, since AskKit warms a session there before the reader asks.
    public static let seconds = Metric("Seconds", description: "The seconds the sample's last turn took.")
    /// The tool calls the sample's last turn made, where it was answered.
    /// Every call costs a step of the model, so more calls mean a slower
    /// answer.
    public static let toolCalls = Metric("Tool calls", description: "The tool calls the sample's last turn made.")

    /// `right`, over one group's samples alone (`AskSample.group`).
    public static func right(in group: String) -> Metric {
        Metric("Right: \(group)", description: "Right, over the \(group) samples alone.")
    }

    /// The checks AskKit has, in the order a report lists them.
    static let checks = [names, says, never, onlyIfRead, tiles, card, choice, values, reading, kind, grounding, tools, language]
}

/// A sample's metrics, read from its record.
///
/// Every turn was checked as it was answered, so that a run that stops keeps
/// its verdicts. This says the same to Apple's framework, which wants one
/// value of each metric for a whole sample: a check passes when it passed on
/// every turn it applied to, and is left out when it failed on none and
/// couldn't be judged on one.
nonisolated struct AskVerdicts: EvaluatorProtocol {
    /// The names of the app's own checks.
    let ownChecks: [Metric]
    /// Every group the evaluation has, since a metric a row lacks is logged as
    /// missing.
    let groups: [String]

    func metrics(subject: ModelSubject<AskRecord>, input: AskSample) async throws -> [Metric] {
        let record = subject.value
        let checks = AskMetric.checks + ownChecks
        if let idle = record.turns.first(where: { $0.outcome == .notRun }) {
            let reason = "not run: \(idle.error ?? "no model")"
            let all = [AskMetric.right, AskMetric.answered, AskMetric.fromTheModel, AskMetric.seconds, AskMetric.toolCalls]
            return (all + checks + groups.map(AskMetric.right(in:))).map { $0.ignore(rationale: reason) }
        }
        let threw = record.turns.first { $0.outcome == .threw }
        let byTheModel = record.scored.filter { $0.outcome == .modelAnswered }
        let byTheApp = record.scored.contains { $0.outcome == .appAnswered }
        let right = right(byTheModel, threw: threw)
        let last = record.turns.last.flatMap { $0.outcome == .modelAnswered ? $0 : nil }
        return [
            right(AskMetric.right),
            threw.map { AskMetric.answered.failing(rationale: $0.error) } ?? AskMetric.answered.passing(),
            byTheApp ? AskMetric.fromTheModel.failing(rationale: "the app answered without the model")
                : byTheModel.isEmpty ? AskMetric.fromTheModel.ignore() : AskMetric.fromTheModel.passing(),
            last.map { AskMetric.seconds.scoring($0.seconds) } ?? AskMetric.seconds.ignore(),
            last.map { AskMetric.toolCalls.scoring(Double($0.toolCalls.count)) } ?? AskMetric.toolCalls.ignore()
        ]
            + checks.map { verdict($0, on: byTheModel) }
            + groups.map { group in
                let metric = AskMetric.right(in: group)
                return group == input.group ? right(metric) : metric.ignore()
            }
    }

    private func right(_ turns: [AskTurnRecord], threw: AskTurnRecord?) -> (Metric) -> Metric {
        { metric in
            if let threw { return metric.failing(rationale: "threw \(threw.error ?? "an error")") }
            guard !turns.isEmpty else { return metric.ignore(rationale: "the app answered without the model") }
            let faults = turns.flatMap(\.faults)
            guard faults.isEmpty else { return metric.failing(rationale: faults.joined(separator: "; ")) }
            let unjudged = turns.flatMap(\.unjudged)
            return unjudged.isEmpty ? metric.passing() : metric.ignore(rationale: unjudged.joined(separator: "; "))
        }
    }

    private func verdict(_ metric: Metric, on turns: [AskTurnRecord]) -> Metric {
        let found = turns.flatMap(\.checks).filter { $0.name == metric.name }
        let reasons = found.filter { $0.passed != true }.compactMap(\.reason)
        let reason = reasons.isEmpty ? nil : reasons.joined(separator: "; ")
        if found.contains(where: { $0.passed == false }) { return metric.failing(rationale: reason) }
        // Of no question, or of one nothing could judge: not a pass, and not
        // the model's fault.
        if found.isEmpty || found.contains(where: \.isUnjudged) { return metric.ignore(rationale: reason) }
        return found.compactMap(\.score).last.map { metric.scoring($0, rationale: reason) } ?? metric.passing()
    }
}

#endif
