#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Foundation

/// The thread's place on disk, as the store reads and writes it:
/// `AskThreadStore`, or a test's own in front of one.
///
/// **A protocol so a test can hold one call still.** What a chat keeps turns
/// on what the reader does while a read or a write is out, and a real file
/// answers in its own time. A test's own hands each call on to an
/// `AskThreadStore` over a private folder, and waits before one, or after,
/// for as long as the test needs. Every requirement is `AskThreadStore`'s own
/// member, whose documentation says what it does. None has a default, so a
/// call a test's own doesn't hand on doesn't compile.
nonisolated protocol AskThreadFile<Row>: Sendable {
    associatedtype Row: AskRow

    var fileURL: URL? { get }
    @discardableResult func recoverSetAside(into archive: AskThreadArchive<Row>) async -> Int
    func load() async -> AskThreadRead<Row>
    func save(_ entries: [AskThreadEntry<Row>]) async -> Bool
    func clear() async -> Bool
    func setAsideIfNotAThread() async -> Bool
    func setAside() async -> Bool
    @discardableResult
    func settleProposal(asked question: String, at askedAt: Date, with outcome: AskProposalOutcome) async -> Bool
    func removeEverySetAside() async -> Set<String>
    func removeSetAside(named names: Set<String>) async -> Set<String>
}

extension AskThreadStore: AskThreadFile {}

/// The earlier chats' files, as the store reads and writes them:
/// `AskThreadArchive`, or a test's own in front of one, for `AskThreadFile`'s
/// reason.
nonisolated protocol AskChatArchive<Row>: Sendable {
    associatedtype Row: AskRow

    /// The archive the files are in, which `AskThreadFile.recoverSetAside(into:)`
    /// files the chats set aside with.
    var files: AskThreadArchive<Row> { get }
    var folderURL: URL? { get }
    func summaries() async -> [AskThreadSummary]
    func entries(for id: UUID) async -> AskThreadRead<Row>
    func archive(_ entries: [AskThreadEntry<Row>], at now: Date) async -> AskThreadSummary?
    func fileTheChatOnScreen(
        _ entries: [AskThreadEntry<Row>], at now: Date, sparing spared: UUID?, anew: UUID
    ) async -> AskThreadSummary?
    func fileProvisionally(_ entries: [AskThreadEntry<Row>], as id: UUID, at now: Date) async -> AskThreadSummary?
    @discardableResult func endProvisional(removing: Bool) async -> Bool
    @discardableResult
    func settleProposal(asked question: String, at askedAt: Date, with outcome: AskProposalOutcome) async -> Bool
    @discardableResult func remove(_ id: UUID) async -> Bool
    @discardableResult func removeAll() async -> Bool
}

extension AskThreadArchive: AskChatArchive {
    nonisolated var files: AskThreadArchive<Row> { self }
}

#endif
