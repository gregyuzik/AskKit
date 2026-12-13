// docs/EVALUATING.md shows this file's code word for word, and
// scripts/check-readme-sample.py fails when its copy differs, so the two change
// together.
//
// Every test here asks the model on this Mac, so none runs unless a run is
// asked for:
//
//     ASK_EVAL=main ASK_EVAL_RUNS=5 swift test --filter LibraryAnswers
#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import AskCore
import AskEvaluations
import Evaluations
import Foundation
import Testing

/// The README's library, asked what its readers ask.
@Suite(.serialized) struct LibraryAnswers {
    static let answers = AskEvaluation("Library answers", samples: [
        AskSample("How many books do I own?", expecting: AskExpectation(says: [["4", "four"]], tiles: .noTiles)),
        AskSample("Which of my books is by Ursula K. Le Guin?", expecting: AskExpectation(names: ["The Dispossessed"]))
    ]) { _ in LibraryDomain() }

    @Test(.asks(answers)) func theLibraryIsAnswered() {
        let result = EvaluationContext.current.result
        #expect(result.aggregateValue(.mean(of: AskMetric.right)) >= 0.8)
    }
}

/// The same library, asked every way a question can be asked.
extension LibraryAnswers {
    static let search = TrajectoryExpectation(expected: "search_books")

    static let samples = [
        // A chat's first question, as a reader types it.
        AskSample(
            "Who wrote Housekeeping?", group: "facts",
            expecting: AskExpectation(says: ["Robinson"], never: ["Le Guin", "Orwell"], tools: [search])
        ),
        // A follow-up, after the questions before it.
        AskSample(
            "Who wrote it?", group: "follow-ups", after: ["Do I own A Pattern Language?"],
            expecting: AskExpectation(says: ["Alexander"])
        ),
        // On its own, as a Siri intent asks one.
        AskSample(
            "Is 1984 on my shelf?", group: "facts", mode: .standalone,
            expecting: AskExpectation(names: ["1984"], tools: [search])
        ),
        // Nothing to find: the answer says so, and shows nothing.
        AskSample(
            "Do I own anything by Toni Morrison?", group: "misses",
            expecting: AskExpectation(says: [["no", "not", "don't", "doesn't", "none"]], tiles: .noTiles)
        ),
        // A reader whose Mac is in German.
        AskSample(
            "Welche meiner Bücher sind von Ursula K. Le Guin?", group: "languages", locale: Locale(identifier: "de_DE"),
            expecting: AskExpectation(names: ["The Dispossessed"])
        ),
        // Kept out while the wording is being changed.
        AskSample(
            "Which book of mine did George Orwell write?", group: "facts", isHeldOut: true,
            expecting: AskExpectation(names: ["1984"])
        )
    ]

    static let everyWay: AskEvaluation<LibraryDomain> = {
        var evaluation = AskEvaluation("Library, every way", samples: samples) { _ in LibraryDomain() }
        evaluation.checks = [
            // A check of the app's own, with the app's own rows.
            AskCheck("Shows only what it names") { metric, turn in
                guard !turn.answer.tiles.isEmpty else { return metric.ignore() }
                let unnamed = turn.answer.tiles.filter { !turn.answer.plainText.localizedStandardContains($0.title) }
                return unnamed.isEmpty
                    ? metric.passing()
                    : metric.failing(rationale: "says nothing of \(unnamed.map(\.title).joined(separator: ", "))")
            }
        ]
        return evaluation
    }()

    @Test(.asks(everyWay)) func everyWayToAskIsAnswered() {
        let result = EvaluationContext.current.result
        #expect(result.aggregateValue(.mean(of: AskMetric.answered)) >= 0.8)
        #expect(result.aggregateValue(.median(of: AskMetric.seconds)) < 10)
    }
}

#endif
