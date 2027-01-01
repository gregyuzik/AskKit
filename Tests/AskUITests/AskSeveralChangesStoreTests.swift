#if os(iOS) || os(macOS) || os(visionOS)

import AskActions
import AskCore
import Foundation
import Synchronization
import Testing

@testable import AskUI

/// The changes one question asked for, one card at a time: which comes when,
/// what ends them, and what the thread says of those that don't come
/// (`AskTurnEvent.furtherChanges`).
@MainActor @Suite(.hangBackstop) struct AskSeveralChangesStoreTests {
    private typealias Store = AskConversationStore<UIDomain>
    private static let whole = "Lend Dune to Ana, rate Emma and clear the list."
    private static let rate = "rate Emma", clear = "clear the list", print = "print it"

    private static func card(_ title: String) -> AskProposal { AskProposal(title: title, actionLabel: "Do") }

    /// A turn that offers `title`, with `next` to come after it where its question
    /// asked for those.
    private static func offering(_ title: String, next: [String] = [], leftOut: [String] = []) -> ScriptedAsker.Script {
        ends(AskAnswer(text: "", proposal: card(title)), next: next, leftOut: leftOut)
    }

    private static func ends(_ answer: AskAnswer<UIRow>, next: [String] = [], leftOut: [String] = []) -> ScriptedAsker.Script {
        let further: [AskTurnEvent<UIRow>] = next.isEmpty && leftOut.isEmpty ? [] : [.furtherChanges(AskFurtherChanges(next: next, leftOut: leftOut))]
        return .init(events: [.tier(.onDevice)] + further + [.answer(answer)])
    }

    private static func asksBack(_ text: String, next: [String]) -> ScriptedAsker.Script {
        var answer = AskAnswer<UIRow>(text: text)
        answer.asksBack = true
        answer.form = AskActionRequest(action: "rate")
        return ends(answer, next: next)
    }

    /// A chat that asked for `scripts.count` changes at once, at its first card.
    private func chat(_ scripts: [ScriptedAsker.Script], threadURL: URL? = nil) async -> (store: Store, asker: ScriptedAsker, domain: UIDomain) {
        var domain = UIDomain()
        domain.undoValue = "undo"
        if threadURL != nil { domain.persistenceMode = .thread }
        let asker = ScriptedAsker()
        asker.scripts(scripts)
        let store = makeStore(domain: domain, asker: asker, threadURL: threadURL)
        store.ask(Self.whole)
        await settle(store)
        return (store, asker, domain)
    }

    /// The reader's yes, or no, to the card that waits, and what comes after it.
    private func answer(_ isYes: Bool, in store: Store) async throws {
        let turn = try #require(store.turns.last)
        #expect(store.proposalPhase(for: turn) == .awaiting)
        if isYes { store.confirmProposal(turn) } else { store.declineProposal(turn) }
        await store.flushProposal()
        await settle(store)
    }

    private func questions(_ store: Store) -> [String] { store.turns.map(\.question) }

    /// The note under each turn, or the lines over its card.
    private func notes(_ store: Store) -> [String?] {
        store.turns.map { turn in
            let waits = AskProposalLine.shows(over: turn.answer, at: store.proposalPhase(for: turn))
            return waits ? AskProposalLine.words(over: turn) : AskFurtherChangesNote.words(under: turn, showsProposalLine: false)
        }
    }

    // MARK: - One card at a time

    /// Whichever way each card is answered, the next comes by itself, and only
    /// then.
    @Test(arguments: [[true, true, true], [false, true, false], [false, false, false]])
    func eachAnswerBringsTheNextCard(answers: [Bool]) async throws {
        let (store, asker, domain) = await chat([Self.offering("Lend", next: [Self.rate, Self.clear]), Self.offering("Rate"), Self.offering("Clear")])
        #expect(questions(store) == [Self.whole])
        for (index, isYes) in answers.enumerated() {
            #expect(store.turns.count == index + 1 && asker.changes.withLock { $0.count } == index)
            try await answer(isYes, in: store)
        }
        #expect(questions(store) == [Self.whole, Self.rate, Self.clear])
        #expect(asker.changes.withLock { $0.map(\.change) } == [Self.rate, Self.clear])
        #expect(asker.changes.withLock { $0.map(\.further) } == [AskFurtherChanges(next: [Self.clear]), nil])
        #expect(store.turns.map(\.origin) == [.typed, .furtherChange, .furtherChange])
        #expect(domain.performed.proposals.map(\.title) == zip(["Lend", "Rate", "Clear"], answers).filter(\.1).map(\.0))
        #expect(notes(store) == [nil, nil, nil] && store.turns.allSatisfy { !$0.goesOn && $0.further == nil })
    }

