#if os(iOS) || os(macOS) || os(visionOS)

import AskCore
import Foundation
import os
import Testing

@testable import AskUI

/// `AskChatKeeper` alone, over real files and a screen that is a list of
/// saved entries: no engine is asked and no turn is made.
@Suite(.hangBackstop) @MainActor struct AskChatKeeperTests {
    /// A screen of nothing but entries.
    private final class Screen: AskChatScreen {
        var endedTurns: [AskThreadEntry<UIRow>]
        var hasTurns: Bool { !endedTurns.isEmpty }
        /// What `settleForAnEarlierChat()` says: whether a turn was in flight.
        var turnInFlight = false

        init(_ entries: [AskThreadEntry<UIRow>] = []) { endedTurns = entries }

        var questions: [String] { endedTurns.map(\.question) }
        func show(_ entries: [AskThreadEntry<UIRow>]) { endedTurns = entries }
        func putAbove(_ entries: [AskThreadEntry<UIRow>]) { endedTurns = entries + endedTurns }
        func join(_ entries: [AskThreadEntry<UIRow>]) { endedTurns = entries }
        func settleForAnEarlierChat() -> Bool { turnInFlight }
    }

    private typealias Folder = (folder: URL, thread: URL, archive: URL)

    private func keeper(
        over files: HeldFiles, in folder: Folder, keepsChats: @escaping () -> Bool = { true }
    ) -> AskChatKeeper<UIRow> {
        AskChatKeeper(
            brand: UIDomain().brand, logger: Logger(), keepsChats: keepsChats, thread: files.thread, archive: files.archive,
            feedbackAttachments: AskFeedbackAttachments(
                appDirectory: "unused", directory: folder.folder.appending(path: "feedback")
            )
        )
    }

    /// The same, with its launch's read done and its calls forgotten.
    private func readKeeper(in folder: Folder, onto screen: Screen) async -> (AskChatKeeper<UIRow>, HeldFiles) {
        let files = HeldFiles(thread: folder.thread, archive: folder.archive)
        let keeper = keeper(over: files, in: folder)
        _ = await keeper.restore(onto: screen)
        await keeper.persisting?.value
        _ = files.callsSince()
        return (keeper, files)
    }

    private let first = earlierEntry("Anything from 1969?")
    private let second = earlierEntry("Which is the oldest?", at: 2_000_000)

    /// Every one of New Chat's writes the disk might refuse, in every
    /// combination.
    nonisolated static let refusals: [Set<HeldFiles.Call>] = (0..<16).map { bits in
        Set([HeldFiles.Call.file, .clear, .save, .setAside].enumerated().filter { bits & (1 << $0.offset) != 0 }.map(\.element))
    }

    /// Whatever the disk refuses as a chat ends, and goes on refusing as the
    /// next is saved, the chat ended is somewhere at every moment: filed, in
    /// the thread's place, set aside beside it, or owed. Once the disk takes
    /// writes again, the next launch opens the later chat and lists the ended
    /// one once.
    @Test(arguments: refusals)
    func aChatThatEndsIsNeverLostWhateverTheDiskRefuses(_ refused: Set<HeldFiles.Call>) async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let screen = Screen()
        let (keeper, files) = await readKeeper(in: folder, onto: screen)
        screen.show([first])
        keeper.save(from: screen)
        await keeper.persisting?.value

        func copies() async -> Int {
            var copies = await entriesOnDisk(folder.thread).filter { $0 == first.question }.count
            for chat in await files.archiveOnDisk.summaries() where chat.title == first.question { copies += 1 }
            for file in setAsideFiles(in: folder.folder) where await entriesOnDisk(file) == [first.question] { copies += 1 }
            return copies + keeper.filingsOwed.filter { $0.map(\.question) == [first.question] }.count
        }
        for call in refused { files.refuse(call) }
        keeper.end(screen, filing: true)
        #expect(screen.questions.isEmpty)
        #expect(keeper.history.map(\.title) == [first.question], "listed in the change that takes it off the screen")
        await keeper.persisting?.value
        #expect(await copies() >= 1)

        screen.show([second])
        keeper.save(from: screen)
        await keeper.persisting?.value
        #expect(await copies() >= 1)

        for call in refused { files.allow(call) }
        await keeper.retryOwedWrites(of: screen)
        // Filed, and where it could be neither filed nor saved, an older save of
        // it set aside as well, which the launch below joins with its filing.
        #expect(await copies() >= 1)
        #expect(keeper.filingsOwed.isEmpty)
        #expect(await entriesOnDisk(folder.thread) == [second.question])

