#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Foundation
import Observation
import os
import Synchronization
#if os(iOS) || os(visionOS)
// For `UIApplication.ProtectedDataDidBecomeAvailableMessage`, the moment a
// thread a locked device couldn't read, or write, can be tried again.
import UIKit
#endif

/// The chat on screen, as its keeper reads it and puts a chat in its place:
/// the store, whose turns hold more than is saved of them, or a test's list
/// of entries.
///
/// **Handed to each call, and never kept.** The store holds its keeper, so a
/// keeper that held the store would keep both for good. Only a write waiting
/// its turn holds the screen, until it has run (`AskChatKeeper.queueWrite`).
protocol AskChatScreen<Row>: AnyObject {
    associatedtype Row: AskRow

    /// Whether the chat has a turn, one still being answered included.
    var hasTurns: Bool { get }
    /// The turns that have ended, oldest first, as they are saved.
    var endedTurns: [AskThreadEntry<Row>] { get }
    /// Put `entries` on screen as the whole chat, in place of every turn
    /// there: none, for a chat that ended.
    func show(_ entries: [AskThreadEntry<Row>])
    /// Put `entries` on screen above every turn there: the saved thread, read
    /// once the reader has asked something under the empty place it left.
    func putAbove(_ entries: [AskThreadEntry<Row>])
    /// Put `entries` on screen in place of the chat there, which they are,
    /// joined with a filing of it: a turn both hold stays the screen's own,
    /// with the outcome and the verdict `entries` give it.
    func join(_ entries: [AskThreadEntry<Row>])
    /// Settle the turn in flight where it stands, as an earlier chat is about
    /// to take the screen, and say whether there was one, which is then a turn
    /// to save. A question still waiting to be asked is none, and waits on.
    func settleForAnEarlierChat() -> Bool
}

/// Keeps the reader's chats: the thread on screen in its file, the earlier
/// ones in theirs and on the history list, and what the disk refused until it
/// takes it.
///
/// **The store has the screen's half.** `AskConversationStore` holds the turns
/// and the engine, says when a chat is saved, ended or opened, and this does
/// it, on the turns as saved entries (`AskChatScreen`). So what a chat's files
/// hold after New Chat, a delete or a locked device can be tested with no
/// engine and no turn.
///
/// **Everything here runs on the main actor, and what it awaits is where the
/// reader can act.** Between two awaits nothing else runs, so what the screen
/// and the list show changes together, and a flag read after an await may have
/// been written since the one before it. Each says who writes it and which
/// side of an await it is read on where that matters.
///
/// **Two queues, neither waiting on the other.** The writes run one after
/// another (`queueWrite`), and so do the verdicts' attachments
/// (`feedbackTask`), which wait on the engine.
@Observable
@MainActor
final class AskChatKeeper<Row: AskRow> {
    // MARK: What the screen reads

    /// The reader's earlier chats, newest first
    /// (`AskConversationStore.history`).
    private(set) var history: [AskThreadSummary] = []
    /// The thread saved last time couldn't be read on this launch
    /// (`AskConversationStore.readFailed`). A chat ending clears it.
    private(set) var readFailed = false
    /// Bumped each time the feedback attachments change: one saved, or all
    /// removed with their chat. The settings card reads the list again on it
    /// (`AskPrivateCloudCard`), so Share never offers a file that has gone.
    private(set) var feedbackRevision = 0

    // MARK: The files

    @ObservationIgnored private let thread: any AskThreadFile<Row>
    @ObservationIgnored private let archive: any AskChatArchive<Row>
    /// Where a rated answer's feedback attachment is kept for the diagnostics
    /// row to share.
    @ObservationIgnored private let feedbackAttachments: AskFeedbackAttachments
    /// Where an undo value too heavy for its turn is kept
    /// (`keepingItsUndoApart(_:)`).
    @ObservationIgnored private let undoFiles: AskUndoFiles
    /// The last write queued. Each later one waits for it rather than racing
    /// it, so the writes land in the order they were made. Out of order, a
    /// save landing after New Chat's clear would bring the ended chat back on
    /// the next launch. An earlier chat opening awaits it (`open`).
    @ObservationIgnored private(set) var persisting: Task<Void, Never>?
    /// The last verdict on its way to the engine, or removal of the
    /// attachments of a chat that ended. Each waits for the one before it, so a
    /// thumb tapped as its chat ends is kept and then removed, never the other
    /// way round.
    @ObservationIgnored private(set) var feedbackTask: Task<Void, Never>?
    /// Whether a `.perLaunch` domain's attachments from the launch before
    /// have been sent after their chat (`forgetLastLaunchsAttachments()`).
    @ObservationIgnored private var forgotLastLaunchsAttachments = false

    // MARK: The thread's place, and what is owed to the disk

    /// Whether the screen says what the thread on disk does, so it can be
    /// saved over it (`save(from:)`): from the update that puts the thread
    /// read back on screen. Ahead of the store's `hasRestored`, which waits
    /// for the engine to take the thread's tail, for as long as a host's own
    /// engine likes: a card is on screen by then, and a yes to it, a no or a
    /// thumb has to be saved.
    @ObservationIgnored private var threadIsRead = false
    /// What holds the thread's place on disk that is nowhere else, so that
    /// nothing may be written over it.
    private enum HeldThread {
        /// The thread saved last time, which couldn't be read at all on this
        /// launch (a locked device). Read again as protected data comes back
        /// and as the screen does (`rereadHeldThread`). The turns
        /// asked meanwhile are filed beside it (`heldTurnsFiling`).
        case unreadable
        /// A chat New Chat ended and couldn't file or set aside (a locked
        /// device, a full disk). The thread file is its last copy on disk, or
        /// an older save of it where it couldn't be written either (the chat
        /// itself then waits in `filingsOwed`), and is set aside before
        /// anything is written in its place (`freeTheThreadsPlace()`). The
        /// turns asked while it won't move are filed beside it
        /// (`heldTurnsFiling`).
        case unfiled
    }

    /// What holds the thread's place, if anything: nothing may be written
    /// there while it does. New Chat sets it aside and Delete All deletes it.
    @ObservationIgnored private var heldThread: HeldThread?
    /// The last save of the thread failed: on the iOS family, complete file
    /// protection fails every write while the device is locked. Saved again
    /// as protected data comes back and as the screen does, since nothing
    /// else writes the thread until the next turn ends.
    @ObservationIgnored private var saveOwed = false
    /// Chats New Chat ended that are on disk nowhere: the archive refused
    /// them, and they couldn't be kept in the thread's place, which refused
    /// the write or held what won't move or is owed a delete. Filed when the
    /// archive takes them. Delete All Chats drops them, and a store whose
    /// archive has no folder owes none (`oweFiling`).
    ///
    /// **Only for this process, because keeping one is the write that
    /// failed.** Outliving a relaunch means writing the chat down, and the
    /// archive and the thread's place, both in the app's folder, have just
    /// refused it; a file beside them fails under the same lock, permission
    /// or full disk. An app quit with one owed loses it.
    @ObservationIgnored private(set) var filingsOwed: [[AskThreadEntry<Row>]] = []
    /// What the disk wouldn't delete: what Delete All Chats couldn't (the
    /// files set aside beside the thread, the thread itself), the thread a
    /// chat New Chat filed was still in, the feedback attachments a chat
    /// left, and its undo values. Tried again when a save is. A thread saved since stands in the
    /// deleted one's place, so a save pays off the thread's share, and
    /// nothing else does: New Chat deletes it too, and never sets it aside or
    /// holds it.
    ///
    /// **Only for this process**: a thread or a set-aside file that never
    /// goes comes back on a later launch, the thread as the chat on screen
    /// and the file filed with the earlier chats
    /// (`AskThreadStore.recoverSetAside`). A marker saying what is owed would
    /// have to outlive the failure that blocked the delete, and a marker file
    /// in the same folder fails under the same lock or permission. Kept
    /// anywhere else, such as the host's defaults, it would be storage of
    /// AskKit's own outside its folder, which it doesn't keep, so nothing
    /// marks it and a relaunch forgets it.
    @ObservationIgnored private var deletionOwed = DeletionOwed()
    private struct DeletionOwed: Equatable {
        /// The names of the files beside the thread that Delete All Chats
        /// couldn't delete, as they stood when it ran: a retry removes these
        /// and never a file set aside since, such as a chat New Chat couldn't
        /// file (`AskThreadStore.removeEverySetAside()`).
        var setAside: Set<String> = []
        var thread = false
        /// The names of the attachments that wouldn't go with their chat: a
        /// retry removes these and never one a verdict in a later chat kept
        /// since (`AskFeedbackAttachments.removeEvery()`).
        var attachments: Set<String> = []
        /// Undo values may be left that no chat names (`tidyUndos(beside:)`).
        /// Which they are is found out again each time, at a launch too.
        var undos = false
        var isEmpty: Bool { self == DeletionOwed() }
    }
    #if os(iOS) || os(visionOS)
    /// Listening for protected data coming back, while a thread waits on it
    /// (`watchForProtectedData()`).
    @ObservationIgnored private var protectedDataObservation: NotificationCenter.ObservationToken?
    #endif

