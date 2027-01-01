#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation

/// Every word the on-device model reads as it tells an order from a question
/// and fills in an order's values. In one place, and none of it API, so the
/// words can change with what is measured of them and no app has to.
///
/// In English, as all AskKit tells a model. The reader's language comes from
/// their own words, which the forms' text fields copy.
nonisolated enum AskPickWords {
    /// The id for what is no order for any action.
    static let none = "none"
    /// The id for taking back the last change a card made.
    static let undo = "undo"
    /// The id for taking back every change this chat's cards made.
    static let undoAll = "undo_all"
    /// The id for an answer to what the app just asked.
    static let answer = "answer"

    /// The two that take changes back, for the app's own card to do.
    static let undoIDs: Set = [undo, undoAll]

    /// The ids no action may have.
    static let reservedIDs = [none, undo, undoAll, answer]

    // MARK: The kind

    /// What a request is, told ahead of the pick by a form of its own
    /// (`AskKindForm`). The raw values are what the model chooses from.
    enum Kind: String, CaseIterable, Sendable {
        case wantsItDone = "wants_it_done"
        /// Only in an app that can go and look (`AskChatActions.goesAndLooks`).
        /// The nearest to a question, so it is an order only once it has been
        /// told for one again (`AskOrderTaker.run()`).
        case wantsACheck = "wants_a_check"
        case asksHow = "asks_how"
        case asksSomething = "asks_something"
        /// Only in an app that writes things down (`AskChatActions.writesDown`),
        /// and last, since ahead of the questions it took more of them. Close to
        /// a question on the same thing, so told again as the one before is.
        case tellsIt = "tells_it"

        var isOrder: Bool { self != .asksHow && self != .asksSomething }

        /// Those a request to a chat with `actions` can be.
        static func all(in actions: AskChatActions) -> [Kind] {
            allCases.filter { kind in
                switch kind {
                case .wantsACheck: actions.goesAndLooks
                case .tellsIt: actions.writesDown
                default: true
                }
            }
        }

        /// What it is, in a line. The examples are few and no app's: the model
        /// "may start to repeat your example" where one is long or complex
        /// (Apple's "Prompting an on-device foundation model", *Provide simple
        /// input-output examples*), and here it would be to take a request for
        /// what an example is.
        var line: String {
            switch self {
            case .wantsItDone:
                "they want the app to do, change, open or show something for them now. They can say it as a command, a polite \"can you\", a wish, a complaint or a plain remark on how it should be or what they no longer want"
            case .wantsACheck:
                "they tell the app to go and look at how something is doing: \"check the oven\", \"see if it works again\", \"have a look at it\", \"look up its status\""
            case .asksHow:
                "they ask how a thing is done in the app, whether they can do it or it can be done (\"can I\", \"can it\", \"is there a way\"), or what happens if they do it"
            case .asksSomething:
                "they ask a question: how something is now (\"is it back?\", \"is it broken, or is it just me?\", \"any trouble with it?\"), what happened, when, why, or what a thing means"
            case .tellsIt:
                "they tell the app a fact to keep: what they did, what happened, or where or how a thing is now (\"the keys are back\", \"I paid it on Monday\", \"the spare one is upstairs\")"
            }
        }
    }

    /// The instructions for telling the kind, which have none of the app's
    /// actions: beside a list of things to do, a request is taken for one of them.
    static func kindInstructions(for actions: AskChatActions) -> String {
        "A person writes this to an app. Say what they want of it.\n\n"
            + Kind.all(in: actions).map { "\($0.rawValue): \($0.line)" }.joined(separator: "\n")
    }

    // MARK: The pick

    /// The pick's instructions: the closed list, one line each. What each
    /// field is for is in the form's schema, which the prompt carries.
    ///
    /// - Parameter names: the actions to choose from, or nil for all of them.
    static func pickInstructions(for actions: AskChatActions, among names: [String]? = nil, afterAsking: Bool) -> String {
        let lines = ["\(none): only asks a question, wants no change"]
            + (afterAsking ? ["\(answer): answers what the app just asked them"] : [])
            + (names ?? actions.names).map { line(for: $0, in: actions) }
            + actions.uncovered.map(line(for:)) + [
                "\(undo): only says to undo the last change (\(AskOrderLines.undoThis))",
                "\(undoAll): says to undo everything, all the changes (\(AskOrderLines.undoThese))"
            ]
        return "Say which action the person asks the app for.\n\n" + lines.joined(separator: "\n")
    }

    /// The line of the action with this name: what it is in English, and in
    /// brackets its title, which has the words a reader of another language asks
    /// for it in. Several that share the name have one line, with each guide and
    /// each title once.
    private static func line(for name: String, in actions: AskChatActions) -> String {
        line(name, for: actions.offerable.filter { $0.name == name })
    }

    private static func line(_ name: String, for actions: [AskAnyAction]) -> String {
        let guides = actions.compactMap(\.guide).uniqued().joined(separator: "; "), titles = actions.map(\.title).uniqued().joined(separator: ", ")
        return "\(name): " + (guides.isEmpty ? titles : "\(guides) (\(titles))")
    }

    private static func line(for uncovered: AskUncoveredAction) -> String { "\(uncovered.id): \(uncovered.guide)" }

    // MARK: The second reading

    /// The instructions for telling which part of the app an order is for.
    static func partInstructions(for parts: [AskActionPart]) -> String {
        "Say which part of the app the person's request is for.\n\n" + parts.map { "\($0.id): \($0.line)" }.joined(separator: "\n")
    }

    /// What `section` is, in English, and in brackets its title, for the
    /// reason an action's is there. One the app said nothing of is what can be
    /// done in it.
    static func line(for section: AskActionSection, named names: [String]) -> String {
        (section.guide ?? names.map { $0.replacing("_", with: " ") }.joined(separator: ", ")) + (section.title.map { " (\($0))" } ?? "")
    }

    // MARK: The check

    /// The check's instructions: the action an order was read as, beside what
    /// the app said it can't do. Nothing else is in the list, so the model has
    /// only that to tell.
    static func checkInstructions(of name: String, in actions: AskChatActions) -> String {
        "Say what the person asks for.\n\n" + line(for: name, in: actions) + "\n\n" + actions.uncovered.map(line(for:)).joined(separator: "\n")
    }

    /// The instructions that tell all of the app's things from one of them,
    /// for actions of one name: each with what it says of itself.
    static func scopeInstructions(for actions: [AskAnyAction]) -> String {
        "Say what the person asks for.\n\n" + actions.map { line($0.id, for: [$0]) }.joined(separator: "\n")
    }

    /// What tells an order from a question, with the first few of the app's
    /// own actions to go by.
    static func kindGuide(for actions: AskChatActions) -> String {
        let few = actions.names.prefix(5).map { $0.replacing("_", with: " ") }
        let such = few.isEmpty ? "" : ", such as \(few.formatted(.list(type: .or).locale(Locale(identifier: "en_US"))))"
        return "order if they tell or ask the app to do something\(such); question if they want to know something, or how to do it"
    }

    static let thingGuide = "The thing it is about, as they named it, in their language"
    static let secondGuide = "The second action, if they ask for two; else none"

    // MARK: Several changes

    /// The instructions for writing out each change a request asks for
    /// (`AskChangesForm`).
    static let changesInstructions = """
        A person asks an app to do something, or tells it something to write down, maybe more than one thing at once. \
        Write each one as a request of its own, in their words and language. What they say once for all of them, such as \
        what to do, a name or a time, goes with each it was said for, and with no other. If there is only one, write that one alone.
        """
    /// Counted first, two are written as two: asked for the list alone, one that
    /// shares a time came back whole more often. The same done to two things is two
    /// but for an action that takes several at once.
    static func changesCountGuide(takesSeveral: Bool) -> String {
        "How many separate things they ask for or report, where the same for \(takesSeveral ? "several of their things is one" : "two of their things is two")"
    }
    static let changesGuide = "Each thing they ask for or report, in order, as a whole request, with the name of what it is about"
    /// The instructions for writing out what one action comes to for each of a few
    /// things.
    static let changeOfEachInstructions = """
        A person asks an app to do something to more than one of their things. Write what they ask for each of them as a request \
        of its own about that one alone, in their words and language, with all they said that goes for it, such as what to do or \
        for how long.
        """
    static func changeGuide(for title: String) -> String { "The request for \(title) alone" }

    /// What the thread was on, for "mute it" and "the other one too": the card
    /// it last offered, the titles its last answer was about, and what the app
    /// asked, each fenced as the app's data is in every prompt.
    ///
    /// The request comes last and is said to be the person's: one that stood
    /// bare after the rest was misread more often, in German most of all.
    static func pickPrompt(_ request: String, offered: String?, about titles: [String], asked: String?) -> String {
        func line(_ words: String, _ data: String?) -> String {
            data.map { "\(words): <rows>\(AskPrompt.clamp($0, AskPrompt.longClamp))</rows>\n" } ?? ""
        }
        return line("The last card offered", offered) + (AskContinuation.referentLine(titles) ?? "")
            + line("The app just asked them", asked) + "The person says: " + AskPrompt.fencedQuestion(request)
    }

    // MARK: Which of a few

    /// The ids of the actions the reader was offered, by their places, which is
    /// how they are spoken of: "the second one".
    static let places = ["first", "second", "third"]

    /// The instructions for telling which of those a typed answer means.
    static func choiceInstructions(for choices: [(id: String, title: String)]) -> String {
        "Say which of these the person means.\n\n" + choices.map { "\($0.id): \($0.title)" }.joined(separator: "\n") + "\n\(none): none of these"
    }

    // MARK: The values

    /// The instructions for filling in what `action` needs.
    static func valueInstructions(for action: AskAnyAction) -> String {
        "The person asks the app for this: \(action.guide ?? action.title). Fill in what they said."
    }

    /// The ids for which way a switch is wanted.
    static let turnOn = "turn_on", turnOff = "turn_off"

    /// The instructions for telling which way they want what `action` turns on
    /// or off. "Less of it" is for "the covers are too big", which names no way.
    static func wayInstructions(for action: AskAnyAction) -> String {
        """
        The person asks the app to change this setting: \(action.guide.map { "\($0) (\(action.title))" } ?? action.title).

        Say which they want.

        \(turnOn): they want it, or more of it
        \(turnOff): they don't want it, or less of it
        """
    }

    /// The ids for what becomes of a value that is taken away when it is left
    /// out (`AskNeed.optional(_:clearsWhenLeftOut:)`).
    static let change = "change", takeAway = "take_away"

    /// The instructions for telling whether they want `need` of `action` taken
    /// away, for a request that says no value of it: "correct what I paid" says
    /// none either.
    static func leavingOutInstructions(for action: AskAnyAction, _ need: AskAnyNeed) -> String {
        let name = need.name.replacing("_", with: " ")
        return """
        The person asks the app for this: \(action.guide ?? action.title).

        Say what they want of the \(name).

        \(change): they want to set, add, change or correct it
        \(takeAway): they want it removed, cleared, emptied or forgotten, so that there is none
        """
    }

    /// The instructions for telling which of `choices` they said of `need`, which
    /// `action` can do without.
    static func saidInstructions(for action: AskAnyAction, _ need: AskAnyNeed, _ choices: [AskChoice]) -> String {
        """
        The person asks the app for this: \(action.guide ?? action.title).

        Say which \(need.name.replacing("_", with: " ")) they ask for.

        \(none): they don't say which \(need.name.replacing("_", with: " "))
        \(choices.map { "\($0.id): \(AskPrompt.clamp($0.title, AskPrompt.shortClamp))" }.joined(separator: "\n"))
        """
    }

    /// The request, and what they answered where the app had to ask.
    static func valuePrompt(_ request: String, asked: String?, answer: String?) -> String {
        guard let answer else { return AskPrompt.fencedQuestion(request) }
        return AskPrompt.fencedQuestion(request) + "\nThe app then asked them: <rows>\(AskPrompt.clamp(asked ?? "", AskPrompt.longClamp))</rows>\n"
            + AskPrompt.fencedQuestion(answer)
    }

    /// What to write for `need`.
    static func guide(for need: AskAnyNeed) -> String {
        let name = need.name.replacing("_", with: " ")
        func named(_ kind: String) -> String { name == kind ? "The \(kind), as they named it" : "The \(kind) (\(name)), as they named it" }
        let what = switch need.kind {
        case .thing(let kind), .things(let kind, _): named(kind)
        case .onOff: "What they want it to be"
        case .choice(let choices): "Which they want: " + Self.list(of: choices)
        case .choices(let choices): "Each of these they want: " + Self.list(of: choices)
        case .number: "The number (\(name))"
        case .length, .lengthChoice: "How long, in their words"
        case .day: "The day, in their words"
        case .time: "The time, in their words"
        case .hours: "The hours, from when to when, in their words"
        case .text: need.namedKind.map(named) ?? "The \(name), in their words"
        }
        return what + ". Only if they say it."
    }

    private static func list(of choices: [AskChoice]) -> String {
        choices.map { "\($0.id) (\(AskPrompt.clamp($0.title, AskPrompt.shortClamp)))" }.joined(separator: ", ")
    }
}

#endif
