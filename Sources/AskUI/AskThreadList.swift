#if os(iOS) || os(macOS) || os(visionOS)

public import AskCore
public import SwiftUI
import TipKit

/// The thread's rows: the one view on the screen that reads `turns`.
///
/// **A view of its own, so a streamed snapshot re-runs this body and not the
/// screen's.** `turns` changes with every snapshot, and built inside
/// `AskScreen.body`, the rows' read would tie the whole screen (its toolbar,
/// its composer bar, every modifier on it) to each token. The store's `shape`
/// has the measurement. A snapshot re-runs this body instead, each row
/// compares itself (`AskThreadRow`) and only the one being written is built
/// again, and the screen hears the thread's shape and nothing finer.
///
/// It sits inside the screen's `LazyVStack` where an inline `ForEach` would,
/// at no cost: counted the same way, opening a thread of thirty turns built
/// thirty rows through this view, as many as through the `ForEach` inline.
struct AskThreadList<Domain: AskDomain, Mark: View, Tiles: View, Disclosure: View, Footer: View>: View {
    typealias Row = Domain.Row

    let store: AskConversationStore<Domain>
    let follow: AskScrollFollow
    /// Held on the screen and not here or on the row: the screen outlives a
    /// thread the rows are rebuilt for.
    @Binding var expandedEvidence: Set<AskShownTurn>
    /// Whether the thread's first turn takes VoiceOver's focus on its wait
    /// row: a starter tapped on the first screen, which goes as the thread
    /// takes its place, with focus to wherever the system put it. Held by the
    /// screen, since this view doesn't exist until the thread does
    /// (`AskScreen.starterFocusesWaitRow`). Cleared once the wait row has it.
    @Binding var firstWaitRowFocus: Bool
    /// Where the screen wants VoiceOver's focus: on the newest turn after Jump
    /// to latest, which this hands to its row, and asks for itself once the
    /// last chip under it has gone.
    @Binding var voiceOverTarget: AskVoiceOverTarget?
    let accent: Color
    /// The host's spectrum, which the caret is drawn in (`AskSpectrum`).
    var spectrum: AskSpectrum?
    let morph: Namespace.ID
    let mark: (Bool) -> Mark
    let tiles: (AskTurn<Row>, [Row]) -> Tiles
    let evidenceDisclosure: (AskTurn<Row>) -> Disclosure
    let answerFooter: (AskTurn<Row>) -> Footer
    /// What the builders draw from besides the turn, when the host names it
    /// (`AskScreen.buildersDepend(on:)`).
    var buildersToken: AskBuildersToken?
    let onCopy: (String) -> Void
    let onEdit: (AskTurn<Row>) -> Void
    /// Opens the list of what the chat can do.
    var onActions: () -> Void = {}
    /// The turn an action the reader chose comes to (`AskConversationStore.choose(_:)`).
    var onChosen: (UUID?) -> Void = { _ in }

    /// Where the turn a control under the last turn starts goes, set as the
    /// reader presses it, so that turn's wait row takes VoiceOver's focus.
    /// Try Again goes as its turn starts, with the failed turn or from under
    /// it, and a follow-up, a coaching starter or Another pick with its bank,
    /// and VoiceOver's focus went with each, to wherever the system put it.
    /// Cleared once the wait row has it.
    ///
    /// **By the turn before it, not by its id**, which doesn't exist yet when
    /// the control is pressed: Try Again's turn comes after a failed turn
    /// that drew prose, which keeps it, and in the place of one that drew
    /// nothing, after the turn before it (`AskWaitRowFocus.retrying`); a
    /// chip's comes after the turn it was under. A turn asked later comes
    /// after another, so a press whose turn never showed a wait row hands its
    /// focus to nothing.
    @State private var waitRowFocus: AskWaitRowFocus?

    /// The tips' gates as the screen has settled them (`AskScreen`): the
    /// question's tip shows only while its own is open.
    @Environment(\.askTipGates) private var tipGates
    /// Whether the host takes what a card opens, for which actions its list has.
    @Environment(\.askDraftOpener) private var draftOpener

