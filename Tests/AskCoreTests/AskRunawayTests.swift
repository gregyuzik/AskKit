#if canImport(FoundationModels) && !os(tvOS)

import Foundation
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
}

#endif
