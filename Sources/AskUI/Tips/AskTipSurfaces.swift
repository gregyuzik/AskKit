#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import SwiftUI

/// When this screen's tips may show: the tips' gates (`AskTipGates`) worked
/// out from what is on screen, and settled before they are written.
///
/// Apart from the screen, so what covers a tip and how long a gate has to hold
/// are tested without one (`AskTipSurfacesTests`).
@Observable
final class AskTipSurfaces {
    /// The gates as this screen last wrote them, which the views drawing the
    /// tips read (`askTipGates`). All closed while the window is at the back,
    /// so only the window the reader is in draws a tip.
    private(set) var settled = AskTipGates.Reading()
    /// Whether the reader has tapped the button before the field since this
    /// screen's last question or new chat, which closes the gates
    /// (`holding(_:)`).
    private(set) var accessoryHolds = false
    /// How many times the window has changed size, which the gates settle
    /// again on: a visionOS popover doesn't outlive a resize. Counted on
    /// visionOS alone (`windowResized()`).
    private(set) var resizes = 0

    /// How long a gate holds open before it is written (`AskTipGates.settling`),
    /// or a test's own.
    @ObservationIgnored private let wait: @MainActor () async -> Void
    /// Writes a reading to TipKit, or to a test: TipKit's gates are the
    /// process's own.
    @ObservationIgnored private let write: @MainActor (AskTipGates.Reading) -> Void

    init(
        wait: @escaping @MainActor () async -> Void = { try? await Task.sleep(for: AskTipGates.settling) },
        write: @escaping @MainActor (AskTipGates.Reading) -> Void = { $0.write() }
    ) {
        self.wait = wait
        self.write = write
    }

    /// What is on screen for the tips to point at, and what is over it, as one
    /// screen has it now.
    nonisolated struct OnScreen {
        /// The app is in front.
        var appIsActive = true
        /// A page is pushed over the screen.
        var itemIsPushed = false
        /// A reader typing has the composer up (`AskComposerRaise.isRaised`),
        /// and with a keyboard, half a phone's screen covered.
        var composerIsRaised = false
        /// The chats' sheet is up.
        var chatsSheetIsUp = false
        /// The newest question is in view, over an answer whose menu holds
        /// Copy Answer.
        var questionOffersItsMenu = false
        /// The ready first screen shows starters.
        var firstScreenOffersStarters = false
        /// An earlier chat can be deleted from the sheet.
        var sheetOffersDelete = false
        /// A chat can be deleted from the pane beside iPhone Duo's fold.
        var paneOffersDelete = false
    }

    /// Each tip's surface as the screen has it now (`AskTipGates`): on screen,
    /// with nothing over it.
    ///
    /// **Nothing over it** is the app in front, no page pushed over the
    /// screen, nothing the button before the field may have presented
    /// (`holding(_:)`), and no keyboard up for the composer, which takes half a
    /// phone's screen and brings the composer up out of a host's slot
    /// (`AskComposerRaise.isRaised`); and for the thread and the first screen,
    /// the chats' sheet not up. Delete All Chats' confirmation is the one cover
    /// the screen can't see: it belongs to the button.
    ///
    /// **Each surface as the view that draws its tip sees it.** Under
    /// `.firstAvailable` a tip whose rule holds is the group's current one
    /// whether or not a view draws it, and one nobody draws would hold the
    /// others back (`AskTips.group`).
    func gates(of screen: OnScreen) -> AskTipGates.Reading {
        let uncovered = screen.appIsActive && !screen.itemIsPushed && !screen.composerIsRaised && !accessoryHolds
        let screenUncovered = uncovered && !screen.chatsSheetIsUp
        return AskTipGates.Reading(
            questionMenu: screenUncovered && screen.questionOffersItsMenu,
            starterDecline: screenUncovered && screen.firstScreenOffersStarters,
            chatDelete: screen.chatsSheetIsUp
                ? screen.appIsActive && screen.sheetOffersDelete
                : uncovered && screen.paneOffersDelete
        )
    }

    /// What the gates settle on (`settle(on:)`): the reading from the window
    /// the reader is in, and each resize of it.
    func settling(on screen: OnScreen, readerIsInWindow: Bool) -> AskTipGates.Settling {
        AskTipGates.Settling(gates: readerIsInWindow ? gates(of: screen) : nil, resizes: resizes)
    }

    /// Writes the reading to TipKit and to `settled`: a gate that closes at
    /// once, so a tip goes as its surface is covered, and one that opens only
    /// once it has held for `AskTipGates.settling`. Run each time what it is
    /// handed changes, and cancelled as it changes again.
    ///
    /// **A screen built mid-change reads a gate open for a moment.** iPhone
    /// Duo opened with the keyboard up builds a new screen, whose
    /// `AskComposerRaise.isOverKeyboard` starts false and turns true as the
    /// keyboard's show reaches it, 12 ms later. Written at once, the starter's
    /// gate opened and closed again, and TipKit kept the tip current after its
    /// rule had failed, up over the keyboard (iPhone Duo simulator, 2026-10-31,
    /// two of two). The views draw a tip only while its settled gate is open
    /// too (`askTipGates`), so a status TipKit hasn't caught up on draws
    /// nothing either.
    ///
    /// Nothing to write from a window at the back: the gates are the app's,
    /// and the screen in the window coming to the front writes its own.
    func settle(on settling: AskTipGates.Settling) async {
        guard let gates = settling.gates else {
            settled = AskTipGates.Reading()
            return
        }
        let closed = gates.closing(settled)
        settled = closed
        write(closed)
        guard closed != gates else { return }
        await wait()
        guard !Task.isCancelled else { return }
        settled = gates
        write(gates)
    }

