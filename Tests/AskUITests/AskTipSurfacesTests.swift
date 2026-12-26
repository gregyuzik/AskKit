#if os(iOS) || os(macOS) || os(visionOS)

import Testing

@testable import AskUI

/// When a tip may show: what is on the screen for it to point at, what covers
/// it, and how long it has to hold (`AskTipSurfaces`).
@MainActor @Suite(.hangBackstop) struct AskTipSurfacesTests {
    typealias OnScreen = AskTipSurfaces.OnScreen
    typealias Reading = AskTipGates.Reading

    private let everything = Reading(questionMenu: true, starterDecline: true, chatDelete: true)
    /// A screen with something for every tip to point at and nothing over it.
    private let open = OnScreen(
        questionOffersItsMenu: true, firstScreenOffersStarters: true, sheetOffersDelete: true, paneOffersDelete: true
    )

    // MARK: What covers a tip

    @Test func eachGateOpensOnItsOwnSurface() {
        let tips = AskTipSurfaces()
        #expect(tips.gates(of: OnScreen()) == Reading())
        #expect(tips.gates(of: OnScreen(questionOffersItsMenu: true)) == Reading(questionMenu: true))
        #expect(tips.gates(of: OnScreen(firstScreenOffersStarters: true)) == Reading(starterDecline: true))
        #expect(tips.gates(of: OnScreen(paneOffersDelete: true)) == Reading(chatDelete: true))
        #expect(tips.gates(of: open) == everything)
    }

    /// A page pushed over the screen covers every surface, and so does the
    /// composer raised over a keyboard.
    @Test func whatCoversTheScreenClosesEveryGate() {
        var pushed = open
        pushed.itemIsPushed = true
        #expect(AskTipSurfaces().gates(of: pushed) == Reading())
        var typing = open
        typing.composerIsRaised = true
        #expect(AskTipSurfaces().gates(of: typing) == Reading())
    }

    @Test(arguments: [true, false])
    func noGateIsOpenWithTheAppAtTheBack(chatsSheetIsUp: Bool) {
        var screen = open
        screen.appIsActive = false
        screen.chatsSheetIsUp = chatsSheetIsUp
        #expect(AskTipSurfaces().gates(of: screen) == Reading())
    }

    /// The chats' sheet covers the screen and has the chat tip's surface in it,
    /// whatever else is over the screen under it.
    @Test func theSheetsOwnTipIsTheOneItLeavesOpen() {
        var screen = open
        screen.chatsSheetIsUp = true
        #expect(AskTipSurfaces().gates(of: screen) == Reading(chatDelete: true))
        screen.composerIsRaised = true
        #expect(AskTipSurfaces().gates(of: screen) == Reading(chatDelete: true))
        screen.sheetOffersDelete = false
        #expect(AskTipSurfaces().gates(of: screen) == Reading(), "The pane's chats are under the sheet.")
    }

    /// What the button before the field presents is the host's and unseen, so
    /// its tap holds the tips back until the next question or a new chat.
    @Test func theButtonBeforeTheFieldHoldsTheTipsUntilTheTurnChanges() {
        let tips = AskTipSurfaces()
        var ran = false
        let action = tips.holding { ran = true }
        #expect(tips.gates(of: open) == everything, "Making the action holds nothing.")
        action()
        #expect(ran)
        #expect(tips.gates(of: open) == Reading())
        tips.turnChanged()
        #expect(tips.gates(of: open) == everything)
    }

    // MARK: Settling

    /// A gate that opens is written once it has held, and not before.
    @Test func aGateIsWrittenOpenOnlyOnceItHasHeld() async {
        let log = Log()
        let tips = AskTipSurfaces(wait: { log.heard.append(.waited) }, write: { log.heard.append(.wrote($0)) })
        await tips.settle(on: tips.settling(on: open, readerIsInWindow: true))
        #expect(log.heard == [.wrote(Reading()), .waited, .wrote(everything)])
        #expect(tips.settled == everything)
    }

    /// A gate that closes is written at once, with nothing to wait for.
    @Test func aGateClosesAtOnce() async {
        let log = Log()
        let tips = AskTipSurfaces(wait: { log.heard.append(.waited) }, write: { log.heard.append(.wrote($0)) })
        await tips.settle(on: tips.settling(on: open, readerIsInWindow: true))
        log.heard = []

        var covered = open
        covered.composerIsRaised = true
        await tips.settle(on: tips.settling(on: covered, readerIsInWindow: true))
        #expect(log.heard == [.wrote(Reading())])
        #expect(tips.settled == Reading())
    }

    /// One gate opening as another closes: the one closes now, and the other
    /// waits its turn.
    @Test func aGateClosingDoesNotWaitForOneThatOpens() async {
        let log = Log()
        let tips = AskTipSurfaces(wait: { log.heard.append(.waited) }, write: { log.heard.append(.wrote($0)) })
        await tips.settle(on: tips.settling(on: OnScreen(firstScreenOffersStarters: true), readerIsInWindow: true))
        log.heard = []
        await tips.settle(on: tips.settling(on: OnScreen(questionOffersItsMenu: true), readerIsInWindow: true))
        #expect(log.heard == [.wrote(Reading()), .waited, .wrote(Reading(questionMenu: true))])
    }

    /// The screen cancels the settling as its reading changes, and a gate that
    /// didn't hold is never written open.
    @Test func aGateThatDidNotHoldIsNeverWrittenOpen() async {
        let log = Log()
        let tips = AskTipSurfaces(wait: {}, write: { log.heard.append(.wrote($0)) })
        let settling = Task { await tips.settle(on: tips.settling(on: open, readerIsInWindow: true)) }
        settling.cancel()
        await settling.value
        #expect(log.heard == [.wrote(Reading())])
        #expect(tips.settled == Reading())
    }

    /// The gates are the app's: a screen in a window at the back draws no tip
    /// and writes nothing, as it settles and as it goes.
    @Test func aWindowAtTheBackWritesNothing() async {
        let log = Log()
        let tips = AskTipSurfaces(wait: {}, write: { log.heard.append(.wrote($0)) })
        await tips.settle(on: tips.settling(on: open, readerIsInWindow: true))
        log.heard = []

        await tips.settle(on: tips.settling(on: open, readerIsInWindow: false))
        #expect(tips.settled == Reading())
        tips.screenDisappeared(windowIsInFront: false)
        #expect(log.heard.isEmpty)
    }

    @Test func theScreenGoingClosesTheGatesItOpened() async {
        let log = Log()
        let tips = AskTipSurfaces(wait: {}, write: { log.heard.append(.wrote($0)) })
        await tips.settle(on: tips.settling(on: open, readerIsInWindow: true))
        log.heard = []
        tips.screenDisappeared(windowIsInFront: true)
        #expect(log.heard == [.wrote(Reading())])
        #expect(tips.settled == Reading())
    }

    /// A resize takes the tips down and makes the same reading settle again,
    /// which it wouldn't on its own.
    @Test func aResizeSettlesTheSameReadingAgain() async {
        let tips = AskTipSurfaces(wait: {}, write: { _ in })
        let before = tips.settling(on: open, readerIsInWindow: true)
        await tips.settle(on: before)
        tips.windowResized()
        #expect(tips.settled == Reading())
        let after = tips.settling(on: open, readerIsInWindow: true)
        #expect(after != before)
        await tips.settle(on: after)
        #expect(tips.settled == everything)
    }

    private final class Log {
        enum Entry: Equatable {
            case waited, wrote(Reading)
        }

        var heard: [Entry] = []
    }
}

#endif
