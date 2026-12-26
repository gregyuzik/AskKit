#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import Testing

@testable import AskCore

/// The reply reader, read as the engine reads a reply: what it draws of each
/// snapshot (`AskReplyReader.partial(_:)`), what the answer keeps of the
/// reply its stream ended on (`AskReplyReader.reply(_:stoppedAt:)`), and what a turn an
/// earlier build saved reads back as (`AskReplyReader.readBack(_:)`).
@Suite(.hangBackstop) struct AskReplyReaderTests {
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

    // MARK: - #160: the shapes the cut missed

    /// What the on-device model wrote after its prose once it lost its place
    /// in the reply, in #145's and #160's runs, and the prose before it: a
    /// bare `{` or `[` after a sentence's end, a key written with `=`, a
    /// fence the cut read as a code span, a `]` before the reply's brace,
    /// and a `}` or `]` that closes nothing at a field's end after a
    /// sentence's. Each is cut from a finished answer, from a partial, and
    /// from a reply the token cap cut there, which reads as finished.
    nonisolated static let missed: [(text: String, prose: String)] = [
        ("この道具は木工の作業に用いられます。{", "この道具は木工の作業に用いられます。"),
        ("오래된 디자인을 유지하고 있습니다. {", "오래된 디자인을 유지하고 있습니다."),
        ("The rest were also published earlier than that year. {", "The rest were also published earlier than that year."),
        ("すべての道具について説明しています。tiles=[", "すべての道具について説明しています。"),
        ("これらは彼が所有している**本**の一部です。questionKind=", "これらは彼が所有している**本**の一部です。"),
        ("すべてのアイテムが**記録**、**本**に分類されます。[", "すべてのアイテムが**記録**、**本**に分類されます。"),
        ("**showsEveryMatch**はfalseです。\n[", "**showsEveryMatch**はfalseです。"),
        ("確認したいですか？」{\"tiles\": [", "確認したいですか？"),
        ("また、他にどんな服がありますか？}", "また、他にどんな服がありますか？"),
        ("リストをすべて確認できますか？]", "リストをすべて確認できますか？"),
        ("Which of them is the oldest?}", "Which of them is the oldest?"),
        ("リストをすべて確認できますか？}```jsonctrl46```}ctrl46{", "リストをすべて確認できますか？"),
        ("確認できますか？]}<ctrl46>```json<ctrl46>{", "確認できますか？")
    ]

    @Test(arguments: missed) func aShapeTheCutMissedIsCut(_ text: String, prose: String) {
        #expect(kept(text) == prose)
        #expect(AskReplyReader.partial(text) == prose)
        var capped = AskReplySnapshot(answer: text)
        capped.reachedTokenCap = true
        let reading = AskReplyReader.reply(capped)
        #expect(reading.text == prose)
        #expect(!reading.isTruncated)
    }

    /// Prose that only looks like those shapes is the prose's: a brace or a
    /// bracket that opens words, one a sentence's end doesn't come before,
    /// a key's name as a word, and a mark at a field's end after a word.
    @Test(arguments: [
        "Done. {name} is the placeholder.",
        "Use the template {name}.",
        "It sold out. [Remastered] came later.",
        "See the note. [1]",
        "Only (1969, 1975] counts.",
        "Done. tiles are blue.",
        "Set it in v1.tiles=3 first.",
        "Done.{name} is the placeholder.",
        "The set is {1, 2}",
        "Press } to close.",
        "Type `}```json` to see it."
    ])
    func proseThatOnlyLooksLikeAMissedShapeIsKept(_ text: String) {
        #expect(kept(text) == text)
        #expect(AskReplyReader.partial(text) == text)
    }

    /// A `]` or `}` that closes nothing at a finished field's end after a
    /// word is the prose's, though a partial holds it back until what
    /// follows decides.
    @Test func aBracketAfterAWordAtAFieldsEndIsTheProses() {
        #expect(kept("Between 1969 and 1975]") == "Between 1969 and 1975]")
        #expect(kept("A brace }") == "A brace }")
        #expect(AskReplyReader.partial("Between 1969 and 1975]") == "Between 1969 and 1975")
    }

    // MARK: - A stopped reply (`AskRunaway`)

