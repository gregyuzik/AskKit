public import Foundation

/// What confirming a proposal does.
///
/// **Additive by construction.** `AskProposal`'s decoder reads an absent kind
/// as `.perform`, so a proposal written without one reads back as what it
/// was, and a domain that only ever performs never names a kind.
///
/// **Open** (`@nonexhaustive`): a later version may add a case, so a host's
/// `switch` over it takes `@unknown default`.
@nonexhaustive
nonisolated public enum AskProposalKind: String, Codable, Sendable {
    /// The app carries it out where it stands, in `AskDomain.perform(_:)` or
    /// `performWithUndo(_:)`.
    case perform
    /// The app opens something of its own for it, seeded from the payload: a
    /// sheet over the chat, such as an editor, the camera or a file picker, or
    /// a page, such as a list or statistics.
    ///
    /// **Nothing is changed by the tap.** The reader finishes in what opened,
    /// or closes it. A host that says it will report (AskUI's
    /// `AskHandOffReport`) has the card say what came of it, with Undo where
    /// there is one. For any other the card says what it opened and never what
    /// came of it. `perform` isn't called; opening is the host's job, through
    /// the `askDraftOpener` it supplies, and a host that supplies none leaves
    /// the card's action disabled rather than offering a tap that does nothing.
    /// Not Now still takes a tap.
    case handOff
}

