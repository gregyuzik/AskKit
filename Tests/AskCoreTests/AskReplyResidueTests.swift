#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import Testing

@testable import AskCore

/// What the reply's structure leaves in an answer's prose when the on-device
/// model loses its place in the reply's `answer` field (#150): it closes the
/// field with a corner bracket or a comma where JSON closes it with a quote,
/// and writes on, as text, the object's `}`, the next key or its own
/// end-of-turn token.
@Suite(.timeLimit(.minutes(1))) struct AskReplyResidueTests {
    // The tails are #105's and #145's on-device runs, as `AskAnswer.text`
    // kept them, truncated; the prose before them is shortened.

    /// The model closed the field with `」`, then the object's `}`, its
    /// control token written bare, and a code fence.
    nonisolated static let closedWithACorner = "どの本が最も人気があるか知りたいですか？」}ctrl46```jsonctrl46{"
    /// With `」`, then the separator before the next key.
    nonisolated static let closedThenSeparated = "どの**本**が最も人気があるか知りたいですか？」, "
    /// With a blank line, then the next key on a line of its own.
    nonisolated static let keyOnALine = "これらは特定の用途に使われる可能性があります。\n\nquestionKind: "
    /// With a comma after the sentence's own end.
    nonisolated static let closedWithAComma = "これらの道具は彼が所有するもののひとつです。,"
    /// #145's: the follow-ups narrated into the prose, both quoted in pairs,
    /// then `」` closing nothing, and the token in its brackets.
    nonisolated static let narratedFollowUps = "次の質問は、「どれが古い？」と、「どれが新しい？」です。」}<ctrl46>```json{<ctrl46>type:object"

    /// Each tail, and the prose the reader is shown, whether the stream was
    /// cut there or finished.
    nonisolated static let residue: [(text: String, prose: String)] = [
        (closedWithACorner, "どの本が最も人気があるか知りたいですか？"),
        (closedThenSeparated, "どの**本**が最も人気があるか知りたいですか？"),
        (keyOnALine, "これらは特定の用途に使われる可能性があります。"),
        (closedWithAComma, "これらの道具は彼が所有するもののひとつです。"),
        (narratedFollowUps, "次の質問は、「どれが古い？」と、「どれが新しい？」です。"),
        // The same tails after a quote the prose opened: its `」` closes that
        // quote and stays, and the cut is at the `}` or the `,` after it.
        ("「どの本が最も人気があるか知りたいですか？」}ctrl46```jsonctrl46{", "「どの本が最も人気があるか知りたいですか？」"),
        ("「どの本が最も人気があるか知りたいですか？」, ", "「どの本が最も人気があるか知りたいですか？」"),
        // The token in its brackets straight after the prose, with no closer.
        ("これです。<ctrl46>", "これです。"),
        // A key quoted, after a comma, and on a line after a quote's end.
        ("Two of them, \"questionKind\": \"count\"", "Two of them"),
        ("Two of them?」\n\"tiles\": [", "Two of them?"),
        // A `"` the prose never paired, after its question's mark, then the
        // object closing.
        ("Which is oldest?\"}", "Which is oldest?"),
        // A `}` that closes nothing, running into the token.
        ("これです。}ctrl46", "これです。"),
        // A text that is only the reply's structure has no prose at all.
        ("questionKind: \"list\"", ""),
        ("」}<ctrl46>", "")
    ]

    /// Prose that ends with, or holds, what the reply's structure is made of,
    /// and is the reader's answer as it stands.
    nonisolated static let kept: [String] = [
        "Dein ältestes Buch ist «Der Zauberberg»",
        "Dein ältestes Buch ist »Der Zauberberg«",
        "一番古い本は「吾輩は猫である」",
        "一番古いのは『こころ』と「吾輩は猫である」",
        "The set {Rumours, Tusk} has two records, {Tusk} the newer.",
        "Use the template, {name}, to fill it in.",
        "The tiles are the records you own.",
        "Two records, tiles below show them.",
        "Two records.\ntiles are what you see below.",
        "the tiles below are yours",
        "Type `」}` to close it.",
        "Press `}` twice, then `,` once.",
        "You own **Abbey Road** and **Rumours**.",
        "1,024 records, 12 shelves.",
        // A quote the prose opens, after space or at its start, is its own,
        // whatever it quotes.
        "Two notes mention \"<div>\": Layout and Header.",
        "Press \"]\" to skip.",
        "The field is named \"tiles\": it holds the rows.",
        "\"}\" closes it."
    ]

    /// Texts whose partials could be drawn and then taken back, if what holds
    /// a mark back read a space, a line or a code span the stream hadn't
    /// finished yet.
    nonisolated static let streamedEdges: [String] = [
        "The single is 7\" wide.",
        "Two records.\n\nquestions remain.",
        "Your oldest is \"Rumours\".",
        "Para.\nquestion \nmore.",
        "Two records \n\nquestionKind: \"count\"",
        "A 」}",
        "A`B。」}ctrl46```json"
    ]

    /// Texts whose partials end in an emphasis marker after what the cut
    /// holds back, or cuts: trimmed, the marker leaves that at the end.
    nonisolated static let emphasisEdges: [String] = [
        "I have three, **rare** ones.",
        "知りたいですか？」**}ctrl46```json",
        "Your oldest is **Rumours**」, and _Tusk_ after it."
    ]

    /// Every text these tests stream.
    nonisolated static let streamed = residue.map(\.text) + kept + streamedEdges + emphasisEdges

    @Test func theKeysAreTheReplySchemasFieldsAfterItsAnswer() {
        #expect(AskReplyResidue.keys == ["questionKind", "showsEveryMatch", "tiles", "followUps"])
    }

    @Test(arguments: residue) func aPartialLosesTheRepliesStructure(_ text: String, prose: String) {
        #expect(AskReplyResidue.prose(text, finished: false) == prose)
    }

    @Test(arguments: residue) func aFinishedAnswerLosesTheRepliesStructure(_ text: String, prose: String) {
        #expect(AskReplyResidue.prose(text, finished: true) == prose)
    }

    @Test(arguments: kept) func proseThatOnlyLooksLikeStructureIsKept(_ text: String) {
        #expect(AskReplyResidue.prose(text, finished: false) == text)
        #expect(AskReplyResidue.prose(text, finished: true) == text)
    }

    /// **A finished field's end is the prose's end**, so what ends it with
    /// nothing after it is the prose's own: an inch mark, or a corner bracket
    /// the prose never opened. Cut mid-stream, the same mark could still be
    /// the reply's closing its field, so it isn't drawn until something
    /// follows, and a truncated answer, the last snapshot drawn, ends before
    /// it.
    @Test func whatOnlyTheEndOfTheStreamFollowsIsHeldBackUntilItFinishes() {
        for (text, held) in [
            ("The single is 7\"", "The single is 7"),
            ("知りたいですか？」", "知りたいですか？"),
            ("Two records,", "Two records"),
            ("Two records.\n\nquest", "Two records."),
            ("Two records.」<ctr", "Two records.")
        ] {
            #expect(AskReplyResidue.prose(text, finished: false) == held)
        }
        #expect(AskReplyResidue.prose("The single is 7\"", finished: true) == "The single is 7\"")
        #expect(AskReplyResidue.prose("知りたいですか？」", finished: true) == "知りたいですか？」")
        // A comma is the reply's separator, so one at a finished field's end
        // is the reply's.
        #expect(AskReplyResidue.prose("Two records,", finished: true) == "Two records")
    }

    /// **Nothing drawn is taken back** (house rule 5): over every prefix of
    /// each text, the partial drawn continues the one before it, as the
    /// reveal's arrival stamps assume. Compared without asterisks, as
    /// `AskPromptTests.partialsArePrefixMonotone` compares them: an emphasis
    /// marker is held back until its partner arrives.
    @Test func partialsOfTheRepliesStructureArePrefixMonotone() {
        for full in Self.streamed {
            var drawn: [String] = []
            for length in 0...full.count {
                drawn.append(AskReplyReader.partial(String(full.prefix(length))))
            }
            for (earlier, later) in zip(drawn, drawn.dropFirst()) {
                let stripped = earlier.replacing("*", with: "")
                let next = later.replacing("*", with: "")
                #expect(next.hasPrefix(stripped), "\"\(next)\" is not a continuation of \"\(stripped)\"")
            }
        }
    }

    /// The finished answer the reader is shown at the end begins with the
    /// last partial drawn, so it only ever adds to it.
    @Test func aFinishedAnswerContinuesTheLastPartial() {
        let texts = Self.residue.map(\.text) + Self.kept + Self.streamedEdges
            + ["The single is 7\"", "知りたいですか？」", "You own **Abbey Road」}**"]
        for text in texts {
            #expect(AskReplyResidue.prose(text, finished: true).hasPrefix(AskReplyResidue.prose(text, finished: false)))
            let finished = AskReplyReader.finished(text).replacing("*", with: "")
            let drawn = AskReplyReader.partial(text).replacing("*", with: "")
            #expect(finished.hasPrefix(drawn), "\"\(finished)\" doesn't continue \"\(drawn)\"")
        }
    }

    /// **A space waits for the word after it**, as a partial is drawn: the
    /// mark after it might be held back, and the space with it.
    @Test func aPartialsTrailingSpaceWaitsForTheWordAfterIt() {
        #expect(AskReplyReader.partial("Your oldest is ") == "Your oldest is")
        #expect(AskReplyReader.partial("Para.\nquestion ") == "Para.")
        #expect(AskReplyReader.partial("Para.\nquestion is") == "Para.\nquestion is")
    }

    /// A finished answer the cut parted from a `**`'s partner loses the one
    /// left open, as its partials did. One the cut didn't touch is as the
    /// model wrote it.
    @Test func aFinishedAnswerLosesABoldTheCutLeftOpen() {
        #expect(AskReplyReader.finished("You own **Abbey Road」}**") == "You own Abbey Road")
        #expect(AskReplyReader.finished("You own **Abbey Road**」}") == "You own **Abbey Road**")
        #expect(AskReplyReader.finished("You own **Abbey Road") == "You own **Abbey Road")
        #expect(AskReplyReader.finished("You own *Rumours*.  ") == "You own *Rumours*.")
    }

    /// **Cleaning again changes nothing**, in either form.
    @Test func cleaningAgainChangesNothing() {
        let texts = Self.residue.map(\.text) + Self.kept + Self.streamedEdges + ["Two of them, tiles\"}", "A, 」}"]
        for text in texts {
            for finished in [false, true] {
                let once = AskReplyResidue.prose(text, finished: finished)
                #expect(AskReplyResidue.prose(once, finished: finished) == once)
            }
        }
    }

    /// **What the emphasis trim leaves at a partial's end is held back too.**
    /// A `**` after a comma or a `」` is no structure, so the cut keeps the
    /// mark before it; trimmed, it leaves the mark at the end, where it could
    /// still be the reply's, so it waits for the words after it, and
    /// structure after it is cut.
    @Test func aPartialHoldsBackWhatItsEmphasisTrimLeavesAtItsEnd() {
        #expect(AskReplyReader.partial("I have three, **") == "I have three")
        #expect(AskReplyReader.partial("知りたいですか？」**") == "知りたいですか？")
        #expect(AskReplyReader.partial("知りたいですか？」**}ctrl46") == "知りたいですか？")
        #expect(AskReplyReader.partial("I have three, **rare") == "I have three, rare")
    }

    /// **A partial is as the cut leaves it**, so a truncated answer, its last
    /// partial, reads back as it was saved (`AskThreadEntry`): over every
    /// prefix of each text, neither the cut nor the partial's whole trim
    /// changes what was drawn. Nothing on disk says which build saved a turn,
    /// so what clears an earlier build's tail must leave this build's prose
    /// as it is.
    @Test func aPartialIsAsTheCutLeavesIt() {
        for full in Self.streamed {
            for length in 0...full.count {
                let drawn = AskReplyReader.partial(String(full.prefix(length)))
                #expect(AskReplyResidue.prose(drawn, finished: false) == drawn, "\"\(drawn)\" is cut again")
                #expect(AskReplyReader.partial(drawn) == drawn, "\"\(drawn)\" is trimmed again")
            }
        }
    }

    /// The same over texts made at random from the pieces the cut and the
    /// trim read, seeded, so a run that fails fails again.
    @Test func aPartialOfAnyTextIsAsTheCutLeavesIt() {
        let pieces = [
            "本", "Two", " ", "\n", ",", "」", "「", "\"", "}", "{", "*", "**", "_", "`", "```", "ctrl46", "<ctrl46>",
            "questionKind:", "tiles\":", "]", "。"
        ]
        var random = AskSeededRandom(seed: 150)
        for _ in 0..<400 {
            let text = (0..<Int.random(in: 1...14, using: &random))
                .map { _ in pieces[Int.random(in: pieces.indices, using: &random)] }
                .joined()
            for length in 0...text.count {
                let drawn = AskReplyReader.partial(String(text.prefix(length)))
                #expect(AskReplyResidue.prose(drawn, finished: false) == drawn, "\"\(drawn)\" is cut again")
            }
        }
    }

    /// A finished answer's prose as the engine keeps it, tidied and then
    /// cut, is as the finished cut leaves it, so a turn this build saves
    /// reads back as saved even with no stamp.
    @Test func aFinishedAnswerIsAsTheCutLeavesIt() {
        for full in Self.streamed {
            for length in 0...full.count {
                let kept = AskReplyReader.reply(AskReplySnapshot(answer: String(full.prefix(length)), followUps: [])).text
                #expect(AskReplyReader.finished(kept) == kept, "\"\(kept)\" is cut again")
            }
        }
    }

    /// **A turn this build saves reads back byte for byte**: a truncated
    /// answer and a failed turn's prose, each the partial of every prefix of
    /// each text, as the engine draws and the store keeps them, and a
    /// finished answer, as the engine keeps it. Stamped, as this build
    /// writes them, and without the stamp too, as a build that drops it
    /// writes them, so the read that cuts what an earlier build saved changes
    /// nothing this one keeps.
    @Test func aTurnThisBuildSavesReadsBackByteForByte() throws {
        var entries: [AskThreadEntry<FakeRow>] = []
        for full in Self.streamed {
            for length in 1...full.count {
                let drawn = AskReplyReader.partial(String(full.prefix(length)))
                let finished = AskReplyReader.reply(AskReplySnapshot(answer: String(full.prefix(length)), followUps: [])).text
                if !drawn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    entries.append(AskThreadEntry(
                        question: full, text: drawn, answer: AskAnswer(text: drawn, isTruncated: true), tier: .onDevice
                    ))
                    entries.append(AskThreadEntry(
                        question: full, text: drawn, answer: nil, failure: .contextTooLarge, tier: .privateCloud
                    ))
                }
                if !finished.isEmpty {
                    entries.append(AskThreadEntry(question: full, text: finished, answer: AskAnswer(text: finished), tier: .onDevice))
                }
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let written = try encoder.encode(entries)
        let (read, dropped, _) = try AskThreadStore<FakeRow>.decodeEntries(from: written)
        #expect(dropped == 0)
        #expect(read == entries)
        #expect(try encoder.encode(read) == written)
        let turns = try #require(JSONSerialization.jsonObject(with: written) as? [[String: Any]])
        let unstamped = try JSONSerialization.data(withJSONObject: turns.map { $0.filter { $0.key != "replyReader" } })
        let (readUnstamped, _, _) = try AskThreadStore<FakeRow>.decodeEntries(from: unstamped)
        #expect(readUnstamped == entries)
    }

    /// The partial drawn is cut where the reply's structure begins, then
    /// loses a dangling emphasis marker, so a `**` the cut left open is never
    /// drawn as two asterisks.
    @Test func aPartialIsCutBeforeItsEmphasisIsTrimmed() {
        #expect(AskReplyReader.partial(Self.closedThenSeparated) == "どの**本**が最も人気があるか知りたいですか？")
        #expect(AskReplyReader.partial("You own **Abbey Road」}**") == "You own Abbey Road")
    }

    // MARK: - The decided cut

    /// Partials whose structure is decided, whatever the stream writes next,
    /// and the prose before it: each is a runaway a stop can end.
    nonisolated static let decided: [(text: String, prose: String)] = [
        (closedWithACorner, "どの本が最も人気があるか知りたいですか？"),
        ("どの本が最も人気があるか知りたいですか？」}", "どの本が最も人気があるか知りたいですか？"),
        (narratedFollowUps, "次の質問は、「どれが古い？」と、「どれが新しい？」です。"),
        ("これです。<ctrl46>", "これです。"),
        ("これです。」\n```json\n{", "これです。"),
        ("Which is oldest?\"}", "Which is oldest?"),
        // #145's cycling runaway, from its first `}` on.
        ("全部で8冊です。}ctrl46}ctrl46}ctrl46}", "全部で8冊です。"),
        // #160's: a `]` before the reply's brace, and a fence after it.
        ("確認できますか？]}<ctrl46>", "確認できますか？")
    ]

    /// Partials that end in what could still be the prose's own, or the
    /// reply's: a key, a mark, a separator or a token half-written, or a code
    /// span still open. Never a reason to stop. `」`, `」, ` and `}` end 26
    /// finished Japanese answers in #145's runs that went on to their kind,
    /// tiles and two follow-ups.
    nonisolated static let undecided: [String] = [
        // A key the model wrote into its prose: twice in #145's pilot it
        // went on from one to the reply's real kind, tiles and follow-ups.
        keyOnALine,
        "Two of them, \"questionKind\": \"count\"",
        "これです。」{\"questionKind\": ",
        // A fence whose line may yet take a backtick.
        "これです。」```json",
        "知りたいですか？」",
        closedThenSeparated,
        "これです。}",
        "これらの道具は彼が所有するもののひとつです。,",
        "The single is 7\"",
        "Two records.\n\nquest",
        "Two records.」<ctr",
        "A`B。」}ctrl46```json",
        "Type `」}` to close it.",
        // #160's shapes after a sentence's end, which prose may yet follow.
        "この道具は木工の作業に用いられます。{",
        "説明しています。tiles=[",
        "他にどんな服がありますか？}"
    ]

    @Test(arguments: decided) func aDecidedPartialIsCutWhereTheFinishedOneIs(_ text: String, prose: String) throws {
        let cut = try #require(AskReplyResidue.decidedCut(in: text))
        #expect(String(text[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines) == prose)
        #expect(AskReplyResidue.prose(text, finished: false) == prose)
        #expect(AskReplyResidue.prose(text, finished: true) == prose)
    }

    @Test(arguments: undecided + kept) func anUndecidedPartialDecidesNothing(_ text: String) {
        #expect(AskReplyResidue.decidedCut(in: text) == nil)
    }

    /// **A decided cut is the finished cut whatever follows it**: over every
    /// prefix of texts made at random from the pieces the cut reads, a
    /// prefix's decided cut stays where it is as the text grows, and the
    /// finished text is cut there too. So a stream stopped on it keeps the
    /// prose it would have kept had it run on. Seeded, so a run that fails
    /// fails again.
    @Test func aDecidedCutOnAPrefixIsTheFinishedCutOfAnyText() {
        let pieces = [
            "本", "Two", " ", "\n", ",", "」", "「", "\"", "}", "{", "*", "`", "```", "ctrl46", "<ctrl46>",
            "<ctr", "questionKind:", "tiles\":", "]", "。", "？"
        ]
        var random = AskSeededRandom(seed: 145)
        var decidedPrefixes = 0
        for _ in 0..<600 {
            let text = (0..<Int.random(in: 1...14, using: &random))
                .map { _ in pieces[Int.random(in: pieces.indices, using: &random)] }
                .joined()
            for length in 0...text.count {
                let prefix = String(text.prefix(length))
                guard let cut = AskReplyResidue.decidedCut(in: prefix) else { continue }
                decidedPrefixes += 1
                let offset = prefix.distance(from: prefix.startIndex, to: cut)
                let grown = AskReplyResidue.decidedCut(in: text).map { text.distance(from: text.startIndex, to: $0) }
                #expect(grown == offset, "\"\(prefix)\" decided at \(offset), \"\(text)\" at \(grown.map(String.init) ?? "nil")")
                #expect(
                    AskReplyResidue.prose(text, finished: true) == AskReplyResidue.prose(prefix, finished: true),
                    "\"\(text)\" is not cut where \"\(prefix)\" was"
                )
            }
        }
        #expect(decidedPrefixes > 100)
    }

    /// **A field the cap ended shows the model ended it** where the reply's
    /// structure follows its prose: the model took the prose for finished and
    /// closed the field, endings a stream holds back (`」, `) included, since
    /// nothing more is coming. A comma with nothing after it says so only
    /// after the end of a sentence: after a word it is the prose's own, and
    /// so are a `{`, a `[`, a `}` or a `]` there, which after a sentence's
    /// end are the reply's (#160). Prose the cap cut mid-sentence says
    /// nothing of the kind. Each ending but the last few is one #145's or
    /// #160's runs capped on device.
    @Test func aCappedFieldShowsItEndedOnlyWhereTheStructureFollowsItsProse() {
        for text in Self.residue.map(\.text).filter({ !$0.isEmpty && AskReplyResidue.prose($0, finished: true) != "" }) + [
            "それぞれのレコードには異なる特徴があります。,",
            "それぞれのレコードには異なる特徴があります。  ,",
            "他の古い道具も探してみませんか？」, ",
            "これは特定の年代のコレクションの一部です。\", ",
            "どんなものを持っていますか？}, ",
            "年代についても知りたいですか？」} {",
            "The oldest is Rumours.,",
            "他の種類の服も探してみますか？} {",
            "오래된 디자인을 유지하고 있습니다. {",
            "すべての道具について説明しています。tiles=[",
            "リストをすべて確認できますか？]"
        ] {
            #expect(AskReplyResidue.showsTheFieldEnded(text), "\"\(text)\"")
        }
        for text in [
            "The incident is titled ",
            "The oldest record you own, ",
            "Two records,",
            "もっと詳しく知りたいですか？それとも、",
            "知りたいですか？」",
            "彼が持っている本のすべてがリスト",
            "The single is 7\"",
            "Use the template {",
            "Between 1969 and 1975]"
        ] + Self.kept {
            #expect(!AskReplyResidue.showsTheFieldEnded(text), "\"\(text)\"")
        }
    }

    // MARK: - A tool call written as text

    /// **A call to one of the session's own tools, written into the prose**:
    /// the tool's name followed by `{` or `(`, spaces between allowed, in any
    /// language around it. The name alone, as a word, is no call, and nor is
    /// a name the session doesn't have.
    @Test func aToolCallWrittenAsTextIsFoundByTheSessionsToolNames() {
        let names = ["search_my_things", "count_things"]
        #expect(AskReplyResidue.toolCallsWritten(in: #"古いのは**Go**です。search_my_things{"query":"古い"}"#, toolNames: names)
            == ["search_my_things"])
        #expect(AskReplyResidue.toolCallsWritten(in: "Two. count_things (\"records\")", toolNames: names) == ["count_things"])
        #expect(AskReplyResidue.toolCallsWritten(
            in: "I used search_my_things, then search_my_things\t{ }", toolNames: names
        ) == ["search_my_things"])
        #expect(AskReplyResidue.toolCallsWritten(in: "count_things says two; search_my_things found one.", toolNames: names).isEmpty)
        #expect(AskReplyResidue.toolCallsWritten(in: #"lookup{"q":1}"#, toolNames: names).isEmpty)
        #expect(AskReplyResidue.toolCallsWritten(in: "anything{", toolNames: ["", "anything"]) == ["anything"])
    }
}

/// SplitMix64: numbers a seed repeats, for a test that makes its texts at
/// random and has to fail the same way on every run.
nonisolated struct AskSeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

#endif
