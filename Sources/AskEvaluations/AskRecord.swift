#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

public import AskActions
public import AskCore
public import Foundation

/// What one asking of a sample came to: the sample, and a record of each turn.
///
/// It is the value Apple's results hold for the sample, and one line of the
/// file a run keeps (`AskEvaluationRun.folder`), so everything a report says
/// can be traced to what was asked, what was sent and what came back.
nonisolated public struct AskRecord: Codable, Sendable {
    /// The evaluation's name.
    public var evaluation: String
    /// The run's label.
    public var label: String
    /// When the run began. Every record of one run has the same.
    public var started: Date
    /// What was asked, and what was expected.
    public var sample: AskSample
    /// The turns, in order. A chat ends at a turn that failed, so there can be
    /// fewer than the sample has.
    public var turns: [AskTurnRecord]

    /// The turns that say what they expect, with the question of each.
    var scored: [AskTurnRecord] {
        zip(sample.turns, turns).filter { $0.0.expectation != nil }.map(\.1)
    }
}

/// Everything one turn did.
nonisolated public struct AskTurnRecord: Codable, Sendable {
    /// The question, as it was asked.
    public var question: String
    /// How the turn ended.
    public var outcome: Outcome
    /// Why it has no answer, for a turn that threw or that no model could
    /// serve: the name of an `AskError`, or the tag `AskTriage` gives another.
    public var error: String?
    /// The tier that answered. Nil when the app answered without a model.
    public var tier: AskTier?
    /// The answer, with the Markdown it was given with.
    public var text = ""
    /// What kind of question the model took it for.
    public var kind: AskQuestionKind?
    /// The titles of the tiles under the answer.
    public var tiles: [String] = []
    /// The titles of the rows behind the answer.
    public var rowsRead: [String] = []
    /// The line on why the answer chose what it shows.
    public var basis: String?
    /// The questions offered next.
    public var followUps: [String] = []
    /// The confirmation card the answer offers.
    public var card: Card?
    /// The actions the answer had the reader choose from, best first, where its
    /// request was read twice and the readings don't agree
    /// (`AskDomain.chatActions`). Nil in every other answer.
    public var choices: [Choice]?
    /// What the request asked for beside what this turn is about, in the reader's
    /// words, where the app has one request ask for several changes
    /// (`AskChatActions.readsSeveral`): those to come, and then those past the most
    /// it is read for. Nil for a request that asks for one.
    public var further: [String]?
    /// The answer's payload, as text.
    public var payload: String?
    /// What grounded the answer.
    public var grounding: AskGrounding?
    /// The answer was cut short.
    public var isTruncated = false
    /// How long the turn took, from the question to the whole answer.
    public var seconds = 0.0
    /// How long the first word took. Nil when the turn wrote none.
    public var secondsToFirstWord: Double?
    /// Every request the turn made of a model, in order. Empty when the app
    /// answered without one.
    public var generations: [Generation] = []
    /// What the engine logged on this turn and not on every one, such as a
    /// tool group it left out or an answer it threw away.
    public var log: [String] = []
    /// What the request was taken for before the session saw it, in a domain
    /// with actions (`AskDomain.chatActions`), and how long that took. Nil in
    /// one without.
    public var pick: Pick?
    /// The engine's line on the tier it chose, and which could serve. Nil
    /// where it chose from none, as where the app answered without a model.
    public var tierChoice: String?
    /// What the answer was held to, and whether it held. Empty for a turn that
    /// says nothing of what it expects.
    public var checks: [Check] = []

    /// Every tool call the model made, in order.
    public var toolCalls: [ToolCall] { generations.flatMap(\.toolCalls) }
    /// The model answered, and every check that applied passed. An answer with
    /// a check that couldn't be judged isn't right, and isn't wrong either
    /// (`isUnjudged`).
    public var isRight: Bool { outcome == .modelAnswered && faults.isEmpty && unjudged.isEmpty }
    /// The model answered and no check failed, but one couldn't be judged, as
    /// when Apple's evaluator asks a model to compare an argument and the model
    /// can't be reached. It says nothing of the model, so a report counts the
    /// answer as neither right nor wrong.
    public var isUnjudged: Bool { outcome == .modelAnswered && faults.isEmpty && !unjudged.isEmpty }

    /// How a turn ended.
    ///
    /// New cases can be added, so a `switch` over this needs an
    /// `@unknown default`.
    @nonexhaustive
    nonisolated public enum Outcome: String, Codable, Sendable {
        /// A model wrote the answer.
        case modelAnswered
        /// The app answered without a model
        /// (`AskDomain.deterministicAnswer(for:)`). It says nothing about the
        /// model, so it is never counted as a pass.
        case appAnswered
        /// The turn failed, for `error`. Counted apart from a wrong answer.
        case threw
        /// No model could serve, for `error`. The question wasn't asked.
        case notRun
    }

    /// One request of a model, and what it did.
    nonisolated public struct Generation: Codable, Sendable {
        /// What the request was for.
        public var purpose: Purpose
        /// The tier that took it.
        public var tier: AskTier
        /// The session's instructions, as the model was given them.
        public var instructions: String
        /// The names of the tools the session had.
        public var tools: [String]
        /// The prompt, as the model was given it.
        public var prompt: String
        /// The labels of the photos sent with it.
        public var photos: [String] = []
        /// The tool calls the model made. Empty for a session of the app's own
        /// that doesn't report them (`AskSession.newestToolEntries()`).
        public var toolCalls: [ToolCall] = []
        /// What came back, as JSON, for a request that isn't the answer's.
        public var reply: String?
        /// Why it failed, if it did.
        public var error: String?

        /// What a request was for.
        ///
        /// New cases can be added, so a `switch` over this needs an
        /// `@unknown default`.
        @nonexhaustive
        nonisolated public enum Purpose: String, Codable, Sendable {
            /// The answer.
            case answer
            /// The arguments of a search the app runs itself, or the
            /// follow-ups on their own.
            case plan
            /// A request of the domain's `refine` pass.
            case refine
            /// A form filled in ahead of the session, in a domain with actions
            /// (`AskDomain.chatActions`): what was asked for, or an action's
            /// values.
            case form
        }
    }

    /// One tool call.
    nonisolated public struct ToolCall: Codable, Sendable, Equatable {
        /// The tool's name.
        public var name: String
        /// What the model passed it, as JSON.
        public var arguments: String
        /// What it returned. Nil when the turn ended before it did.
        public var output: String?
    }

    /// What a request was taken for before the session saw it
    /// (`AskPickReport`).
    nonisolated public struct Pick: Codable, Sendable, Equatable {
        /// It was taken for an order.
        public var isOrder: Bool
        /// What it was taken to be an order for: the action, by its id or the
        /// name it has in the pick (`AskAction.known(as:)`), or by its id
        /// something the app said the chat can't do. Nil for an order for
        /// anything else. With no order, what the app said the chat answers itself
        /// (`AskUncoveredAction.answeredInChat(_:guide:)`), and nil for a question.
        public var action: String?
        /// The actions, by the same names, that it was taken to be an order for
        /// one of. Nil where the readings of it agree, or there was one.
        public var among: [String]?
        /// It was taken for an order for something the chat can't do.
        public var isUncovered: Bool { cannotBeDone ?? false }
        /// Nil in a record kept by a version without it, and where it is false.
        private var cannotBeDone: Bool?
        /// It was told for one by its words being the title of the action's card,
        /// with no model (`AskChatActions.readsTitles`).
        public var isByTitle: Bool { toldByTitle ?? false }
        /// Nil in a record kept by a version without it, and where it is false.
        private var toldByTitle: Bool?
        /// Why it wasn't read, or how reading it failed. It then went on to
        /// the session, as a question does.
        public var unread: String?
        /// How long reading it took.
        public var seconds: Double
    }

    /// The confirmation card an answer offers.
    nonisolated public struct Card: Codable, Sendable, Equatable {
        /// What the app calls this kind of card (`AskEvaluation.cardName`).
        public var name: String
        /// The card's title.
        public var title: String
        /// The card's second line.
        public var detail: String?
        /// The words on its button.
        public var actionLabel: String
        /// What confirming it would do, as text (`AskEvaluation.cardPayload`).
        public var payload: String
        /// The action it is for and its values, where it is one of an
        /// `AskActionList`'s.
        public var request: AskActionRequest?
    }

    /// One of the actions an answer had the reader choose from.
    nonisolated public struct Choice: Codable, Sendable, Equatable {
        /// The action's id.
        public var action: String
        /// What its row says.
        public var title: String
    }

    /// One thing an answer was held to.
    nonisolated public struct Check: Codable, Sendable, Equatable {
        /// The check's name, which is its metric's (`AskMetric`).
        public var name: String
        /// Whether the answer held. Nil for a score, and nil with no score for
        /// a check that couldn't be judged, which counts as neither.
        public var passed: Bool?
        /// The score, for a check of the app's own that gives one.
        public var score: Double?
        /// What was wrong, why the score is what it is, or why it couldn't be
        /// judged.
        public var reason: String?

        /// It gave no verdict and no score.
        var isUnjudged: Bool { passed == nil && score == nil }
    }
}

