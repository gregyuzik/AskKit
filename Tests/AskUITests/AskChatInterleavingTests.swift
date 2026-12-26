#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Foundation
import Synchronization
import Testing

@testable import AskUI

/// What the store keeps when the reader acts while a read or a write of
/// theirs is out: New Chat, Delete All Chats, a delete and an earlier chat
/// opened, each against a call the test holds still (`HeldFiles`).
@Suite(.hangBackstop) @MainActor struct AskChatInterleavingTests {
    private typealias Store = AskConversationStore<UIDomain>

    /// A store that keeps its chats, over files in `folder` a test can hold.
    private func store(
        in folder: (folder: URL, thread: URL, archive: URL), asker: ScriptedAsker? = nil
    ) -> (Store, HeldFiles) {
        var domain = UIDomain()
        domain.persistenceMode = .thread
        let files = HeldFiles(thread: folder.thread, archive: folder.archive)
        return (makeStore(domain: domain, asker: asker ?? answeringAsker(), files: files), files)
    }

    /// `question` asked and answered, its save on disk, and the calls so far
    /// forgotten.
    private func ask(_ question: String, of store: Store, over files: HeldFiles) async {
        store.ask(question)
        await settle(store)
        await store.flushPersistence()
        _ = files.callsSince()
    }

    private func filed(_ files: HeldFiles) async -> [[String]] {
        var chats: [[String]] = []
        for summary in await files.archiveOnDisk.summaries() {
            chats.append(await files.archiveOnDisk.entries(for: summary.id).entries.map(\.question))
        }
        return chats
    }

    // MARK: - A save and the end of its chat

    /// A save writes the thread as it stands when it runs, and New Chat has
    /// emptied it by then: written, it would clear the chat before New Chat's
    /// own writes filed it.
    @Test func aSaveNewChatOvertakesInTheQueueWritesNothing() async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let (store, files) = store(in: folder)
        await ask("Anything from 1969?", of: store, over: files)

        store.rate(try #require(store.turns.last), .positive)
        store.startOver()
        await store.flushPersistence()
        #expect(files.callsSince() == [.file, .endProvisional, .clear, .summaries])
        let chat = try #require(await files.archiveOnDisk.summaries().first)
        #expect(await files.archiveOnDisk.entries(for: chat.id).entries.map(\.feedback) == [.positive])
    }

    /// A save the disk already has in hand lands, and the end of the chat
    /// follows it: the other way round, the chat ended would come back as the
    /// thread on the next launch.
    @Test(arguments: [true, false])
    func theEndOfAChatFollowsTheSaveTheDiskHasInHand(newChat: Bool) async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let (store, files) = store(in: folder)
        await ask("Anything from 1969?", of: store, over: files)

