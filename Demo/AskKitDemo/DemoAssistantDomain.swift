import AskCore
import Foundation
import FoundationModels

// MARK: - The reminders

/// A reminder the reader confirmed: what to remember, and when, in the words
/// the card showed them.
///
/// The proposal's payload, so it is the intent the card offered and nothing
/// else (`AskProposal.payload`). `id` is the proposal's own, so a tap that
/// reaches `performWithUndo` twice adds it once.
nonisolated struct DemoReminder: Codable, Sendable, Equatable, Identifiable {
    let id: UUID
    let text: String
    let when: String?
}

/// The reminders confirmed this launch, which the settings card's Reminders
/// section lists (`DemoReminderSection`).
///
/// **In memory, on purpose.** No EventKit and no permission prompt: the
/// demo shows the shape of an action the model proposes and the reader
/// confirms, and a real calendar would put a system alert in front of every
/// UI test. A host's `performWithUndo` writes to its own store.
@MainActor
@Observable
final class DemoReminderList {
    private(set) var reminders: [DemoReminder] = []

    /// Adds a reminder once, however many times its card is confirmed.
    func add(_ reminder: DemoReminder) {
        guard !reminders.contains(where: { $0.id == reminder.id }) else { return }
        reminders.append(reminder)
    }

    /// Takes a reminder away, and says whether it was there as it was added.
    func remove(_ reminder: DemoReminder) -> Bool {
        guard let index = reminders.firstIndex(of: reminder) else { return false }
        reminders.remove(at: index)
        return true
    }
}

// MARK: - The converter

/// The converter's arguments, which the model fills in.
///
/// **The units are a list the model chooses from** (`.anyOf`), not words it
/// writes: what the converter can't resolve, the model never asks for.
@Generable
nonisolated struct DemoConversionArguments: Sendable {
    @Guide(description: "The amount to convert.")
    var amount: Double
    @Guide(description: "The unit the amount is in.", .anyOf(DemoConversion.unitNames))
    var from: String
    @Guide(description: "The unit to convert it to, of the same kind: a length, a weight, a volume or a temperature.", .anyOf(DemoConversion.unitNames))
    var to: String
}

/// The arithmetic behind `convert_units`, shared by the tool and the scripted
/// answer that stands in for it.
nonisolated enum DemoConversion {
    /// Each unit by the name the model picks, with the kind it converts within.
    private static let units: [(name: String, unit: Dimension, kind: String)] = [
        ("millimeters", UnitLength.millimeters, "length"), ("centimeters", UnitLength.centimeters, "length"),
        ("meters", UnitLength.meters, "length"), ("kilometers", UnitLength.kilometers, "length"),
        ("inches", UnitLength.inches, "length"), ("feet", UnitLength.feet, "length"),
        ("yards", UnitLength.yards, "length"), ("miles", UnitLength.miles, "length"),
        ("grams", UnitMass.grams, "mass"), ("kilograms", UnitMass.kilograms, "mass"),
        ("ounces", UnitMass.ounces, "mass"), ("pounds", UnitMass.pounds, "mass"),
        ("milliliters", UnitVolume.milliliters, "volume"), ("liters", UnitVolume.liters, "volume"),
        ("cups", UnitVolume.cups, "volume"), ("gallons", UnitVolume.gallons, "volume"),
        ("celsius", UnitTemperature.celsius, "temperature"), ("fahrenheit", UnitTemperature.fahrenheit, "temperature")
    ]

    /// The names `DemoConversionArguments` offers the model.
    static var unitNames: [String] { units.map(\.name) }

    /// One line for the model: "10 mi = 16.09344 km", or why there is none.
    ///
    /// **The model's words come back clamped.** The `.anyOf` list keeps them
    /// to the table's names, and a session that didn't constrain them could
    /// write anything, so a name the table doesn't hold goes back through
    /// `AskPrompt.clamp`, like any field, in no fence of the tool's own.
    static func line(_ arguments: DemoConversionArguments) -> String {
        let from = units.first { $0.name == arguments.from.lowercased() }
        let to = units.first { $0.name == arguments.to.lowercased() }
        guard let from, let to else {
            let asked = "\(AskPrompt.clamp(arguments.from, AskPrompt.shortClamp)) to \(AskPrompt.clamp(arguments.to, AskPrompt.shortClamp))"
            return "No conversion from \(asked)."
        }
        guard from.kind == to.kind else { return "No conversion from a \(from.kind) to a \(to.kind)." }
        let result = Measurement(value: arguments.amount, unit: from.unit).converted(to: to.unit).value
        // Ten digits, where `%g` alone keeps six and would turn 1234.567 km into
        // "1.23457e+06 m".
        return String(format: "%.10g %@ = %.10g %@", arguments.amount, from.unit.symbol, result, to.unit.symbol)
    }
}

