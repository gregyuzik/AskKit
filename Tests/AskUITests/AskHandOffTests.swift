#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Foundation
import Synchronization
import Testing

@testable import AskUI

/// What a card opens, and what comes of it: on the card, in the chat's file,
/// on the window's undo stack and in what the model is told, whatever becomes
/// of the sheet, the chat or the app before it says.
@MainActor @Suite(.hangBackstop) struct AskHandOffTests {
    private static let added = "Added Kind of Blue."
    private static let back = "Back on the shelf."
    private static let add = AskProposal(kind: .handOff, title: "Add Kind of Blue", actionLabel: "Add")

    /// A host's routes. `sheet` is what a `sheet(item:)` would hold: set to
    /// nil, the sheet has closed.
    private final class Routes: AskHandOffRouter {
        var sheet: AskHandOffReport?
        private(set) var opened: [AskProposal] = []
        var isAPage = false
        /// Runs while the host opens it.
        var opening: (AskHandOffReport) -> Void = { _ in }

        func open(_ proposal: AskProposal, reporting report: AskHandOffReport) -> AskHandOffOpening {
            opened.append(proposal)
            opening(report)
            guard !isAPage else { return .opened }
            sheet = report
            return .willReport
        }
    }

    // MARK: - A chat with a card in it

    private struct Chat {
        let domain: UIDomain
        let store: AskConversationStore<UIDomain>
        let asker: ScriptedAsker
        let files: HeldFiles
        let folder: (folder: URL, thread: URL, archive: URL)
        let routes = Routes()
        var opener: AskDraftOpenAction { AskDraftOpenAction(routes) }

        /// The reader taps the card's yes, or the button that opens it again.
        func tap(again: Bool = false, undoManager: UndoManager? = nil) throws {
            store.openProposal(
                try #require(store.turns.last), with: opener, again: again, awaitingTheOutcome: true, undoManager: undoManager
            )
        }

        func phase() throws -> AskProposalPhase? { store.proposalPhase(for: try #require(store.turns.last)) }

        /// The same files, as a launch after this one opens them.
        func relaunched() async -> AskConversationStore<UIDomain> {
            let store = makeStore(
                domain: domain, asker: ScriptedAsker(), files: HeldFiles(thread: folder.thread, archive: folder.archive)
            )
            await store.restoreIfNeeded()
            return store
        }

        func onDisk() async -> [AskProposalOutcome?] {
            await store.flushPersistence()
            return await files.threadOnDisk.load().entries.map(\.proposalOutcome)
        }

        func remove() { try? FileManager.default.removeItem(at: folder.folder) }
    }

    private func chat(offering proposals: [AskProposal] = [add]) async throws -> Chat {
        var domain = UIDomain()
        domain.persistenceMode = .thread
        domain.undoValue = "office"
        let folder = try privateFolder()
        let files = HeldFiles(thread: folder.thread, archive: folder.archive)
        let asker = ScriptedAsker()
        let chat = Chat(
            domain: domain, store: makeStore(domain: domain, asker: asker, files: files), asker: asker, files: files, folder: folder
        )
        for proposal in proposals { await ask(offering: proposal, in: chat) }
        return chat
    }

    private func ask(offering proposal: AskProposal, in chat: Chat) async {
        chat.asker.script(.init(events: [.tier(.privateCloud), .answer(AskAnswer(text: "", proposal: proposal))]))
        chat.store.ask(proposal.title)
        await settle(chat.store)
    }

    // MARK: - What came of it

    @Test func aSheetThatFinishesSaysSoAndCanBeUndone() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        let store = chat.store
        try chat.tap()
        #expect(chat.routes.opened == [Self.add])
        #expect(try chat.phase() == .handingOff(canOpenAgain: true))
        #expect(await chat.onDisk() == [.performing], "The app can go while the sheet is up.")

        chat.routes.sheet?.finished(AskPerformed(Self.added, undo: "none"))
        #expect(try chat.phase() == .done(Self.added))
        #expect(store.proposalAnnouncement == nil, "Not over the sheet the reader is still in.")
        chat.routes.sheet = nil
        #expect(store.proposalAnnouncement?.line == Self.added)
        #expect(await chat.onDisk() == [.confirmed(Self.added)])

        let turn = try #require(store.turns.last)
        #expect(store.canUndoProposal(turn))
        store.undoProposal(turn)
        await store.flushProposal()
        #expect(chat.domain.undone.handed.withLock { $0.map { $0.undo(as: String.self) } } == ["none"])
        #expect(try chat.phase() == .undone(Self.back))
        #expect(chat.domain.performed.proposals.isEmpty, "The domain never performs one.")
        await eventually { chat.asker.outcomes.withLock { $0.count } == 4 }
        #expect(chat.asker.outcomes.withLock { $0.map(\.outcome) } == [.performing, .confirmed(Self.added), .undoing, .undone(Self.back)])
    }

