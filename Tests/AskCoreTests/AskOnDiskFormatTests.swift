import Foundation
import Testing

@testable import AskCore

/// The thread's form on disk, pinned.
///
/// Every install holds turns written in it, in `ask-thread.json` and in each
/// filing under `threads/`, and the list of those filings in
/// `threads/index.json`; a build that writes or reads them differently
/// costs those readers their chats on the first launch after an update. So
/// the form changes only on purpose: a change here fails these tests, and the
/// fixtures (`AskOnDiskFormatFixtures`) change with it, in the same commit,
/// with a decoder that still reads the old form.
///
/// Pinned as JSON values, not bytes: `JSONEncoder` promises no key order, so
/// both sides are compared as what they parse to. The encoder is the one
/// `AskThreadStore.save(_:)` and the archive write with, as they make it:
/// dates as seconds since 2001, data as base64. The cases' associated values
/// are spelled as the compiler synthesizes them, `_0` for an unlabelled one,
/// and those keys are on disk.
@Suite(.hangBackstop) struct AskOnDiskFormatTests {

    nonisolated private struct Row: AskRow {
        let id: String
        let displayTitle: String
    }

    /// A proposal's payload, handed to AskKit as a value. One key, so its JSON
    /// has one order: the bytes are the ones the files 0.2.0's domains wrote
    /// hold, or the fixture's base64 changes.
    nonisolated private struct Lending: Encodable {
        let id: String
    }