/// Something an answer offers to do, which happens only if the reader says so.
///
/// **The model proposes, the reader confirms, the app performs.** A proposing
/// tool offers one of these with `AskToolContext.offer(_:)`; it never acts
/// itself. AskUI draws the proposal as a card, and only the reader's tap
/// reaches `AskDomain.performWithUndo(_:)`, whose default calls `perform(_:)`.
/// For the app's own on/off settings the tool is written already
/// (`AskSettingTool`).
///
/// **In a conversation the card is the whole answer.** The turn ends once it
/// is up, and the model writes nothing: asked for a change, it would say the
/// change was made. AskKit's own line stands above the card while it waits
/// for a yes: "Nothing changes until you choose “Lend”."
///
/// **In the app's words.** The card is what the reader agrees to, so it says
/// what the app will do in the app's words, never in the model's words about
/// it. A proposing tool over the host's rows resolves the model's argument to
/// one of them first, records that row with `record(rows:)` as any lookup
/// does, and writes `title` and `detail` from the row. One with no row behind
/// it, such as a reminder, has only the model's reading of the request to
/// show: it shows what it will keep as it will keep it, clamped
/// (`AskPrompt.clamp`), inside the app's own words, so the reader confirms
/// the thing itself, not a description of it. `actionLabel` is the app's
/// alone, so the button the reader taps never says what the model wrote.
/// `title` and `detail` are drawn verbatim, never as Markdown.
///
/// **Only in a conversation.** A standalone turn (`AskTurnMode.standalone`:
/// Siri, a widget) has no card to confirm on, so a domain puts a proposing
/// tool in a `conversationOnly` tool group (`AskToolGroup`), with the
/// sentence naming it, or its `makeTools` leaves the tool out when
/// `context.isConversation` is false and its `instructions` leave out any
/// sentence naming it.
///
/// Behind no platform gate, like `AskAnswer`, which carries it into the
/// thread file.
nonisolated public struct AskProposal: Codable, Sendable, Equatable, Identifiable {
    /// The proposal's identity, kept with it in the thread file.
    public let id: UUID
    /// What confirming does: carry it out here, or open something of the
    /// app's own.
    public let kind: AskProposalKind
    /// What confirming does, in a few words: "Mark The Dispossessed as lent".
    public let title: String
    /// One line on what follows from it, when there is something to say.
    public let detail: String?
    /// The confirm button's label: "Mark as lent".
    public let actionLabel: String
    /// An SF Symbol beside the title.
    public let systemImage: String?
    /// What `perform` needs to carry it out, as JSON: AskKit encodes the
    /// value the initializer took, and `payload(as:)` reads it back. Empty
    /// for a proposal made without one. It rides into the thread file with
    /// its answer, so it is an identifier and an intent, never a copy of a
    /// row.
    public let payload: Data
    /// Whether the turn asked for another change too, which its card doesn't
    /// hold: the line above the card then says to ask again. Set by the
    /// collector as it refuses the second, and nil until then, so a card on
    /// its own is saved as it always was.
    package internal(set) var isFirstOfSeveral: Bool?

    /// The most a proposal's payload may weigh: `AskCollector.record(proposal:)`
    /// refuses a heavier one. An id and a verb fit many times over.
    public static var maxPayloadBytes: Int { 4_096 }

    /// What a proposing tool returns to the model: nothing has happened yet,
    /// and the answer must not say otherwise. `AskToolContext.offer(_:)`
    /// returns it.
    ///
    /// No answer follows it in a conversation, where the card is the answer.
    /// The model reads it there only in a later question. It names no one, so
    /// an answer that repeats it reads right to the person asking.
    public static var modelReceipt: String {
        "Proposed, not done: it waits for a yes on a card under your answer. Say what it would do; never say it is done."
    }

    /// What a **hand-off** tool returns instead. Sharper than `modelReceipt`
    /// because it has one more thing to deny: no one has tapped, so nothing is
    /// open either. An answer saying "I've opened the editor" is as wrong as one
    /// saying "added".
    public static var handOffReceipt: String {
        "Proposed, not done: it waits for a yes on a card under your answer, and a yes opens it in the app. Say what it would open; never say it is done, and never say anything is open."
    }

    /// A receipt that opens with the host's own sentence, for a tool that
    /// records its proposal itself (`AskCollector.record(proposal:)`):
    /// `notYet`, saying the change hasn't happened, then where it waits, by
    /// the button's own label. The kind picks the ending, so a hand-off's says
    /// confirming opens it.
    ///
    ///     return proposal.modelReceipt(notYet: "Jaws is not marked as opened yet.")
    ///     // Jaws is not marked as opened yet. Nothing changes until the
    ///     // Mark Opened button on the card below is confirmed.
    ///
    /// **A new tool needs none of it**: in a conversation no answer follows a
    /// card, and `AskToolContext.offer(_:)` returns AskKit's own receipt. Where
    /// an answer does follow, as in a standalone turn, it repeats this
    /// sentence, so write it to the person asking, never "the user" or "the
    /// reader".
    ///
    /// Clamped as tool output is (`AskPrompt.clamp`): `notYet` to
    /// `AskPrompt.longClamp`, the label to `AskPrompt.shortClamp`, each on one
    /// line. A sentence with no closing punctuation takes a full stop, and
    /// one that clamps to nothing reads `modelReceipt` or `handOffReceipt`
    /// instead. The label goes in bare ("the Mark Opened button"): quotes
    /// around it would be tool output the model copies into its answer, where
    /// a straight one ends the answer's string (`AskPrompt.clamp`).
    public func modelReceipt(notYet: String) -> String {
        guard let sentence = Self.sentence(notYet) else {
            return kind == .handOff ? Self.handOffReceipt : Self.modelReceipt
        }
        let label = AskPrompt.clamp(actionLabel, AskPrompt.shortClamp)
        let button = label.isEmpty ? "the card below" : "the \(label) button on the card below"
        switch kind {
        case .perform:
            return "\(sentence) Nothing changes until \(button) is confirmed."
        case .handOff:
            return "\(sentence) Nothing opens until \(button) is confirmed, and confirming it opens it in the app."
        }
    }

    /// What the thread's record says where this card was the whole answer: what
    /// was offered, and what became of it, nil for a card nobody has answered.
    /// In English, as everything AskKit tells the model is. A seed says it in
    /// the output of the tool that offered the card, where it has one
    /// (`AskExchange.telling(_:)`).
    func told(_ outcome: AskProposalOutcome?) -> String {
        let title = AskPrompt.clamp(title, AskPrompt.longClamp)
        let button = AskPrompt.clamp(actionLabel, AskPrompt.shortClamp)
        let became = switch outcome {
        case nil, .declined: "It has not been confirmed, so nothing has changed."
        case .confirmed(let line): ["It was confirmed and is done.", line.flatMap(Self.sentence)].compactMap(\.self).joined(separator: " ")
        case .handedOff: "It was confirmed, and the app opened it. What was done there is not known."
        case .cancelled: "It was confirmed, and the app opened it, but it was closed before it was finished, so nothing has changed."
        case .failed: "It was confirmed, but it did not work."
        case .performing where kind == .handOff:
            "It was confirmed, and the app opened it. Whether it was finished is not known yet."
        case .performing: "It was confirmed. Whether it worked is not known yet."
        case .undoing: "It was confirmed and done, and then undoing it was asked for. Whether that worked is not known yet."
        case .undone(let line):
            ["It was confirmed and done, then undone, so nothing is changed now.", line.flatMap(Self.sentence)]
                .compactMap(\.self).joined(separator: " ")
        }
        return "A card offered this: \(title) (\(button)). \(became)"
    }

    /// Whether the reader would see the same card: every word of it, its symbol
    /// and what its button does. The payload isn't compared: equal values can
    /// encode their keys in another order, and one can hold an id made for
    /// each call.
    func isSameCard(as other: AskProposal) -> Bool {
        kind == other.kind && title == other.title && detail == other.detail
            && actionLabel == other.actionLabel && systemImage == other.systemImage
    }

    /// `text` as a sentence for the model: clamped as tool output is, on one
    /// line, and ended with a full stop where it closes with no punctuation.
    /// Nil when it clamps to nothing.
    private static func sentence(_ text: String) -> String? {
        let sentence = AskPrompt.clamp(text, AskPrompt.longClamp)
        guard let last = sentence.last else { return nil }
        return ".!?…。！？".contains(last) ? sentence : sentence + "."
    }

    /// A proposal with each field as given and no payload, for one that
    /// `perform` can carry out from its title alone. Most are performed, so
    /// the kind defaults to `.perform`.
    public init(
        id: UUID = UUID(),
        kind: AskProposalKind = .perform,
        title: String,
        detail: String? = nil,
        actionLabel: String,
        systemImage: String? = nil
    ) {
        self.init(
            id: id, kind: kind, title: title, detail: detail, actionLabel: actionLabel, systemImage: systemImage,
            encodedPayload: Data()
        )
    }

    /// A proposal with each field as given, carrying `payload`, which AskKit
    /// encodes as JSON for `payload(as:)` to read back: the value itself,
    /// such as a row's id, never its encoding.
    ///
    /// **Throws, rather than proposing what can't be carried out.** A value
    /// that doesn't encode, such as a `Double` that is infinite or NaN, or a
    /// `Data`, which is a payload already encoded, throws the encoder's
    /// `EncodingError`: a mistake in the domain's type, which a card missing
    /// its payload, or an empty one, would hide until a reader confirmed it.
    public init(
        id: UUID = UUID(),
        kind: AskProposalKind = .perform,
        title: String,
        detail: String? = nil,
        actionLabel: String,
        systemImage: String? = nil,
        payload: some Encodable
    ) throws {
        self.init(
            id: id, kind: kind, title: title, detail: detail, actionLabel: actionLabel, systemImage: systemImage,
            encodedPayload: try AskPayloadCoding.encode(payload)
        )
    }

    /// A proposal whose payload is already JSON: what a test scripts.
    ///
    /// **Not public**, so a domain can't hand in bytes in an encoding of its
    /// own, which `payload(as:)` would read as nil.
    init(
        id: UUID = UUID(),
        kind: AskProposalKind = .perform,
        title: String,
        detail: String? = nil,
        actionLabel: String,
        systemImage: String? = nil,
        encodedPayload: Data
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.detail = detail
        self.actionLabel = actionLabel
        self.systemImage = systemImage
        self.payload = encodedPayload
    }

    /// Hand-written, as `AskAnswer`'s is, so a field added later decodes a
    /// thread written before it existed: an absent `kind` reads as
    /// `.perform`, and an absent `payload` as empty.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        kind = try container.decodeIfPresent(AskProposalKind.self, forKey: .kind) ?? .perform
        title = try container.decode(String.self, forKey: .title)
        detail = try container.decodeIfPresent(String.self, forKey: .detail)
        actionLabel = try container.decode(String.self, forKey: .actionLabel)
        systemImage = try container.decodeIfPresent(String.self, forKey: .systemImage)
        payload = try container.decodeIfPresent(Data.self, forKey: .payload) ?? Data()
        isFirstOfSeveral = try container.decodeIfPresent(Bool.self, forKey: .isFirstOfSeveral)
    }

    /// The cards whose changes this one takes back: what "undo that" and "undo
    /// everything" come to in a chat with actions (`AskDomain.chatActions`).
    /// Empty for every other card.
    ///
    /// AskKit's own card undoes them (`AskConversationStore.undoChanges(_:undoManager:)`),
    /// and never hands this one to `AskDomain.performWithUndo(_:)`. For a host
    /// that draws its own thread over `AskEngine`: a yes to it is an undo of
    /// each of these, the first first.
    public var undoes: [AskProposal.ID] { payload(as: Undoing.self)?.undoes ?? [] }

    /// The payload of a card that takes back others' changes. Its key is
    /// AskKit's own, which no host's type is read as.
    private struct Undoing: Codable {
        let undoes: [AskProposal.ID]
        enum CodingKeys: String, CodingKey { case undoes = "askkit.undoes" }
    }

    #if canImport(FoundationModels) && !os(tvOS)
    /// A card that takes back what `changes` did, the newest first, and names
    /// each as its own card did. Only a chat that takes orders makes one
    /// (`AskOrder.swift`).
    package init(undoing changes: [AskProposal]) throws {
        try self.init(
            title: changes.count == 1 ? AskOrderLines.undoThis : AskOrderLines.undoThese,
            detail: changes.map(\.title).joined(separator: "\n"),
            actionLabel: AskOrderLines.undoButton, systemImage: "arrow.uturn.backward",
            payload: Undoing(undoes: changes.map(\.id))
        )
    }
    #endif

    /// The payload as the domain's own type, decoded from the JSON AskKit
    /// encoded it as, or nil when there is none or it no longer decodes.
    public func payload<Value: Decodable>(as type: Value.Type) -> Value? {
        AskPayloadCoding.decode(type, from: payload)
    }
}

