#if os(iOS) || os(macOS) || os(visionOS)

public import AskCore
public import SwiftUI

/// What the card under a proposing answer shows
/// (`AskConversationStore.proposalPhase(for:)`).
///
/// **Open** (`@nonexhaustive`): a later version may add a case, so a host's
/// `switch` over it takes `@unknown default`.
@nonexhaustive
nonisolated public enum AskProposalPhase: Equatable, Sendable {
    /// Waiting for the reader: the action, and Not Now.
    case awaiting
    /// The reader confirmed and the app is carrying it out.
    case performing
    /// Carried out. The app's line, or nil for "That's done".
    case done(String?)
    /// The reader confirmed a hand-off and the app opened something it reports
    /// nothing from. The app's line, or nil for a generic one. It never becomes
    /// `done`: what the reader does there never comes back.
    case handedOff(String?)
    /// The reader confirmed a hand-off, and what the app opened has still to
    /// say what came of it (`AskHandOffReport`). The card says that it was
    /// opened, and while `canOpenAgain`, which holds as `canRetry` does, offers
    /// to open it again: what never reports would otherwise leave the card with
    /// no tap for good.
    case handingOff(canOpenAgain: Bool)
    /// The reader closed what a hand-off opened before finishing there, and
    /// nothing changed. `canRetry` as for `failed`.
    case cancelled(canRetry: Bool)
    /// A hand-off was opened, and nothing says what came of it: the app quit
    /// with it open. The card says that it can't tell, and unlike
    /// `outcomeUnknown` offers the action again while `canRetry`: opening it
    /// does nothing by itself, and the reader sees there what is done.
    case handOffUnknown(canRetry: Bool)
    /// The reader said not now.
    case declined
    /// The app couldn't carry it out. The app's line, or nil for a generic
    /// one. `canRetry` holds while the turn is the newest and nothing else is
    /// being asked, and the action is then offered again.
    case failed(String?, canRetry: Bool)
    /// Left unanswered when the reader asked something else.
    case notDone
    /// The reader chose Undo and the app is putting back what the card did,
    /// whose line, nil for "That's done", the card still shows.
    case undoing(String?)
    /// Undone. The app's line, or nil for "Undone".
    case undone(String?)
    /// The app put nothing back: what the card did, whose line is `done`,
    /// still stands, and the card says why beneath it, in the app's line or a
    /// generic one where that is nil. Undo is offered again, unless what it
    /// needs has gone (`AskConversationStore.canUndoProposal(_:)`).
    case undoFailed(String?, done: String?)
    /// The reader chose Undo, and nothing says what came of it: the app quit
    /// before it could. It takes no tap, as `outcomeUnknown` doesn't, and the
    /// line of what the card did stays.
    case undoUnknown(String?)
    /// The reader chose Redo, and the app is making an undone change again.
    /// The line is the one that said it was undone.
    case redoing(String?)
    /// The app couldn't make an undone change again: it is still undone, whose
    /// line is `undone`, and the card says why beneath it.
    case redoFailed(String?, undone: String?)
    /// The reader confirmed, and nothing says what came of it: the app was
    /// asked to carry it out and quit before it said, so the turn was read
    /// back with the perform still out (`AskProposalOutcome.performing`). It
    /// takes no tap, since confirmed again it could be done twice, and the
    /// card says that it can't tell.
    case outcomeUnknown

    /// Whether the card's buttons, its yes and Not Now, do anything. Undo is
    /// asked about apart (`AskConversationStore.canUndoProposal(_:)`).
    public var takesATap: Bool {
        switch self {
        case .awaiting: true
        case .failed(_, let canRetry), .cancelled(let canRetry), .handOffUnknown(let canRetry): canRetry
        case .performing, .done, .undoing, .undone, .undoFailed, .undoUnknown, .redoing, .redoFailed,
             .handedOff, .handingOff, .declined, .notDone, .outcomeUnknown: false
        }
    }

    /// Whether the card offers to open again what it has open.
    var canOpenAgain: Bool { self == .handingOff(canOpenAgain: true) }

    /// Whether the app has been asked for something and hasn't said what came
    /// of it, so the card has no outcome to say yet.
    var isUnderWay: Bool {
        switch self {
        case .performing, .undoing, .redoing, .handingOff: true
        default: false
        }
    }
}

