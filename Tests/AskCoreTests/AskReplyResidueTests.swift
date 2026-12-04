#if canImport(FoundationModels) && !os(tvOS)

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
        for full in Self.residue.map(\.text) + Self.kept + Self.streamedEdges {
            var drawn: [String] = []
            for length in 0...full.count {
                drawn.append(AskPrompt.partialText(String(full.prefix(length))))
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
            let finished = AskPrompt.finishedText(text).replacing("*", with: "")
            let drawn = AskPrompt.partialText(text).replacing("*", with: "")
            #expect(finished.hasPrefix(drawn), "\"\(finished)\" doesn't continue \"\(drawn)\"")
        }
    }

    /// **A space waits for the word after it**, as a partial is drawn: the
    /// mark after it might be held back, and the space with it.
    @Test func aPartialsTrailingSpaceWaitsForTheWordAfterIt() {
        #expect(AskPrompt.partialText("Your oldest is ") == "Your oldest is")
        #expect(AskPrompt.partialText("Para.\nquestion ") == "Para.")
        #expect(AskPrompt.partialText("Para.\nquestion is") == "Para.\nquestion is")
    }

    /// A finished answer the cut parted from a `**`'s partner loses the one
    /// left open, as its partials did. One the cut didn't touch is as the
    /// model wrote it.
    @Test func aFinishedAnswerLosesABoldTheCutLeftOpen() {
        #expect(AskPrompt.finishedText("You own **Abbey Road」}**") == "You own Abbey Road")
        #expect(AskPrompt.finishedText("You own **Abbey Road**」}") == "You own **Abbey Road**")
        #expect(AskPrompt.finishedText("You own **Abbey Road") == "You own **Abbey Road")
        #expect(AskPrompt.finishedText("You own *Rumours*.  ") == "You own *Rumours*.")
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

    /// The partial drawn is cut where the reply's structure begins, then
    /// loses a dangling emphasis marker, so a `**` the cut left open is never
    /// drawn as two asterisks.
    @Test func aPartialIsCutBeforeItsEmphasisIsTrimmed() {
        #expect(AskPrompt.partialText(Self.closedThenSeparated) == "どの**本**が最も人気があるか知りたいですか？")
        #expect(AskPrompt.partialText("You own **Abbey Road」}**") == "You own Abbey Road")
    }
}

#endif
