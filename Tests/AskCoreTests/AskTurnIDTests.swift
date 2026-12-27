import Foundation
import Testing

@testable import AskCore

/// The id a saved turn is known by, across every build that may have written a
/// copy of its chat.
///
/// Installs hold chats written before turns were saved with their ids, a chat
/// can be on disk twice, and either copy can be one an earlier build wrote or
/// wrote again without the ids. Whichever they are, no turn may be lost or
/// doubled. The files here are `AskOnDiskFormatFixtures.thread`, as a build
/// before the ids wrote it, and the same with the ids put in, never what this
/// build's encoder makes.
@Suite(.hangBackstop) struct AskTurnIDTests {
    typealias Entry = AskThreadEntry<FakeRow>

    /// Which build wrote a copy of the chat.
    nonisolated enum Build: CaseIterable, Sendable {
        /// One before the ids, or an earlier one that wrote the copy again.
        case earlier
        /// This one: every turn has the id it was asked with.
        case current
    }

    /// Every pair of builds two copies of one chat can come from.
    nonisolated static let pairs: [(Build, Build)] = Build.allCases.flatMap { one in Build.allCases.map { (one, $0) } }

    // MARK: - The files

    /// The JSON objects of the fixture's turns, with `ids` put in where given.
    private func turns(ids: [Any] = []) throws -> [[String: Any]] {
        try AskOnDiskFormatFixtures.turns(of: AskOnDiskFormatFixtures.thread, ids: ids)
    }

    /// The same, as `build` wrote them.
    private func turns(by build: Build) throws -> [[String: Any]] {
        try turns(ids: build == .current ? AskOnDiskFormatFixtures.threadIDs : [])
    }

    /// The fixture's thread as `build` wrote it, or the `kept` turns of it.
    private func file(by build: Build, keeping kept: [Int] = [0, 1, 2]) throws -> Data {
        let turns = try turns(by: build)
        return try JSONSerialization.data(withJSONObject: kept.map { turns[$0] })
    }

    private func read(_ data: Data) throws -> [Entry] {
        let (entries, dropped, droppedRows) = try AskThreadStore<FakeRow>.decodeEntries(from: data)
        #expect(dropped == 0 && droppedRows == 0)
        return entries
    }

    private func entries(by build: Build, keeping kept: [Int] = [0, 1, 2]) throws -> [Entry] {
        try read(file(by: build, keeping: kept))
    }

    /// What `entries` hold besides their ids, as JSON of one form.
    private func withoutIDs(_ entries: [Entry]) throws -> String {
        try withoutIDs(JSONEncoder().encode(entries))
    }

    private func withoutIDs(_ data: Data) throws -> String {
        let turns = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        return try canonical(turns.map { $0.filter { $0.key != "id" } })
    }

    private func canonical(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
        return try #require(String(bytes: data, encoding: .utf8))
    }

    /// A folder laid out as an app's: the thread, and the earlier chats in
    /// `threads/`.
    private struct Folder {
        let url: URL
        var thread: URL { url.appending(path: "ask-thread.json") }
        var threads: URL { url.appending(path: "threads", directoryHint: .isDirectory) }
        var setAside: URL { url.appending(path: "ask-thread-unreadable-\(UUID().uuidString).json") }

        init() throws {
            url = FileManager.default.temporaryDirectory
                .appending(path: "askkit-turn-ids-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: threads, withIntermediateDirectories: true)
        }

        var store: AskThreadStore<FakeRow> { AskThreadStore(appDirectory: "unused", url: thread) }
        var archive: AskThreadArchive<FakeRow> { AskThreadArchive(appDirectory: "unused", directory: threads) }
        func remove() { try? FileManager.default.removeItem(at: url) }
    }