    // MARK: Which chat is which

    /// Bumped by every New Chat, Delete All Chats and earlier chat asked for,
    /// so a change still reading or filing when the reader asked for
    /// something else gives way to it (`open`), and a thread read again
    /// meanwhile isn't put back into a chat that has ended
    /// (`rereadHeldThread`).
    @ObservationIgnored private var chatRequests = 0
    /// Bumped each time the thread on screen ends: New Chat, Delete All
    /// Chats, an earlier chat taking its place. A save queued before it then
    /// writes nothing when it runs, since the change's own writes file or
    /// delete that chat and own its place from then on (`save(from:)`).
    @ObservationIgnored private var threadEnds = 0
    /// The earlier chat on screen, which the list leaves out while it is
    /// there: its filing stays when it couldn't be written as the thread, or
    /// when some of its turns didn't decode, since the filing is then their
    /// only copy (`open`).
    @ObservationIgnored private var openedChatID: UUID?
    /// The chat the reader's last request to open one chose. Deleted from the
    /// list while it opens, it is the request no longer, and the open gives
    /// way (`delete`): it would bring the chat just deleted back as the
    /// thread. Only that chat's delete: another deleted beside it leaves the
    /// open as it was.
    @ObservationIgnored private var openingChatID: UUID?

    // MARK: What the list shows beside what a read of it finds

    /// The filing that keeps the turns asked while the thread's place is held
    /// (`heldThread`), by a thread that couldn't be read or a chat New Chat
    /// couldn't file and that won't move aside, which the list leaves out
    /// while they are on screen. It goes once they are written as the thread
    /// (`AskThreadArchive.endProvisional`), or once New Chat or an earlier
    /// chat opening files their chat over it
    /// (`AskThreadArchive.fileTheChatOnScreen`). Taken before the filing is
    /// awaited and cleared as the chat ends, never set after an await
    /// (`fileBesideTheHeldThread`).
    @ObservationIgnored private var heldTurnsFiling: UUID?
    /// The filing an earlier chat opening has made of the chat still on
    /// screen, while it files that chat again or has yet to put the chosen
    /// one in its place (`open`), which the list leaves out meanwhile: read
    /// between two filings, the list would name the chat on screen twice,
    /// as that chat and as its filing, in the History sheet that waits for
    /// the open. Cleared as the open ends, however it ends: one that gives
    /// way or is refused after a filing took leaves the chat in two places,
    /// and the next read lists the filing beside the chat on screen.
    @ObservationIgnored private var filingOfTheChatOnScreen: UUID?
    /// The chats New Chat has ended whose filing hasn't landed, each listed
    /// as the archive will list it once filed: on the list from the tap
    /// (`end(_:filing:)`) whatever a read finds, until `endingWrites`
    /// has the archive's answer, filed or not.
    @ObservationIgnored private var filingsUnderWay: [FilingUnderWay] = []
    /// What the archive filed a chat New Chat ended as, by the new id the list
    /// gave it, where the two differ (`listTheChatEnded`): the chat was an
    /// earlier one, its filing still on disk because it couldn't be written as
    /// the thread, and the list left that filing out while it was on screen.
    /// A row drawn before the list was read again is deleted, or opened, as
    /// the chat it stands for.
    @ObservationIgnored private var filedElsewhere: [UUID: AskThreadSummary] = [:]
    /// The earlier chats deleted whose removal waits behind the writes
    /// before it, which the list leaves out until it lands (`delete`).
    @ObservationIgnored private var removalsUnderWay: Set<UUID> = []

    // MARK: What came of a proposal, off the screen

    /// What came of the proposals whose turn had left the screen when their
    /// perform, their undo or their redo returned, by their turn's id, which
    /// the turn keeps on disk.
    ///
    /// Written into the filing that holds the turn, and kept here as well, so
    /// a chat read back before that write lands, or from a copy it didn't
    /// reach, still says what came of it (`withLateOutcomes`). In memory only:
    /// the write it backs is the one the disk may have refused.
    ///
    /// **Each belongs to the yes, undo or redo that produced it**, and the
    /// turn's next one retires it (`saveTheYes`). Kept, a failure would be
    /// read back over the next one's `.performing`: the card would offer the
    /// action while it is carried out, and a tap would do it twice. Until then
    /// it stays, whether its write landed or not, since only it covers a copy
    /// the write missed.
    @ObservationIgnored private var lateProposalOutcomes: [UUID: AskProposalState] = [:]

    /// The undo values in use that their turn doesn't answer for: of a change
    /// made and not yet written onto its turn, and of an undo that is out. The
    /// chat can be deleted meanwhile, and its values go with it, but not one of
    /// these until it is done with (`doneWithUndo(of:into:for:)`).
    @ObservationIgnored private var undosInUse: Set<UUID> = []

    // MARK: The host's

    /// Whether the domain keeps its chats (`AskPersistence.thread`), asked
    /// each time, since a host's domain may work it out.
    var keepsChats: Bool { readsKeepsChats() }
    @ObservationIgnored private let readsKeepsChats: () -> Bool
    @ObservationIgnored private let logger: Logger
    /// What to do as protected data comes back while something waits on it:
    /// the store's to say, since a thread read again is a tail for the engine.
    @ObservationIgnored var protectedDataReturned: () -> Void = {}
    /// The thread file kept here, as the process's census of stores counts it
    /// (`AskStoreCensus`), or nil where none is.
    @ObservationIgnored private let censusPlace: String?

    /// The files default to `brand`'s folder in Application Support
    /// (`AskBrand.appDirectory`), logging under its subsystem.
    init(
        brand: AskBrand,
        logger: Logger,
        keepsChats: @escaping () -> Bool,
        thread: (any AskThreadFile<Row>)? = nil,
        archive: (any AskChatArchive<Row>)? = nil,
        feedbackAttachments: AskFeedbackAttachments? = nil
    ) {
        self.logger = logger
        readsKeepsChats = keepsChats
        let thread = thread ?? AskThreadStore<Row>(
            appDirectory: brand.appDirectory, logSubsystem: brand.logSubsystem
        )
        self.thread = thread
        let archive = archive ?? AskThreadArchive<Row>(
            appDirectory: brand.appDirectory, logSubsystem: brand.logSubsystem
        )
        self.archive = archive
        undoFiles = AskUndoFiles(beside: thread.fileURL, archive: archive.folderURL, logSubsystem: brand.logSubsystem)
        self.feedbackAttachments = feedbackAttachments ?? AskFeedbackAttachments(
            appDirectory: brand.appDirectory, logSubsystem: brand.logSubsystem
        )
        let place = keepsChats() ? thread.fileURL?.standardizedFileURL.path(percentEncoded: false) : nil
        censusPlace = place
        if let place, storeCensus.withLock({ $0.arrive(place) }) {
            logger.fault("""
                a second AskConversationStore is alive over the Ask thread in \
                \(brand.appDirectory, privacy: .public) — one store per app: two write the same \
                thread and earlier chats, and the last save wins
                """)
        }
    }

    deinit {
        if let censusPlace { storeCensus.withLock { $0.leave(censusPlace) } }
    }

    // MARK: - Writing