/// The card under an answer that offers to do something: what it would do,
/// the reader's yes or not now, and Undo once it is done.
///
/// **Nothing here acts.** The buttons call back, the store asks the domain,
/// and the card shows what came of it. The title and detail are the app's own
/// words about its own rows (`AskProposal`), drawn verbatim.
///
/// **Confirming forks on the proposal's kind, and the fork is here rather than
/// in the store.** A `.perform` goes to `AskDomain.performWithUndo(_:)` by way
/// of `onConfirm`. A `.handOff` never reaches the domain: `onOpen` hands the
/// store the host's `askDraftOpener`, which is an environment value and so read
/// here. For the same reason the enabling test is here
/// too: `AskProposalPhase.takesATap` can't see whether a host wired an opener,
/// so a hand-off with nowhere to go has its action disabled rather than
/// offering a tap that does nothing. Not Now stays live: saying no needs
/// nowhere to go (`AskConfirmationTaps`).
///
/// **Content, so `AskAnswerCard`**: a fill and a hairline, never glass.
///
/// **The status line keeps the buttons' room.** Once there is nothing left to
/// tap, the buttons leave and the line takes the height they had, so a card
/// that settles above the question the reader has just asked does not move
/// the thread under them. They leave rather than fade: a button at zero
/// opacity is still in the accessibility tree, and VoiceOver still lands on
/// it. Only what a tap came to nothing over adds a line: what offers
/// the action again, on the newest turn, over its buttons, and an undo or a
/// redo that did nothing, under the line of what still stands.
///
/// **Undo stands beside what the card did**, in the button height it has kept,
/// and leaves with the change it undid. Beside a hand-off that is still open
/// stands the button that opens it again.
struct AskConfirmationCard: View {
    let proposal: AskProposal
    let phase: AskProposalPhase
    /// Whether what the card did can be undone
    /// (`AskConversationStore.canUndoProposal(_:)`).
    var canUndo = false
    let accent: Color
    /// Whether the reader said yes, not now or Undo on this card and is waiting on
    /// what came of it, so the outcome line takes VoiceOver's focus once it
    /// is there (`AskConversationStore.proposalOutcomeFocus`). The store's
    /// rather than this card's: a question asked meanwhile drops it, and a
    /// card rebuilt while the app worked still takes it.
    let awaitsOutcome: Bool
    /// The outcome line's place in the thread, which scrolls to it as it comes
    /// (`AskScrollFollow.outcomeArrived(of:)`).
    let outcomePlace: AskOutcomePlace
    /// Handed the window's undo manager, which the change goes on once it is
    /// made. Read here rather than captured by whoever builds the card, which
    /// can be a row SwiftUI skips since the window came to have one.
    let onConfirm: (UndoManager?) -> Void
    /// Handed the window's undo manager, for `onConfirm`'s reason.
    var onUndo: (UndoManager?) -> Void = { _ in }
    /// Handed the host's opener for a hand-off, whether the tap was on the
    /// button that opens it again, and the window's undo manager, for
    /// `onConfirm`'s reason.
    let onOpen: (AskDraftOpenAction, _ again: Bool, UndoManager?) -> Void
    let onDecline: () -> Void
    /// The outcome line has been asked to take the focus `awaitsOutcome`
    /// waited for, so the store can let the request go.
    let onOutcomeFocused: () -> Void
    /// VoiceOver's focus has landed on the outcome line, which VoiceOver
    /// reads then, handed the line's words (`AskSpeechLedger`).
    let onOutcomeHeard: (String) -> Void

    /// Where a hand-off goes. Nil in a host that wired none, which disables
    /// the action rather than dropping the reader's tap.
    @Environment(\.askDraftOpener) private var draftOpener

    @Environment(\.undoManager) private var undoManager
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// How tall the buttons were while they were shown, Undo's row included.
    @State private var buttonsHeight: CGFloat?
    /// Whether the outcome has come and its line is to take VoiceOver's focus:
    /// a request that the line, once it is in the accessibility tree, takes
    /// and clears.
    @State private var focusesOutcome = false
    /// VoiceOver's focus on the outcome line.
    @AccessibilityFocusState private var outcomeIsFocused: Bool

    /// Which of the two buttons take a tap.
    private var taps: AskConfirmationTaps {
        AskConfirmationTaps(phase: phase, kind: proposal.kind, hasDraftOpener: draftOpener != nil)
    }

