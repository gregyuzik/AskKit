#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import FoundationModels

nonisolated extension AskChatActions {
    /// Nothing can be asked for, so nothing is read.
    var isEmpty: Bool { offerable.isEmpty && uncovered.isEmpty }

    /// The actions a request can be read as.
    var offerable: [AskAnyAction] { words.actions.filter { Self.unfindable(in: $0) == nil } }

    /// What the pick calls them, each once (`AskAction.known(as:)`).
    var names: [String] { offerable.map(\.name).uniqued() }

    /// What is wrong with it for a chat, in English: each action the chat
    /// leaves out, and each id used twice.
    var mistakes: [String] {
        // By words: where none are read, the list to choose from is all there is.
        let unfound = readsOrders == .never ? [] : words.actions.compactMap { action in
            Self.unfindable(in: action).map { "\(action.id) is never offered: nothing finds its \($0.name) by words (AskNeed.found(by:))" }
        }
        let strangers = readsOrders.strangers.map { "readsOrders names \($0), which is no language Foundation knows" }
        // One action, whichever list a request for it came by.
        let changed = words.actions.filter { action in list[action.id].map { $0.needs.map(\.name) != action.needs.map(\.name) } == true }
            .map { "\($0.id) needs something else in the words' own list (AskChatActions.words)" }
        let ids = words.actions.map(\.name).uniqued() + uncovered.map(\.id) + AskPickWords.reservedIDs
        let repeated = Set(ids).filter { id in ids.count { $0 == id } > 1 }.sorted()
        return unfound + unlisted + strangers + changed + repeated.map { "two things a request can be read as are called \($0)" }
    }

    /// The need of `action`'s that no words can fill.
    private static func unfindable(in action: AskAnyAction) -> AskAnyNeed? {
        action.needs.first { need in
            switch need.kind {
            case .thing, .things: !need.canBeFound && !need.isOptional
            default: false
            }
        }
    }
}

/// A request as the pick read it: a question, or an order for one of the ids
/// it could choose from.
nonisolated struct AskPick: Sendable, Equatable {
    enum Kind: Sendable, Equatable {
        case question
        /// An answer to what the app just asked.
        case answer
        /// An order for the action with this name, or for nothing in the list.
        case order(String?)
    }

    let kind: Kind
    /// What it is about, in the reader's words, or empty.
    let thing: String
    /// They asked for more than this one change.
    let isFirstOfSeveral: Bool
    /// The action it is for if it isn't for that one, where the pick was asked
    /// (`AskPicker.asksForNext`).
    var next: String?
}

