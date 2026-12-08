#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Foundation
import Testing

@testable import AskUI

/// The quota banner shows once Private Cloud Compute has refused a question
/// for its daily quota, and only then: a turn in the chat failed as
/// `AskError.quotaReached`, whether the tier was asked and threw or was held
/// as spent and asked nothing. It stays until the mirror says the quota is
/// back, or the chat on screen ends. A spent quota alone, while the device
/// answers every question, shows nothing.
///
/// Each mirror change is the seam's `apply(_:)`, as `AppleModelSeam` makes
/// it; none waits on the clock.
@Suite(.hangBackstop) @MainActor struct AskQuotaBannerShowsTests {

    private static let spent = AskModelStatus.Snapshot(nextTier: .onDevice, quotaReached: true)
    private static let back = AskModelStatus.Snapshot(nextTier: .onDevice)

    private static let answered = ScriptedAsker.Script(events: [.tier(.onDevice), .answer(.of("From the device."))])
    private static let refused = ScriptedAsker.Script(
        events: [.tier(.privateCloud)], error: AskError.quotaReached(resetDate: nil)
    )

    @Test func aSpentQuotaShowsNothingWhileTheDeviceAnswers() async {
        let asker = ScriptedAsker(Self.answered)
        let store = makeStore(asker: asker)
        store.status.apply(Self.spent)
        #expect(!store.showsQuotaBanner, "nothing has been refused")

        store.ask("q")
        await settle(store)
        #expect(store.turns.last?.answer != nil)
        #expect(store.status.quotaReached)
        #expect(!store.showsQuotaBanner, "the device answered, and Private Cloud Compute was asked nothing")
    }

    @Test func aQuestionRefusedForTheQuotaShowsIt() async {
        // The held tier's order: the mirror already says spent, and the turn
        // fails at once as the quota.
        let asker = ScriptedAsker(Self.refused)
        let store = makeStore(asker: asker)
        store.status.apply(Self.spent)

        store.ask("q")
        await settle(store)
        #expect(store.showsQuotaBanner)
    }

    @Test func aRefusalTheMirrorHearsOfAfterTheTurnShowsItOnceTheMirrorDoes() async {
        // A Private Cloud Compute asked and refused, as a hand-over's is: it
        // was servable when the turn began, and the seam's refresh lands
        // beside the failure, after it.
        let asker = ScriptedAsker(Self.refused)
        let store = makeStore(asker: asker)
        store.status.apply(Self.back)

        store.ask("q")
        await settle(store)
        #expect(!store.showsQuotaBanner, "the mirror has yet to say the quota is spent")

        store.status.apply(Self.spent)
        #expect(store.showsQuotaBanner)
    }

    @Test func itStaysThroughTheAnswersTheDeviceGivesAfter() async {
        let asker = ScriptedAsker()
        asker.scripts([Self.refused, Self.answered, Self.answered])
        let store = makeStore(asker: asker)
        store.status.apply(Self.spent)

        store.ask("first")
        await settle(store)
        #expect(store.showsQuotaBanner)
        for question in ["second", "third"] {
            store.ask(question)
            await settle(store)
            #expect(store.turns.last?.answer != nil)
            #expect(store.showsQuotaBanner, "the device answering says nothing of the quota")
        }
    }

    @Test func itGoesWithTheResetAndStaysGoneWhenTheQuotaIsSpentAgainWithoutARefusal() async {
        let asker = ScriptedAsker()
        asker.scripts([Self.refused, Self.answered])
        let store = makeStore(asker: asker)
        store.status.apply(Self.spent)
        store.ask("q")
        await settle(store)
        #expect(store.showsQuotaBanner)

        store.status.apply(Self.back)
        #expect(!store.showsQuotaBanner, "the mirror says the quota is back")

        // Spent again, by another app on the account, while the device
        // answers: nothing here has been refused since the reset.
        store.status.apply(Self.spent)
        #expect(!store.showsQuotaBanner)
        store.ask("again")
        await settle(store)
        #expect(!store.showsQuotaBanner)
    }

    @Test func aRefusalAfterTheResetShowsItAgain() async {
        let asker = ScriptedAsker()
        asker.scripts([Self.refused, Self.refused])
        let store = makeStore(asker: asker)
        store.status.apply(Self.spent)
        store.ask("q")
        await settle(store)
        store.status.apply(Self.back)
        store.status.apply(Self.spent)
        #expect(!store.showsQuotaBanner)

        store.ask("again")
        await settle(store)
        #expect(store.showsQuotaBanner)
    }

    @Test func anOverflowTheQuotaKeptFromHandingOverShowsNothing() async {
        // The device's window couldn't hold the turn, and a spent Private
        // Cloud Compute couldn't take it: the overflow is the turn's error,
        // and Private Cloud Compute was asked nothing.
        let asker = ScriptedAsker(.init(events: [.tier(.onDevice)], error: AskError.contextTooLarge))
        let store = makeStore(asker: asker)
        store.status.apply(Self.spent)

        store.ask("q")
        await settle(store)
        #expect(store.turns.last?.failure != nil)
        #expect(!store.showsQuotaBanner)
    }

    @Test func newChatTakesItAway() async {
        let asker = ScriptedAsker(Self.refused)
        let store = makeStore(asker: asker)
        store.status.apply(Self.spent)
        store.ask("q")
        await settle(store)
        #expect(store.showsQuotaBanner)

        store.startOver()
        #expect(!store.showsQuotaBanner, "the question it explained went with the chat")
        #expect(store.status.quotaReached, "the quota is as spent as it was")
    }

    @Test func deleteAllTakesItAway() async {
        var domain = UIDomain()
        domain.persistenceMode = .thread
        let asker = ScriptedAsker(Self.refused)
        let store = makeStore(domain: domain, asker: asker)
        await store.restoreIfNeeded()
        store.status.apply(Self.spent)
        store.ask("q")
        await settle(store)
        #expect(store.showsQuotaBanner)

        store.deleteAllThreads()
        #expect(!store.showsQuotaBanner)
    }

    @Test func openingAnEarlierChatTakesItAway() async throws {
        var domain = UIDomain()
        domain.persistenceMode = .thread
        let threadURL = temporaryLocation("askkit-quota-banner").appendingPathExtension("json")
        let archiveDirectory = temporaryLocation("askkit-quota-banner")
        defer {
            try? FileManager.default.removeItem(at: threadURL)
            try? FileManager.default.removeItem(at: archiveDirectory)
        }
        let asker = ScriptedAsker()
        asker.scripts([Self.answered, Self.refused])
        let store = makeStore(domain: domain, asker: asker, threadURL: threadURL, archiveDirectory: archiveDirectory)
        await store.restoreIfNeeded()
        store.status.apply(Self.spent)
        store.ask("earlier")
        await settle(store)
        store.startOver()
        await store.flushPersistence()

        store.ask("q")
        await settle(store)
        #expect(store.showsQuotaBanner)

        await store.openThread(try #require(store.history.first))
        #expect(store.turns.first?.question == "earlier")
        #expect(!store.showsQuotaBanner)
    }
}

#endif