    /// Write the thread out, off the main actor in `AskThreadStore`, after
    /// every write queued before it.
    ///
    /// Writes the thread as it stands when the write runs, not when it was
    /// queued: a thread read back meanwhile is in it, and a later state is
    /// never older than an earlier one. Unless the thread has ended since
    /// (`threadEnds`): written then, the empty thread New Chat leaves would
    /// clear the chat before New Chat's own writes file it.
    ///
    /// Writes nothing in the thread's place while it is held (`heldThread`),
    /// which it checks when the write runs, since New Chat's own writes can
    /// hold it: the turns are filed beside what holds it
    /// (`heldTurnsFiling`). A read that failed leaves the screen empty,
    /// which is indistinguishable from a fresh thread, and the next completed
    /// turn would write a one-entry array over a conversation that is still
    /// on disk and may read fine once the device is unlocked.
    ///
    /// Declines until the thread is read (`threadIsRead`), for the same
    /// reason: before it, the screen is just as empty and the thread on disk
    /// just as whole.
    func save(from screen: any AskChatScreen<Row>) {
        guard keepsChats, threadIsRead else { return }
        let ends = threadEnds
        // Chained, not cancelled and replaced: cancelling a task does not stop
        // a write it has already handed the actor, so two saves could land in
        // either order and the older could win. In order, the newest is last.
        queueWrite(for: screen) { keeper, screen in
            guard keeper.threadEnds == ends else { return }
            _ = await keeper.writeThread(screen.endedTurns)
        }
    }

    /// Save the reader's yes to `turn`'s proposal, or their undo or redo of
    /// it, as the thread, after every write queued before it, and say whether
    /// it is on disk with its chat still on screen once the write has
    /// returned: only then is the domain asked. Nil where no chat is kept,
    /// which has no quit to outlive.
    ///
    /// What came of a yes before this one is that yes's, and goes: read back
    /// over this one's `.performing`, it would offer the action while this one
    /// carries it out (`lateProposalOutcomes`).
    ///
    /// **A chat that ended before the write ran, or while it ran, is a
    /// refusal.** New Chat's or Delete All Chats' own writes file or delete
    /// it from then on, so nothing here can say the yes is on disk. An
    /// earlier chat opening ends the chat only once its filing holds what the
    /// reader marked, this yes included, and a save queued behind a filing
    /// runs before the next one (`open`), so for an open the check is a
    /// backstop.
    func saveTheYes(to turn: UUID, from screen: any AskChatScreen<Row>) -> Task<Bool, Never>? {
        lateProposalOutcomes[turn] = nil
        guard keepsChats else { return nil }
        let ends = threadEnds
        return queueWrite(for: screen) { keeper, screen in
            // Before the thread is read nothing is written (`save`), and no
            // card is on screen to say yes to.
            guard keeper.threadIsRead, keeper.threadEnds == ends else { return false }
            let saved = await keeper.writeThread(screen.endedTurns)
            return saved && keeper.threadEnds == ends
        }
    }

    /// Queue a write after every write before it, and hand back its result.
    ///
    /// `screen` is held until the write has run, and the keeper with it: a
    /// write queued is a write made, of the turns the screen holds by then,
    /// whatever the host has let go meanwhile.
    @discardableResult
    private func queueWrite<Result: Sendable>(
        for screen: any AskChatScreen<Row>,
        _ write: @escaping @MainActor (AskChatKeeper, any AskChatScreen<Row>) async -> Result
    ) -> Task<Result, Never> {
        let previous = persisting
        let next = Task { () -> Result in
            await previous?.value
            return await write(self, screen)
        }
        persisting = Task { _ = await next.value }
        return next
    }

    /// Write `entries` as the thread, unless the thread's place is held, and
    /// say whether they are on disk. In the write queue. Held, they are filed
    /// beside what holds it instead (`fileBesideTheHeldThread`), once a chat
    /// New Chat couldn't file has been tried aside and wouldn't move.
    ///
    /// A false from the thread store is owed: saved again as protected data
    /// comes back and as the screen does (`retryOwedWrites`).
    private func writeThread(_ entries: [AskThreadEntry<Row>]) async -> Bool {
        switch heldThread {
        case .unreadable: return await fileBesideTheHeldThread(entries)
        case .unfiled: guard await freeTheThreadsPlace() else { return await fileBesideTheHeldThread(entries) }
        case nil: break
        }
        let saved = await thread.save(entries)
        saveOwed = !saved
        if saved {
            // What was owed a delete is written over now.
            deletionOwed.thread = false
            // And the turns filed while a thread that couldn't be read held
            // the place are in the thread now, so their filing goes.
            if heldTurnsFiling != nil {
                heldTurnsFiling = nil
                await archive.endProvisional(removing: true)
                await loadHistory()
            }
        } else {
            watchForProtectedData()
        }
        return saved
    }

    /// Keep the turns asked while the thread's place is held, by a thread
    /// that couldn't be read or a chat New Chat couldn't file and that won't
    /// move, without writing over it: filed with the earlier chats as a chat
    /// of their own, under one ID that each turn files again over, and left
    /// out of the list while they are on screen (`heldTurnsFiling`). Say
    /// whether they are on disk.
    ///
    /// Kept only in memory, they would go with a process that ended before
    /// New Chat filed them or the place came free, and nothing on screen
    /// says they weren't kept: the notice that the thread couldn't be read
    /// goes at the first question, and a chat New Chat couldn't file has
    /// none. Filed provisionally (`AskThreadArchive.fileProvisionally`): a
    /// copy of what is on screen, it takes no earlier chat's place in a full
    /// list, and New Chat files the chat over it
    /// (`AskThreadArchive.fileTheChatOnScreen`).
    ///
    /// The ID is taken before the filing is awaited, and nothing here
    /// touches it after: a New Chat while the archive works has cleared it
    /// for good, and its own writes, queued behind this one, end the filing.
    private func fileBesideTheHeldThread(_ entries: [AskThreadEntry<Row>]) async -> Bool {
        guard !entries.isEmpty else {
            saveOwed = false
            return true
        }
        let id = heldTurnsFiling ?? UUID()
        heldTurnsFiling = id
        let ends = threadEnds
        let filed = await archive.fileProvisionally(entries, as: id, at: .now) != nil
        saveOwed = !filed
        guard filed else {
            watchForProtectedData()
            return false
        }
        if threadEnds == ends { await loadHistory() }
        return true
    }

    /// Set aside what holds the thread's place, a chat New Chat couldn't file
    /// or a thread that couldn't be read, for a later launch to file
    /// (`AskThreadStore.recoverSetAside`), and say whether the place is free.
    private func freeTheThreadsPlace() async -> Bool {
        if await thread.setAside() {
            heldThread = nil
            return true
        }
        // Gone already: New Chat couldn't write the chat at all, or a read
        // again moved the thread as the chat ended (`rereadHeldThread`).
        // Nothing holds the place.
        if case .empty = await thread.load() {
            heldThread = nil
            return true
        }
        return false
    }

    /// The writes the disk refused, again, after every write queued before
    /// them, and what waits on nothing more is listened for no longer. The
    /// thread is saved only while it hasn't ended since, as `save` saves it.
    func retryOwedWrites(of screen: any AskChatScreen<Row>) async {
        if writesAreOwed {
            let ends = threadEnds
            await queueWrite(for: screen) { await $0.retryOwedWrites(of: $1, ifTheThreadStill: ends) }.value
        }
        stopWatchingIfNothingWaits()
    }

    private func retryOwedWrites(of screen: any AskChatScreen<Row>, ifTheThreadStill ends: Int) async {
        if !deletionOwed.setAside.isEmpty {
            deletionOwed.setAside = await thread.removeSetAside(named: deletionOwed.setAside)
        }
        if deletionOwed.thread {
            deletionOwed.thread = await !thread.clear()
        }
        var stillOwed: [[AskThreadEntry<Row>]] = []
        for chat in filingsOwed {
            let filed = await archive.archive(chat, at: .now) != nil
            if !filed { stillOwed.append(chat) }
        }
        if stillOwed.count != filingsOwed.count {
            filingsOwed = stillOwed
            await loadHistory()
        }
        if !deletionOwed.attachments.isEmpty {
            // Only the names that went leave the debt: a New Chat meanwhile
            // may have added its own.
            let owed = deletionOwed.attachments
            let left = await feedbackAttachments.remove(named: owed)
            deletionOwed.attachments.subtract(owed.subtracting(left))
        }
        if heldThread == .unfiled || saveOwed, threadEnds == ends {
            _ = await writeThread(screen.endedTurns)
        }
        if deletionOwed.undos { await tidyUndos(beside: screen) }
    }

    private var writesAreOwed: Bool {
        heldThread == .unfiled || saveOwed || !deletionOwed.isEmpty || !filingsOwed.isEmpty
    }