/// The generation that reads a request ahead of the chat's session: a
/// question, or an order, and then which of the app's actions and for what.
///
/// **`kind` comes first**, so the model settles whether it was asked for
/// anything before it reads down a list of things to do. With the list alone
/// it finds one for a question too.
///
/// **A generation of its own, with no tool.** A session's tools are an offer
/// the model weighs against answering, and one that proposes any of forty
/// actions is weighed badly ("Rejected designs" in docs/ARCHITECTURE.md has the
/// numbers). A form has to be filled in, and its action is held to the ids.
nonisolated struct AskPicker: Sendable {
    let actions: AskChatActions
    /// What the app just asked, where the last turn asked something.
    let asked: String?
    /// The reader's, which the instructions open with as a session's do
    /// (`AskPrompt.localeLine(_:)`). Nil for the device's.
    var locale: Locale?

    /// Whether an order says what it is most likely for if it isn't for the
    /// action it names: a second reading may not agree (`AskPartPicker`), and
    /// the reader is then shown both.
    var asksForNext = false

    /// The most tokens the form may take. Without a cap one ran on until it
    /// had filled the window.
    static let maximumTokens = 120

    var instructions: String {
        [AskPrompt.localeLine(locale ?? .current), AskPickWords.pickInstructions(for: actions, afterAsking: asked != nil)]
            .compactMap(\.self).joined(separator: "\n\n")
    }

    func form() throws -> AskForm {
        let ids = ([AskPickWords.none] + (asked == nil ? [] : [AskPickWords.answer])
            + actions.names + actions.uncovered.map(\.id) + [AskPickWords.undo, AskPickWords.undoAll]).uniqued()
        let root = DynamicGenerationSchema(name: "Request", properties: [
            .init(
                name: "kind", description: AskPickWords.kindGuide(for: actions),
                schema: DynamicGenerationSchema(name: "Kind", anyOf: ["question", "order"])
            ),
            .init(name: "action", schema: DynamicGenerationSchema(name: "Action", anyOf: ids)),
            .init(name: "thing", description: AskPickWords.thingGuide, schema: DynamicGenerationSchema(type: String.self)),
            .init(name: "second", description: AskPickWords.secondGuide, schema: DynamicGenerationSchema(name: "Second", anyOf: ids))
        ] + (asksForNext ? [
            .init(name: "next", description: AskPickWords.nextGuide, schema: DynamicGenerationSchema(name: "Next", anyOf: actions.names))
        ] : []))
        return AskForm(
            instructions: instructions, schema: try GenerationSchema(root: root, dependencies: []),
            // An id more, and what is around it.
            maximumTokens: Self.maximumTokens + (asksForNext ? 30 : 0), isEnough: isQuestion
        )
    }

    /// Whether `form`, finished or not, is a question's, which needs no more
    /// than its first field. What the app asked can be answered by what reads
    /// as a question, so that is told from the action, the second.
    private var isQuestion: @Sendable (GeneratedContent) -> Bool {
        let isAnswering = asked != nil
        return { form in
            guard (try? form.value(String.self, forProperty: "kind")) == "question" else { return false }
            guard isAnswering else { return true }
            return (try? form.value(String.self, forProperty: "thing")) != nil && (try? form.value(String.self, forProperty: "action")) != AskPickWords.answer
        }
    }

    /// The filled-in form as a pick.
    ///
    /// An answer to what was asked is one whatever kind it was taken for: "the
    /// first one" is no order. And a question is one whatever action follows
    /// it, since a card nobody asked for is worse than an answer.
    func read(_ content: GeneratedContent) throws -> AskPick {
        guard !isQuestion(content) else { return AskPick(kind: .question, thing: "", isFirstOfSeveral: false) }
        var action = try content.value(String.self, forProperty: "action"), second = try content.value(String.self, forProperty: "second")
        // "Undo it all" is read as the last change and then all of them, which
        // is all of them.
        if action == AskPickWords.undo, second == AskPickWords.undoAll { (action, second) = (second, AskPickWords.none) }
        let kind: AskPick.Kind = if action == AskPickWords.answer, asked != nil {
            .answer
        } else {
            .order(action == AskPickWords.none ? nil : action)
        }
        return AskPick(
            kind: kind, thing: try content.value(String.self, forProperty: "thing").trimmingCharacters(in: .whitespacesAndNewlines),
            isFirstOfSeveral: second != AskPickWords.none && second != action,
            next: asksForNext ? try content.value(String.self, forProperty: "next") : nil
        )
    }
}

// MARK: - The check

/// The generation that looks again at an order for one of the app's actions,
/// before anything is done with it: is it that, or one of the things the app
/// said it can't do (`AskChatActions.uncovered`)?
///
/// In the pick's long list the action nearest to what was asked draws it. Beside
/// what can't be done, and with nothing else to choose from, it does so much less.
/// It costs an order one more short generation, and a question none.
nonisolated struct AskPickCheck: Sendable {
    let actions: AskChatActions
    /// The name the pick chose.
    let name: String
    /// The reader's, as the pick's.
    var locale: Locale?

    /// Nil where there is nothing to check: the app named nothing it can't do,
    /// or `name` is no action of its own.
    init?(of name: String, in actions: AskChatActions, locale: Locale?) {
        guard !actions.uncovered.isEmpty, actions.names.contains(name) else { return nil }
        (self.name, self.actions, self.locale) = (name, actions, locale)
    }

    func form() throws -> AskForm {
        try AskForm(
            choosing: ([name] + actions.uncovered.map(\.id)).uniqued(), by: AskPickWords.checkInstructions(of: name, in: actions), locale: locale
        )
    }
}