nonisolated extension AskTurnRecord.Pick {
    init(_ report: AskPickReport) {
        self.init(isOrder: false, toldByTitle: report.isByTitle ? true : nil, seconds: report.duration / .seconds(1))
        switch report.outcome {
        case .question, .howTo: break
        case .order(let id): (isOrder, action) = (true, id)
        case .uncovered(let id): (isOrder, action, cannotBeDone) = (true, id, true)
        case .answeredInChat(let id): action = id
        case .unsure(let ids): (isOrder, among) = (true, ids)
        // The first of them has a report of its own, which comes after.
        case .several: isOrder = true
        case .skipped(let why): unread = "skipped, \(why.rawValue)"
        case .failed(let tag): unread = "failed, \(tag)"
        }
    }

    /// What it was read as; nil where it wasn't.
    var reading: AskExpectation.Reading? {
        guard unread == nil else { return nil }
        return isUncovered ? .uncovered : isOrder ? .order : .question
    }

    var what: String {
        if let unread { return unread }
        guard isOrder else { return action.map { "what the chat answers itself, \($0)" } ?? "a question" }
        if let among { return "an order for one of \(among.joined(separator: ", "))" }
        return isUncovered ? "an order for what it can't do\(action.map { ", \($0)" } ?? "")" : "an order, \(action ?? "for nothing it has")\(isByTitle ? ", by its title" : "")"
    }

    var line: String {
        let time = seconds.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US_POSIX")))
        return "\(what), in \(time) s"
    }
}

