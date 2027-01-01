public import AskActions
import Foundation

/// One of the app's own on/off settings, which Ask may offer to change.
///
/// Write a list of them once, and give it to every half: `AskSettingTool`,
/// which offers a change on a card, and `AskSettingRequest`, whose
/// `applyWithUndo(to:)` makes it once the reader confirms and whose
/// `undo(_:in:)` puts it back.
///
///     static let settings = [
///         AskSetting(
///             id: "dailyPick",
///             title: String(localized: "Daily Pick"),
///             isOn: { Preferences.shared.dailyPick },
///             set: { Preferences.shared.setDailyPick($0) }
///         )
///     ]
///
/// **The list is all Ask can reach.** The model chooses from these ids and can
/// name nothing else, so leave out what a question should never change: a
/// purchase, a permission, anything that deletes.
///
/// **The closures run on the main actor**, where the app's own switch runs, so
/// they can read and write the same state it does. Both may suspend.
///
/// Behind no platform gate, like `AskProposal`, so the list can sit with the
/// settings it describes in code a watch or TV app shares.
nonisolated public struct AskSetting: Sendable, Identifiable {
    /// What the model picks and a saved card carries. Keep it for the
    /// setting's life: a card in an old chat whose id is gone fails when it is
    /// confirmed.
    public let id: String
    /// The setting's name exactly as the app's settings screen shows it, in
    /// the reader's language: the card's title.
    public let title: String
    /// A short English phrase telling the model which setting this is, such as
    /// "every alert", for an id that doesn't say. Nil adds nothing.
    public let guide: String?
    /// The card's SF Symbol.
    public let systemImage: String

    /// Whether the setting is on now. Public so an app's tests can check that
    /// each one reads the switch it names.
    public let isOn: @MainActor @Sendable () async -> Bool
    /// Turns the setting on or off, as the app's own switch does.
    let set: @MainActor @Sendable (Bool) async throws -> Void
    /// What to say instead of offering to turn the setting on or off. Public
    /// so an app's tests can ask its own check.
    public let refusal: (@MainActor @Sendable (Bool) async -> String?)?
    /// What a reader types to turn it on, and to turn it off (`titled(on:off:)`).
    private var typed: [(on: String, off: String)] = []

    /// A setting Ask may offer to change.
    ///
    /// - Parameters:
    ///   - id: what the model picks and a saved card carries.
    ///   - title: the name the app's settings screen shows.
    ///   - guide: a short English phrase for an id that doesn't say which
    ///     setting it is.
    ///   - systemImage: the card's SF Symbol.
    ///   - isOn: whether the setting is on now.
    ///   - set: turns it on or off, doing everything the app's own switch
    ///     does. A card that failed can be confirmed again, so it may be asked
    ///     for the value the setting already has. Throw `AskProposalFailure`
    ///     to give the card a line of the app's own.
    ///   - refusal: asked before every offer, with the value asked for. The
    ///     line it returns goes to the model in place of an offer, such as
    ///     that notifications are off for the app in the device's settings;
    ///     nil lets the offer go ahead. In English, to the person asking.
    public init(
        id: String,
        title: String,
        guide: String? = nil,
        systemImage: String = "gearshape",
        isOn: @escaping @MainActor @Sendable () async -> Bool,
        set: @escaping @MainActor @Sendable (Bool) async throws -> Void,
        refusal: (@MainActor @Sendable (Bool) async -> String?)? = nil
    ) {
        self.id = id
        self.title = title
        self.guide = guide
        self.systemImage = systemImage
        self.isOn = isOn
        self.set = set
        self.refusal = refusal
    }

    /// The same, with what a reader types to turn it on, and to turn it off, in
    /// their language.
    ///
    ///     AskSetting(id: "dailyPick", …)
    ///         .titled(on: String(localized: "Turn on the daily pick"), off: String(localized: "Turn off the daily pick"))
    ///
    /// Where a chat reads titles (`AskChatActions.readsTitles`), a request that is
    /// one of the two is the setting's card at once, with no model. Each call adds
    /// two more. The card is still titled with the setting's name. It is
    /// `AskAction.titled(on:off:)` on the setting's `action`.
    public func titled(on: String, off: String) -> AskSetting {
        var setting = self
        setting.typed.append((on, off))
        return setting
    }

    /// The card that offers to turn the setting on or off. Public so an app's
    /// tests can read it.
    public func proposal(on: Bool) throws -> AskProposal {
        try AskProposal(
            title: title,
            detail: Self.detail,
            actionLabel: Self.actionLabel(on: on),
            systemImage: systemImage,
            payload: AskSettingRequest(setting: id, on: on)
        )
    }

    /// The setting as an action, for an app that lists what it can do
    /// (`AskActionList`): under the setting's own id and title, said in the
    /// words its card has, and undone unless it was changed since.
    ///
    ///     static let actions = AskActionList {
    ///         lend
    ///         for setting in settings { setting.action }
    ///     }
    ///
    /// The card is still the setting's own, and a domain runs it from the list:
    ///
    ///     if let change = proposal.payload(as: AskSettingRequest.self) {
    ///         return try await actions.perform(change.actionRequest)
    ///     }
    ///
    /// `refusal` stays the tool's: its line is written for the model. Say the
    /// reader's with `setting.action.refusing { … }`.
    public var action: AskAction<Bool, AskRewrite<Bool>> {
        let action = AskAction(
            id: id, title: title, guide: guide, systemImage: systemImage, needs: .onOff(),
            button: { Self.actionLabel(on: $0) }, consequence: { _ in Self.detail },
            get: { [isOn] in await isOn() },
            set: { [set] on in
                do {
                    try await set(on)
                } catch let failure as AskProposalFailure {
                    throw failure.line.map { AskActionFailure($0) } ?? AskActionFailure()
                }
            },
            line: Self.line
        )
        return typed.reduce(action) { $0.titled(on: $1.on, off: $1.off) }
    }

    private static var detail: String {
        String(localized: "Changes this in Settings, where you can change it back any time.", bundle: #bundle,
               comment: "Detail on the Ask card that offers to turn one of the app's settings on or off. Settings is the app's own settings screen, not the system's. The setting's name is the card's title.")
    }

    /// What turns a setting on or off.
    static func actionLabel(on: Bool) -> String {
        on
            ? String(localized: "Turn On", bundle: #bundle,
                     comment: "Button on the Ask card that turns one of the app's settings on.")
            : String(localized: "Turn Off", bundle: #bundle,
                     comment: "Button on the Ask card that turns one of the app's settings off.")
    }

    /// What is said once a setting is as asked.
    static func line(on: Bool) -> String {
        on
            ? String(localized: "Turned On", bundle: #bundle,
                     comment: "Line on the Ask card once the reader confirmed turning one of the app's settings on.")
            : String(localized: "Turned Off", bundle: #bundle,
                     comment: "Line on the Ask card once the reader confirmed turning one of the app's settings off.")
    }
}

