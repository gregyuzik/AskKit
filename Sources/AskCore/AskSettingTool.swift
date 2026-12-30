#if canImport(FoundationModels) && !os(tvOS)

public import FoundationModels
import os

/// `change_setting`: offers to turn one of the app's own settings on or off,
/// on a card the reader confirms.
///
///     AskToolGroup(conversationOnly: true, tools: [
///         AskSettingTool(Self.settings, context: context)
///     ])
///
/// It changes nothing itself. The card's yes reaches
/// `AskDomain.performWithUndo(_:)`, which hands it to the same list
/// (`AskSettingRequest.applyWithUndo(to:)`). Put the tool in a
/// `conversationOnly` group, as any tool that offers a card (`AskProposal`
/// says why).
///
/// **The schema is the limit.** The model fills in one of the list's ids and
/// on or off, so it can't name a setting the app left out, and the
/// instructions needn't say what it must not touch.
///
/// **No card where there is nothing to confirm**: a setting already as asked
/// says so, and one whose `refusal` answers says that instead.
nonisolated public struct AskSettingTool<Row: AskRow>: Tool {
    /// What the model fills in. `parameters` narrows `setting` to the ids of
    /// the tool's own list.
    @Generable
    nonisolated public struct Arguments: Sendable {
        /// The setting's `AskSetting.id`.
        public var setting: String
        /// True to turn it on, false to turn it off.
        public var on: Bool

        /// A call's arguments, for a test of an app's own list.
        public init(setting: String, on: Bool) {
            self.setting = setting
            self.on = on
        }
    }

    /// `change_setting`.
    public let name = AskSettingToolWords.name
    /// What the model reads to decide when to call the tool.
    public let description: String
    /// The arguments' schema, with `setting` a closed list of the settings'
    /// ids, described by the phrases of those that have one
    /// (`AskSetting.guide`).
    public let parameters: GenerationSchema

    private let settings: [AskSetting]
    private let context: AskToolContext<Row>

    /// A tool that offers changes to `settings`, and to nothing else.
    ///
    /// - Parameters:
    ///   - settings: the settings it may offer to change, each with an id of
    ///     its own. Leave the tool out of a session with none to offer.
    ///   - context: the session's, as `AskDomain.toolGroups(_:)` was handed it.
    ///   - description: when to call the tool, in one short English phrase.
    ///     Nil reads AskKit's own.
    public init(_ settings: [AskSetting], context: AskToolContext<Row>, description: String? = nil) {
        self.settings = settings
        self.context = context
        self.description = description ?? AskSettingToolWords.description
        self.parameters = AskSettingToolWords.parameters(Arguments.self, settings)
    }

    /// Offer the change, or say why there is none to offer.
    ///
    /// With no activity for the wait row: it reads a switch and is done, so
    /// there is no wait to name. The call still counts, which is what grounds
    /// the turn.
    @concurrent public func call(arguments: Arguments) async throws -> String {
        await context.withToolCall { _ in
            (await answer(to: arguments), report: nil)
        }
    }

    private func answer(to arguments: Arguments) async -> String {
        guard let setting = settings.first(where: { $0.id == arguments.setting }) else {
            return noCard(.notInTheList)
        }
        // Ahead of the switch: a reminder that can't arrive isn't "already on".
        if let line = await setting.refusal?(arguments.on) {
            return noCard(.refused(setting, line))
        }
        guard await setting.isOn() != arguments.on else {
            return noCard(.alreadySet(setting, on: arguments.on))
        }
        return await context.offer { try setting.proposal(on: arguments.on) }
    }

    /// Logs why there is no card, and returns what the model is told.
    private func noCard(_ why: AskSettingToolWords.NoCard) -> String {
        Logger(subsystem: AskBrand.subsystem(nil), category: "ask").notice("[offer] \(why.logLine, privacy: .public)")
        return why.text
    }
}

/// Every word of AskKit's the model reads from `change_setting`, in one place:
/// the tool's name and description, its arguments' schema, and what it says
/// where it offers nothing. The rest is the app's own (`AskSetting`), or what
/// `AskToolContext.offer(_:)` says of any card.
nonisolated enum AskSettingToolWords {
    static let name = "change_setting"

    /// Kabynyt's, measured on device: "Turn off daily suggestions." called the
    /// tool first, with the right setting and value, in 15 of 15 plans, 13 of
    /// them with these words (English, one question, 2026-12-13).
    static let description = "Offers to turn a setting the user names on or off."

    /// The schema of a call's arguments, `setting` one of the settings' ids.
    ///
    /// **Neither argument has a guide of AskKit's**: the names say it, and the
    /// measure above had none. `setting` is described only by the phrases the
    /// app gave, and only for the settings it gave one.
    static func parameters(_ arguments: any Generable.Type, _ settings: [AskSetting]) -> GenerationSchema {
        let guides = settings.compactMap { setting in setting.guide.map { "\(setting.id): \($0)" } }
        return GenerationSchema(type: arguments, properties: [
            GenerationSchema.Property(
                name: "setting", description: guides.isEmpty ? nil : guides.joined(separator: "; "),
                type: String.self, guides: [.anyOf(settings.map(\.id))]
            ),
            GenerationSchema.Property(name: "on", type: Bool.self)
        ])
    }

    /// Why a call offers no card: what the model is told, and what the log
    /// says.
    nonisolated enum NoCard: Sendable {
        /// The id isn't one of the app's, which only a model not held to the
        /// schema can write.
        case notInTheList
        /// The setting's own check answered with a line to say instead.
        case refused(AskSetting, String)
        /// The setting already is what was asked.
        case alreadySet(AskSetting, on: Bool)

        var text: String {
            switch self {
            case .notInTheList:
                // The id isn't repeated, since it could be anything.
                "That isn't a setting this app can change here, so nothing is offered."
            case .refused(_, let line):
                // Made safe as tool output and never cut: the end of it is
                // often what to do about it.
                AskPrompt.clamp(line, line.count)
            case .alreadySet(let setting, let on):
                // By the name on the app's settings screen, which the answer
                // repeats in the reader's language. "The … setting", since the
                // name can be a plural or a command.
                "The \(AskPrompt.clamp(setting.title, AskPrompt.shortClamp)) setting is already \(on ? "on" : "off"), so there is nothing to change."
            }
        }

        /// The setting by the app's own id, and never which way it was asked
        /// to go. An id outside the list is the model's own words, so it is
        /// left out.
        var logLine: String {
            switch self {
            case .notInTheList:
                "change_setting offered nothing: the id isn't in the app's list"
            case .refused(let setting, _):
                "change_setting offered nothing for \(setting.id): the app's check refused it"
            case .alreadySet(let setting, _):
                "change_setting offered nothing for \(setting.id): it is already as asked"
            }
        }
    }
}

#endif