    /// Three turns: one answered, from a photo, with a proposal the reader
    /// confirmed, one that failed with prose drawn, and one the reader
    /// thumbed down that handed its proposal to the app.
    private func thread() throws -> [AskThreadEntry<Row>] {
        let proposalID = try #require(UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF"))
        let handOffID = try #require(UUID(uuidString: "0E984725-C51C-4BF4-9960-E1C80E27ABA0"))
        return try [
            AskThreadEntry(
                question: "Which of my records are from 1969?",
                text: "Two: Abbey Road and Let It Be.",
                answer: AskAnswer(
                    text: "Two: Abbey Road and Let It Be.",
                    matches: [Row(id: "abbey-road", displayTitle: "Abbey Road"), Row(id: "let-it-be", displayTitle: "Let It Be")],
                    tiles: [Row(id: "abbey-road", displayTitle: "Abbey Road")],
                    followUps: ["Which is on vinyl?"],
                    questionKind: AskQuestionKind(rawValue: "which"),
                    isTruncated: false,
                    basis: "Both came out in 1969.",
                    encodedPayload: Data(#"{"shelf":2}"#.utf8),
                    proposal: AskProposal(
                        id: proposalID,
                        kind: .perform,
                        title: "Mark Abbey Road as lent",
                        detail: "To Sam, until Friday",
                        actionLabel: "Mark as lent",
                        systemImage: "arrow.up.forward.circle",
                        payload: Lending(id: "abbey-road")
                    ),
                    grounding: .toolCall
                ),
                tier: .privateCloud,
                askedAt: Date(timeIntervalSinceReferenceDate: 783_000_000.25),
                summarizedBefore: true,
                feedback: .positive,
                proposalOutcome: .confirmed("Marked Abbey Road as lent."),
                photo: AskQuestionPhoto(label: "A shelf of records", reference: "photo-1"),
                answerSawPhoto: true
            ),
            AskThreadEntry(
                question: "And the oldest?",
                text: "The oldest is",
                answer: nil,
                failureMessage: "You've reached today's limit.",
                failure: .quotaReached(resetDate: Date(timeIntervalSinceReferenceDate: 783_086_400)),
                failureIsRetryable: true,
                stopped: false,
                tier: .onDevice,
                askedAt: Date(timeIntervalSinceReferenceDate: 783_000_060.5)
            ),
            AskThreadEntry(
                question: "Can I add a note to Let It Be?",
                text: "Open it to add one.",
                answer: AskAnswer(
                    text: "Open it to add one.",
                    matches: [Row(id: "let-it-be", displayTitle: "Let It Be")],
                    proposal: AskProposal(
                        id: handOffID,
                        kind: .handOff,
                        title: "Add a note to Let It Be",
                        actionLabel: "Open"
                    )
                ),
                tier: .privateCloud,
                askedAt: Date(timeIntervalSinceReferenceDate: 783_000_120),
                feedback: .negative,
                proposalOutcome: .handedOff("Opened in the app.")
            )
        ]
    }

    /// The list of filings: one chat dated, one written before turns
    /// carried a date, and a chat whose deletion hasn't taken yet.
    private func index() throws -> AskThreadIndex {
        try AskThreadIndex(
            threads: [
                AskThreadSummary(
                    id: #require(UUID(uuidString: "8D7C6B5A-4E3F-4A1B-9C2D-0E1F2A3B4C5D")),
                    title: "Which of my records are from 1969?",
                    startedAt: Date(timeIntervalSinceReferenceDate: 783_000_000.25),
                    updatedAt: Date(timeIntervalSinceReferenceDate: 783_000_120),
                    turnCount: 3
                ),
                AskThreadSummary(
                    id: #require(UUID(uuidString: "1A2B3C4D-5E6F-4A8B-9C0D-1E2F3A4B5C6D")),
                    title: "What do I own?",
                    startedAt: nil,
                    updatedAt: Date(timeIntervalSinceReferenceDate: 782_000_000),
                    turnCount: 1
                )
            ],
            deleted: [#require(UUID(uuidString: "F1E2D3C4-B5A6-4978-8695-A4B3C2D1E0F9"))]
        )
    }

    /// Every failure a turn can be written with.
    private let failures: [AskError] = [
        .modelUnavailable(.offline),
        .couldNotAnswer,
        .couldNotReadData,
        .ungrounded,
        .refused,
        .privateCloudUnreachable,
        .contextTooLarge,
        .photosNotSupported,
        .requestNotSupported,
        .quotaReached(resetDate: Date(timeIntervalSinceReferenceDate: 783_086_400)),
        .quotaReached(resetDate: nil),
        .model(tag: "offline"),
        .stopped
    ]

    /// Every reason the model can be unavailable, as a failure holds it.
    /// Listed rather than taken from `allCases`, so the order of the cases
    /// in the source isn't pinned with them.
    private let unavailable: [AskError] = [
        .modelUnavailable(.appleIntelligenceOff),
        .modelUnavailable(.deviceNotEligible),
        .modelUnavailable(.modelNotReady),
        .modelUnavailable(.systemNotReady),
        .modelUnavailable(.languageNotSupported),
        .modelUnavailable(.notEntitled),
        .modelUnavailable(.offline),
        .modelUnavailable(.unknown)
    ]

    /// A thread as an earlier build wrote it, before turns carried a date,
    /// a verdict, an outcome, a photo or a typed failure, with a proposal
    /// from before proposals had a kind.
    private func olderThread() throws -> [AskThreadEntry<Row>] {
        try [
            AskThreadEntry(
                question: "Which records do I own?",
                text: "Rumours and Abbey Road.",
                answer: AskAnswer(
                    text: "Rumours and Abbey Road.",
                    matches: [Row(id: "rumours", displayTitle: "Rumours")],
                    proposal: AskProposal(
                        id: #require(UUID(uuidString: "3B2A1C0D-9E8F-4A7B-8C6D-5E4F3A2B1C0D")),
                        title: "Mark Rumours as lent",
                        actionLabel: "Mark as lent"
                    )
                ),
                tier: .onDevice
            ),
            AskThreadEntry(question: "And the oldest?", text: "", answer: nil, failureMessage: "Couldn't answer that.")
        ]
    }

    /// The list of filings as an earlier build wrote it, before deletions
    /// were remembered and before a summary had its first turn's date or a
    /// count of turns.
    private func olderIndex() throws -> AskThreadIndex {
        try AskThreadIndex(threads: [
            AskThreadSummary(
                id: #require(UUID(uuidString: "1A2B3C4D-5E6F-4A8B-9C0D-1E2F3A4B5C6D")),
                title: "What do I own?",
                startedAt: nil,
                updatedAt: Date(timeIntervalSinceReferenceDate: 782_000_000),
                turnCount: 0
            )
        ])
    }

    /// Every outcome a proposal can be written with, with its line and
    /// without.
    private let outcomes: [AskProposalOutcome] = [
        .confirmed("Marked Abbey Road as lent."),
        .confirmed(nil),
        .handedOff("Opened in the app."),
        .handedOff(nil),
        .cancelled,
        .declined,
        .failed("The library couldn't be reached."),
        .failed(nil),
        .performing,
        .undoing,
        .undone("Abbey Road is back on the shelf."),
        .undone(nil)
    ]

    /// Every grounding an answer can be written with. Listed rather than
    /// taken from `allCases`, so the order of the cases in the source isn't
    /// pinned with them.
    private let groundings: [AskGrounding] = [.toolCall, .appRetrieved, .followUp, .nothing]

    @Test func aThreadIsWrittenInThePinnedForm() throws {
        let written = try JSONEncoder().encode(thread())
        let pinned = try AskOnDiskFormatFixtures.turns(
            of: AskOnDiskFormatFixtures.thread, ids: AskOnDiskFormatFixtures.threadDerivedIDs
        )
        #expect(try canonical(written) == canonical(value: pinned))
    }

    @Test func thePinnedFormOfAThreadReadsBackWhole() throws {
        let data = Data(AskOnDiskFormatFixtures.thread.utf8)
        #expect(try JSONDecoder().decode([AskThreadEntry<Row>].self, from: data) == thread())
        // As the thread store reads it, entry by entry, with none dropped.
        let (entries, dropped, _) = try AskThreadStore<Row>.decodeEntries(from: data)
        #expect(entries == (try thread()))
        #expect(dropped == 0)
    }

    @Test func everyFailureIsWrittenInThePinnedForm() throws {
        let written = try JSONEncoder().encode(failures)
        #expect(try canonical(written) == canonical(Data(AskOnDiskFormatFixtures.failures.utf8)))
    }

    @Test func thePinnedFormOfEveryFailureReadsBack() throws {
        let data = Data(AskOnDiskFormatFixtures.failures.utf8)
        #expect(try JSONDecoder().decode([AskError].self, from: data) == failures)
    }

    @Test func everyReasonTheModelIsUnavailableIsWrittenInThePinnedForm() throws {
        let written = try JSONEncoder().encode(unavailable)
        #expect(try canonical(written) == canonical(Data(AskOnDiskFormatFixtures.unavailable.utf8)))
    }

    @Test func thePinnedFormOfEveryReasonTheModelIsUnavailableReadsBack() throws {
        let data = Data(AskOnDiskFormatFixtures.unavailable.utf8)
        #expect(try JSONDecoder().decode([AskError].self, from: data) == unavailable)
    }

    @Test func everyReasonTheModelCanBeUnavailableIsPinned() {
        // A reason added is written in a form nothing pins until it is here.
        let pinned = Set(unavailable.compactMap { failure -> AskUnavailability? in
            guard case .modelUnavailable(let reason) = failure else { return nil }
            return reason
        })
        #expect(pinned == Set(AskUnavailability.allCases))
    }

    /// A reason a later build wrote, which this build has no case for, reads
    /// back as one it can't name, inside a failure and inside a turn.
    @Test func aReasonALaterBuildWroteReadsAsUnknown() throws {
        #expect(try JSONDecoder().decode(AskUnavailability.self, from: Data(#""pausedForMaintenance""#.utf8)) == .unknown)
        let written = try #require(String(bytes: JSONEncoder().encode(AskError.modelUnavailable(.offline)), encoding: .utf8))
        let later = Data(written.replacingOccurrences(of: "offline", with: "pausedForMaintenance").utf8)
        #expect(try JSONDecoder().decode(AskError.self, from: later) == .modelUnavailable(.unknown))
        let entry = AskThreadEntry<Row>(
            question: "q", text: "", answer: nil, failureMessage: "Paused.", failure: .modelUnavailable(.offline),
            tier: .onDevice
        )
        let turn = try #require(String(bytes: JSONEncoder().encode(entry), encoding: .utf8))
        let read = try JSONDecoder().decode(
            AskThreadEntry<Row>.self, from: Data(turn.replacingOccurrences(of: "offline", with: "pausedForMaintenance").utf8)
        )
        #expect(read.failure == .modelUnavailable(.unknown))
        #expect(read.failureMessage == "Paused.")
    }

    /// An outcome a later build wrote, which this build has no case for,
    /// reads back as a perform nothing has answered, whose card takes no tap,
    /// and so does one that won't decode at all. Read as no outcome, the
    /// newest turn's card would offer again an action that may have run.
    @Test func anOutcomeALaterBuildWroteReadsAsPerforming() throws {
        let proposalID = try #require(UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF"))
        let entry = AskThreadEntry<Row>(
            question: "Can I lend Abbey Road to Sam?",
            text: "Abbey Road is on your shelf.",
            answer: AskAnswer(
                text: "Abbey Road is on your shelf.",
                proposal: AskProposal(id: proposalID, title: "Mark Abbey Road as lent", actionLabel: "Mark as lent")
            ),
            tier: .privateCloud,
            askedAt: Date(timeIntervalSinceReferenceDate: 783_000_300.5),
            proposalOutcome: .confirmed("Lent to Sam.")
        )
        let turn = try #require(String(bytes: JSONEncoder().encode([entry]), encoding: .utf8))
        #expect(turn.contains(#""confirmed""#))
        let later = Data(turn.replacingOccurrences(of: #""confirmed""#, with: #""scheduled""#).utf8)
        let (entries, dropped, _) = try AskThreadStore<Row>.decodeEntries(from: later)
        #expect(dropped == 0)
        #expect(entries.map(\.proposalOutcome) == [.performing])
        #expect(entries.map(\.question) == [entry.question])
        #expect(entries.first?.answer == entry.answer)

        let damaged = try JSONDecoder().decode(
            AskThreadEntry<Row>.self, from: Data(#"{"question":"q","proposalOutcome":12}"#.utf8)
        )
        #expect(damaged.proposalOutcome == .performing)
        // No outcome written is still none: the card asks.
        for absent in [#"{"question":"q"}"#, #"{"question":"q","proposalOutcome":null}"#] {
            #expect(try JSONDecoder().decode(AskThreadEntry<Row>.self, from: Data(absent.utf8)).proposalOutcome == nil)
        }
    }

    @Test func aThreadAnEarlierBuildWroteReadsBackWhole() throws {
        let data = Data(AskOnDiskFormatFixtures.olderThread.utf8)
        let (entries, dropped, _) = try AskThreadStore<Row>.decodeEntries(from: data)
        #expect(entries == (try olderThread()))
        #expect(dropped == 0)
    }

    @Test func aListOfFilingsAnEarlierBuildWroteReadsBack() throws {
        let data = Data(AskOnDiskFormatFixtures.olderIndex.utf8)
        #expect(try JSONDecoder().decode(AskThreadIndex.self, from: data) == olderIndex())
    }

    @Test func theListOfFilingsIsWrittenInThePinnedForm() throws {
        let written = try JSONEncoder().encode(index())
        #expect(try canonical(written) == canonical(Data(AskOnDiskFormatFixtures.index.utf8)))
    }

    @Test func thePinnedFormOfTheListOfFilingsReadsBack() throws {
        let data = Data(AskOnDiskFormatFixtures.index.utf8)
        #expect(try JSONDecoder().decode(AskThreadIndex.self, from: data) == index())
    }

    @Test func everyProposalOutcomeIsWrittenInThePinnedForm() throws {
        let written = try JSONEncoder().encode(outcomes)
        #expect(try canonical(written) == canonical(Data(AskOnDiskFormatFixtures.outcomes.utf8)))
    }

    @Test func thePinnedFormOfEveryProposalOutcomeReadsBack() throws {
        let data = Data(AskOnDiskFormatFixtures.outcomes.utf8)
        #expect(try JSONDecoder().decode([AskProposalOutcome].self, from: data) == outcomes)
    }

    /// Every form a turn's undo record is written in.
    private let undos: [AskUndoRecord] = {
        let value = Data(#"{"was":"office"}"#.utf8), file = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")
        return [
            AskUndoRecord(value: value),
            AskUndoRecord(value: value, asked: 1, line: "Marked Abbey Road as lent."),
            AskUndoRecord(value: nil, asked: 1),
            AskUndoRecord(value: value, asked: 1, refusal: .init(line: "Abbey Road was moved since.")),
            AskUndoRecord(value: value, asked: 1, refusal: .init(line: nil)),
            AskUndoRecord(value: nil, kept: file),
            AskUndoRecord(value: nil, kept: file, asked: 1, line: "Marked Abbey Road as lent.")
        ]
    }()

    @Test func everyUndoIsWrittenInThePinnedFormAndReadsBack() throws {
        let pinned = Data(AskOnDiskFormatFixtures.undos.utf8)
        #expect(try canonical(JSONEncoder().encode(undos)) == canonical(pinned))
        #expect(try JSONDecoder().decode([AskUndoRecord].self, from: pinned) == undos)
    }

    /// Under its own key, and only on a turn that has one, so the file of a
    /// host with no undo is as it was.
    @Test func aTurnsUndoIsUnderItsOwnKeyAndOnlyWhereThereIsOne() throws {
        var entry = AskThreadEntry<Row>(question: "q", text: "", answer: nil, proposalOutcome: .confirmed("Lent."))
        #expect(try !#require(String(bytes: JSONEncoder().encode(entry), encoding: .utf8)).contains("proposalUndo"))
        entry.proposalState = AskProposalState(.confirmed("Lent."), undo: undos[0])
        let written = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as? [String: Any])
        #expect(written["proposalUndo"] is [String: Any])
    }

    /// What a question asked for beside its turn's change is under its own key, and
    /// only on a turn that has some. A turn whose changes this build can't read is
    /// read without them.
    @Test func whatATurnLeftToComeIsUnderItsOwnKeyAndOnlyWhereThereIsSome() throws {
        var entry = AskThreadEntry<Row>(question: "q", text: "", answer: nil)
        #expect(try !canonical(JSONEncoder().encode(entry)).contains("further"))
        entry.further = AskFurtherChanges(next: ["rate Emma"], leftOut: ["clear it"])
        var written = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as? [String: Any])
        #expect(try canonical(value: #require(written["further"])) == canonical(Data(#"{"leftOut": ["clear it"], "next": ["rate Emma"]}"#.utf8)))
        func read() throws -> AskThreadEntry<Row> {
            try JSONDecoder().decode(AskThreadEntry<Row>.self, from: JSONSerialization.data(withJSONObject: written))
        }
        #expect(try read() == entry)
        written["further"] = "both"
        #expect(try read().further == nil && read().question == "q")
    }

    /// A proposal whose perform hadn't returned when its turn was written: an
    /// entry in the form `performing` added, written with its id beside it and
    /// read back as it is, while the forms written before it read as they did
    /// (`aThreadAnEarlierBuildWroteReadsBackWhole`).
    @Test func aProposalInFlightIsWrittenInThePinnedFormAndReadsBack() throws {
        let proposalID = try #require(UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF"))
        let entry = AskThreadEntry<Row>(
            question: "Can I lend Abbey Road to Sam?",
            text: "Abbey Road is on your shelf.",
            answer: AskAnswer(
                text: "Abbey Road is on your shelf.",
                proposal: AskProposal(id: proposalID, title: "Mark Abbey Road as lent", actionLabel: "Mark as lent")
            ),
            tier: .privateCloud,
            askedAt: Date(timeIntervalSinceReferenceDate: 783_000_300.5),
            proposalOutcome: .performing
        )
        let fixture = Data(AskOnDiskFormatFixtures.proposalInFlight.utf8)
        let pinned = try AskOnDiskFormatFixtures.turns(
            of: AskOnDiskFormatFixtures.proposalInFlight, ids: AskOnDiskFormatFixtures.proposalInFlightDerivedIDs
        )
        #expect(try canonical(JSONEncoder().encode([entry])) == canonical(value: pinned))
        let (entries, dropped, _) = try AskThreadStore<Row>.decodeEntries(from: fixture)
        #expect(entries == [entry])
        #expect(dropped == 0)
    }

    @Test func everyGroundingIsWrittenInThePinnedForm() throws {
        let written = try JSONEncoder().encode(groundings)
        #expect(try canonical(written) == canonical(Data(AskOnDiskFormatFixtures.groundings.utf8)))
    }

    @Test func thePinnedFormOfEveryGroundingReadsBack() throws {
        let data = Data(AskOnDiskFormatFixtures.groundings.utf8)
        #expect(try JSONDecoder().decode([AskGrounding].self, from: data) == groundings)
    }

    @Test func everyGroundingIsPinned() {
        // A grounding added is written in a form nothing pins until it is here.
        #expect(Set(groundings) == Set(AskGrounding.allCases))
    }

    /// A model's follow-ups a build saved before the residue cut read back
    /// without what the reply's structure left after a question, so the
    /// chips under a chat's last turn don't draw it or send it back. Their
    /// Markdown isn't read again: a clean chip holding text that reads as
    /// Markdown reads back as it was saved. Read, written and read again, as
    /// a launch and a save do, every chip is as the first read left it. A
    /// domain's own answer has no tier, and its follow-up reads back as the
    /// domain gave it.
    @Test func aModelsFollowUpsReadBackWithoutTheRepliesResidueAndThenAsTheyWere() throws {
        let data = Data(AskOnDiskFormatFixtures.followUpsAsSaved.utf8)
        let (entries, dropped, _) = try AskThreadStore<Row>.decodeEntries(from: data)
        #expect(dropped == 0)
        let read = [
            ["「どの本が一番古いですか？」", "Which is on vinyl?"],
            ["Which *rare* ones are R&amp;B?", "1. Which came out first?"],
            ["Show all records]}"]
        ]
        #expect(entries.map { $0.answer?.followUps ?? [] } == read)
        let written = try JSONEncoder().encode(entries)
        let (again, _, _) = try AskThreadStore<Row>.decodeEntries(from: written)
        #expect(again.map { $0.answer?.followUps ?? [] } == read)
        #expect(again == entries)
        // Plain already, they read back as they were written.
        let (current, _, _) = try AskThreadStore<Row>.decodeEntries(from: Data(AskOnDiskFormatFixtures.thread.utf8))
        #expect(current == (try thread()))
    }

    #if canImport(FoundationModels) && !os(tvOS)
    /// The prose of a model's turn, as a build before the prose's residue cut
    /// saved it, with no stamp, reads back as the reader would have read it
    /// (`AskReplyReader.readBack`): a turn that didn't finish as this build
    /// would have drawn its last partial, without what the reply's structure
    /// left after it, in the turn's `text` and the answer's alike, so a
    /// restored chat doesn't show it above "Answer cut short"; a finished
    /// answer cut as a finished reply is (#155); and a truncated answer that
    /// is all structure as a turn that failed before its first words, which
    /// offers Try Again. Read, written and read again, as a launch and a save
    /// do, every turn is as the first read left it. A domain's own answer
    /// reads back as saved.
    @Test func theProseOfAModelsTurnAnEarlierBuildSavedReadsBackWithoutTheRepliesResidue() throws {
        let data = Data(AskOnDiskFormatFixtures.truncatedAsSaved.utf8)
        let (entries, dropped, _) = try AskThreadStore<Row>.decodeEntries(from: data)
        #expect(dropped == 0)
        let read = [
            "どの本が最も人気があるか知りたいですか？",
            "どの**本**が最も人気があるか知りたいですか？",
            "これらは特定の用途に使われる可能性があります。",
            "これらの道具は彼が所有するもののひとつです。",
            "次の質問は、「どれが古い？」と、「どれが新しい？」です。",
            "これです。",
            "",
            "これらは特定の用途に使われる可能性があります。",
            "これです。」}ctrl46"
        ]
        #expect(entries.map(\.text) == read)
        #expect(entries.map { $0.answer?.text } == read.enumerated().map { [5, 6].contains($0.offset) ? nil : $0.element })
        // Nothing else of a turn changes, but for the answer that was all
        // structure, which is now a failure.
        #expect(entries.map(\.stopped) == [false, false, false, false, true, false, false, false, false])
        #expect(entries.map { $0.answer?.isTruncated } == [true, true, true, true, true, nil, nil, false, true])
        #expect(entries[5].failure == .contextTooLarge)
        #expect(entries[6].failure == .couldNotAnswer)
        #expect(entries[6].failureIsRetryable)
        #expect(entries.allSatisfy { $0.replyReader == AskReplyReader.version })

        let written = try JSONEncoder().encode(entries)
        let (again, _, _) = try AskThreadStore<Row>.decodeEntries(from: written)
        #expect(again == entries)
    }

    /// An answer an earlier build saved with no prose before the reply's
    /// structure reads back as a turn that failed before its first words: a
    /// truncated one the reader stopped as a stop, and a finished one as
    /// one the app couldn't answer, as the engine fails an empty reply. One
    /// that carries a proposal reads back as saved, its card and what the
    /// reader did with it kept. None is handed to the next question.
    @Test func anAnswerAnEarlierBuildSavedThatIsAllStructureReadsBackAsAFailure() throws {
        let data = Data(AskOnDiskFormatFixtures.allStructureAsSaved.utf8)
        let (entries, dropped, _) = try AskThreadStore<Row>.decodeEntries(from: data)
        #expect(dropped == 0)
        #expect(entries.map(\.text) == ["", "", "」}<ctrl46>"])
        #expect(entries.map { $0.answer?.text } == [nil, nil, "」}<ctrl46>"])
        #expect(entries.map(\.failure) == [.stopped, .couldNotAnswer, nil])
        #expect(entries.map(\.stopped) == [true, false, false])
        #expect(entries.map(\.failureIsRetryable) == [true, true, false])
        #expect(entries[2].answer?.proposal?.title == "Mark Abbey Road as lent")
        #expect(entries[2].proposalOutcome == .confirmed("Marked Abbey Road as lent."))
        #expect(AskContinuation.tail(from: entries) { _ in [] }.isEmpty)
    }

    /// A chat's next question is asked over a recap that carries none of what
    /// the reply's structure left in an answer an earlier build saved: every
    /// answer is cut as it reads back, and an answer that was all structure
    /// reads back as a failure, which enters no recap.
    @Test func aRecapOfAChatAnEarlierBuildSavedCarriesNoneOfTheRepliesResidue() throws {
        let data = Data(AskOnDiskFormatFixtures.truncatedAsSaved.utf8)
        let (entries, _, _) = try AskThreadStore<Row>.decodeEntries(from: data)
        let recaps = entries.map { entry in AskContinuation.tail(from: [entry]) { _ in [] }.map(\.answer) }
        #expect(recaps == [
            ["どの本が最も人気があるか知りたいですか？"],
            ["どの**本**が最も人気があるか知りたいですか？"],
            ["これらは特定の用途に使われる可能性があります。"],
            ["これらの道具は彼が所有するもののひとつです。"],
            ["次の質問は、「どれが古い？」と、「どれが新しい？」です。"],
            [],
            [],
            ["これらは特定の用途に使われる可能性があります。"],
            []
        ])
    }
    #endif

    /// A turn the reader stamped reads back byte for byte: a reader read it
    /// once, so nothing is cut again, whatever in it reads as the reply's
    /// structure, a chip's included, and written again it is the same JSON.
    /// A newer build's stamp reads the same way, and is written back as it
    /// was.
    @Test func aStampedTurnReadsBackAsItWasSaved() throws {
        let data = Data(AskOnDiskFormatFixtures.stampedAsSaved.utf8)
        let (entries, dropped, _) = try AskThreadStore<Row>.decodeEntries(from: data)
        #expect(dropped == 0)
        #expect(entries.map(\.text) == [
            "これらは特定の用途に使われる可能性があります。\n\nquestionKind:",
            "」}<ctrl46>",
            "これです。}ctrl46",
            "これです。」}ctrl46"
        ])
        #expect(entries[0].answer?.followUps == ["「どの本が一番古いですか？」]}<ctrl46>}"])
        #expect(entries[1].answer?.isTruncated == true)
        #expect(entries.map(\.replyReader) == [1, 1, 1, 2])
        // Written again with the stamps and the prose they were read with.
        let written = try JSONEncoder().encode(entries)
        let turns = try #require(JSONSerialization.jsonObject(with: written) as? [[String: Any]])
        #expect(turns.map { $0["replyReader"] as? Int } == [1, 1, 1, 2])
        #expect(turns.map { $0["text"] as? String } == entries.map(\.text))
        let (again, _, _) = try AskThreadStore<Row>.decodeEntries(from: written)
        #expect(again == entries)
    }

