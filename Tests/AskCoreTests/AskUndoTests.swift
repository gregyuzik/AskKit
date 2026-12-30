import Foundation
import Testing

@testable import AskCore

/// The value a host's change comes back with, and the rules a turn's yes,
/// undo and redo follow, apart from the store that saves them.
@Suite(.hangBackstop) struct AskUndoTests {
    nonisolated private struct Shelf: Codable, Equatable {
        let was: String
        let wrote: String
    }

    private static let shelf = Shelf(was: "office", wrote: "lent")
    private typealias Entry = AskThreadEntry<Record>
    nonisolated private struct Record: AskRow {
        let id: String
        var displayTitle: String { id }
    }

    // MARK: - What a change comes back with

    @Test func anUndoValueComesBackAsTheDomainsOwn() {
        let performed = AskPerformed("Marked as lent.", undo: Self.shelf)
        #expect(performed.line == "Marked as lent." && performed.hasUndo)
        #expect(performed.undo(as: Shelf.self) == Self.shelf)
        #expect(performed.undo(as: [Int].self) == nil, "another version's type reads as none, and never throws")
        #expect(!AskPerformed("Marked as lent.").hasUndo)
        #expect(AskPerformed(nil).undo(as: Shelf.self) == nil)
    }

    /// The change is made by the time its undo value is: one AskKit can't keep
    /// costs the card its Undo, never its line.
    @Test func anUndoValueThatCantBeKeptCostsOnlyTheUndo() throws {
        for performed in [
            AskPerformed("Done.", undo: Double.infinity), AskPerformed("Done.", undo: Data("{}".utf8)),
            AskPerformed("Done.", undo: String(repeating: "a", count: AskPerformed.maxUndoBytes - 1))
        ] {
            #expect(performed.line == "Done." && !performed.hasUndo)
        }
        // Two quotes more than the text, and at the cap to the byte.
        #expect(AskPerformed("Done.", undo: String(repeating: "a", count: AskPerformed.maxUndoBytes - 2)).hasUndo)
    }

    // MARK: - A yes, an undo and a redo

    private static let done = AskProposalState(.performing).done(AskPerformed("Lent.", undo: shelf))

    @Test func aChangeWithAnUndoGoesBackAndForth() throws {
        #expect(Self.done.outcome == .confirmed("Lent.") && Self.done.canUndo && !Self.done.canRedo)
        #expect(Self.done.askedToRedo == nil)

        let undoing = try #require(Self.done.askedToUndo)
        #expect(undoing.outcome == .undoing && undoing.isOut && !undoing.canUndo)
        #expect(undoing.askedToUndo == nil && undoing.askedToRedo == nil, "one at a time")
        // The host is handed what it returned.
        #expect(undoing.performed?.line == "Lent." && undoing.performed?.undo(as: Shelf.self) == Self.shelf)

        let undone = undoing.undone("Back on the shelf.")
        #expect(undone.outcome == .undone("Back on the shelf.") && undone.canRedo && !undone.canUndo)
        #expect(undone.askedToUndo == nil)

        let redoing = try #require(undone.askedToRedo)
        #expect(redoing.outcome == .performing && redoing.isOut)
        let again = redoing.done(AskPerformed("Lent again.", undo: Self.shelf))
        #expect(again.outcome == .confirmed("Lent again.") && again.canUndo)
        #expect(again.askedToUndo?.undo?.asked == 3)
    }

    /// A value in a file follows the turn as one in the turn does, and never
    /// both. Used or gone, it is named no more.
    @Test func aValueInAFileGoesBackAndForthToo() throws {
        let file = UUID()
        let done = Self.done.keepingItsUndo(in: file)
        #expect(done.canUndo && done.undo == AskUndoRecord(value: nil, kept: file))
        let undoing = try #require(done.askedToUndo)
        #expect(undoing.undo?.kept == file && undoing.undo?.value == nil)
        #expect(undoing.cameToNothing("Edited since.").undo?.kept == file && undoing.cameToNothing(nil).canUndo)
        #expect(undoing.undone(nil).undo == AskUndoRecord(value: nil, asked: 1))

        let gone = undoing.canNoLongerBeUndone("It has gone.")
        #expect(gone.outcome == .confirmed("Lent.") && gone.undo == AskUndoRecord(value: nil, asked: 1, refusal: .init(line: "It has gone.")))
        #expect(!gone.canUndo && gone.askedToUndo == nil && !gone.canRedo)
        #expect(gone.settles(undoing))
    }

