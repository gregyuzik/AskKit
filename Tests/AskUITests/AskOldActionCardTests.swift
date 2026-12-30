#if os(iOS) || os(macOS) || os(visionOS)

import AskActions
import AskCore
import Foundation
import Testing

@testable import AskUI

/// A card that offers an action, in a chat opened by a later version of the app:
/// it says what it said, and what it can still do rests on what the action
/// needs now.
@MainActor @Suite(.hangBackstop) struct AskOldActionCardTests {
    /// Which services are muted, and for how many seconds.
    @MainActor private final class Services {
        var muted: [String: Double] = [:]

        /// Muting one, for the lengths this version of the app has.
        nonisolated func mute(_ lengths: AskNeed<Duration>) -> AskAction<(String, Duration), AskRewrite<Double?>> {
            AskAction(
                id: "mute", title: "Mute", systemImage: "bell.slash", needs: .all(.thing("service"), lengths),
                summary: { service, _ in "Mute \(service)" }, button: { "Mute for \($1.components.seconds / 3_600) Hours" },
                consequence: { service, _ in "\(service)'s badge goes too." },
                change: { @MainActor [self] service, length in
                    let seconds = Double(length.components.seconds)
                    return .changed("Muted.", undo: AskRewrite(before: muted.updateValue(seconds, forKey: service), after: seconds))
                },
                undo: { @MainActor [self] (mute: AskRewrite<Double?>) in mute.putBack(over: muted["Mail"]) { muted["Mail"] = $0 } }
            )
        }
    }

    private static let noLonger = "This app can no longer do that."
    /// An hour, four hours or a day, and then an hour alone.
    private static let before = AskNeed<Duration>.length("seconds", oneOf: [.seconds(3_600), .seconds(14_400), .seconds(86_400)])
    private static let since = AskNeed<Duration>.length("seconds", oneOf: [.seconds(3_600)])

    private let services = Services()

    /// A launch of the version of the app that has `actions`.
    private func launch(
        _ actions: AskActionList, over folder: (folder: URL, thread: URL, archive: URL), asker: ScriptedAsker = ScriptedAsker()
    ) async -> AskConversationStore<UIDomain> {
        var domain = UIDomain()
        domain.persistenceMode = .thread
        domain.actions = actions
        let store = makeStore(domain: domain, asker: asker, files: HeldFiles(thread: folder.thread, archive: folder.archive))
        await store.restoreIfNeeded()
        return store
    }

    /// A chat whose last card offers to mute Mail for four hours, confirmed or
    /// not, and saved.
    private func chat(confirmed: Bool, in folder: (folder: URL, thread: URL, archive: URL)) async throws {
        let mute = services.mute(Self.before), actions = AskActionList { mute }, asker = ScriptedAsker()
        let store = await launch(actions, over: folder, asker: asker)
        let card = try await actions.proposal(for: mute.request("Mail", .seconds(14_400)))
        asker.script(.init(events: [.tier(.privateCloud), .answer(AskAnswer(text: "", proposal: card))]))
        store.ask("Mute Mail.")
        await settle(store)
        if confirmed { store.confirmProposal(try #require(store.turns.last)) }
        await store.flushProposal()
        await store.flushPersistence()
    }

    /// The versions of the app that open it next: as it was, with that length
    /// dropped, and with no such action.
    private var versions: [AskActionList] {
        [AskActionList { services.mute(Self.before) }, AskActionList { services.mute(Self.since) }, AskActionList {}]
    }

    @Test(arguments: 0...2) func aConfirmedCardSaysWhatItSaid(version: Int) async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        try await chat(confirmed: true, in: folder)
        #expect(services.muted == ["Mail": 14_400])

        let store = await launch(versions[version], over: folder), turn = try #require(store.turns.last)
        let card = try #require(turn.answer?.proposal)
        #expect(card.title == "Mute Mail" && card.actionLabel == "Mute for 4 Hours" && card.detail == "Mail's badge goes too.")
        #expect(store.proposalPhase(for: turn) == .done("Muted."))
        // And its Undo rests on the action's id and what it kept, not on what
        // the action needs now.
        #expect(store.canUndoProposal(turn))
        store.undoProposal(turn)
        await store.flushProposal()
        if version < 2 {
            #expect(services.muted.isEmpty)
            #expect(store.proposalPhase(for: turn) == .undone(nil))
        } else {
            #expect(services.muted == ["Mail": 14_400])
            #expect(store.proposalPhase(for: turn) == .undoFailed(Self.noLonger, done: "Muted."))
        }
    }

    @Test(arguments: 0...2) func aCardStillToConfirmDoesOnlyWhatFits(version: Int) async throws {
        let folder = try privateFolder()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        try await chat(confirmed: false, in: folder)

        let store = await launch(versions[version], over: folder), turn = try #require(store.turns.last)
        #expect(store.proposalPhase(for: turn) == .awaiting)
        store.confirmProposal(turn)
        await store.flushProposal()
        if version == 0 {
            #expect(services.muted == ["Mail": 14_400])
            #expect(store.proposalPhase(for: turn) == .done("Muted."))
        } else {
            #expect(services.muted.isEmpty)
            #expect(store.proposalPhase(for: turn) == .failed(Self.noLonger, canRetry: true))
        }
    }
}

#endif
