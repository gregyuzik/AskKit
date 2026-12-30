#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Foundation
import Synchronization
import Testing

@testable import AskUI

/// AskKit's line over a card that is the whole answer (`AskProposalLine`).
@Suite(.hangBackstop) struct AskProposalLineTests {
    private static let turnOn = AskProposal(title: "Daily Pick", actionLabel: "Turn On")
    private static let add = AskProposal(kind: .handOff, title: "Add Kind of Blue", actionLabel: "Add")

    private func card(_ proposal: AskProposal = turnOn, text: String = "") -> AskAnswer<UIRow> {
        AskAnswer(text: text, proposal: proposal)
    }

    /// Word for word, since it is all the reader is told before they choose.
    @Test func itNamesTheCardsButtonAndSaysNothingHasChanged() {
        #expect(AskProposalLine.words(for: Self.turnOn) == "Nothing changes until you choose “Turn On”.")
        #expect(AskProposalLine.words(for: Self.add)
            == "Choose “Add” to open this in the app. Nothing changes just by opening it.")
    }

    @Test func aCardThatIsOneOfSeveralSaysToAskAgain() async throws {
        let collector = AskCollector<UIRow>()
        #expect(await collector.record(proposal: Self.turnOn))
        #expect(await collector.record(proposal: Self.add) == false)
        #expect(AskProposalLine.words(for: try #require(await collector.turnProposal)) == """
        Nothing changes until you choose “Turn On”.
        This card is for one change. To make another, ask again.
        """)
    }

    /// Only while the card waits for the reader, and never over words the
    /// answer has of its own, as a chat saved before this does.
    @Test func itShowsOnlyOverACardThatWaits() {
        #expect(AskProposalLine.shows(over: card(), at: .awaiting))
        let settled: [AskProposalPhase?] = [
            nil, .performing, .done(nil), .handedOff(nil), .declined, .notDone, .outcomeUnknown,
            .handingOff(canOpenAgain: true), .cancelled(canRetry: true), .handOffUnknown(canRetry: true),
            .failed(nil, canRetry: true), .failed(nil, canRetry: false)
        ]
        for phase in settled { #expect(!AskProposalLine.shows(over: card(), at: phase)) }
        #expect(!AskProposalLine.shows(over: card(text: "The Peregrine isn't lent yet."), at: .awaiting))
        #expect(!AskProposalLine.shows(over: AskAnswer<UIRow>(text: ""), at: .awaiting))
        #expect(!AskProposalLine.shows(over: AskAnswer<UIRow>?.none, at: .awaiting))
    }

    /// A chat opened again shows it over a card still waiting, and not over
    /// one the reader answered.
    @Test(arguments: [false, true]) func aChatReadBackShowsItAsItWasLeft(answered: Bool) async throws {
        let url = temporaryLocation("askkit-proposal-line").appendingPathExtension("json")
        defer { try? FileManager.default.removeItem(at: url) }
        var domain = UIDomain()
        domain.persistenceMode = .thread
        let asker = ScriptedAsker(.init(events: [.tier(.onDevice), .answer(card())]))
        let store = makeStore(domain: domain, asker: asker, threadURL: url)
        store.ask("Turn on the daily pick.")
        await settle(store)
        if answered { store.declineProposal(try #require(store.turns.last)) }
        await store.flushPersistence()

        let reopened = makeStore(domain: domain, asker: ScriptedAsker(), threadURL: url)
        await reopened.restoreIfNeeded()
        let turn = try #require(reopened.turns.last)
        #expect(turn.answer?.proposal == Self.turnOn && turn.text.isEmpty)
        #expect(AskProposalLine.shows(over: turn.answer, at: reopened.proposalPhase(for: turn)) == !answered)
    }

    // MARK: - VoiceOver

    /// The line takes the wait row's focus, so it is heard before the card.
    /// Where it doesn't, the screen says the same words.
    @Test func theLineTakesTheWaitRowsFocus() {
        var turn = AskTurn<UIRow>(question: "Turn on the daily pick.", origin: .typed)
        turn.settle(card(), at: 0)
        #expect(AskWaitRowHandoff.successor(hadFocus: true, leaving: turn, showsProposalLine: true) == .card)
        #expect(AskWaitRowHandoff.successor(hadFocus: false, leaving: turn, showsProposalLine: true) == nil)
        #expect(AskWaitRowHandoff.successor(hadFocus: true, leaving: turn) == nil)
        #expect(AskAnnouncement.terminal(for: turn) == AskProposalLine.words(for: Self.turnOn))
    }

    // MARK: - What the engine is told

    /// The yes as it is given and what came of it, in that order.
    @Test func theEngineIsToldWhatBecameOfTheCard() async throws {
        let asker = ScriptedAsker(.init(events: [.tier(.onDevice), .answer(card())]))
        let store = makeStore(asker: asker)
        store.ask("Turn on the daily pick.")
        await settle(store)
        store.confirmProposal(try #require(store.turns.last))
        await store.flushProposal()
        let came = try #require(store.turns.last?.proposalOutcome)
        await yieldUntil { asker.outcomes.withLock { $0.count } == 2 }
        #expect(asker.outcomes.withLock { $0.map(\.outcome) } == [.performing, came])
        #expect(asker.outcomes.withLock { $0.map(\.proposal) } == [Self.turnOn, Self.turnOn])
    }
}

#endif
