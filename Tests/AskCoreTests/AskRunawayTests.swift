#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import Synchronization
import Testing

@testable import AskCore

/// Where an on-device runaway shows, and the clock that sees one that stalls
/// (#145, #151).
@Suite(.timeLimit(.minutes(1))) struct AskRunawayTests {
    // MARK: - Where it shows

    /// The answer, while no field after it has begun: decided structure is a
    /// runaway there, and what a partial holds back is not.
    @Test func aRunawayShowsInTheAnswerOnlyWhereItsStructureIsDecided() {
        for text in AskReplyResidueTests.decided.map(\.text) {
            #expect(AskRunaway.site(of: .answering(text)) == .answer, "\"\(text)\"")
        }
        for text in AskReplyResidueTests.undecided + AskReplyResidueTests.kept {
            #expect(AskRunaway.site(of: .answering(text)) == nil, "\"\(text)\"")
        }
    }

    /// Once a later field has begun, the model went on past the answer, and
    /// what its text holds is no runaway's.
    @Test func anAnswerALaterFieldFollowsIsNoRunaway() {
        let text = AskReplyResidueTests.closedWithACorner
        #expect(AskRunaway.site(of: .answering(text, kind: .pick)) == nil)
        #expect(AskRunaway.site(of: .answering(text, tiles: [])) == nil)
        #expect(AskRunaway.site(of: .answering(text, showsEveryMatch: false)) == nil)
        #expect(AskRunaway.site(of: .answering(text, followUps: [])) == nil)
    }

    /// The last follow-up, where a corner bracket the chip never opened runs
    /// into the reply's brackets, or a bracket runs into a token or a fence,
    /// or the token comes in its brackets. A bracket of the chip's own, or
    /// one whose meaning waits on what follows, is not one, and nor is a
    /// runaway in a follow-up before the last, which the model went on past.
    @Test func aRunawayShowsInTheLastFollowUpOnlyWhereItsStructureIsDecided() {
        for chip in [
            "どの本が一番古いですか？」]",
            "どの本が一番古いですか？」]}```json{",
            "どの道具が一番新しいですか？」]}ctrl46```jsonctrl46{",
            "Which is oldest?\"]}ctrl46",
            "Which is oldest?\"]}```",
            "Who？<ctrl46>"
        ] {
            #expect(AskRunaway.site(of: .answering("Two.", kind: .count, followUps: ["Which?", chip])) == .followUps, "\"\(chip)\"")
        }
        for chip in [
            "どの本が一番古いですか？」",
            "Which is oldest?\"]}",
            "Which came out in (1969, 1975]",
            "「雪国」]はどの棚",
            "Which ctrl keys did I map to ctrl46?",
            "Which has `」]}"
        ] {
            #expect(AskRunaway.site(of: .answering("Two.", kind: .count, followUps: ["Which?", chip])) == nil, "\"\(chip)\"")
        }
        #expect(AskRunaway.site(of: .answering("Two.", followUps: ["Which？」]}", "Wh"])) == nil)
    }

    /// **A stop keeps the chip a finished reply would have**: over every
    /// prefix of chips made at random from the pieces the cut reads, one the
    /// stop fires on, kept as a stopped reply keeps its last chip
    /// (`AskReplyReader.chipsFinishedBeforeTheCap(_:)`), is the chip the finished reply
    /// keeps, whatever the model wrote after it. Seeded, so a run that fails
    /// fails again.
    @Test func aStoppedChipIsTheFinishedChipWhateverFollows() {
        let pieces = [
            "本", "Which", "？", "?", " ", "」", "「", "\"", "]", "[", "}", "{", ",", "`", "```", "ctrl46",
            "<ctrl46>", "<ctr", "(1969, 1975]"
        ]
        var random = AskSeededRandom(seed: 158)
        var decided = 0
        for _ in 0..<600 {
            let chip = (0..<Int.random(in: 1...12, using: &random))
                .map { _ in pieces[Int.random(in: pieces.indices, using: &random)] }
                .joined()
            let finished = AskAnswer<AskNoRow>.cleanedFollowUps(["Which?", chip])
            for length in 0...chip.count {
                let prefix = String(chip.prefix(length))
                guard AskAnswer<AskNoRow>.whereTheReplysStructureBegins(in: Substring(prefix), finished: false) != nil
                else { continue }
                decided += 1
                let stopped = AskAnswer<AskNoRow>.cleanedFollowUps(
                    AskReplyReader.chipsFinishedBeforeTheCap(["Which?", prefix])
                )
                #expect(stopped == finished, "\"\(prefix)\" keeps \(stopped), \"\(chip)\" \(finished)")
            }
        }
        #expect(decided > 100)
    }

    // MARK: - The clock

    /// Whether a source was let go: its generation cancelled.
    private nonisolated final class LetGo: Sendable {
        private let value = Mutex(false)
        var happened: Bool { value.withLock { $0 } }
        func note() { value.withLock { $0 = true } }
    }

    /// A source the test feeds by hand, and whether it was let go.
    private func source() -> (
        stream: AsyncThrowingStream<AskReplySnapshot, any Error>,
        feed: AsyncThrowingStream<AskReplySnapshot, any Error>.Continuation,
        letGo: LetGo
    ) {
        let (stream, feed) = AsyncThrowingStream<AskReplySnapshot, any Error>.makeStream()
        let letGo = LetGo()
        feed.onTermination = { termination in
            if case .cancelled = termination { letGo.note() }
        }
        return (stream, feed, letGo)
    }

    /// The stall's length the watches below wait for, on a clock the test
    /// moves (`TestClock`), so a stall is the test's to make and a loaded
    /// run can't make one.
    private static let stall = AskRunaway.stall

    /// **A stall a runaway's ends the stream**: no snapshot for the stall's
    /// length after one the turn arms, so the stream finishes with what came,
    /// says it stalled, and lets the generation go, which cancels it. Short
    /// of the stall's length, it goes on.
    @Test func aStallTheTurnArmsEndsTheStreamAndLetsTheGenerationGo() async throws {
        let clock = TestClock()
        let (stream, feed, letGo) = source()
        let watched = AskRunaway.watching(stream, stallingAfter: Self.stall, on: AskClock(clock)) { _ in true }
        feed.yield(.answering("全部で8冊です。これは"))
        var seen: [String?] = []
        for try await snapshot in watched.stream {
            seen.append(snapshot.answer)
            clock.advance(by: Self.stall - .milliseconds(1))
            try await spin("the watch to wait again") { clock.sleepers == 1 }
            #expect(!watched.stalled())
            clock.advance(by: .milliseconds(1))
        }
        #expect(seen == ["全部で8冊です。これは"])
        #expect(watched.stalled())
        try await spin("the generation to be let go") { letGo.happened }
    }

    /// A stall after a snapshot the turn doesn't arm goes on, and the watch
    /// judges again once another snapshot comes: here one it arms, so that
    /// stall ends the stream.
    @Test func aStallTheTurnDoesNotArmGoesOnUntilOneItDoes() async throws {
        let clock = TestClock()
        let (stream, feed, _) = source()
        let watched = AskRunaway.watching(stream, stallingAfter: Self.stall, on: AskClock(clock)) { $0.answer != "" }
        feed.yield(.answering(""))
        var seen: [String?] = []
        for try await snapshot in watched.stream {
            seen.append(snapshot.answer)
            if seen.count == 1 {
                // Many stalls' length unarmed, then a snapshot it arms.
                clock.advance(by: Self.stall * 10)
                try await spin("the watch to wait again") { clock.sleepers == 1 }
                #expect(!watched.stalled())
                feed.yield(.answering("Two"))
            } else {
                clock.advance(by: Self.stall)
            }
        }
        #expect(seen == ["", "Two"])
        #expect(watched.stalled())
    }

    /// Before its first snapshot a stream is waiting on its tools, not
    /// stalled, and a stream that never stalls passes through as it is: its
    /// snapshots, its end and its error.
    @Test func aStreamThatNeverStallsPassesThroughAsItIs() async throws {
        let clock = TestClock()
        let (quiet, quietFeed, _) = source()
        let waiting = AskRunaway.watching(quiet, stallingAfter: Self.stall, on: AskClock(clock)) { _ in true }
        clock.advance(by: Self.stall * 10)
        try await spin("the watch to wait again") { clock.sleepers == 1 }
        quietFeed.finish()
        for try await _ in waiting.stream {}
        #expect(!waiting.stalled())

        let (stream, feed, _) = source()
        let watched = AskRunaway.watching(stream, stallingAfter: Self.stall, on: AskClock(clock)) { _ in true }
        feed.yield(.answering("One"))
        feed.yield(.answering("One two"))
        feed.finish(throwing: AskError.couldNotAnswer)
        var seen: [String?] = []
        do {
            for try await snapshot in watched.stream { seen.append(snapshot.answer) }
            Issue.record("the source's error never came")
        } catch {
            #expect(error as? AskError == .couldNotAnswer)
        }
        #expect(seen == ["One", "One two"])
        #expect(!watched.stalled())
    }

    /// A reader that lets the watched stream go lets the generation go too.
    @Test func lettingTheWatchedStreamGoLetsTheGenerationGo() async throws {
        let (stream, feed, letGo) = source()
        let stalled: @Sendable () -> Bool
        do {
            // Let go as the engine lets go of it: the stream and its reader
            // both gone.
            let watched = AskRunaway.watching(stream, stallingAfter: Self.stall, on: AskClock(TestClock())) { _ in true }
            stalled = watched.stalled
            feed.yield(.answering("One"))
            for try await _ in watched.stream { break }
        }
        try await spin("the generation to be let go") { letGo.happened }
        #expect(!stalled())
    }
}

#endif