        let relaunched = Screen()
        let (next, _) = await readKeeper(in: folder, onto: relaunched)
        #expect(relaunched.questions == [second.question])
        #expect(next.history.map(\.title) == [first.question])
        #expect(setAsideFiles(in: folder.folder).isEmpty)
    }

    /// The order the disk hears of a chat's life in, one write after another.
    @Test func eachWriteReachesTheDiskInTheOrderItWasMade() async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let screen = Screen()
        let files = HeldFiles(thread: folder.thread, archive: folder.archive)
        let keeper = keeper(over: files, in: folder)
        #expect(await keeper.restore(onto: screen).isEmpty)
        #expect(files.callsSince() == [.recoverSetAside, .summaries, .load])

        screen.show([first])
        keeper.save(from: screen)
        await keeper.persisting?.value
        #expect(files.callsSince() == [.save])

        keeper.end(screen, filing: true)
        await keeper.persisting?.value
        #expect(files.callsSince() == [.file, .endProvisional, .clear, .summaries])

        screen.show([second])
        keeper.save(from: screen)
        let earlier = try #require(keeper.history.first)
        guard case .tookTheScreen(let opened) = await keeper.open(
            earlier, request: keeper.noteRequest(toOpen: earlier), on: screen
        ) else {
            Issue.record("the chat didn't open")
            return
        }
        #expect(opened.map(\.question) == [first.question])
        #expect(screen.questions == [first.question])
        #expect(keeper.history.map(\.title) == [second.question])
        await keeper.persisting?.value
        #expect(files.callsSince() == [.save, .entries, .file, .endProvisional, .save, .remove, .summaries])

        await keeper.delete(try #require(keeper.history.first), for: screen)
        #expect(files.callsSince() == [.remove, .summaries])
        keeper.end(screen, filing: false)
        #expect(keeper.history.isEmpty)
        await keeper.persisting?.value
        #expect(files.callsSince() == [.removeAll, .removeEverySetAside, .clear, .summaries])
    }

    /// Before the saved thread is read, an empty screen says nothing of it:
    /// saved, it would clear the thread.
    @Test func nothingIsSavedBeforeTheThreadIsRead() async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let files = HeldFiles(thread: folder.thread, archive: folder.archive)
        await files.threadOnDisk.save([first])
        let screen = Screen()
        let keeper = keeper(over: files, in: folder)
        keeper.save(from: screen)
        #expect(await keeper.saveTheYes(to: AskDiskTurn(question: "", askedAt: .now), from: screen)?.value == false)
        #expect(files.callsSince().isEmpty)
        #expect(await keeper.restore(onto: screen).map(\.question) == [first.question])
        #expect(screen.questions == [first.question])
    }

    /// A chat the archive refuses while its turn is still in flight stays, and
    /// that turn is saved. Refused with none in flight, nothing changed, and
    /// nothing is written.
    @Test(arguments: [true, false])
    func aChatThatCannotBeFiledStaysAndItsStoppedTurnIsSaved(turnInFlight: Bool) async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let screen = Screen()
        let files = HeldFiles(thread: folder.thread, archive: folder.archive)
        let earlier = try #require(await files.archiveOnDisk.archive([first]))
        let keeper = keeper(over: files, in: folder)
        _ = await keeper.restore(onto: screen)
        screen.show([second])
        screen.turnInFlight = turnInFlight
        files.refuse(.file)
        _ = files.callsSince()

        guard case .stayed(.refused) = await keeper.open(
            earlier, request: keeper.noteRequest(toOpen: earlier), on: screen
        ) else {
            Issue.record("the chat opened")
            return
        }
        await keeper.persisting?.value
        #expect(files.callsSince() == [.entries, .file] + (turnInFlight ? [.save] : []))
        #expect(screen.questions == [second.question])
        #expect(keeper.history.map(\.id) == [earlier.id])
    }

    /// What came of a proposal reaches a chat that is on disk nowhere, and is
    /// filed with it once the archive takes it.
    @Test func whatCameOfAProposalReachesAChatOwedAFiling() async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let screen = Screen()
        let (keeper, files) = await readKeeper(in: folder, onto: screen)
        let askedAt = Date(timeIntervalSince1970: 3_000_000)
        let turn = AskDiskTurn(question: "Can I lend it to Sam?", askedAt: askedAt)
        screen.show([AskThreadEntry(
            question: turn.question, text: "It is on your shelf.",
            answer: AskAnswer(text: "It is on your shelf.", proposal: AskProposal(title: "Lend it", actionLabel: "Lend")),
            tier: .privateCloud, askedAt: askedAt, proposalOutcome: .performing
        )])
        #expect(await keeper.saveTheYes(to: turn, from: screen)?.value == true)
        files.refuse(.file)
        files.refuse(.save)
        keeper.end(screen, filing: true)
        await keeper.persisting?.value
        #expect(keeper.filingsOwed.count == 1)

        await keeper.settle(.confirmed("Lent."), of: turn, for: screen)
        #expect(keeper.filingsOwed.first?.map(\.proposalOutcome) == [.confirmed("Lent.")])
        files.allow(.file)
        files.allow(.save)
        await keeper.retryOwedWrites(of: screen)
        let chat = try #require(await files.archiveOnDisk.summaries().first)
        #expect(await files.archiveOnDisk.entries(for: chat.id).entries.map(\.proposalOutcome) == [.confirmed("Lent.")])
        #expect(keeper.history == [chat])
    }

    /// A domain that keeps no chats has none written, listed or deleted by a
    /// chat's end. Whether it does is asked each time.
    @Test func aDomainThatKeepsNoChatsTouchesNoFile() async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let files = HeldFiles(thread: folder.thread, archive: folder.archive)
        var keepsChats = false
        let screen = Screen([first])
        let keeper = keeper(over: files, in: folder, keepsChats: { keepsChats })
        #expect(await keeper.restore(onto: screen).isEmpty)
        keeper.save(from: screen)
        #expect(keeper.saveTheYes(to: AskDiskTurn(question: "", askedAt: .now), from: screen) == nil)
        await keeper.loadHistory()
        keeper.end(screen, filing: true)
        await keeper.persisting?.value
        #expect(screen.questions.isEmpty)
        #expect(keeper.history.isEmpty)
        #expect(files.callsSince().isEmpty)

        keepsChats = true
        screen.show([first])
        keeper.save(from: screen)
        await keeper.persisting?.value
        #expect(files.callsSince() == [.save])
    }
}

#endif
