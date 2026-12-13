import Foundation

/// One of the app's own on/off settings, which Ask may offer to change.
///
/// Write a list of them once, and give it to both halves: `AskSettingTool`,
/// which offers a change on a card, and `AskSettingRequest.apply(to:)`, which
/// makes it once the reader confirms.
///
///     static let settings = [
///         AskSetting(
///             id: "dailyPick",
///             title: String(localized: "Daily Pick"),
///             stillOn: "The daily pick is still on.",
///             stillOff: "The daily pick is still off.",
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
    /// The sentence that says the setting is on, in English and the app's own
    /// words: "Notifications are still on." An answer to "turn them off" opens
    /// with it, since nothing has changed yet.
    public let stillOn: String
    /// The sentence that says the setting is off: "Notifications are still
    /// off." An answer to "turn them on" opens with it.
    public let stillOff: String

    /// Whether the setting is on now.
    let isOn: @MainActor @Sendable () async -> Bool
    /// Turns the setting on or off, as the app's own switch does.
    let set: @MainActor @Sendable (Bool) async throws -> Void
    /// What to say instead of offering to turn the setting on or off.
    let refusal: (@MainActor @Sendable (Bool) async -> String?)?

    /// A setting Ask may offer to change.
    ///
    /// Write `stillOn` and `stillOff` to the person asking, whole sentences
    /// that name the setting and never "the user": the model repeats them
    /// (`AskProposal.modelReceipt(notYet:)` has why). They are sentences of the
    /// app's own because a name and "is still on" don't always make one:
    /// "Quiet hours are still respected."
    ///
    /// - Parameters:
    ///   - id: what the model picks and a saved card carries.
    ///   - title: the name the app's settings screen shows.
    ///   - guide: a short English phrase for an id that doesn't say which
    ///     setting it is.
    ///   - systemImage: the card's SF Symbol.
    ///   - stillOn: the sentence that says the setting is on.
    ///   - stillOff: the sentence that says the setting is off.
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
        stillOn: String,
        stillOff: String,
        isOn: @escaping @MainActor @Sendable () async -> Bool,
        set: @escaping @MainActor @Sendable (Bool) async throws -> Void,
        refusal: (@MainActor @Sendable (Bool) async -> String?)? = nil
    ) {
        self.id = id
        self.title = title
        self.guide = guide
        self.systemImage = systemImage
        self.stillOn = stillOn
        self.stillOff = stillOff
        self.isOn = isOn
        self.set = set
        self.refusal = refusal
    }

    /// The card that offers to turn the setting on or off.
    func proposal(on: Bool) throws -> AskProposal {
        try AskProposal(
            title: title,
            detail: String(localized: "Changes this in Settings, where you can change it back any time.", bundle: #bundle,
                           comment: "Detail on the Ask card that offers to turn one of the app's settings on or off. Settings is the app's own settings screen, not the system's. The setting's name is the card's title."),
            actionLabel: on
                ? String(localized: "Turn On", bundle: #bundle,
                         comment: "Button on the Ask card that turns one of the app's settings on.")
                : String(localized: "Turn Off", bundle: #bundle,
                         comment: "Button on the Ask card that turns one of the app's settings off."),
            systemImage: systemImage,
            payload: AskSettingRequest(setting: id, on: on)
        )
    }
}

/// What a card that offers to change a setting carries: which one, and whether
/// to turn it on or off.
///
/// `AskDomain.perform(_:)` reads it back and applies it to the list the tool
/// was given:
///
///     if let request = proposal.payload(as: AskSettingRequest.self) {
///         return try await request.apply(to: Self.settings)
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
        return on
            ? String(localized: "Turned On", bundle: #bundle,
                     comment: "Line on the Ask card once the reader confirmed turning one of the app's settings on.")
            : String(localized: "Turned Off", bundle: #bundle,
                     comment: "Line on the Ask card once the reader confirmed turning one of the app's settings off.")
    }
}