    var body: some View {
        // Paired by the store, from one read, and never indexed back into
        // the live array from in here (`pairedTurns`).
        ForEach(store.pairedTurns, id: \.shown) { pair in
            // **Every value the row draws from is read here, once, and
            // handed over.** `AskThreadRow` is a type of its own, and
            // `Equatable`, so that a streamed snapshot redraws the turn
            // it belongs to rather than every turn on the thread. The
            // reads have to be on this side of the line: one made from
            // inside the row would tie that row's drawing back to
            // `store.turns` through `@Observable` and leave the
            // comparison nothing to save.
            let isLast = pair.turn.id == store.lastTurnID
            let leadsToActions = isLast && store.leadsToActions && store.offersActions(opens: draftOpener != nil)
            AskThreadRow(
                turn: pair.turn,
                previous: pair.previous,
                isLast: isLast,
                offersRetry: pair.turn.offersRetry(
                    isNewest: isLast, whileThinking: store.isThinking, whileTheChatChanges: store.isChangingChat
                ),
                showsChips: isLast && !store.isThinking
                    && (!store.followUps.isEmpty || store.offersAnotherPick || leadsToActions),
                // Empty on every turn but the newest, so the follow-ups
                // arriving isn't a change to every row above them.
                followUps: isLast ? store.followUps : [],
                offersAnotherPick: isLast && store.offersAnotherPick,
                leadsToActions: leadsToActions,
                takesAChoice: isLast && store.takesAChoice,
                arrivalEnding: pair.turn.id == store.lastTerminalTurn
                    ? store.lastTerminalTurnEndedAt : nil,
                offersFeedback: store.offersFeedback,
                proposalPhase: store.proposalPhase(for: pair.turn),
                awaitsProposalOutcome: store.proposalOutcomeFocus == pair.turn.id,
                isEvidenceExpanded: expandedEvidence.contains(pair.shown),
                focusesWaitRow: isLast && focusesWaitRow(after: pair.previous?.id),
                takesNewestFocus: isLast && voiceOverTarget == .newestTurn,
                accent: accent,
                spectrum: spectrum,
                morph: morph,
                domain: store.domain,
                mark: mark,
                tiles: tiles,
                evidenceDisclosure: evidenceDisclosure,
                answerFooter: answerFooter,
                buildersToken: buildersToken,
                onFollowUp: {
                    waitRowFocus = AskWaitRowFocus(after: pair.turn.id, showing: store.showing)
                    store.ask($0.text, origin: .followUp)
                },
                onCoaching: {
                    waitRowFocus = AskWaitRowFocus(after: pair.turn.id, showing: store.showing)
                    store.ask($0)
                },
                // A follow-up turned down is the starter tip's action too:
                // the same item under the same gesture (`AskStarterDeclineTip`).
                // The chip beside it takes VoiceOver's focus (`AskChipRow`),
                // and the answer above where it was the last.
                onDecline: {
                    AskStarterDeclineTip().invalidate(reason: .actionPerformed)
                    store.decline($0)
                    if store.followUps.isEmpty, !store.offersAnotherPick { voiceOverTarget = .newestTurn }
                },
                onRerollPick: {
                    waitRowFocus = AskWaitRowFocus(after: pair.turn.id, showing: store.showing)
                    store.rerollPick(pair.turn)
                },
                onActions: onActions,
                onChoose: {
                    waitRowFocus = AskWaitRowFocus(after: pair.turn.id, showing: store.showing)
                    onChosen(store.choose($0))
                },
                // The question once more, which the engine takes to be none of
                // them and the session answers (`AskOrderQuestion.declined(by:)`).
                onChooseNone: {
                    waitRowFocus = AskWaitRowFocus(after: pair.turn.id, showing: store.showing)
                    store.askAgain(pair.turn)
                },
                // The turn as the row was last built with it, which is the
                // turn as it stands: the row compares its text and its
                // failure, so a turn that changes is a row built again.
                onRetry: {
                    waitRowFocus = AskWaitRowFocus.retrying(pair.turn, after: pair.previous, showing: store.showing)
                    store.retry(pair.turn)
                },
                onStop: { store.stop(byReader: true) },
                onWaitRowFocused: {
                    waitRowFocus = nil
                    firstWaitRowFocus = false
                },
                onNewestFocusTaken: { voiceOverTarget = nil },
                // Claimed for the failure line, or the line over a card, as
                // VoiceOver's focus lands on it, which is when VoiceOver reads
                // it (`AskSpeechLedger`).
                onEndingHeard: { _ = AskSpeech.ledger.claim(.ending(pair.turn.id)) },
                onRate: { store.rate(pair.turn, $0) },
                onCopy: onCopy,
                onCopyAnswer: { copyAnswer(of: pair.turn.id) },
                onEdit: { onEdit(pair.turn) },
                // Ask Again is the one item of the question's menu that never
                // passes through the screen, so its tip goes here; the screen
                // retires it for the other three (`AskScreen.copy(_:)`).
                onAskAgain: {
                    AskQuestionMenuTip().invalidate(reason: .actionPerformed)
                    store.askAgain(pair.turn)
                },
                // The newest question's own: the bubble the tip is on. Not
                // while a turn is being asked, when the newest is a question
                // with no answer yet and the screen's rule is about to take
                // the tip down: it would flash up there for the frames
                // TipKit takes to hear it. And only while the screen has the
                // question's gate open, whatever TipKit says.
                showsMenuTip: isLast && !store.isThinking && tipGates.questionMenu
                    && AskTips.isCurrent(AskQuestionMenuTip()),
                // Every row reports, and only the newest is heard, as with the
                // row's height below: a report only the newest made would be a
                // conditional modifier, rebuilding the bubble as it becomes
                // the newest.
                onQuestionPlaced: { frame in
                    guard pair.turn.id == store.lastTurnID else { return }
                    follow.questionPlaced(frame, of: pair.shown)
                },
                evidenceExpansion: $expandedEvidence[contains: pair.shown],
                // The card's own yes, not now and Undo wait on the outcome for
                // VoiceOver's focus; a host's control confirming leaves it.
                // The follow hears first, while the thread is as it was
                // (`AskScrollFollow.cardAnswered(of:)`).
                onConfirmProposal: { undoManager in
                    follow.cardAnswered(of: pair.turn.id)
                    store.confirmProposal(pair.turn, awaitingTheOutcome: true, undoManager: undoManager)
                },
                onUndoProposal: { undoManager in
                    follow.cardAnswered(of: pair.turn.id)
                    store.undoProposal(pair.turn, awaitingTheOutcome: true, undoManager: undoManager)
                },
                onOpenProposal: { opener, again, undoManager in
                    follow.cardAnswered(of: pair.turn.id)
                    store.openProposal(
                        pair.turn, with: opener, again: again, awaitingTheOutcome: true, undoManager: undoManager
                    )
                },
                onDeclineProposal: {
                    follow.cardAnswered(of: pair.turn.id)
                    store.declineProposal(pair.turn, awaitingTheOutcome: true)
                },
                onProposalOutcomeFocused: {
                    follow.outcomeArrived(of: pair.turn.id)
                    store.proposalOutcomeFocused(pair.turn.id)
                },
                // Claimed as VoiceOver's focus lands on the outcome line, as
                // the failure line's ending is, where the line says what the
                // store's newest announcement says.
                onProposalOutcomeHeard: { line in
                    guard let heard = AskSpeechLedger.Line.proposalOutcome(heard: line, newest: store.proposalAnnouncement) else { return }
                    _ = AskSpeech.ledger.claim(heard)
                }
            )
                .equatable()
                .id(pair.shown)
                // What triggers the follow: the layout of the last
                // turn actually growing, which a keyboard, a composer
                // gaining a line and a bar resolving its height can't
                // do. On every turn, with the last-turn test inside the
                // action: a conditional modifier changes the view's
                // identity, and a row that gains one the moment it
                // becomes last is a row that is rebuilt at exactly the
                // wrong time.
                //
                // The chips are inside the row, so they're inside this
                // measurement: what the follow keeps above the composer
                // is the whole of the last turn, chips included, rather
                // than the answer alone.
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    guard pair.turn.id == store.lastTurnID else { return }
                    follow.lastTurnHeightChanged(height)
                }
        }
    }

    private func focusesWaitRow(after previous: UUID?) -> Bool {
        AskWaitRowFocus.takes(waitRowFocus, firstTurn: firstWaitRowFocus, after: previous, showing: store.showing)
    }

    /// The answer's words as they stand when the reader asks for them, and
    /// not as they stood when the row was built: a question bubble SwiftUI
    /// skips keeps the closure it was made with (`AskEquatableQuestionBubble`).
    /// What goes on the pasteboard is what the reader reads
    /// (`AskTurn.drawnText`), not the model's markdown.
    private func copyAnswer(of id: UUID) {
        guard let turn = store.turns.first(where: { $0.id == id }) else { return }
        let text = turn.drawnText
        guard !text.isEmpty else { return }
        onCopy(text)
    }
}