        let saving = files.hold(.before(.save))
        store.rate(try #require(store.turns.last), .positive)
        await saving.isParked()
        if newChat { store.startOver() } else { store.deleteAllThreads() }
        saving.release()
        await store.flushPersistence()
        #expect(files.callsSince() == (newChat
            ? [.save, .file, .endProvisional, .clear, .summaries]
            : [.save, .removeAll, .removeEverySetAside, .clear, .summaries]))
        #expect(await entriesOnDisk(folder.thread).isEmpty)
        #expect(await filed(files) == (newChat ? [["Anything from 1969?"]] : []))
        #expect(store.history.map(\.title) == (newChat ? ["Anything from 1969?"] : []))
    }

    /// A yes is carried out only once it is on disk with its chat still on
    /// screen. Its save is out as the chat ends: it lands, and the end's own
    /// writes follow it, so nothing here can say the yes is kept, and the
    /// domain is never asked. The filed card says it couldn't be done, and
    /// Delete All Chats leaves no card.
    @Test(arguments: [true, false])
    func aYesWhoseChatEndsAsItIsSavedIsNeverCarriedOut(newChat: Bool) async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        var domain = UIDomain()
        domain.persistenceMode = .thread
        let files = HeldFiles(thread: folder.thread, archive: folder.archive)
        let store = makeStore(domain: domain, asker: ScriptedAsker(.init(events: [
            .tier(.privateCloud),
            .answer(AskAnswer(
                text: "It is on your shelf.", proposal: AskProposal(title: "Mark it as lent", actionLabel: "Mark as lent")
            ))
        ])), files: files)
        await ask("Can I lend The Peregrine to Sam?", of: store, over: files)

        let saving = files.hold(.before(.save))
        store.confirmProposal(try #require(store.turns.last))
        await saving.isParked()
        if newChat { store.startOver() } else { store.deleteAllThreads() }
        saving.release()
        await store.flushProposal()
        #expect(domain.performed.proposals.isEmpty, "a yes no chat on disk holds was carried out")
        var outcomes: [AskProposalOutcome?] = []
        for chat in await files.archiveOnDisk.summaries() {
            outcomes += await files.archiveOnDisk.entries(for: chat.id).entries.map(\.proposalOutcome)
        }
        #expect(outcomes == (newChat ? [.failed(nil)] : []))
        #expect(await entriesOnDisk(folder.thread).isEmpty)
    }

    /// A launch joins the thread with a filing of the same chat, and writes
    /// the join after every write before it. The chat ended by then, New Chat
    /// has filed it over that filing, and the join writes nothing.
    @Test func aLaunchsJoinNewChatOvertakesWritesNothing() async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let (store, files) = store(in: folder)
        let first = earlierEntry("Which records do I own?")
        let onlyFiled = earlierEntry("Which are on vinyl?", at: 1_000_030)
        await files.threadOnDisk.save([first])
        let own = try #require(await files.archiveOnDisk.archive([first, onlyFiled]))
        let other = try #require(await files.archiveOnDisk.archive([earlierEntry("What have I lent out?", at: 2_000_000)]))

        // A chat deleted as the launch reads, its removal held, is ahead of
        // the join in the write queue.
        let removing = files.hold(.before(.remove))
        let deleting = Task { await store.deleteThread(other) }
        await removing.isParked()
        await store.restoreIfNeeded()
        #expect(store.turns.map(\.question) == ["Which records do I own?", "Which are on vinyl?"])
        _ = files.callsSince()
        store.startOver()
        removing.release()
        await deleting.value
        await store.flushPersistence()

        #expect(files.callsSince() == [.summaries, .file, .endProvisional, .clear, .summaries])
        #expect(await files.archiveOnDisk.summaries().map(\.id) == [own.id])
        #expect(await filed(files) == [["Which records do I own?", "Which are on vinyl?"]])
        #expect(store.history.map(\.id) == [own.id])
        #expect(await entriesOnDisk(folder.thread).isEmpty)
    }

    /// Two chats ended before the first is filed are both on the list, in
    /// their places, from each tap until the archive has them.
    @Test func twoChatsEndedBeforeTheFirstIsFiledAreBothListed() async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let (store, files) = store(in: folder)
        await ask("Anything from 1969?", of: store, over: files)

        let filing = files.hold(.before(.file))
        store.startOver()
        await filing.isParked()
        store.ask("Which is the oldest?")
        await settle(store)
        store.startOver()
        let listed = store.history
        #expect(listed.map(\.title) == ["Which is the oldest?", "Anything from 1969?"])
        let drawn = ObservationLog { store.history.map(\.id) }
        filing.release()
        await store.flushPersistence()
        #expect(store.history == listed)
        for ids in drawn.values { #expect(ids == listed.map(\.id), "a row moved, or left the list") }
        #expect(await files.archiveOnDisk.summaries() == listed)
    }

    // MARK: - What the disk owes

    /// The retry of what the disk refused saves the thread last, and only the
    /// chat it was asked for: New Chat meanwhile files that chat itself, and
    /// the empty thread it leaves is nothing to save.
    @Test func newChatAsWhatIsOwedIsTriedAgainLeavesTheRetryNoThreadToSave() async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let (store, files) = store(in: folder)
        await ask("Anything from 1969?", of: store, over: files)
        // Filed, and not deleted as the thread: the delete is owed. Then the
        // next chat's save is refused, so it is owed too.
        files.refuse(.clear)
        store.startOver()
        await store.flushPersistence()
        files.refuse(.save)
        await ask("Which is the oldest?", of: store, over: files)
        files.allow(.clear)
        files.allow(.save)

        let clearing = files.hold(.before(.clear))
        let retrying = Task { await store.retryWhatWaitsOnTheDisk() }
        await clearing.isParked()
        store.startOver()
        clearing.release()
        await retrying.value
        await store.flushPersistence()
        #expect(files.callsSince() == [.clear, .file, .endProvisional, .clear, .summaries])
        #expect(await entriesOnDisk(folder.thread).isEmpty)
        #expect(await filed(files) == [["Which is the oldest?"], ["Anything from 1969?"]])
    }

    /// The store is let go with its writes still waiting: they are made, and
    /// the engine still hears the chat end.
    @Test func aStoreLetGoStillMakesTheWritesItQueued() async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let asker = answeringAsker()
        var letGo: Store?
        let files: HeldFiles
        (letGo, files) = store(in: folder, asker: asker)
        weak let store = letGo
        await ask("Anything from 1969?", of: try #require(letGo), over: files)

        let saving = files.hold(.before(.save))
        letGo?.rate(try #require(letGo?.turns.last), .positive)
        await saving.isParked()
        letGo?.startOver()
        letGo = nil
        for _ in 0..<20 { await Task.yield() }
        #expect(asker.lifecycle.withLock { $0 } == ["stop", "reset"])
        saving.release()
        await eventually { store == nil }
        #expect(files.callsSince() == [.save, .file, .endProvisional, .clear, .summaries])
        #expect(await filed(files) == [["Anything from 1969?"]])
    }

    // MARK: - A thread that couldn't be read, read again

    /// The thread reads at last, and the chat it would have gone above has
    /// ended meanwhile: it isn't put into the new one. New Chat has set it
    /// aside for the next launch to file, and Delete All Chats has deleted it.
    @Test(arguments: [HeldFiles.Call.load, .entries], [true, false])
    func aThreadReadAgainIsNotPutIntoAChatBegunMeanwhile(held: HeldFiles.Call, newChat: Bool) async throws {
        let folder = try privateFolder()
        defer { makeWritable(folder.folder); try? FileManager.default.removeItem(at: folder.folder) }
        let onScreen = earlierEntry("On screen last time", at: 9_000_000)
        let (store, files) = store(in: folder)
        await files.threadOnDisk.save([onScreen])
        // A filing of the same chat, so its read is one more to act in.
        #expect(await files.archiveOnDisk.archive([onScreen]) != nil)
        try setMode(0o000, folder.thread)
        await store.restoreIfNeeded()
        #expect(store.showsUnreadableThreadNotice)
        try setMode(0o644, folder.thread)

        let reading = files.hold(.after(held))
        let retrying = Task { await store.retryWhatWaitsOnTheDisk() }
        await reading.isParked()
        if newChat { store.startOver() } else { store.deleteAllThreads() }
        reading.release()
        await retrying.value
        await store.flushPersistence()
        #expect(store.turns.isEmpty)
        #expect(!store.readFailed)
        #expect(await entriesOnDisk(folder.thread).isEmpty)
        #expect(setAsideFiles(in: folder.folder).count == (newChat ? 1 : 0))
        #expect(store.history.map(\.title) == (newChat ? ["On screen last time"] : []))
    }

    /// An earlier chat asked for as the thread is read again is refused, since
    /// the place is still held, and the thread waits for the next try rather
    /// than land under the reader's newer request.
    @Test func anEarlierChatAskedForAsTheThreadIsReadAgainLeavesItHeldForTheNextTry() async throws {
        let folder = try privateFolder()
        defer { makeWritable(folder.folder); try? FileManager.default.removeItem(at: folder.folder) }
        let (store, files) = store(in: folder)
        await files.threadOnDisk.save([earlierEntry("On screen last time", at: 9_000_000)])
        let earlier = try #require(await files.archiveOnDisk.archive([earlierEntry("Which records do I own?")]))
        try setMode(0o000, folder.thread)
        await store.restoreIfNeeded()
        try setMode(0o644, folder.thread)

        let reading = files.hold(.after(.load))
        let retrying = Task { await store.retryWhatWaitsOnTheDisk() }
        await reading.isParked()
        var outcomes: [AskChatOpenOutcome] = []
        await store.openThread(earlier) { outcomes.append($0) }
        #expect(outcomes == [.refused])
        reading.release()
        await retrying.value
        #expect(store.showsUnreadableThreadNotice)
        #expect(await entriesOnDisk(folder.thread) == ["On screen last time"])

        await store.retryWhatWaitsOnTheDisk()
        #expect(store.turns.map(\.question) == ["On screen last time"])
        #expect(!store.readFailed)
    }

    /// Read again and no thread at all, it is set aside, which frees its
    /// place. A chat ended at that moment may take the place, as its only
    /// copy where the archive refuses it: let go by the read, the place would
    /// be cleared by the next save of an empty thread.
    @Test func newChatAsAThreadReadAgainIsSetAsideKeepsThePlaceItTook() async throws {
        let folder = try privateFolder()
        defer { makeWritable(folder.folder); try? FileManager.default.removeItem(at: folder.folder) }
        let (store, files) = store(in: folder)
        try Data("not a thread".utf8).write(to: folder.thread)
        try setMode(0o000, folder.thread)
        await store.restoreIfNeeded()
        #expect(store.readFailed)
        await ask("Anything from 1969?", of: store, over: files)
        try setMode(0o644, folder.thread)

        let moving = files.hold(.after(.setAsideIfNotAThread))
        let retrying = Task { await store.retryWhatWaitsOnTheDisk() }
        await moving.isParked()
        files.refuse(.file)
        files.refuse(.setAside)
        store.startOver()
        await store.flushPersistence()
        #expect(await entriesOnDisk(folder.thread) == ["Anything from 1969?"], "the place holds the chat's copy")
        moving.release()
        await retrying.value
        await store.flushPersistence()
        #expect(await entriesOnDisk(folder.thread) == ["Anything from 1969?"], "the chat's copy was written over")

        // And the next chat's turns go beside it until it moves.
        await ask("Which is the oldest?", of: store, over: files)
        #expect(await entriesOnDisk(folder.thread) == ["Anything from 1969?"])
        files.allow(.setAside)
        await store.retryWhatWaitsOnTheDisk()
        #expect(await entriesOnDisk(folder.thread) == ["Which is the oldest?"])
        #expect(setAsideFiles(in: folder.folder).count == 2)
    }

    /// A turn asked while a thread that couldn't be read holds the place is
    /// filed beside it, under an ID of its own that each turn files over and
    /// the list leaves out. New Chat while that filing is out ends the ID's
    /// use. Taken back once the filing lands, it would leave the ended chat
    /// off the list and have the next one written over it.
    @Test func newChatAsATurnIsFiledBesideAHeldThreadGivesTheNextChatAFilingOfItsOwn() async throws {
        let folder = try privateFolder()
        defer { makeWritable(folder.thread, folder.folder); try? FileManager.default.removeItem(at: folder.folder) }
        let (store, files) = store(in: folder)
        #expect(await files.threadOnDisk.save([earlierEntry("On screen last time", at: 1_000_000)]))
        try setMode(0o000, folder.thread)
        await store.restoreIfNeeded()
        #expect(store.readFailed)
        // The thread keeps the place through New Chat too.
        files.refuse(.setAside)

        let filing = files.hold(.after(.fileProvisionally))
        store.ask("Anything from 1969?")
        await filing.isParked()
        store.startOver()
        filing.release()
        await store.flushPersistence()
        #expect(store.history.map(\.title) == ["Anything from 1969?"], "the ended chat is off the list")

        await ask("Which is the oldest?", of: store, over: files)
        #expect(await filed(files).sorted { $0[0] < $1[0] } == [["Anything from 1969?"], ["Which is the oldest?"]])
        #expect(store.history.map(\.title) == ["Anything from 1969?"], "the chat on screen is listed beside itself")
    }

    /// Protected data comes back while the launch's read is out: the word
    /// waits for the read, which may be about to find the thread locked, and
    /// reads it again. Dropped, the notice would stay until the screen next
    /// came back.
    @Test func protectedDataBackAsALaunchReadsTheThreadReadsItAgain() async throws {
        let folder = try privateFolder()
        defer { makeWritable(folder.folder); try? FileManager.default.removeItem(at: folder.folder) }
        let (store, files) = store(in: folder)
        await files.threadOnDisk.save([earlierEntry("On screen last time")])
        try setMode(0o000, folder.thread)

        let reading = files.hold(.after(.load))
        let restoring = Task { await store.restoreIfNeeded() }
        await reading.isParked()
        try setMode(0o644, folder.thread)
        store.protectedDataBecameAvailable()
        await Task.yield()
        #expect(store.turns.isEmpty)
        reading.release()
        await restoring.value
        await eventually { !store.turns.isEmpty }
        #expect(files.callsSince().filter { $0 == .load }.count == 2, "the launch's own read found it locked")
        #expect(store.turns.map(\.question) == ["On screen last time"])
        #expect(!store.readFailed)
    }

    // MARK: - An earlier chat's read, and a request made meanwhile

    enum Meanwhile: CaseIterable { case newChat, deleteAll, anotherChat, deleteTheChosen }

    /// The chat chosen is being read as the reader asks for something else, or
    /// deletes it. The open gives way before it touches the chat on screen:
    /// the turn in flight there is New Chat's or the next open's to settle,
    /// and a delete leaves it streaming.
    @Test(arguments: Meanwhile.allCases)
    func anOpenOvertakenAsItReadsTheChatTouchesNothing(by meanwhile: Meanwhile) async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let asker = ScriptedAsker(.init(events: [.tier(.privateCloud), .partial("The oldest is")], hangs: true))
        let (store, files) = store(in: folder, asker: asker)
        let chosen = try #require(await files.archiveOnDisk.archive([earlierEntry("Which records do I own?")]))
        let other = try #require(await files.archiveOnDisk.archive([earlierEntry("What have I lent out?", at: 2_000_000)]))
        await store.restoreIfNeeded()
        store.ask("Which is the oldest?")
        await yieldUntil { store.turns.last?.text.isEmpty == false }
        _ = files.callsSince()

        let reading = files.hold(.after(.entries))
        var outcomes: [AskChatOpenOutcome] = []
        let opening = Task { await store.openThread(chosen) { outcomes.append($0) } }
        await reading.isParked()
        #expect(store.isThinking, "nothing on screen moves while the chat is read")
        let second: Task<Void, Never>?
        switch meanwhile {
        case .newChat: store.startOver(); second = nil
        case .deleteAll: store.deleteAllThreads(); second = nil
        case .anotherChat: second = Task { await store.openThread(other) }
        case .deleteTheChosen: second = Task { await store.deleteThread(chosen) }
        }
        await Task.yield()
        reading.release()
        await opening.value
        #expect(outcomes == [.gaveWay])
        // Another chat may have settled the turn itself by now, as it opens.
        if meanwhile != .anotherChat { #expect(store.isThinking == (meanwhile == .deleteTheChosen)) }
        await second?.value
        await store.flushPersistence()

        switch meanwhile {
        case .newChat:
            #expect(store.turns.isEmpty)
            #expect(await filed(files) == [["Which is the oldest?"], ["What have I lent out?"], ["Which records do I own?"]])
        case .deleteAll:
            #expect(store.turns.isEmpty)
            #expect(await filed(files).isEmpty)
        case .anotherChat:
            #expect(store.turns.map(\.question) == ["What have I lent out?"])
            #expect(await filed(files) == [["Which is the oldest?"], ["Which records do I own?"]])
        case .deleteTheChosen:
            #expect(store.turns.map(\.question) == ["Which is the oldest?"])
            #expect(await filed(files) == [["What have I lent out?"]])
            #expect(!files.callsSince().contains(.save), "the turn is still being written")
        }
        #expect(store.history == (await files.archiveOnDisk.summaries()))
        store.stop()
    }

    /// The chat chosen is deleted once the archive has filed the chat on
    /// screen for it. The open gives way: the chat stays on screen, with the
    /// turn the open stopped saved as Stop saves one, and its filing is listed
    /// beside it until New Chat files the chat over it.
    @Test func aChatDeletedOnceTheOneOnScreenIsFiledForItLeavesThatFilingListed() async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let asker = ScriptedAsker(.init(events: [.tier(.privateCloud), .partial("The oldest is")], hangs: true))
        let (store, files) = store(in: folder, asker: asker)
        let chosen = try #require(await files.archiveOnDisk.archive([earlierEntry("Which records do I own?")]))
        await store.restoreIfNeeded()
        store.ask("Which is the oldest?")
        await yieldUntil { store.turns.last?.text.isEmpty == false }
        _ = files.callsSince()

        let filing = files.hold(.after(.file))
        var outcomes: [AskChatOpenOutcome] = []
        let opening = Task { await store.openThread(chosen) { outcomes.append($0) } }
        await filing.isParked()
        let deleting = Task { await store.deleteThread(chosen) }
        await Task.yield()
        filing.release()
        await opening.value
        await deleting.value
        await store.flushPersistence()
        #expect(outcomes == [.gaveWay])
        #expect(files.callsSince() == [.entries, .file, .remove, .summaries, .save])
        #expect(store.turns.map(\.question) == ["Which is the oldest?"])
        #expect(await files.threadOnDisk.load().entries.map(\.stopped) == [true])
        let listed = store.history
        #expect(listed.map(\.title) == ["Which is the oldest?"])
        #expect(await files.archiveOnDisk.summaries() == listed)

        store.startOver()
        #expect(store.history == listed)
        await store.flushPersistence()
        #expect(store.history == listed)
        #expect(await files.archiveOnDisk.summaries() == listed)
    }

    /// A read of the list already under way as a chat is deleted found the
    /// chat still filed, and lands before the removal has: the chat stays off
    /// the list.
    @Test func aReadOfTheListUnderWayAsAChatIsDeletedLeavesItOff() async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let (store, files) = store(in: folder)
        let kept = try #require(await files.archiveOnDisk.archive([earlierEntry("Which records do I own?")]))
        let deleted = try #require(await files.archiveOnDisk.archive([earlierEntry("What have I lent out?", at: 2_000_000)]))
        await store.restoreIfNeeded()

        let reading = files.hold(.after(.summaries))
        let removing = files.hold(.before(.remove))
        let refreshing = Task { await store.loadHistory() }
        await reading.isParked()
        let deleting = Task { await store.deleteThread(deleted) }
        await removing.isParked()
        #expect(store.history.map(\.id) == [kept.id])
        let drawn = ObservationLog { store.history.map(\.id) }
        reading.release()
        await refreshing.value
        #expect(store.history.map(\.id) == [kept.id], "the read put the chat back on the list")
        removing.release()
        await deleting.value
        #expect(store.history.map(\.id) == [kept.id])
        #expect(drawn.values.allSatisfy { $0 == [kept.id] })
        #expect(await files.archiveOnDisk.summaries().map(\.id) == [kept.id])
    }

    // MARK: - Feedback attachments

    /// New Chat's own removal and the retry of an earlier one run beside each
    /// other, neither in the other's queue. Whichever goes first, nothing is
    /// left owed that a later retry would take from the chat after.
    @Test func aRemovalOwedAndNewChatsOwnBesideItLeaveNothingOwed() async throws {
        let folder = try privateFolder()
        let attachments = temporaryLocation("askkit-owed-beside")
        try FileManager.default.createDirectory(at: attachments, withIntermediateDirectories: true)
        defer {
            makeWritable(attachments)
            try? FileManager.default.removeItem(at: attachments)
            try? FileManager.default.removeItem(at: folder.folder)
        }
        var domain = UIDomain()
        domain.persistenceMode = .thread
        let files = HeldFiles(thread: folder.thread, archive: folder.archive)
        let store = makeStore(domain: domain, asker: answeringAsker(), attachmentsDirectory: attachments, files: files)
        let kept = AskFeedbackAttachments(appDirectory: "unused", directory: attachments)
        await store.restoreIfNeeded()
        await ask("Which records do I own?", of: store, over: files)
        store.rate(try #require(store.turns.last), .positive)
        await store.flushFeedback()
        try setMode(0o500, attachments)
        store.startOver()
        await store.flushFeedback()
        #expect(await kept.urls().count == 1, "the folder refused the removal")

        try setMode(0o755, attachments)
        let retrying = Task { await store.retryWhatWaitsOnTheDisk() }
        await Task.yield()
        store.startOver()
        await retrying.value
        await store.flushFeedback()
        #expect(await kept.urls().isEmpty)

        await ask("Anything from 1969?", of: store, over: files)
        store.rate(try #require(store.turns.last), .negative)
        await store.flushFeedback()
        await store.retryWhatWaitsOnTheDisk()
        await store.flushPersistence()
        #expect(await kept.urls().count == 1, "a retry took the next chat's attachment")
    }
}

#endif
