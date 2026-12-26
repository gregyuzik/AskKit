#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

public import AskCore
public import Evaluations
public import Foundation
import FoundationModels

/// One question to ask, and what a right answer to it is.
///
/// A question is asked in one of three ways:
///
/// - **As a chat's first question**, as a reader types one. This is the
///   default.
/// - **As a follow-up.** Name the questions asked before it in `after:`.
/// - **On its own**, as a Siri intent asks one, with `mode: .standalone`.
///
/// A question the app asks of itself too, with `AskEval`, is written once: make
/// the sample of its `AskScenario`, with `init(_:group:locale:isHeldOut:adding:)`.
///
/// To score every question of a chat and not only the last, give each `Turn`
/// what it expects, with `init(id:group:chat:locale:isHeldOut:)`.
///
/// Apple's "Designing datasets to test your feature" says how to choose a set
/// of questions.
nonisolated public struct AskSample: ModelSampleProtocol, Identifiable {
    public typealias ExpectedValue = AskRecord
    public typealias Expectation = TrajectoryExpectation

    /// What a report calls the question, and what lines it up with the same
    /// question in another run. No two samples of an evaluation share one.
    public var id: String
    /// What kind of question it is, such as "counts" or "follow-ups". The
    /// results give each group a pass rate of its own, so a fault that belongs
    /// to one kind of question shows as one.
    public var group: String?
    /// The questions, in the order they are asked, in one chat.
    public var turns: [Turn]
    /// Whose phone or Mac the question is asked on: the answer is asked for in
    /// this locale's language, as it would be for a reader whose app runs in
    /// it. Nil asks in the language the tests run in.
    ///
    /// It reaches what the model is told, and nothing else. The app's own
    /// words, such as a card's title, a starter or an answer given without the
    /// model, stay in the language the tests run in. To test those too, give
    /// an Xcode test plan a configuration for each language.
    public var locale: Locale?
    /// Kept out of the tuning. A held-out question isn't asked unless the run
    /// asks for the held-out ones (`AskEvaluationRun.asksHeldOut`), and a
    /// report lists it apart.
    ///
    /// Apple's "Designing effective evaluations": a set that is never used
    /// while the wording is being changed is what shows whether the wording
    /// got better, or only learned the questions.
    public var isHeldOut: Bool
    /// Which asking of the question this is, from 1
    /// (`AskEvaluationRun.runs`).
    public internal(set) var run = 1

    /// A question, with what its answer is held to.
    ///
    /// - Parameters:
    ///   - question: the question, as the reader types it.
    ///   - id: what a report calls it. Nil uses the question, with the ones
    ///     before it and how it was asked: "Who wrote it? (on its own)".
    ///   - group: what kind of question it is.
    ///   - earlier: what is asked before it, in the same chat. Those answers
    ///     aren't scored.
    ///   - mode: how the engine runs it.
    ///   - scope: the part of the app it is asked from, as
    ///     `AskDomain.scopeLine(for:)` takes it.
    ///   - photos: the photos sent with it (`AskEvaluation.photo`).
    ///   - locale: whose phone or Mac it is asked on.
    ///   - isHeldOut: whether it is kept out of the tuning.
    ///   - expectation: what a right answer is.
    public init(
        _ question: String,
        id: String? = nil,
        group: String? = nil,
        after earlier: [Turn] = [],
        mode: AskTurnMode = .conversation,
        scope: String? = nil,
        photos: [AskQuestionPhoto] = [],
        locale: Locale? = nil,
        isHeldOut: Bool = false,
        expecting expectation: AskExpectation
    ) {
        let last = Turn(question, mode: mode, scope: scope, photos: photos, expecting: expectation)
        let turns = earlier + [last]
        self.init(
            id: id ?? turns.map(\.name).joined(separator: " → ") + (locale.map { " (\($0.identifier))" } ?? ""),
            group: group, chat: turns, locale: locale, isHeldOut: isHeldOut
        )
    }

    /// The question `AskEval` asks in the app as `scenario`, asked here as a
    /// chat's first question from the same `scope`, and held to the same shape
    /// (`AskExpectation.init(_:)`).
    ///
    ///     samples: LibraryDomain.scenarios.map { AskSample($0) }
    ///
    /// - Parameters:
    ///   - scenario: the question, whose `id` the sample keeps.
    ///   - group: what kind of question it is.
    ///   - locale: whose phone or Mac it is asked on.
    ///   - isHeldOut: whether it is kept out of the tuning.
    ///   - more: adds what only a test can expect, such as the names in the
    ///     library it asks about: `{ $0.names = ["The Dispossessed"] }`.
    public init(
        _ scenario: AskScenario,
        group: String? = nil,
        locale: Locale? = nil,
        isHeldOut: Bool = false,
        adding more: (inout AskExpectation) -> Void = { _ in }
    ) {
        var expectation = AskExpectation(scenario)
        more(&expectation)
        self.init(
            scenario.question, id: scenario.id, group: group, scope: scenario.scope, locale: locale,
            isHeldOut: isHeldOut, expecting: expectation
        )
    }

    /// A chat of one question or more, where each turn that says what it
    /// expects is scored.
    public init(
        id: String,
        group: String? = nil,
        chat turns: [Turn],
        locale: Locale? = nil,
        isHeldOut: Bool = false
    ) {
        precondition(!turns.isEmpty, "the sample \(id) asks nothing")
        self.id = id
        self.group = group
        self.turns = turns
        self.locale = locale
        self.isHeldOut = isHeldOut
    }

    /// One question of a sample. A string literal is one that is asked and not
    /// scored.
    nonisolated public struct Turn: Codable, Sendable, ExpressibleByStringLiteral {
        /// The question, as the reader types it.
        public var question: String
        /// The part of the app it is asked from.
        public var scope: String?
        /// The photos sent with it.
        public var photos: [AskQuestionPhoto]
        /// What a right answer is, or nil to ask it only for what follows.
        public var expectation: AskExpectation?
        private var asked: Asked

        /// How the engine runs it.
        public var mode: AskTurnMode {
            get { asked.mode }
            set { asked = Asked(newValue) }
        }

        /// A question, scored when it says what it expects.
        public init(
            _ question: String,
            mode: AskTurnMode = .conversation,
            scope: String? = nil,
            photos: [AskQuestionPhoto] = [],
            expecting expectation: AskExpectation? = nil
        ) {
            self.question = question
            self.scope = scope
            self.photos = photos
            self.expectation = expectation
            asked = Asked(mode)
        }

        public init(stringLiteral question: String) {
            self.init(question)
        }

        /// The question, with what tells it from the same words asked another
        /// way.
        fileprivate var name: String {
            let way: String? = switch mode {
            case .conversation: nil
            case .reroll: "another pick"
            case .standalone: "on its own"
            }
            let ways = [way, scope.map { "from \($0)" }].compactMap(\.self) + photos.map { "with \($0.label)" }
            return ways.isEmpty ? question : "\(question) (\(ways.joined(separator: ", ")))"
        }

        /// `AskTurnMode`, as it is written to a file.
        private enum Asked: String, Codable {
            case conversation
            case reroll
            case standalone

            init(_ mode: AskTurnMode) {
                self = switch mode {
                case .conversation: .conversation
                case .reroll: .reroll
                case .standalone: .standalone
                }
            }

            var mode: AskTurnMode {
                switch self {
                case .conversation: .conversation
                case .reroll: .reroll
                case .standalone: .standalone
                }
            }
        }
    }

    // MARK: What Apple's framework reads

    /// The last question, which the results show as the input.
    public var input: ModelSampleInput { ModelSampleInput(prompt: Prompt(turns.last?.question ?? "")) }

    /// Nil: a right answer is said by `AskExpectation`, not by a whole answer
    /// to compare with.
    public var expected: AskRecord? { nil }

    /// The last question's tool calls, for an evaluator of the app's own that
    /// reads them. `AskEvaluation` checks every turn's itself.
    public var output: ModelSampleOutput<AskRecord, TrajectoryExpectation> {
        ModelSampleOutput(value: nil, expectations: turns.last?.expectation?.tools.first)
    }
}

#endif
