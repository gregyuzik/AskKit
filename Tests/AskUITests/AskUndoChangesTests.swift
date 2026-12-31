#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Foundation
import Synchronization
import Testing

@testable import AskUI

/// Undo on the store: at most once, saved before the domain is asked, on any
/// turn of any chat kept, and the card, the chat's file and the window's undo
/// stack saying the same.
@MainActor @Suite(.hangBackstop) struct AskUndoChangesTests {
    private static let lent = "Marked The Peregrine as lent."
    private static let back = "Back on the shelf."

    private static func lend(_ title: String) -> AskProposal {
        AskProposal(title: "Mark \(title) as lent", actionLabel: "Mark as lent")
    }

    /// What was asked about, oldest first.
    private func asked(_ log: PerformLog) -> [String] {
        log.proposals.map { $0.title.replacing("Mark ", with: "").replacing(" as lent", with: "") }
    }

    private static func offering(_ title: String) -> ScriptedAsker.Script {
        .init(events: [.tier(.privateCloud), .answer(AskAnswer(text: "", proposal: lend(title)))])
    }

    // MARK: - A chat with changes in it

    /// A store whose every answer offers to lend something, over files of its
    /// own, with a domain whose changes can be undone.
    private struct Chat {
        let domain: UIDomain
        let store: AskConversationStore<UIDomain>
        let asker: ScriptedAsker
        let files: HeldFiles
        let folder: (folder: URL, thread: URL, archive: URL)
        /// What an undo's wait is counted on, which stands until a test moves
        /// it.
        let clock: TestClock

        /// The turns' cards, oldest first.
        @MainActor var phases: [AskProposalPhase?] { store.turns.map { store.proposalPhase(for: $0) } }

        /// Undo `turn`'s change and leave the app at it: that one parks, and
        /// the ones after it don't.
        @MainActor func leaveStuck(_ turn: AskTurn<UIRow>, in window: UndoManager? = nil) async {
            let host = domain.undone.log
            host.parks.withLock { $0 = true }
            store.undoProposal(turn, undoManager: window)
            await host.isParked()
            host.parks.withLock { $0 = false }
        }

        /// Let the wait for the one that is out run out.
        @MainActor func waitItOut() async {
            await yieldUntil { clock.sleepers == 1 }
            clock.advance(by: AskUndoQueue.patience)
        }

        /// The same files, as a launch after this one opens them.
        @MainActor func relaunched() async -> AskConversationStore<UIDomain> {
            let store = makeStore(
                domain: domain, asker: ScriptedAsker(), files: HeldFiles(thread: folder.thread, archive: folder.archive)
            )
            await store.restoreIfNeeded()
            return store
        }

        func onDisk() async -> [AskProposalOutcome?] {
            await files.threadOnDisk.load().entries.map(\.proposalOutcome)
        }

        func remove() { try? FileManager.default.removeItem(at: folder.folder) }
    }

