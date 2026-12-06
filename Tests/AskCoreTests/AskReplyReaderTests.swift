#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import Testing

@testable import AskCore

/// The reply reader, read as the engine reads a reply: what it draws of each
/// snapshot (`AskReplyReader.partial(_:)`), what the answer keeps of the
/// reply its stream ended on (`AskReplyReader.reply(_:)`), and what a turn an
/// earlier build saved reads back as (`AskReplyReader.readBack(_:)`).
@Suite(.timeLimit(.minutes(1))) struct AskReplyReaderTests {
    /// The answer a finished reply with `answer` as its field keeps.
    private func kept(_ answer: String) -> String {
        AskReplyReader.reply(AskReplySnapshot(
            answer: answer, questionKind: "lookup", showsEveryMatch: false, tiles: [], followUps: []
        )).text
    }

    // MARK: - #155: a key behind a bullet

    /// A key the model wrote behind a bullet or a heading marker is a key
    /// line once tidied, so the finished answer is tidied before it is cut,
    /// and the key never reaches the reader as a line of its own (#155).
    @Test(arguments: [
        "Two of them.\n- questionKind: other",
        "Two of them.\n* questionKind: other",
        "Two of them.\n• \"tiles\": [\"Abbey Road\"]",
        "Two of them.\n## followUps: [",
        "Two of them.\n  - questionKind: count"
    ])
    func aKeyBehindABulletIsCutFromAFinishedAnswer(_ answer: String) {
        #expect(kept(answer) == "Two of them.")
    }

    /// Its partials agree: a line that opens with a marker is held back
    /// until its words say whether it is a key, so nothing drawn is taken
    /// back when the answer lands (house rule 5).
    @Test func aPartialHoldsBackALineThatOpensWithAMarkerUntilItsWordsDecide() {
        #expect(AskReplyReader.partial("Two of them.\n- ") == "Two of them.")
        #expect(AskReplyReader.partial("Two of them.\n-") == "Two of them.")
        #expect(AskReplyReader.partial("Two of them.\n- quest") == "Two of them.")
        #expect(AskReplyReader.partial("Two of them.\n- questionKind: other") == "Two of them.")
        #expect(AskReplyReader.partial("Two of them.\n- Abbey") == "Two of them.\n- Abbey")
        #expect(AskReplyReader.partial("Two of them.\n-3 °C") == "Two of them.\n-3 °C")
        #expect(AskReplyReader.partial("## Records\nTwo") == "## Records\nTwo")
    }

    /// A list the model wrote is still the prose's, flattened as before.
    @Test func aListIsTheProses() {
        #expect(kept("Two:\n- Abbey Road\n- tiles of the cover") == "Two:\nAbbey Road\ntiles of the cover")
    }

    /// The finished answer as an earlier build saved it, tidied after its
    /// cut, reads back without the key line the tidy made.
    @Test func aKeyLineAnEarlierBuildsTidyMadeIsCutAsItReadsBack() {
        let read = AskReplyReader.readBack(AskReplyReader.SavedTurn<FakeRow>(
            text: "Two of them.\nquestionKind: other",
            answer: AskAnswer(text: "Two of them.\nquestionKind: other"),
            failureMessage: nil, failure: nil, failureIsRetryable: false, stopped: false, tier: .onDevice
        ))
        #expect(read.text == "Two of them.")
        #expect(read.answer?.text == "Two of them.")
    }

    // MARK: - Properties

    /// The pieces the random texts below are made of: what the cuts read,
    /// the markers the tidy strips and the shapes of #160.
    private static let pieces = [
        "本", "Two", " ", "\n", ",", "」", "「", "\"", "}", "{", "[", "]", "*", "**", "_", "`", "```", "ctrl46",
        "<ctrl46>", "questionKind:", "tiles\":", "tiles=", "=", "。", ". ", "？", "- ", "• ", "# ", "#", "-"
    ]

    /// `count` texts made at random from `pieces`, seeded, so a run that
    /// fails fails again.
    private static func texts(_ count: Int, seed: UInt64) -> [String] {
        var random = AskSeededRandom(seed: seed)
        return (0..<count).map { _ in
            (0..<Int.random(in: 1...16, using: &random))
                .map { _ in pieces[Int.random(in: pieces.indices, using: &random)] }
                .joined()
        }
    }

    /// **The partials only grow**: drawn in turn, each prefix's partial
    /// continues the one before it, past the emphasis markers the trim drops
    /// and draws again (house rule 5).
    @Test func thePartialsOnlyGrow() {
        for text in Self.texts(600, seed: 155) {
            var before = ""
            for length in 0...text.count {
                let drawn = AskReplyReader.partial(String(text.prefix(length))).replacing("*", with: "")
                #expect(drawn.hasPrefix(before), "\"\(drawn)\" doesn't continue \"\(before)\" in \"\(text)\"")
                before = drawn
            }
        }
    }

    /// **A read reads once**: the finished cut and the partial's leave what
    /// they kept as it was, and what the engine keeps of a finished reply, a
    /// truncated one and a partial is as a turn an earlier build saved reads
    /// back, so a turn this build saves reads back as saved even where a
    /// build that drops the stamp wrote it.
    @Test func whatTheReaderKeepsReadsBackAsItIs() {
        for text in Self.texts(600, seed: 160) {
            let finished = AskReplyReader.finished(text)
            #expect(AskReplyReader.finished(finished) == finished, "\"\(text)\" is cut again")
            let partial = AskReplyReader.partial(text)
            #expect(AskReplyReader.partial(partial) == partial, "\"\(text)\"'s partial is cut again")
            let answer = kept(text)
            #expect(AskReplyReader.finished(answer) == answer, "\"\(text)\"'s answer is cut again")
        }
    }
}

#endif
