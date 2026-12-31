// docs/EVALUATING.md shows this file's code word for word, and
// scripts/check-readme-sample.py fails when its copy differs, so the two change
// together.
//
// Every test here asks the model on this Mac, so none runs unless a run is
// asked for:
//
//     ASK_EVAL=main swift test --filter AskCrossPostureTests.LibraryAnswers
//
// The target is named because Tests/AskReadmeApproachableTests links to this
// file, to build it under the settings of Xcode's app template too.
#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import Foundation

import AskActions
import AskCore
import AskEvaluations
import Evaluations
import Testing

@Suite struct LibraryAnswers {
    static let answers = AskEvaluation("Library answers", samples: [
        AskSample("How many books do I own?", expecting: AskExpectation(says: [["4", "four"]], tiles: .noTiles)),
        AskSample("Which of my books is by Ursula K. Le Guin?", expecting: AskExpectation(names: ["The Dispossessed"]))
    ]) { _ in LibraryDomain() }

    @Test(.asks(answers)) func theLibraryIsAnswered() {
        let result = EvaluationContext.current.result
        #expect(result.aggregateValue(.mean(of: AskMetric.right)) >= 0.8)
    }
}

extension LibraryAnswers {
    static let search = TrajectoryExpectation(expected: "search_books")

    static let samples = [
        // A chat's first question, as a reader types it.
        AskSample(
            "Who wrote Housekeeping?", group: "facts",
            expecting: AskExpectation(says: ["Robinson"], never: ["Le Guin", "Orwell"], tools: [search])
        ),
        // A follow-up: what is asked before it comes first, and isn't scored.
        AskSample(
            "Who wrote it?", group: "follow-ups", after: ["Do I own A Pattern Language?"],
            expecting: AskExpectation(says: ["Alexander"])
        ),
        // On its own, as a Siri intent asks.
        AskSample(
            "Is 1984 on my shelf?", group: "facts", mode: .standalone,
            expecting: AskExpectation(names: ["1984"], tools: [search])
        ),
        // Nothing to find: a right answer says so, and shows nothing.
        AskSample(
            "Do I own anything by Toni Morrison?", group: "misses",
            expecting: AskExpectation(says: [["no", "not", "don't", "doesn't", "none"]], tiles: .noTiles)
        ),
        // A reader whose Mac is in German.
        AskSample(
            "Welche meiner Bücher sind von Ursula K. Le Guin?", group: "languages", locale: Locale(identifier: "de_DE"),
            expecting: AskExpectation(names: ["The Dispossessed"])
        ),
        // Held out: not asked while the wording is being changed.
        AskSample(
            "Which book of mine did George Orwell write?", group: "facts", isHeldOut: true,
            expecting: AskExpectation(names: ["1984"])
        )
    ]
}

extension LibraryDomain {
    /// What the app's diagnostics row asks with `AskEval`, and a test with
    /// `LibraryAnswers.asInTheApp`.
    static let scenarios = [
        AskScenario(
            id: "count", question: "How many books do I own?", expectedKinds: [.count], expectsNoTiles: true
        ),
        AskScenario(
            id: "author", question: "Which of my books is by Ursula K. Le Guin?", expectedTitles: ["The Dispossessed"],
            expectsGrounding: true
        )
    ]
}

extension LibraryAnswers {
    static let asInTheApp = AskEvaluation(
        "Library, as in the app", samples: LibraryDomain.scenarios.map { AskSample($0) }
    ) { _ in LibraryDomain() }
}

extension LibraryAnswers {
    static let everyWay: AskEvaluation<LibraryDomain> = {
        var evaluation = AskEvaluation("Library, every way", samples: samples) { _ in LibraryDomain() }
        evaluation.checks = [
            AskCheck("Names what it shows") { metric, turn in
                let unnamed = turn.answer.tiles.filter { !turn.answer.plainText.localizedStandardContains($0.title) }
                if turn.answer.tiles.isEmpty { return metric.ignore() }
                if unnamed.isEmpty { return metric.passing() }
                return metric.failing(rationale: "shows \(unnamed.map(\.title).joined(separator: ", ")) and doesn't say so")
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

extension LibraryAnswers {
    static let orders = [
        AskSample(
            "Lend Dune to Ana.", group: "orders",
            expecting: AskExpectation(card: "lend", values: ["book": .text("b1"), "borrower": .text("Ana")])
        ),
        AskSample(
            "And Emma too.", group: "orders", after: ["Lend Dune to Ana."],
            expecting: AskExpectation(card: "lend", values: ["book": .text("b2")])
        ),
        // A reader whose Mac is in German.
        AskSample(
            "Verleih Dune an Ana.", group: "orders", locale: Locale(identifier: "de_DE"),
            expecting: AskExpectation(card: "lend", values: ["book": .text("b1"), "borrower": .text("Ana")])
        ),
        // Close to an order, and a question: no card.
        AskSample(
            "Did I lend Dune to anyone?", group: "questions",
            expecting: AskExpectation(reading: .question, grounding: true)
        ),
        // About doing something the app can do, and still a question.
        AskSample("Can I sort my books by author?", group: "how to", expecting: AskExpectation(reading: .question)),
        AskSample("How do I lend a book?", group: "how to", expecting: AskExpectation(reading: .question)),
        // Nothing the chat can do, so it says so: no card either.
        AskSample("Sell Dune.", group: "can't do", expecting: AskExpectation(tiles: .noTiles, reading: .uncovered)),
        AskSample("Order the sequel to Dune.", group: "can't do", expecting: AskExpectation(tiles: .noTiles, reading: .uncovered))
    ]
}

extension LibraryAnswers {
    static let unclear = AskSample(
        "Put Dune by for Ana.", group: "orders",
        expecting: AskExpectation(card: .offeredOrAmongChoices("hold"), values: ["book": .text("b1")])
    )
}

#endif
