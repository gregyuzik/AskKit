#if canImport(FoundationModels) && !os(tvOS)

import Foundation

/// An on-device generation that has lost its place in the reply, and the
/// engine's way to stop one before it spends the rest of the answer cap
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
///   cap, and the structure arrives only with the cap's last snapshot. It
///   runs on to the cap. A stop by the clock is no longer made: on device a
///   first answer is held to a tool call (`AskToolCallingProfile`), the one
///   generation a stall stop lost nothing in, and the final rule run's 314
///   asks per arm made none (`final/result.md`).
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

    /// How the engine stopped a generation: where its structure showed. The
    /// reply reader reads a stopped reply as it reads one the cap ended
    /// (`AskReplyReader.reply(_:stoppedBy:)`), cut where the finished reply
    /// would be cut.
    nonisolated enum Stop: Equatable {
        /// Where its structure showed (`site(of:)`).
        case structure(Site)
    }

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
}

#endif