    @Test func aChangeWithNoUndoIsWrittenAsItAlwaysWas() {
        let done = AskProposalState(.performing).done(AskPerformed("Lent."))
        #expect(done == AskProposalState(.confirmed("Lent.")))
        #expect(!done.canUndo && done.askedToUndo == nil)
        #expect(AskProposalState(.performing).cameToNothing("Not on the shelf.") == AskProposalState(.failed("Not on the shelf.")))
    }

    /// The change still stands, or is still undone, and the card says why.
    @Test func whatCameToNothingLeavesThingsAsTheyWere() throws {
        let refused = try #require(Self.done.askedToUndo).cameToNothing("Edited since.")
        #expect(refused.outcome == .confirmed("Lent.") && refused.undo?.refusal?.line == "Edited since.")
        #expect(refused.canUndo, "offered again")
        #expect(refused.askedToUndo?.performed?.undo(as: Shelf.self) == Self.shelf)
        #expect(refused.askedToUndo?.undo?.refusal == nil, "gone as the next is asked for")

        let undone = try #require(Self.done.askedToUndo).undone("Back.")
        let failedRedo = try #require(undone.askedToRedo).cameToNothing(nil)
        #expect(failedRedo.outcome == .undone("Back.") && failedRedo.undo?.refusal == .init(line: nil))
        #expect(failedRedo.canRedo)
    }

    // MARK: - Two copies of a turn

    private func copy(_ state: AskProposalState?) -> Entry { copy(state, kind: .perform) }

    private func copy(_ state: AskProposalState?, kind: AskProposalKind) -> Entry {
        var entry = Entry(
            question: "Lend it?", text: "",
            answer: AskAnswer(text: "", proposal: AskProposal(kind: kind, title: "Lend it", actionLabel: "Lend")),
            tier: .onDevice, askedAt: Date(timeIntervalSince1970: 1_750_000_000)
        )
        entry.proposalState = state
        return entry
    }

    /// Each state is further on than every one before it, whichever copy is
    /// the base: an undo that landed isn't lost to the copy that says done,
    /// nor a redo to the one that says undone.
    @Test func ofTwoCopiesTheOneAskedMoreIsKept() throws {
        let undoing = try #require(Self.done.askedToUndo)
        let undone = undoing.undone(nil)
        let redoing = try #require(undone.askedToRedo)
        let again = redoing.done(AskPerformed("Lent.", undo: Self.shelf))
        let refusing = try #require(again.askedToUndo)
        let states: [AskProposalState?] = [
            nil, AskProposalState(.failed(nil)), AskProposalState(.performing), Self.done,
            undoing, undone, redoing, again, refusing, refusing.cameToNothing("Edited since.")
        ]
        // Closed unfinished is offered again, as a failure is.
        #expect(Entry.merging([copy(.init(.cancelled))], into: [copy(.init(.performing))]).map(\.proposalOutcome) == [.performing])
        #expect(Entry.merging([copy(.init(.cancelled))], into: [copy(nil)]).map(\.proposalOutcome) == [.cancelled])
        for (index, later) in states.enumerated() {
            for earlier in states[..<index] {
                #expect(Entry.merging([copy(later)], into: [copy(earlier)]).map(\.proposalState) == [later])
                #expect(Entry.merging([copy(earlier)], into: [copy(later)]).map(\.proposalState) == [later])
            }
        }
    }

    @Test func whatCameOfAnUndoSettlesOnlyTheUndoItCameOf() throws {
        let undoing = try #require(Self.done.askedToUndo)
        let undone = undoing.undone(nil)
        let entry = copy(undoing)
        #expect(Entry.settlingProposal(of: entry.id, with: undone, in: [entry])?.first?.proposalState == undone)
        // A copy that missed the undo being asked, its perform still out.
        #expect(Entry.settlingProposal(of: entry.id, with: undone, in: [copy(.init(.performing))])?.first?.proposalState == undone)
        // Not one that waits on something asked since, nor one that waits on nothing.
        #expect(Entry.settlingProposal(of: entry.id, with: undone, in: [copy(undone.askedToRedo)]) == nil)
        #expect(Entry.settlingProposal(of: entry.id, with: undone, in: [copy(Self.done)]) == nil)
    }

