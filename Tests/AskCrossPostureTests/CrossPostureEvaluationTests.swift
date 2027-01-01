#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import AskActions
import AskCore
import AskEvaluations
import CoreGraphics
import Evaluations
import Foundation
import FoundationModels
import Synchronization
import Testing

/// AskEvaluations' public API, called as an app's tests call it: without the
/// package's posture, and with nothing internal in view (`CrossPostureTests`
/// says why the target is as it is).
@Suite(.timeLimit(.minutes(1))) struct CrossPostureEvaluationTests {
    /// Everything an app hands in, and everything a run hands back, over the
    /// README's assistant and a model that always says the same.
    @Test func anAppRunsAnEvaluationWithoutThePosture() async throws {
        let folder = URL.temporaryDirectory.appending(path: "AskKitCrossPosture-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let samples = [
            AskSample(
                "How far is 10 miles in km?", id: "miles", group: "distances", after: ["Hello."], mode: .conversation, scope: "distances",
                photos: [AskQuestionPhoto(label: "a map", reference: "map")], locale: Locale(identifier: "en_GB"), isHeldOut: false,
                expecting: AskExpectation(
                    names: ["10 miles"], says: [["16.1", "16.1 km"], AskWording("km"), AskWording(anyOf: ["ten", "10"])],
                    never: ["feet"], onlyIfRead: ["Map of Kent"], tiles: .noTiles, card: .notOffered, values: [:], kinds: [],
                    grounding: false,
                    tools: [], language: "en"
                )
            ),
            AskSample(id: "chat", group: "distances", chat: [
                "Hello.", .init("And in metres?", mode: .conversation, scope: nil, photos: [], expecting: AskExpectation(says: ["16,093"]))
            ], locale: nil, isHeldOut: true)
        ]
        let run = AskEvaluationRun(label: "cross", runs: 2, only: ["distances"], asksHeldOut: false, folder: folder)
        let made = Mutex<[String]>([])
        let written = Mutex(0)
        var evaluation = AskEvaluation("Distances", samples: samples, run: run) { sample in
            made.withLock { $0.append("\(sample.id) \(sample.run)") }
            return AssistantDomain()
        }
        let status = await MainActor.run { AskModelStatus() }
        evaluation.seam = { EvaluationSeam(status: status) }
        evaluation.lock = AskEvaluationLock(file: folder.appending(path: "one.lock"))
        evaluation.cardName = { $0.title }
        evaluation.cardPayload = { "\($0.payload.count) bytes" }
        evaluation.photo = { photo in try EvaluationSeam.pixel(photo.label) }
        evaluation.around = { _, ask in try await ask() }
        evaluation.output = { _ in written.withLock { $0 += 1 } }
        evaluation.checks = [
            AskCheck("Short") { metric, turn in
                turn.answer.text.count < 80 && turn.earlier.count == 1 && turn.record.outcome == .modelAnswered && turn.sample.id == "miles"
                    ? metric.passing() : metric.failing()
            }
        ]
        #expect(evaluation.isAskedFor && evaluation.questions.map(\.id) == ["miles"] && evaluation.name == "Distances")

        let result = try await evaluation.run(info: evaluation.info)
        #expect(result.aggregateValue(.mean(of: AskMetric.right)) == 1, "\(evaluation.report)")
        #expect(result.aggregateValue(.mean(of: AskMetric.right(in: "distances"))) == 1)
        #expect(result.aggregateValue(.mean(of: evaluation.checks[0].metric)) == 1)
        #expect(made.withLock { $0 } == ["miles 1", "miles 2"] && written.withLock { $0 } > 0)

        let report = AskEvaluationReport(folder: folder, evaluation: "Distances")
        let tally = report.tally("cross", question: "miles", heldOut: false)
        #expect(report.labels == ["cross"] && tally.right == 2 && tally.wrong + tally.threw + tally.fromTheApp + tally.notRun + tally.unjudged == 0)
        #expect(tally.passRate == 1 && tally.asked == 2 && tally.medianSeconds != nil && tally.meanToolCalls == 0)
        #expect(AskEvaluationReport(records: report.records).description == report.description)

        // A record is plain values, read off any actor and written as JSON.
        let record = try #require(report.records.first)
        let again = try JSONDecoder().decode(AskRecord.self, from: JSONEncoder().encode(record))
        let turn = try #require(again.turns.last)
        #expect(again.evaluation == "Distances" && again.label == "cross" && again.started == record.started)
        #expect(again.sample.turns.map(\.question) == ["Hello.", "How far is 10 miles in km?"])
        #expect(turn.outcome == .modelAnswered && turn.error == nil && turn.tier == .onDevice && turn.isRight && !turn.isUnjudged && !turn.isTruncated)
        #expect(turn.tiles.isEmpty && turn.rowsRead.isEmpty && turn.followUps.isEmpty && turn.toolCalls.isEmpty)
        #expect(turn.basis == nil && turn.card == nil && turn.payload == nil && turn.pick == nil)
        #expect(turn.kind == .other && turn.grounding == .nothing)
        #expect(turn.seconds > 0 && turn.secondsToFirstWord != nil && !turn.log.contains { $0.isEmpty } && turn.tierChoice != nil)
        #expect(turn.checks.first { $0.name == "Short" }?.passed == true)
        let generation = try #require(turn.generations.first)
        #expect(generation.purpose == .answer && generation.tier == .onDevice && generation.tools == ["convert_distance"])
        #expect(generation.photos == ["a map"] && generation.reply == nil && generation.error == nil)
        #expect(generation.instructions.contains("The person's locale is en_GB.") && generation.prompt.contains("How far is 10 miles in km?"))
    }

    /// A question the app's diagnostics row asks is a sample too, with what the
    /// test adds.
    @Test func aScenarioIsASampleWithoutThePosture() {
        let scenario = AskScenario(id: "lend", question: "Lend 1984 to Sam.", expectsProposal: true, expectsGrounding: true)
        let sample = AskSample(scenario, group: "loans", locale: nil, isHeldOut: false) { $0.onlyIfRead = ["1984"] }
        let expected = AskExpectation(scenario)
        #expect(expected.card == .anyOffered && expected.grounding == true && expected.onlyIfRead.isEmpty)
        #expect(sample.id == "lend" && sample.turns.map(\.expectation?.onlyIfRead) == [["1984"]])
        #expect([AskMetric.onlyIfRead, AskMetric.grounding].map(\.name) == ["Invents nothing", "Grounding"])
    }

    /// What an order is held to, and what its record has of it.
    @Test func anOrdersSampleIsReadWithoutThePosture() throws {
        let sample = AskSample("Lend 1984 to Sam.", expecting: AskExpectation(card: "lend", values: ["book": .text("b4"), "note": nil]))
        let expected = try #require(sample.turns.last?.expectation)
        #expect(expected.values == ["book": AskActionValue.text("b4"), "note": nil] && AskMetric.values.name == "Values")
        let pick = try JSONDecoder().decode(AskTurnRecord.Pick.self, from: Data(#"{"isOrder":true,"action":"lend","seconds":0.8}"#.utf8))
        #expect(pick.isOrder && pick.action == "lend" && pick.unread == nil && pick.seconds == 0.8 && !pick.isUncovered && !pick.isByTitle)
        let reading = AskExpectation(reading: .question).reading
        #expect(reading == AskExpectation.Reading.question && reading != .order && reading != .uncovered && AskMetric.reading.name == "Reading")
    }

    /// An order that may end in a choice, and what the record has of one.
    @Test func aSampleCanTakeAChoiceWithoutThePosture() throws {
        #expect(LibraryAnswers.unclear.turns.last?.expectation?.card == .offeredOrAmongChoices("hold") && AskMetric.choice.name == "Choice")
        let choice = try JSONDecoder().decode(AskTurnRecord.Choice.self, from: Data(#"{"action":"hold","title":"Hold: Dune"}"#.utf8))
        let choices: [AskTurnRecord.Choice]? = [choice]
        #expect(choices?.map(\.action) == ["hold"] && choice.title == "Hold: Dune")
        let pick = try JSONDecoder().decode(AskTurnRecord.Pick.self, from: Data(#"{"isOrder":true,"among":["hold","lend"],"seconds":3}"#.utf8))
        #expect(pick.among == ["hold", "lend"] && pick.action == nil)
    }

    private static let polite: PoliteAnswers = {
        let folder = URL.temporaryDirectory.appending(path: "AskKitCrossPosture-\(UUID().uuidString)")
        var asked = AskEvaluation(
            "Distances", samples: [AskSample("How far is 10 miles in km?", expecting: AskExpectation(says: ["km"]))],
            run: AskEvaluationRun(label: "cross", folder: folder)
        ) { _ in AssistantDomain() }
        asked.seam = { EvaluationSeam(status: await AskModelStatus()) }
        asked.lock = nil
        asked.output = { _ in }
        return PoliteAnswers(asked: asked)
    }()

    /// An app adds Apple's own evaluators, such as a model that judges, by
    /// writing an `Evaluation` around AskKit's. Its test has Apple's trait, as
    /// docs/EVALUATING.md says to write it.
    @Test(.enabled(if: polite.asked.isAskedFor), .evaluates(polite, info: polite.asked.info))
    func anAppAddsApplesEvaluatorsAroundIt() {
        let answers = Self.polite.asked
        defer { try? FileManager.default.removeItem(at: answers.run.folder) }
        let result = EvaluationContext.current.result
        #expect(result.aggregateValue(.mean(of: AskMetric.right)) == 1)
        #expect(result.aggregateValue(.mean(of: PoliteAnswers.polite)) == 0)
        #expect(result.evaluationInfo["label"] == "cross" && answers.report.tally("cross").right == 1)
    }

    /// The trait reads off any actor, and so do the run's own parts.
    @Test func theTraitAndTheRunAreReadWithoutThePosture() {
        var run = AskEvaluationRun(environment: ["ASK_EVAL": "main", "ASK_EVAL_RUNS": "3"])
        run.only = ["distances"]
        let evaluation = AskEvaluation("Distances", samples: [], run: run) { _ in AssistantDomain() }
        let trait: AskEvaluationTrait = .asks(evaluation)
        #expect(trait.comments.isEmpty && !evaluation.isAskedFor && evaluation.run.runs == 3)
        #expect(AskEvaluationRun.current.runs >= 1)
        #expect(AskEvaluationLock.shared.file.lastPathComponent == "ask-live-eval.lock")
        let tiles: [AskExpectation.Tiles] = [.exactly("A", "B"), .some(of: ["A", "B"], 1...2), .init(including: ["A"], fewest: 1, most: 4)]
        #expect(tiles.map(\.fewest) == [0, 1, 1] && AskExpectation.Card("lend") == .offered("lend"))
    }
}

/// Every answer scored by AskKit, and for manners by the app.
private struct PoliteAnswers: Evaluation {
    static let polite = Metric("Polite")
    let asked: AskEvaluation<AssistantDomain>

    var name: String { asked.name }
    var dataset: ArrayLoader<AskSample> { asked.dataset }

    func subject(from sample: AskSample) async throws -> ModelSubject<AskRecord> {
        try await asked.subject(from: sample)
    }

    var evaluators: Evaluators {
        let polite = Evaluator<AskSample> { _, subject in
            subject.value.turns.last?.text.contains("please") == true ? Self.polite.passing() : Self.polite.failing()
        }
        return asked.evaluators + [polite]
    }

    func aggregateMetrics(using aggregator: inout MetricsAggregator) {
        asked.aggregateMetrics(using: &aggregator)
        aggregator.computeMean(of: Self.polite)
    }
}

/// A seam whose model always says how far ten miles are.
private struct EvaluationSeam: AskModelSeam {
    let status: AskModelStatus

    func tierStates() async -> [AskTierState] { [AskTierState(tier: .onDevice, speaksLanguage: true)] }

    func makeSession(tier: AskTier, tools: [any Tool], instructions: String) async throws -> AskSessionBox? {
        AskSessionBox(session: EvaluationSession(), tier: tier)
    }

    func noteTransportFailure(on tier: AskTier) async {}

    func withGeneration<T: Sendable>(
        onDevice: Bool, _ body: nonisolated(nonsending) @Sendable () async throws -> T
    ) async throws -> T {
        try await body()
    }

    func refreshStatus() async {}

    static func pixel(_ label: String) throws -> CGImage {
        let context = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(alpha: .premultipliedLast)
        )
        return try #require(context?.makeImage(), "no picture for \(label)")
    }
}

private struct EvaluationSession: AskSession {
    func stream(_ request: AskGenerationRequest) -> AsyncThrowingStream<AskReplySnapshot, any Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(AskReplySnapshot(answer: "10 miles is about 16.1 km."))
            continuation.finish()
        }
    }

    func plan<Arguments: Generable & Sendable>(
        _ type: Arguments.Type, instructions: String, prompt: String
    ) async throws -> Arguments {
        throw CancellationError()
    }

    func toolCallCount() async -> Int { 0 }

    func respond<Content: Generable & Sendable>(
        _ type: Content.Type, images: [AskImageAttachment], prompt: String, temperature: Double,
        reasoningLevel: AskReasoningLevel?
    ) async throws -> Content {
        throw CancellationError()
    }
}

#endif
