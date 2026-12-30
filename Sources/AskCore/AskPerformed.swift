import AskActions
public import Foundation
import os

/// What carrying out a proposal did: the line its card shows, and what takes
/// the change back where it can be taken back.
///
/// `AskDomain.performWithUndo(_:)` returns one, and what a card opened reports
/// one as it finishes (AskUI's `AskHandOffReport`). AskKit keeps it with the turn,
/// in the chat's file, and hands it to `AskDomain.undo(_:of:)` when the reader
/// chooses Undo, for as long as the chat is kept: after a relaunch, and in an
/// earlier chat opened again.
///
///     let was = try await library.shelf(of: book)
///     try await library.move(book, to: .lent)
///     return AskPerformed("Marked as lent.", undo: ShelfUndo(was: was, wrote: .lent))
///
/// **The undo value says what the change wrote as well as what was there.**
/// An undo can come long after, when the reader or another device has changed
/// the same thing since. A host that compares what is there with what it wrote
/// puts nothing back over a later edit (`AskDomain.undo(_:of:)`).
///
/// Behind no platform gate, like `AskProposal`.
nonisolated public struct AskPerformed: Sendable {
    /// The most an undo value may weigh as JSON: 8 MiB, as
    /// `AskActionUndo.maxBytes`.
    public static var maxUndoBytes: Int { AskActionUndo.maxBytes }

    /// The line the card shows, in the app's words, or nil for "That's done".
    public let line: String?
    /// What takes the change back, as JSON, or nil for a change with no undo.
    let encodedUndo: Data?

    /// A change that can't be undone: its card shows `line` and no Undo.
    public init(_ line: String?) {
        self.init(line, encodedUndo: nil)
    }

    /// A change that can be undone with `undo`, which AskKit encodes as JSON
    /// for `undo(as:)` to read back: ids and the values to put back.
    ///
    /// A value heavier than a card should carry, such as every item a bulk
    /// change moved, is kept in a file of its own beside the chats, which goes
    /// when the chat does. It is written before the card says that the change is
    /// done.
    ///
    /// **Never throws, unlike a proposal's payload**: the change is made by
    /// now, and a card that said it wasn't would be untrue. A value that
    /// doesn't encode, or weighs more than `maxUndoBytes`, is
    /// left out, so the card shows no Undo, and logged as a fault: it is a
    /// mistake in the domain's type.
    public init(_ line: String?, undo: some Encodable) {
        let logger = Logger(subsystem: AskBrand.subsystem(nil), category: "ask")
        do {
            let encoded = try AskPayloadCoding.encode(undo)
            guard encoded.count <= Self.maxUndoBytes else {
                logger.fault("""
                    an undo value of \(encoded.count) bytes is over the \(Self.maxUndoBytes) AskKit keeps, \
                    so its card shows no Undo
                    """)
                self.init(line)
                return
            }
            self.init(line, encodedUndo: encoded)
        } catch {
            logger.fault("an undo value doesn't encode, so its card shows no Undo: \(AskStoredFile.tag(for: error), privacy: .public)")
            self.init(line)
        }
    }

    init(_ line: String?, encodedUndo: Data?) {
        self.line = line
        self.encodedUndo = encodedUndo
    }

    /// Whether the change can be undone: it was made with an undo value that
    /// AskKit could keep.
    public var hasUndo: Bool { encodedUndo != nil }

    /// The undo value as the domain's own type, or nil when there is none or
    /// it no longer decodes.
    public func undo<Value: Decodable>(as type: Value.Type) -> Value? {
        encodedUndo.flatMap { AskPayloadCoding.decode(type, from: $0) }
    }
}

/// What a turn keeps of its change besides the outcome: what takes it back,
/// and how far the undos and redos of it have got.
///
/// **Beside `AskProposalOutcome`, not in it**, so a chat this build saves
/// opens in one that has never heard of undo: that build reads a done change
/// as done, and drops a key it doesn't know. A turn whose change has no undo
/// has no record, and its file is as it was before there was one.
nonisolated package struct AskUndoRecord: Codable, Sendable, Equatable {
    /// What an undo or a redo that came to nothing said.
    nonisolated package struct Refusal: Codable, Sendable, Equatable {
        /// The app's line, or nil for a generic one.
        package let line: String?

        package init(line: String?) { self.line = line }
    }

    /// The undo value `AskPerformed` carried, or nil once it is used, or where
    /// it is in a file of its own (`kept`).
    package var value: Data?
    /// The file that holds an undo value too heavy for the turn
    /// (`AskUndoFiles`), or nil once it is used. A build from before there were
    /// any drops it, and shows no Undo.
    package var kept: UUID?
    /// How many undos and redos have been asked for. Of two copies of a turn
    /// the one that has been asked more is the later
    /// (`AskProposalState.isFurther(_:than:)`).
    package var asked = 0
    /// The line the card showed as the one that is out was asked for, which
    /// it shows meanwhile, and again where that comes to nothing.
    package var line: String?
    /// What the last one said, where it came to nothing. Nil from the moment
    /// another is asked for.
    package var refusal: Refusal?

    package init(value: Data?, kept: UUID? = nil, asked: Int = 0, line: String? = nil, refusal: Refusal? = nil) {
        self.value = value
        self.kept = kept
        self.asked = asked
        self.line = line
        self.refusal = refusal
    }

    /// Decodes field by field, so a damaged one, or one a newer build writes
    /// another way, costs only itself.
    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        value = (try? container.decodeIfPresent(Data.self, forKey: .value)) ?? nil
        kept = (try? container.decodeIfPresent(UUID.self, forKey: .kept)) ?? nil
        asked = ((try? container.decodeIfPresent(Int.self, forKey: .asked)) ?? nil) ?? 0
        line = (try? container.decodeIfPresent(String.self, forKey: .line)) ?? nil
        refusal = (try? container.decodeIfPresent(Refusal.self, forKey: .refusal)) ?? nil
    }
}

