#if os(iOS) || os(macOS) || os(visionOS)

import Foundation
import os

/// The undos and redos chosen and not yet ended, in the order they were
/// chosen, and which of them is carried out when.
///
/// **One at a time in a chat, in that order**, since a later change can rest
/// on an earlier one. A book marked as lent, and then as sold, is undone as
/// sold first and then as lent. The other way round, or both at once, the
/// undo of the loan finds "sold" where the loan wrote "lent", and the app
/// refuses it (`AskDomain.undo(_:of:)`). AskKit can't tell which changes rest
/// on which, so each waits for the ones before it.
///
/// **For `patience`, and no longer.** An app's undo can hang, and nothing here
/// can stop it. Once one has been out that long, the ones after it go ahead.
/// The app still compares before it puts anything back, so the worst that comes
/// of it is an undo refused, with its reason on the card and Undo offered
/// again.
///
/// **Behind one of its own turn's, it waits as long as that takes**: what a
/// redo has to do rests on what came of the undo. It holds up no other card
/// meanwhile.
///
/// **One that waits has been asked of nobody.** It is neither saved nor handed
/// to the app until its turn comes, so an app that quits, or a chat that
/// leaves the screen (`forgetWhatWaits()`), leaves its change done, with its
/// Undo.
final class AskUndoQueue {
    /// What carries an undo or a redo out, until what came of it is written.
    typealias Work = () async -> Void

    /// How long one that is out is waited for by the ones after it: enough
    /// for a request on a slow network, and about as long as a reader watches
    /// a card at work before they take it for stuck.
    static let patience: Duration = .seconds(10)

    private final class Entry {
        let turn: UUID
        let begin: () -> Work?
        /// Whether its turn has come: it is saved and handed to the app.
        var isOut = false
        /// Whether it has been out for `patience`.
        var isOverdue = false
        /// Who waits for it to hold up nothing more (`othersGoOn(after:)`).
        var waiting: [CheckedContinuation<Void, Never>] = []

        init(turn: UUID, begin: @escaping () -> Work?) {
            self.turn = turn
            self.begin = begin
        }

        func letGo() {
            for one in waiting { one.resume() }
            waiting = []
        }
    }

    private var entries: [Entry] = []
    private let clock: any Clock<Duration>
    private let logger: Logger
    private let isOnScreen: (UUID) -> Bool
    private let changed: (UUID) -> Void

    /// `isOnScreen` says whether the chat on screen has the turn: another
    /// chat's hold up nothing in it. `changed` hears of a turn each time what
    /// `holds(_:)` or `waits(_:)` says of it can have changed.
    init(
        clock: any Clock<Duration>, logger: Logger, isOnScreen: @escaping (UUID) -> Bool,
        changed: @escaping (UUID) -> Void
    ) {
        self.clock = clock
        self.logger = logger
        self.isOnScreen = isOnScreen
        self.changed = changed
    }

    var isEmpty: Bool { entries.isEmpty }

    /// Whether anything chosen for `turn` hasn't ended.
    func holds(_ turn: UUID) -> Bool { entries.contains { $0.turn == turn } }

    /// Whether anything chosen for `turn` waits for its turn to come.
    func waits(_ turn: UUID) -> Bool { entries.contains { $0.turn == turn && !$0.isOut } }

    /// Add an undo or a redo of `turn`'s change after those chosen before it.
    ///
    /// `begin` shows and saves it as asked for, and hands back what then
    /// carries it out, or nil where there is nothing left to do. It runs before
    /// this returns where nothing holds it up, so a second tap finds it under
    /// way.
    func add(_ turn: UUID, begin: @escaping () -> Work?) {
        entries.append(Entry(turn: turn, begin: begin))
        goOn()
        changed(turn)
    }

    /// Returns once the last one chosen for `turn` holds up no other turn's: it
    /// has ended, has been out for `patience`, or won't be asked for.
    func othersGoOn(after turn: UUID) async {
        guard let last = entries.last(where: { $0.turn == turn }), !last.isOverdue else { return }
        await withCheckedContinuation { last.waiting.append($0) }
    }

    /// The chat has left the screen: what still waits is never asked for.
    func forgetWhatWaits() {
        let waited = entries.filter { !$0.isOut }
        entries.removeAll { !$0.isOut }
        for entry in waited {
            entry.letGo()
            changed(entry.turn)
        }
    }

    /// Begin every one whose turn has come.
    private func goOn() {
        while let next = entries.first(where: { !$0.isOut && !isHeldUp($0) }) {
            next.isOut = true
            guard let work = next.begin() else {
                end(next)
                continue
            }
            changed(next.turn)
            carryOut(next, by: work)
        }
    }

    private func isHeldUp(_ entry: Entry) -> Bool {
        entries.prefix { $0 !== entry }.contains { before in
            before.turn == entry.turn || isOnScreen(before.turn) && !isStuck(before.turn)
        }
    }

    /// Whether what `turn` has out is overdue, and so whatever waits behind it
    /// for the same turn.
    private func isStuck(_ turn: UUID) -> Bool { entries.contains { $0.turn == turn && $0.isOverdue } }

    private func carryOut(_ entry: Entry, by work: @escaping Work) {
        let running = Task {
            try? await clock.sleep(for: Self.patience)
            guard !Task.isCancelled else { return }
            logger.error("the app hasn't returned from an undo or a redo in \(Self.patience, privacy: .public), so the ones chosen after it go ahead")
            entry.isOverdue = true
            entry.letGo()
            goOn()
        }
        Task {
            await work()
            running.cancel()
            end(entry)
            goOn()
        }
    }

    private func end(_ entry: Entry) {
        entries.removeAll { $0 === entry }
        entry.letGo()
        changed(entry.turn)
    }
}

#endif