    /// What a hand-off says after its first word lands where it says more: a
    /// form that failed and then saved, and one that saved after it closed.
    /// Nothing lands on what finished.
    @Test func whatAHandOffFinishesWithLandsOnItsFirstWord() {
        let first: [AskProposalOutcome] = [.cancelled, .failed("No."), .declined]
        for outcome in first {
            #expect(Self.done.settles(AskProposalState(outcome)), "\(outcome)")
            #expect(!AskProposalState(.cancelled).settles(AskProposalState(outcome)), "\(outcome)")
        }
        #expect(AskProposalState(.failed("Still no.")).settles(AskProposalState(.failed("No."))))
        #expect(AskProposalState(.failed("No.")).settles(AskProposalState(.cancelled)))
        for outcome in [.confirmed(nil), .cancelled, .failed(nil)] as [AskProposalOutcome] {
            for settled in [Self.done, AskProposalState(.handedOff(nil))] {
                #expect(!AskProposalState(outcome).settles(settled), "\(outcome) on \(settled.outcome)")
            }
            #expect(!AskProposalState(outcome).settles(nil), "\(outcome)")
        }
    }

    // MARK: - On disk

    /// The undo goes through the file whole, and a damaged one costs the card
    /// its Undo and nothing else.
    @Test func theUndoIsKeptWithTheTurn() throws {
        let undoing = try #require(Self.done.askedToUndo)
        for state in [
            Self.done, undoing, undoing.undone("Back."), undoing.cameToNothing("Edited since."), undoing.cameToNothing(nil),
            Self.done.keepingItsUndo(in: UUID())
        ] {
            let read = try JSONDecoder().decode(Entry.self, from: JSONEncoder().encode(copy(state)))
            #expect(read.proposalState == state)
        }
        for damaged in [#"12"#, #"{"value":12,"kept":"x","asked":"x","line":[],"refusal":3}"#, "null"] {
            let turn = #"{"question":"q","proposalOutcome":{"confirmed":{"_0":"Lent."}},"proposalUndo":\#(damaged)}"#
            let read = try JSONDecoder().decode(Entry.self, from: Data(turn.utf8))
            #expect(read.proposalOutcome == .confirmed("Lent.") && read.proposalState?.canUndo == false, "\(damaged)")
        }
    }

    /// What 0.12.0 made of a turn's outcome, copied from it: its cases, and
    /// its rule for one it can't decode.
    private nonisolated enum OutcomeOf0120: Codable, Equatable {
        case confirmed(String?)
        case handedOff(String?)
        case declined
        case failed(String?)
        case performing
    }

    private nonisolated struct TurnOf0120: Decodable {
        let question: String
        let outcome: OutcomeOf0120?

        private enum CodingKeys: String, CodingKey { case question, proposalOutcome }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            question = try container.decode(String.self, forKey: .question)
            do {
                outcome = try container.decodeIfPresent(OutcomeOf0120.self, forKey: .proposalOutcome)
            } catch {
                outcome = .performing
            }
        }
    }

    /// A chat this version saves opens in the one before it: a change that
    /// stands reads as done, and one undone, or being undone, as one it can't
    /// tell about, whose card takes no tap. Neither is offered again.
    @Test func theVersionBeforeUndoOpensAChatThisOneSaved() throws {
        let undoing = try #require(Self.done.askedToUndo)
        let states = [
            Self.done, undoing, undoing.undone("Back."), undoing.cameToNothing("Edited since."),
            try #require(undoing.undone(nil).askedToRedo), Self.done.keepingItsUndo(in: UUID())
        ]
        let read = try JSONDecoder().decode([TurnOf0120].self, from: JSONEncoder().encode(states.map(copy)))
        #expect(read.map(\.outcome) == [
            .confirmed("Lent."), .performing, .performing, .confirmed("Lent."), .performing, .confirmed("Lent.")
        ])
        #expect(read.map(\.question) == states.map { _ in "Lend it?" })
    }

    /// And a chat with hand-offs in it: what finished in a sheet reads as done,
    /// what was opened as opened, and what was closed or is still open as one
    /// it can't tell about. Each keeps its card: the kind is the one it knows.
    @Test func theVersionBeforeSheetsReportedOpensAChatThisOneSaved() throws {
        let states = [
            AskProposalState(.performing), Self.done, AskProposalState(.cancelled), AskProposalState(.handedOff(nil)),
            AskProposalState(.failed("No."))
        ]
        let saved = try JSONEncoder().encode(states.map { copy($0, kind: .handOff) })
        let read = try JSONDecoder().decode([TurnOf0120].self, from: saved)
        #expect(read.map(\.outcome) == [.performing, .confirmed("Lent."), .performing, .handedOff(nil), .failed("No.")])
        let kinds = try #require(try JSONSerialization.jsonObject(with: saved) as? [[String: Any]]).map {
            (($0["answer"] as? [String: Any])?["proposal"] as? [String: Any])?["kind"] as? String
        }
        #expect(kinds == states.map { _ in "handOff" })
        #expect(try JSONDecoder().decode([Entry].self, from: saved).map(\.proposalState) == states)
    }
}