/// What a card that offers to change a setting carries: which one, and whether
/// to turn it on or off.
///
/// `AskDomain.performWithUndo(_:)` reads it back and applies it to the list
/// the tool was given, and `AskDomain.undo(_:of:)` puts the setting back:
///
///     if let request = proposal.payload(as: AskSettingRequest.self) {
///         return try await request.applyWithUndo(to: Self.settings)
///     }
///
///     if let request = proposal.payload(as: AskSettingRequest.self) {
///         return try await request.undo(performed, in: Self.settings)
///     }
///
/// A chat's file holds it as `{"kind":"setting","setting":"…","on":true}`. The
/// tag is what keeps it apart from an app's other payloads: `payload(as:)`
/// ignores the keys a type doesn't name, so one with no tag could read as
/// this. An app's payload types want a tag or a key of their own for the same
/// reason.
nonisolated public struct AskSettingRequest: Codable, Sendable, Equatable {
    /// The tag's one value: any other, or none, doesn't decode.
    private nonisolated enum Kind: String, Codable {
        case setting
    }

    private var kind = Kind.setting
    /// The setting's `AskSetting.id`, as a plain string, so a setting the app
    /// later drops fails its own card and not the chat it is in.
    public let setting: String
    /// True to turn it on, false to turn it off.
    public let on: Bool

    /// A request to turn the setting with this id on or off.
    public init(setting: String, on: Bool) {
        self.setting = setting
        self.on = on
    }

    /// Make the change, and return the line its card shows: "Turned On" or
    /// "Turned Off", in the reader's language.
    ///
    /// Throws `AskProposalFailure()` when `settings` has no setting with this
    /// id, as a card from an old chat may not, and whatever the setting's own
    /// change throws.
    ///
    /// **Safe to run twice**: it asks for a value, never a flip. It asks even
    /// when the setting already has that value, because a change that failed
    /// half done can leave the switch reading as asked, and only running it
    /// again finishes it.
    nonisolated(nonsending) public func apply(to settings: [AskSetting]) async throws -> String {
        guard let setting = settings.first(where: { $0.id == setting }) else { throw AskProposalFailure() }
        try await setting.set(on)
        return AskSetting.line(on: on)
    }

    /// The same change as a request for the setting's action
    /// (`AskSetting.action`), for the list of actions that has it.
    public var actionRequest: AskActionRequest {
        AskActionRequest(action: setting, values: ["on": .flag(on)])
    }

    /// What `apply(to:)` changed, for `undo(_:in:)` to put back: the value the
    /// setting had. The one it was given is the request's own.
    private nonisolated struct Undo: Codable {
        let was: Bool
    }

    /// Make the change as `apply(to:)` does, and return its line with what
    /// puts the setting back, which gives the card its Undo. A setting that
    /// had the value already has nothing to put back, and no Undo.
    nonisolated(nonsending) public func applyWithUndo(to settings: [AskSetting]) async throws -> AskPerformed {
        let was = await settings.first { $0.id == setting }?.isOn()
        let line = try await apply(to: settings)
        guard let was, was != on else { return AskPerformed(line) }
        return AskPerformed(line, undo: Undo(was: was))
    }

    /// Put the setting back as it was before `applyWithUndo(to:)`, and return
    /// nil, for the card to say "Undone".
    ///
    /// Does nothing for a setting changed since, and throws an
    /// `AskProposalFailure` whose line says so, in the reader's language.
    /// Throws one with no line when `settings` no longer has this setting, and
    /// whatever the setting's own change throws.
    nonisolated(nonsending) public func undo(_ performed: AskPerformed, in settings: [AskSetting]) async throws -> String? {
        guard let undo = performed.undo(as: Undo.self),
              let setting = settings.first(where: { $0.id == setting }) else { throw AskProposalFailure() }
        guard await setting.isOn() == on else {
            throw AskProposalFailure(line: String(
                localized: "This setting was changed since, so it was left as it is.", bundle: #bundle,
                comment: "Line on the Ask card when the reader chose Undo on a change to one of the app's settings, and the setting has been changed again since then, so Undo did nothing."
            ))
        }
        try await setting.set(undo.was)
        return nil
    }
}