    /// The next of the changes a question asked for waits for the sheet to be gone,
    /// whatever came of it: a card under a sheet is one nobody sees come.
    @Test(arguments: [true, false]) func theNextChangeWaitsForTheSheet(isFinished: Bool) async throws {
        let chat = try await chat(offering: [])
        defer { chat.remove() }
        chat.asker.scripts([
            .init(events: [.tier(.onDevice), .furtherChanges(AskFurtherChanges(next: ["lend it"])), .answer(AskAnswer(text: "", proposal: Self.add))]),
            .init(events: [.tier(.onDevice), .answer(AskAnswer(text: "", proposal: AskProposal(title: "Lend", actionLabel: "Lend")))])
        ])
        chat.store.ask("Add Kind of Blue and lend it.")
        await settle(chat.store)
        try chat.tap()
        if isFinished { chat.routes.sheet?.finished(AskPerformed(Self.added)) }
        #expect(chat.store.turns.count == 1 && !chat.store.isThinking)
        chat.routes.sheet = nil
        await settle(chat.store)
        #expect(chat.store.turns.map(\.question) == ["Add Kind of Blue and lend it.", "lend it"])
    }

    /// Opened twice, and the first to open is the one that finishes: the next waits
    /// for the other sheet, which the card hears no more of.
    @Test func theNextChangeWaitsForASheetOpenedAgain() async throws {
        let chat = try await chat(offering: [])
        defer { chat.remove() }
        chat.asker.scripts([
            .init(events: [.tier(.onDevice), .furtherChanges(AskFurtherChanges(next: ["lend it"])), .answer(AskAnswer(text: "", proposal: Self.add))]),
            .init(events: [.tier(.onDevice), .answer(AskAnswer(text: "", proposal: AskProposal(title: "Lend", actionLabel: "Lend")))])
        ])
        chat.store.ask("Add Kind of Blue and lend it.")
        await settle(chat.store)
        try chat.tap()
        var first = chat.routes.sheet
        try chat.tap(again: true)
        first?.finished(AskPerformed(Self.added))
        first = nil
        #expect(try chat.store.turns.count == 1 && !chat.store.isThinking && chat.phase() == .done(Self.added))
        chat.routes.sheet = nil
        await settle(chat.store)
        #expect(chat.store.turns.map(\.question) == ["Add Kind of Blue and lend it.", "lend it"])
    }

    /// Swiped away, or closed by a host that says nothing of it: the report
    /// goes with the sheet.
    @Test func aSheetThatClosesWithoutAWordIsNotDoneAndIsOfferedAgain() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        try chat.tap()
        chat.routes.sheet = nil
        #expect(try chat.phase() == .cancelled(canRetry: true))
        #expect(chat.store.proposalAnnouncement?.line == "Not done")
        #expect(await chat.onDisk() == [.cancelled])

        try chat.tap()
        #expect(try chat.routes.opened.count == 2 && chat.phase() == .handingOff(canOpenAgain: true))
        chat.routes.sheet?.finished(AskPerformed(nil))
        chat.routes.sheet = nil
        #expect(try chat.phase() == .done(nil))
        #expect(!chat.store.canUndoProposal(try #require(chat.store.turns.last)))
        try chat.tap()
        #expect(chat.routes.opened.count == 2, "Done is done.")
    }

    /// A save that failed leaves the sheet up, to be tried again there, or
    /// closed, which takes nothing back from what the card says.
    @Test(arguments: [true, false]) func aSheetCanFailAndThenFinish(finishes: Bool) async throws {
        let chat = try await chat()
        defer { chat.remove() }
        try chat.tap()
        chat.routes.sheet?.failed("The library couldn't be reached.")
        #expect(try chat.phase() == .failed("The library couldn't be reached.", canRetry: true))
        if finishes { chat.routes.sheet?.finished(AskPerformed(Self.added)) } else { chat.routes.sheet?.cancelled() }
        chat.routes.sheet = nil
        #expect(try chat.phase() == (finishes ? .done(Self.added) : .failed("The library couldn't be reached.", canRetry: true)))
        #expect(await chat.onDisk() == [finishes ? .confirmed(Self.added) : .failed("The library couldn't be reached.")])
    }