// MARK: - As it is written while a run goes on

nonisolated extension AskRecord {
    /// What was asked, what the model did and how it was judged: read these
    /// before believing a rate.
    var lines: [String] {
        ["“\(sample.id)”" + (sample.run > 1 ? ", asking \(sample.run)" : "")] + turns.flatMap(\.lines)
    }
}

nonisolated extension AskTurnRecord {
    /// What was wrong with the answer, each with the check that says so.
    var faults: [String] { said(by: checks.filter { $0.passed == false }) }

    /// What couldn't be judged, each with its check.
    var unjudged: [String] { said(by: checks.filter(\.isUnjudged)) }

    private func said(by checks: [Check]) -> [String] {
        checks.map { check in check.reason.map { "\(check.name): \($0)" } ?? check.name }
    }

    /// How the answer was judged, with why it isn't right.
    private var verdict: String {
        if isRight { return "right" }
        return (isUnjudged ? "not judged. " : "WRONG. ") + (faults + unjudged).joined(separator: "; ")
    }

    var lines: [String] {
        var lines = ["  asked     \(question)"]
        for call in toolCalls {
            lines.append("  called    \(call.name) \(call.arguments)")
            lines += (call.output ?? "(nothing came back)").split(separator: "\n", omittingEmptySubsequences: false)
                .map { "            | \($0)" }
        }
        let time = "\(seconds.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US_POSIX")))) s"
        switch outcome {
        case .threw: lines.append("  threw     \(error ?? "an error"), after \(time)")
        case .notRun: lines.append("  not run   \(error ?? "no model")")
        case .modelAnswered, .appAnswered:
            lines.append("  answered  \(text.replacing("\n", with: "\n            "))"
                + (isTruncated ? " (cut short)" : ""))
            var with = [tiles.isEmpty ? "no tiles" : "tiles " + tiles.joined(separator: ", ")]
            with.append("\(rowsRead.count) \(rowsRead.count == 1 ? "row" : "rows") read")
            if let kind { with.append("kind \(kind.rawValue)") }
            if let basis { with.append("basis “\(basis)”") }
            if let card { with.append("card \(card.name) “\(card.title)” \(card.payload)") }
            if let choices { with.append("a choice of " + choices.map(\.action).joined(separator: ", ")) }
            lines.append("  with      " + (with + [time]).joined(separator: " · "))
            if !followUps.isEmpty { lines.append("  offered   " + followUps.joined(separator: " · ")) }
        }
        if let pick { lines.append("  read as   \(pick.line)") }
        if let further { lines.append("  and then  " + further.joined(separator: " · ")) }
        // Not `tierChoice`, which every turn has and which explains no answer.
        lines += log.map { "  logged    \($0)" }
        switch outcome {
        case .appAnswered: lines.append("  => from the app, without the model")
        case .modelAnswered where !checks.isEmpty: lines.append("  => \(verdict)")
        default: break
        }
        return lines
    }
}

#endif