    /// The reader's yes, down whichever of the two paths this proposal is on.
    /// `onConfirm` asks the store to wait on the outcome for the focus.
    private func confirm() {
        switch proposal.kind {
        case .perform:
            onConfirm(undoManager)
        case .handOff:
            open(again: false)
        }
    }

    private func open(again: Bool) {
        guard let draftOpener else { return }
        onOpen(draftOpener, again, undoManager)
    }

    var body: some View {
        AskAnswerCard {
            VStack(alignment: .leading, spacing: 10) {
                header
                if let status, phase.takesATap {
                    statusLabel(status.line, systemImage: status.systemImage)
                } else if let status {
                    settled(status)
                        .frame(minHeight: buttonsHeight, alignment: .leading)
                }
                if status == nil || phase.takesATap {
                    buttons
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { buttonsHeight = $0 }
                }
                if let note = Self.note(for: phase) {
                    statusLabel(
                        note.line, systemImage: note.systemImage, identifier: AskAccessibility.proposalUndoOutcome
                    )
                }
            }
        }
        .accessibilityIdentifier(AskAccessibility.proposal)
        // **The outcome takes VoiceOver's focus from the button the reader
        // pressed.** That button leaves as the line arrives, and VoiceOver's
        // focus would go wherever the system put it, often the top of the
        // screen. Only for a yes, a not now or an Undo on this card: an outcome
        // the reader didn't wait on here, such as "Not done" once they asked
        // something else, leaves their focus where it is. A failure that
        // offers the action again keeps the buttons, and its line takes the
        // focus all the same, since it is what the reader is waiting to hear.
        //
        // **A request, taken by the line** (`statusLabel`): the line is
        // inserted in this same update, and a focus set on an element that
        // isn't in the accessibility tree yet goes nowhere. So the line says
        // when the focus has landed on it, and claims the outcome only then
        // (`AskSpeechLedger.Line.proposalOutcome`); a focus that missed leaves
        // it unclaimed, and the screen speaks it a beat later
        // (`AskUnclaimedEnding`), so the reader still hears whether their tap
        // took.
        //
        // **Initial too**, for a card rebuilt while the app worked, such as a
        // lazy row the thread made again: it appears with the outcome already
        // there, and the store still waiting on it.
        .onChange(of: AskConfirmationOutcomeFocus.requested(awaitsOutcome: awaitsOutcome, arriving: phase), initial: true) { _, requested in
            guard requested else { return }
            focusesOutcome = true
            onOutcomeFocused()
        }
    }