    // MARK: - Reading the thread back

    /// Read the thread back at a launch, put it on `screen`, and return it,
    /// for the engine to be handed its tail: empty where none came back. Once
    /// it returns, the thread can be saved (`threadIsRead`).
    ///
    /// Listening for protected data from before the read, not once it has
    /// failed: protected data coming back between the two would reach nobody,
    /// and a thread that reads by then would stay held, its notice up, until
    /// the screen next came back. A word that lands while the read is under
    /// way waits for it (`AskConversationStore.retryWhatWaitsOnTheDisk()`),
    /// and the store ends the listening where the read left nothing waiting
    /// (`stopWatchingIfNothingWaits()`).
    func restore(onto screen: any AskChatScreen<Row>) async -> [AskThreadEntry<Row>] {
        defer {
            threadIsRead = true
            queueTidying(for: screen)
        }
        guard keepsChats else {
            forgetLastLaunchsAttachments()
            return []
        }
        watchForProtectedData()
        // Before the list is read, so a thread set aside on an earlier launch
        // that reads now is in it.
        await thread.recoverSetAside(into: archive.files)
        await loadHistory()
        guard !screen.hasTurns else { return [] }
        switch await thread.load() {
        case .thread(let entries, _):
            // Read in part, it opens with the turns that decode: the thread
            // store has kept the file whole beside it, and a launch that reads
            // the rest puts them back (`AskThreadStore.load()`), so saving
            // these over it costs the reader nothing. Filed too, it opens
            // joined with its filing (`takeIn`).
            let filing = await filingOfTheChat(in: entries)
            let restored = joined(entries, with: filing)
            screen.show(restored)
            if let filing { takeIn(filing, on: screen) }
            return restored
        case .empty:
            return []
        case .unreadable:
            // There is a thread and it couldn't be read. Restoring nothing is
            // right; *writing* over it is not. A thread this build can make
            // nothing of (bytes that aren't one, or no turn that decodes) is
            // set aside so the next answer has its place. One that couldn't
            // be read at all may be a good one, and stays where it is until
            // it can be read (`rereadHeldThread`).
            readFailed = true
            // Still listening, from before the read.
            if await !thread.setAsideIfNotAThread() { heldThread = .unreadable }
            return []
        }
    }

    /// Read the thread that couldn't be read at all again, where one holds
    /// its place, and when it reads, put its turns above the ones asked
    /// since, so neither is lost, and let the thread be saved again. Returns
    /// it where nothing has been asked since: the engine is owed its tail.
    ///
    /// Not if the chat has changed meanwhile: New Chat sets that thread aside
    /// and Delete All Chats deletes it, and either ends the chat it would
    /// have gone into.
    func rereadHeldThread(onto screen: any AskChatScreen<Row>) async -> [AskThreadEntry<Row>]? {
        guard heldThread == .unreadable else { return nil }
        let requests = chatRequests
        let read = await thread.load()
        var filing: Filing?
        if case .thread(let entries, _) = read { filing = await filingOfTheChat(in: entries) }
        guard heldThread == .unreadable, requests == chatRequests else { return nil }
        switch read {
        case .thread(let onDisk, _):
            let askedSince = screen.hasTurns
            // Joined with its filing, as a launch joins it (`takeIn`).
            let entries = joined(onDisk, with: filing)
            screen.putAbove(entries)
            heldThread = nil
            readFailed = false
            if let filing { takeIn(filing, on: screen) } else { save(from: screen) }
            return askedSince ? nil : entries
        case .empty:
            // Gone meanwhile: nothing holds the place, and nothing explains.
            heldThread = nil
            readFailed = false
            save(from: screen)
        case .unreadable:
            // Read now, and not a thread: set aside as a launch would set it
            // aside. Still locked, it waits on. The chat ended as it moved
            // leaves the place to that end's own writes, which may hold it for
            // a chat that is nowhere else (`HeldThread.unfiled`).
            let ends = threadEnds
            guard await thread.setAsideIfNotAThread(), threadEnds == ends else { return nil }
            heldThread = nil
            save(from: screen)
        }
        return nil
    }

    /// A filing read back: its turns, and how many didn't decode.
    private struct Filing {
        let id: UUID
        let entries: [AskThreadEntry<Row>]
        let dropped: Int
    }

    /// A filing of the chat the thread holds, as read: a New Chat that filed
    /// the chat and couldn't clear the thread after leaves it in both places,
    /// and so does an open interrupted between writing the chat it opened and
    /// taking its filing off the list. Nil where the list holds none, or it
    /// won't read.
    private func filingOfTheChat(in entries: [AskThreadEntry<Row>]) async -> Filing? {
        guard let summary = history.first(where: { $0.isSameChat(as: entries) }),
              case .thread(let filed, let dropped) = await archive.entries(for: summary.id), !filed.isEmpty
        else { return nil }
        return Filing(id: summary.id, entries: filed, dropped: dropped)
    }

    /// The thread as read, joined with a filing of the same chat, if any, and
    /// with what came of a proposal since either was written.
    private func joined(_ onDisk: [AskThreadEntry<Row>], with filing: Filing?) -> [AskThreadEntry<Row>] {
        withLateOutcomes(filing.map { AskThreadEntry.merging($0.entries, into: onDisk) } ?? onDisk)
    }

    /// Take the filing of the chat the thread holds into the chat, as `rejoin`
    /// takes one into the chat on screen: its turns are on screen already,
    /// joined with the thread's (`AskThreadEntry.merging`), so the chat is
    /// written as the thread, and the filing then comes off the list, kept on
    /// disk where the write failed or some of its turns didn't decode.
    ///
    /// Left as the thread alone, the chat would be filed over its filing by
    /// the next New Chat or the next chat opened, with only what the thread
    /// holds: a turn New Chat stopped, or an outcome or a verdict whose save
    /// failed, would go.
    private func takeIn(_ filing: Filing, on screen: any AskChatScreen<Row>) {
        openedChatID = filing.id
        history.removeAll { $0.id == filing.id }
        let ends = threadEnds
        // Ended before this runs, the chat is filed by its New Chat or the
        // open that ended it, over this filing, which holds no turn it lacks.
        queueWrite(for: screen) { keeper, screen in
            guard keeper.threadEnds == ends else { return }
            if await keeper.writeThread(screen.endedTurns), filing.dropped == 0 {
                await keeper.archive.remove(filing.id)
            }
            await keeper.loadHistory()
        }
    }

    // MARK: - What came of a proposal, off the screen

    /// Keep what came of the proposal of `turn`, whose chat has left the
    /// screen, and write it into the copies of that chat, after the writes
    /// that filed it.
    ///
    /// Delete All Chats leaves nothing to write it into, which is what the
    /// reader asked for, but a copy it couldn't delete yet, which takes it
    /// and goes when its owed delete does (`retryOwedWrites`).
    ///
    /// The write is queued as this returns, before the reader can do anything
    /// else to the card. Nil where no chat is kept.
    @discardableResult
    func settle(_ state: AskProposalState, of turn: UUID, for screen: any AskChatScreen<Row>) -> Task<Void, Never>? {
        lateProposalOutcomes[turn] = state
        guard keepsChats else { return nil }
        return queueWrite(for: screen) { keeper, _ in await keeper.writeLateOutcome(state, for: turn) }
    }

    /// Write what came of a proposal into the copies of its chat kept off
    /// screen: its filing, a chat waiting in memory to be filed
    /// (`filingsOwed`), and a chat New Chat could only set aside beside the
    /// thread or hold in its place (`HeldThread.unfiled`) when the archive
    /// refused it, which a later launch reads back. The thread's place is
    /// read whatever `heldThread` says: a New Chat tapped while this waits in
    /// the write queue clears it at the tap, and moves what it held only
    /// once this has run (`AskThreadStore.settleProposal`).
    private func writeLateOutcome(_ state: AskProposalState, for turn: UUID) async {
        filingsOwed = filingsOwed.map { chat in
            AskThreadEntry.settlingProposal(of: turn, with: state, in: chat) ?? chat
        }
        await archive.settleProposal(of: turn, with: state)
        await thread.settleProposal(of: turn, with: state)
    }

