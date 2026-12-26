#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Foundation
import Synchronization
import Testing

@testable import AskUI

/// A chat's files a test can hold still, one call at a time, over the real
/// ones in a folder of its own: what a slow disk, or a locked one, leaves the
/// reader the time to do.
///
/// `hold(_:)` parks the next call of a kind before it reaches the disk, or
/// once the disk has answered and before the store hears. Every call is noted
/// in `calls` as it is made, in the order the store made them.
nonisolated final class HeldFiles: Sendable {
    /// What the store asks of the files that a test holds or counts.
    enum Call: Hashable, Sendable {
        // The thread's place.
        case recoverSetAside, load, save, clear, setAsideIfNotAThread, setAside, settleInThread
        case removeEverySetAside, removeSetAside
        // The earlier chats.
        case summaries, entries, archive, file, fileProvisionally, endProvisional, settleInArchive, remove, removeAll
    }

    /// Which side of a call it is held on.
    enum Point: Hashable, Sendable {
        case before(Call), after(Call)
    }

    /// The files themselves, to check what the store left on disk.
    let threadOnDisk: AskThreadStore<UIRow>
    let archiveOnDisk: AskThreadArchive<UIRow>

    /// Every call the store has made, in order.
    let calls = Mutex<[Call]>([])
    private let parks = Mutex<[Point: Park]>([:])

    init(thread: URL, archive: URL) {
        threadOnDisk = AskThreadStore(appDirectory: "unused", url: thread)
        archiveOnDisk = AskThreadArchive(appDirectory: "unused", directory: archive)
    }

    /// Hold the calls that come to `point` until the park this returns is
    /// released. Held again, the same park holds the next.
    @discardableResult
    func hold(_ point: Point) -> Park {
        let park = parks.withLock { parks in
            let park = parks[point] ?? Park()
            parks[point] = park
            return park
        }
        park.parks.withLock { $0 = true }
        return park
    }

    /// What the store is handed for the thread's place.
    var thread: any AskThreadFile<UIRow> { HeldThread(held: self, files: threadOnDisk) }
    /// And for the earlier chats.
    var archive: any AskChatArchive<UIRow> { HeldArchive(held: self, files: archiveOnDisk) }

    /// Make `call` with `answer`, waiting on either side where a test holds it.
    func making<Answer: Sendable>(_ call: Call, _ answer: () async -> Answer) async -> Answer {
        calls.withLock { $0.append(call) }
        await park(at: .before(call))?.wait()
        let answer = await answer()
        await park(at: .after(call))?.wait()
        return answer
    }

    private func park(at point: Point) -> Park? { parks.withLock { $0[point] } }
}

nonisolated private struct HeldThread: AskThreadFile {
    let held: HeldFiles
    let files: AskThreadStore<UIRow>

    var fileURL: URL? { files.fileURL }
    func recoverSetAside(into archive: AskThreadArchive<UIRow>) async -> Int {
        await held.making(.recoverSetAside) { await files.recoverSetAside(into: archive) }
    }
    func load() async -> AskThreadRead<UIRow> { await held.making(.load) { await files.load() } }
    func save(_ entries: [AskThreadEntry<UIRow>]) async -> Bool {
        await held.making(.save) { await files.save(entries) }
    }
    func clear() async -> Bool { await held.making(.clear) { await files.clear() } }
    func setAsideIfNotAThread() async -> Bool {
        await held.making(.setAsideIfNotAThread) { await files.setAsideIfNotAThread() }
    }
    func setAside() async -> Bool { await held.making(.setAside) { await files.setAside() } }
    func settleProposal(asked question: String, at askedAt: Date, with outcome: AskProposalOutcome) async -> Bool {
        await held.making(.settleInThread) { await files.settleProposal(asked: question, at: askedAt, with: outcome) }
    }
    func removeEverySetAside() async -> Set<String> {
        await held.making(.removeEverySetAside) { await files.removeEverySetAside() }
    }
    func removeSetAside(named names: Set<String>) async -> Set<String> {
        await held.making(.removeSetAside) { await files.removeSetAside(named: names) }
    }
}

nonisolated private struct HeldArchive: AskChatArchive {
    let held: HeldFiles
    let files: AskThreadArchive<UIRow>

    var folderURL: URL? { files.folderURL }
    func summaries() async -> [AskThreadSummary] { await held.making(.summaries) { await files.summaries() } }
    func entries(for id: UUID) async -> AskThreadRead<UIRow> {
        await held.making(.entries) { await files.entries(for: id) }
    }
    func archive(_ entries: [AskThreadEntry<UIRow>], at now: Date) async -> AskThreadSummary? {
        await held.making(.archive) { await files.archive(entries, at: now) }
    }
    func fileTheChatOnScreen(
        _ entries: [AskThreadEntry<UIRow>], at now: Date, sparing spared: UUID?, anew: UUID
    ) async -> AskThreadSummary? {
        await held.making(.file) { await files.fileTheChatOnScreen(entries, at: now, sparing: spared, anew: anew) }
    }
    func fileProvisionally(_ entries: [AskThreadEntry<UIRow>], as id: UUID, at now: Date) async -> AskThreadSummary? {
        await held.making(.fileProvisionally) { await files.fileProvisionally(entries, as: id, at: now) }
    }
    func endProvisional(removing: Bool) async -> Bool {
        await held.making(.endProvisional) { await files.endProvisional(removing: removing) }
    }
    func settleProposal(asked question: String, at askedAt: Date, with outcome: AskProposalOutcome) async -> Bool {
        await held.making(.settleInArchive) { await files.settleProposal(asked: question, at: askedAt, with: outcome) }
    }
    func remove(_ id: UUID) async -> Bool { await held.making(.remove) { await files.remove(id) } }
    func removeAll() async -> Bool { await held.making(.removeAll) { await files.removeAll() } }
}

#endif