    /// **A reply stopped where its structure showed reads as one the cap
    /// ended there**: stopped in its answer, the prose before the structure,
    /// finished, with no kind, tiles or follow-ups, which the model never
    /// began, and ended short; stopped in its last follow-up, a finished
    /// answer with the follow-ups the model finished, the last cut where its
    /// structure began.
    @Test func aStopForItsStructureReadsAsTheCapThere() {
        let inTheAnswer = AskReplyReader.reply(
            AskReplySnapshot(answer: "全部で8冊です。」}ctrl46"), stoppedAt: .answer
        )
        #expect(inTheAnswer == AskReplyReader.Reading(
            text: "全部で8冊です。", isTruncated: false, choseTheRest: false, followUps: [], endedShort: true
        ))
        let inTheFollowUps = AskReplyReader.reply(
            AskReplySnapshot(
                answer: "Play **Rumours**.", questionKind: "pick", showsEveryMatch: false, tiles: ["Rumours"],
                followUps: ["他にどの本が古いですか？", "どの本が一番古いですか？」]}```json"]
            ),
            stoppedAt: .followUps
        )
        #expect(inTheFollowUps == AskReplyReader.Reading(
            text: "Play **Rumours**.", isTruncated: false, choseTheRest: true,
            followUps: ["他にどの本が古いですか？", "どの本が一番古いですか？"], endedShort: true
        ))
    }

    /// A reply that ran until it ended, by itself, ended nothing short.
    @Test func aReplyThatRanToItsEndEndedNothingShort() {
        let reading = AskReplyReader.reply(AskReplySnapshot(
            answer: "Two.", questionKind: "count", showsEveryMatch: false, tiles: [], followUps: ["Which?", "And?"]
        ))
        #expect(!reading.endedShort && reading.choseTheRest && reading.followUps == ["Which?", "And?"])
    }

    /// **The reply as the reader kept it holds each field as the answer
    /// keeps it, and nothing half-written**: stopped in its follow-ups, the
    /// prose, the kind, `showsEveryMatch`, the tiles and the follow-ups the
    /// model finished, as chips; ended before them, by a stop in its answer,
    /// the answer alone, since the answer keeps no kind or tiles
    /// the model never finished, and nothing is invented for them.
    @Test func theReplyAsKeptHoldsEachFieldAsTheAnswerKeepsIt() {
        let whole = AskReplySnapshot(
            answer: "全部で8冊です。", questionKind: "count", showsEveryMatch: false, tiles: ["Go"],
            followUps: ["一番古いのは？", "他には？」]}ctrl46```json"]
        )
        let read = AskReplyReader.reply(whole, stoppedAt: .followUps)
        #expect(AskReplyReader.keptReply(whole, read: read) == AskReplySnapshot(
            answer: "全部で8冊です。", questionKind: "count", showsEveryMatch: false, tiles: ["Go"],
            followUps: ["一番古いのは？", "他には？"]
        ))
        for (snapshot, stop) in [
            // Stopped in its answer: the model wrote nothing else.
            (AskReplySnapshot(answer: "全部で8冊です。」}ctrl46"), AskRunaway.Site.answer)
        ] {
            let read = AskReplyReader.reply(snapshot, stoppedAt: stop)
            #expect(AskReplyReader.keptReply(snapshot, read: read) == AskReplySnapshot(answer: read.text))
            #expect(read.text == "全部で8冊です。")
        }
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

    /// What the screen draws of `text`: each character with whether it is
    /// bold.
    private static func drawn(_ text: String, isWriting: Bool) -> [Drawn] {
        let parsed = AskMarkdown.parse(text, isWriting: isWriting).parsed
        return parsed.runs.flatMap { run in
            parsed.characters[run.range].map {
                Drawn(character: $0, isBold: run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
            }
        }
    }

    private nonisolated struct Drawn: Equatable {
        let character: Character
        let isBold: Bool
    }

    /// **A name is bold from its first letter, and nothing drawn moves**: each
    /// snapshot of an answer, read and then drawn, is the start of what the
    /// whole answer draws, its bold included.
    @Test(arguments: [
        "Reach for the **Dovetail Saw** first, then **Go**.",
        "Two: **Kind of Blue**, and **Blue**",
        "**Rumours**\nis the one, and **Tusk** after it."
    ])
    func aPartialDrawsTheStartOfTheWholeAnswer(_ answer: String) {
        let whole = Self.drawn(answer, isWriting: false)
        for length in 1...answer.count {
            let partial = AskReplyReader.partial(String(answer.prefix(length)))
            #expect(whole.starts(with: Self.drawn(partial, isWriting: true)), "\(answer.prefix(length)) drew \(partial)")
        }
    }

    /// **A stopped or cut answer reads back as it was drawn**: the last
    /// partial draws alike while it is written and once it is whole, as a
    /// chat read back from disk draws it.
    @Test func thePartialSavedDrawsAsItWasDrawn() {
        let texts = Self.texts(600, seed: 209) + ["Reach for the **Dovetail", "The **Abbey\nRoad", "5 ** 3", "Take the **"]
        for text in texts {
            let partial = AskReplyReader.partial(text)
            #expect(
                Self.drawn(partial, isWriting: false) == Self.drawn(partial, isWriting: true),
                "\"\(partial)\" reads back another way"
            )
        }
    }

    /// Bold a line break follows ends with its line, so the words already
    /// drawn in bold stay bold and a key the model wrote inside them is read
    /// as it was.
    @Test func aNameTheLineEndsStaysAsItWasDrawn() {
        let name = AskReplyReader.partial("Two.\n**questionKind: one")
        let after = AskReplyReader.partial("Two.\n**questionKind: one\nand more")
        #expect(name == "Two.\n**questionKind: one")
        #expect(Self.drawn(after, isWriting: true).starts(with: Self.drawn(name, isWriting: true)))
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