nonisolated extension AskForm {
    /// A form with one field, which of `ids` an order is for.
    init(choosing ids: [String], by instructions: String, locale: Locale?) throws {
        let root = DynamicGenerationSchema(name: "Request", properties: [
            .init(name: "action", schema: DynamicGenerationSchema(name: "Action", anyOf: ids))
        ])
        self.init(
            instructions: [AskPrompt.localeLine(locale ?? .current), instructions].compactMap(\.self).joined(separator: "\n\n"),
            // An id, and what is around it.
            schema: try GenerationSchema(root: root, dependencies: []), maximumTokens: 40
        )
    }

    /// The id chosen in such a form.
    static func chosen(in content: GeneratedContent) throws -> String { try content.value(String.self, forProperty: "action") }
}

// MARK: - What the log is told

nonisolated extension AskPickReport.Skip {
    /// Why `turn` isn't read for an order, or nil where it is. The app's own
    /// word comes first, since it rules out every turn of this reader's.
    init?(of turn: AskEngineTurn<some AskRow>, for actions: AskChatActions, language: Locale.Language, onDevice: Bool) {
        guard actions.readsOrders.covers(language) else {
            self = .language
            return
        }
        switch turn.mode {
        case .standalone: self = .standalone
        case .reroll: self = .reroll
        case .conversation where turn.notes.isStarter: self = .starter
        case .conversation where !turn.images.isEmpty: self = .photo
        case .conversation where !onDevice: self = .noOnDeviceModel
        case .conversation: return nil
        }
    }
}

nonisolated extension AskPickReport.Outcome {
    /// Why nothing was made of a request: what the seam or its session can't
    /// do is no failure of the form's.
    init(failure: any Error) {
        self = switch failure as? AskFormFiller.Failure {
        case .noSession: .skipped(.noOnDeviceModel)
        case .unsupported: .skipped(.unsupported)
        case .timedOut: .failed("timedOut")
        case nil: .failed(AskTriage.tag(for: failure))
        }
    }
}

// MARK: - A form

/// One short generation that fills in a form and nothing else.
nonisolated struct AskForm: Sendable {
    let instructions: String
    let schema: GenerationSchema
    let maximumTokens: Int
    /// Whether what is written of it is all that will be read.
    var isEnough: @Sendable (GeneratedContent) -> Bool = { _ in false }
}

/// Has the on-device model fill in a form, each on a session of its own.
nonisolated struct AskFormFiller: Sendable {
    let seam: any AskModelSeam
    let clock: AskClock

    /// How long a form may take, the wait at the generation gate included.
    /// Several times what one was measured to take, and far less than a reader
    /// waits for an answer: past it the request goes on without the form.
    static let limit: Duration = .seconds(6)

    /// Why a form came back empty.
    enum Failure: Error, Equatable {
        /// The seam reported the on-device model servable and made no session
        /// on it.
        case noSession
        /// The session can't fill one in.
        case unsupported
        case timedOut
    }

    /// `form`, filled in for `prompt`, before `deadline` and within `limit`.
    ///
    /// Throws a `Failure`, what the session threw, or `CancellationError` once
    /// the caller's task is cancelled.
    func fill(
        _ form: AskForm, for prompt: String, deadline: ContinuousClock.Instant
    ) async throws -> GeneratedContent {
        let seam = self.seam
        let filled = try await AskDeadline.run(until: min(deadline, clock.now() + Self.limit), on: clock) {
            guard let session = try await Self.session(for: form.instructions, from: seam) else { throw Failure.noSession }
            return try await seam.withGeneration(onDevice: true) {
                guard let content = try await session.fill(form.schema, prompt: prompt, maximumTokens: form.maximumTokens, until: form.isEnough) else {
                    throw Failure.unsupported
                }
                return content
            }
        }
        guard let filled else { throw Failure.timedOut }
        return filled
    }

    /// On the device's model, whatever tier answers the question. A seam that
    /// answers with another tier's session has none to give.
    private static func session(for instructions: String, from seam: any AskModelSeam) async throws -> (any AskSession)? {
        guard let box = try await seam.makeSession(tier: .onDevice, tools: [], instructions: instructions),
              box.tier == .onDevice else { return nil }
        return box.session
    }
}

#endif