/// Where a turn's proposal stands: its outcome and its undo record, which
/// change together and are saved together.
///
/// The rules of a yes, an undo and a redo are here, apart from the store that
/// saves them and the card that shows them.
nonisolated package struct AskProposalState: Sendable, Equatable {
    package var outcome: AskProposalOutcome
    package var undo: AskUndoRecord?

    package init(_ outcome: AskProposalOutcome, undo: AskUndoRecord? = nil) {
        self.outcome = outcome
        self.undo = undo
    }

    /// Whether the app has been asked for something and nothing says yet what
    /// came of it: a yes, an undo or a redo.
    package var isOut: Bool { outcome == .performing || outcome == .undoing }

    /// Whether the change is done and can be undone.
    package var canUndo: Bool {
        if case .confirmed = outcome { undo?.value != nil || undo?.kept != nil } else { false }
    }

    /// Whether the change was undone and can be done again.
    package var canRedo: Bool {
        if case .undone = outcome { true } else { false }
    }

    /// What `AskDomain.undo(_:of:)` is handed: the change as it was made.
    package var performed: AskPerformed? {
        guard let undo else { return nil }
        return AskPerformed(undo.line, encodedUndo: undo.value)
    }

    /// This change with its undo value in the file named `id`, and not in the
    /// turn.
    package func keepingItsUndo(in id: UUID) -> Self {
        var state = self
        state.undo?.value = nil
        state.undo?.kept = id
        return state
    }

    // MARK: Asked for

    /// This change with an undo of it asked for, or nil where there is nothing
    /// to undo.
    package var askedToUndo: Self? {
        guard canUndo, case .confirmed(let line) = outcome, let undo else { return nil }
        return Self(.undoing, undo: AskUndoRecord(value: undo.value, kept: undo.kept, asked: undo.asked + 1, line: line))
    }

    /// This change with a redo of it asked for, or nil where it wasn't undone.
    package var askedToRedo: Self? {
        guard case .undone(let line) = outcome else { return nil }
        return Self(.performing, undo: AskUndoRecord(value: nil, asked: (undo?.asked ?? 0) + 1, line: line))
    }

    // MARK: What came of it

    /// A yes or a redo that was out, now that the app has done it.
    package func done(_ performed: AskPerformed) -> Self {
        let asked = undo?.asked ?? 0
        let record = AskUndoRecord(value: performed.encodedUndo, asked: asked)
        return Self(.confirmed(performed.line), undo: performed.hasUndo || asked > 0 ? record : nil)
    }

    /// An undo that was out, now that the app has put things back.
    package func undone(_ line: String?) -> Self {
        Self(.undone(line), undo: AskUndoRecord(value: nil, asked: undo?.asked ?? 0))
    }

    /// What was out, now that the app has said it did nothing, with its line.
    ///
    /// A first yes fails, and its card offers the action again. An undo leaves
    /// the change done and still able to be undone, and a redo leaves it
    /// undone: each back to what the card said before, with why beneath it.
    package func cameToNothing(_ line: String?) -> Self {
        guard let undo, undo.asked > 0 else { return Self(.failed(line)) }
        let before: AskProposalOutcome = outcome == .undoing ? .confirmed(undo.line) : .undone(undo.line)
        return Self(before, undo: AskUndoRecord(
            value: undo.value, kept: undo.kept, asked: undo.asked, refusal: .init(line: line)
        ))
    }

    /// An undo that was out, now that the file its value was in has gone: the
    /// change stands for good, and the card says so and offers none again.
    package func canNoLongerBeUndone(_ line: String) -> Self {
        var state = cameToNothing(line)
        state.undo?.value = nil
        state.undo?.kept = nil
        return state
    }

    // MARK: Two copies of one turn

    /// Whether this is further on than `other`, another copy's of the same
    /// turn: nil for a card nobody has answered.
    ///
    /// The copy that has been asked for more undos and redos is the later. Of
    /// two asked the same, a failure is offered again, as is a hand-off closed
    /// unfinished, so every other outcome is further. One that is still out is
    /// further than a failure too: the failure can be the attempt before the
    /// reader confirmed again, and offered again on it, the action could be
    /// done twice. So a copy that says something is out wins over a failure,
    /// and gives way only to what came of it.
    static func isFurther(_ state: Self?, than other: Self?) -> Bool {
        (state?.undo?.asked ?? 0, stage(of: state?.outcome)) > (other?.undo?.asked ?? 0, stage(of: other?.outcome))
    }

    private static func stage(of outcome: AskProposalOutcome?) -> Int {
        switch outcome {
        case nil: 0
        case .failed, .cancelled: 1
        case .performing, .undoing: 2
        case .confirmed, .undone, .handedOff, .declined: 3
        }
    }

    /// Whether this, what came of something asked for, is what `waiting` has
    /// been waiting on: the same turn's, out, and asked for no later.
    ///
    /// **Or says more than the first word of a hand-off did.** What one opened
    /// can fail and then finish, as a form whose first save didn't go through,
    /// or finish though it said it was closed. The change is made by then, so
    /// a card that still offered it would have it made twice.
    package func settles(_ waiting: Self?) -> Bool {
        guard let waiting, (waiting.undo?.asked ?? 0) <= (undo?.asked ?? 0) else { return false }
        if waiting.isOut { return true }
        return switch (waiting.outcome, outcome) {
        case (.cancelled, .confirmed), (.failed, .confirmed), (.declined, .confirmed): true
        case (.cancelled, .failed), (.failed, .failed): true
        default: false
        }
    }
}
