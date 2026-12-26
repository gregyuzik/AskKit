#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Foundation
import Synchronization
import Testing

@testable import AskUI

/// A chat left and opened again in one session, whose turns are the turns they
/// were (`AskThreadEntry.id`): what the store and the screen know them by still
/// finds them, and what was kept for the chat's last time on screen doesn't
/// hold for this one.
@Suite(.hangBackstop) @MainActor struct AskReopenedChatTests {
    private typealias Store = AskConversationStore<UIDomain>

    private func store(
        in folder: (folder: URL, thread: URL, archive: URL), domain: UIDomain = UIDomain(), asker: ScriptedAsker? = nil
    ) -> (Store, HeldFiles) {
        var domain = domain
        domain.persistenceMode = .thread
        let files = HeldFiles(thread: folder.thread, archive: folder.archive)
        return (makeStore(domain: domain, asker: asker ?? answeringAsker(), files: files), files)
    }

    private func ask(_ question: String, of store: Store) async {
        store.ask(question)
        await settle(store)
        await store.flushPersistence()
    }

    /// The earlier chat that opened with `question`, opened.
    private func open(_ question: String, in store: Store) async throws {
        await store.openThread(try #require(store.history.first { $0.title == question }))
        await store.flushPersistence()
        #expect(store.turns.first?.question == question)
    }

    @Test func aChatOpenedAgainHasTheTurnsItHadAndIsAnotherShowing() async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let (store, files) = store(in: folder)
        await ask("Which records do I own?", of: store)
        let showing = store.showing
        await ask("Any on vinyl?", of: store)
        #expect(store.showing == showing, "a question asked is the same showing")
        let ids = store.turns.map(\.id)
        let shown = try #require(store.lastShownTurn)
        // A row the reader opened under the last answer, and its ending.
        let expanded: Set<AskShownTurn> = [shown]
        let rows = Set(store.pairedTurns.map(\.shown))
        #expect(store.stillShows(shown))
        #expect(store.lastTerminalTurn == ids.last)

        store.startOver()
        await ask("Anything from 1969?", of: store)
        let other = store.turns.map(\.id)
        #expect(Set(other).isDisjoint(with: ids))

        for _ in 0..<2 {
            try await open("Which records do I own?", in: store)
            #expect(store.turns.map(\.id) == ids)
            #expect(store.lastTurnID == ids.last)
            // The follow takes it for an arrival, and its rows are closed.
            #expect(store.lastShownTurn != shown)
            #expect(!expanded.contains(store.shown(try #require(ids.last))))
            #expect(rows.isDisjoint(with: store.pairedTurns.map(\.shown)), "the thread's rows are new ones")
            // Nothing ends as it opens, so nothing is announced and no piece
            // or word of it is drawn in, and a line still waiting on its beat
            // as the chat was left isn't spoken over it.
            #expect(!store.stillShows(shown))
            #expect(store.lastTerminalTurn == nil)
            #expect(store.lastTerminalTurnEndedAt == nil)
            #expect(store.turns.allSatisfy { $0.chunks.isEmpty })
            #expect(!store.isRevealing(at: 0))

            try await open("Anything from 1969?", in: store)
            #expect(store.turns.map(\.id) == other)
        }
        #expect(await files.archiveOnDisk.summaries().map(\.turnCount) == [2])
        #expect(await files.threadOnDisk.load().entries.map(\.id) == other)
    }

    /// A question asked on a chat opened again joins it, and a second launch
    /// reads the same turns.
    @Test func aChatOpenedAgainGoesOnAndReadsBackAtTheNextLaunch() async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let (store, _) = store(in: folder)
        await ask("Which records do I own?", of: store)
        store.startOver()
        await store.flushPersistence()
        try await open("Which records do I own?", in: store)
        await ask("Any on vinyl?", of: store)
        let ids = store.turns.map(\.id)
        #expect(ids.count == 2)
        #expect(store.lastTerminalTurn == ids.last)

