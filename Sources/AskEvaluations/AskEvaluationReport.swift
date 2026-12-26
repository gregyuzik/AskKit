#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import Evaluations
public import Foundation

/// What an evaluation found, question by question, with a column for each
/// label, so two wordings can be compared.
///
/// Print it:
///
///     | Question                 | main        | short guide           |
///     |--------------------------|-------------|-----------------------|
///     | How many books do I own? | 5/5 · 2.1 s | 3/5 · 1.9 s           |
///     | Who wrote Housekeeping?  | 4/5 · 2.4 s | 4/5 · 1 threw · 2.0 s |
///
/// `5/5` is how many of the answers the model wrote were right, of how many
/// times it was asked, and the seconds are the median of the answered ones. A
/// turn that threw counts as asked and not right, and is named too. An answer
/// the app gave without the model, a question no model could serve, and an
/// answer with a check that couldn't be judged and none that failed count as
/// neither: they are named, and they are never a pass.
///
/// For each question, the newest run under a label counts. Asking one question
/// again under the same label replaces that question's numbers, and nobody
/// else's. The held-out questions have a table of their own.
nonisolated public struct AskEvaluationReport: Sendable, CustomStringConvertible {
    /// The records it reads: for each question and label, the newest run's.
    public let records: [AskRecord]
    /// The labels, in the order their first runs began.
    public let labels: [String]
    /// What of the folder couldn't be read.
    private let unreadLines: Int
    private let unreadFiles: [String]
    private let folder: URL?

    /// A report on `records`, in the order their runs began.
    public init(records: [AskRecord]) {
        self.init(AskLedger.Kept(records: records), folder: nil)
    }

    /// A report on every run kept in `folder` (`AskEvaluationRun.folder`), or,
    /// given a name, on that evaluation's alone.
    ///
    /// A folder that isn't there holds nothing, and the report says so. It
    /// names one that can't be read, and any file in it that can't, with why.
    public init(folder: URL, evaluation: String? = nil) {
        var kept = AskLedger.records(in: folder)
        kept.records.removeAll { evaluation != nil && $0.evaluation != evaluation }
        self.init(kept, folder: folder)
    }

    private init(_ kept: AskLedger.Kept, folder: URL?) {
        let records = kept.records
        var newest: [[String]: Date] = [:]
        func key(_ record: AskRecord) -> [String] { [record.evaluation, record.label, record.sample.id] }
        for record in records { newest[key(record)] = max(newest[key(record)] ?? .distantPast, record.started) }
        self.records = records.filter { $0.started == newest[key($0)] }
        var labels: [String] = []
        for record in records where !labels.contains(record.label) { labels.append(record.label) }
        self.labels = labels
        unreadLines = kept.unreadLines
        unreadFiles = kept.unreadFiles
        self.folder = folder
    }

    /// How the model did under one label.
    ///
    /// - Parameters:
    ///   - label: the run's label.
    ///   - id: one question's id, or nil for all of them.
    ///   - heldOut: whether to count the held-out questions, in place of the
    ///     rest.
    public func tally(_ label: String, question id: String? = nil, heldOut: Bool = false) -> Tally {
        tally(answers(heldOut: heldOut).filter { $0.record.label == label && (id == nil || $0.record.sample.id == id) })
    }

    /// Counts over some of the questions, under one label.
    nonisolated public struct Tally: Sendable, Equatable {
        /// Answers the model wrote that were right.
        public internal(set) var right = 0
        /// Answers the model wrote that weren't.
        public internal(set) var wrong = 0
        /// Answers the model wrote with no fault found and a check that
        /// couldn't be judged (`AskTurnRecord.isUnjudged`).
        public internal(set) var unjudged = 0
        /// Turns that ended in an error.
        public internal(set) var threw = 0
        /// Answers the app gave without the model.
        public internal(set) var fromTheApp = 0
        /// Questions no model could serve.
        public internal(set) var notRun = 0
        /// The median seconds of the answers the model wrote.
        public internal(set) var medianSeconds: Double?
        /// The mean number of tool calls behind them.
        public internal(set) var meanToolCalls: Double?

        /// How many times the model was asked, and it could be told whether it
        /// was right.
        public var asked: Int { right + wrong + threw }
        /// The share of those it got right. Nil when it was asked nothing,
        /// which is not a pass.
        public var passRate: Double? { asked == 0 ? nil : Double(right) / Double(asked) }
    }

    // MARK: - Counting

    /// One turn the report counts: a scored one, or the one a chat ended at.
    private struct Answer {
        let record: AskRecord
        let turn: AskTurnRecord
        let question: String
    }

    private func answers(heldOut: Bool) -> [Answer] {
        records.filter { $0.sample.isHeldOut == heldOut }.flatMap { record in
            let scores = record.sample.turns.count { $0.expectation != nil }
            return zip(record.sample.turns, record.turns).compactMap { asked, turn -> Answer? in
                // A question asked only for what follows counts when it failed:
                // what follows was never asked.
                let ended = turn.outcome == .threw || turn.outcome == .notRun
                guard asked.expectation != nil || ended else { return nil }
                let id = record.sample.id
                return Answer(record: record, turn: turn, question: scores > 1 ? "\(id): \(turn.question)" : id)
            }
        }
    }

    private func tally(_ answers: [Answer]) -> Tally {
        var tally = Tally()
        var seconds: [Double] = []
        var calls = 0
        for turn in answers.map(\.turn) {
            switch turn.outcome {
            case .modelAnswered:
                if turn.isRight {
                    tally.right += 1
                } else if turn.isUnjudged {
                    tally.unjudged += 1
                } else {
                    tally.wrong += 1
                }
                seconds.append(turn.seconds)
                calls += turn.toolCalls.count
            case .appAnswered: tally.fromTheApp += 1
            case .threw: tally.threw += 1
            case .notRun: tally.notRun += 1
            }
        }
        if !seconds.isEmpty {
            seconds.sort()
            let middle = seconds.count / 2
            tally.medianSeconds = seconds.count.isMultiple(of: 2) ? (seconds[middle - 1] + seconds[middle]) / 2 : seconds[middle]
            tally.meanToolCalls = Double(calls) / Double(seconds.count)
        }
        return tally
    }

    // MARK: - In words

    /// The tables, then what was wrong with each answer that wasn't right, and
    /// what of the folder couldn't be read.
    public var description: String {
        var parts: [String] = []
        for evaluation in records.map(\.evaluation).unique {
            for heldOut in [false, true] {
                let answers = answers(heldOut: heldOut).filter { $0.record.evaluation == evaluation }
                guard !answers.isEmpty else { continue }
                parts.append(heldOut ? "\(evaluation), held out" : evaluation)
                parts.append(table(answers))
                let faults = faults(answers)
                if !faults.isEmpty { parts.append(faults) }
            }
        }
        if parts.isEmpty, unreadFiles.isEmpty {
            parts.append("No question has finished" + (folder.map { " in \($0.path(percentEncoded: false))" } ?? ""))
        }
        if unreadLines > 0 { parts.append("\(unreadLines) \(unreadLines == 1 ? "line" : "lines") couldn't be read") }
        parts += unreadFiles
        return parts.joined(separator: "\n\n")
    }

    private func table(_ answers: [Answer]) -> String {
        let columns = labels.filter { label in answers.contains { $0.record.label == label } }
        func row(_ name: String, _ cell: (String) -> String) -> [String] { [name] + columns.map(cell) }
        func row(_ name: String, _ isIn: @escaping (Answer) -> Bool) -> [String] {
            row(name) { label in Self.words(tally(answers.filter { $0.record.label == label && isIn($0) })) }
        }

        var rows = answers.map(\.question).unique.map { question in
            let changed = Set(answers.filter { $0.question == question }.map { Self.asked($0.record.sample) }).count > 1
            return row(question + (changed ? " *" : "")) { $0.question == question }
        }
        let isChanged = rows.contains { $0[0].hasSuffix(" *") }
        let groups = answers.compactMap(\.record.sample.group).unique
        if groups.count > 1 { rows += groups.map { group in row("Group: \(group)") { $0.record.sample.group == group } } }
        rows += Self.checks(made: answers).map { name in
            row("Check: \(name)") { label in
                let made = answers.filter { $0.record.label == label && $0.turn.outcome == .modelAnswered }
                    .flatMap(\.turn.checks).filter { $0.name == name }
                var tally = Tally()
                tally.right = made.count { $0.passed == true }
                tally.wrong = made.count { $0.passed == false }
                tally.unjudged = made.count(where: \.isUnjudged)
                return Self.words(tally)
            }
        }
        func all(_ label: String) -> Tally { tally(answers.filter { $0.record.label == label }) }
        rows.append(row("Tool calls, on average") { label in all(label).meanToolCalls.map(Self.number) ?? "–" })
        rows.append(row("All") { label in
            let all = all(label)
            return (all.passRate.map { "\(Int(($0 * 100).rounded()))% · " } ?? "") + Self.words(all)
        })
        let footnote = isChanged
            ? "\n\n* Not asked, or not scored, the same way under every label, so its numbers don't compare." : ""
        return Self.align([row("Question") { $0 }] + rows) + footnote
    }

    /// The checks that give no score, by name: AskKit's in an order of their
    /// own, so two reports read alike, then the app's.
    private static func checks(made answers: [Answer]) -> [String] {
        let made = answers.flatMap(\.turn.checks).filter { $0.score == nil }.map(\.name).unique
        let own = AskMetric.checks.map(\.name)
        return own.filter(made.contains) + made.filter { !own.contains($0) }
    }

    /// What was wrong, or couldn't be judged, label by label and question by
    /// question, the commonest first.
    private func faults(_ answers: [Answer]) -> String {
        labels.compactMap { label -> String? in
            let lines = answers.map(\.question).unique.compactMap { question -> String? in
                let found = answers.filter { $0.record.label == label && $0.question == question }.flatMap { answer in
                    switch answer.turn.outcome {
                    case .modelAnswered: answer.turn.faults + answer.turn.unjudged
                    case .appAnswered: ["answered by the app, without the model"]
                    case .threw: ["threw \(answer.turn.error ?? "an error")"]
                    case .notRun: ["not run: \(answer.turn.error ?? "no model")"]
                    }
                }
                let counts = Dictionary(grouping: found) { $0 }.mapValues(\.count)
                    .sorted { ($1.value, $0.key) < ($0.value, $1.key) }
                guard !counts.isEmpty else { return nil }
                return "- \(question)\n" + counts.map { "    \($0.value) × \($0.key)" }.joined(separator: "\n")
            }
            return lines.isEmpty ? nil : "What went wrong under “\(label)”\n" + lines.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    /// `4/5 · 1 threw · 2.1 s`, or a dash for a question never asked.
    private static func words(_ tally: Tally) -> String {
        var words: [String] = []
        if tally.asked > 0 { words.append("\(tally.right)/\(tally.asked)") }
        if tally.threw > 0 { words.append("\(tally.threw) threw") }
        if tally.unjudged > 0 { words.append("\(tally.unjudged) not judged") }
        if tally.fromTheApp > 0 { words.append("\(tally.fromTheApp) from the app") }
        if tally.notRun > 0 { words.append("\(tally.notRun) not run") }
        if let seconds = tally.medianSeconds { words.append("\(number(seconds)) s") }
        return words.isEmpty ? "–" : words.joined(separator: " · ")
    }

    private static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }

    /// A sample as it was asked and scored, to tell one that changed between
    /// two labels.
    private static func asked(_ sample: AskSample) -> Data? {
        var sample = sample
        sample.run = 1
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(sample)
    }

    /// A Markdown table, its columns lined up for a terminal. The first row is
    /// the heading.
    private static func align(_ rows: [[String]]) -> String {
        let rows = rows.map { $0.map { $0.replacing("|", with: "\\|").replacing("\n", with: " ") } }
        let widths = (rows.first ?? []).indices.map { column in rows.map { $0[column].count }.max() ?? 0 }
        func line(_ cells: [String], _ pad: Character = " ") -> String {
            "|" + zip(cells, widths).map { cell, width in
                " \(cell)\(String(repeating: pad, count: width - cell.count)) "
            }.joined(separator: "|") + "|"
        }
        let rule = "|" + widths.map { String(repeating: "-", count: $0 + 2) }.joined(separator: "|") + "|"
        return ([line(rows[0]), rule] + rows.dropFirst().map { line($0) }).joined(separator: "\n")
    }
}

nonisolated extension Array where Element: Hashable {
    /// Each element once, in the order they first came.
    var unique: [Element] {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}

#endif