    /// A stamp this build can't read costs only itself: the turn is kept, and
    /// read as one with no stamp.
    @Test func aStampThisBuildCantReadReadsAsNone() throws {
        let json = #"[{"question": "q", "replyReader": "two", "text": "これです。}ctrl46", "tier": "onDevice"}]"#
        let (entries, dropped, _) = try AskThreadStore<Row>.decodeEntries(from: Data(json.utf8))
        #expect(dropped == 0)
        #expect(entries.map(\.text) == ["これです。"])
        #expect(entries.map(\.replyReader) == [AskReplyReader.version])
    }

    /// A turn with no stamp is read once: written again, it carries the
    /// stamp and reads back as the first read left it, and written by a build
    /// before the stamp, which leaves it out, the read finds nothing more to
    /// cut. The pinned thread, every turn of it clean, reads back the same
    /// with its stamps or without them.
    @Test func aTurnWithNoStampIsReadOnce() throws {
        for fixture in [
            AskOnDiskFormatFixtures.truncatedAsSaved, AskOnDiskFormatFixtures.followUpsAsSaved,
            AskOnDiskFormatFixtures.allStructureAsSaved, AskOnDiskFormatFixtures.thread
        ] {
            let unstamped = try withoutStamps(Data(fixture.utf8))
            let (entries, _, _) = try AskThreadStore<Row>.decodeEntries(from: unstamped)
            let (stamped, _, _) = try AskThreadStore<Row>.decodeEntries(from: JSONEncoder().encode(entries))
            #expect(stamped == entries)
            let (readAgain, _, _) = try AskThreadStore<Row>.decodeEntries(
                from: withoutStamps(JSONEncoder().encode(entries))
            )
            #expect(readAgain == entries)
        }
        let (current, _, _) = try AskThreadStore<Row>.decodeEntries(
            from: withoutStamps(Data(AskOnDiskFormatFixtures.thread.utf8))
        )
        #expect(current == (try thread()))
    }