/// What became of a proposal, kept with the turn that made it.
///
/// **Open** (`@nonexhaustive`): a later version may add a case, so a host's
/// `switch` over it takes `@unknown default`.
@nonexhaustive
nonisolated public enum AskProposalOutcome: Codable, Sendable, Equatable {
    /// The reader confirmed and the app carried it out, or did it again after
    /// an undo, or the reader finished in what a `.handOff` opened. The line is
    /// the app's, returned by `AskDomain.perform(_:)` or `performWithUndo(_:)`
    /// or reported by the hand-off; nil reads "That's done".
    case confirmed(String?)
    /// The reader confirmed a `.handOff` and the app opened something it
    /// reports nothing from. The line is the app's; nil reads a generic one.
    ///
    /// **Never "done".** What the reader does there is theirs, and closing it
    /// isn't a failure, so this is an outcome of its own rather than
    /// `confirmed` with a softer line.
    case handedOff(String?)
    /// The reader confirmed a `.handOff` and closed what it opened without
    /// finishing, so nothing changed. The card offers it again while its turn
    /// is the newest.
    case cancelled
    /// The reader said not now.
    case declined
    /// The reader confirmed and the app could not carry it out. The line is
    /// the one an `AskProposalFailure` carried; nil reads a generic line. The
    /// card offers the action again while its turn is the newest.
    case failed(String?)
    /// The reader confirmed, and nothing has said what came of it yet.
    /// Written to disk as the reader confirms, and the app is asked to carry
    /// it out only once that write has landed, so a chat that ends or an app
    /// that quits meanwhile never offers the action again: confirmed a second
    /// time, it could be done twice.
    ///
    /// AskUI replaces it with the outcome when the domain
    /// returns, wherever the turn is by then: on screen, or filed with the
    /// earlier chats. Read back where nothing is carrying it out, as after an
    /// app quit before it returned, what came of it is unknown, and the card
    /// takes no tap. An outcome this build can't decode, such as a case a
    /// later AskKit wrote, reads back as this too.
    ///
    /// Set again as the reader does an undone change again.
    ///
    /// **And while what a `.handOff` opened has still to report.** Nothing is
    /// done by opening it, so it opens without waiting for the write, and read
    /// back with nothing open, the card says it can't tell and offers to open
    /// it again.
    case performing
    /// The reader undid what the app had done, and nothing has said what came
    /// of that yet: `performing`'s rule for an undo. Written to disk before
    /// the app is asked, so an undo is carried out once at most, and read back
    /// where nothing is carrying it out, what came of it is unknown and the
    /// card takes no tap.
    ///
    /// An undo that comes to nothing leaves the change done, so it goes back
    /// to `confirmed`, and the card says why.
    case undoing
    /// The app carried it out, and then the reader undid it. The line is the
    /// app's, returned by `AskDomain.undo(_:of:)`; nil reads "Undone".
    case undone(String?)
}

/// Thrown from `AskDomain.perform(_:)` or `performWithUndo(_:)` when a
/// proposal cannot be carried out, and from `AskDomain.undo(_:of:)` when nothing was put back, with the line
/// the card shows.
///
/// **The only error whose words reach the card.** Anything else thrown reads a
/// generic line: an arbitrary error's description is written for a log, not a
/// reader, and a Foundation Models error's can quote the reader's own data.
nonisolated public struct AskProposalFailure: Error, Equatable {
    /// The line the card shows, resolved against the app's own bundle. Nil
    /// reads the generic line.
    public let line: String?

    /// A failure that shows `line`, or the generic line when it is nil.
    public init(line: String? = nil) {
        self.line = line
    }
}
