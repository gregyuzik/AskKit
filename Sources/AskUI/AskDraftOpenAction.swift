#if os(iOS) || os(macOS) || os(visionOS)

public import AskCore
public import SwiftUI

/// How the host opens something of its own for a proposal that hands off
/// (`AskProposalKind.handOff`).
///
/// The sibling of `AskItemOpenAction`, and for the same reason: the door out of
/// a thread belongs to the app, not to AskKit. That one opens a row the answer
/// stood on; this one opens what the answer offered: a host's editor for a new
/// item, seeded with a draft, the camera, a page of statistics, or, where the
/// reader named nothing to seed it with, a menu of things to add, opened with
/// nothing chosen.
///
/// **A payload may carry an intent and no data.** That last case is the shape
/// to know: "add an item" names nothing, so there is no seed, and the card's
/// whole content is which door to open. It still needs a payload, because a
/// host reads one by trying its request types in order, and an empty one
/// declares none of their keys: untagged, it decodes as every one of them. A
/// one-case `Kind` on each request is what keeps them apart.
///
/// **It carries the whole `AskProposal`, not an id**, which is the one place it
/// differs from its sibling. `AskItemOpenAction` erases its router's id type
/// because hosts disagree about what an id is and `@Entry` can't be generic. A
/// proposal is one concrete type, so there is nothing to erase: the host reads
/// `payload(as:)` for its own seed and is done. The seed is the domain's own
/// encoding either way, so nothing here has to know what is in it.
///
/// **Nothing is changed by the tap.** The host opens it and returns; what the
/// reader does there is theirs, and closing it isn't a failure. A router that
/// can say what came of it does, later, through the report it was handed
/// (`AskHandOffRouter`), and the card then says that. With one that can't
/// (`AskDraftRouter`) the card says what it opened rather than what came of it
/// (`AskProposalOutcome.handedOff`).
///
/// **Open, don't perform.** A host tempted to do the work here instead of
/// opening should propose `.perform` and implement `AskDomain.perform(_:)`,
/// which runs off the main actor, once at most for each yes.
///
/// **The host conforms a class, and the action holds it**, as its sibling
/// does (`AskItemOpenAction`): the verb lives on the host's own object, so the
/// action stores no closure, and two actions on one
/// router are equal. An action built in a body is the same opener on every
/// pass while its router is the same object; a new router draws every
/// confirmation card in the thread again. Keep the router in `@State` or on an
/// object the app holds.
nonisolated public struct AskDraftOpenAction: Sendable, Equatable {
    /// The host's router, compared by identity.
    private let router: any AskHandOffRouter

    /// An action that opens what a proposal hands off to through `router`.
    ///
    /// - Parameter router: The host's object that opens it: an
    ///   `AskHandOffRouter`, or an `AskDraftRouter`, which reports nothing.
    public init(_ router: some AskHandOffRouter) {
        self.router = router
    }

    /// Opens what `proposal` hands off to, with nothing listening for what
    /// comes of it. A host's own control that stands for the card asks the
    /// store instead (`AskConversationStore.openProposal(_:with:undoManager:)`),
    /// which records it on the turn.
    @MainActor
    public func callAsFunction(_ proposal: AskProposal) {
        _ = open(proposal, reporting: AskHandOffReport())
    }

    /// Opens what `proposal` hands off to, and says whether `report` will say
    /// what came of it.
    @MainActor
    func open(_ proposal: AskProposal, reporting report: AskHandOffReport) -> AskHandOffOpening {
        router.open(proposal, reporting: report)
    }

    /// Two actions are the same opener when they hold the same router.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.router === rhs.router
    }
}

/// A router whose hand-offs report nothing: it opens an editor or a page, and
/// the card says that it was opened and no more.
///
/// For a card that says what came of it, conform to `AskHandOffRouter` itself.
/// One class can be this and an `AskItemRouter`: a proposal isn't `Hashable`,
/// so its `open(_:)` never names an item router's `RowID`.
@MainActor
public protocol AskDraftRouter: AskHandOffRouter {
    /// Opens the editor the proposal names, seeded from its payload where it
    /// carries one, and returns without waiting for the reader.
    ///
    /// - Parameter proposal: The proposal the reader confirmed, whose
    ///   `payload(as:)` holds the domain's own seed.
    func open(_ proposal: AskProposal)
}

extension AskDraftRouter {
    /// Opens it with `open(_:)`, and lets the report go.
    public func open(_ proposal: AskProposal, reporting report: AskHandOffReport) -> AskHandOffOpening {
        open(proposal)
        return .opened
    }
}

extension EnvironmentValues {
    /// Set by a host whose domain proposes hand-offs. **Nil means there is
    /// nowhere to go**, and the card's action is disabled rather than offering
    /// a tap that does nothing, the same bargain `askItemOpener` strikes for
    /// an inert tile. Not Now stays live.
    ///
    /// A host whose domain only ever proposes `.perform` never sets it, and
    /// nothing about its cards changes.
    @Entry public var askDraftOpener: AskDraftOpenAction?
}

#endif
