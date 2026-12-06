#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import Synchronization

/// An on-device generation that has lost its place in the reply, and the
/// engine's two ways to stop one before it spends the rest of the answer cap
/// (#145, #151).
///
/// **What a runaway is.** The on-device model writes a reply, takes a field
/// for finished, closes it with `」` or `,` where the reply closes it with
/// `"`, writes the reply's `]}` and its end-of-turn token as text, and runs on
/// to the cap, about 20 s, on tokens nothing reads. Measured in #145's runs,
/// nearly all in Japanese, it takes one of two shapes:
///
/// - **It cycles.** The snapshots keep coming, each with the reply's
///   structure in the field the model is writing: `}ctrl46}ctrl46…` after
///   the answer's last sentence, or `？」]}<ctrl46>```json…` after the last
///   follow-up. `site(of:)` reads it there, decided by structure alone, from
///   about 60 tokens in.
/// - **It stalls.** The snapshots stop, mid-sentence, for the rest of the
///   cap, and the structure arrives only with the cap's last snapshot. No
///   finished reply in those runs went more than 0.6 s between two
///   snapshots once its prose began; a stall lasted 16 to 21 s. Only a clock
///   sees one (`watching(_:stallingAfter:isArmed:)`).
///
/// **Stopping one ends the generation.** Letting the stream go cancels it,
/// measured on device: the SDK's stream returns at once, the next generation
/// starts at its usual speed, and the session rolls the stopped exchange back
/// out of its transcript, prompt, tool calls and all, within 200 ms. So a
/// stopped turn's session no longer holds the turn the reader saw, and the
/// next question starts a new session seeded with the engine's record of the
/// thread (`AskConversation.needsFreshSession`, `AskSession.seed(_:)`).
nonisolated enum AskRunaway {
    /// Where a snapshot shows the model lost its place in the reply.
    nonisolated enum Site: Equatable {
        /// In the answer, before any field after it began: its prose is
        /// finished where the structure begins
        /// (`AskReplyResidue.decidedCut(in:)`).
        case answer
        /// In the last follow-up: the answer, its kind and its tiles are
        /// finished, and so is every follow-up before the last
        /// (`AskAnswer.whereTheReplysStructureBegins(in:finished:)`).
        case followUps
    }

    /// How the engine stopped a generation: where its structure showed, or
    /// where it stalled. The reply reader reads a stopped reply as it reads
    /// one the cap ended (`AskReplyReader.reply(_:stoppedBy:)`): a stall's
    /// prose, with nothing to say the model ended it, as far as a partial
    /// draws it, and the structure's where the finished reply would be cut.
    nonisolated enum Stop: Equatable {
        /// Where its structure showed (`site(of:)`).
        case structure(Site)
        /// No snapshot for a stall's length, in a generation the turn won't
        /// keep (`watching(_:stallingAfter:isArmed:)`).
        case stall
    }

    /// How long a stream may go without a snapshot, once its prose has
    /// begun, before `watching(_:stallingAfter:isArmed:)` reads it as
    /// stalled: five times the longest gap any finished reply showed in
    /// #145's runs (594 ms, over 1,082 streams in en, de, fr, ja and ko),
    /// and a sixth of the shortest stall.
    static let stall: Duration = .seconds(3)

    /// Where `snapshot` shows the model lost its place in the reply, decided
    /// by structure the text holds whole, or nil where it doesn't: in the
    /// answer while no field after it has begun, or in the last follow-up.
    /// Read from the text's shape alone, so it holds in every script (house
    /// rule 7). Whatever the model writes after it, the finished reply would
    /// be cut there, so stopping on it loses nothing the reader would keep.
    static func site(of snapshot: AskReplySnapshot) -> Site? {
        let inTheAnswer = snapshot.questionKind == nil && snapshot.showsEveryMatch == nil
            && snapshot.tiles == nil && snapshot.followUps == nil
        if inTheAnswer, let answer = snapshot.answer, AskReplyResidue.decidedCut(in: answer) != nil {
            return .answer
        }
        if let last = snapshot.followUps?.last,
           AskAnswer<AskNoRow>.whereTheReplysStructureBegins(
               in: Substring(AskPrompt.droppingInvisibles(last)), finished: false
           ) != nil {
            return .followUps
        }
        return nil
    }

    /// `stream`, ended early once it stalls: no snapshot for `stall` since
    /// the last one, while `isArmed` says of that one that a stall would be
    /// a runaway's. `stalled` says whether it ended so. Ending it lets go of
    /// `stream`, which cancels the generation behind it.
    ///
    /// Nothing changes for a stream that never stalls: its snapshots, its
    /// end and its error pass through as they come.
    ///
    /// Counted on `clock`, the engine's, as the turn's deadline is: a test
    /// moves it past a stall by hand, rather than wait one out on the wall
    /// clock.
    static func watching(
        _ stream: AsyncThrowingStream<AskReplySnapshot, any Error>,
        stallingAfter stall: Duration,
        on clock: AskClock,
        isArmed: @escaping @Sendable (AskReplySnapshot) -> Bool
    ) -> (stream: AsyncThrowingStream<AskReplySnapshot, any Error>, stalled: @Sendable () -> Bool) {
        let stalled = Mutex(false)
        let (watched, continuation) = AsyncThrowingStream<AskReplySnapshot, any Error>.makeStream()
        // The newest snapshot and when it came, which the watch reads.
        let newest = Mutex<(snapshot: AskReplySnapshot, at: ContinuousClock.Instant)?>(nil)
        let relay = Task {
            do {
                for try await snapshot in stream {
                    newest.withLock { $0 = (snapshot, clock.now()) }
                    continuation.yield(snapshot)
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        let watch = Task {
            // When the newest snapshot that wasn't armed came: judged once,
            // it is judged again only after another stall's length.
            var unarmedAt: ContinuousClock.Instant?
            while !Task.isCancelled {
                // The time before the snapshot, so a snapshot that comes
                // between the two reads is judged no later than a stall's
                // length after it.
                let now = clock.now()
                let latest = newest.withLock { $0 }
                let due = latest.flatMap { $0.at == unarmedAt ? nil : $0.at + stall } ?? now + stall
                try? await clock.sleep(due)
                guard !Task.isCancelled else { return }
                guard let latest = newest.withLock({ $0 }), clock.now() - latest.at >= stall else { continue }
                guard isArmed(latest.snapshot) else {
                    unarmedAt = latest.at
                    continue
                }
                stalled.withLock { $0 = true }
                continuation.finish()
                relay.cancel()
                return
            }
        }
        continuation.onTermination = { _ in
            relay.cancel()
            watch.cancel()
        }
        return (watched, { stalled.withLock { $0 } })
    }
}

#endif