    /// File `kept` turns of the chat in `folder` as `build` did, with the index
    /// it wrote, and say under which id.
    private func fileChat(by build: Build, keeping kept: [Int], in folder: Folder) throws -> UUID {
        let id = UUID()
        try file(by: build, keeping: kept).write(to: folder.threads.appending(path: "\(id.uuidString).json"))
        let turns = try turns()
        var summary: [String: Any] = [
            "id": id.uuidString, "title": turns[kept[0]]["question"] as Any, "startedAt": turns[kept[0]]["askedAt"] as Any,
            "updatedAt": turns[kept[kept.count - 1]]["askedAt"] as Any, "turnCount": kept.count
        ]
        if build == .current {
            summary["firstTurn"] = AskOnDiskFormatFixtures.threadIDs[kept[0]]
            summary["lastTurn"] = AskOnDiskFormatFixtures.threadIDs[kept[kept.count - 1]]
        }
        try JSONSerialization.data(withJSONObject: ["threads": [summary], "deleted": []])
            .write(to: folder.threads.appending(path: "index.json"))
        return id
    }

    // MARK: - The form on disk

    /// A turn's id is one key beside what a build before it writes, in a
    /// thread, a filing and a set-aside file alike, so that build reads all it
    /// wrote itself.
    @Test func aTurnIsWrittenWithItsIDAndOtherwiseAsAnEarlierBuildWritesIt() throws {
        let written = try JSONEncoder().encode(entries(by: .current))
        #expect(try canonical(JSONSerialization.jsonObject(with: written)) == canonical(turns(ids: AskOnDiskFormatFixtures.threadIDs)))
        #expect(try withoutIDs(written) == canonical(turns()))
    }

    /// The other half of that: a key a build has no name for costs it nothing,
    /// in a turn or in the list of filings.
    @Test func aKeyABuildDoesNotKnowCostsNothing() throws {
        let later = try turns().map { $0.merging(["aLaterBuildsKey": ["a": 1]]) { $1 } }
        #expect(try read(JSONSerialization.data(withJSONObject: later)) == entries(by: .earlier))

        let fixture = Data(AskOnDiskFormatFixtures.index.utf8)
        var index = try #require(JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        let threads = try #require(index["threads"] as? [[String: Any]])
        index["threads"] = threads.map { $0.merging(["aLaterBuildsKey": "x"]) { $1 } }
        let read = try JSONDecoder().decode(AskThreadIndex.self, from: JSONSerialization.data(withJSONObject: index))
        #expect(try read == JSONDecoder().decode(AskThreadIndex.self, from: fixture))
    }

    /// The list of filings names the turns a chat opened with and ended on,
    /// and one with a damaged id is still a list.
    @Test func theListOfFilingsNamesAChatsFirstAndLastTurns() throws {
        let summary = try #require(AskThreadSummary.of(entries(by: .current), id: UUID(), fallbackDate: .now))
        let data = try JSONEncoder().encode(AskThreadIndex(threads: [summary]))
        #expect(try JSONDecoder().decode(AskThreadIndex.self, from: data).threads == [summary])
        var index = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var threads = try #require(index["threads"] as? [[String: Any]])
        #expect(threads[0]["firstTurn"] as? String == AskOnDiskFormatFixtures.threadIDs[0])
        #expect(threads[0]["lastTurn"] as? String == AskOnDiskFormatFixtures.threadIDs[2])

        threads[0]["firstTurn"] = 12
        threads[0]["lastTurn"] = "not an id"
        index["threads"] = threads
        let damaged = try JSONDecoder().decode(AskThreadIndex.self, from: JSONSerialization.data(withJSONObject: index))
        #expect(damaged.threads.map(\.title) == [summary.title])
        #expect(try damaged.threads.first?.isSameChat(as: entries(by: .current)) == true)
    }

