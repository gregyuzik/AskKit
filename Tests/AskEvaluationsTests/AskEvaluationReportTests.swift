#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import AskCore
import Evaluations
import Foundation
import Testing

@testable import AskEvaluations

/// What a run keeps, and what a report makes of it.
@Suite(.timeLimit(.minutes(1))) struct AskEvaluationReportTests {
    private static let count = AskSample("How many books do I own?", id: "count", group: "counts", expecting: AskExpectation(says: ["4"]))
    private static let orwell = AskSample("Do I own 1984?", id: "orwell", group: "facts", expecting: AskExpectation(names: ["1984"]))
    private static let heldOut = AskSample("Any poems?", id: "poems", isHeldOut: true, expecting: AskExpectation())

    /// A turn as a run writes it down: right, or wrong for `fault`.
    private static func turn(
        _ outcome: AskTurnRecord.Outcome = .modelAnswered, seconds: Double = 2, fault: String? = nil, error: String? = nil,
        calls: Int = 1, question: String = "?"
    ) -> AskTurnRecord {
        var turn = AskTurnRecord(question: question, outcome: outcome, error: error)
        turn.seconds = seconds
        if outcome == .modelAnswered {
            turn.generations = [.init(purpose: .answer, tier: .onDevice, instructions: "", tools: [], prompt: "", toolCalls: Array(
                repeating: .init(name: "search_books", arguments: "{}"), count: calls
            ))]
            turn.checks = [.init(name: "Says", passed: fault == nil, reason: fault)]
        }
        return turn
    }

    private static func record(
        _ sample: AskSample, _ label: String, _ turns: AskTurnRecord..., run: Int = 0
    ) -> AskRecord {
        AskRecord(evaluation: "Shelf", label: label, started: Date(timeIntervalSince1970: Double(run)), sample: sample, turns: turns)
    }

    // MARK: - Counting

    /// A wrong answer, a turn that threw, an answer from the app and a
    /// question no model could serve are four different things, and only a
    /// right answer of the model's is a pass.
    @Test func onlyARightAnswerOfTheModelsIsAPass() {
        let report = AskEvaluationReport(records: [
            Self.record(Self.count, "main", Self.turn(seconds: 1)),
            Self.record(Self.count, "main", Self.turn(seconds: 4, calls: 3)),
            Self.record(Self.count, "main", Self.turn(seconds: 2, fault: "doesn't say “4”")),
            Self.record(Self.count, "main", Self.turn(.threw, seconds: 45, error: "ungrounded")),
            Self.record(Self.count, "main", Self.turn(.appAnswered, seconds: 0)),
            Self.record(Self.count, "main", Self.turn(.notRun, seconds: 0, error: "modelNotReady"))
        ])
        let tally = report.tally("main")
        #expect(tally.right == 2 && tally.wrong == 1 && tally.threw == 1 && tally.fromTheApp == 1 && tally.notRun == 1)
        #expect(tally.asked == 4 && tally.passRate == 0.5)
        // Over the answered ones: a turn that ran out of time says nothing of
        // how long an answer takes.
        #expect(tally.medianSeconds == 2 && tally.meanToolCalls == 5.0 / 3)
        #expect(report.description.contains("| count "))
        #expect(report.description.contains("2/4 · 1 threw · 1 from the app · 1 not run · 2.0 s"), "\(report)")
        #expect(report.description.contains("50% · 2/4"))
        for fault in ["1 × Says: doesn't say “4”", "1 × threw ungrounded", "1 × answered by the app, without the model", "1 × not run: modelNotReady"] {
            #expect(report.description.contains(fault), "\(report)")
        }
    }

    /// A check nothing could judge says nothing of the answer: not that it was
    /// right, and not that the model was wrong. The report says so, and why.
    @Test func aCheckThatCouldntBeJudgedIsNoVerdict() async throws {
        func record(_ checks: AskTurnRecord.Check...) -> AskRecord {
            var turn = Self.turn(seconds: 1)
            turn.checks = checks
            return Self.record(Self.count, "main", turn)
        }
        let says = AskTurnRecord.Check(name: "Says", passed: true)
        let idle = AskTurnRecord.Check(name: "Tools", reason: "couldn't be judged: timeout")
        let unjudged = record(says, idle)
        let wrong = record(.init(name: "Says", passed: false, reason: "doesn't say “4”"), idle)
        let right = record(says, .init(name: "Tools", passed: true))
        #expect(!unjudged.turns[0].isRight && unjudged.turns[0].isUnjudged)
        #expect(!wrong.turns[0].isUnjudged && right.turns[0].isRight && !right.turns[0].isUnjudged)

        let verdicts = AskVerdicts(ownChecks: [], groups: ["counts"])
        func metrics(_ record: AskRecord) async throws -> [Metric] {
            try await verdicts.metrics(subject: ModelSubject(value: record), input: Self.count)
        }
        let found = try await metrics(unjudged)
        for metric in [AskMetric.right, AskMetric.right(in: "counts"), AskMetric.tools] {
            #expect(found[metric]?.value == .ignore, "\(metric.name)")
            #expect(found[metric]?.rationale?.contains("couldn't be judged: timeout") == true, "\(metric.name)")
        }
        #expect(found[AskMetric.says]?.value == .passing && found[AskMetric.answered]?.value == .passing)
        // What another check found wrong is still wrong.
        #expect(try await metrics(wrong)[AskMetric.right]?.value == .failing)
        #expect(try await metrics(right)[AskMetric.right]?.value == .passing)

        let report = AskEvaluationReport(records: [unjudged, right, wrong])
        let tally = report.tally("main")
        #expect(tally.right == 1 && tally.wrong == 1 && tally.unjudged == 1)
        #expect(tally.asked == 2 && tally.passRate == 0.5 && tally.medianSeconds == 1)
        let rows = report.description.split(separator: "\n")
        #expect(rows.contains { $0.hasPrefix("| count ") && $0.contains("| 1/2 · 1 not judged · 1.0 s ") }, "\(report)")
        #expect(rows.contains { $0.hasPrefix("| Check: Tools ") && $0.contains("| 1/1 · 2 not judged ") }, "\(report)")
        #expect(report.description.contains("2 × Tools: couldn't be judged: timeout"), "\(report)")
        #expect(unjudged.lines.last == "  => not judged. Tools: couldn't be judged: timeout")
        #expect(wrong.lines.last == "  => WRONG. Says: doesn't say “4”; Tools: couldn't be judged: timeout")
        // Nothing but such answers is no rate, not a good one.
        let idleOnly = AskEvaluationReport(records: [unjudged])
        #expect(idleOnly.tally("main").passRate == nil && !idleOnly.description.contains("%"), "\(idleOnly)")
    }

    /// A model that was asked nothing has no pass rate, not a good one.
    @Test func aRunNothingServedHasNoRate() {
        let report = AskEvaluationReport(records: [Self.record(Self.count, "main", Self.turn(.notRun, error: "appleIntelligenceOff"))])
        #expect(report.tally("main").passRate == nil && report.tally("main").medianSeconds == nil)
        #expect(!report.description.contains("%"), "\(report)")
    }

    // MARK: - Comparing

    /// Two labels side by side, question by question, in the order their runs
    /// began.
    @Test func labelsAreLinedUpQuestionByQuestion() {
        let report = AskEvaluationReport(records: [
            Self.record(Self.count, "main", Self.turn(fault: "doesn't say “4”"), run: 1),
            Self.record(Self.orwell, "main", Self.turn(), run: 1),
            Self.record(Self.count, "short guide", Self.turn(seconds: 1), run: 2),
            Self.record(Self.orwell, "short guide", Self.turn(seconds: 1), run: 2)
        ])
        #expect(report.labels == ["main", "short guide"])
        #expect(report.tally("main").passRate == 0.5 && report.tally("short guide").passRate == 1)
        #expect(report.tally("main", question: "count").passRate == 0)
        #expect(report.description == """
            Shelf

            | Question               | main              | short guide        |
            |------------------------|-------------------|--------------------|
            | count                  | 0/1 · 2.0 s       | 1/1 · 1.0 s        |
            | orwell                 | 1/1 · 2.0 s       | 1/1 · 1.0 s        |
            | Group: counts          | 0/1 · 2.0 s       | 1/1 · 1.0 s        |
            | Group: facts           | 1/1 · 2.0 s       | 1/1 · 1.0 s        |
            | Check: Says            | 1/2               | 2/2                |
            | Tool calls, on average | 1.0               | 1.0                |
            | All                    | 50% · 1/2 · 2.0 s | 100% · 2/2 · 1.0 s |

            What went wrong under “main”
            - count
                1 × Says: doesn't say “4”
            """, "\(report)")
    }

    /// AskKit's checks are in one order whichever was made first, and the
    /// app's own after them.
    @Test func theChecksAreInOneOrder() {
        var turn = Self.turn()
        turn.checks = ["By Orwell", "Language", "Tiles", "Names"].map { .init(name: $0, passed: true) }
        let report = AskEvaluationReport(records: [Self.record(Self.count, "main", turn)])
        let checks = report.description.split(separator: "\n").compactMap { line in
            line.firstMatch(of: /^\| Check: (.+?) +\|/).map { String($0.1) }
        }
        #expect(checks == ["Names", "Tiles", "Language", "By Orwell"], "\(report)")
    }

    /// Asking a question again under the same label replaces its numbers, and
    /// leaves the other questions' as they were.
    @Test func aLabelsNewestRunOfAQuestionCounts() {
        let report = AskEvaluationReport(records: [
            Self.record(Self.count, "main", Self.turn(fault: "no"), run: 1),
            Self.record(Self.count, "main", Self.turn(fault: "no"), run: 1),
            Self.record(Self.orwell, "main", Self.turn(), run: 1),
            Self.record(Self.count, "main", Self.turn(), run: 2)
        ])
        #expect(report.tally("main", question: "count") == report.tally("main", question: "orwell"))
        #expect(report.tally("main").asked == 2 && report.tally("main").passRate == 1)
    }

    /// The held-out questions are in a table of their own, and in no count of
    /// the others'.
    @Test func heldOutQuestionsAreApart() throws {
        let report = AskEvaluationReport(records: [
            Self.record(Self.count, "main", Self.turn()), Self.record(Self.heldOut, "main", Self.turn(fault: "no"))
        ])
        #expect(report.tally("main").asked == 1 && report.tally("main").passRate == 1)
        #expect(report.tally("main", heldOut: true).passRate == 0)
        let apart = try #require(report.description.firstRange(of: "Shelf, held out"))
        #expect(!report.description[..<apart.lowerBound].contains("poems"))
        #expect(report.description[apart.upperBound...].contains("| poems"))
    }

    /// A question whose expectation changed between two runs is marked: its
    /// two numbers answer two questions.
    @Test func aQuestionThatChangedIsMarked() {
        let stricter = AskSample("How many books do I own?", id: "count", group: "counts", expecting: AskExpectation(says: ["four"]))
        let report = AskEvaluationReport(records: [
            Self.record(Self.count, "main", Self.turn(), run: 1), Self.record(stricter, "next", Self.turn(), run: 2),
            Self.record(Self.orwell, "main", Self.turn(), run: 1), Self.record(Self.orwell, "next", Self.turn(), run: 2)
        ])
        #expect(report.description.contains("| count * "))
        #expect(report.description.contains("| orwell  "))
        #expect(report.description.contains("* Not asked, or not scored, the same way under every label"))
    }

    /// Every scored turn of a chat has a line. One asked only for what follows
    /// has one when the chat ended there.
    @Test func everyScoredTurnOfAChatHasALine() {
        let chat = AskSample(id: "chat", chat: [
            "Hello?", .init("Do I own 1984?", expecting: AskExpectation()), .init("Who wrote it?", expecting: AskExpectation())
        ])
        let whole = AskEvaluationReport(records: [Self.record(
            chat, "main", Self.turn(question: "Hello?"), Self.turn(question: "Do I own 1984?"), Self.turn(fault: "no", question: "Who wrote it?")
        )])
        let lines = whole.description.split(separator: "\n")
        #expect(lines.contains { $0.hasPrefix("| chat: Do I own 1984? ") && $0.contains("| 1/1") }, "\(whole)")
        #expect(lines.contains { $0.hasPrefix("| chat: Who wrote it? ") && $0.contains("| 0/1") }, "\(whole)")
        #expect(!whole.description.contains("Hello?"))
        let ended = AskEvaluationReport(records: [Self.record(chat, "main", Self.turn(.threw, error: "refused", question: "Hello?"))])
        #expect(ended.tally("main").threw == 1 && ended.tally("main").passRate == 0)
    }

    // MARK: - Keeping

    /// A run that stops half-way has kept every question it finished, and
    /// another process's report reads them.
    @Test func aRunThatStopsKeepsWhatItFinished() async throws {
        let (fourth, asked) = AsyncStream<Void>.makeStream()
        let scripted = try await Scripted([Self.count, Self.orwell], runs: 3) { request in
            var reply = ScriptedReply.reading("You own 4, 1984 among them.")
            if request.number == 3 {
                // Still writing when the run is stopped.
                reply.hangs = true
                asked.yield()
            }
            return reply
        }
        let run = Task { [evaluation = scripted.evaluation] in
            for try await sample in evaluation.dataset.stream { _ = try await evaluation.subject(from: sample) }
        }
        for await _ in fourth { break }
        run.cancel()
        await #expect(throws: CancellationError.self) { try await run.value }

        let report = AskEvaluationReport(folder: scripted.folder.url)
        #expect(report.records.map(\.sample.id) == ["count", "orwell", "count"])
        #expect(report.records.map(\.sample.run) == [1, 1, 2])
        #expect(report.tally("test").right == 3)
        let files = try scripted.folder.files().map(\.lastPathComponent)
        #expect(files.count == 1 && files[0].hasPrefix("Shelf, test, ") && files[0].hasSuffix(".jsonl"), "\(files)")
    }

    /// Two runs kept in one folder are two files, one a label's, and a report
    /// of one evaluation leaves another's out.
    @Test func runsKeepFilesOfTheirOwn() async throws {
        let folder = TestFolder()
        for label in ["main", "next"] {
            let scripted = try await Scripted([Self.count], label: label, in: folder) { _ in .reading("You own 4.") }
            _ = try await scripted.record(of: Self.count)
        }
        #expect(try folder.files().count == 2)
        #expect(AskEvaluationReport(folder: folder.url, evaluation: "Shelf").labels.sorted() == ["main", "next"])
        #expect(AskEvaluationReport(folder: folder.url, evaluation: "Another").records.isEmpty)
    }

    /// The line a killed run was writing can stop half-way. It is left out and
    /// said, and the rest is read.
    @Test func aLineCutShortIsLeftOut() async throws {
        let scripted = try await Scripted([Self.count]) { _ in .reading("You own 4.") }
        _ = try await scripted.record(of: Self.count)
        let file = try #require(try scripted.folder.files().first)
        let whole = try Data(contentsOf: file)
        try (whole + whole.prefix(whole.count / 2)).write(to: file)
        let report = AskEvaluationReport(folder: scripted.folder.url)
        #expect(report.records.count == 1)
        #expect(report.description.hasSuffix("1 line couldn't be read"), "\(report)")
    }

    /// A file that can't be read is named with why, and the others are read.
    @Test func aFileThatCantBeReadIsNamed() async throws {
        let scripted = try await Scripted([Self.count]) { _ in .reading("You own 4.") }
        _ = try await scripted.record(of: Self.count)
        // A folder reads as no file does, whoever runs the test.
        try FileManager.default.createDirectory(
            at: scripted.folder.url.appending(path: "A run.jsonl"), withIntermediateDirectories: true
        )
        let report = AskEvaluationReport(folder: scripted.folder.url)
        #expect(report.records.count == 1)
        #expect(report.description.contains("“A run.jsonl” couldn't be read: "), "\(report)")
    }

    /// A folder that is there and can't be read isn't one with nothing in it.
    @Test func aFolderThatCantBeReadIsNotAnEmptyOne() throws {
        let folder = TestFolder()
        try folder.make()
        let file = folder.url.appending(path: "a file")
        try Data().write(to: file)
        let report = AskEvaluationReport(folder: file)
        #expect(report.description.contains("“a file” couldn't be read: "), "\(report)")
        #expect(!report.description.contains("No question has finished"), "\(report)")
    }

    /// A record holds whole prompts and what the tools returned, so what a run
    /// makes is its owner's alone.
    @Test func whatARunKeepsIsItsOwnersAlone() async throws {
        let scripted = try await Scripted([Self.count]) { _ in .reading("You own 4.") }
        _ = try await scripted.record(of: Self.count)
        func permissions(_ url: URL) throws -> Int? {
            try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.posixPermissions] as? Int
        }
        #expect(try permissions(scripted.folder.url) == 0o700)
        #expect(try permissions(try #require(try scripted.folder.files().first)) == 0o600)
    }

    @Test func aFolderWithNothingInItSaysSo() {
        let nowhere = URL(filePath: "/nowhere/at/all")
        #expect(AskEvaluationReport(folder: nowhere).description == "No question has finished in /nowhere/at/all")
        #expect(AskEvaluationReport(records: []).description == "No question has finished")
    }

    /// A name is a file's name whatever is in it.
    @Test func aFilesNameHoldsNoPath() {
        let name = AskLedger.fileName(evaluation: "Ask: shelf/books", label: "a\nb", started: Date(timeIntervalSince1970: 0))
        #expect(name.hasPrefix("Ask- shelf-books, a-b, "))
    }

    // MARK: - As a run goes on

    /// What is printed of a turn: the question, each call with what came back,
    /// the answer, and the verdict with its reason.
    @Test func aTurnIsWrittenOutAsItEnds() async throws {
        let wrong = AskSample("How many novels do I own?", expecting: AskExpectation(says: ["3"]))
        let scripted = try await Scripted([wrong]) { _ in .reading("You own 4.", searching: "1984") }
        let record = try await scripted.record(of: wrong)
        let lines = record.lines
        #expect(lines.prefix(5) == [
            "“How many novels do I own?”",
            "  asked     How many novels do I own?",
            #"  called    search_books {"query": "1984"}"#,
            "            | 1984",
            "  answered  You own 4."
        ])
        #expect(lines.last == "  => WRONG. Says: doesn't say “3”", "\(lines)")
        // The tier it chose is in the record, and on no line: every turn has
        // one.
        #expect(record.turns[0].tierChoice?.hasPrefix("onDevice chosen") == true)
        #expect(record.turns[0].log.isEmpty && !lines.contains { $0.hasPrefix("  logged") }, "\(lines)")
    }
}

#endif