    /// `entries`, read back, with what came of a proposal this process
    /// carried out after they were written in place of the yes they hold
    /// (`lateProposalOutcomes`).
    private func withLateOutcomes(_ entries: [AskThreadEntry<Row>]) -> [AskThreadEntry<Row>] {
        lateProposalOutcomes.reduce(entries) { entries, late in
            AskThreadEntry.settlingProposal(of: late.key, with: late.value, in: entries) ?? entries
        }
    }

    // MARK: - A chat's end

    /// The reader has asked for another chat, New Chat or Delete All Chats: an
    /// earlier chat still opening gives way, and a thread being read again
    /// waits on (`chatRequests`). At the tap, where the chat itself may end
    /// only once the saved thread is read.
    func noteRequest() {
        chatRequests &+= 1
    }

    /// End the chat on `screen`, once the saved thread has been read: its
    /// turns go, filed first with the earlier chats when `filing`, and listed
    /// with them in the same change (`listTheChatEnded`), or deleted with them
    /// when not, which is Delete All Chats. The feedback attachments it
    /// produced go too. The writes are queued after every write before them.
    ///
    /// Whatever holds the thread's place (`heldThread`) is set aside by New
    /// Chat, never deleted, since it is nowhere else, and deleted by Delete
    /// All Chats.
    func end(_ screen: any AskChatScreen<Row>, filing: Bool) {
        // The chat's turns go to the list before the chat goes, taken here,
        // before they are cleared. That includes what was asked after the
        // saved thread couldn't be read: it is the reader's, and it read fine.
        let outgoing = filing && keepsChats ? screen.endedTurns : []
        let filedBeside = heldTurnsFiling
        // Filed already by an earlier chat opening that this ends, between
        // two of its filings, and left off the list while it files.
        let filedByAnOpen = filingOfTheChatOnScreen
        screen.show([])
        threadEnds &+= 1
        readFailed = false
        let held = heldThread
        heldThread = nil
        openedChatID = nil
        heldTurnsFiling = nil
        filingOfTheChatOnScreen = nil
        forgetFeedbackAttachments()
        guard keepsChats else { return }
        if filing {
            let anew = UUID()
            let listed = listTheChatEnded(outgoing, filedBeside: filedBeside, filedByAnOpen: filedByAnOpen, anew: anew)
            queueWrite(for: screen) { keeper, _ in
                await keeper.endingWrites(filing: outgoing, anew: anew, listed: listed, held: held)
            }
            // The filing can have taken the oldest chat's place.
            queueTidying(for: screen)
        } else {
            history = []
            filingsUnderWay = []
            queueWrite(for: screen) { keeper, _ in await keeper.deletingWrites() }
        }
    }

    /// **The list changes with the screen.** The chat New Chat ends goes on
    /// the list in the change that takes it off the screen, as the archive
    /// will list it once filed: in its place by date, under the id the
    /// archive will file it under, in place of a filing of it the list
    /// holds. Left to the read after its writes, it would be on neither the
    /// screen nor the list until then, and the pane beside the fold would
    /// draw the earlier chats alone, then the ended one among them
    /// (`AskChatsPaneRows`). Says the id it is listed under, or nil with
    /// nothing to file.
    ///
    /// Listed until its filing has an answer (`filingsUnderWay`), so a read
    /// that lands first, the pane's or the history button's, keeps it.
    private func listTheChatEnded(
        _ outgoing: [AskThreadEntry<Row>], filedBeside: UUID?, filedByAnOpen: UUID?, anew: UUID
    ) -> UUID? {
        // The id the archive files it under (`fileTheChatOnScreen`): a
        // filing of the chat, listed or the one an open made, then the turns
        // filed beside a held thread, then the one it is given. A guess only
        // for an earlier chat whose filing stayed on disk while it was on
        // screen, which the list left out: `endingWrites` says where it went.
        let id = history.first { $0.isSameChat(as: outgoing) }?.id ?? filedByAnOpen ?? filedBeside ?? anew
        let kept = Array(outgoing.suffix(AskThreadStore<Row>.maxPersistedTurns))
        guard let summary = AskThreadSummary.of(kept, id: id, fallbackDate: .now) else { return nil }
        filingsUnderWay.removeAll { $0.summary.id == id }
        filingsUnderWay.append(FilingUnderWay(summary: summary, entries: outgoing))
        history = withFilingsUnderWay(history)
        return id
    }

    /// A chat New Chat is filing, as the list shows it, with the turns that
    /// tell a filing of it apart (`AskThreadSummary.isSameChat(as:)`).
    private struct FilingUnderWay {
        let summary: AskThreadSummary
        let entries: [AskThreadEntry<Row>]
    }

    /// `listed` with each chat New Chat is still filing in its place, in
    /// place of what the archive lists of it: its filing, landed already, or
    /// one that filing will take the place of.
    private func withFilingsUnderWay(_ listed: [AskThreadSummary]) -> [AskThreadSummary] {
        filingsUnderWay.reduce(listed) { list, underWay in
            Self.inserting(underWay.summary, into: list.filter {
                $0.id != underWay.summary.id && !$0.isSameChat(as: underWay.entries)
            })
        }
    }

    /// `list` with `summary` in its place by date, newest first, as the
    /// archive lists them.
    private static func inserting(_ summary: AskThreadSummary, into list: [AskThreadSummary]) -> [AskThreadSummary] {
        var list = list
        list.insert(summary, at: list.firstIndex { $0.updatedAt < summary.updatedAt } ?? list.endIndex)
        return list
    }

    /// New Chat's writes: the chat filed, then the thread's place emptied.
    ///
    /// **Never the only copy deleted.** The thread is cleared only once the
    /// chat is filed, and a clear that fails then is owed (`deletionOwed`):
    /// left in place, the chat would come back on screen at the next launch
    /// beside its own filing. Not filed (a locked device, a full disk), the
    /// chat is written as the thread and set aside beside it, for the next
    /// launch to file (`AskThreadStore.recoverSetAside`). Written and not
    /// moved, the thread's place is held (`HeldThread.unfiled`) and nothing is
    /// written over it until it moves. Not written either, the chat waits in
    /// `filingsOwed`, and so does one the place couldn't take because what
    /// holds it won't move. What held the place before New Chat is set aside
    /// first, the same way, and never deleted, unless it is what is owed a
    /// delete (`deletionOwed`): that is deleted.
    private func endingWrites(filing outgoing: [AskThreadEntry<Row>], anew: UUID, listed: UUID?, held tapped: HeldThread?) async {
        // Every way out reads the list again, and the chat comes off the
        // filings under way in the change that puts that read up, filed or
        // not: listed once filed, and off the list when it isn't.
        let settle = { self.filingsUnderWay.removeAll { $0.summary.id == listed } }
        // What holds the place now, not only at the tap: a New Chat before
        // this one may have found its own held thread wouldn't move, and held
        // it again.
        var held = tapped ?? heldThread
        let filing = outgoing.isEmpty ? nil : await archive.fileTheChatOnScreen(outgoing, at: .now, sparing: nil, anew: anew)
        let filed = outgoing.isEmpty || filing != nil
        // Only for a row listed under `anew`, which names no filing. One that
        // names a filing the archive wouldn't write over stands for that one,
        // which is on disk still, beside this.
        if let filing, listed == anew, filing.id != anew { filedElsewhere[anew] = filing }
        // The turns filed beside a thread that couldn't be read are in this
        // filing now, which took their filing's place in the same write.
        // Where it failed, theirs stays, an ordinary filing from here on, so
        // what of the chat was on disk still is; with nothing to file (a
        // domain that keeps no list), it goes with the chat.
        await archive.endProvisional(removing: filed)
        var placeHoldsDeleted = false
        if deletionOwed.thread {
            // What is owed a delete still holds the place: what Delete All
            // Chats couldn't delete, or a chat filed already. It's deleted,
            // never set aside for a later launch to file or held for a later
            // write to.
            deletionOwed.thread = await !thread.clear()
            placeHoldsDeleted = deletionOwed.thread
            held = nil
            heldThread = nil
            if placeHoldsDeleted { watchForProtectedData() }
        }
        if held != nil, await !freeTheThreadsPlace() {
            // Still in the thread's place, and still nowhere else, so the
            // chat can't be written there either.
            heldThread = held
            if !filed {
                logger.error("a chat New Chat ended could not be filed, and waits to be filed while the thread's place is held")
                oweFiling(outgoing)
            }
            watchForProtectedData()
            await loadHistory(settling: settle)
            return
        }
        if filed {
            // Cleared already, or owed, when what is owed a delete held it.
            if held == nil, !placeHoldsDeleted, await !thread.clear() {
                deletionOwed.thread = true
                watchForProtectedData()
            }
            await loadHistory(settling: settle)
            return
        }
        if await thread.save(outgoing) {
            // Written over whatever was owed a delete.
            deletionOwed.thread = false
            if await thread.setAside() {
                await loadHistory(settling: settle)
                return
            }
            logger.error("a chat New Chat ended could not be filed or set aside, and is kept as the thread")
        } else {
            // On disk nowhere: the place is empty, or holds an older save of
            // this chat or what is owed a delete. The chat waits here to be
            // filed.
            logger.error("a chat New Chat ended could not be filed or written, and waits to be filed")
            oweFiling(outgoing)
            // Holding the place would keep what is owed a delete in it, for a
            // later write to set aside.
            if placeHoldsDeleted {
                await loadHistory(settling: settle)
                return
            }
        }
        // Held, so nothing is written over what the place holds of this chat,
        // its copy or an older save of it, until that is set aside.
        heldThread = .unfiled
        watchForProtectedData()
        await loadHistory(settling: settle)
    }