    /// `data`, a thread's JSON, with no turn's stamp, as a build before the
    /// stamp wrote it.
    private func withoutStamps(_ data: Data) throws -> Data {
        let turns = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        return try JSONSerialization.data(withJSONObject: turns.map { $0.filter { $0.key != "replyReader" } })
    }

    /// An answer written before answers recorded what grounded them reads as
    /// recording nothing, and so does one written with none: the field is
    /// left out, never written as null.
    @Test func anAnswerWrittenWithoutAGroundingReadsAsNone() throws {
        let (older, dropped, _) = try AskThreadStore<Row>.decodeEntries(from: Data(AskOnDiskFormatFixtures.olderThread.utf8))
        #expect(older.first?.answer != nil)
        #expect(older.first?.answer?.grounding == nil)
        #expect(dropped == 0)

        let (current, _, _) = try AskThreadStore<Row>.decodeEntries(from: Data(AskOnDiskFormatFixtures.thread.utf8))
        #expect(current.map { $0.answer?.grounding } == [.toolCall, nil, nil])
        let written = try #require(String(bytes: JSONEncoder().encode(thread()[2]), encoding: .utf8))
        #expect(!written.contains("grounding"))
    }

    /// The actions to choose from are under their own key, and only on an answer
    /// that has some. An answer whose choices this build can't read is read
    /// without them, and not lost for it.
    @Test func whatAnAnswerOffersToChooseFromIsWrittenInThePinnedFormAndReadsBack() throws {
        let offered = [
            AskActionChoice(title: "Mark as Lent: Dune", systemImage: "person", action: "lend", thing: "Dune", isFirstOfSeveral: false),
            AskActionChoice(title: "Sort by Author", systemImage: "arrow.up.arrow.down", action: "sort", thing: "", isFirstOfSeveral: true)
        ]
        var answer = AskAnswer<Row>(text: "Did you mean one of these?")
        #expect(try !canonical(JSONEncoder().encode(answer)).contains("choices"))
        answer.choices = offered
        var written = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(answer)) as? [String: Any])
        #expect(try canonical(value: #require(written["choices"])) == canonical(Data(AskOnDiskFormatFixtures.choices.utf8)))
        #expect(try JSONDecoder().decode(AskAnswer<Row>.self, from: JSONSerialization.data(withJSONObject: written)).choices == offered)
        written["choices"] = [["title": "Lend"]]
        let read = try JSONDecoder().decode(AskAnswer<Row>.self, from: JSONSerialization.data(withJSONObject: written))
        #expect(read.choices == nil && read.text == answer.text)
    }

    /// The JSON value `data` holds, written one way: keys sorted, indented.
    private func canonical(_ data: Data) throws -> String {
        try canonical(value: JSONSerialization.jsonObject(with: data))
    }

    private func canonical(value: Any) throws -> String {
        let written = try JSONSerialization.data(
            withJSONObject: value, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        )
        return try #require(String(bytes: written, encoding: .utf8))
    }
}
