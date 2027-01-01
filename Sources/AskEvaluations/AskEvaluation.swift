#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import AskActions
public import AskCore
public import CoreGraphics
import Darwin
public import Evaluations
public import Foundation
import FoundationModels
import ImageIO
import Synchronization
import Testing

/// Asks an app's own questions of the real engine, and scores the answers,
/// with Apple's Evaluations framework.
///
///     let answers = AskEvaluation("Library answers", samples: [
///         AskSample("How many books do I own?", expecting: AskExpectation(says: [["4", "four"]]))
///     ]) { _ in LibraryDomain() }
///
///     @Test(.asks(answers)) func theLibraryIsAnswered() {
///         let result = EvaluationContext.current.result
///         #expect(result.aggregateValue(.mean(of: AskMetric.right)) >= 0.8)
///     }
///
/// It is an `Evaluation` like any other: the dataset, the evaluators, the
/// aggregates, the run's labels and the saved result are Apple's. What AskKit
/// adds is the subject, one sample put through the app's `AskDomain` and an
/// `AskEngine`; what an answer's shape is held to (`AskExpectation`); and a
/// report that compares runs (`AskEvaluationReport`). `docs/EVALUATING.md`
/// says how to use it.
///
/// **It measures the on-device model.** Private Cloud Compute refuses a
/// process that isn't an app, a test's among them. To ask it questions, run
/// AskCore's `AskEval` inside the app.
nonisolated public struct AskEvaluation<Domain: AskDomain>: Evaluation {
    /// What the results and the report call it.
    public let name: String
    /// Every sample, those this run doesn't ask among them (`dataset`).
    public let samples: [AskSample]
    /// The label, how often each question is asked, and which ones.
    public let run: AskEvaluationRun

    // MARK: What the app hands in, beside its domain and its samples

    /// Checks of the app's own, made on every scored turn.
    public var checks: [AskCheck<Domain.Row>] = []

    /// What to call a confirmation card, for `AskExpectation.card` and the
    /// report. Its action's id for one of an `AskActionList`'s, and otherwise
    /// the card's `AskProposalKind` unless you say otherwise, which can't tell
    /// two kinds of card apart that a payload does.
    public var cardName: @Sendable (AskProposal) -> String = { $0.payload(as: AskActionRequest.self)?.action ?? $0.kind.rawValue }

    /// What confirming a card would do, as text, for the record. The payload's
    /// JSON unless you say otherwise.
    public var cardPayload: @Sendable (AskProposal) -> String = { AskEvaluation.text(of: $0.payload) }

    /// The picture behind a photo a sample sends. Reads the file at the
    /// photo's `reference` unless you say otherwise.
    public var photo: @Sendable (AskQuestionPhoto) async throws -> CGImage = { try await AskEvaluation.file(behind: $0) }

    /// The seam to the model. AskKit's own, with Private Cloud Compute left
    /// out, unless you say otherwise: hand in the app's to measure another
    /// model, or a scripted one to test the evaluation itself.
    ///
    /// Make the seam once, and hand the same one back every time.
    public var seam: @Sendable () async -> any AskModelSeam = { await AskOnDeviceSeam.shared }

    /// Runs around each sample: around the domain being made, and every one of
    /// its turns. Call what you are handed once.
    ///
    /// For what a sample needs in place before it and put away after it, such
    /// as a task-local value the app's tools read, or a folder to delete. A
    /// sample waits for the `lock` inside it.
    public var around: @Sendable (AskSample, @Sendable () async throws -> Void) async throws -> Void = { _, ask in
        try await ask()
    }

    /// The lock the samples are asked under, so that no two processes on the
    /// Mac ask the on-device model at once. Nil for a seam that doesn't ask it.
    ///
    /// The trait `.asks(_:)` lets others in once a minute, between two samples.
    /// With Apple's own trait or `run(info:)` the lock is given back after
    /// every sample.
    public var lock: AskEvaluationLock? = .shared

    /// Where each turn is written as it ends: what was asked, the tool calls,
    /// the answer, and what was wrong with it. Standard output unless you say
    /// otherwise.
    public var output: @Sendable (String) -> Void = { AskEvaluation.write($0) }

    /// What a turn's deadline and an order's forms are counted on. A test's
    /// stands still, so neither passes on a busy machine.
    var clock: AskClock = .continuous

    private let makeDomain: @Sendable (AskSample) async throws -> Domain
    private let ledger = AskLedger()
    private let turns = AskLockTurns()

    /// An evaluation of the answers one domain gives.
    ///
    /// - Parameters:
    ///   - name: what the results and the report call it.
    ///   - samples: the questions, and what a right answer to each is.
    ///   - run: the label, how often each question is asked, and which ones.
    ///   - domain: makes the domain a sample is asked of. Called once for each
    ///     asking, so give each one fresh data, with the date fixed where the
    ///     app's answers depend on it: an answer to "what did I add this
    ///     month?" is only right on one day. Apple's framework puts one
    ///     sample after another ("An evaluation is a loop", in "Evaluating
    ///     language model responses"), so one sample's domain is made and
    ///     asked before the next one's is made. It is called under the
    ///     `lock`, so no other process that takes the lock has one open
    ///     either.
    public init(
        _ name: String,
        samples: [AskSample],
        run: AskEvaluationRun = .current,
        domain: @escaping @Sendable (AskSample) async throws -> Domain
    ) {
        self.name = name
        self.samples = samples
        self.run = run
        makeDomain = domain
    }

    /// The samples this run asks, once each.
    public var questions: [AskSample] {
        samples.filter(run.asks)
    }

    /// Whether a run was asked for, and has a question of this evaluation's to
    /// ask. The trait `.asks(_:)` skips the test without one.
    public var isAskedFor: Bool { whyNotAsked == nil }

    /// What the skipped test says, or nil when it isn't skipped.
    var whyNotAsked: String? {
        if run.label == nil { return "set ASK_EVAL to a label to run it" }
        return questions.isEmpty ? "the run asks none of its questions (ASK_EVAL_ONLY, ASK_EVAL_HELD_OUT)" : nil
    }

    /// What a saved result says of the run. The trait `.asks(_:)` hands it to
    /// Apple's framework; with Apple's own trait or `run(info:)`, hand it in.
    ///
    /// Apple's "Designing effective evaluations" asks for the model, the
    /// dataset's version and the prompt's version. The label stands for the
    /// last two, and the system's version for the model, which comes with it.
    public var info: [String: String] {
        [
            "label": run.name,
            "system": ProcessInfo.processInfo.operatingSystemVersionString,
            "questions": run.asksHeldOut ? "held out" : "in tuning"
        ]
    }

    /// What every run kept in this run's folder found, label by label: this
    /// one so far, and the ones before it.
    public var report: AskEvaluationReport { AskEvaluationReport(folder: run.folder, evaluation: name) }

    // MARK: - Evaluation

    /// Every question once, then every question again, for as many runs as
    /// were asked for. A run that stops half-way has then asked each of them
    /// about as often.
    public var dataset: ArrayLoader<AskSample> {
        ArrayLoader(samples: (1...run.runs).flatMap { number in
            questions.map { sample in
                var sample = sample
                sample.run = number
                return sample
            }
        })
    }

    /// Puts one sample through the engine, and checks each answer.
    ///
    /// A turn that fails is part of the record, so it doesn't throw. It throws
    /// when the sample says nothing about the model: the task was cancelled,
    /// the domain or a photo couldn't be made, or the run was stopped.
    public func subject(from sample: AskSample) async throws -> ModelSubject<AskRecord> {
        try Task.checkCancellation()
        if ledger.isFirst(.begins) { announce() }
        try throwIfStopped()

        let asked = Mutex<(turns: [AskTurnRecord], transcript: StructuredTranscript)?>(nil)
        do {
            try await around(sample) {
                let found = try await ask(sample)
                asked.withLock { $0 = found }
            }
        } catch let error where !(error is CancellationError || error is AskEvaluationStopped) {
            // Apple's framework would log it and go on without the sample.
            Issue.record(error, "\(name): “\(sample.id)” couldn't be asked")
            throw error
        }
        guard let (turns, transcript) = asked.withLock(\.self) else {
            throw AskEvaluationStopped(reason: "`around` returned before the sample was asked")
        }

        let record = AskRecord(evaluation: name, label: run.name, started: ledger.started, sample: sample, turns: turns)
        await keep(record)
        try stopIfNothingCanServe(record)
        return ModelSubject(value: record, transcript: transcript)
    }

    /// AskKit's checks and the app's own, as Apple's metrics (`AskMetric`).
    public var evaluators: Evaluators {
        AskVerdicts(ownChecks: checks.map(\.metric), groups: groups)
    }

    /// The pass rate of every check, the median seconds and the mean tool
    /// calls.
    public func aggregateMetrics(using aggregator: inout MetricsAggregator) {
        aggregator.computeMean(of: AskMetric.right)
        aggregator.computeMean(of: AskMetric.answered)
        aggregator.computeMean(of: AskMetric.fromTheModel)
        aggregator.computeMedian(of: AskMetric.seconds)
        aggregator.computeMean(of: AskMetric.toolCalls)
        aggregator.group("Checks") { group in
            for metric in AskMetric.checks + checks.map(\.metric) { group.computeMean(of: metric) }
        }
        if !groups.isEmpty {
            aggregator.group("Groups") { group in
                for name in groups { group.computeMean(of: AskMetric.right(in: name)) }
            }
        }
    }

    private var groups: [String] { questions.compactMap(\.group).unique }

    // MARK: - Asking

    private func ask(_ sample: AskSample) async throws -> (turns: [AskTurnRecord], transcript: StructuredTranscript) {
        var photos: [[AskImageAttachment]] = []
        for turn in sample.turns {
            var attached: [AskImageAttachment] = []
            for photo in turn.photos { attached.append(AskImageAttachment(label: photo.label, image: try await self.photo(photo))) }
            photos.append(attached)
        }
        guard let lock else { return try await ask(sample, photos: photos) }
        return try await turns.withLock(lock) {
            guard ledger.isFirst(.waits) else { return }
            output("\(name): waiting, since another evaluation has the on-device model (\(lock.file.path(percentEncoded: false))). "
                + "If `lockf` started this one on that file, it is waiting for itself: start it without `lockf`.")
        } _: {
            // Apple's framework puts one sample after another, and another
            // caller may not: one can have stopped the run while this waited.
            try throwIfStopped()
            return try await ask(sample, photos: photos)
        }
    }

    private func throwIfStopped() throws {
        if let reason = ledger.stopped { throw AskEvaluationStopped(reason: reason) }
    }

    /// The engine a sample is asked on.
    ///
    /// The one place an evaluation makes it. The public initializer gives a
    /// turn the domain's own `turnDeadline`; give a run a longer one by
    /// setting it on the domain you make for a sample.
    private func makeEngine(
        domain: Domain, seam: any AskModelSeam, recorder: AskTurnRecorder, locale: Locale?
    ) -> AskEngine<Domain> {
        AskEngine(
            domain: domain, seam: AskRecordingSeam(base: seam, recorder: recorder, locale: locale), log: recorder,
            clock: clock, locale: locale
        )
    }

    /// Puts the sample through a domain and an engine of its own. Under the
    /// lock where there is one, the domain's making included: an app's domain
    /// can open a library that isn't safe to open twice at once.
    private func ask(
        _ sample: AskSample, photos: [[AskImageAttachment]]
    ) async throws -> (turns: [AskTurnRecord], transcript: StructuredTranscript) {
        let seam = await self.seam()
        // As AskUI's screen does as it comes up. Until then the status says
        // that nothing can serve, and an app's domain that reads it would
        // answer by itself.
        await seam.refreshStatus()
        let domain = try await makeDomain(sample)
        let recorder = AskTurnRecorder()
        let engine = makeEngine(domain: domain, seam: seam, recorder: recorder, locale: sample.locale)
        // As AskUI's screen does before a reader can ask anything: an app's
        // tools can know from it what there is to search.
        _ = await domain.overview()
        // A turn's end starts warming a session for the next question, which
        // would run on into the next sample.
        defer { await engine.reset() }

        var turns: [AskTurnRecord] = []
        var answered: [AskAnsweredTurn<Domain.Row>] = []
        var transcript = StructuredTranscript()
        for (turn, images) in zip(sample.turns, photos) {
            let asked = await ask(turn, images: images, of: engine)
            try Task.checkCancellation()
            let notes = await recorder.take()
            var record = takenDown(turn, asked, notes)
            try failIfAToolIsMissing(notes, sample)
            transcript = Self.transcript(of: record, notes)
            if let answer = asked.answer {
                if let expectation = turn.expectation {
                    let checks = AskChecks(record, against: expectation)
                    record.checks = checks.all(locale: sample.locale)
                    if let tools = await checks.tools(called: notes.calls, returning: notes.outputs) { record.checks.append(tools) }
                    let read = AskAnsweredTurn(sample: sample, record: record, answer: answer, earlier: answered)
                    for check in self.checks {
                        if let found = await check.found(on: read) { record.checks.append(found) }
                    }
                }
                answered.append(AskAnsweredTurn(sample: sample, record: record, answer: answer, earlier: answered))
            }
            turns.append(record)
            // What follows was written to follow an answer, and there is none.
            if asked.answer == nil { break }
        }
        return (turns, transcript)
    }

    /// How a turn ended, before it is written down.
    private struct Asked {
        var answer: AskAnswer<Domain.Row>?
        var tier: AskTier?
        var rowsRead: [Domain.Row] = []
        var further: AskFurtherChanges?
        var error: (any Error)?
        var duration: Duration = .zero
    }

    private func ask(_ turn: AskSample.Turn, images: [AskImageAttachment], of engine: AskEngine<Domain>) async -> Asked {
        var asked = Asked()
        let started = ContinuousClock.now
        do {
            for try await event in engine.ask(turn.question, mode: turn.mode, images: images, scope: turn.scope) {
                switch event {
                case .tier(let tier): asked.tier = tier
                case .restarted(let tier):
                    asked.tier = tier
                    // The rows go with the attempt that read them, as they do
                    // on screen (`AskTurnEvent.restarted`).
                    asked.rowsRead = []
                case .rowsRead(let rows): asked.rowsRead = rows
                case .answer(let answer): asked.answer = answer
                case .furtherChanges(let further): asked.further = further
                default: break
                }
            }
        } catch {
            asked.error = error
        }
        asked.duration = started.duration(to: .now)
        return asked
    }

    private func takenDown(_ turn: AskSample.Turn, _ asked: Asked, _ notes: AskTurnRecorder.Notes) -> AskTurnRecord {
        var record = AskTurnRecord(question: turn.question, outcome: .threw)
        record.generations = notes.generations
        record.log = notes.log
        record.tierChoice = notes.tierChoice
        record.pick = notes.pick.map(AskTurnRecord.Pick.init)
        record.seconds = asked.duration / .seconds(1)
        record.secondsToFirstWord = notes.stats?.timeToFirstWord.map { $0 / .seconds(1) }
        record.tier = asked.tier
        record.rowsRead = asked.rowsRead.map(\.displayTitle)
        record.further = asked.further.map { $0.next + $0.leftOut }
        guard let answer = asked.answer else {
            (record.outcome, record.error) = Self.ending(asked.error)
            return record
        }
        // An answer no model was asked for is the app's own.
        record.outcome = notes.generations.isEmpty ? .appAnswered : .modelAnswered
        record.text = answer.text
        record.kind = answer.questionKind
        record.tiles = answer.tiles.map(\.displayTitle)
        record.rowsRead = answer.matches.map(\.displayTitle)
        record.basis = answer.basis
        record.followUps = answer.followUps
        record.payload = answer.payload.map(Self.text(of:))
        record.grounding = answer.grounding
        record.isTruncated = answer.isTruncated
        record.choices = answer.choices.map { $0.map { AskTurnRecord.Choice(action: $0.action, title: $0.title) } }
        record.card = answer.proposal.map { proposal in
            AskTurnRecord.Card(
                name: cardName(proposal), title: proposal.title, detail: proposal.detail,
                actionLabel: proposal.actionLabel, payload: cardPayload(proposal),
                request: proposal.payload(as: AskActionRequest.self)
            )
        }
        return record
    }

    /// Why a turn has no answer: no model could take the question, or the turn
    /// failed.
    private static func ending(_ error: (any Error)?) -> (AskTurnRecord.Outcome, String) {
        switch error as? AskError {
        case .modelUnavailable(let why): (.notRun, why.rawValue)
        case .quotaReached: (.notRun, "quotaReached")
        case .model(let tag): (.threw, tag)
        case let error?: (.threw, String(describing: error))
        case nil: (.threw, error.map { AskTriage.tag(for: $0) } ?? "no answer")
        }
    }

    /// A turn as Apple's results show it.
    private static func transcript(of record: AskTurnRecord, _ notes: AskTurnRecorder.Notes) -> StructuredTranscript {
        StructuredTranscript(
            toolCalls: notes.calls, toolOutputs: notes.outputs,
            instructionText: record.generations.last?.instructions ?? "",
            prompts: record.generations.map(\.prompt),
            responses: record.text.isEmpty ? [] : [
                Transcript.Response(assetIDs: [], segments: [.text(Transcript.TextSegment(content: record.text))])
            ]
        )
    }

    // MARK: - What stops a run

    /// Fails the test, and asks nothing more, when the engine says that the
    /// instructions name a tool the session wasn't given. The model calls it,
    /// and spends the turn failing, so every number after that would measure
    /// the mistake.
    private func failIfAToolIsMissing(_ notes: AskTurnRecorder.Notes, _ sample: AskSample) throws {
        guard let line = notes.missingTool else { return }
        let reason = "“\(sample.id)” stopped the run: \(line)"
        ledger.stop(reason)
        Issue.record("\(name): \(reason)")
        throw AskEvaluationStopped(reason: reason)
    }

    /// Cancels the test when no model can serve, so it reads as not run.
    /// Going on would only find the same for every question.
    ///
    /// A sample in a language the model doesn't write says nothing about the
    /// next, so that one is recorded as not run and the rest are asked.
    private func stopIfNothingCanServe(_ record: AskRecord) throws {
        guard let idle = record.turns.last, idle.outcome == .notRun else { return }
        if record.sample.locale != nil, idle.error == AskUnavailability.languageNotSupported.rawValue { return }
        let reason = "not run, no model can serve: \(idle.error ?? "unknown")"
        ledger.stop(reason)
        if Test.current != nil { try Test.cancel("\(name): \(reason)") }
    }

    // MARK: - What is written down

    /// Said once, before the first question.
    private func announce() {
        let questions = self.questions
        output("\n\(name), “\(run.name)”: \(questions.count) \(questions.count == 1 ? "question" : "questions")"
            + (run.runs > 1 ? ", \(run.runs) times each" : "") + ". Kept in \(run.folder.path(percentEncoded: false))")
        let ids = questions.map(\.id)
        let repeated = ids.filter { id in ids.count { $0 == id } > 1 }.unique
        if !repeated.isEmpty {
            // Their answers would be counted as one question's.
            let reason = "more than one sample is called \(repeated.map { "“\($0)”" }.joined(separator: ", "))"
            ledger.stop(reason)
            Issue.record("\(name): \(reason)")
        }
    }

    /// A test's trait starts a run. `end()` is always called after it.
    func begin() { turns.begin() }

    /// The questions are all in, or the run failed: others can have the lock.
    func end() { turns.end() }

    /// Writes the report out once every question is in. False when the run was
    /// stopped, and its numbers say nothing.
    func finish() -> Bool {
        output("\n\(report)\n")
        return ledger.stopped == nil
    }

    private func keep(_ record: AskRecord) async {
        do {
            try await ledger.keep(record, in: run.folder)
        } catch {
            Issue.record(error, "\(name): the record of “\(record.sample.id)” couldn't be kept in \(run.folder.path(percentEncoded: false))")
        }
        output("\n[\(name), \(ledger.kept) of \(questions.count * run.runs)] \(record.lines.joined(separator: "\n"))")
    }

    /// Prints `text` now. `swift test` reads a test's output through a pipe,
    /// and into a pipe a print waits for a full buffer: a run would say
    /// nothing for minutes, not even that it is waiting its turn.
    private static func write(_ text: String) {
        print(text)
        // Nil flushes every stream, standard output among them.
        fflush(nil)
    }

    /// A payload as text: its JSON, or how long it is when it isn't any.
    ///
    /// The keys are sorted. An encoder writes them in no fixed order, so the
    /// same payload would read differently from one turn to the next.
    private static func text(of payload: Data) -> String {
        let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]
        let content = try? JSONSerialization.jsonObject(with: payload, options: .fragmentsAllowed)
        let sorted = content.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: options) }
        return String(data: sorted ?? payload, encoding: .utf8) ?? "\(payload.count) bytes"
    }

    /// The picture in the file a photo refers to, turned the way up it was
    /// taken.
    @concurrent private static func file(behind photo: AskQuestionPhoto) async throws -> CGImage {
        guard let path = photo.reference else { throw CocoaError(.fileNoSuchFile) }
        let file = URL(filePath: path)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4_096
        ]
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: path])
        }
        return image
    }
}

/// The run asks nothing more. Thrown to Apple's framework, which counts the
/// sample as one that gave no answer.
nonisolated struct AskEvaluationStopped: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

/// AskKit's seam to the on-device model, one for the process, as
/// `AppleModelSeam` asks for.
nonisolated enum AskOnDeviceSeam {
    #if os(watchOS)
    /// The watch has no on-device model, and no seam of AskKit's to one.
    static var shared: any AskModelSeam {
        get async { AskNoModelSeam(status: await AskModelStatus()) }
    }
    #else
    @MainActor static let shared: any AskModelSeam = AppleModelSeam.make(privateCloudCompute: .undeclared)
    #endif
}

#endif