    /// Each says what comes after it, over its card, until it is answered.
    @Test func eachCardSaysWhatComesAfterIt() async throws {
        let (store, _, _) = await chat([Self.offering("Lend", next: [Self.rate, Self.clear]), Self.offering("Rate"), Self.offering("Clear")])
        let waits = "Nothing changes until you choose “Do”."
        #expect(notes(store) == ["\(waits)\nStill to come: “rate Emma” and “clear the list”."])
        try await answer(true, in: store)
        #expect(notes(store) == [nil, "\(waits)\nStill to come: “clear the list”."])
        try await answer(true, in: store)
        #expect(notes(store) == [nil, nil, waits])
    }

    /// The fourth and those after it are said to be left out over the first card,
    /// and under it for good.
    @Test func thosePastTheThirdAreSaidToBeLeftOut() async throws {
        let (store, _, _) = await chat([
            Self.offering("Lend", next: [Self.rate, Self.clear], leftOut: [Self.print]), Self.offering("Rate"), Self.offering("Clear")
        ])
        let leftOut = "Left out: “print it”. Ask again for what you still want."
        #expect(notes(store) == ["Nothing changes until you choose “Do”.\nStill to come: “rate Emma” and “clear the list”.\n\(leftOut)"])
        try await answer(true, in: store)
        #expect(notes(store) == [leftOut, "Nothing changes until you choose “Do”.\nStill to come: “clear the list”."])
    }