    /// One stop for VoiceOver: what the app would do, without the icon's name.
    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let systemImage = proposal.systemImage {
                Label {
                    title
                } icon: {
                    Image(systemName: systemImage)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            } else {
                title
            }
            if let detail = proposal.detail {
                Text(verbatim: detail)
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private var title: some View {
        Text(verbatim: proposal.title)
            .fontWeight(.semibold)
    }

    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                confirmButton
                declineButton
            }
            VStack(alignment: .leading, spacing: 8) {
                confirmButton
                declineButton
            }
        }
    }

    private var confirmButton: some View {
        Button(action: confirm) {
            Text(verbatim: proposal.actionLabel)
                // **Room to wrap**, as Try Again's label has it
                // (`AskFailureRow`): the app's own words, which at an
                // accessibility size can be wider than the column, where a
                // button can hold its label to one line.
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(phase == .performing ? 0 : 1)
                .overlay {
                    if phase == .performing {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                // The style's white, or black where white falls under 4.5:1
                // on the host's accent, as it does on the system blue, the
                // spinner with it, and `.primary` in a Mac window that isn't
                // active (`AskOnAccentLabel`).
                .modifier(AskOnAccentLabel(accent: accent))
        }
        .buttonStyle(.borderedProminent)
        .tint(accent)
        .disabled(!taps.confirms)
        // **Its name said outright.** With the spinner over the words, the
        // button had none while the app worked: two elements in its label, and
        // the first of them unnamed.
        .accessibilityLabel(Text(verbatim: proposal.actionLabel))
        .accessibilityIdentifier(AskAccessibility.proposalConfirm)
    }

    private var declineButton: some View {
        Button(action: onDecline) {
            Text("Not now", bundle: #bundle, comment: "Button on the card under an Ask answer that offers to do something: leaves it undone.")
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.bordered)
        // The label is the tint: the style draws it so and ignores a foreground
        // style set on it, and its fill follows the tint too. The default's
        // system blue on its gray is 2.67:1 in light and 3.78:1 in dark, which
        // Apple's audit fails and nearly passes; `.primary` on its gray is
        // 12.56:1 and 8.05:1, and still the quiet button beside the accent's.
        .tint(.primary)
        .disabled(!taps.declines)
        .accessibilityIdentifier(AskAccessibility.proposalDecline)
    }

    /// The line where the buttons were, with Undo beside it while the change
    /// can be undone, or the button that opens a hand-off again. Under it at
    /// the accessibility sizes, where the two don't fit side by side.
    @ViewBuilder private func settled(_ status: (line: String, systemImage: String)) -> some View {
        // What came to nothing is the line the reader waited for, where there
        // is one.
        let line = statusLabel(status.line, systemImage: status.systemImage, isTheOutcome: Self.note(for: phase) == nil)
        if canUndo || phase.canOpenAgain || Self.isUndoing(phase) {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                line.frame(maxWidth: .infinity, alignment: .leading)
                if case .redoing = phase {
                    ProgressView()
                        .controlSize(.small)
                } else if phase.canOpenAgain {
                    openAgainButton
                } else {
                    undoButton
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { buttonsHeight = max($0, buttonsHeight ?? 0) }
        } else {
            line
        }
    }

    private var undoButton: some View {
        let isUndoing = Self.isUndoing(phase)
        let undo = Text("Undo", bundle: #bundle, comment: "Button on the card under an Ask answer, beside the line that says what the card did (\"Marked as lent.\"): puts it back as it was. The word the system's own Edit menu uses.")
        return Button { onUndo(undoManager) } label: {
            undo
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(isUndoing ? 0 : 1)
                .overlay {
                    if isUndoing {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
        }
        // Not Now's look, for its reason: the quiet button, whose tint is its
        // label's color.
        .buttonStyle(.bordered)
        .tint(.primary)
        .disabled(isUndoing)
        // Said outright, as the confirm button's name is.
        .accessibilityLabel(undo)
        .accessibilityIdentifier(AskAccessibility.proposalUndo)
    }

    /// Whether an undo or a redo is out, over whose control the spinner is.
    private static func isUndoing(_ phase: AskProposalPhase) -> Bool {
        switch phase {
        case .undoing, .redoing: true
        default: false
        }
    }

    /// The action once more, in Undo's quiet look and place: the reader is
    /// still in what it opened, and this is for when they aren't and nothing
    /// said so.
    private var openAgainButton: some View {
        Button { open(again: true) } label: {
            Text(verbatim: proposal.actionLabel)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.bordered)
        .tint(.primary)
        .disabled(draftOpener == nil)
        .accessibilityIdentifier(AskAccessibility.proposalOpenAgain)
    }

    /// The line that says what came of it, or nil while there is none to say:
    /// in place of the buttons, or over them where they are offered again.
    private var status: (line: String, systemImage: String)? {
        Self.status(for: phase)
    }

    /// The line a phase draws, or nil for one that has only the buttons.
    static func status(for phase: AskProposalPhase) -> (line: String, systemImage: String)? {
        let outcome: (AskProposalOutcome, String)
        switch phase {
        case .done(let line), .undoing(let line), .undoFailed(_, done: let line), .undoUnknown(let line):
            outcome = (.confirmed(line), "checkmark.circle.fill")
        case .undone(let line), .redoing(let line), .redoFailed(_, undone: let line):
            outcome = (.undone(line), "arrow.uturn.backward.circle")
        // Not a checkmark: nothing says it was finished there. The mark says a
        // door opened, which is all that happened.
        case .handedOff(let line): outcome = (.handedOff(line), "arrow.up.forward.app")
        case .handingOff: outcome = (.handedOff(nil), "arrow.up.forward.app")
        case .declined, .notDone: outcome = (.declined, "minus.circle")
        case .cancelled: outcome = (.cancelled, "minus.circle")
        case .failed(let line, _): outcome = (.failed(line), "exclamationmark.triangle")
        // In place of the buttons where they do nothing: even switched off they
        // would read as something the reader could still do.
        case .outcomeUnknown, .handOffUnknown: return (AskAnnouncement.outcomeUnknown, "questionmark.circle")
        case .awaiting, .performing: return nil
        }
        return AskAnnouncement.proposal(outcome.0).map { ($0, outcome.1) }
    }

    /// The line under `status`, which still stands: why the last undo or redo
    /// came to nothing, or that nothing says what came of it. Nil for every
    /// other phase.
    static func note(for phase: AskProposalPhase) -> (line: String, systemImage: String)? {
        switch phase {
        case .undoFailed(let line, _): (line ?? AskAnnouncement.notUndone, "exclamationmark.triangle")
        case .redoFailed(let line, _): AskAnnouncement.proposal(.failed(line)).map { ($0, "exclamationmark.triangle") }
        case .undoUnknown: (AskAnnouncement.undoUnknown, "questionmark.circle")
        default: nil
        }
    }

    /// One element whose label is the line alone: SF Symbols carry names of
    /// their own ("Selected" for the checkmark), which are not what happened.
    /// `isTheOutcome` where it is the line the reader's tap came to, which
    /// takes VoiceOver's focus.
    private func statusLabel(
        _ line: String, systemImage: String, isTheOutcome: Bool = true,
        identifier: String = AskAccessibility.proposalOutcome
    ) -> some View {
        Label {
            Text(verbatim: line)
        } icon: {
            Image(systemName: systemImage)
        }
        .font(.subheadline)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: line))
        .modifier(TheOutcome(is: isTheOutcome, isFocused: $outcomeIsFocused, place: outcomePlace))
        .accessibilityIdentifier(identifier)
        // In a task, once the line is in the accessibility tree
        // (`AskThinkingRow` says why). Not watched under VoiceOver: no
        // simulator runs it.
        .task(id: focusesOutcome) {
            guard focusesOutcome, isTheOutcome else { return }
            outcomeIsFocused = true
            focusesOutcome = false
        }
        // The focus landing, not the ask: the state reads true only once an
        // assistive technology has moved its focus here (`AskFailureRow`
        // says how that was measured).
        .onChange(of: outcomeIsFocused) { _, focused in
            if focused, isTheOutcome { onOutcomeHeard(line) }
        }
    }

    /// VoiceOver's focus and the thread's scroll, for the one line of the card
    /// that can take them: two views that share a focus state would each answer
    /// for the other.
    private struct TheOutcome: ViewModifier {
        let isTheOutcome: Bool
        let isFocused: AccessibilityFocusState<Bool>.Binding
        let place: AskOutcomePlace

        init(is isTheOutcome: Bool, isFocused: AccessibilityFocusState<Bool>.Binding, place: AskOutcomePlace) {
            self.isTheOutcome = isTheOutcome
            self.isFocused = isFocused
            self.place = place
        }

        func body(content: Content) -> some View {
            if isTheOutcome { content.accessibilityFocused(isFocused).id(place) } else { content }
        }
    }
}

/// Whether a phase is the outcome whose line takes VoiceOver's focus, apart
/// from the view so it can be tested (`AskConfirmationCard.focusesOutcome`).
nonisolated enum AskConfirmationOutcomeFocus {
    /// Whether `phase`, which the card is at, is the outcome of a yes, a not
    /// now or an Undo the reader gave on it and is waiting on (`awaitsOutcome`).
    ///
    /// **Every phase but those that wait draws an outcome line**
    /// (`AskConfirmationCard.status(for:)`), so a
    /// request made here always has a line to take it. Made for a phase that
    /// drew none, it would sit until the next one did and take the focus from
    /// wherever the reader had gone.
    static func requested(awaitsOutcome: Bool, arriving phase: AskProposalPhase) -> Bool {
        awaitsOutcome && phase != .awaiting && !phase.isUnderWay
    }
}

/// Which of the confirmation card's two buttons take a tap, apart from the view
/// so it can be tested.
nonisolated struct AskConfirmationTaps: Equatable {
    /// The action: while the card takes a tap, and only where confirming has
    /// somewhere to go. A `.perform` always has the domain; a `.handOff` has
    /// only what the host wired (`askDraftOpener`).
    let confirms: Bool
    /// Not Now: whenever the card takes a tap. **Never on the host's opener.**
    /// Switched off with the action, a hand-off with nowhere to go would leave
    /// the reader nothing to tap, not even to say no.
    let declines: Bool

    init(phase: AskProposalPhase, kind: AskProposalKind, hasDraftOpener: Bool) {
        confirms = phase.takesATap && (kind == .perform || hasDraftOpener)
        declines = phase.takesATap
    }
}

#endif
