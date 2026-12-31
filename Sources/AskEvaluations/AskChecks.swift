#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import AskActions
import AskCore
import Evaluations
import Foundation
import FoundationModels

/// Holds one answer to what was expected of it.
///
/// Each check that has something to say gives one `AskTurnRecord.Check`. A
/// check with nothing to say gives none, so it counts for nothing.
nonisolated struct AskChecks {
    let turn: AskTurnRecord
    let expectation: AskExpectation

    /// The part of `expectation` that `AskEval` checks too.
    private let shape: AskAnswerShape
    /// The answer's words, without the Markdown around them.
    private let words: String

    init(_ turn: AskTurnRecord, against expectation: AskExpectation) {
        self.turn = turn
        self.expectation = expectation
        shape = expectation.shape
        words = AskAnswer<AskNoRow>(text: turn.text).plainText
    }

    /// Every check but the tools', which Apple's evaluator makes
    /// (`tools(called:returning:)`).
    ///
    /// - Parameter locale: whose phone or Mac the question was asked on
    ///   (`AskSample.locale`).
    func all(locale: Locale?) -> [AskTurnRecord.Check] {
        [
            names.map { check(AskMetric.names, $0) },
            says.map { check(AskMetric.says, $0) },
            never.map { check(AskMetric.never, $0) },
            onlyIfRead.map { check(AskMetric.onlyIfRead, $0) },
            tiles.map { check(AskMetric.tiles, $0) },
            card.map { check(AskMetric.card, $0) },
            choice.map { check(AskMetric.choice, $0) },
            values.map { check(AskMetric.values, $0) },
            reading.map { check(AskMetric.reading, $0) },
            kind.map { check(AskMetric.kind, $0) },
            grounding.map { check(AskMetric.grounding, $0) },
            language(locale: locale).map { check(AskMetric.language, $0) }
        ].compactMap(\.self)
    }

    /// Passed when there is nothing wrong.
    private func check(_ metric: Metric, _ faults: [String]) -> AskTurnRecord.Check {
        AskTurnRecord.Check(
            name: metric.name, passed: faults.isEmpty, reason: faults.isEmpty ? nil : faults.joined(separator: ", ")
        )
    }

    // MARK: - What each finds wrong, or nil where it wasn't asked

    private var names: [String]? {
        guard !expectation.names.isEmpty else { return nil }
        return expectation.names
            .filter { name in !AskWords.hold(name, in: words) && !turn.tiles.contains { AskWords.hold(name, in: $0) } }
            .map { "doesn't name \(Self.list($0.anyOf))" }
    }

    private var says: [String]? {
        guard !expectation.says.isEmpty else { return nil }
        return expectation.says.filter { !AskWords.hold($0, in: words) }
            .map { "doesn't say \(Self.list($0.anyOf))" }
    }

    private var never: [String]? {
        guard !expectation.never.isEmpty else { return nil }
        return expectation.never.compactMap { wording in
            if AskWords.hold(wording, in: words) { return "says \(wording)" }
            return turn.tiles.contains { AskWords.hold(wording, in: $0) } ? "shows \(wording)" : nil
        }
    }

    private var onlyIfRead: [String]? {
        guard !shape.onlyIfRead.isEmpty else { return nil }
        return shape.invented(in: turn.text, read: turn.rowsRead).map { "names “\($0)” and never read it" }
    }

    private var tiles: [String]? {
        let expected = expectation.tiles
        guard expected != AskExpectation.Tiles() else { return nil }
        func shows(_ title: String) -> Bool { turn.tiles.contains { AskMatching.isTitle($0, named: title) } }
        var faults: [String] = []
        let missing = expected.including.filter { !shows($0) }
        if !missing.isEmpty { faults.append("doesn't show \(Self.list(missing, "and"))") }
        if let only = expected.only {
            let strangers = turn.tiles.filter { tile in !only.contains { AskMatching.isTitle(tile, named: $0) } }
            if !strangers.isEmpty { faults.append("shows \(Self.list(strangers, "and"))") }
        }
        if !shape.allowsAsFew(as: turn.tiles.count) {
            faults.append("shows \(Self.count(turn.tiles)), at least \(expected.fewest) expected")
        }
        if let most = expected.most, !shape.allowsAsMany(as: turn.tiles.count) {
            faults.append("shows \(Self.count(turn.tiles)), at most \(most) expected")
        }
        return faults
    }

    /// Says nothing of an answer that offered no card and wasn't meant to: in
    /// an app with no cards it would pass every time, and say nothing.
    ///
    /// Nor of one that has the reader choose, where that will do: it is `choice`'s.
    private var card: [String]? {
        guard turn.choices == nil || expectation.card.choice == nil else { return nil }
        guard let isExpected = shape.offersCard, isExpected || turn.card != nil else { return nil }
        guard !shape.allows(card: turn.card?.name) else { return [] }
        let offers = turn.card.map { "offers the card \($0.name)" } ?? "offers no card"
        return [isExpected ? "\(offers), \(shape.cardName ?? "one") expected" : offers]
    }

    /// Says nothing of an answer with no choice in it, nor, where any card will
    /// do or only a card, of one that has: the card's own check does.
    private var choice: [String]? {
        guard let choices = turn.choices else { return nil }
        let offers = "offers a choice of \(Self.list(choices.map(\.action)))"
        if let expected = expectation.card.choice { return choices.contains { $0.action == expected } ? [] : ["\(offers), \(expected) expected"] }
        return expectation.card.isOffered == false ? [offers] : nil
    }

    /// Of an answer with no such card, that is all there is to say. One that has
    /// the reader choose has no values yet.
    private var values: [String]? {
        guard !expectation.values.isEmpty, turn.choices == nil || expectation.card.choice == nil else { return nil }
        guard let request = turn.card?.request else { return ["no action's card to hold them"] }
        return expectation.values.sorted { $0.key < $1.key }.compactMap { name, expected in
            let found = request.values[name]
            guard found != expected else { return nil }
            return "\(name) is \(found?.plain ?? "not given"), \(expected?.plain ?? "nothing") expected"
        }
    }

    private var reading: [String]? {
        guard let expected = expectation.reading else { return nil }
        guard turn.pick?.reading != expected else { return [] }
        return ["read as \(turn.pick?.what ?? "nothing: the domain has no actions"), \(expected.rawValue) expected"]
    }

    private var kind: [String]? {
        guard !shape.kinds.isEmpty else { return nil }
        guard !shape.allows(kind: turn.kind) else { return [] }
        return ["taken for \(turn.kind?.rawValue ?? "no kind"), \(Self.list(shape.kinds.map(\.rawValue))) expected"]
    }

    private var grounding: [String]? {
        guard let isExpected = shape.isGrounded else { return nil }
        guard !shape.allows(grounding: turn.grounding) else { return [] }
        return [isExpected ? "nothing grounds it" : "grounded by \(turn.grounding?.rawValue ?? "nothing"), nothing expected"]
    }

    /// Nil where the answer's language can't be told, or the question's, when
    /// nothing says which was expected.
    private func language(locale: Locale?) -> [String]? {
        let titles = turn.rowsRead + turn.tiles
        guard let expected = expectation.language ?? locale?.language.maximalIdentifier
            ?? AskLanguage.language(of: turn.question, leavingOut: titles) else { return nil }
        // The answer as it was written, since what it sets in bold is a name.
        let texts = [("the answer", turn.text), ("the follow-ups", turn.followUps.joined(separator: "\n"))]
        let read = texts.compactMap { part, text in
            AskLanguage.language(of: text, leavingOut: titles).map { (part, $0) }
        }
        guard !read.isEmpty else { return nil }
        return read.filter { !AskLanguage.isSame($0.1, expected) }
            .map { part, found in "\(part) in \(AskLanguage.name(found)), \(AskLanguage.name(expected)) expected" }
    }

    /// The tool calls, read by Apple's `ToolCallEvaluator`: passed when any of
    /// the calls expected matches (`tools(_:judge:)`).
    ///
    /// Apple's evaluator reads them from a transcript, so this hands it one
    /// with this turn's calls alone. A whole chat's would let a call its first
    /// question made count for its second.
    func tools(called calls: [Transcript.ToolCall], returning outputs: [Transcript.ToolOutput]) async -> AskTurnRecord.Check? {
        guard !expectation.tools.isEmpty else { return nil }
        #if os(watchOS)
        // Apple's evaluator needs a model here, and the watch has none of its
        // own. No question is ever answered there, so none is ever checked.
        return nil
        #else
        let transcript = StructuredTranscript(toolCalls: calls, toolOutputs: outputs, prompts: [turn.question])
        let evaluator = ToolCallEvaluator<ModelSample<String>>(allPass: AskMetric.tools, percentagePass: .toolsPercentagePass)
        return await Self.tools(expectation.tools) { tools in
            try await evaluator.metrics(
                subject: ModelSubject(value: turn.text, transcript: transcript),
                input: ModelSample(prompt: turn.question, expectations: tools)
            )[AskMetric.tools]
        }
        #endif
    }

    /// Passed when `judge` passes any of the calls `expected`, whatever it says
    /// of the others. With none passed, one it couldn't judge might have been:
    /// that is no verdict, neither a pass nor a fault of the model's.
    static func tools(
        _ expected: [TrajectoryExpectation], judge: (TrajectoryExpectation) async throws -> Metric?
    ) async -> AskTurnRecord.Check {
        var faults: [String] = []
        var unjudged: String?
        for tools in expected {
            do {
                let verdict = try await judge(tools)
                switch verdict?.value {
                case .passing: return AskTurnRecord.Check(name: AskMetric.tools.name, passed: true)
                case .failing: faults.append(verdict?.rationale ?? "not the calls expected")
                default: unjudged = unjudged ?? "couldn't be judged"
                }
            } catch {
                // An argument judged in words asks a model, which can fail.
                unjudged = unjudged ?? "couldn't be judged: \(AskTriage.tag(for: error))"
            }
        }
        if let unjudged { return AskTurnRecord.Check(name: AskMetric.tools.name, reason: unjudged) }
        return AskTurnRecord.Check(name: AskMetric.tools.name, passed: false, reason: faults.joined(separator: ", or "))
    }

    // MARK: - Words

    private static func list(_ items: [String], _ last: String = "or") -> String {
        let shown = items.prefix(4).map { "“\($0)”" }
        let joined = items.count > 4 ? shown + ["\(items.count - 4) more"] : shown
        guard joined.count > 1 else { return joined.first ?? "" }
        return joined.dropLast().joined(separator: ", ") + " \(last) " + (joined.last ?? "")
    }

    private static func count(_ tiles: [String]) -> String {
        switch tiles.count {
        case 0: "no tile"
        case 1: "1 tile"
        default: "\(tiles.count) tiles"
        }
    }
}

nonisolated private extension AskActionValue {
    var plain: String {
        switch self {
        case .flag(let flag): "\(flag)"
        case .number(let number): "\(number)"
        case .text(let text): "“\(text)”"
        case .list(let list): "\(list)"
        }
    }
}

#endif