private extension Set {
    /// Whether the set holds `element`, written by inserting or removing it:
    /// what a key-path binding to one turn's evidence expansion reads and
    /// writes (`AskThreadRow.evidenceExpansion`).
    subscript(contains element: Element) -> Bool {
        get { contains(element) }
        set {
            if newValue {
                insert(element)
            } else {
                remove(element)
            }
        }
    }
}

extension AskTurn {
    /// The prose as the screen draws it, as plain text: the characters of
    /// `parsed`, which `AskAnswerProse` is handed and VoiceOver reads. The
    /// markdown marks are gone, and a link keeps its label and loses its
    /// destination, which `AskArrivals.parse` strips from every link. A "- "
    /// list stays dashes, as it is drawn.
    nonisolated var drawnText: String {
        String(parsed.characters)
    }
}

/// The turn whose wait row takes VoiceOver's focus, by the turn it comes
/// after: nil for the thread's first (`AskThreadList.waitRowFocus`).
struct AskWaitRowFocus: Equatable {
    let after: UUID?
    /// Which showing of a chat the control was pressed in
    /// (`AskConversationStore.showing`): a request left waiting as the reader
    /// opened another chat is over, though its own, opened again, has the turn
    /// it names.
    let showing: Int

    /// Whether the wait row of the turn after `previous` takes VoiceOver's
    /// focus: the thread's first turn's where `firstTurn` asks for it (a
    /// starter on the first screen), or the turn `request` names.
    ///
    /// **Nothing without a request.** Compared as `request?.after ==
    /// previous`, a nil request would match the thread's first turn, whose
    /// `previous` is nil too, and every first question would take the focus
    /// from the field it was typed in.
    static func takes(_ request: AskWaitRowFocus?, firstTurn: Bool, after previous: UUID?, showing: Int) -> Bool {
        if previous == nil, firstTurn { return true }
        guard let request else { return false }
        return request == AskWaitRowFocus(after: previous, showing: showing)
    }

    /// What Try Again under `failed` asks for, `previous` being the turn
    /// before it: the turn it comes after once the store has asked the
    /// question again (`AskConversationStore.retry`), which keeps a failed
    /// turn that drew prose and gives the place of one that drew nothing to
    /// the re-ask.
    ///
    /// **`failed` itself where it drew prose**, since the question is asked
    /// again below it. Named by the turn before it, the request would wait
    /// for a turn after that one, which never comes, and the focus would go
    /// with Try Again to wherever the system put it.
    ///
    /// **Every press asks**: Try Again shows only where `retry` asks, and not
    /// while a question waits or the chat changes
    /// (`AskTurn.offersRetry(isNewest:whileThinking:whileTheChatChanges:)`).
    /// A press that asked nothing would leave a request naming the kept turn,
    /// and the next question typed below it would take the focus from the
    /// field it was typed in.
    static func retrying<Row: AskRow>(_ failed: AskTurn<Row>, after previous: AskTurn<Row>?, showing: Int) -> AskWaitRowFocus {
        AskWaitRowFocus(after: failed.hasContent ? failed.id : previous?.id, showing: showing)
    }
}

#endif