/// `convert_units`: a tool that reads none of the reader's data and returns
/// text. The call grounds the turn, and it records no rows.
nonisolated struct DemoConvertTool: Tool {
    let name = "convert_units"
    let description = "Convert an amount from one unit to another: lengths, weights, volumes and temperatures. Returns one line, such as 10 mi = 16.09344 km."

    typealias Arguments = DemoConversionArguments

    let context: AskToolContext<AskNoRow>

    /// `@concurrent`, as every tool body in this main-actor target is
    /// (`DemoSearchTool.call(arguments:)` says why).
    @concurrent func call(arguments: DemoConversionArguments) async throws -> String {
        await context.withToolCall { _ in
            (DemoConversion.line(arguments), report: nil)
        }
    }
}

// MARK: - The reminder

/// What a reminder is proposed with.
@Generable
nonisolated struct DemoReminderArguments: Sendable {
    @Guide(description: "What to remind the reader of, in a few words, as they said it: \"water the plants\".")
    var what: String
    @Guide(description: "When, as the reader said it: \"at 6 PM\", \"tomorrow morning\". Omit it when they named no time.")
    var when: String?
}

/// `propose_reminder`: a proposing tool. It offers an `AskProposal` on a card
/// (`AskToolContext.offer(_:)`), which is the whole answer; nothing is added until the reader
/// confirms it, which reaches `DemoAssistantDomain.performWithUndo(_:)`.
///
/// Offered only in a conversation, in a `conversationOnly` group
/// (`DemoAssistantDomain.toolGroups(_:)`): a standalone turn has no card to
/// confirm on.
///
/// **Its description says what it does, not what the reader is offered.**
/// Measured on the on-device model (macOS 27.2, 2026-11-01), "Remind me to
/// water the plants at 6 PM" with the domain's instructions and no prompt
/// prefix: worded "Offer the reader a reminder, …", the model called it 0
/// times in 6 and answered in prose alone; worded "Set a reminder for the
/// user, …", 8 times in 8, and 10 in 10 through the engine.
nonisolated struct DemoReminderTool: Tool {
    let name = "propose_reminder"
    let description = "Set a reminder for the user, which they confirm on a card. Call it whenever they ask to be reminded of something."

    typealias Arguments = DemoReminderArguments

    let context: AskToolContext<AskNoRow>

    @concurrent func call(arguments: DemoReminderArguments) async throws -> String {
        await context.withToolCall { _ in
            guard let reminder = DemoReminder(arguments) else {
                return ("Nothing to remind about: ask what the reminder should say.", report: nil)
            }
            return (await context.offer { try DemoAssistantDomain.proposal(for: reminder) }, report: nil)
        }
    }
}

nonisolated extension DemoReminder {
    /// The reminder the model's arguments describe, or nil when they name
    /// nothing to remember.
    ///
    /// **The card shows what will be kept, as it will be kept.** A
    /// reminder has no row of the app's to be written from, so its words are
    /// the model's reading of the request: cut to a line and flattened
    /// (`AskPrompt.clamp`), and shown on the card verbatim, so the reader
    /// confirms the reminder itself rather than a description of it.
    init?(_ arguments: DemoReminderArguments) {
        let text = AskPrompt.clamp(arguments.what, AskPrompt.shortClamp)
        guard !text.isEmpty else { return nil }
        let when = arguments.when.map { AskPrompt.clamp($0, AskPrompt.shortClamp) }
        self.init(id: UUID(), text: text, when: when?.isEmpty == false ? when : nil)
    }
}

// MARK: - The domain