        let (relaunched, files) = self.store(in: folder)
        await relaunched.restoreIfNeeded()
        await relaunched.flushPersistence()
        #expect(relaunched.turns.map(\.id) == ids)
        #expect(relaunched.lastTerminalTurn == nil)
        #expect(await files.archiveOnDisk.summaries().isEmpty)
    }

    /// The app says what came of a yes once its chat has been left and opened
    /// again: on the card, and in the chat's filing, which the disk kept with
    /// the yes in it when it refused the chat as the thread. By the turn's id
    /// alone, the chat would read as one that never left, and that filing
    /// would never be told.
    @Test func whatCameOfAYesReachesTheFilingOfAChatOpenedAgain() async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let domain = UIDomain()
        domain.performed.parks.withLock { $0 = true }
        let (store, files) = store(
            in: folder, domain: domain,
            asker: ScriptedAsker(.init(events: [.tier(.privateCloud), .answer(AskAnswer(
                text: "It is on your shelf.", proposal: AskProposal(title: "Mark it as lent", actionLabel: "Mark as lent")
            ))]))
        )
        await ask("Can I lend The Peregrine?", of: store)
        store.confirmProposal(try #require(store.turns.last))
        await domain.performed.isParked()
        store.startOver()
        await store.flushPersistence()

        files.refuse(.save)
        try await open("Can I lend The Peregrine?", in: store)
        let turn = try #require(store.turns.last)
        #expect(turn.isPerformingProposal && turn.proposalOutcome == .performing)
        domain.performed.release()
        await store.flushProposal()
        #expect(store.turns.last?.proposalOutcome == .confirmed("Marked The Peregrine as lent."))
        #expect(store.turns.last?.isPerformingProposal == false)
        let filing = try #require(await files.archiveOnDisk.summaries().first)
        #expect(await files.archiveOnDisk.entries(for: filing.id).entries.map(\.proposalOutcome)
            == [.confirmed("Marked The Peregrine as lent.")])
    }

    // MARK: - Copies an earlier build wrote

    /// `file` as an earlier build would have saved it: with no turn's id.
    private func withoutIDs(_ file: URL) throws {
        let turns = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
        #expect(turns.allSatisfy { $0["id"] != nil })
        try JSONSerialization.data(withJSONObject: turns.map { $0.filter { $0.key != "id" } }).write(to: file)
    }

    /// A chat in two places, its filing behind the thread, as a New Chat that
    /// couldn't clear the thread leaves it, with neither copy's turns, one's,
    /// or both's saved with their ids: a launch joins them, and the chat is on
    /// screen once, each turn once, and off the list.
    @Test(arguments: [false, true], [false, true])
    func aLaunchJoinsACopyWithIDsAndOneWithout(threadHasIDs: Bool, filingHasIDs: Bool) async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let (asked, before) = store(in: folder)
        for question in ["Which records do I own?", "Any on vinyl?", "And the oldest?"] { await ask(question, of: asked) }
        let chat = asked.turns.map(\.entry)
        let filing = try #require(await before.archiveOnDisk.archive(Array(chat.prefix(2))))
        if !threadHasIDs { try withoutIDs(folder.thread) }
        if !filingHasIDs {
            try withoutIDs(folder.archive.appending(path: "\(filing.id.uuidString).json"))
            // And the list, which an earlier build writes without them too.
            let index = folder.archive.appending(path: "index.json")
            var list = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [String: Any])
            let threads = try #require(list["threads"] as? [[String: Any]])
            list["threads"] = threads.map { $0.filter { !["firstTurn", "lastTurn"].contains($0.key) } }
            try JSONSerialization.data(withJSONObject: list).write(to: index)
        }

        let (store, files) = store(in: folder)
        await store.restoreIfNeeded()
        await store.flushPersistence()
        #expect(store.turns.map(\.question) == chat.map(\.question))
        #expect(Set(store.turns.map(\.id)).count == 3)
        #expect((store.turns.map(\.id) == chat.map(\.id)) == threadHasIDs)
        #expect(store.history.isEmpty)
        #expect(await files.archiveOnDisk.summaries().isEmpty)
        #expect(await files.threadOnDisk.load().entries.map(\.id) == store.turns.map(\.id))

        // Left and opened again, it is still one chat.
        store.startOver()
        await store.flushPersistence()
        #expect(await files.archiveOnDisk.summaries().map(\.turnCount) == [3])
    }

    /// The filing of the chat on screen, one an earlier build saved again
    /// without the ids, opened: it joins the chat there, whose own turns stay.
    @Test func aFilingWithNoIDsJoinsTheChatOnScreen() async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let (store, files) = store(in: folder)
        await ask("Which records do I own?", of: store)
        await ask("Any on vinyl?", of: store)
        let shown = store.lastShownTurn
        let ids = store.turns.map(\.id)
        let filing = try #require(await files.archiveOnDisk.archive(store.turns.map(\.entry)))
        let file = folder.archive.appending(path: "\(filing.id.uuidString).json")
        try withoutIDs(file)
        // Holding a verdict the screen's copy hasn't, so there is something to
        // join.
        var turns = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
        turns[0]["feedback"] = "positive"
        try JSONSerialization.data(withJSONObject: turns).write(to: file)

        await store.loadHistory()
        await store.openThread(filing)
        await store.flushPersistence()
        #expect(store.turns.map(\.id) == ids)
        #expect(store.turns.map(\.feedback) == [.positive, nil])
        #expect(store.lastShownTurn == shown, "the chat on screen went on")
        #expect(await files.archiveOnDisk.summaries().isEmpty)
        #expect(await files.threadOnDisk.load().entries.map(\.id) == ids)
    }
}

#endif