    /// A chat that made a change for each of `titles`, oldest first.
    private func chat(
        lending titles: [String] = ["The Peregrine"], undoManager: UndoManager? = nil,
        _ change: (inout UIDomain) -> Void = { _ in }
    ) async throws -> Chat {
        var domain = UIDomain()
        domain.persistenceMode = .thread
        domain.undoValue = "office"
        change(&domain)
        let folder = try privateFolder()
        let files = HeldFiles(thread: folder.thread, archive: folder.archive)
        let asker = ScriptedAsker()
        let clock = TestClock()
        let store = makeStore(domain: domain, asker: asker, files: files, undoClock: clock)
        for title in titles {
            asker.script(Self.offering(title))
            store.ask("Lend \(title).")
            await settle(store)
            store.confirmProposal(try #require(store.turns.last), undoManager: undoManager)
            await store.flushProposal()
        }
        return Chat(domain: domain, store: store, asker: asker, files: files, folder: folder, clock: clock)
    }

    // MARK: - The card's Undo

    @Test func aChangeIsUndoneOnceAndSaysSo() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        let (store, turn) = (chat.store, try #require(chat.store.turns.last))
        #expect(store.canUndoProposal(turn) && store.undoableTurns == [turn])
        chat.domain.undone.log.watchedThread.withLock { $0 = chat.folder.thread }

        store.undoProposal(turn)
        store.undoProposal(turn)
        #expect(store.proposalPhase(for: turn) == .undoing(Self.lent) && !store.canUndoProposal(turn))
        await store.flushProposal()

        #expect(asked(chat.domain.undone.log) == ["The Peregrine"])
        #expect(chat.domain.undone.handed.withLock { $0.map { $0.undo(as: String.self) } } == ["office"])
        #expect(chat.domain.undone.handed.withLock { $0.first?.line } == Self.lent)
        #expect(chat.domain.undone.log.outcomesOnDiskAtEntry.withLock { $0 } == [.undoing], "saved before the domain was asked")
        #expect(chat.domain.undone.log.ranOnTheMainThread.withLock { $0 } == [false])
        #expect(store.proposalPhase(for: turn) == .undone(Self.back))
        #expect(store.proposalAnnouncement?.line == Self.back)
        #expect(await chat.onDisk() == [.undone(Self.back)])
        // The engine hears each, in order, so the model is told.
        await eventually { chat.asker.outcomes.withLock { $0.count } == 4 }
        #expect(chat.asker.outcomes.withLock { $0.map(\.outcome) } == [.performing, .confirmed(Self.lent), .undoing, .undone(Self.back)])

        // Undone is undone, and the card's own buttons don't come back.
        store.undoProposal(turn)
        store.confirmProposal(turn)
        await store.flushProposal()
        #expect(chat.domain.undone.log.proposals.count == 1 && chat.domain.performed.proposals.count == 1)
    }

    @Test func aChangeWithNoUndoOffersNone() async throws {
        let chat = try await chat { $0.undoValue = nil }
        defer { chat.remove() }
        let turn = try #require(chat.store.turns.last)
        #expect(!chat.store.canUndoProposal(turn) && chat.store.undoableTurns.isEmpty)
        chat.store.undoProposal(turn)
        await chat.store.flushProposal()
        #expect(chat.domain.undone.log.proposals.isEmpty)
        #expect(chat.store.proposalPhase(for: turn) == .done(Self.lent))
    }

    /// Any turn, not only the newest, and while another question is being
    /// answered, which goes on.
    @Test func anOlderChangeIsUndoneDuringAnotherQuestion() async throws {
        let chat = try await chat(lending: ["The Peregrine", "Rumours"])
        defer { chat.remove() }
        let store = chat.store
        chat.asker.script(.init(events: [.tier(.privateCloud), .partial("Two")], hangs: true))
        store.ask("How many are lent?")
        await yieldUntil { store.turns.last?.text == "Two" }

        store.undoProposal(store.turns[0])
        await store.flushProposal()
        #expect(store.turns.map { store.proposalPhase(for: $0) } == [.undone(Self.back), .done(Self.lent), nil])
        #expect(store.isThinking && store.turns.last?.text == "Two")
        store.stop(byReader: true)
    }

    /// The app refused: the change stands, the card says why, and Undo is
    /// there to try again.
    @Test(arguments: ["This was edited since.", nil]) func aRefusedUndoLeavesTheChange(line: String?) async throws {
        let chat = try await chat()
        defer { chat.remove() }
        let (store, turn) = (chat.store, try #require(chat.store.turns.last))
        chat.domain.undone.error.withLock { $0 = line.map { AskProposalFailure(line: $0) } ?? CancellationError() }
        store.undoProposal(turn)
        await store.flushProposal()
        #expect(store.proposalPhase(for: turn) == .undoFailed(line, done: Self.lent) && store.canUndoProposal(turn))
        #expect(store.proposalAnnouncement?.line == line ?? AskAnnouncement.notUndone)
        #expect(await chat.onDisk() == [.confirmed(Self.lent)])

        // Read back with why, and tried again there.
        let relaunched = await chat.relaunched()
        let readBack = try #require(relaunched.turns.last)
        #expect(relaunched.proposalPhase(for: readBack) == .undoFailed(line, done: Self.lent))
        chat.domain.undone.error.withLock { $0 = nil }
        relaunched.undoProposal(readBack)
        await relaunched.flushProposal()
        #expect(relaunched.proposalPhase(for: readBack) == .undone(Self.back))
    }

    // MARK: - Saved first

    /// The app quit between the save and what came of it: nobody knows whether
    /// it was undone, so the card says that and takes no tap.
    @Test func anUndoTheAppQuitDuringTakesNoTap() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        chat.domain.undone.log.parks.withLock { $0 = true }
        chat.store.undoProposal(try #require(chat.store.turns.last))
        await chat.domain.undone.log.isParked()

        let relaunched = await chat.relaunched()
        let readBack = try #require(relaunched.turns.last)
        #expect(relaunched.proposalPhase(for: readBack) == .undoUnknown(Self.lent))
        #expect(!relaunched.canUndoProposal(readBack))
        relaunched.undoProposal(readBack)
        relaunched.confirmProposal(readBack)
        await relaunched.flushProposal()
        #expect(chat.domain.undone.log.proposals.count == 1)

        chat.domain.undone.log.release()
        await chat.store.flushProposal()
    }

    /// An undo the disk won't save is never carried out: done with the intent
    /// saved nowhere, it could be done again after a quit.
    @Test func anUndoTheDiskRefusesIsNotCarriedOut() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        let (store, turn) = (chat.store, try #require(chat.store.turns.last))
        chat.files.refuse(.save)
        store.undoProposal(turn)
        await store.flushProposal()
        #expect(chat.domain.undone.log.proposals.isEmpty)
        #expect(store.proposalPhase(for: turn) == .undoFailed(nil, done: Self.lent))

        chat.files.allow(.save)
        store.undoProposal(turn)
        await store.flushProposal()
        #expect(store.proposalPhase(for: turn) == .undone(Self.back))
    }

    // MARK: - In other chats

    /// For as long as the chat is kept: after a relaunch, and in an earlier
    /// chat opened again, whose turn says so once more when it is next opened.
    @Test func aChangeIsUndoneInAChatReadBack() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        let store = await chat.relaunched()
        #expect(store.canUndoProposal(try #require(store.turns.last)))
        store.startOver()
        await store.flushPersistence()

        await store.openThread(try #require(store.history.first))
        store.undoProposal(try #require(store.turns.last))
        await store.flushProposal()
        #expect(store.proposalPhase(for: try #require(store.turns.last)) == .undone(Self.back))
        store.startOver()
        await store.flushPersistence()
        await store.openThread(try #require(store.history.first))
        #expect(store.proposalPhase(for: try #require(store.turns.last)) == .undone(Self.back))
        #expect(chat.domain.undone.log.proposals.count == 1)
    }

    /// New Chat while the domain works: what comes of the undo reaches the
    /// chat where it is filed, and shows on it opened again meanwhile.
    @Test(arguments: [true, false]) func anUndoOutlivesItsChatOnScreen(reopensMeanwhile: Bool) async throws {
        let chat = try await chat()
        defer { chat.remove() }
        let store = chat.store
        chat.domain.undone.log.parks.withLock { $0 = true }
        store.undoProposal(try #require(store.turns.last))
        await chat.domain.undone.log.isParked()
        store.startOver()
        await store.flushPersistence()
        if reopensMeanwhile {
            await store.openThread(try #require(store.history.first))
            let readBack = try #require(store.turns.last)
            #expect(store.proposalPhase(for: readBack) == .undoing(Self.lent))
            store.undoProposal(readBack)
        }
        chat.domain.undone.log.release()
        await store.flushProposal()
        await store.flushPersistence()
        if !reopensMeanwhile {
            let filed = try #require(store.history.first)
            #expect(await chat.files.archiveOnDisk.entries(for: filed.id).entries.map(\.proposalOutcome) == [.undone(Self.back)])
            await store.openThread(filed)
        }
        #expect(store.proposalPhase(for: try #require(store.turns.last)) == .undone(Self.back))
        #expect(chat.domain.undone.log.proposals.count == 1)
    }

    /// An undo whose host never returns holds up the ones after it in its own
    /// chat, and no other chat's.
    @Test func anUndoThatNeverReturnsHoldsUpNoOtherChat() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        let store = chat.store
        let host = chat.domain.undone.log
        host.parks.withLock { $0 = true }
        store.undoProposal(try #require(store.turns.last))
        await host.isParked()
        host.parks.withLock { $0 = false }
        store.startOver()

        chat.asker.script(Self.offering("Rumours"))
        store.ask("Lend Rumours.")
        await settle(store)
        let turn = try #require(store.turns.last)
        store.confirmProposal(turn)
        await eventually { store.canUndoProposal(turn) }
        #expect(await store.undoChanges([turn]).map(\.proposalOutcome) == [.undone(Self.back)])
        #expect(asked(host) == ["The Peregrine", "Rumours"])
        host.release()
        await store.flushProposal()
    }

    /// Opened again while its undo is out, a chat still undoes one change at a
    /// time.
    @Test func aChatOpenedAgainWaitsForItsOwnUndo() async throws {
        let chat = try await chat(lending: ["The Peregrine", "Rumours"])
        defer { chat.remove() }
        let store = chat.store
        let host = chat.domain.undone.log
        host.parks.withLock { $0 = true }
        store.undoProposal(try #require(store.turns.last))
        await host.isParked()
        host.parks.withLock { $0 = false }
        store.startOver()
        await store.flushPersistence()
        await store.openThread(try #require(store.history.first))
        store.undoProposal(try #require(store.turns.first))
        await store.flushPersistence()
        #expect(asked(host) == ["Rumours"], "The first is still out.")
        host.release()
        await store.flushProposal()
        #expect(asked(host) == ["Rumours", "The Peregrine"])
        #expect(store.turns.map { store.proposalPhase(for: $0) } == [.undone(Self.back), .undone(Self.back)])
    }

    /// New Chat in the same moment: the undo was never saved, so nothing was
    /// put back, and the chat opened again offers it.
    @Test func anUndoWhoseChatEndsBeforeItIsSavedIsNotCarriedOut() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        let store = chat.store
        store.undoProposal(try #require(store.turns.last))
        store.startOver()
        await store.flushProposal()
        await store.flushPersistence()
        #expect(chat.domain.undone.log.proposals.isEmpty)
        await store.openThread(try #require(store.history.first))
        let readBack = try #require(store.turns.last)
        #expect(store.proposalPhase(for: readBack) == .undoFailed(nil, done: Self.lent) && store.canUndoProposal(readBack))
    }

    /// Tapped while the archive files the chat for an earlier one to open, it
    /// is in the filing the reader comes back to.
    @Test func anUndoTappedAsAnEarlierChatOpensIsFiled() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        let store = chat.store
        await chat.files.archiveOnDisk.archive([earlierEntry("What did I play?")], at: .now)
        await store.keeper.loadHistory()
        let earlier = try #require(store.history.first)
        let filing = chat.files.hold(.before(.file))
        let opening = Task { await store.openThread(earlier) }
        await filing.isParked()
        store.undoProposal(try #require(store.turns.last))
        filing.release()
        await opening.value
        await store.flushProposal()
        await store.flushPersistence()
        #expect(store.turns.map(\.question) == ["What did I play?"])
        let filed = try #require(store.history.first { $0.id != earlier.id })
        #expect(await chat.files.archiveOnDisk.entries(for: filed.id).entries.map(\.proposalOutcome) == [.undone(Self.back)])
    }

    /// A chat kept for the process alone has no file to save to first.
    @Test func aChatThatIsntKeptUndoesToo() async throws {
        let chat = try await chat { $0.persistenceMode = .perLaunch }
        defer { chat.remove() }
        let turn = try #require(chat.store.turns.last)
        chat.store.undoProposal(turn)
        await chat.store.flushProposal()
        #expect(chat.store.proposalPhase(for: turn) == .undone(Self.back))
    }

    // MARK: - One that never returns

    /// It holds up the others in its chat, since a later change can be to what
    /// an earlier one made, but not for good. Its own card goes on saying that
    /// it is under way, and takes its answer however late that comes.
    @Test func anUndoThatNeverReturnsHoldsUpAnotherCardOnlySoLong() async throws {
        let chat = try await chat(lending: ["The Peregrine", "Dune", "Rumours"])
        defer { chat.remove() }
        let (store, host) = (chat.store, chat.domain.undone.log)
        await chat.leaveStuck(store.turns[2])
        store.undoProposal(store.turns[1])
        store.undoProposal(store.turns[1])
        #expect(chat.phases == [.done(Self.lent), .undoing(Self.lent), .undoing(Self.lent)], "one that waits says it is under way")
        #expect(store.undoableTurns == [store.turns[0]])
        await store.flushPersistence()
        #expect(asked(host) == ["Rumours"], "in the order they were chosen")

        await chat.waitItOut()
        await eventually { chat.phases[1] == .undone(Self.back) }
        // Nothing waits for that one again.
        store.undoProposal(store.turns[0])
        await eventually { chat.phases[0] == .undone(Self.back) }
        #expect(asked(host) == ["Rumours", "Dune", "The Peregrine"])
        #expect(chat.phases[2] == .undoing(Self.lent))
        await store.flushPersistence()
        #expect(await chat.onDisk() == [.undone(Self.back), .undone(Self.back), .undoing])

        host.release()
        await store.flushProposal()
        #expect(chat.phases == [.undone(Self.back), .undone(Self.back), .undone(Self.back)])
        #expect(await chat.onDisk() == [.undone(Self.back), .undone(Self.back), .undone(Self.back)])
        #expect(host.proposals.count == 3)
    }

    /// The app quit with one undo out and another behind it. Only the first
    /// can have happened: the second was asked of nobody, so its change reads
    /// back done, with its Undo.
    @Test func anUndoStillWaitingAsTheAppQuitsWasNeverAskedFor() async throws {
        let chat = try await chat(lending: ["The Peregrine", "Rumours"])
        defer { chat.remove() }
        let host = chat.domain.undone.log
        await chat.leaveStuck(chat.store.turns[1])
        chat.store.undoProposal(chat.store.turns[0])
        // As any save of the chat would write it.
        chat.store.rate(chat.store.turns[1], .positive)
        await chat.store.flushPersistence()
        #expect(await chat.onDisk() == [.confirmed(Self.lent), .undoing])

        let relaunched = await chat.relaunched()
        #expect(relaunched.turns.map { relaunched.proposalPhase(for: $0) } == [.done(Self.lent), .undoUnknown(Self.lent)])
        #expect(relaunched.undoableTurns == [relaunched.turns[0]])
        relaunched.undoProposal(relaunched.turns[0])
        await relaunched.flushProposal()
        #expect(relaunched.proposalPhase(for: relaunched.turns[0]) == .undone(Self.back))
        #expect(asked(host) == ["Rumours", "The Peregrine"])
    }

    /// Its chat has gone by the time it answers. What came of it reaches the
    /// chat where that is filed, and brings back none that was deleted. The one
    /// that waited behind it goes with the chat, its change as it was.
    @Test(arguments: ["filed", "deleted", "deleted with the rest"]) func anAnswerThatComesAfterItsChatLeft(chatIs now: String) async throws {
        let chat = try await chat(lending: ["The Peregrine", "Rumours"])
        defer { chat.remove() }
        let (store, host) = (chat.store, chat.domain.undone.log)
        await chat.leaveStuck(store.turns[1])
        store.undoProposal(store.turns[0])
        if now == "deleted with the rest" { store.deleteAllThreads() } else { store.startOver() }
        await store.flushPersistence()
        if now == "deleted" { await store.deleteThread(try #require(store.history.first)) }
        await chat.waitItOut()
        host.release()
        await store.flushProposal()
        await store.flushPersistence()
        #expect(asked(host) == ["Rumours"])
        #expect(store.turns.isEmpty)

        await store.loadHistory()
        #expect(await chat.files.threadOnDisk.load().entries.isEmpty)
        guard now == "filed" else {
            #expect(store.history.isEmpty)
            #expect(await chat.files.archiveOnDisk.summaries().isEmpty)
            return
        }
        let filed = try #require(store.history.first)
        #expect(await chat.files.archiveOnDisk.entries(for: filed.id).entries.map(\.proposalOutcome) == [
            .confirmed(Self.lent), .undone(Self.back)
        ])
        await store.openThread(filed)
        #expect(chat.phases == [.done(Self.lent), .undone(Self.back)])
        store.undoProposal(store.turns[0])
        await store.flushProposal()
        #expect(chat.phases == [.undone(Self.back), .undone(Self.back)])
    }

    /// Several at once keep their order, newest first, past one that never
    /// returns, which is handed back as it stands.
    @Test func undoingSeveralGoesPastOneThatNeverReturns() async throws {
        let chat = try await chat(lending: ["The Peregrine", "Rumours", "Dune"])
        defer { chat.remove() }
        let (store, host) = (chat.store, chat.domain.undone.log)
        host.parks.withLock { $0 = true }
        let undoing = Task { await store.undoChanges(store.turns) }
        await host.isParked()
        host.parks.withLock { $0 = false }
        await store.flushPersistence()
        #expect(asked(host) == ["Dune"])
        await chat.waitItOut()
        let ended = await undoing.value
        #expect(asked(host) == ["Dune", "Rumours", "The Peregrine"])
        #expect(ended.map(\.id) == store.turns.reversed().map(\.id))
        #expect(ended.map(\.proposalOutcome) == [.undoing, .undone(Self.back), .undone(Self.back)])
        host.release()
        await store.flushProposal()
        #expect(chat.phases[2] == .undone(Self.back))
    }

    /// A Redo rests on what came of its own undo, so it waits for that however
    /// long it takes, and holds up no other card meanwhile.
    @Test func aRedoWaitsForItsOwnUndoAndHoldsUpNoOther() async throws {
        let window = UndoManager()
        let chat = try await chat(lending: ["The Peregrine", "Rumours"], undoManager: window)
        defer { chat.remove() }
        let (store, host) = (chat.store, chat.domain.undone.log)
        await chat.leaveStuck(store.turns[1], in: window)
        window.redo()
        store.undoProposal(store.turns[0], undoManager: window)
        await chat.waitItOut()
        await eventually { chat.phases[0] == .undone(Self.back) }
        #expect(chat.phases[1] == .undoing(Self.lent))
        #expect(chat.domain.performed.proposals.count == 2, "nothing to redo yet")

        host.release()
        await store.flushProposal()
        #expect(chat.phases == [.undone(Self.back), .done(Self.lent)])
        #expect(asked(chat.domain.performed) == ["The Peregrine", "Rumours", "Rumours"])
        #expect(window.canUndo && window.canRedo)
    }

    // MARK: - Chats saved before

    /// A turn as a build saved it, whose card says `outcome`, with `undo`
    /// where the build kept one.
    private static func saved(_ outcome: String, undo: String? = nil, kind: String = "perform") -> String {
        """
        {
          "id": "\(UUID().uuidString)", "question": "Lend it.", "text": "", "tier": "privateCloud", "replyReader": 1,
          "askedAt": 820350894.5, "stopped": false, "failureIsRetryable": false, "summarizedBefore": false,
          "answerSawPhoto": false, "proposalOutcome": \(outcome)\(undo.map { #", "proposalUndo": \#($0)"# } ?? ""),
          "answer": {
            "text": "", "matches": [], "tiles": [], "followUps": [], "isTruncated": false,
            "proposal": {
              "id": "\(UUID().uuidString)", "kind": "\(kind)", "title": "Mark it as lent", "actionLabel": "Mark as lent",
              "payload": ""
            }
          }
        }
        """
    }

    /// The forms 0.12.0 wrote, which had no undo, and the ones a build that had
    /// undo and saved each at the tap wrote. That one's file says the same of an
    /// undo that waited as of one that was out, so neither says what came of it.
    /// Saved again, each is as it was.
    @Test func aChatSavedBeforeOpensUnchanged() async throws {
        let out = #"{"asked": 1, "line": "Lent.", "value": "Im9mZmljZSI="}"#
        let forms: [(turn: String, phase: AskProposalPhase)] = [
            (Self.saved(#"{"confirmed": {"_0": "Lent."}}"#), .done("Lent.")),
            (Self.saved(#"{"declined": {}}"#), .declined),
            (Self.saved(#"{"handedOff": {}}"#, kind: "handOff"), .handedOff(nil)),
            (Self.saved(#"{"performing": {}}"#), .outcomeUnknown),
            (Self.saved(#"{"confirmed": {"_0": "Lent."}}"#, undo: #"{"asked": 0, "value": "Im9mZmljZSI="}"#), .done("Lent.")),
            (
                Self.saved(
                    #"{"confirmed": {"_0": "Lent."}}"#,
                    undo: #"{"asked": 1, "value": "Im9mZmljZSI=", "refusal": {"line": "Edited since."}}"#
                ),
                .undoFailed("Edited since.", done: "Lent.")
            ),
            (Self.saved(#"{"undone": {"_0": "Back."}}"#, undo: #"{"asked": 1}"#), .undone("Back.")),
            (Self.saved(#"{"undoing": {}}"#, undo: out), .undoUnknown("Lent.")),
            (Self.saved(#"{"undoing": {}}"#, undo: out), .undoUnknown("Lent."))
        ]
        let chat = try await chat(lending: [])
        defer { chat.remove() }
        let file = Data("[\(forms.map(\.turn).joined(separator: ","))]".utf8)
        try file.write(to: chat.folder.thread)

        let store = await chat.relaunched()
        #expect(store.turns.map { store.proposalPhase(for: $0) } == forms.map(\.phase))
        #expect(store.undoableTurns == [store.turns[5], store.turns[4]])
        store.keeper.save(from: store)
        await store.flushPersistence()
        let again = try JSONSerialization.jsonObject(with: Data(contentsOf: chat.folder.thread)) as? NSArray
        #expect(again == (try JSONSerialization.jsonObject(with: file) as? NSArray))
    }

    // MARK: - Several

    /// Newest first, each once the one before it has ended, on past one the
    /// app refuses, and past a turn with nothing to undo.
    @Test func everyChangeIsUndoneNewestFirst() async throws {
        let chat = try await chat(lending: ["The Peregrine", "Rumours", "Dune"])
        defer { chat.remove() }
        let store = chat.store
        #expect(store.undoableTurns.map(\.id) == store.turns.reversed().map(\.id))
        store.undoProposal(store.turns[1])
        await store.flushProposal()
        chat.domain.undone.log.parks.withLock { $0 = true }

        let undoing = Task { await store.undoChanges(store.turns) }
        await chat.domain.undone.log.isParked()
        #expect(store.turns.map { store.proposalPhase(for: $0) } == [.done(Self.lent), .undone(Self.back), .undoing(Self.lent)])
        chat.domain.undone.error.withLock { $0 = AskProposalFailure(line: "Edited since.") }
        chat.domain.undone.log.release()
        let ended = await undoing.value
        #expect(asked(chat.domain.undone.log) == ["Rumours", "Dune", "The Peregrine"])
        #expect(ended.map(\.id) == [store.turns[2].id, store.turns[0].id])
        #expect(ended.allSatisfy { store.proposalPhase(for: $0) == .undoFailed("Edited since.", done: Self.lent) })
        #expect(await store.undoChanges([]).isEmpty)
    }

    @Test func aChatThatLeavesKeepsTheChangesNotYetAskedAbout() async throws {
        let chat = try await chat(lending: ["The Peregrine", "Rumours"])
        defer { chat.remove() }
        let store = chat.store
        chat.domain.undone.log.parks.withLock { $0 = true }
        let undoing = Task { await store.undoChanges(store.undoableTurns) }
        await chat.domain.undone.log.isParked()
        store.startOver()
        chat.domain.undone.log.release()
        #expect(await undoing.value.isEmpty)
        await store.flushPersistence()
        await store.openThread(try #require(store.history.first))
        #expect(store.turns.map { store.proposalPhase(for: $0) } == [.done(Self.lent), .undone(Self.back)])
        #expect(chat.domain.undone.log.proposals.count == 1)
    }

    // MARK: - The system's Undo and Redo

    /// The card, the file and the stack agree whichever way it was undone.
    @Test func theSystemsUndoAndRedoGoThroughTheCard() async throws {
        let window = UndoManager()
        let chat = try await chat(undoManager: window)
        defer { chat.remove() }
        let (store, turn) = (chat.store, try #require(chat.store.turns.last))
        #expect(window.undoActionName == "Mark as lent")

        window.undo()
        #expect(store.proposalPhase(for: turn) == .undoing(Self.lent))
        #expect(store.systemUndo?.turn == store.shown(turn.id) && store.systemUndo?.manager == ObjectIdentifier(window))
        await store.flushProposal()
        #expect(store.proposalPhase(for: turn) == .undone(Self.back) && !window.canUndo && window.canRedo)
        #expect(store.proposalAnnouncement?.isTheSystems == true)
        #expect(await chat.onDisk() == [.undone(Self.back)])

        window.redo()
        #expect(store.proposalPhase(for: turn) == .redoing(Self.back))
        await store.flushProposal()
        #expect(store.proposalPhase(for: turn) == .done(Self.lent) && window.canUndo && !window.canRedo)
        #expect(chat.domain.performed.proposals.count == 2)
        #expect(await chat.onDisk() == [.confirmed(Self.lent)])

        // And the card's own Undo leaves a Redo as the menu's does.
        store.undoProposal(turn, undoManager: window)
        await store.flushProposal()
        #expect(store.proposalAnnouncement?.isTheSystems == false)
        #expect(store.proposalPhase(for: turn) == .undone(Self.back) && !window.canUndo && window.canRedo)
        #expect(chat.domain.undone.log.proposals.count == 2)
    }

    /// Redo straight after Undo, with the domain still at work, waits for it
    /// and does the change again. Two changes back and forth are carried out
    /// in the order they were chosen.
    @Test func aRedoChosenDuringItsUndoWaitsForIt() async throws {
        let window = UndoManager()
        let chat = try await chat(lending: ["The Peregrine", "Rumours"], undoManager: window)
        defer { chat.remove() }
        chat.domain.undone.log.parks.withLock { $0 = true }
        window.undo()
        window.undo()
        window.redo()
        window.redo()
        await chat.domain.undone.log.isParked()
        #expect(asked(chat.domain.undone.log) == ["Rumours"], "one at a time")
        chat.domain.undone.log.release()
        await chat.store.flushProposal()
        #expect(asked(chat.domain.undone.log) == ["Rumours", "The Peregrine"])
        #expect(asked(chat.domain.performed).suffix(2) == ["The Peregrine", "Rumours"])
        #expect(chat.store.turns.map { chat.store.proposalPhase(for: $0) } == [.done(Self.lent), .done(Self.lent)])
        #expect(window.canUndo && !window.canRedo)
    }

    /// A refused undo is no Redo, and the next Undo is for the change under
    /// it. A Redo chosen meanwhile does nothing.
    @Test func aRefusedUndoLeavesTheStack() async throws {
        let window = UndoManager()
        let chat = try await chat(lending: ["The Peregrine", "Rumours"], undoManager: window)
        defer { chat.remove() }
        chat.domain.undone.error.withLock { $0 = AskProposalFailure(line: "Edited since.") }
        window.undo()
        window.redo()
        window.undo()
        await chat.store.flushProposal()
        #expect(chat.domain.performed.proposals.count == 2)
        #expect(chat.store.proposalPhase(for: chat.store.turns[1]) == .undoFailed("Edited since.", done: Self.lent))
        #expect(!window.canRedo && window.canUndo)
        chat.domain.undone.error.withLock { $0 = nil }
        window.undo()
        await chat.store.flushProposal()
        #expect(chat.store.proposalPhase(for: chat.store.turns[0]) == .undone(Self.back))
    }

    /// A redo the app couldn't do leaves the change undone, and says why.
    @Test func aRedoThatFailsLeavesTheChangeUndone() async throws {
        let window = UndoManager()
        let chat = try await chat(undoManager: window)
        defer { chat.remove() }
        window.undo()
        await chat.store.flushProposal()
        chat.files.refuse(.save)
        window.redo()
        await chat.store.flushProposal()
        let turn = try #require(chat.store.turns.last)
        #expect(chat.store.proposalPhase(for: turn) == .redoFailed(nil, undone: Self.back))
        #expect(chat.domain.performed.proposals.count == 1)
        #expect(!window.canUndo && !window.canRedo)
    }

    /// The change is on the stack of the window whose card made it. Undone
    /// from another window's, it leaves that one, and Redo is where it was
    /// undone.
    @Test func twoWindowsAgree() async throws {
        let (one, other) = (UndoManager(), UndoManager())
        let chat = try await chat(undoManager: one)
        defer { chat.remove() }
        #expect(one.canUndo && !other.canUndo)
        chat.store.undoProposal(try #require(chat.store.turns.last), undoManager: other)
        await chat.store.flushProposal()
        #expect(!one.canUndo && !one.canRedo && other.canRedo)
        #expect(chat.domain.undone.log.proposals.count == 1)
    }

    /// Nothing of a chat is left on the stack once it leaves the screen,
    /// however it goes, and a change that lands after is on none.
    @Test(arguments: ["New Chat", "Delete All Chats", "another chat"]) func aChatThatLeavesTakesItsUndoAlong(by way: String) async throws {
        let window = UndoManager()
        let chat = try await chat(undoManager: window)
        defer { chat.remove() }
        let store = chat.store
        await chat.files.archiveOnDisk.archive([earlierEntry("What did I play?")], at: .now)
        await store.keeper.loadHistory()
        #expect(window.canUndo)
        switch way {
        case "New Chat": store.startOver()
        case "Delete All Chats": store.deleteAllThreads()
        default: await store.openThread(try #require(store.history.first))
        }
        #expect(!window.canUndo && !window.canRedo && store.systemUndo == nil)
        await store.flushPersistence()
        #expect(chat.domain.undone.log.proposals.isEmpty)
    }

    @Test func aChangeMadeAfterItsChatLeftIsOnNoStack() async throws {
        let window = UndoManager()
        let chat = try await chat(lending: []) { $0.performed.parks.withLock { $0 = true } }
        defer { chat.remove() }
        chat.asker.script(Self.offering("Dune"))
        chat.store.ask("Lend Dune.")
        await settle(chat.store)
        chat.store.confirmProposal(try #require(chat.store.turns.last), undoManager: window)
        await chat.domain.performed.isParked()
        chat.store.startOver()
        chat.domain.performed.release()
        await chat.store.flushProposal()
        #expect(!window.canUndo)
        // In the chat opened again it is undone from the card.
        await chat.store.flushPersistence()
        await chat.store.openThread(try #require(chat.store.history.first))
        #expect(chat.store.canUndoProposal(try #require(chat.store.turns.last)))
    }

    // MARK: - Undo in words

    /// Asks for an undo of `turns`' changes, as "undo that" does, and says yes
    /// to its card.
    private func undo(_ turns: [AskTurn<UIRow>], in chat: Chat, undoManager: UndoManager? = nil) async throws -> AskTurn<UIRow> {
        let card = try AskProposal(undoing: turns.compactMap { $0.answer?.proposal })
        chat.asker.script(.init(events: [.tier(.onDevice), .answer(AskAnswer(text: "", proposal: card))]))
        chat.store.ask("Undo that.")
        await settle(chat.store)
        let turn = try #require(chat.store.turns.last)
        chat.store.confirmProposal(turn, undoManager: undoManager)
        return turn
    }

    /// The store says what can be undone with each request, newest first, and a
    /// yes to the card undoes what it names, as each card's own Undo does. The
    /// domain is never asked to perform it.
    @Test func undoEverythingUndoesEachNewestFirst() async throws {
        let window = UndoManager()
        let chat = try await chat(lending: ["The Peregrine", "Rumours", "Dune"], undoManager: window)
        defer { chat.remove() }
        let store = chat.store
        store.undoProposal(store.turns[1])
        await store.flushProposal()
        let turn = try await undo([store.turns[2], store.turns[0]], in: chat, undoManager: window)
        #expect(chat.asker.undoables.withLock { $0.last??.map(\.title) } == ["Mark Dune as lent", "Mark The Peregrine as lent"])
        await store.flushProposal()
        #expect(asked(chat.domain.undone.log) == ["Rumours", "Dune", "The Peregrine"])
        #expect(chat.domain.performed.proposals.count == 3)
        #expect(chat.phases == [.undone(Self.back), .undone(Self.back), .undone(Self.back), .done("Undone")])
        #expect(!store.canUndoProposal(turn) && store.undoableTurns.isEmpty)
        #expect(await chat.onDisk().last == .confirmed("Undone"))
        #expect(window.canRedo, "The system's Redo makes the last one undone again.")
    }

    /// One change says what its own card says.
    @Test(arguments: [nil, "This was edited since."]) func undoThatSaysWhatItsOwnCardDoes(refusal: String?) async throws {
        let chat = try await chat()
        defer { chat.remove() }
        if let refusal { chat.domain.undone.error.withLock { $0 = AskProposalFailure(line: refusal) } }
        let turn = try await undo([chat.store.turns[0]], in: chat)
        await chat.store.flushProposal()
        #expect(chat.store.proposalPhase(for: turn) == refusal.map { .failed($0, canRetry: true) } ?? .done(Self.back))
    }

    /// Some of them refused: the card says so, and each one's own says why. One
    /// undone from its own card before the yes counts as undone.
    @Test func undoEverythingSaysWhenSomeWerent() async throws {
        let chat = try await chat(lending: ["The Peregrine", "Rumours"])
        defer { chat.remove() }
        let store = chat.store
        let both = Array(store.turns)
        store.undoProposal(both[1])
        await store.flushProposal()
        chat.domain.undone.error.withLock { $0 = AskProposalFailure(line: "This was edited since.") }
        let turn = try await undo(both, in: chat)
        await store.flushProposal()
        #expect(store.proposalPhase(for: turn) == .failed(AskAnnouncement.notAllUndone, canRetry: true))
        #expect(chat.phases[0] == .undoFailed("This was edited since.", done: Self.lent))

        // Yes again, once the app can.
        chat.domain.undone.error.withLock { $0 = nil }
        store.confirmProposal(turn)
        await store.flushProposal()
        #expect(store.proposalPhase(for: turn) == .done("Undone") && chat.phases[0] == .undone(Self.back))
    }

    /// New Chat with the first of two undone: the other is left alone. Opened
    /// again, the card says so and takes a yes for the one that is left.
    @Test func undoEverythingStopsWithItsChatAndCanGoOn() async throws {
        let chat = try await chat(lending: ["The Peregrine", "Rumours"])
        defer { chat.remove() }
        let (store, host) = (chat.store, chat.domain.undone.log)
        host.parks.withLock { $0 = true }
        _ = try await undo(Array(store.turns), in: chat)
        await host.isParked()
        host.parks.withLock { $0 = false }
        store.startOver()
        host.release()
        await store.flushProposal()
        await store.flushPersistence()
        #expect(asked(host) == ["Rumours"])

        await store.openThread(try #require(store.history.first))
        let card = try #require(store.turns.last)
        #expect(chat.phases == [.done(Self.lent), .undone(Self.back), .failed(AskAnnouncement.notAllUndone, canRetry: true)])
        store.confirmProposal(card)
        await store.flushProposal()
        #expect(asked(host) == ["Rumours", "The Peregrine"])
        #expect(store.proposalPhase(for: card) == .done("Undone"))
    }
}

#endif