    /// The id of a turn saved with none is the one its question and date give,
    /// or its question and words with no date: the same in every build.
    @Test func aTurnSavedWithNoIDIsGivenTheSameOneAtEveryRead() throws {
        let read = try entries(by: .earlier)
        #expect(read.map(\.id.uuidString) == AskOnDiskFormatFixtures.threadDerivedIDs)
        // As an app of the host's decodes it, a widget say, and as one makes it.
        let decoded = try JSONDecoder().decode([Entry].self, from: file(by: .earlier))
        #expect(decoded.map(\.id) == read.map(\.id))
        #expect(Entry(question: read[1].question, text: "", answer: nil, askedAt: read[1].askedAt).id == read[1].id)

        let older = try self.read(Data(AskOnDiskFormatFixtures.olderThread.utf8))
        #expect(older.map(\.id.uuidString) == AskOnDiskFormatFixtures.olderThreadDerivedIDs)
    }

    // MARK: - Files an earlier build wrote

    @Test func aThreadAnEarlierBuildSavedReadsBackWhole() async throws {
        let folder = try Folder()
        defer { folder.remove() }
        try file(by: .earlier).write(to: folder.thread)
        guard case .thread(let read, dropped: 0) = await folder.store.load() else {
            Issue.record("the thread reads back whole")
            return
        }
        #expect(try withoutIDs(read) == canonical(turns()))
        // Saved again, it keeps the ids it was read with.
        #expect(await folder.store.save(read))
        #expect(await folder.store.load().entries == read)
    }

    @Test func aChatAnEarlierBuildFiledReadsBackWhole() async throws {
        let folder = try Folder()
        defer { folder.remove() }
        let id = try fileChat(by: .earlier, keeping: [0, 1, 2], in: folder)
        let archive = folder.archive
        #expect(await archive.summaries().map(\.id) == [id])
        guard case .thread(let read, dropped: 0) = await archive.entries(for: id) else {
            Issue.record("the filing reads back whole")
            return
        }
        #expect(try withoutIDs(read) == canonical(turns()))
    }

    @Test func aThreadAnEarlierBuildSetAsideIsFiledWhole() async throws {
        let folder = try Folder()
        defer { folder.remove() }
        try file(by: .earlier).write(to: folder.setAside)
        let archive = folder.archive
        #expect(await folder.store.recoverSetAside(into: archive) == 1)
        let listed = await archive.summaries()
        #expect(listed.count == 1)
        guard case .thread(let read, dropped: 0) = await archive.entries(for: try #require(listed.first).id) else {
            Issue.record("the filing reads back whole")
            return
        }
        #expect(try withoutIDs(read) == canonical(turns()))
    }

    // MARK: - Two copies of one chat

    /// Joined whichever is the base, two copies hold each turn once, under the
    /// base's ids.
    @Test(arguments: pairs)
    func twoCopiesOfAChatJoinWithNoTurnDoubled(_ base: Build, _ extra: Build) throws {
        let whole = try canonical(turns())
        #expect(try withoutIDs(Entry.merging(entries(by: extra), into: entries(by: base))) == whole)
        #expect(try Entry.merging(entries(by: extra), into: entries(by: base)).map(\.id) == entries(by: base).map(\.id))
        // Each holding a turn the other lacks.
        let joined = try Entry.merging(entries(by: extra, keeping: [0, 1]), into: entries(by: base, keeping: [0, 2]))
        #expect(try withoutIDs(joined) == whole)
        #expect(Set(joined.map(\.id)).count == 3)
        // And what only one of them settled reaches the other's.
        var unsettled = try turns(by: base)
        for key in ["proposalOutcome", "feedback"] { unsettled[0][key] = nil }
        let behind = try read(JSONSerialization.data(withJSONObject: unsettled))
        #expect(try withoutIDs(Entry.merging(entries(by: extra), into: behind)) == whole)
    }

