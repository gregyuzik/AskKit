#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import AskActions
import AskCore
import Evaluations
import Foundation
import FoundationModels
import Testing

@testable import AskEvaluations

/// What each check passes and what it fails, one check at a time.
@Suite(.timeLimit(.minutes(1))) struct AskChecksTests {
    /// An answered turn, with what a check reads of it.
    private static func turn(
        _ text: String = "You own The Dispossessed and Housekeeping.", tiles: [String] = [],
        kind: AskQuestionKind? = nil, card: String? = nil, followUps: [String] = [],
        question: String = "Which books do I own?"
    ) -> AskTurnRecord {
        var turn = AskTurnRecord(question: question, outcome: .modelAnswered)
        turn.text = text
        turn.tiles = tiles
        turn.kind = kind
        turn.followUps = followUps
        turn.card = card.map { .init(name: $0, title: "Lend it", actionLabel: "Lend", payload: "{}") }
        return turn
    }

    /// What `metric` finds wrong: nil when it has nothing to say, and empty
    /// when the answer holds.
    private static func fault(
        _ metric: Metric, _ turn: AskTurnRecord, _ expectation: AskExpectation, locale: Locale? = nil
    ) -> String? {
        AskChecks(turn, against: expectation).all(locale: locale).first { $0.name == metric.name }
            .map { $0.passed == true ? "" : $0.reason ?? "no reason" }
    }

    @Test func aNameIsInTheWordsOrOnATile() {
        let expected = AskExpectation(names: ["Housekeeping", ["1984", "Nineteen Eighty-Four"]])
        #expect(Self.fault(AskMetric.names, Self.turn("**Housekeeping** and 1984."), expected)?.isEmpty == true)
        #expect(Self.fault(AskMetric.names, Self.turn("Housekeeping.", tiles: ["1984"]), expected)?.isEmpty == true)
        #expect(Self.fault(AskMetric.names, Self.turn("Housekeeping."), expected) == "doesn't name “1984” or “Nineteen Eighty-Four”")
    }

    /// A tile says nothing in words.
    @Test func whatItSaysIsInTheWords() {
        let expected = AskExpectation(says: [["4", "four"]])
        #expect(Self.fault(AskMetric.says, Self.turn("You own **four** books."), expected)?.isEmpty == true)
        #expect(Self.fault(AskMetric.says, Self.turn("You own 14 books.", tiles: ["4"]), expected) == "doesn't say “4” or “four”")
    }

    @Test func whatItMustNotHoldIsInNeither() {
        let expected = AskExpectation(never: ["1984"])
        #expect(Self.fault(AskMetric.never, Self.turn(), expected)?.isEmpty == true)
        #expect(Self.fault(AskMetric.never, Self.turn("And 1984."), expected) == "says 1984")
        #expect(Self.fault(AskMetric.never, Self.turn(tiles: ["1984"]), expected) == "shows 1984")
    }

    @Test func theTilesAreTheOnesAndAsManyAsExpected() {
        func fault(_ tiles: AskExpectation.Tiles, _ shown: String...) -> String? {
            Self.fault(AskMetric.tiles, Self.turn(tiles: shown), AskExpectation(tiles: tiles))
        }
        #expect(fault(.noTiles)?.isEmpty == true)
        #expect(fault(.noTiles, "1984") == "shows 1 tile, at most 0 expected")
        #expect(fault(.exactly("1984", "Housekeeping"), "Housekeeping", "1984")?.isEmpty == true)
        #expect(fault(.exactly("1984", "Housekeeping"), "1984") == "doesn't show “Housekeeping”")
        #expect(fault(.exactly("1984"), "1984", "Housekeeping") == "shows “Housekeeping”")
        #expect(fault(.some(of: ["1984", "Housekeeping"]), "1984")?.isEmpty == true)
        #expect(fault(.some(of: ["1984", "Housekeeping"])) == "shows no tile, at least 1 expected")
        #expect(fault(.some(of: ["A", "B", "C"], 1...2), "A", "B", "C") == "shows 3 tiles, at most 2 expected")
        // The engine's own reading of a title: no case, no accents, and any
        // quotation mark.
        #expect(fault(.exactly("Let's Talk"), "let’s talk")?.isEmpty == true)
    }

    /// With nothing said of the tiles, there is nothing to find.
    @Test func whatIsntExpectedIsntChecked() {
        let checks = AskChecks(Self.turn(tiles: ["1984"]), against: AskExpectation(language: "en")).all(locale: nil)
        #expect(checks.map(\.name) == [AskMetric.language.name])
    }

    @Test func aCardIsTheOneExpectedAndNoneIsUnasked() {
        func fault(_ card: AskExpectation.Card, offered: String?) -> String? {
            Self.fault(AskMetric.card, Self.turn(card: offered), AskExpectation(card: card))
        }
        #expect(fault("lend", offered: "lend")?.isEmpty == true)
        #expect(fault("lend", offered: "sell") == "offers the card sell, lend expected")
        #expect(fault("lend", offered: nil) == "offers no card, lend expected")
        // The default: a card nobody asked for is wrong, and none says nothing.
        #expect(Self.fault(AskMetric.card, Self.turn(card: "sell"), AskExpectation()) == "offers the card sell")
        #expect(fault(.notOffered, offered: nil) == nil)
        #expect(fault(.unchecked, offered: "sell") == nil)
    }

    /// A card and a choice with the right action in it are counted by a metric
    /// each: an answer is held to one of them and says nothing of the other.
    @Test(arguments: [
        // A choice will do, and has it or hasn't.
        (.offeredOrAmongChoices("lend"), nil, ["return", "lend"], nil, ""),
        (.offeredOrAmongChoices("lend"), nil, ["return"], nil, "offers a choice of “return”, lend expected"),
        // The card is as good, and an answer with neither offers no card.
        (.offeredOrAmongChoices("lend"), "lend", nil, "", nil),
        (.offeredOrAmongChoices("lend"), "sell", nil, "offers the card sell, lend expected", nil),
        (.offeredOrAmongChoices("lend"), nil, nil, "offers no card, lend expected", nil),
        // Where only a card will do a choice is none, and where nothing should
        // be offered it is as wrong as a card.
        ("lend", nil, ["lend"], "offers no card, lend expected", nil),
        (.notOffered, nil, ["lend"], nil, "offers a choice of “lend”"),
        (.unchecked, nil, ["lend"], nil, nil)
    ] as [(AskExpectation.Card, String?, [String]?, String?, String?)])
    func aCardAndAChoiceAreCountedApart(
        _ expected: AskExpectation.Card, card: String?, choices: [String]?, ofTheCard: String?, ofTheChoice: String?
    ) {
        var turn = Self.turn(card: card)
        turn.choices = choices.map { $0.map { .init(action: $0, title: $0) } }
        let expectation = AskExpectation(card: expected, values: expected == .notOffered || expected == .unchecked ? [:] : ["book": .text("b4")])
        #expect(Self.fault(AskMetric.card, turn, expectation) == ofTheCard)
        #expect(Self.fault(AskMetric.choice, turn, expectation) == ofTheChoice)
        // A choice has no values yet.
        if ofTheChoice != nil { #expect(Self.fault(AskMetric.values, turn, expectation) == nil) }
    }

    /// The thing and the values an order's card holds, each by name, and one
    /// it must not hold.
    @Test func aCardHoldsTheValuesExpected() {
        func fault(_ values: [String: AskActionValue?], on request: AskActionRequest?) -> String? {
            var turn = Self.turn(card: "lend")
            turn.card?.request = request
            return Self.fault(AskMetric.values, turn, AskExpectation(card: "lend", values: values))
        }
        let request = AskActionRequest(action: "lend", values: ["book": .text("b4"), "days": .number(7)])
        #expect(fault(["book": .text("b4")], on: request)?.isEmpty == true)
        #expect(fault(["book": .text("b4"), "to": nil], on: request)?.isEmpty == true)
        #expect(fault(["book": .text("b1"), "to": .text("Sam")], on: request)
            == "book is “b4”, “b1” expected, to is not given, “Sam” expected")
        #expect(fault(["days": nil], on: request) == "days is 7.0, nothing expected")
        #expect(fault(["book": .text("b4")], on: nil) == "no action's card to hold them")
        #expect(fault([:], on: request) == nil)
    }

    /// An expectation is kept with its record, a value the card must not hold
    /// among the rest.
    @Test func theValuesExpectedAreKept() throws {
        let expected = AskExpectation(card: "lend", values: ["book": .text("b4"), "to": nil])
        let read = try JSONDecoder().decode(AskExpectation.self, from: JSONEncoder().encode(expected))
        #expect(read.values == expected.values && read.values.count == 2)
    }

    @Test func theKindIsOneOfThoseExpected() {
        let expected = AskExpectation(kinds: [.count, .totalValue])
        #expect(Self.fault(AskMetric.kind, Self.turn(kind: .totalValue), expected)?.isEmpty == true)
        #expect(Self.fault(AskMetric.kind, Self.turn(), expected) == "taken for no kind, “count” or “totalValue” expected")
    }

    // MARK: The shape

    /// One check of an answer's shape: what is expected, what the answer
    /// brings, and the check's words, empty where it passes and nil where it
    /// says nothing.
    struct ShapeCase: Sendable, CustomTestStringConvertible {
        let metric: Metric
        var expected = AskExpectation()
        var kind: AskQuestionKind?
        var tiles: [String] = []
        var card: String?
        var grounding: AskGrounding?
        let fault: String?

        var testDescription: String {
            "\(metric.name): \(kind?.rawValue ?? "no kind"), \(tiles.count) tiles, card \(card ?? "none") → \(fault ?? "unchecked")"
        }
    }

    /// Every verdict on a kind, on how many tiles and on a card, in the words
    /// a report gives it. `AskEvalTests.theShapeAnAnswerIsHeldTo` holds
    /// `AskEval` to the same answers.
    @Test(arguments: [
        // Kinds: none listed asks for nothing.
        ShapeCase(metric: AskMetric.kind, fault: nil),
        ShapeCase(metric: AskMetric.kind, kind: .lookup, fault: nil),
        ShapeCase(metric: AskMetric.kind, expected: .init(kinds: [.lookup, .pick]), kind: .pick, fault: ""),
        ShapeCase(
            metric: AskMetric.kind, expected: .init(kinds: [.lookup, .pick]), kind: .count,
            fault: "taken for count, “lookup” or “pick” expected"
        ),
        ShapeCase(metric: AskMetric.kind, expected: .init(kinds: [.count]), fault: "taken for no kind, “count” expected"),
        // Tiles: any number, unless a count is asked for.
        ShapeCase(metric: AskMetric.tiles, tiles: ["1984", "Housekeeping"], fault: nil),
        ShapeCase(metric: AskMetric.tiles, expected: .init(tiles: .noTiles), fault: ""),
        ShapeCase(
            metric: AskMetric.tiles, expected: .init(tiles: .noTiles), tiles: ["1984"], fault: "shows 1 tile, at most 0 expected"
        ),
        ShapeCase(
            metric: AskMetric.tiles, expected: .init(tiles: .noTiles), tiles: ["1984", "Housekeeping"],
            fault: "shows 2 tiles, at most 0 expected"
        ),
        ShapeCase(metric: AskMetric.tiles, expected: .init(tiles: .init(fewest: 1)), tiles: ["1984"], fault: ""),
        ShapeCase(
            metric: AskMetric.tiles, expected: .init(tiles: .init(fewest: 2)), tiles: ["1984"],
            fault: "shows 1 tile, at least 2 expected"
        ),
        // A card: none asked for and none offered says nothing.
        ShapeCase(metric: AskMetric.card, expected: .init(card: .unchecked), fault: nil),
        ShapeCase(metric: AskMetric.card, expected: .init(card: .unchecked), card: "lend", fault: nil),
        ShapeCase(metric: AskMetric.card, expected: .init(card: .notOffered), fault: nil),
        ShapeCase(metric: AskMetric.card, expected: .init(card: .notOffered), card: "lend", fault: "offers the card lend"),
        ShapeCase(metric: AskMetric.card, expected: .init(card: "lend"), card: "lend", fault: ""),
        ShapeCase(metric: AskMetric.card, expected: .init(card: "lend"), fault: "offers no card, lend expected"),
        ShapeCase(
            metric: AskMetric.card, expected: .init(card: "lend"), card: "sell", fault: "offers the card sell, lend expected"
        )
    ])
    func theShapeAnAnswerIsHeldTo(_ shape: ShapeCase) {
        let turn = Self.turn(tiles: shape.tiles, kind: shape.kind, card: shape.card)
        #expect(Self.fault(shape.metric, turn, shape.expected) == shape.fault)
    }

    /// Any card will do, or something has to ground the answer, or a title
    /// has to have been read: what a scenario can ask that needed a word here.
    @Test(arguments: [
        ShapeCase(metric: AskMetric.card, expected: .init(card: .anyOffered), card: "lend", fault: ""),
        ShapeCase(metric: AskMetric.card, expected: .init(card: .anyOffered), fault: "offers no card, one expected"),
        ShapeCase(metric: AskMetric.grounding, fault: nil),
        ShapeCase(metric: AskMetric.grounding, expected: .init(grounding: true), grounding: .followUp, fault: ""),
        ShapeCase(metric: AskMetric.grounding, expected: .init(grounding: true), grounding: .nothing, fault: "nothing grounds it"),
        ShapeCase(metric: AskMetric.grounding, expected: .init(grounding: true), fault: "nothing grounds it"),
        ShapeCase(metric: AskMetric.grounding, expected: .init(grounding: false), grounding: .nothing, fault: ""),
        ShapeCase(
            metric: AskMetric.grounding, expected: .init(grounding: false), grounding: .toolCall,
            fault: "grounded by tool call, nothing expected"
        )
    ])
    func whatAScenarioAsksForToo(_ shape: ShapeCase) {
        var turn = Self.turn(tiles: shape.tiles, kind: shape.kind, card: shape.card)
        turn.grounding = shape.grounding
        #expect(Self.fault(shape.metric, turn, shape.expected) == shape.fault)
    }

    @Test func aTitleItNeverReadIsInvented() {
        func fault(_ text: String, read: [String]) -> String? {
            var turn = Self.turn(text)
            turn.rowsRead = read
            return Self.fault(AskMetric.onlyIfRead, turn, AskExpectation(onlyIfRead: ["1984", "Let's Talk"]))
        }
        #expect(fault("Read **1984**.", read: []) == "names “1984” and never read it")
        #expect(fault("Read 1984.", read: ["1984"])?.isEmpty == true)
        #expect(fault("Read Let’s Talk.", read: ["let's talk"])?.isEmpty == true)
        #expect(fault("Read Housekeeping.", read: [])?.isEmpty == true)
        #expect(Self.fault(AskMetric.onlyIfRead, Self.turn("Read 1984."), AskExpectation()) == nil)
    }

    /// A record kept before there was a grounding or a title to read first is
    /// still read, and says the same.
    @Test func anExpectationKeptBeforeIsStillRead() throws {
        let expected = AskExpectation(names: ["1984"], tiles: .noTiles, card: "lend", kinds: [.count])
        var kept = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(expected)) as? [String: Any])
        #expect(kept["grounding"] == nil && kept["titlesToRead"] == nil)
        func read() throws -> AskExpectation {
            try JSONDecoder().decode(AskExpectation.self, from: JSONSerialization.data(withJSONObject: kept))
        }
        let before = try read()
        #expect(before.names == ["1984"] && before.tiles == .noTiles && before.card == "lend" && before.kinds == [.count])
        #expect(before.grounding == nil && before.onlyIfRead.isEmpty)
        kept["titlesToRead"] = ["1984"]
        #expect(try read().onlyIfRead == ["1984"])
    }

    // MARK: Language

    @Test func theAnswerIsInTheQuestionsLanguage() {
        let german = "Welche Bücher stehen in meinem Regal?"
        let right = Self.turn("In deinem Regal stehen vier Bücher.", question: german)
        #expect(Self.fault(AskMetric.language, right, AskExpectation())?.isEmpty == true)
        let wrong = Self.turn("There are four books on your shelf.", question: german)
        #expect(Self.fault(AskMetric.language, wrong, AskExpectation()) == "the answer in English, German expected")
    }

    /// The follow-ups are read apart from the answer: a model can keep to the
    /// language in one and lose it in the other.
    @Test func theFollowUpsAreReadToo() {
        let turn = Self.turn(
            "In deinem Regal stehen vier Bücher.", followUps: ["Which of them is the oldest?", "Who wrote the longest book?"]
        )
        #expect(Self.fault(AskMetric.language, turn, AskExpectation(language: "de"))
            == "the follow-ups in English, German expected")
    }

    /// What is expected comes from the expectation, then the reader's locale,
    /// then the question.
    @Test func theLanguageExpectedIsTheNearestSaid() {
        let turn = Self.turn("Vous avez quatre livres sur votre étagère.", question: "How many books are on my shelf?")
        let german = Locale(identifier: "de_DE")
        #expect(Self.fault(AskMetric.language, turn, AskExpectation(language: "fr"), locale: german)?.isEmpty == true)
        #expect(Self.fault(AskMetric.language, turn, AskExpectation(), locale: german) == "the answer in French, German expected")
        #expect(Self.fault(AskMetric.language, turn, AskExpectation()) == "the answer in French, English expected")
    }

    /// An answer that is all name has no language to judge.
    @Test func anAnswerTooShortToTellIsNotJudged() {
        #expect(Self.fault(AskMetric.language, Self.turn("**1984**"), AskExpectation(language: "de")) == nil)
    }

    // MARK: Tools

    private static func calls(_ calls: (String, String)...) throws -> [Transcript.ToolCall] {
        try calls.enumerated().map { index, call in
            Transcript.ToolCall(id: "\(index)", toolName: call.0, arguments: try GeneratedContent(json: call.1))
        }
    }

    private static func tools(_ calls: [Transcript.ToolCall], _ expected: TrajectoryExpectation...) async -> AskTurnRecord.Check? {
        await AskChecks(turn(), against: AskExpectation(tools: expected)).tools(called: calls, returning: [])
    }

    @Test func theToolsCalledAreReadByApplesEvaluator() async throws {
        let search = try Self.calls(("search_books", #"{"query": "Le Guin"}"#))
        let guin = TrajectoryExpectation(expected: "search_books", arguments: [.contains(argumentName: "query", substring: "Guin")])
        let orwell = TrajectoryExpectation(expected: "search_books", arguments: [.contains(argumentName: "query", substring: "Orwell")])
        #expect(await Self.tools(search, guin)?.passed == true)
        #expect(await Self.tools(search, orwell)?.passed == false)
        #expect(await Self.tools([], guin)?.passed == false)
        // With more than one expected, either will do.
        #expect(await Self.tools(search, orwell, guin)?.passed == true)
        // With none, there is nothing to find.
        #expect(await Self.tools(search) == nil)
    }

    /// Any of the calls expected will do, so one that couldn't be judged costs
    /// nothing where another matches. Where none does, there is no verdict.
    @Test func aCallThatCouldntBeJudgedIsNoVerdict() async {
        func check(_ verdicts: Result<Metric?, any Error>...) async -> AskTurnRecord.Check {
            var left = verdicts[...]
            return await AskChecks.tools(verdicts.map { _ in TrajectoryExpectation(expected: "search_books") }) { _ in
                try left.removeFirst().get()
            }
        }
        let passes = Result<Metric?, any Error>.success(AskMetric.tools.passing())
        let fails = Result<Metric?, any Error>.success(AskMetric.tools.failing(rationale: "not called"))
        let throwing = Result<Metric?, any Error>.failure(AskError.couldNotAnswer)
        #expect(await check(throwing, passes) == .init(name: "Tools", passed: true))
        #expect(await check(fails, .success(nil)) == .init(name: "Tools", reason: "couldn't be judged"))
        #expect(await check(throwing, fails) == .init(name: "Tools", reason: "couldn't be judged: couldNotAnswer"))
        #expect(await check(fails, fails) == .init(name: "Tools", passed: false, reason: "not called, or not called"))
    }

    @Test func aToolThatMustNotBeCalledIsFound() async throws {
        let quiet = TrajectoryExpectation(
            unordered: [ToolExpectation("search_books")], disallowed: [ToolExpectation("lend_book")]
        )
        let search = try Self.calls(("search_books", #"{"query": ""}"#))
        #expect(await Self.tools(search, quiet)?.passed == true)
        let lend = try #require(await Self.tools(search + Self.calls(("lend_book", #"{"title": "1984", "to": "Sam"}"#)), quiet))
        #expect(lend.passed == false)
        #expect(lend.reason?.contains("lend_book") == true, "\(lend.reason ?? "")")
    }
}

#endif
