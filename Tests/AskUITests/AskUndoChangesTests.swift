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
        let store = makeStore(domain: domain, asker: asker, files: files)
        for title in titles {
            asker.script(Self.offering(title))
            store.ask("Lend \(title).")
            await settle(store)
            store.confirmProposal(try #require(store.turns.last), undoManager: undoManager)
            await store.flushProposal()
        }
        return Chat(domain: domain, store: store, asker: asker, files: files, folder: folder)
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
}

#endif