    /// `action`, the host's, for the button before the field, with the tips
    /// held back from the tap on.
    ///
    /// **What it presents is the host's, and covers the screen unseen.** A
    /// photo picker took the keyboard down as it came up, which opened the
    /// starter's gate, and half a second later the tip was over the picker
    /// and the picker took no taps until the tip was closed (Klosyt, iPhone
    /// 18 Pro simulator, 2026-12-13). Nothing tells the screen when the host's
    /// sheet has gone, so the tips wait for the next question or a new chat
    /// (`turnChanged()`).
    func holding(_ action: @escaping () -> Void) -> () -> Void {
        { [self] in
            accessoryHolds = true
            action()
        }
    }

    /// A question was asked or a chat ended, so the reader is back from
    /// whatever the button before the field presented (`holding(_:)`).
    func turnChanged() {
        accessoryHolds = false
    }

    /// The window changed size, on visionOS: the tips leave as it does, and
    /// come back once it has held.
    func windowResized() {
        settled = AskTipGates.Reading()
        resizes += 1
    }

    /// The screen went. Its surfaces go with it, so no tip waits to point at a
    /// screen nobody is on; from a window at the back there is nothing of its
    /// own to close.
    func screenDisappeared(windowIsInFront: Bool) {
        if windowIsInFront { write(AskTipGates.Reading()) }
        settled = AskTipGates.Reading()
    }
}

/// Settles the tips' gates on what is on this screen (`AskTipSurfaces`), from
/// the window the reader is in. They're the app's, not the window's, so a
/// screen in a window at the back writes nothing, and the one coming to the
/// front writes its own.
///
/// **A modifier of its own, so what only the tips read runs this and not the
/// screen**: the question in view changes with the reader's scroll.
struct AskTipsSettle<Domain: AskDomain>: ViewModifier {
    let store: AskConversationStore<Domain>
    let tips: AskTipSurfaces
    let follow: AskScrollFollow
    let raise: AskComposerRaise
    let itemIsPushed: Bool
    let chatsSheetIsUp: Bool
    /// Whether the chats are in the pane beside iPhone Duo's fold.
    let paneListsChats: Bool

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appearsActive) private var windowAppearsActive

    func body(content: Content) -> some View {
        // A task, so it runs again as the screen comes back from a tab or a
        // pushed item, with the gates its going closed.
        let settling = tips.settling(on: onScreen, readerIsInWindow: readerIsInWindow)
        content.task(id: settling) { await tips.settle(on: settling) }
    }

    /// Whether the reader is in this screen's window, whose screen writes the
    /// tips' gates: the window in front, or its chats sheet.
    ///
    /// **The sheet counts on the Mac**, where it is a window of its own and
    /// takes the key window, and the active appearance with it, from the
    /// screen's (`AskScreen.windowAppearsActive`). Read alone, the sheet coming
    /// up called off the chat tip's gate before its half second was up, and the
    /// tip never came to the sheet (macOS 27.2, 2026-10-31). A sheet on iOS
    /// and visionOS changes nothing here.
    private var readerIsInWindow: Bool {
        windowAppearsActive || chatsSheetIsUp
    }

    private var onScreen: AskTipSurfaces.OnScreen {
        AskTipSurfaces.OnScreen(
            appIsActive: scenePhase == .active,
            itemIsPushed: itemIsPushed,
            composerIsRaised: raise.isRaised,
            chatsSheetIsUp: chatsSheetIsUp,
            questionOffersItsMenu: newestQuestionOffersItsMenu,
            firstScreenOffersStarters: firstScreenOffersStarters,
            sheetOffersDelete: !store.history.isEmpty,
            paneOffersDelete: paneOffersDelete
        )
    }

    /// Whether the newest question is whole between the bars, over an answer
    /// that has ended with words in it, so its menu holds Copy Answer, and
    /// nothing is being asked. From the thread's shape and the follow, never
    /// from `turns`, which would tie this to every streamed word.
    ///
    /// **Off screen after a long answer**, which the question leaves over the
    /// top of (`AskScrollFollow.questionInView`): the tip waits for the reader
    /// to scroll back to it.
    private var newestQuestionOffersItsMenu: Bool {
        guard case .thread = store.stage.phase, !store.isThinking, store.lastTurnEndedWithText,
              let newest = store.lastShownTurn else { return false }
        return follow.questionInView == newest
    }

    /// Whether the ready first screen shows starters, the one screen the
    /// starter tip comes to.
    ///
    /// **Not the screen that can't serve**, though it shows starters where the
    /// domain answers them without a model (`AskFirstScreen`). Its one line
    /// says why Ask can't serve, and the tip over the copy covered it: in
    /// Hebrew, "This language isn't supported by Apple Intelligence yet" (iPad
    /// mini simulator, 2026-10-31).
    private var firstScreenOffersStarters: Bool {
        store.stage.firstScreenIsKnown && store.stage.phase == .ready && !store.availableStarters.isEmpty
    }

    /// Whether the chats are on screen beside iPhone Duo's fold with one that
    /// can be deleted: any but the open one, from the rows the pane lists
    /// (`AskChatsPaneRows`).
    private var paneOffersDelete: Bool {
        paneListsChats
            && AskChatsPaneRows.rows(current: store.currentSummary, history: store.history).contains(where: \.offersDelete)
    }
}

/// Hands the views that draw the tips what this screen settled
/// (`AskTipSurfaces.settled`): each tip shows only while its gate is settled
/// open here, whatever TipKit says. A modifier of its own, so a gate settling
/// runs this and not the screen.
struct AskDrawsSettledTips: ViewModifier {
    let tips: AskTipSurfaces

    func body(content: Content) -> some View {
        content.environment(\.askTipGates, tips.settled)
    }
}

#endif