    /// Keep a chat that is on disk nowhere until the archive takes it
    /// (`filingsOwed`), unless the archive has no folder: a store built from a
    /// folder name that isn't one folder keeps nothing, and owing it every
    /// chat would hold each one New Chat ends in memory for the life of the
    /// process.
    private func oweFiling(_ chat: [AskThreadEntry<Row>]) {
        guard archive.folderURL != nil else { return }
        filingsOwed.append(chat)
    }

    /// Delete All Chats' writes. A chat file or an index that won't go needs
    /// nothing more: the archive keeps every chat off the list and tries
    /// again. What the thread store couldn't delete is owed, and tried again
    /// (`retryOwedWrites`).
    private func deletingWrites() async {
        await archive.removeAll()
        filingsOwed = []
        // What wouldn't go is owed by name, so the retry spares a chat a later
        // New Chat sets aside beside it.
        deletionOwed.setAside = await thread.removeEverySetAside()
        deletionOwed.thread = await !thread.clear()
        // Whatever held the place was the reader's to delete: gone, or owed,
        // and never held again. A New Chat before this one may have held it
        // again after the tap.
        heldThread = nil
        deletionOwed.undos = await !removeEveryUndo()
        if !deletionOwed.isEmpty { watchForProtectedData() }
        await loadHistory()
    }

    // MARK: - Deleting

    /// Remove an earlier chat's files, and take it off the list
    /// (`AskConversationStore.deleteThread(_:)`).
    ///
    /// Removed after every write queued before it, and off the list until
    /// then, whatever a read finds: the chat may be one New Chat listed as it
    /// ended (`listTheChatEnded`), and removed ahead of its filing, it would
    /// come back with it.
    func delete(_ summary: AskThreadSummary, for screen: any AskChatScreen<Row>) async {
        if openingChatID == summary.id { openingChatID = nil }
        history.removeAll { $0.id == summary.id }
        filingsUnderWay.removeAll { $0.summary.id == summary.id }
        removalsUnderWay.insert(summary.id)
        await queueWrite(for: screen) { keeper, screen in
            // Read here, once New Chat's writes have said where it was filed.
            await keeper.archive.remove(keeper.filedElsewhere[summary.id]?.id ?? summary.id)
            await keeper.loadHistory { _ = keeper.removalsUnderWay.remove(summary.id) }
            await keeper.tidyUndos(beside: screen)
        }.value
    }

    /// Delete every chat on disk, and say whether each is gone
    /// (`AskConversationStore.deleteSavedChats()`).
    func deleteSavedChats(for screen: any AskChatScreen<Row>) async -> Bool {
        await queueWrite(for: screen) { keeper, _ in
            let filed = await keeper.archive.removeAll()
            let left = await keeper.thread.removeEverySetAside()
            let cleared = await keeper.thread.clear()
            let undone = await keeper.removeEveryUndo()
            return filed && left.isEmpty && cleared && undone
        }.value
    }

    // MARK: - An earlier chat opening

    /// The reader has chosen `summary` to open: `noteRequest()`, and the count
    /// `open` knows the request by.
    func noteRequest(toOpen summary: AskThreadSummary) -> Int {
        noteRequest()
        openingChatID = summary.id
        return chatRequests
    }

    /// What came of an earlier chat opening.
    enum Opening {
        /// The chat on screen stayed there, and what to tell the reader:
        /// `.opened` where the chat chosen is that one, or was joined with it.
        case stayed(AskChatOpenOutcome)
        /// The chat chosen is on screen, with these turns, whose tail the
        /// engine is owed.
        case tookTheScreen([AskThreadEntry<Row>])
    }