    /// A sheet that says it was closed as it goes, with its save still on the
    /// way: the change is made, and the card stops offering it.
    @Test func whatFinishesStaysFinished() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        try chat.tap()
        chat.routes.sheet?.cancelled()
        #expect(try chat.phase() == .cancelled(canRetry: true))
        chat.routes.sheet?.finished(AskPerformed(Self.added))
        chat.routes.sheet?.finished(AskPerformed("Added it again."))
        chat.routes.sheet?.failed("No.")
        chat.routes.sheet?.cancelled()
        #expect(chat.routes.sheet?.outcome == .confirmed(Self.added))
        chat.routes.sheet = nil
        #expect(try chat.phase() == .done(Self.added))
        #expect(await chat.onDisk() == [.confirmed(Self.added)])
    }

    /// A host that finds nothing to open says so before it has returned.
    @Test func whatIsSaidAsItOpensIsHeard() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        chat.routes.opening = { $0.failed("It isn't on the shelf any more.") }
        chat.routes.isAPage = true
        try chat.tap()
        #expect(try chat.phase() == .failed("It isn't on the shelf any more.", canRetry: true))
        #expect(chat.store.proposalAnnouncement?.line == "It isn't on the shelf any more.")
    }

    /// A page reports nothing, by either router: the card says that it was
    /// opened, takes no tap, and nothing is said over the page.
    @Test(arguments: [true, false]) func aPageSaysOnlyThatItWasOpened(byTheOlderRouter: Bool) async throws {
        final class Editor: AskDraftRouter {
            private(set) var opened: [AskProposal] = []
            func open(_ proposal: AskProposal) { opened.append(proposal) }
        }
        let chat = try await chat()
        defer { chat.remove() }
        let editor = Editor()
        chat.routes.isAPage = true
        let turn = try #require(chat.store.turns.last)
        for _ in 0..<2 {
            chat.store.openProposal(
                turn, with: byTheOlderRouter ? AskDraftOpenAction(editor) : chat.opener, again: false, awaitingTheOutcome: true,
                undoManager: nil
            )
        }
        #expect((byTheOlderRouter ? editor.opened : chat.routes.opened) == [Self.add], "A second tap opens nothing.")
        #expect(try chat.phase() == .handedOff(nil))
        #expect(chat.store.proposalOutcomeFocus == nil)
        #expect(await chat.onDisk() == [.handedOff(nil)])
        await eventually { chat.asker.outcomes.withLock { !$0.isEmpty } }
        #expect(chat.asker.outcomes.withLock { $0.map(\.outcome) } == [.handedOff(nil)])
    }

    // MARK: - Opened again

    /// A second tap on the yes can land before the button has gone. The button
    /// that opens it again is another, and there for a sheet that is gone and
    /// never said so.
    @Test func onlyTheButtonForItOpensASecondSheet() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        try chat.tap(again: true)
        #expect(chat.routes.opened.isEmpty)
        try chat.tap()
        try chat.tap()
        #expect(chat.routes.opened.count == 1)
        try chat.tap(again: true)
        #expect(try chat.routes.opened.count == 2 && chat.phase() == .handingOff(canOpenAgain: true))
    }

    /// The card waits for the sheet the reader is in: one opened before it
    /// that closes or fails leaves the card alone, and one that finishes is the
    /// answer.
    @Test func ofTwoSheetsTheLastIsWaitedForAndTheFirstToFinishIsTheAnswer() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        try chat.tap()
        var first = chat.routes.sheet
        try chat.tap(again: true)
        first?.failed("No.")
        #expect(try chat.phase() == .handingOff(canOpenAgain: true))
        first?.finished(AskPerformed(Self.added, undo: "none"))
        #expect(try chat.phase() == .done(Self.added))
        first = nil

        let store = chat.store
        chat.domain.undone.log.parks.withLock { $0 = true }
        store.undoProposal(try #require(store.turns.last))
        await chat.domain.undone.log.isParked()
        chat.routes.sheet?.finished(AskPerformed("Added it twice.", undo: "twice"))
        chat.routes.sheet = nil
        #expect(try chat.phase() == .undoing(Self.added), "The undo is still the card's.")
        chat.domain.undone.log.release()
        await store.flushProposal()
        #expect(try chat.phase() == .undone(Self.back))
        #expect(chat.domain.undone.handed.withLock { $0.map { $0.undo(as: String.self) } } == ["none"])
    }

    // MARK: - The app or the chat gone meanwhile

    /// The app quit with the sheet up. The card can't tell, never says it was
    /// done, and opens it again.
    @Test func aSheetTheAppQuitWithOpenIsOfferedAgain() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        try chat.tap()
        #expect(await chat.onDisk() == [.performing])

        let store = await chat.relaunched()
        let turn = try #require(store.turns.last)
        #expect(store.proposalPhase(for: turn) == .handOffUnknown(canRetry: true))
        let routes = Routes()
        store.openProposal(turn, with: AskDraftOpenAction(routes))
        #expect(routes.opened == [Self.add])
        #expect(store.proposalPhase(for: turn) == .handingOff(canOpenAgain: true))
        routes.sheet?.finished(AskPerformed(Self.added, undo: "none"))
        routes.sheet = nil
        #expect(store.proposalPhase(for: turn) == .done(Self.added))
        await store.flushPersistence()

        // Undone a launch later, as any change is.
        let later = await chat.relaunched()
        later.undoProposal(try #require(later.turns.last))
        await later.flushProposal()
        #expect(later.proposalPhase(for: try #require(later.turns.last)) == .undone(Self.back))
        #expect(chat.domain.undone.handed.withLock { $0.map { $0.undo(as: String.self) } } == ["none"])
    }

    /// Or declined there: the reader is done with it.
    @Test func aSheetTheAppQuitWithOpenCanBeDeclined() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        try chat.tap()
        await chat.store.flushPersistence()
        let store = await chat.relaunched()
        store.declineProposal(try #require(store.turns.last))
        #expect(store.proposalPhase(for: try #require(store.turns.last)) == .declined)
    }

    /// New Chat with the sheet up: what came of it reaches the chat where it is
    /// filed, and the same chat opened again meanwhile.
    @Test(arguments: [true, false], [true, false])
    func aSheetOutlivesItsChatOnScreen(reopensMeanwhile: Bool, finishes: Bool) async throws {
        let window = UndoManager()
        let chat = try await chat()
        defer { chat.remove() }
        let store = chat.store
        try chat.tap(undoManager: window)
        store.startOver()
        await store.flushPersistence()
        if reopensMeanwhile {
            await store.openThread(try #require(store.history.first))
            #expect(try chat.phase() == .handingOff(canOpenAgain: true), "Still open, and it still says so.")
        }
        if finishes { chat.routes.sheet?.finished(AskPerformed(Self.added, undo: "none")) }
        chat.routes.sheet = nil
        await store.flushPersistence()
        #expect(store.proposalOutcomeFocus == nil)
        let came: AskProposalOutcome = finishes ? .confirmed(Self.added) : .cancelled
        if !reopensMeanwhile {
            #expect(store.turns.isEmpty && store.proposalAnnouncement == nil && !window.canUndo)
            let filed = try #require(store.history.first)
            #expect(await chat.files.archiveOnDisk.entries(for: filed.id).entries.map(\.proposalOutcome) == [came])
            await store.openThread(filed)
        }
        #expect(store.turns.map(\.proposalOutcome) == [came])
        #expect(store.canUndoProposal(try #require(store.turns.last)) == finishes)
        #expect(await chat.onDisk() == [came])
    }

    /// Opened again in the chat opened again: the first sheet's closing says
    /// nothing of the second.
    @Test func aSheetFromBeforeNewChatClosesUnderTheNewOne() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        try chat.tap()
        var first = chat.routes.sheet
        #expect(first != nil)
        chat.store.startOver()
        await chat.store.flushPersistence()
        await chat.store.openThread(try #require(chat.store.history.first))
        try chat.tap(again: true)
        first = nil
        #expect(try chat.phase() == .handingOff(canOpenAgain: true))
        chat.routes.sheet?.finished(AskPerformed(Self.added))
        chat.routes.sheet = nil
        #expect(try chat.phase() == .done(Self.added))
        #expect(await chat.onDisk() == [.confirmed(Self.added)])
    }

    /// Deleted with the sheet up, the chat stays deleted.
    @Test(arguments: ["Delete All Chats", "the chat"]) func aSheetBringsNoDeletedChatBack(by way: String) async throws {
        let chat = try await chat()
        defer { chat.remove() }
        let store = chat.store
        try chat.tap()
        if way == "the chat" {
            store.startOver()
            await store.flushPersistence()
            await store.deleteThread(try #require(store.history.first))
        } else {
            store.deleteAllThreads()
        }
        await store.flushPersistence()
        chat.routes.sheet?.finished(AskPerformed(Self.added))
        chat.routes.sheet = nil
        #expect(await chat.onDisk().isEmpty)
        #expect(store.turns.isEmpty && store.history.isEmpty && store.proposalAnnouncement == nil)
        #expect(await chat.files.archiveOnDisk.summaries().isEmpty)
    }

    /// Opening changes nothing, so a disk that won't save the yes keeps nobody
    /// from it, and what came of it is saved once it can be.
    @Test func aSheetOpensThoughTheDiskRefuses() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        chat.files.refuse(.save)
        try chat.tap()
        await chat.store.flushPersistence()
        #expect(try chat.routes.opened == [Self.add] && chat.phase() == .handingOff(canOpenAgain: true))
        chat.files.allow(.save)
        chat.routes.sheet?.finished(AskPerformed(Self.added))
        #expect(await chat.onDisk() == [.confirmed(Self.added)])
    }

    // MARK: - Beside other cards

    /// A sheet that never says anything holds up nothing but its own card:
    /// questions, another card's yes and another's undo go on.
    @Test func aSheetThatNeverReportsHoldsUpNoOtherCard() async throws {
        let lend = AskProposal(title: "Mark The Peregrine as lent", actionLabel: "Mark as lent")
        let chat = try await chat(offering: [lend])
        defer { chat.remove() }
        let store = chat.store
        store.confirmProposal(try #require(store.turns.last))
        await store.flushProposal()
        await ask(offering: Self.add, in: chat)
        try chat.tap()
        #expect(try chat.phase() == .handingOff(canOpenAgain: true))

        store.undoProposal(store.turns[0])
        await eventually { store.proposalPhase(for: store.turns[0]) == .undone(Self.back) }
        await ask(offering: AskProposal(title: "Mark Rumours as lent", actionLabel: "Mark as lent"), in: chat)
        store.confirmProposal(store.turns[2])
        await eventually { store.canUndoProposal(store.turns[2]) }
        #expect(await store.undoChanges([store.turns[2]]).map(\.proposalOutcome) == [.undone(Self.back)])
        #expect(store.proposalPhase(for: store.turns[1]) == .handingOff(canOpenAgain: false), "Only the newest takes taps.")

        chat.routes.sheet = nil
        #expect(store.proposalPhase(for: store.turns[1]) == .cancelled(canRetry: false))
    }

    /// On the window's undo stack, as a change the app made itself is. There is
    /// no redo of what the reader did in a sheet.
    @Test func theSystemsUndoReachesItAndRedoDoesNot() async throws {
        let window = UndoManager()
        let chat = try await chat()
        defer { chat.remove() }
        try chat.tap(undoManager: window)
        #expect(!window.canUndo)
        chat.routes.sheet?.finished(AskPerformed(Self.added, undo: "none"))
        chat.routes.sheet = nil
        #expect(window.canUndo && window.undoActionName == "Add")
        window.undo()
        window.redo()
        await chat.store.flushProposal()
        #expect(try chat.phase() == .undone(Self.back))
        #expect(!window.canUndo && !window.canRedo)
        #expect(chat.domain.performed.proposals.isEmpty)
    }

    // MARK: - VoiceOver's focus

    /// The card's line takes the focus once the sheet has gone, and never under
    /// it, or once the reader has asked something else.
    @Test(arguments: [true, false]) func theFocusComesBackToTheCardWithTheReader(asksMeanwhile: Bool) async throws {
        let chat = try await chat()
        defer { chat.remove() }
        let (store, turn) = (chat.store, try #require(chat.store.turns.last))
        try chat.tap()
        chat.routes.sheet?.finished(AskPerformed(Self.added))
        #expect(store.proposalOutcomeFocus == nil)
        if asksMeanwhile { await ask(offering: Self.add, in: chat) }
        chat.routes.sheet = nil
        #expect(store.proposalOutcomeFocus == (asksMeanwhile ? nil : turn.id))
    }

    /// A host's own control moves no focus.
    @Test func aHostsOwnControlOpensItToo() async throws {
        let chat = try await chat()
        defer { chat.remove() }
        let turn = try #require(chat.store.turns.last)
        chat.store.openProposal(turn, with: chat.opener)
        chat.store.openProposal(turn, with: chat.opener)
        #expect(chat.routes.opened.count == 2, "The second opens it again.")
        chat.routes.sheet = nil
        #expect(try chat.store.proposalOutcomeFocus == nil && chat.phase() == .cancelled(canRetry: true))
    }

    /// A card the app carries out itself opens nothing.
    @Test func aPerformIsNeverOpened() async throws {
        let chat = try await chat(offering: [AskProposal(title: "Mark it as lent", actionLabel: "Mark as lent")])
        defer { chat.remove() }
        try chat.tap()
        #expect(try chat.routes.opened.isEmpty && chat.phase() == .awaiting)
    }
}

#endif
