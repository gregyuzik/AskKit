#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import Testing

@testable import AskCore

/// Where the prose names each row, in the prose's own characters
/// (`AskAnswer.mentionSpans(in:among:whileWriting:)`): what an answer's links
/// are cut from. `mentioned` reads a copy of the prose with its punctuation
/// made plain, and an ellipsis is three characters there, so a place found in
/// the copy has to be named again in the text before anything can slice it.
@Suite(.timeLimit(.minutes(1))) struct AskMentionSpansTests {
    typealias Answer = AskAnswer<FakeRow>

    /// Each span as the row's title and the words of `text` it covers.
    private func spans(_ text: String, _ rows: [FakeRow], writing: Bool = false) -> [[String]] {
        let characters = Array(text)
        return Answer.mentionSpans(in: text, among: rows, whileWriting: writing).map {
            [$0.row.displayTitle, String(characters[$0.characters])]
        }
    }

    @Test func aSpanIsTheTextsOwnCharactersPastAnEllipsis() {
        // Each "…" is three characters in the matching's copy: two spans
        // after two of them would land four characters late, unmapped.
        let rows = [FakeRow("Abbey Road"), FakeRow("Kind of Blue")]
        #expect(spans("Well… then… Abbey Road, then Kind of Blue.", rows)
                == [["Abbey Road", "Abbey Road"], ["Kind of Blue", "Kind of Blue"]])
    }

    @Test func aSpanKeepsTheProsesOwnPunctuation() {
        #expect(spans("Watch Don’t Look Up tonight.", [FakeRow("Don't Look Up")])
                == [["Don't Look Up", "Don’t Look Up"]])
        #expect(spans("Your Vinyl, 7″, 45 RPM is out.", [FakeRow("Vinyl, 7\", 45 RPM")])
                == [["Vinyl, 7\", 45 RPM", "Vinyl, 7″, 45 RPM"]])
    }

    @Test func aSpanEndsOnAWholeCharacter() {
        // A decomposed é is one character of two scalars, and the title's
        // composed one is matched blind to diacritics.
        #expect(spans("Try Cafe\u{301} Society tonight.", [FakeRow("Café Society")])
                == [["Café Society", "Cafe\u{301} Society"]])
        // A Thai title that ends in a tone mark over its last consonant,
        // written straight on into the next word.
        let thai = "บ้านเล็กในป่าใหญ่"
        #expect(spans("ลองอ่าน\(thai)คืนนี้", [FakeRow(thai)]) == [[thai, thai]])
    }

    @Test func aTitleCutShortIsSpannedThroughItsEllipsis() {
        let title = "Dune: The Machine Crusade and the Butlerian Jihad"
        #expect(spans("Read Dune: The Machine Crusade… next.", [FakeRow(title)])
                == [[title, "Dune: The Machine Crusade…"]])
        #expect(spans("Read Dune: The Machine Crusade... next.", [FakeRow(title)])
                == [[title, "Dune: The Machine Crusade..."]])
    }

    @Test func twoRowsOfOneTitleAreSpannedAtOnePlace() {
        let rows = [FakeRow(id: "a", displayTitle: "Rumours"), FakeRow(id: "b", displayTitle: "Rumours")]
        let found = Answer.mentionSpans(in: "Play Rumours.", among: rows)
        #expect(found.map(\.row.id) == ["a", "b"])
        #expect(found.map(\.characters) == [5..<12, 5..<12])
    }

    @Test func theSpansAreMentionedsRowsInItsOrder() {
        let rows = [FakeRow("Abbey Road"), FakeRow("Abbey Road Deluxe"), FakeRow("Rumours")]
        let text = "Rumours, then Abbey Road Deluxe beats Abbey Road."
        #expect(Answer.mentionSpans(in: text, among: rows).map(\.row) == Answer.mentioned(in: text, among: rows))
        #expect(spans(text, rows) == [
            ["Rumours", "Rumours"], ["Abbey Road Deluxe", "Abbey Road Deluxe"], ["Abbey Road", "Abbey Road"]
        ])
    }

    // MARK: - While the prose is written

    @Test func aNameAtTheEndOfAStreamWaitsForWhatFollowsIt() {
        let rows = [FakeRow("Charcoal Black Jeans"), FakeRow("Go")]
        #expect(spans("Wear the Charcoal Black Jeans", rows, writing: true).isEmpty)
        #expect(spans("Wear the Charcoal Black Jeans,", rows, writing: true)
                == [["Charcoal Black Jeans", "Charcoal Black Jeans"]])
        // A short title is a word only once the next character says so:
        // "Go" here, "Gothic" a snapshot later.
        #expect(spans("You might like Go", rows, writing: true).isEmpty)
        #expect(spans("You might like Goth", rows, writing: true).isEmpty)
        #expect(spans("You might like Go.", rows, writing: true) == [["Go", "Go"]])
        // The finished prose names it where it ends.
        #expect(spans("You might like Go", rows) == [["Go", "Go"]])
    }

    @Test func aNameALongerTitleCouldStillTakeWaitsForThatTitlesLength() {
        let rows = [FakeRow("Charcoal Black"), FakeRow("Charcoal Black Jeans")]
        // "Charcoal Black" is whole, but "Charcoal Black Jeans" may be what is
        // being written, so linking it now could be undone.
        #expect(spans("Wear the Charcoal Black ", rows, writing: true).isEmpty)
        #expect(spans("Wear the Charcoal Black Jea", rows, writing: true).isEmpty)
        #expect(spans("Wear the Charcoal Black Jeans today.", rows, writing: true)
                == [["Charcoal Black Jeans", "Charcoal Black Jeans"]])
        // Once the text has run past the longer title and a cut's ellipsis,
        // the shorter one is its own.
        #expect(spans("Wear the Charcoal Black and the", rows, writing: true).isEmpty)
        #expect(spans("Wear the Charcoal Black and the grey", rows, writing: true)
                == [["Charcoal Black", "Charcoal Black"]])
        // A title no other row's holds waits only for a character.
        #expect(spans("Wear the Charcoal Black and", [FakeRow("Charcoal Black")], writing: true)
                == [["Charcoal Black", "Charcoal Black"]])
    }

    @Test func aCopyThatDoesNotLineUpNamesNothing() {
        #expect(AskPlainWidths("Abbey", plain: "Abbey!") == nil)
        #expect(AskPlainWidths("a…b", plain: "a...b") != nil)
    }
}

#endif
