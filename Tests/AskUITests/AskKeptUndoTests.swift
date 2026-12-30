#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Foundation
import Synchronization
import Testing

@testable import AskUI

/// An undo value too heavy for its chat: in a file of its own before the card
/// says that the change was made, there for as long as a chat has the change,
/// and gone with the last one that does.
@MainActor @Suite(.hangBackstop) struct AskKeptUndoTests {
    /// Every item a bulk change moved.
    private static let moved = String(repeating: "office ", count: 20_000)
    private static let lent = "Marked The Peregrine as lent."
    private static let back = "Back on the shelf."
    private static let gone = "This can no longer be undone"
    private static let offer = AskProposal(title: "Mark them as lent", actionLabel: "Mark as lent")

    // MARK: - A chat with a heavy change in it

    private struct Chat {
        let domain: UIDomain
        let store: AskConversationStore<UIDomain>
        let asker: ScriptedAsker
        let files: HeldFiles
        let folder: URL

        var thread: URL { folder.appending(path: "ask-thread.json") }
        var undoFolder: URL { folder.appending(path: "ask-thread-undo", directoryHint: .isDirectory) }

        /// The values kept, by their files.
        func kept() -> [URL] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: undoFolder.path(percentEncoded: false))) ?? []
            return names.sorted().map { undoFolder.appending(path: $0) }
        }

        /// The thread's file, as text.
        func threadOnDisk() throws -> String { try String(contentsOf: thread, encoding: .utf8) }

        /// The reader's yes to a card of its own, carried out unless the
        /// domain is held.
        @MainActor func change(waiting: Bool = true) async throws {
            asker.script(.init(events: [.tier(.privateCloud), .answer(AskAnswer(text: "", proposal: offer))]))
            store.ask("Lend them.")
            await settle(store)
            store.confirmProposal(try #require(store.turns.last))
            if waiting { await store.flushProposal() }
        }

        /// The files as they are now, copied to a folder of their own and opened
        /// as a launch opens them: what a quit at this moment leaves. This store
        /// goes on, over its own.
        @MainActor func quitHere() async throws -> Chat {
            let copy = temporaryLocation("askkit-kept-undo")
            try FileManager.default.copyItem(at: folder, to: copy)
            let relaunched = AskKeptUndoTests.chat(in: copy, domain: domain)
            await relaunched.store.restoreIfNeeded()
            await relaunched.store.flushPersistence()
            return relaunched
        }

        @MainActor var phase: AskProposalPhase? { store.turns.last.flatMap(store.proposalPhase(for:)) }

        func remove() {
            makeWritable(folder, undoFolder)
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private static func chat(in folder: URL, domain: UIDomain) -> Chat {
        let files = HeldFiles(
            thread: folder.appending(path: "ask-thread.json"), archive: folder.appending(path: "threads", directoryHint: .isDirectory)
        )
        let asker = ScriptedAsker()
        return Chat(domain: domain, store: makeStore(domain: domain, asker: asker, files: files), asker: asker, files: files, folder: folder)
    }

    private static func chat(_ change: (inout UIDomain) -> Void = { _ in }) throws -> Chat {
        var domain = UIDomain()
        domain.persistenceMode = .thread
        domain.undoValue = moved
        change(&domain)
        return chat(in: try privateFolder().folder, domain: domain)
    }

    /// The values the domain was handed to undo with.
    private func handed(_ chat: Chat) -> [String?] { chat.domain.undone.handed.withLock { $0.map { $0.undo(as: String.self) } } }

    // MARK: - Kept, and used

    @Test func aHeavyUndoIsKeptBesideTheChatsUntilItIsUsed() async throws {
        let chat = try Self.chat()
        defer { chat.remove() }
        try await chat.change()
        let turn = try #require(chat.store.turns.last)
        #expect(chat.phase == .done(Self.lent) && chat.store.canUndoProposal(turn))

        let file = try #require(chat.kept().first)
        #expect(chat.kept().count == 1)
        #expect(try JSONDecoder().decode(String.self, from: Data(contentsOf: file)) == Self.moved)
        // As private as the chat is.
        #expect(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(try chat.threadOnDisk().utf8.count < 2_000, "The chat holds its name and not the value.")
        #expect(try chat.threadOnDisk().contains(file.deletingPathExtension().lastPathComponent))

        chat.store.undoProposal(turn)
        await chat.store.flushProposal()
        #expect(chat.phase == .undone(Self.back))
        #expect(handed(chat) == [Self.moved])
        #expect(chat.kept().isEmpty)
    }

    /// A value a card can carry goes with it, as it always has.
    @Test func aLightUndoStaysInItsChat() async throws {
        let chat = try Self.chat { $0.undoValue = "office" }
        defer { chat.remove() }
        try await chat.change()
        #expect(chat.kept().isEmpty)
        #expect(try chat.threadOnDisk().contains(Data(#""office""#.utf8).base64EncodedString()))
    }

    @Test func itIsOnDiskByTheTimeTheCardSaysItIsDone() async throws {
        let chat = try Self.chat { $0.performed.parks.withLock { $0 = true } }
        defer { chat.remove() }
        try await chat.change(waiting: false)
        await chat.domain.performed.isParked()
        #expect(chat.phase == .performing && chat.kept().isEmpty)
        let done = ObservationLog { (chat.phase, chat.kept().count) }
        chat.domain.performed.release()
        await chat.store.flushProposal()
        #expect(done.values.allSatisfy { $0.0 != .done(Self.lent) || $0.1 == 1 })
        #expect(done.values.last?.0 == .done(Self.lent))
    }

    /// After a relaunch, and in an earlier chat opened again, once more after
    /// the app refused.
    @Test func itIsUndoneAfterARelaunchAndInAnEarlierChat() async throws {
        let before = try Self.chat()
        defer { before.remove() }
        try await before.change()
        let chat = try await before.quitHere()
        defer { chat.remove() }
        #expect(chat.kept().count == 1)
        chat.store.startOver()
        await chat.store.flushPersistence()
        #expect(chat.kept().count == 1, "The chat is filed, and has it still.")
        await chat.store.openThread(try #require(chat.store.history.first))
        await chat.store.flushPersistence()

        chat.domain.undone.error.withLock { $0 = AskProposalFailure(line: "Edited since.") }
        chat.store.undoProposal(try #require(chat.store.turns.last))
        await chat.store.flushProposal()
        #expect(chat.phase == .undoFailed("Edited since.", done: Self.lent) && chat.kept().count == 1)
        chat.domain.undone.error.withLock { $0 = nil }
        chat.store.undoProposal(try #require(chat.store.turns.last))
        await chat.store.flushProposal()
        #expect(chat.phase == .undone(Self.back) && chat.kept().isEmpty)
        #expect(handed(chat) == [Self.moved, Self.moved])
    }

    @Test func aRedoKeepsAValueOfItsOwn() async throws {
        let window = UndoManager()
        let chat = try Self.chat()
        defer { chat.remove() }
        try await chat.change()
        let first = chat.kept()
        chat.store.undoProposal(try #require(chat.store.turns.last), undoManager: window)
        await chat.store.flushProposal()
        window.redo()
        await chat.store.flushProposal()
        #expect(chat.phase == .done(Self.lent) && chat.kept().count == 1 && chat.kept() != first)
        window.undo()
        await chat.store.flushProposal()
        #expect(chat.phase == .undone(Self.back) && chat.kept().isEmpty)
    }

    // MARK: - What can go wrong

    /// The app quits once the change is made and its value kept, and before the
    /// chat says so: the card can't tell, and nothing is left behind.
    @Test func theAppQuitsBetweenTheChangeAndTheSave() async throws {
        let chat = try Self.chat { $0.performed.parks.withLock { $0 = true } }
        defer { chat.remove() }
        try await chat.change(waiting: false)
        await chat.domain.performed.isParked()
        let saving = chat.files.hold(.before(.save))
        chat.domain.performed.release()
        await saving.isParked()
        #expect(chat.phase == .done(Self.lent) && chat.kept().count == 1)

        let relaunched = try await chat.quitHere()
        defer { relaunched.remove() }
        #expect(relaunched.phase == .outcomeUnknown)
        #expect(relaunched.store.undoableTurns.isEmpty)
        #expect(relaunched.kept().isEmpty)
        saving.release()
        await chat.store.flushProposal()
        #expect(chat.kept().count == 1)
    }

    /// The change is made, and its value won't go on disk: the card says that it
    /// is done and can be undone, which it can, now and once the disk takes the
    /// chat again.
    @Test func aFullDiskCostsNoUndo() async throws {
        let chat = try Self.chat()
        defer { chat.remove() }
        // Where the folder would go, so that it can't be made.
        try Data().write(to: chat.undoFolder)
        try await chat.change()
        #expect(chat.phase == .done(Self.lent) && chat.store.undoableTurns.count == 1)

        let relaunched = try await chat.quitHere()
        defer { relaunched.remove() }
        #expect(relaunched.store.undoableTurns.count == 1)
        for chat in [relaunched, chat] {
            chat.store.undoProposal(try #require(chat.store.turns.last))
            await chat.store.flushProposal()
            #expect(chat.phase == .undone(Self.back))
        }
        #expect(handed(chat) == [Self.moved, Self.moved])
    }

    /// Two stores over one thread, as a host that makes one for each window
    /// has: the last save wins, so what one shows can be on disk nowhere, and
    /// the other takes nothing away from it.
    @Test func anotherWindowsStoreTakesNothingAway() async throws {
        let chat = try Self.chat()
        defer { chat.remove() }
        try await chat.change()
        let other = Self.chat(in: chat.folder, domain: chat.domain)
        await other.store.restoreIfNeeded()
        other.asker.script(.init(events: [.tier(.privateCloud), .answer(.of("Answer."))]))
        other.store.startOver()
        await other.store.flushPersistence()
        await other.store.deleteThread(try #require(other.store.history.first))
        #expect(chat.kept().count == 1 && !FileManager.default.fileExists(atPath: chat.thread.path(percentEncoded: false)))

        chat.store.undoProposal(try #require(chat.store.turns.last))
        await chat.store.flushProposal()
        #expect(chat.phase == .undone(Self.back) && handed(chat) == [Self.moved])
    }

    /// Undone in two windows at once, of one store, it is undone once.
    @Test func twoWindowsUndoItOnce() async throws {
        let chat = try Self.chat()
        defer { chat.remove() }
        try await chat.change()
        let turn = try #require(chat.store.turns.last)
        for window in [UndoManager(), UndoManager()] { chat.store.undoProposal(turn, undoManager: window) }
        await chat.store.flushProposal()
        #expect(handed(chat) == [Self.moved] && chat.phase == .undone(Self.back))
    }

    /// Its chat is deleted while the undo is out: the host has the value it was
    /// asked with, whatever it answers, and then nothing is left.
    @Test(arguments: [true, false]) func itsChatIsDeletedWhileAnUndoRuns(theAppRefuses: Bool) async throws {
        let chat = try Self.chat()
        defer { chat.remove() }
        try await chat.change()
        let host = chat.domain.undone
        host.log.parks.withLock { $0 = true }
        if theAppRefuses { host.error.withLock { $0 = AskProposalFailure(line: "Edited since.") } }
        chat.store.undoProposal(try #require(chat.store.turns.last))
        await host.log.isParked()
        chat.store.startOver()
        await chat.store.flushPersistence()
        await chat.store.deleteThread(try #require(chat.store.history.first))
        host.log.release()
        await chat.store.flushProposal()
        #expect(handed(chat) == [Self.moved])
        #expect(chat.kept().isEmpty)
        await chat.store.loadHistory()
        #expect(chat.store.history.isEmpty && chat.store.turns.isEmpty)
    }

    /// The same as the undo waits for its save, before its value is read.
    @Test func itsChatIsDeletedAsAnUndoIsAsked() async throws {
        let chat = try Self.chat()
        defer { chat.remove() }
        try await chat.change()
        let saving = chat.files.hold(.after(.save))
        chat.store.undoProposal(try #require(chat.store.turns.last))
        await saving.isParked()
        chat.store.deleteAllThreads()
        saving.release()
        await chat.store.flushProposal()
        #expect(handed(chat).isEmpty, "Its chat ended before it was saved, so it was never carried out.")
        #expect(chat.kept().isEmpty)
    }

    /// However the chat goes, the value an undo is about to read stays until
    /// that undo is done with.
    @Test func aValueInUseOutlivesItsChat() async throws {
        let chat = try Self.chat()
        defer { chat.remove() }
        try await chat.change()
        let keeper = chat.store.keeper, undoing = try #require(chat.store.turns.last?.proposalState?.askedToUndo)
        keeper.useUndo(of: undoing)
        chat.store.deleteAllThreads()
        await chat.store.flushPersistence()
        #expect(chat.kept().count == 1)
        guard case .change(let change) = await keeper.change(undoneBy: undoing) else { return #expect(Bool(false)) }
        #expect(change?.undo(as: String.self) == Self.moved)
        keeper.doneWithUndo(of: undoing, into: undoing.undone(nil), for: chat.store)
        await chat.store.flushPersistence()
        #expect(chat.kept().isEmpty)
    }

    /// Its chat is deleted while the change is still being made.
    @Test(arguments: ["filed", "deleted", "deleted with the rest"])
    func aChangeMadeAfterItsChatLeft(chatIs now: String) async throws {
        let chat = try Self.chat { $0.performed.parks.withLock { $0 = true } }
        defer { chat.remove() }
        try await chat.change(waiting: false)
        await chat.domain.performed.isParked()
        if now == "deleted with the rest" { chat.store.deleteAllThreads() } else { chat.store.startOver() }
        await chat.store.flushPersistence()
        if now == "deleted" { await chat.store.deleteThread(try #require(chat.store.history.first)) }
        chat.domain.performed.release()
        await chat.store.flushProposal()
        guard now == "filed" else { return #expect(chat.kept().isEmpty) }
        #expect(chat.kept().count == 1)
        await chat.store.openThread(try #require(chat.store.history.first))
        chat.store.undoProposal(try #require(chat.store.turns.last))
        await chat.store.flushProposal()
        #expect(chat.phase == .undone(Self.back) && handed(chat) == [Self.moved] && chat.kept().isEmpty)
    }

    /// Its file has gone, by another hand: the card says so, the app is asked
    /// nothing, and Undo isn't offered again, here or after a relaunch.
    @Test func aValueThatHasGoneSaysSo() async throws {
        let chat = try Self.chat()
        defer { chat.remove() }
        try await chat.change()
        for file in chat.kept() { try FileManager.default.removeItem(at: file) }
        chat.store.undoProposal(try #require(chat.store.turns.last))
        await chat.store.flushProposal()
        #expect(chat.phase == .undoFailed(Self.gone, done: Self.lent))
        #expect(chat.store.proposalAnnouncement?.line == Self.gone)
        #expect(handed(chat).isEmpty && chat.store.undoableTurns.isEmpty)
        let relaunched = try await chat.quitHere()
        defer { relaunched.remove() }
        #expect(relaunched.phase == .undoFailed(Self.gone, done: Self.lent) && relaunched.store.undoableTurns.isEmpty)
    }

    /// Locked away for now, it can be tried again.
    @Test func aValueThatWontReadIsOfferedAgain() async throws {
        let chat = try Self.chat()
        defer { chat.remove() }
        try await chat.change()
        let file = try #require(chat.kept().first)
        try setMode(0o000, file)
        chat.store.undoProposal(try #require(chat.store.turns.last))
        await chat.store.flushProposal()
        #expect(chat.phase == .undoFailed(nil, done: Self.lent) && chat.store.undoableTurns.count == 1)
        try setMode(0o600, file)
        chat.store.undoProposal(try #require(chat.store.turns.last))
        await chat.store.flushProposal()
        #expect(chat.phase == .undone(Self.back))
    }

    // MARK: - Gone with its chat

    @Test func itGoesWithItsChatAndNoOther() async throws {
        let chat = try Self.chat()
        defer { chat.remove() }
        try await chat.change()
        let first = chat.kept()
        chat.store.startOver()
        try await chat.change()
        chat.store.startOver()
        await chat.store.flushPersistence()
        #expect(chat.kept().count == 2)
        // The older of the two.
        await chat.store.deleteThread(try #require(chat.store.history.last))
        #expect(chat.kept().count == 1 && Set(chat.kept()).isDisjoint(with: first))
        await chat.store.deleteThread(try #require(chat.store.history.last))
        #expect(chat.kept().isEmpty)
    }

    @Test func everyOneGoesWithAllTheChats() async throws {
        let chat = try Self.chat()
        defer { chat.remove() }
        try await chat.change()
        chat.store.startOver()
        try await chat.change()
        chat.store.deleteAllThreads()
        await chat.store.flushPersistence()
        #expect(chat.kept().isEmpty)
    }

    /// A host that keeps no chats any more deletes those it had, and their undo
    /// values with them.
    @Test func everyOneGoesWithTheChatsAHostNoLongerKeeps() async throws {
        let chat = try Self.chat()
        defer { chat.remove() }
        try await chat.change()
        var domain = chat.domain
        domain.persistenceMode = .perLaunch
        #expect(await Self.chat(in: chat.folder, domain: domain).store.deleteSavedChats())
        #expect(chat.kept().isEmpty)
    }

    /// The oldest of a full list goes as another is filed.
    @Test func itGoesAsItsChatAgesOut() async throws {
        let chat = try Self.chat()
        defer { chat.remove() }
        try await chat.change()
        chat.store.startOver()
        await chat.store.flushPersistence()
        for day in 1..<AskThreadArchive<UIRow>.maxThreads {
            let later = Date.now.addingTimeInterval(TimeInterval(day) * 86_400)
            await chat.files.archiveOnDisk.archive([earlierEntry("\(day)", at: later.timeIntervalSinceReferenceDate + 978_307_200)], at: later)
        }
        #expect(chat.kept().count == 1)
        chat.asker.script(.init(events: [.tier(.privateCloud), .answer(.of("Answer."))]))
        chat.store.ask("One more?")
        await settle(chat.store)
        chat.store.startOver()
        await chat.store.flushPersistence()
        #expect(await chat.files.archiveOnDisk.summaries().count == AskThreadArchive<UIRow>.maxThreads)
        #expect(chat.kept().isEmpty)
    }

    /// Each chat is asked before a value goes, and one that won't read can be
    /// the one that has it. It goes once that one says it hasn't.
    @Test func aChatThatWontReadLosesNothing() async throws {
        let chat = try Self.chat()
        defer { chat.remove() }
        try await chat.change()
        chat.store.startOver()
        await chat.store.flushPersistence()
        await chat.files.archiveOnDisk.archive([earlierEntry("Which is the oldest?")], at: .now)
        await chat.store.loadHistory()
        let other = try #require(chat.store.history.last { $0.title == "Which is the oldest?" })
        let file = chat.folder.appending(path: "threads/\(other.id.uuidString).json")
        try setMode(0o000, file)
        await chat.store.deleteThread(try #require(chat.store.history.first { $0.id != other.id }))
        #expect(chat.kept().count == 1)
        try setMode(0o600, file)
        await chat.store.keeper.retryOwedWrites(of: chat.store)
        #expect(chat.kept().isEmpty)
    }

    // MARK: - Where there is no chat to keep

    @Test func aChatThatIsntKeptWritesNothing() async throws {
        let chat = try Self.chat { $0.persistenceMode = .perLaunch }
        defer { chat.remove() }
        try await chat.change()
        #expect(chat.kept().isEmpty)
        chat.store.undoProposal(try #require(chat.store.turns.last))
        await chat.store.flushProposal()
        #expect(chat.phase == .undone(Self.back) && handed(chat) == [Self.moved])
    }

    // MARK: - What a sheet did

    private final class Routes: AskHandOffRouter {
        var sheet: AskHandOffReport?

        func open(_ proposal: AskProposal, reporting report: AskHandOffReport) -> AskHandOffOpening {
            sheet = report
            return .willReport
        }
    }

    /// What the sheet says is heard in order: that it finished, once its value
    /// is kept, and then that it has gone. One finished twice keeps the first's.
    @Test func aSheetsHeavyUndoIsKeptToo() async throws {
        let chat = try Self.chat()
        defer { chat.remove() }
        let routes = Routes(), opener = AskDraftOpenAction(routes)
        let sheet = AskProposal(kind: .handOff, title: "Sort them", actionLabel: "Sort")
        chat.asker.script(.init(events: [.tier(.privateCloud), .answer(AskAnswer(text: "", proposal: sheet))]))
        chat.store.ask("Sort them.")
        await settle(chat.store)
        let turn = try #require(chat.store.turns.last)
        chat.store.openProposal(turn, with: opener)
        let first = routes.sheet
        chat.store.openProposal(turn, with: opener)
        routes.sheet?.finished(AskPerformed("Sorted.", undo: Self.moved))
        routes.sheet = nil
        await eventually { chat.phase == .done("Sorted.") }
        first?.finished(AskPerformed("Sorted again.", undo: Self.moved + "!"))
        await eventually { chat.store.proposalAnnouncement?.line == "Sorted." }
        await eventually { chat.kept().count == 1 }
        await chat.store.flushPersistence()
        #expect(chat.phase == .done("Sorted."))
        chat.store.undoProposal(turn)
        await chat.store.flushProposal()
        #expect(chat.phase == .undone(Self.back) && handed(chat) == [Self.moved] && chat.kept().isEmpty)
    }
}

#endif