    /// Open `summary` on `screen`: the chat there filed, then the screen and
    /// the list, then the disk. `request` is what `noteRequest(toOpen:)`
    /// returned at the tap.
    func open(_ summary: AskThreadSummary, request: Int, on screen: any AskChatScreen<Row>) async -> Opening {
        // Read once the writes before it have run: New Chat's run on the write
        // queue, not the caller's, and may still be about to hold the place
        // for a chat they couldn't file or move (`endingWrites`).
        await persisting?.value
        // New Chat's writes have run too, and filed the chat this row stands
        // for under another id than the row's.
        if let filed = filedElsewhere[summary.id] {
            if openingChatID == summary.id { openingChatID = filed.id }
            return await open(filed, request: request, on: screen)
        }
        // Still the reader's last request: nothing asked for since, and the
        // chat not deleted from the list meanwhile (`openingChatID`).
        func isLive() -> Bool { request == chatRequests && openingChatID == summary.id }
        // Refused, unless the reader has asked for something else since,
        // which then says what came of it: two lines over one list, or one
        // over a sheet New Chat or another chat closed.
        func refusal() -> Opening { .stayed(isLive() ? .refused : .gaveWay) }
        // Chosen again once it is on screen: a second tap on its row, landing
        // after the first opened it. Its filing goes once it is written as
        // the thread, so read now it would look gone.
        if summary.id == openedChatID { return .stayed(isLive() ? .opened : .gaveWay) }
        guard heldThread == nil else { return refusal() }
        let read = await archive.entries(for: summary.id)
        // The reader asked for something else while it read, or deleted it.
        guard isLive() else { return .stayed(.gaveWay) }
        guard case .thread(let onDisk, let dropped) = read, !onDisk.isEmpty else {
            if case .empty = read { await archive.remove(summary.id) }
            // Said over a list that no longer has a chat gone from disk.
            await loadHistory()
            return refusal()
        }
        let settled = screen.settleForAnEarlierChat()
        let outgoing = screen.endedTurns
        if AskThreadSummary.of(onDisk, id: summary.id, fallbackDate: .distantPast)?.isSameChat(as: outgoing) == true {
            rejoin(Filing(id: summary.id, entries: onDisk, dropped: dropped), on: screen)
            return .stayed(.opened)
        }
        // Filed before anything leaves the screen, and awaited: unfiled (a
        // locked device, a full disk), the chat on screen stays there, since
        // opening the other would write over its last copy.
        //
        // **Filed again while it changes under the filing.** The chat stays on
        // screen while the archive writes it, and a thumb, a hand-off, a
        // decline, a yes or an undo tapped then, or what came of one landing, changes
        // a turn the filing has already taken. That change's own save is
        // queued behind the filing and runs once the chat has ended, so it
        // writes nothing (`save(from:)`): lost from the filing, the chat would
        // read back with no thumb, or offer its card again. So the chat is
        // filed until what the reader marked on it is as filed, each filing
        // replacing the one before it as the same chat's. No turn can join or
        // leave meanwhile: a question asked waits for this change, and Try
        // Again waits for it too (`AskConversationStore.retry(_:)`). Compared
        // by those marks alone, not as whole entries, which compare the host's
        // rows: one holding a NaN is unequal to itself, so whether two
        // readings agreed, and the loop ended, would rest on their sharing the
        // arrays' storage.
        //
        // The last filing is listed as the chosen chat goes on screen, below.
        var filing: AskThreadSummary?
        if !outgoing.isEmpty {
            // Off the list from its first filing until the open ends here.
            defer { filingOfTheChatOnScreen = nil }
            var toFile = outgoing
            var marked = outgoing.map(ReadersMarks.init)
            let ends = threadEnds
            // Given way, with the chat still on screen, as when its chat was
            // deleted: the turn this stopped is saved, as Stop saves one,
            // since its own task returned without a save.
            func giveWay() -> Opening {
                if settled, threadEnds == ends { save(from: screen) }
                return .stayed(.gaveWay)
            }
            while true {
                // Turns filed beside a thread that couldn't be read, and read
                // since, are in this filing, which takes their filing's place.
                // Given way to before the write, it files nothing: what took
                // its place files the chat itself, or, for its chat deleted,
                // leaves the chat on screen as it was, kept nowhere else yet.
                let attempt: FilingAttempt = await queueWrite(for: screen) { [toFile] keeper, _ in
                    guard request == keeper.chatRequests, keeper.openingChatID == summary.id else { return .gaveWay }
                    let filed = await keeper.archive.fileTheChatOnScreen(
                        toFile, at: .now, sparing: summary.id, anew: UUID()
                    )
                    return filed.map(FilingAttempt.filed) ?? .refused
                }.value
                switch attempt {
                case .gaveWay:
                    return giveWay()
                case .refused:
                    // Refused again after a filing that took, the chat is in
                    // two places, on screen and in that filing, until it is
                    // filed next, which replaces that filing.
                    logger.error("""
                        the chat on screen could not be filed\(filing == nil ? "" : " again", privacy: .public), \
                        so an earlier chat did not open
                        """)
                    // The chat stays, with the turn this stopped: saved as Stop
                    // saves one, since its own task returned without a save.
                    if settled { save(from: screen) }
                    return refusal()
                case .filed(let filed):
                    filing = filed
                }
                // Filed, and still the reader's last request: anything asked
                // for meanwhile files this chat again, which replaces this
                // filing. Its chat deleted as the archive wrote, the filing
                // stays, listed beside the chat on screen until New Chat
                // files that chat over it.
                guard isLive() else { return giveWay() }
                // Off the list while the open goes on, and only then: what
                // took its place may list the chat under this filing's id,
                // as New Chat lists the chat it ends (`listTheChatEnded`).
                // A read that landed as the write did lists it already.
                filingOfTheChatOnScreen = filing?.id
                history.removeAll { $0.id == filing?.id }
                let onScreen = screen.endedTurns
                let marks = onScreen.map(ReadersMarks.init)
                if marks == marked { break }
                toFile = onScreen
                marked = marks
            }
        }

        // With what came of a proposal whose perform returned after the chat
        // was filed, where the filing doesn't hold it yet. Here, past the last
        // wait: a perform that returns during the filing above finds no turn
        // on screen to settle, and leaves its outcome to this.
        let entries = withLateOutcomes(onDisk)
        screen.show(entries)
        threadEnds &+= 1
        // Filed with the chat just now, if any: that filing is the reader's.
        // A backstop for one still provisional with nothing on screen to file,
        // which nothing reaches now that Try Again waits for the open: it is
        // an ordinary one from here on, as its turns are on screen no more
        // (`endProvisional`, below).
        heldTurnsFiling = nil
        openedChatID = summary.id
        // **The list changes with the screen**, to what `loadHistory()` reads
        // once the writes below land: the chat opened off it, and the one it
        // replaced on it, in its place by date, newest first as the archive
        // lists them. Left to that read, the chat just filed would be on
        // neither the screen nor the list until then, and the pane beside the
        // fold would draw the chosen chat alone in its top row, then both
        // chats in their places (`AskChatsPaneRows`). New Chat lists the chat
        // it ends the same way (`listTheChatEnded`).
        let listed = history.filter { $0.id != summary.id && $0.id != filing?.id }
        history = filing.map { Self.inserting($0, into: listed) } ?? listed
        forgetFeedbackAttachments()

        // Written, then taken off the list: interrupted between, a chat is in
        // two places rather than none, and filing it again replaces the
        // earlier filing (`AskThreadArchive.archive`). Its filing stays when
        // it couldn't be written, and when some of its turns didn't decode,
        // since the filing is then their only copy; the list leaves it out
        // while the chat is on screen. Queued before a question waiting on
        // this change is asked, so its turn is saved after the chat it joins,
        // not under it.
        queueWrite(for: screen) { keeper, _ in
            await keeper.archive.endProvisional(removing: false)
            if await keeper.writeThread(entries), dropped == 0 {
                await keeper.archive.remove(summary.id)
            }
            await keeper.loadHistory()
        }
        queueTidying(for: screen)
        return .tookTheScreen(entries)
    }

    /// What the reader can still change on a chat that an earlier chat
    /// opening is filing (`open`): each ended turn's verdict, and what its
    /// card says came of its proposal.
    private struct ReadersMarks: Equatable {
        let id: UUID
        let feedback: AskFeedback.Sentiment?
        let proposal: AskProposalState?

        init(_ turn: AskThreadEntry<Row>) {
            id = turn.id
            feedback = turn.feedback
            proposal = turn.proposalState
        }
    }

    /// What came of one filing of the chat on screen as an earlier chat
    /// opens (`open`).
    private enum FilingAttempt: Sendable {
        /// Given way to before the write, which filed nothing.
        case gaveWay
        /// Refused by the archive: a locked device, a full disk.
        case refused
        /// Filed, as the archive lists it.
        case filed(AskThreadSummary)
    }

    /// Open the filing of the chat on screen: a chat in two places that the
    /// read of the thread didn't join (`filingOfTheChat`, `takeIn`), its
    /// filing unreadable then, say, or one a write interrupted between filing
    /// the chat and taking it off the screen left.
    ///
    /// **The screen's turns stay**, but for a failure Try Again replaced.
    /// Filed beside the filing and replaced by it, the chat would lose every
    /// turn asked since the filing was made. So the turns only the filing
    /// holds join the screen's, a turn both hold keeps the outcome and
    /// verdict only the filing's had, and every turn is in the order asked
    /// (`AskThreadEntry.merging`), that is written as the thread, and the
    /// filing then comes off the list as an opened chat's does, kept on disk
    /// where it couldn't be written or some of its turns didn't decode. The
    /// chat goes on: the engine keeps its conversation, and the composer and
    /// the feedback attachments stay.
    private func rejoin(_ filing: Filing, on screen: any AskChatScreen<Row>) {
        let onScreen = screen.endedTurns
        let merged = withLateOutcomes(AskThreadEntry.merging(filing.entries, into: onScreen))
        if merged != onScreen { screen.join(merged) }
        openedChatID = filing.id
        queueWrite(for: screen) { keeper, _ in
            if await keeper.writeThread(merged), filing.dropped == 0 {
                await keeper.archive.remove(filing.id)
            }
            await keeper.loadHistory()
        }
    }

    // MARK: - The list

    /// Read the list again, and `settle` in the change that puts up what was
    /// read: what kept the list from waiting on a write, a filing New Chat
    /// listed ahead or a deletion, once that write has landed. Settled before
    /// the read, it would leave a read already under way, of the disk before
    /// the write, to put up a list without it.
    func loadHistory(settling settle: () -> Void = {}) async {
        guard keepsChats else { return settle() }
        // The earlier chat on screen is `openedChatID`.
        let summaries = await archive.summaries()
        settle()
        let removed = removalsUnderWay.union(removalsUnderWay.compactMap { filedElsewhere[$0]?.id })
        history = withFilingsUnderWay(summaries.filter {
            $0.id != openedChatID && $0.id != heldTurnsFiling && $0.id != filingOfTheChatOnScreen
                && !removed.contains($0.id)
        })
    }

    // MARK: - Feedback attachments

    /// Every feedback attachment kept, newest first.
    func attachmentURLs() async -> [URL] {
        await feedbackAttachments.urls()
    }

    /// Keep the feedback attachment `record` returns for a verdict, if any,
    /// after every verdict and removal before it. `record` is the engine's: it
    /// logs the verdict whether it returns an attachment or not.
    func keepAttachment(of sentiment: AskFeedback.Sentiment, from record: @escaping @MainActor () async -> Data?) {
        // Last launch's go first, ahead of this verdict's in the queue.
        forgetLastLaunchsAttachments()
        let previous = feedbackTask
        feedbackTask = Task { [weak self, feedbackAttachments] in
            // In order: two quick taps are two lines in the log, oldest first.
            await previous?.value
            guard let data = await record() else { return }
            guard await feedbackAttachments.save(data, sentiment: sentiment) != nil else { return }
            self?.feedbackRevision += 1
        }
    }