    /// Each has an undo of its own, and the last one done is the first to go back.
    @Test func eachIsUndoneByItself() async throws {
        let (store, _, domain) = await chat([Self.offering("Lend", next: [Self.rate]), Self.offering("Rate")])
        try await answer(true, in: store)
        try await answer(true, in: store)
        #expect(store.undoableTurns.map(\.question) == [Self.rate, Self.whole])
        store.undoProposal(try #require(store.undoableTurns.first))
        await store.flushProposal()
        #expect(domain.undone.log.proposals.map(\.title) == ["Rate"])
        #expect(store.undoableTurns.map(\.question) == [Self.whole] && store.turns.count == 2)
    }

    // MARK: - One that is no card

    /// What a change came to, without a card, is said in its turn, and the next
    /// comes at once: one that isn't there, an answer, and a failure.
    @Test(arguments: [0, 1]) func oneThatCantBeDoneIsPassed(way: Int) async throws {
        let first = way == 0
            ? Self.ends(AskAnswer(text: "There is no Ulysses."), next: [Self.rate])
            : .init(events: [.tier(.onDevice), .furtherChanges(AskFurtherChanges(next: [Self.rate]))], error: AskError.couldNotAnswer)
        let (store, _, _) = await chat([first, Self.offering("Rate")])
        #expect(questions(store) == [Self.whole, Self.rate])
        #expect(way == 0 ? store.turns[0].text == "There is no Ulysses." : store.turns[0].failure?.error == .couldNotAnswer)
        #expect(store.proposalPhase(for: store.turns[1]) == .awaiting && notes(store)[0] == nil)
    }

    /// A change the app couldn't make is over too: its card still says so.
    @Test func oneThatFailedIsPassed() async throws {
        var domain = UIDomain()
        domain.performError = URLError(.badServerResponse)
        let asker = ScriptedAsker()
        asker.scripts([Self.offering("Lend", next: [Self.rate]), Self.offering("Rate")])
        let store = makeStore(domain: domain, asker: asker)
        store.ask(Self.whole)
        await settle(store)
        try await answer(true, in: store)
        #expect(questions(store) == [Self.whole, Self.rate])
        guard case .failed = store.proposalPhase(for: store.turns[0]) else { Issue.record("not a failure"); return }
    }

    /// One that asks for something waits, and says what comes after it. The answer
    /// is a turn of its own, and the next comes after that one.
    @Test func oneThatAsksWaitsForItsAnswer() async throws {
        let (store, asker, _) = await chat([
            Self.asksBack("How many stars?", next: [Self.clear]), Self.offering("Rate", next: [Self.clear]), Self.offering("Clear")
        ])
        #expect(questions(store) == [Self.whole] && notes(store) == ["Still to come: “clear the list”."])
        store.ask("Four")
        #expect(notes(store)[0] == "Still to come: “clear the list”.", "Nothing is left out until the engine has read it.")
        await settle(store)
        #expect(notes(store) == [nil, "Nothing changes until you choose “Do”.\nStill to come: “clear the list”."])
        #expect(asker.changes.withLock { $0.isEmpty })
        try await answer(true, in: store)
        #expect(questions(store) == [Self.whole, "Four", Self.clear])
    }

    /// Chosen from the form of what was asked, the card goes on as the answer
    /// would have. Any other card of the list ends them.
    @Test(arguments: [true, false]) func aCardFromItsFormGoesOn(isTheAnswer: Bool) async throws {
        let (store, _, _) = await chat([Self.asksBack("How many stars?", next: [Self.clear]), Self.offering("Clear")])
        let proposal = try AskProposal(title: "Rate", actionLabel: "Do", payload: AskActionRequest(action: isTheAnswer ? "rate" : "lend"))
        _ = await store.offer(proposal, about: [])
        #expect(notes(store)[0] == (isTheAnswer ? nil : "Left out: “clear the list”. Ask again for what you still want."))
        try await answer(true, in: store)
        #expect(questions(store) == [Self.whole, "Rate"] + (isTheAnswer ? [Self.clear] : []))
    }

    // MARK: - What ends them

    /// Something else asked while the card waits ends what hadn't come, and the
    /// thread says so under the card.
    @Test func aNewMessageEndsWhatHadntCome() async throws {
        let (store, asker, domain) = await chat([
            Self.offering("Lend", next: [Self.rate, Self.clear], leftOut: [Self.print]), Self.ends(AskAnswer(text: "Two."))
        ])
        store.ask("How many are lent?")
        let leftOut = "Left out: “rate Emma”, “clear the list”, and “print it”. Ask again for what you still want."
        #expect(notes(store)[0] == leftOut)
        await settle(store)
        #expect(questions(store) == [Self.whole, "How many are lent?"] && notes(store) == [leftOut, nil])
        #expect(asker.changes.withLock { $0.isEmpty } && domain.performed.proposals.isEmpty)
    }

    /// Something else than the answer to what was asked ends them once it has been
    /// read.
    @Test func somethingElseThanTheAnswerEndsThem() async throws {
        let (store, _, _) = await chat([Self.asksBack("How many stars?", next: [Self.clear]), Self.ends(AskAnswer(text: "Two."))])
        store.ask("How many are lent?")
        await settle(store)
        #expect(questions(store) == [Self.whole, "How many are lent?"])
        #expect(notes(store) == ["Left out: “clear the list”. Ask again for what you still want.", nil])
    }

    /// Stopped while it is read, a change is the last that comes, and the ones
    /// after it are left out.
    @Test func stopEndsThem() async throws {
        let (store, asker, _) = await chat([
            Self.offering("Lend", next: [Self.rate, Self.clear]), .init(events: [.tier(.onDevice)], hangs: true)
        ])
        store.confirmProposal(try #require(store.turns.last))
        await yieldUntil { store.turns.count == 2 && asker.changes.withLock { $0.count } == 1 }
        store.stop(byReader: true)
        await settle(store)
        #expect(questions(store) == [Self.whole, Self.rate] && store.turns[1].stopped)
        #expect(notes(store) == [nil, "Left out: “clear the list”. Ask again for what you still want."])
    }

    /// Asked again after it, the change brings those after it again.
    @Test func tryAgainGoesOn() async throws {
        let (store, asker, _) = await chat([
            Self.offering("Lend", next: [Self.rate, Self.clear]), .init(events: [.tier(.onDevice)], hangs: true), Self.offering("Rate"), Self.offering("Clear")
        ])
        store.confirmProposal(try #require(store.turns.last))
        await yieldUntil { store.turns.count == 2 && asker.changes.withLock { $0.count } == 1 }
        store.stop(byReader: true)
        await eventually { !store.isChangingChat }
        store.retry(try #require(store.turns.last))
        await settle(store)
        #expect(questions(store) == [Self.whole, Self.rate])
        #expect(notes(store)[1] == "Nothing changes until you choose “Do”.\nStill to come: “clear the list”.")
        try await answer(true, in: store)
        #expect(questions(store) == [Self.whole, Self.rate, Self.clear])
    }

    /// A chat that ends takes them with it.
    @Test func newChatEndsThem() async throws {
        let (store, asker, _) = await chat([Self.offering("Lend", next: [Self.rate])])
        store.declineProposal(try #require(store.turns.last))
        store.startOver()
        await settle(store)
        await store.flushPersistence()
        #expect(store.turns.isEmpty)
        store.ask("How many are lent?")
        await settle(store)
        #expect(questions(store) == ["How many are lent?"])
        #expect(asker.changes.withLock { $0.count } <= 1)
    }

    // MARK: - A chat opened again

    /// Its card waits as any saved one does. Those to come don't come by
    /// themselves, whatever becomes of it, and the thread says that they were left
    /// out.
    @Test(arguments: [true, false]) func aChatOpenedAgainDoesntGoOn(isYes: Bool) async throws {
        let url = temporaryLocation("askkit-several").appendingPathExtension("json")
        defer { try? FileManager.default.removeItem(at: url) }
        let (store, _, domain) = await chat([Self.offering("Lend", next: [Self.rate, Self.clear])], threadURL: url)
        await store.flushPersistence()

        let asker = ScriptedAsker()
        let reopened = makeStore(domain: domain, asker: asker, threadURL: url)
        await reopened.restoreIfNeeded()
        let leftOut = "Left out: “rate Emma” and “clear the list”. Ask again for what you still want."
        #expect(notes(reopened) == ["Nothing changes until you choose “Do”.\n\(leftOut)"])
        try await answer(isYes, in: reopened)
        #expect(questions(reopened) == [Self.whole] && notes(reopened) == [leftOut])
        #expect(asker.changes.withLock { $0.isEmpty })
    }

    /// One that had gone on is saved as it went on: nothing is left out of it.
    @Test func whatCameIsntSaidToBeLeftOut() async throws {
        let url = temporaryLocation("askkit-several").appendingPathExtension("json")
        defer { try? FileManager.default.removeItem(at: url) }
        let (store, _, domain) = await chat([Self.offering("Lend", next: [Self.rate]), Self.offering("Rate")], threadURL: url)
        try await answer(true, in: store)
        await store.flushPersistence()
        let reopened = makeStore(domain: domain, asker: ScriptedAsker(), threadURL: url)
        await reopened.restoreIfNeeded()
        #expect(questions(reopened) == [Self.whole, Self.rate])
        #expect(reopened.turns.allSatisfy { $0.further == nil } && reopened.proposalPhase(for: reopened.turns[1]) == .awaiting)
    }

    // MARK: - VoiceOver

    /// What comes after is in the line over the card, which VoiceOver lands on
    /// ahead of it, and hears as the turn ends where its focus is elsewhere.
    @Test func whatComesAfterIsHeardBeforeTheCard() async throws {
        let (store, _, _) = await chat([Self.offering("Lend", next: [Self.rate])])
        let turn = try #require(store.turns.last)
        #expect(AskAnnouncement.terminal(for: turn) == AskProposalLine.words(over: turn))
        #expect(AskAnnouncement.terminal(for: turn)?.hasSuffix("Still to come: “rate Emma”.") == true)
        #expect(AskWaitRowHandoff.successor(hadFocus: true, leaving: turn, showsProposalLine: true) == .card)
    }

    /// A follower that comes by itself leaves VoiceOver on what came of the card
    /// before it.
    @Test func whatCameOfTheCardBeforeKeepsItsFocus() async throws {
        let (store, _, _) = await chat([Self.offering("Lend", next: [Self.rate]), Self.offering("Rate")])
        let first = try #require(store.turns.last)
        store.confirmProposal(first, awaitingTheOutcome: true)
        await store.flushProposal()
        await settle(store)
        #expect(store.turns.count == 2 && store.proposalOutcomeFocus == first.id)
        #expect(store.proposalAnnouncement?.line == "Marked The Peregrine as lent.")
    }
}

#endif