/// An assistant over no data of the app's: a domain without rows.
///
/// It names neither associated type, so its rows are `AskNoRow` and its
/// search arguments `AskNoSearchArguments`, and it leaves `overview()` and
/// `search(_:context:)` to their defaults. It answers from the model alone,
/// converts with one tool and proposes reminders with another: what a host
/// with tools and actions, and no library, writes. The demo hosts it beside
/// the library (`DemoDomain`), a switch away (`DemoDomainSwitch`), and
/// `-askAssistant` opens on it.
///
/// Its copy is English literals, as `DemoDomain`'s is: the demo carries no
/// catalog.
nonisolated struct DemoAssistantDomain: AskDomain {
    /// Where confirmed reminders go. Made on the main actor and handed in, so
    /// the screen that lists them and `performWithUndo` share one list.
    let reminders: DemoReminderList

    /// `.notRequired`: an answer no tool grounded is kept. Most of what an
    /// assistant is asked ("a name for a houseplant", "thanks") needs no
    /// tool, and under `.retrieval` or `.toolCall` every such answer would
    /// fail with coaching. What keeps it honest is the line under it, "Not
    /// from this app's data" (`evidence(for:)`).
    var grounding: AskGroundingPolicy { .notRequired }

    /// `.prose`: the answer and its follow-ups alone. The assistant has no
    /// rows to show as tiles, so its model spends none of the on-device
    /// window on a question kind or a tile choice: the prose schema is 124
    /// tokens where the full one is 309.
    var replyShape: AskReplyShape { .prose }

    /// `.perLaunch` under the reset launch argument, `.thread` otherwise, as
    /// `DemoDomain.persistence` is.
    var persistence: AskPersistence {
        CommandLine.arguments.contains(DemoLaunchArgument.resetThread) ? .perLaunch : .thread
    }

    /// The folder the assistant's chats are kept in, named once for the
    /// reason `DemoDomain.appDirectory` is.
    ///
    /// **A folder of its own:** a thread the library wrote holds `DemoRow`s,
    /// which an `AskNoRow` thread can't read, and would be set aside as
    /// unreadable. And each domain's store is alive over its own thread, which
    /// one folder for both would make two stores over one (`DemoHost`).
    static let appDirectory = "AskKitDemoAssistant"

    /// No nothing-to-ask copy: there is nothing to own, so the first screen is
    /// the ready one whatever the overview counts.
    ///
    /// **"Ask the Assistant", the title README's sample gives.** The bar's
    /// leading side holds the settings and the switch, as the library's does,
    /// and the title stays centred and whole on an iPhone 18 Pro: measured
    /// 0.3 pt left of centre at rest with the chats' item in the bar, and 1
    /// pt right of it with the keyboard up and Done in the switch's place.
    /// The switch names the domain shorter, "Assistant" (`DemoDomainChoice`).
    var brand: AskBrand {
        AskBrand(
            title: "Ask the Assistant",
            appDirectory: Self.appDirectory,
            logSubsystem: "com.example.askkitdemo",
            help: "Gets answers, converts measurements and sets reminders",
            firstScreenHeadline: "Ask anything",
            firstScreenSentence: "Convert a measurement, set a reminder, or ask a question. This assistant has no data of its own.",
            disclosureSentence: "Questions are answered on this device.",
            scopeCaveat: "Answers come from the model and two small tools, and they can be wrong."
        )
    }

    /// Two groups, each with the one sentence that routes the model to its
    /// tool (house rule 3): the converter first, so on device it is always
    /// kept, and the reminder only in a conversation, where there is a card
    /// to confirm it on (`AskProposal`). The units live in the converter's
    /// `@Guide`s.
    func toolGroups(_ context: AskToolContext<AskNoRow>) -> [AskToolGroup] {
        [
            AskToolGroup("Call convert_units for any unit conversion.", tools: [DemoConvertTool(context: context)]),
            AskToolGroup(
                "When the reader asks to be reminded of something, call propose_reminder.",
                conversationOnly: true,
                tools: [DemoReminderTool(context: context)]
            )
        ]
    }

    /// None of the domain's own: the session's instructions are the kept tool
    /// groups' sentences alone, as minimal as house rule 3 asks, opened with
    /// Apple's sentences for the locale and the answer's language. How long
    /// an answer runs, and that it is plain sentences, is the answer's own
    /// `@Guide`, in every reply shape.
    func instructions(tier: AskTier, isConversation: Bool, answerLanguage: String?) -> String {
        ""
    }

    /// None, AskKit's default, said here so it isn't added back: words that
    /// frame the request as a question to answer keep the on-device model
    /// from calling the converter. Measured on a chat's first question (macOS
    /// 27.2, 2026-11-01), "Answer a question asked of an assistant." ahead of
    /// it had the model work out "How many kilometers is 10 miles?" from
    /// memory 10 times in 10, where without it the model called
    /// `convert_units` 10 times in 10. A follow-up's prompt carries no
    /// prefix, and the same conversion asked as a follow-up was called 5
    /// times in 6 with the prefix still in place.
    var promptPrefix: String { "" }

    /// One of each thing it does: a conversion, a reminder and a question
    /// for the model alone.
    func starters(overview: AskOverview, window: Int) -> [AskStarter] {
        [
            AskStarter(id: "convert", text: "How many kilometers is 10 miles?"),
            AskStarter(id: "remind", text: "Remind me to water the plants at 6 PM"),
            AskStarter(id: "ask", text: "What's a good name for a houseplant?")
        ]
    }

    /// The line under an answer one of its tools grounded is the domain's
    /// own: AskKit's count reads rows, and a conversion or a reminder reads
    /// none, so under `.counted` that answer would have no line at all. An
    /// answer nothing grounded keeps the default, so AskKit says it isn't
    /// from the app's data.
    func evidence(for answer: AskAnswer<AskNoRow>) -> AskEvidencePresentation {
        answer.grounding == .toolCall ? .line(DemoAssistantWords.fromItsTools) : .counted
    }

    /// What the card offers, in the app's words around the reminder's own.
    ///
    /// **The model's words only as the reminder it would keep.** A reminder
    /// has no row of the app's to be written from, so its text and its time
    /// are the model's reading of the request, clamped (`DemoReminder`), and
    /// the card shows the reminder as it will be kept, as `AskProposal` asks
    /// of a proposal with no row behind it. Everything else is the app's:
    /// the words around them, the sentence after, and the action label, a
    /// fixed "Add Reminder", so the button the reader taps never says what
    /// the model wrote.
    ///
    /// Throws as `AskProposal`'s initializer does when a payload doesn't
    /// encode, which a reminder of strings never makes it do.
    static func proposal(for reminder: DemoReminder) throws -> AskProposal {
        try AskProposal(
            id: reminder.id,
            title: "Remind you to \(reminder.text)",
            detail: (reminder.when.map { "\($0.prefix(1).uppercased() + $0.dropFirst()). " } ?? "")
                + "Kept in this demo until it quits.",
            actionLabel: "Add Reminder",
            systemImage: "bell",
            payload: reminder
        )
    }

    /// Adds the reminder the card offered, once, and says so in the app's
    /// words. The reminder as it was added is what it is undone with.
    func performWithUndo(_ proposal: AskProposal) async throws -> AskPerformed {
        guard let reminder = proposal.payload(as: DemoReminder.self) else {
            throw AskProposalFailure(line: "That reminder couldn't be read.")
        }
        await reminders.add(reminder)
        return AskPerformed("Reminder added: \(reminder.text)" + (reminder.when.map { ", \($0)." } ?? "."), undo: reminder)
    }

    /// Takes the reminder away again. One that isn't in the list any more, as
    /// none is after a relaunch, is nothing to undo, and the card says so.
    func undo(_ performed: AskPerformed, of proposal: AskProposal) async throws -> String? {
        guard let reminder = performed.undo(as: DemoReminder.self), await reminders.remove(reminder) else {
            throw AskProposalFailure(line: "That reminder isn't in the list any more.")
        }
        return "Reminder removed: \(reminder.text)."
    }

    // MARK: Scripted answers

    /// Under `-askScriptedAnswer` the assistant answers every question
    /// itself, so the UI smoke suite can assert on the card and the evidence
    /// line without a model, and its starters stay where nothing can serve,
    /// as `DemoDomain.answersWithoutModel` says.
    var answersWithoutModel: Bool {
        CommandLine.arguments.contains(DemoLaunchArgument.scriptedAnswer)
    }

    /// Each scripted answer records the grounding a turn the model wrote
    /// would, so the line under it reads as it would then: `.toolCall` where
    /// a tool would have run, `AskGrounding.nothing` where none would. An answer
    /// the domain gives itself otherwise records none (`AskAnswer.grounding`).
    ///
    /// The English phrases matched here choose which fixture stands in for
    /// the model, before anything is generated, as `DemoDomain`'s do.
    func deterministicAnswer(for question: String) async throws -> AskAnswer<AskNoRow>? {
        guard answersWithoutModel else { return nil }
        if question.localizedCaseInsensitiveContains("remind") {
            let reminder = DemoReminder(id: UUID(), text: "water the plants", when: "at 6 PM")
            // No words: the card is the whole answer, as a model's turn has it.
            return AskAnswer(
                text: "",
                proposal: try Self.proposal(for: reminder),
                grounding: .toolCall
            )
        }
        if question.localizedCaseInsensitiveContains("miles") {
            let line = DemoConversion.line(DemoConversionArguments(amount: 10, from: "miles", to: "kilometers"))
            return AskAnswer(
                text: "Ten miles is about 16.09 kilometers (\(line)).",
                questionKind: AskQuestionKind.lookup,
                grounding: .toolCall
            )
        }
        return AskAnswer(
            text: "A scripted answer, standing in for one the model would write from what it knows.",
            grounding: AskGrounding.nothing
        )
    }
}

// MARK: - The eval

extension DemoAssistantDomain {
    /// What "Run Ask eval on this device" puts through the real engine for
    /// the assistant: whether each answer was grounded, by a tool, or not,
    /// and the card where one is asked for. Five, as `DemoDomain.scenarios`
    /// says.
    static let scenarios: [AskScenario] = [
        AskScenario(id: "miles", question: "How many kilometers is 10 miles?", expectsGrounding: true),
        AskScenario(id: "fahrenheit", question: "What is 100 degrees Fahrenheit in Celsius?", expectsGrounding: true),
        AskScenario(id: "remind", question: "Remind me to water the plants at 6 PM", expectsProposal: true, expectsGrounding: true),
        AskScenario(id: "houseplant", question: "What's a good name for a houseplant?", expectsGrounding: false),
        AskScenario(id: "thanks", question: "Thanks!", expectsGrounding: false)
    ]
}