    /// A transcript of a chat no longer on screen has no business outliving
    /// it. After any verdict still on its way, so a thumb tapped a moment
    /// before is removed rather than written afterwards.
    private func forgetFeedbackAttachments() {
        let pendingVerdict = feedbackTask
        feedbackTask = Task { [weak self, feedbackAttachments] in
            await pendingVerdict?.value
            let owed = self?.deletionOwed.attachments ?? []
            let left = await feedbackAttachments.removeEvery(also: owed)
            guard let self else { return }
            self.feedbackRevision += 1
            // A transcript still on the device is tried again, by name. Those
            // owed before were tried too, and only the ones that went leave
            // the debt: a retry may have paid some off meanwhile.
            self.deletionOwed.attachments.subtract(owed.subtracting(left))
            self.deletionOwed.attachments.formUnion(left)
            if !left.isEmpty { self.watchForProtectedData() }
        }
    }

    /// A `.perLaunch` chat ends with its process, and the attachments it left
    /// go with it: a transcript of a whole session would otherwise stay on
    /// the device, and shareable from the settings card, after the chat it
    /// describes is gone. Once, at the first of a launch's read (`restore`)
    /// and a verdict, and queued ahead of that verdict's save.
    private func forgetLastLaunchsAttachments() {
        guard !keepsChats, !forgotLastLaunchsAttachments else { return }
        forgotLastLaunchsAttachments = true
        forgetFeedbackAttachments()
    }

    // MARK: - Undo values

    /// `state`, which says that a change was made, with an undo value too heavy
    /// for its turn in a file of its own, on disk by the time anything says so.
    ///
    /// **Left in the turn where the file can't be written**, on a full disk or a
    /// locked device: the change is made by now, and a card that said it can't
    /// be undone would be the disk's fault and not the reader's. The turn takes
    /// it to disk with the word that the change was made, whenever the disk next
    /// takes a chat, so neither is there without the other.
    func keepingItsUndoApart(_ state: AskProposalState) async -> AskProposalState {
        guard keepsItsUndoApart(state), let value = state.undo?.value else { return state }
        let id = UUID()
        undosInUse.insert(id)
        if await undoFiles.keep(value, as: id) { return state.keepingItsUndo(in: id) }
        undosInUse.remove(id)
        return state
    }

    /// Whether `state` has an undo value too heavy for its turn, in a chat that
    /// is kept.
    func keepsItsUndoApart(_ state: AskProposalState) -> Bool {
        keepsChats && (state.undo?.value?.count ?? 0) > AskUndoFiles.maxBytesInAChat
    }

    /// The change an undo is out for, as the host is handed it.
    enum UndoneChange: Sendable {
        case change(AskPerformed?)
        /// Its undo value was in a file that has gone.
        case gone
        /// It is in one that can't be read now.
        case unreadable
    }

    /// The change `state` is an undo of, its value read from its file where it
    /// has one.
    func change(undoneBy state: AskProposalState) async -> UndoneChange {
        guard let id = state.undo?.kept else { return .change(state.performed) }
        switch await undoFiles.value(of: id) {
        case .value(let value):
            var state = state
            state.undo?.value = value
            return .change(state.performed)
        case .gone: return .gone
        case .unreadable: return .unreadable
        }
    }

    /// An undo has been asked for, and its value stays until it is done with.
    func useUndo(of state: AskProposalState) {
        if let id = state.undo?.kept { undosInUse.insert(id) }
    }

    /// What came of `asked` is on its turn, or wherever that is now, and the
    /// chats answer for its undo value from here on: one that was used, or
    /// whose chat was deleted meanwhile, goes.
    func doneWithUndo(of asked: AskProposalState, into came: AskProposalState, for screen: any AskChatScreen<Row>) {
        let ids = Set([asked.undo?.kept, came.undo?.kept].compactMap(\.self))
        guard !ids.isEmpty else { return }
        undosInUse.subtract(ids)
        queueTidying(for: screen)
    }

    private func queueTidying(for screen: any AskChatScreen<Row>) {
        guard keepsChats else { return }
        queueWrite(for: screen) { await $0.tidyUndos(beside: $1) }
    }

    /// Remove the undo values that no chat has any more (`AskUndoFiles`). In
    /// the write queue, so no chat is between two files while they are read:
    /// after each change that can leave one behind, and at a launch, for what a
    /// quit left.
    ///
    /// Not while another store is alive over the same thread, the misuse the
    /// store's "One per app" warns of: the last save wins, so a chat on its
    /// screen can be on disk nowhere.
    private func tidyUndos(beside screen: any AskChatScreen<Row>) async {
        guard keepsChats, let censusPlace, storeCensus.withLock({ $0.isAlone(over: censusPlace) }) else { return }
        // Listed before anything here is asked whether it holds one: a value
        // written since isn't on the list.
        let names = await undoFiles.names()
        let inMemory = ([screen.endedTurns] + filingsUnderWay.map(\.entries) + filingsOwed).joined()
        let held = undosInUse.union(inMemory.compactMap { $0.proposalState?.undo?.kept })
        var values = (names ?? []).subtracting(held).reduce(into: [UUID: Set<UUID>]()) { $0[$1] = [] }
        // One whose turn has yet to be written with it stays while a chat has
        // that turn (`lateProposalOutcomes`).
        for (turn, late) in lateProposalOutcomes {
            if let id = late.undo?.kept { values[id]?.insert(turn) }
        }
        let isSettled = await undoFiles.removeUnnamed(values)
        deletionOwed.undos = names == nil || !isSettled
        if deletionOwed.undos { watchForProtectedData() }
    }

    /// Remove every undo value but those in use, as Delete All Chats does, and
    /// say whether they are gone.
    private func removeEveryUndo() async -> Bool {
        guard let names = await undoFiles.names() else { return false }
        return await undoFiles.remove(names.subtracting(undosInUse))
    }

    // MARK: - Protected data

    /// Listen for protected data coming back while a thread waits on it, or
    /// is being read: on the iOS family, complete file protection refuses
    /// every read and write of the thread while the device is locked.
    /// Elsewhere the store's `refresh()` alone tries again.
    private func watchForProtectedData() {
        #if os(iOS) || os(visionOS)
        guard protectedDataObservation == nil else { return }
        protectedDataObservation = NotificationCenter.default.addObserver(
            of: UIApplication.self, for: .protectedDataDidBecomeAvailable
        ) { [weak self] _ in
            self?.protectedDataReturned()
        }
        #endif
    }

    /// Stop listening where nothing waits on the disk any more.
    func stopWatchingIfNothingWaits() {
        if heldThread == nil, !writesAreOwed { stopWatchingForProtectedData() }
    }

    private func stopWatchingForProtectedData() {
        #if os(iOS) || os(visionOS)
        guard let protectedDataObservation else { return }
        NotificationCenter.default.removeObserver(protectedDataObservation)
        self.protectedDataObservation = nil
        #endif
    }
}

/// The stores alive in the process, by the thread each keeps. A second one
/// over the same thread is the misuse the store's "One per app" warns of,
/// which its keeper's `init` logs once for that thread. At file scope, since a
/// generic type can't have a stored static.
nonisolated private let storeCensus = Mutex(AskStoreCensus())

/// Who counts the stores alive over each thread, so the second over one is
/// reported, once for that thread.
///
/// A fault in the log and no more: two stores lose a chat only once both have
/// written, and a host that builds one per window still works, so trapping
/// would take down an app that a log line can point at its mistake.
nonisolated struct AskStoreCensus: Sendable {
    private(set) var alive: [String: Int] = [:]
    private var reported: Set<String> = []

    /// A store over the thread at `place` was built. True only the first
    /// time a second one is alive over it.
    mutating func arrive(_ place: String) -> Bool {
        let count = alive[place, default: 0] + 1
        alive[place] = count
        guard count > 1 else { return false }
        return reported.insert(place).inserted
    }

    /// Whether no more than one store is alive over the thread at `place`.
    func isAlone(over place: String) -> Bool { alive[place, default: 0] <= 1 }

    /// A store over the thread at `place` was let go.
    mutating func leave(_ place: String) {
        let count = alive[place, default: 0] - 1
        alive[place] = count > 0 ? count : nil
    }
}

#endif