    /// A chat filed again takes its own filing's place, and a thread set aside
    /// goes into it, whichever builds wrote the two.
    @Test(arguments: pairs)
    func aChatFiledAgainIsOneChat(_ filing: Build, _ thread: Build) async throws {
        let folder = try Folder()
        defer { folder.remove() }
        let id = try fileChat(by: filing, keeping: [0, 1], in: folder)
        let archive = folder.archive
        #expect(try await archive.archive(entries(by: thread))?.id == id)
        #expect(await archive.summaries().map(\.turnCount) == [3])

        // Set aside, with a turn the filing lacks and without one it holds.
        let other = try Folder()
        defer { other.remove() }
        let filed = try fileChat(by: filing, keeping: [0, 1], in: other)
        try file(by: thread, keeping: [0, 2]).write(to: other.setAside)
        let into = other.archive
        #expect(await other.store.recoverSetAside(into: into) == 1)
        #expect(await into.summaries().map(\.id) == [filed])
        guard case .thread(let read, dropped: 0) = await into.entries(for: filed) else {
            Issue.record("the filing reads back whole")
            return
        }
        #expect(try withoutIDs(read) == canonical(turns()))
    }

    /// A chat past the cap has lost the turn it opened with, and is known by
    /// the one its last filing ended on.
    @Test(arguments: pairs)
    func aChatWhoseFirstTurnWasTrimmedIsOneChat(_ filing: Build, _ thread: Build) async throws {
        let folder = try Folder()
        defer { folder.remove() }
        let id = try fileChat(by: filing, keeping: [0, 1], in: folder)
        #expect(try await folder.archive.archive(entries(by: thread, keeping: [1, 2]))?.id == id)
    }

    /// Two chats that opened with the same words at the same moment are two
    /// chats where each says which turn it opened with.
    @Test func twoTurnsWithIDsOfTheirOwnAreTwoTurns() throws {
        let chat = try entries(by: .current)
        var other = chat
        for index in other.indices { other[index].id = UUID() }
        let summary = try #require(AskThreadSummary.of(chat, id: UUID(), fallbackDate: .now))
        #expect(summary.isSameChat(as: chat))
        #expect(!summary.isSameChat(as: other))
        #expect(Entry.merging(other, into: chat).count == 6)
        #expect(try !summary.opensWithTheSameTurn(as: #require(AskThreadSummary.of(other, id: UUID(), fallbackDate: .now))))
    }

    /// The summaries of two filings of a chat, for the pane that leaves one out.
    @Test(arguments: pairs)
    func aFilingOfAChatOpensWithItsFirstTurn(_ one: Build, _ other: Build) throws {
        let summary = try #require(AskThreadSummary.of(entries(by: one), id: UUID(), fallbackDate: .now))
        let filing = try #require(AskThreadSummary.of(entries(by: other, keeping: [0, 1]), id: UUID(), fallbackDate: .now))
        #expect(summary.opensWithTheSameTurn(as: filing))
        // An index that names no turn, as an earlier build writes it.
        let unnamed = AskThreadSummary(
            id: UUID(), title: filing.title, startedAt: filing.startedAt, updatedAt: filing.updatedAt, turnCount: 2
        )
        #expect(summary.opensWithTheSameTurn(as: unnamed) && unnamed.opensWithTheSameTurn(as: summary))
        #expect(try unnamed.isSameChat(as: entries(by: one)))
        let later = try #require(AskThreadSummary.of(entries(by: other, keeping: [1, 2]), id: UUID(), fallbackDate: .now))
        #expect(!summary.opensWithTheSameTurn(as: later))
    }

    /// Two chats with no dates can open with the same starter and be answered
    /// in the same words, which gives their first turns one id. Neither is
    /// ever filed over the other.
    @Test func twoUndatedChatsThatOpenAlikeAreTwoChats() async throws {
        let folder = try Folder()
        defer { folder.remove() }
        let archive = folder.archive
        let chat = [Entry(question: "What do I own?", text: "Two.", answer: nil), Entry(question: "Any on vinyl?", text: "One.", answer: nil)]
        let other = [chat[0], Entry(question: "And the oldest?", text: "Abbey Road.", answer: nil)]
        #expect(chat[0].id == other[0].id)
        _ = await archive.archive(chat)
        _ = await archive.archive(other)
        #expect(await archive.summaries().count == 2)
    }

