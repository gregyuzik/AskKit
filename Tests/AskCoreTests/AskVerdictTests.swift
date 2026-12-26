#if canImport(FoundationModels) && !os(tvOS)

import Testing
@testable import AskCore

/// **The verdict, asked directly** (house rule 2): what grounds an answer,
/// what the domain's policy keeps, and that the prose a stream draws is prose
/// the finished answer's verdict keeps.
struct AskVerdictTests {
    private func verdict(
        _ policy: AskGroundingPolicy = .retrieval, appRetrieved: Bool = false, isFollowUp: Bool = false
    ) -> AskVerdict {
        AskVerdict(policy: policy, appRetrieved: appRetrieved, isFollowUp: isFollowUp)
    }

    /// Prose waits for its grounding unless nothing could discard it: the app
    /// retrieved for it, or the policy keeps it ungrounded. A follow-up waits
    /// too, since its verdict can still fail.
    @Test func proseWaitsForItsGroundingUnlessNothingCouldDiscardIt() {
        for policy in [AskGroundingPolicy.retrieval, .toolCall] {
            #expect(!verdict(policy).startsGrounded)
            #expect(!verdict(policy, isFollowUp: true).startsGrounded)
            #expect(verdict(policy, appRetrieved: true).startsGrounded)
            #expect(!verdict(policy).keeps(grounded: false))
            #expect(verdict(policy).keeps(grounded: true))
        }
        #expect(verdict(.notRequired).startsGrounded)
        #expect(verdict(.notRequired).keeps(grounded: false))
    }

    /// Naming a row, or having read one with no call counted, grounds a
    /// follow-up alone: a first question's prose names a title the model may
    /// have made up.
    @Test func onlyAFollowUpIsGroundedByTheThreadsRows() {
        let rows = FakeRow.six
        let named = "Try Rumours."
        #expect(!verdict().isGrounded(named, calls: 0, turnRows: rows, rows: rows))
        #expect(verdict(isFollowUp: true).isGrounded(named, calls: 0, turnRows: [], rows: rows))
        #expect(verdict(isFollowUp: true).isGrounded("Two.", calls: 0, turnRows: rows, rows: rows))
        #expect(!verdict(isFollowUp: true).isGrounded("Two.", calls: 0, turnRows: [], rows: rows))
        #expect(verdict().isGrounded("Two.", calls: 1, turnRows: [FakeRow](), rows: []))
        #expect(verdict(appRetrieved: true).isGrounded("Two.", calls: 0, turnRows: [FakeRow](), rows: []))
    }

    /// What the log and the answer record: the app's search over a call, a
    /// call over the thread, and the thread only where the verdict passed.
    @Test func anAnswerRecordsWhatGroundedIt() {
        #expect(verdict(appRetrieved: true).source(calls: 2, isGrounded: true) == .appRetrieved)
        #expect(verdict(isFollowUp: true).source(calls: 1, isGrounded: true) == .toolCall)
        #expect(verdict(isFollowUp: true).source(calls: 0, isGrounded: true) == .followUp)
        #expect(verdict(isFollowUp: true).source(calls: 0, isGrounded: false) == .nothing)
        #expect(verdict(.notRequired).source(calls: 0, isGrounded: false) == .nothing)
    }

    /// **No prefix of an answer draws unless the whole answer is kept.** Every
    /// place a stream can cut these, "Go" at a partial's end that goes on as
    /// "Gothic" among them, is asked as a snapshot is.
    @Test func noPartialLatchesForAnAnswerTheVerdictWouldDiscard() {
        let rows = FakeRow.six
        let followUp = verdict(isFollowUp: true)
        for (answer, isKept) in [
            ("You might like Gothic novels.", false),
            ("Good question, but nothing here fits.", false),
            ("You might like Go, the quiet one.", true),
            ("Rumours came after Gothic novels did.", true)
        ] {
            #expect(followUp.isGrounded(answer, calls: 0, turnRows: [], rows: rows) == isKept, "\(answer)")
            let latched = answer.indices.contains { end in
                followUp.latches(on: String(answer[..<end]), called: false, turnRows: [], threadRows: rows)
            }
            #expect(latched == isKept, "\(answer)")
        }
        #expect(!followUp.latches(on: nil, called: false, turnRows: [], threadRows: rows))
        #expect(!verdict().latches(on: "Rumours, then", called: false, turnRows: rows, threadRows: rows))
        #expect(verdict().latches(on: nil, called: true, turnRows: [FakeRow](), threadRows: []))
    }
}

#endif
