#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import FoundationModels

nonisolated extension AskChatActions {
    /// Nothing can be asked for, so nothing is read.
    var isEmpty: Bool { offerable.isEmpty && uncovered.isEmpty }

    /// The actions a request can be read as.
    var offerable: [AskAnyAction] { list.actions.filter { Self.unfindable(in: $0) == nil } }

    /// What is wrong with it for a chat, in English: each action the chat
    /// leaves out, and each id used twice.
    var mistakes: [String] {
        let unfound = list.actions.compactMap { action in
            Self.unfindable(in: action).map { "\(action.id) is never offered: nothing finds its \($0.name) by words (AskNeed.found(by:))" }
        }
        let ids = list.actions.map(\.id) + uncovered.map(\.id) + AskPickWords.reservedIDs
        let repeated = Set(ids).filter { id in ids.count { $0 == id } > 1 }.sorted()
        return unfound + unlisted + repeated.map { "two things a request can be read as are called \($0)" }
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
        /// An order for the action with this id, or for nothing in the list.
        case order(String?)
    }

    let kind: Kind
    /// What it is about, in the reader's words, or empty.
    let thing: String
    /// They asked for more than this one change.
    let isFirstOfSeveral: Bool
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

    /// The most tokens the form may take. Without a cap one ran on until it
    /// had filled the window.
    static let maximumTokens = 120

    var instructions: String {
        [AskPrompt.localeLine(locale ?? .current), AskPickWords.pickInstructions(for: actions, afterAsking: asked != nil)]
            .compactMap(\.self).joined(separator: "\n\n")
    }

    func form() throws -> AskForm {
        let ids = ([AskPickWords.none] + (asked == nil ? [] : [AskPickWords.answer])
            + actions.offerable.map(\.id) + actions.uncovered.map(\.id) + [AskPickWords.undo]).uniqued()
        let root = DynamicGenerationSchema(name: "Request", properties: [
            .init(
                name: "kind", description: AskPickWords.kindGuide(for: actions),
                schema: DynamicGenerationSchema(name: "Kind", anyOf: ["question", "order"])
            ),
            .init(name: "action", schema: DynamicGenerationSchema(name: "Action", anyOf: ids)),
            .init(name: "thing", description: AskPickWords.thingGuide, schema: DynamicGenerationSchema(type: String.self)),
            .init(name: "second", description: AskPickWords.secondGuide, schema: DynamicGenerationSchema(name: "Second", anyOf: ids))
        ])
        return AskForm(
            instructions: instructions, schema: try GenerationSchema(root: root, dependencies: []),
            maximumTokens: Self.maximumTokens, isEnough: isQuestion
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
        let action = try content.value(String.self, forProperty: "action"), second = try content.value(String.self, forProperty: "second")
        let kind: AskPick.Kind = if action == AskPickWords.answer, asked != nil {
            .answer
        } else {
            .order(action == AskPickWords.none ? nil : action)
        }
        return AskPick(
            kind: kind, thing: try content.value(String.self, forProperty: "thing").trimmingCharacters(in: .whitespacesAndNewlines),
            isFirstOfSeveral: second != AskPickWords.none && second != action
        )
    }
}

// MARK: - What the log is told

nonisolated extension AskPickReport.Skip {
    /// Why `turn` isn't read for an order, or nil where it is.
    init?(of turn: AskEngineTurn<some AskRow>, isStarter: Bool, onDevice: Bool) {
        switch turn.mode {
        case .standalone: self = .standalone
        case .reroll: self = .reroll
        case .conversation where isStarter: self = .starter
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

    /// A session made ready ahead of its form, for the instructions it was
    /// built with.
    struct Ready: Sendable {
        let session: any AskSession
        let instructions: String
        let madeAt: ContinuousClock.Instant
    }

    /// `form`, filled in for `prompt`, on `ready` where that was made for it,
    /// before `deadline` and within `limit`.
    ///
    /// Throws a `Failure`, what the session threw, or `CancellationError` once
    /// the caller's task is cancelled.
    func fill(
        _ form: AskForm, for prompt: String, on ready: Ready? = nil, deadline: ContinuousClock.Instant
    ) async throws -> GeneratedContent {
        let seam = self.seam
        let made = ready.flatMap { $0.instructions == form.instructions ? $0.session : nil }
        let filled = try await AskDeadline.run(until: min(deadline, clock.now() + Self.limit), on: clock) {
            var session = made
            if session == nil { session = try await Self.session(for: form.instructions, from: seam) }
            guard let session else { throw Failure.noSession }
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

    /// A session made ready for a form with `instructions`, or nil where there
    /// is none to make.
    func ready(_ instructions: String, deadline: ContinuousClock.Instant) async -> Ready? {
        let (seam, clock) = (seam, clock)
        let made = try? await AskDeadline.run(until: deadline, on: clock) { () -> Ready? in
            guard let session = try await Self.session(for: instructions, from: seam) else { return nil }
            await session.prewarm(promptPrefix: "")
            return Ready(session: session, instructions: instructions, madeAt: clock.now())
        }
        return made ?? nil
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