    // MARK: - Damaged ids

    @Test(arguments: [#"12"#, #""""#, #""not an id""#, "null", #"{"a":1}"#, "[]", "true"])
    func anIDThatIsNotOneCostsNoTurn(_ id: String) throws {
        let damaged = try #require(try JSONSerialization.jsonObject(with: Data(id.utf8), options: .fragmentsAllowed) as Any?)
        let data = try JSONSerialization.data(
            withJSONObject: turns(ids: [damaged, AskOnDiskFormatFixtures.threadIDs[1], damaged])
        )
        let read = try read(data)
        #expect(try withoutIDs(read) == canonical(turns()))
        let derived = AskOnDiskFormatFixtures.threadDerivedIDs
        #expect(read.map(\.id.uuidString) == [derived[0], AskOnDiskFormatFixtures.threadIDs[1], derived[2]])
        #expect(try JSONDecoder().decode([Entry].self, from: data) == read)
    }

    /// Turns that share an id are all read, each under an id of its own, and
    /// a sound copy of their chat still knows each of them.
    @Test(arguments: [[0, 0, 0], [0, 0, 2], [1, 1, 2], [0, 1, 1]], Build.allCases)
    func turnsThatShareAnIDAreAllReadAndJoined(_ holders: [Int], _ sound: Build) throws {
        let shared = holders.map { AskOnDiskFormatFixtures.threadIDs[$0] }
        let data = try JSONSerialization.data(withJSONObject: turns(ids: shared))
        let read = try read(data)
        let whole = try canonical(turns())
        #expect(try withoutIDs(read) == whole)
        #expect(Set(read.map(\.id)).count == 3)
        #expect(try self.read(data) == read, "the same ids at every read")
        #expect(try withoutIDs(Entry.merging(read, into: entries(by: sound))) == whole)
        #expect(try withoutIDs(Entry.merging(entries(by: sound), into: read)) == whole)
        let summary = try #require(AskThreadSummary.of(read, id: UUID(), fallbackDate: .now))
        #expect(try summary.isSameChat(as: entries(by: sound)))
    }

    /// The same turn twice in one file, id and all, and two turns with the
    /// same words and no date: each stays, and two copies of either agree.
    @Test func turnsAlikeInEverythingAreEachKept() throws {
        let twice = try file(by: .current, keeping: [0, 0, 1])
        let read = try read(twice)
        #expect(read.count == 3)
        #expect(Set(read.map(\.id)).count == 3)
        #expect(Entry.merging(read, into: read) == read)

        let undated = Entry(question: "Which records do I own?", text: "Two.", answer: nil)
        let data = try JSONEncoder().encode([undated, undated])
        let alike = try self.read(data)
        #expect(alike.count == 2 && alike[0].id != alike[1].id)
        #expect(try self.read(data) == alike)
        #expect(Entry.merging(alike, into: alike) == alike)
    }

    /// One id on two different turns, one in each copy: neither goes, and the
    /// joined chat gives each an id of its own.
    @Test func anIDTwoCopiesGiveDifferentTurnsJoinsNeitherAway() throws {
        let chat = try entries(by: .current)
        var other = chat[2]
        other.id = chat[0].id
        let joined = Entry.merging([other], into: Array(chat.prefix(2)))
        #expect(try withoutIDs(joined) == canonical(turns()))
        #expect(Set(joined.map(\.id)).count == 3)
        // The same question asked again is another turn too.
        let again = Entry(question: chat[0].question, text: "Asked again.", answer: nil, askedAt: chat[2].askedAt)
        var sharing = again
        sharing.id = chat[0].id
        #expect(Entry.merging([sharing], into: [chat[0]]).map(\.text) == [chat[0].text, again.text])
    }
}
