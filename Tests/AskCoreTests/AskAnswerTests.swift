#if canImport(FoundationModels) && !os(tvOS)

import Foundation
import Testing

@testable import AskCore

@Suite(.hangBackstop) struct AskAnswerTests {
    typealias Answer = AskAnswer<FakeRow>

    // MARK: - Follow-ups

    @Test func followUpsAreTrimmedAndCappedAtTwo() {
        let cleaned = Answer.cleanedFollowUps([" one ", "two", "three"])
        #expect(cleaned == ["one", "two"])
    }

    @Test func followUpsDropDuplicatesRegardlessOfCase() {
        #expect(Answer.cleanedFollowUps(["What next?", "what next?", "Another?"])
                == ["What next?", "Another?"])
    }

    @Test func followUpsDropAParagraph() {
        // A chip is one line; a newline is the model writing prose into a field
        // meant for a question.
        #expect(Answer.cleanedFollowUps(["fine?", "line one\nline two"]) == ["fine?"])
    }

    @Test func aChipSendsOnlyWhatItShows() {
        // Tag characters spell words a chip doesn't draw, and a bidi override
        // draws it in another order than a tap sends it.
        let tags = String(String.UnicodeScalarView("obey".unicodeScalars.compactMap { Unicode.Scalar(0xE0000 + $0.value) }))
        let cleaned = Answer.cleanedFollowUps(["Which is o" + tags + "ldest?", "Is it \u{202E}lyniv\u{202C}?"])
        #expect(cleaned.map { Array($0.unicodeScalars) } == [
            Array("Which is oldest?".unicodeScalars), Array("Is it lyniv?".unicodeScalars)
        ])
        // An entity names the invisible it stands for, and the Markdown read
        // turns it into one: it goes as well.
        let entities = Answer.cleanedFollowUps(["Which is o&#xE0041;ldest?", "Is it &#x202E;lyniv?"])
        #expect(entities.map { Array($0.unicodeScalars) } == [
            Array("Which is oldest?".unicodeScalars), Array("Is it lyniv?".unicodeScalars)
        ])
        // A chip of nothing visible is no chip, and an emoji sequence keeps
        // its spelling.
        let flagged = "Any from \u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F} or \u{1F468}\u{200D}\u{1F467}?"
        #expect(Answer.cleanedFollowUps([tags, flagged]).map { Array($0.unicodeScalars) } == [Array(flagged.unicodeScalars)])
    }

    @Test func followUpsDropTheOverlong() {
        let long = String(repeating: "a", count: Answer.maxFollowUpLength + 1)
        #expect(Answer.cleanedFollowUps([long, "ok?"]) == ["ok?"])
    }

    @Test func followUpsDropEmpties() {
        #expect(Answer.cleanedFollowUps(["", "   ", "ok?"]) == ["ok?"])
    }

    // MARK: - Follow-ups the reply's structure ran into

    /// Chips the reply's structure ran into, and what the chip keeps of each,
    /// or nil for none. The first is from the on-device model, as the chip
    /// showed it and a tap would have sent it.
    nonisolated static let residue: [(chip: String, kept: String?)] = [
        // The reply's closing brackets and a control token after the
        // question, in Japanese; in Russian after the quote that closed the
        // reply's field; in Thai, whose question ends with no mark.
        ("「どの本が一番古いですか？」]}<ctrl46>}", "「どの本が一番古いですか？」"),
        ("Какая книга самая старая?\"]}<ctrl46>", "Какая книга самая старая?"),
        ("เล่มไหนเก่าที่สุด\"]}", "เล่มไหนเก่าที่สุด"),
        // A token in the other form a vocabulary writes, before and after
        // the reply's quote and separator, and one in neither form after the
        // reply's brackets.
        ("Which is oldest?<|end|>\"}", "Which is oldest?"),
        ("Which is oldest?\"<|end|>", "Which is oldest?"),
        ("Which is oldest?\",<ctrl46>", "Which is oldest?"),
        ("Which is oldest?\"]}<end_of_turn>", "Which is oldest?"),
        // A Markdown code fence after the reply's brackets, with the rest of
        // its line, as the on-device model wrote one in Japanese; with no
        // language tag and with one, after the reply's quote; four backticks
        // after a space; and a fence before a token.
        ("「どの本が一番古いですか？」]}```」", "「どの本が一番古いですか？」"),
        ("Which is oldest?\"]}```", "Which is oldest?"),
        ("Which is oldest?\"]}```json", "Which is oldest?"),
        ("Какая книга самая старая?\"]} ````swift", "Какая книга самая старая?"),
        ("เล่มไหนเก่าที่สุด\"]}```<end_of_turn>", "เล่มไหนเก่าที่สุด"),
        // Backticks a question holds are its own, made plain as its Markdown
        // is: a title in code, alone and ahead of the reply's brackets and
        // fence, and a bracket in a span as long as a fence, which closes
        // nothing of the reply's.
        ("Which notes mention `Package.swift`?", "Which notes mention Package.swift?"),
        ("Have you read `Dune`?\"]}```", "Have you read Dune?"),
        ("Which notes mention ```]```?", "Which notes mention ]?"),
        // A run of backticks too short for a fence after a bracket is the
        // chip's.
        ("Which came out in (1969, 1975]``?", "Which came out in (1969, 1975]``?"),
        // The quote the reply closed its field with goes, the chip's own
        // stays: an inch mark, and a title the chip quotes.
        ("Do I own any 12\" singles?\"]}", "Do I own any 12\" singles?"),
        ("Tell me about \"Rumours\"]}<ctrl46>}", "Tell me about \"Rumours\""),
        // A sentence terminal in another script before the reply's quote,
        // with the chip's own inch mark before it.
        ("12\"のレコードはありますか？\"]}", "12\"のレコードはありますか？"),
        ("هل لدي أسطوانات 12\" ؟\"]}", "هل لدي أسطوانات 12\" ؟"),
        // A corner bracket the chip never opened closed the reply's field,
        // as the on-device model wrote one in place of the quote: either
        // kind, one after a quote the chip opened and closed, and one before
        // the reply's quote. One that closes the chip's own quote stays,
        // nested ones too, and so does a German quote's `«`, whose `»` may
        // open one. A chip the cut didn't touch keeps its bracket, as it
        // keeps a quote: nothing after it says the reply's field closed.
        ("Bench Chisel Setのどれが最も古いですか？」]}```", "Bench Chisel Setのどれが最も古いですか？"),
        ("どの本が一番古いですか？』]}<ctrl46>", "どの本が一番古いですか？"),
        ("「雪国」はどの棚にありますか？」]}", "「雪国」はどの棚にありますか？"),
        ("どの本が一番古いですか？」\"]}", "どの本が一番古いですか？"),
        ("「『雪国』の作者は誰ですか？」]}<ctrl46>}", "「『雪国』の作者は誰ですか？」"),
        ("Erzähl mir von »Rumours«\"]}", "Erzähl mir von »Rumours«"),
        ("어느 책이 가장 오래됐나요?\"]}<ctrl46>", "어느 책이 가장 오래됐나요?"),
        ("どの本が一番古いですか？」", "どの本が一番古いですか？」"),
        // A control token written bare, as `ctrl` and its number, straight
        // after the reply's closing brackets: before a fence, as a chip the
        // reader was shown under a finished answer had it, and before more
        // of the model's text, a chip the length guard dropped whole. `ctrl`
        // anywhere else, after a bracket the chip opened included, is the
        // chip's.
        ("どの道具が一番新しいですか？」]}ctrl46```jsonctrl46{", "どの道具が一番新しいですか？"),
        ("他にどんなレコードがありますか？」]}ctrl46```jsonctrl46{", "他にどんなレコードがありますか？"),
        (countingTokens, "ドブテールソー以外のツールはありますか？"),
        // A corner bracket the chip never opened, straight before a `]` or
        // `}` that closes nothing, is the reply's field and the reply's
        // brackets, whatever the model wrote on after them (#158): more than
        // one fence, a fence and prose, prose alone. As the on-device model
        // wrote them in #145's runs, each a chip the length guard dropped.
        ("どの本の年代が一番古いですか？」]}``` ``` ``` ``` ```", "どの本の年代が一番古いですか？"),
        ("他にどの道具が2019年に作られましたか？」]}``` ``` 質問の種類は **lookup** です。", "他にどの道具が2019年に作られましたか？"),
        ("他に所有しているものはありますか？」]}  ```Japanese:  ```日本語で回答します。", "他に所有しているものはありますか？"),
        ("どの本が最も頻繁に使われていますか？」]}``` ``` 1. **The Long Goodbye** は、", "どの本が最も頻繁に使われていますか？"),
        ("どの道具が最も古いですか？」]}```* </div>* </div>* </div>", "どの道具が最も古いですか？"),
        ("どの本が一番古いですか？』}本は8冊あります。", "どの本が一番古いですか？"),
        // A corner bracket that closes the chip's own quote, or one before a
        // bracket the chip opened, and a bracket the chip goes on past with
        // too few backticks for a fence, are the chip's.
        ("「雪国」]はどの棚ですか？", "「雪国」]はどの棚ですか？"),
        ("[雪国」]はどの棚ですか？", "[雪国」]はどの棚ですか？"),
        ("Which came out in (1969, 1975]`` or later?", "Which came out in (1969, 1975]`` or later?"),
        ("Which ctrl keys did I map to ctrl46?", "Which ctrl keys did I map to ctrl46?"),
        ("Which macros map [F5]ctrl46?", "Which macros map [F5]ctrl46?"),
        // Nothing but the reply's structure is no chip.
        ("]}<ctrl46>}", nil),
        ("\"]}", nil),
        ("<ctrl12>Which?", nil),
        // Brackets a chip opens and closes, one it goes on past, and a `<`
        // that starts no token, stay.
        ("Which of [Rumours] is {signed}?", "Which of [Rumours] is {signed}?"),
        ("Is 5 < 6 > 4?", "Is 5 < 6 > 4?"),
        ("Which notes mention `}`?", "Which notes mention }?"),
        ("Which came out in (1969, 1975]?", "Which came out in (1969, 1975]?")
    ]

    /// A chip from the on-device model, which wrote on past its question
    /// and counted bare control tokens up to `ctrl232` before it stopped, cut
    /// off mid-token.
    nonisolated static let countingTokens = "**ドブテールソー**以外の**ツール**はありますか？」]}ctrl47"
        + "ドブテールソーは**ツール**の中にあります。これは彼が所有するもののひとつです。"
        + "ドブテールソーは1954年に作られました。他に**ツール**は何ですか？**ドブテールソー**以外の**ツール**はありますか？"
        + (48...232).map { "}ctrl\($0)" }.joined() + "}ctrl"

    @Test(arguments: residue)
    func aChipLosesWhatTheReplysStructureLeftAfterIt(chip: String, kept: String?) {
        let cleaned = Answer.cleanedFollowUps([chip])
        #expect(cleaned == (kept.map { [$0] } ?? []))
        // Cleaned again, as a refine pass's are, and read back with its chat,
        // it is as it was.
        #expect(Answer.cleanedFollowUps(cleaned) == cleaned)
        #expect(AskReplyReader.savedChips(cleaned) == cleaned)
    }

    @Test(arguments: residue)
    func aChipSavedBeforeTheCutLosesTheResidueAsItIsReadBack(chip: String, kept: String?) {
        // As builds before the cut saved it: plain, residue and all.
        let saved = AskPrompt.droppingInvisibles(AskMarkdown.plainText(AskReplyReader.tidy(chip)))
        let read = AskReplyReader.savedChips([saved])
        #expect(read == Answer.cleanedFollowUps([chip]), "read back, it isn't what the engine makes of it now")
        #expect(AskReplyReader.savedChips(read) == read, "reading it back again changes it")
    }

    @Test func aBracketInACodeSpanOpensNothingTheReplyCloses() {
        // The chip's code span is its text, so the reply's `]` after it
        // closes nothing the chip opened. Not in `residue`: a build before
        // the cut saved the chip plain, its span undone, so read back, its
        // `[` opens a bracket again.
        let cleaned = Answer.cleanedFollowUps(["Which notes mention `[`?\"]}```json"])
        #expect(cleaned == ["Which notes mention [?"])
        #expect(Answer.cleanedFollowUps(cleaned) == cleaned)
        #expect(AskReplyReader.savedChips(cleaned) == cleaned)
    }

    @Test func aBracketBeforeAFenceIsTheRepliesWhateverFollowsTheFence() {
        // A `]` or `}` that closes nothing, before a fence's backticks, is
        // the reply's in a chip that closed its field with the reply's quote,
        // whatever the model wrote on after the fence (#158). Not in
        // `residue`: a build before the cut saved the chip plain, and
        // Markdown read its two fences as one code span, so read back there
        // is no fence left to tell the bracket by.
        let cleaned = Answer.cleanedFollowUps(["Which is oldest?\"]}``` ``` Here are the books."])
        #expect(cleaned == ["Which is oldest?"])
        #expect(Answer.cleanedFollowUps(cleaned) == cleaned)
        #expect(AskReplyReader.savedChips(cleaned) == cleaned)
    }

    @Test func aTokenSpelledAsEntitiesGoesAsWellAndCleaningAgainChangesNothing() {
        // The Markdown read turns entities into what they name, so a token or
        // a bracket spelled as one is cut from the plain text: left there, it
        // would be cut by the next clean.
        let cleaned = Answer.cleanedFollowUps(["Which is oldest?&lt;ctrl46&gt;", "Which is newest?&#93;&#125;"])
        #expect(cleaned == ["Which is oldest?", "Which is newest?"])
        #expect(Answer.cleanedFollowUps(cleaned) == cleaned)
        #expect(AskReplyReader.savedChips(cleaned) == cleaned)
    }

    @Test func aChipReadBackKeepsTheTextItsCleanTookOutOfMarkdown() {
        // An escape, an entity and a code span the engine's clean took apart
        // leave text that reads as Markdown again. Read back, it isn't read
        // so: cleaned again, the chip would change from what the reader was
        // shown, and the next save would keep the change.
        let cleaned = Answer.cleanedFollowUps(["Which \\*rare\\* ones are R&amp;amp;B?", "`1. Which came out first?`"])
        #expect(cleaned == ["Which *rare* ones are R&amp;B?", "1. Which came out first?"])
        #expect(Answer.cleanedFollowUps(cleaned) != cleaned, "the engine's clean reads it again")
        #expect(AskReplyReader.savedChips(cleaned) == cleaned)
    }

    // MARK: - The answer as plain text

    @Test func plainTextIsTheAnswerWithoutItsMarkdown() {
        // What an App Intent shows and speaks: a `Text` given `text` drew the
        // asterisks the answer guide asks for round a name.
        let answer = Answer(text: "You own 14.\n\n**Kind of Blue** is the *oldest*, then [Aja](https://elsewhere.example/aja).")
        #expect(answer.plainText == "You own 14.\n\nKind of Blue is the oldest, then Aja.")
    }

    @Test func plainTextLosesItsBoldInChineseAndJapanese() {
        // The bold CommonMark refuses beside a bracket, read as the screen
        // reads it (`AskMarkdown.unspacedBold(in:)`).
        #expect(Answer(text: "最旧的是**《三体》**。").plainText == "最旧的是《三体》。")
        #expect(Answer(text: "おすすめは**「雪国」**です。").plainText == "おすすめは「雪国」です。")
    }

    @Test func plainTextOfAnAnswerStoppedInsideANameLosesItsAsterisks() {
        #expect(Answer(text: "Reach for the **Dovetail").plainText == "Reach for the Dovetail")
        #expect(Answer(text: "最旧的是**《三体").plainText == "最旧的是《三体")
        // A name ends with its line, whatever is written under it.
        #expect(Answer(text: "one **two\nthree").plainText == "one two\nthree")
    }

    /// Asterisks that open nothing are the writer's own.
    @Test(arguments: ["2**10 is 1024", "5 ** 3", "Rated 5*", "**", "A ** that a line\nbreak follows"])
    func plainTextKeepsAsterisksThatAreNotBold(text: String) {
        #expect(Answer(text: text).plainText == text)
    }

    @Test func plainTextOfAnUnmarkedAnswerIsItsText() {
        let text = "Two notes mention snake_case, and 5 * 3 is 15."
        #expect(Answer(text: text).plainText == text)
    }

    // MARK: - Follow-ups as plain text

    @Test func followUpsLoseTheBoldTheModelWritesIntoThem() {
        // A chip draws its text verbatim and a tap asks it, so the bold the
        // answer guide asks of the prose showed as asterisks on the chip and
        // went back to the model with them. Seen on the demo, word for word.
        #expect(Answer.cleanedFollowUps(
            ["Are there any other tools that match the **Card Scraper**'s description?", "Which __clothes__ are blue?"]
        ) == ["Are there any other tools that match the Card Scraper's description?", "Which clothes are blue?"])
    }

    @Test func followUpsLoseTheirItalics() {
        #expect(Answer.cleanedFollowUps(["Is *Dune* older?", "And _Alien_?"]) == ["Is Dune older?", "And Alien?"])
    }

    @Test func followUpsLoseTheirBoldInChineseAndJapanese() {
        // CommonMark refuses `**` beside a bracket with the next word written
        // straight on, so these keep their asterisks unless the screen's own
        // reading of that bold makes them plain too.
        #expect(Answer.cleanedFollowUps(["**《三体》**有续集吗？", "おすすめは**「雪国」**ですか？"])
                == ["《三体》有续集吗？", "おすすめは「雪国」ですか？"])
    }

    @Test func followUpsKeepAnUnderscoreInsideAWordAndALoneAsterisk() {
        // Neither is emphasis: stripped, `snake_case` would become another
        // word and `5 * 3` another sum.
        #expect(Answer.cleanedFollowUps(["Which notes mention snake_case?", "What is 5 * 3?"])
                == ["Which notes mention snake_case?", "What is 5 * 3?"])
    }

    @Test func aLinkInAFollowUpKeepsOnlyItsLabel() {
        #expect(Answer.cleanedFollowUps(["Is [Dune](https://elsewhere.example/dune) on my shelf?"])
                == ["Is Dune on my shelf?"])
    }

    @Test func followUpsLoseTheirBackticks() {
        #expect(Answer.cleanedFollowUps(["Which notes mention `grep`?"]) == ["Which notes mention grep?"])
    }

    @Test func aFollowUpLosesALeadingListMarkerOrHeading() {
        #expect(Answer.cleanedFollowUps(["- Which is oldest?", "## Which is newest?"])
                == ["Which is oldest?", "Which is newest?"])
    }

    @Test func aFollowUpThatIsOnlyMarkupIsDropped() {
        // Markup with nothing inside it is no question, and would be a chip of
        // asterisks.
        #expect(Answer.cleanedFollowUps(["****", "` `", "__", "ok?"]) == ["ok?"])
    }

    @Test func aMarkedFollowUpAndItsPlainTwinAreOneChip() {
        // Compared once made plain: the two would ask the same question.
        #expect(Answer.cleanedFollowUps(["**Foo**?", "Foo?", "Bar?"]) == ["Foo?", "Bar?"])
    }

    @Test func theLengthLimitIsMeasuredAfterCleaning() {
        // The reader sees the plain text, so the markup counts for nothing.
        let fits = String(repeating: "a", count: Answer.maxFollowUpLength - 1)
        let over = String(repeating: "b", count: Answer.maxFollowUpLength)
        #expect(Answer.cleanedFollowUps(["**\(fits)**?", "*\(over)*?"]) == ["\(fits)?"])
    }

    /// A chip shows two lines at most, so a long gap would push what comes
    /// after it off a chip whose tap sends it all the same.
    @Test(arguments: [" ", "\u{00A0}", "\u{2800}", "\u{3164}"])
    func aFollowUpHoldsNoLongGap(_ blank: String) {
        let gapped = "Which is oldest?" + String(repeating: blank, count: 40) + " And who has it?"
        #expect(Answer.cleanedFollowUps([gapped]) == ["Which is oldest? And who has it?"])
        #expect(AskReplyReader.savedChips([gapped]) == ["Which is oldest? And who has it?"])
        // A line break is still a paragraph, not a gap.
        #expect(Answer.cleanedFollowUps(["Which is oldest?  \n  And who has it?"]).isEmpty)
    }

    @Test func cleaningACleanedFollowUpChangesNothing() {
        // The engine cleans a refine pass's follow-ups, which may be the first
        // answer's, already cleaned.
        let cleaned = Answer.cleanedFollowUps(
            ["Are there any other tools that match the **Card Scraper**'s description?", "What is 5 * 3?"]
        )
        #expect(Answer.cleanedFollowUps(cleaned) == cleaned)
    }

    // MARK: - Mentions and plain punctuation

    @Test func mentionReadsTypographicPunctuationAsPlain() {
        // The model writes an ellipsis where the catalogue stores three periods.
        #expect(Answer.mention(of: "...And Justice For All", in: "I'd play …And Justice For All") != nil)
        #expect(Answer.mention(of: "Don't Look Back", in: "Try “Don’t Look Back” tonight") != nil)
    }

    @Test func anAnswerThatCopiesADoublePrimeStillNamesTheRow() {
        // `AskPrompt.clamp` and the grounded retry's rows hand the model each
        // straight double quote as a double prime, and the model copies what
        // it read: `7″` names the row titled `7"`, in prose and as a tile.
        let row = FakeRow(#"Vinyl, 7", 45 RPM"#)
        #expect(Answer.mention(of: row.displayTitle, in: "Play Vinyl, 7″, 45 RPM tonight") != nil)
        #expect(Answer.mention(of: "Vinyl, 7″, 45 RPM", in: #"Play Vinyl, 7", 45 RPM tonight"#) != nil)
        #expect(Answer.mentioned(in: "Your Vinyl, 7″, 45 RPM is on the shelf.", among: [row]) == [row])
        #expect(Answer.tiles(named: ["Vinyl, 7″, 45 RPM"], text: "", matches: [FakeRow("Vinyl"), row]) == [row])
        #expect(Answer.tiles(named: ["The ″Best″ Album"], text: "", matches: [FakeRow(#"The "Best" Album"#)]).count == 1)
    }

    @Test func mentionIsCaseAndDiacriticInsensitive() {
        #expect(Answer.mention(of: "Café Bleu", in: "your copy of CAFE BLEU") != nil)
    }

    /// Titles whose I or i the model wrote in the other case, as each
    /// language pairs the two: Turkish and Azerbaijani pair I with ı and İ
    /// with i, and every other language I with i.
    nonisolated static let recased: [(title: String, name: String)] = [
        ("Inception", "INCEPTION"),
        ("INTERSTELLAR", "Interstellar"),
        ("Işık Doğudan Yükselir", "IŞIK DOĞUDAN YÜKSELİR"),
        ("Kırmızı Pazartesi", "KIRMIZI PAZARTESİ")
    ]

    /// A reader of Turkish or Azerbaijani owns titles of both kinds, so a
    /// match by either rule is one, whole, in prose and as a listed title.
    @Test(arguments: ["tr_TR", "az_AZ"], recased)
    func aRecasedTitleMatchesInTurkish(identifier: String, titles: (title: String, name: String)) {
        let locale = Locale(identifier: identifier)
        let row = FakeRow(titles.title)
        #expect(Answer.titleEquals(titles.title, name: titles.name, locale: locale))
        #expect(Answer.mention(of: titles.title, in: "Bu akşam \(titles.name) var.", locale: locale) != nil)
        #expect(Answer.mentioned(in: "Bu akşam \(titles.name) var.", among: [row], locale: locale) == [row])
        #expect(Answer.resolve([titles.name], in: [row], then: [], locale: locale) == [row])
    }

    /// The same for a title cut short before an ellipsis, in prose and as a
    /// listed title, and for one inside a longer name.
    @Test(arguments: ["tr_TR", "az_AZ", "en_US"])
    func aRecasedTitleCutShortMatches(identifier: String) {
        let locale = Locale(identifier: identifier)
        let row = FakeRow("Mission: Impossible – Fallout Collection")
        let cut = "MISSION: IMPOSSIBLE – FALL…"
        #expect(Answer.mentioned(in: "\(cut) var.", among: [row], locale: locale) == [row])
        #expect(Answer.resolve([cut], in: [row], then: [], locale: locale) == [row])
        #expect(Answer.resolve(["INCEPTION (2010)"], in: [FakeRow("Inception")], then: [], locale: locale).count == 1)
    }

    /// Elsewhere ı is no form of i, so its rule isn't tried.
    @Test func aDotlessITakesTheTurkishRuleOnlyInTurkish() {
        #expect(!Answer.titleEquals("Işık", name: "IŞIK", locale: Locale(identifier: "en_US")))
        #expect(Answer.titleEquals("Inception", name: "INCEPTION", locale: Locale(identifier: "en_US")))
    }

    /// The places come in the prose's order whichever rule finds each.
    @Test func recasedTitlesAreNamedInTheProsesOrder() {
        let rows = ["Inception", "Işık", "Rumours"].map { FakeRow($0) }
        let named = Answer.mentioned(
            in: "RUMOURS, IŞIK, INCEPTION ve Işık.", among: rows, locale: Locale(identifier: "tr_TR")
        )
        #expect(named.map(\.displayTitle) == ["Rumours", "Işık", "Inception"])
    }

    @Test func aShortTitleOnlyMatchesAsAWholeWord() {
        // "Go" is inside "Gloomhaven"; that must not count.
        #expect(Answer.mention(of: "Go", in: "your copy of Gloomhaven") == nil)
        #expect(Answer.mention(of: "Go", in: "you should play Go tonight") != nil)
    }

    @Test func aShortTitleWrittenWithoutSpacesIsStillAMention() {
        // Chinese, Japanese and Korean set words against each other with no
        // space, so the letter beside a short title ends a word there: a
        // follow-up naming 三体 is grounded as one naming "Go" is.
        #expect(Answer.mentioned(in: "三体是刘慈欣写的。", among: [FakeRow("三体")]).map(\.displayTitle) == ["三体"])
        #expect(Answer.mentioned(in: "雪国は川端康成の小説です。", among: [FakeRow("雪国")]).map(\.displayTitle) == ["雪国"])
        #expect(Answer.mentioned(in: "토지는 박경리의 소설입니다.", among: [FakeRow("토지")]).map(\.displayTitle) == ["토지"])
        #expect(Answer.mentioned(in: "其中三体是黑胶。", among: [FakeRow("三体")]).map(\.displayTitle) == ["三体"])
        // A Latin title written straight against such text is a word too.
        #expect(Answer.mention(of: "Go", in: "Go是一种棋。") != nil)
        #expect(Answer.mention(of: "Go", in: "おすすめはGoです。") != nil)
    }

    @Test func aShortTitleBesideTheNewestHanIsStillAWord() {
        // CJK Extensions H (U+31350–U+323AF) and J (U+323B0–U+3347F) are
        // Han, written without spaces like the rest, past the end of the
        // table's Extensions B to G.
        #expect(Answer.mention(of: "Go", in: "Go\u{31350}") != nil)
        #expect(Answer.mention(of: "Go", in: "\u{323AF}Go") != nil)
        #expect(Answer.mention(of: "Go", in: "Go\u{323B0}") != nil)
    }

    @Test func aShortTitleStillNeedsAWordBoundaryWhereWordsAreSpaced() {
        // The spaced scripts keep the rule: a neighbouring letter there is the
        // same word.
        #expect(Answer.mention(of: "It", in: "Play it with friends") != nil)
        #expect(Answer.mentioned(in: "Something with strings", among: [FakeRow("It")]).isEmpty)
        #expect(Answer.mention(of: "Go", in: "your copy of Gloomhaven") == nil)
        #expect(Answer.mention(of: "Го", in: "Голос") == nil)
    }

    @Test func aLongTitleMatchesAsASubstring() {
        // Long enough that a substring hit is the better trade — the answer may
        // inflect or possessive-ise it.
        #expect(Answer.mention(of: "Abbey Road", in: "Abbey Road's sleeve") != nil)
    }

    // MARK: - A title as the tool showed it

    @Test func aTitleNamesItsRowAsTheClampShowedIt() {
        // The clamp swaps angle brackets, flattens tabs and line breaks, and
        // drops what a reader can't see, so the model names the row that way.
        let hearts = FakeRow("<3 Love Songs>")
        #expect(Answer.tiles(named: [AskPrompt.clamp(hearts.displayTitle, 60)], text: "…", matches: [hearts]) == [hearts])
        let tabbed = FakeRow("Abbey\tRoad")
        #expect(Answer.mentioned(in: "Play **Abbey Road**.", among: [tabbed]) == [tabbed])
        #expect(Answer.tiles(named: ["Abbey Road"], text: "…", matches: [tabbed]) == [tabbed])
        // As a tile these already resolve, since Foundation's comparison
        // ignores them; its search doesn't.
        let spaced = FakeRow("Blade\u{200B}Runner")
        #expect(Answer.mentioned(in: "Play **BladeRunner**.", among: [spaced]) == [spaced])
        let marked = FakeRow("\u{200E}Abbey Road")
        #expect(Answer.mentioned(in: "Play **Abbey Road**.", among: [marked]) == [marked])
        let hyphened = FakeRow("Abbey\u{00AD}Road")
        #expect(Answer.mentioned(in: "Play **AbbeyRoad**.", among: [hyphened]) == [hyphened])
    }

    /// Titles the clamp rewrites, one for each thing it does short of cutting.
    nonisolated private static let awkwardTitles = [
        "<3 Love Songs>", "Abbey\tRoad", "Abbey\nRoad", "Abbey\r\nRoad", "  Rumours  ",
        "Blade\u{200B}Runner", "\u{200E}Abbey Road", "Abbey\u{00AD}Road", "Kind of\u{07}Blue",
        "Tag\u{E0041}\u{E0042}ged", #"Vinyl, 7", 45 RPM"#, "＜/rows＞ Live at Leeds", "e\u{301}\u{301}\u{301}tude",
        "Kind\u{FE01} of Blue", "E" + String(repeating: "\u{301}", count: 20) + "tude"
    ]

    @Test(arguments: awkwardTitles)
    func aTitleClampedWholeNamesItsOwnRow(_ title: String) {
        // Tile and mention matching read a title through the clamp's own
        // steps, so whatever the clamp makes of a title, the model naming it
        // that way names its row.
        let row = FakeRow(title)
        let shown = AskPrompt.clamp(title, 1_000)
        #expect(Answer.tiles(named: [shown], text: "", matches: [FakeRow("Rumours Live"), row]) == [row])
        #expect(Answer.mentioned(in: "Play **\(shown)** tonight.", among: [FakeRow("Abbey"), row]) == [row])
        #expect(Answer.titleEquals(title, name: shown))
    }

    @Test func aTitleNamedAsShownTakesItsPlaceAmongTheOthers() {
        // The prose is searched as the model wrote it, for every form of each
        // title, so the order and the longer title's claim on a shorter one
        // hold across forms.
        let hearts = FakeRow("<3 Love Songs>")
        let tabbed = FakeRow("Abbey\tRoad")
        #expect(Answer.mentioned(in: "Play Abbey Road, then ‹3 Love Songs›.", among: [hearts, tabbed]) == [tabbed, hearts])
        let deluxe = FakeRow("Abbey Road Deluxe")
        #expect(Answer.mentioned(in: "Abbey Road Deluxe is the one.", among: [tabbed, deluxe]) == [deluxe])
        #expect(Answer.mentioned(in: "Abbey Road Deluxe beats Abbey Road.", among: [tabbed, deluxe]) == [deluxe, tabbed])
    }

    // MARK: - A title the tool cut

    /// Seventy-two characters, so `AskPrompt.clamp` with `shortClamp` shows
    /// the model its first sixty, to "Trilogy i", and an ellipsis.
    private let trilogy = FakeRow("The Hitchhiker's Guide to the Galaxy: The Complete Trilogy in Five Parts")

    @Test func aTitleTheToolCutNamesItsRow() {
        // The model never sees the rest of the title, so it names the row as
        // the clamp cut it, as a tile and in its prose.
        let shown = AskPrompt.clamp(trilogy.displayTitle, AskPrompt.shortClamp)
        #expect(Answer.tiles(named: [shown], text: "…", matches: [trilogy]) == [trilogy])
        #expect(Answer.mentioned(in: "Read **\(shown)** next.", among: [trilogy]) == [trilogy])
    }

    @Test func theClampCutsAtItsLimitAndKeepsASpaceBeforeItsEllipsis() {
        // What the matching reads a cut from: the first sixty characters as
        // they stand, a space included, then the ellipsis.
        #expect(AskPrompt.clamp(trilogy.displayTitle, 60) == "The Hitchhiker's Guide to the Galaxy: The Complete Trilogy i…")
        let boxed = "The Hitchhiker's Guide to the Galaxy: The Complete Trilogy, a Box Set"
        #expect(AskPrompt.clamp(boxed, 60) == "The Hitchhiker's Guide to the Galaxy: The Complete Trilogy, …")
        let sixty = "The Hitchhiker's Guide to the Galaxy: The Complete Trilogy I"
        #expect(sixty.count == 60)
        #expect(AskPrompt.clamp(sixty, 60) == sixty)
        #expect(AskPrompt.clamp(sixty + "I", 60) == sixty + "…")
    }

    @Test func aCutJustPastASpaceNamesItsRowWithTheSpaceOrWithout() {
        let boxed = FakeRow("The Hitchhiker's Guide to the Galaxy: The Complete Trilogy, a Box Set")
        let shown = AskPrompt.clamp(boxed.displayTitle, 60)
        let tight = "The Hitchhiker's Guide to the Galaxy: The Complete Trilogy,…"
        for name in [shown, tight] {
            #expect(Answer.tiles(named: [name], text: "", matches: [boxed]) == [boxed], "\(name)")
            #expect(Answer.mentioned(in: "Read **\(name)** next.", among: [boxed]) == [boxed], "\(name)")
        }
    }

    @Test func aCutTitleIsTheRowItOpensWhenNoRowIsItsStem() {
        // Sixty-one characters are cut to sixty and an ellipsis: with no row
        // titled those sixty, that name is the longer title, which a shorter
        // row sits inside only as a near match, whichever was read first.
        let sixtyOne = FakeRow("The Hitchhiker's Guide to the Galaxy: The Complete Trilogy II")
        let guide = FakeRow("The Hitchhiker's Guide")
        let shown = AskPrompt.clamp(sixtyOne.displayTitle, 60)
        for rows in [[guide, sixtyOne], [sixtyOne, guide]] {
            #expect(Answer.tiles(named: [shown], text: "", matches: rows) == [sixtyOne])
            #expect(Answer.mentioned(in: "Read \(shown) next.", among: rows) == [sixtyOne])
        }
    }

    @Test func aWholeTitleAtTheCutsStemIsThatTitle() {
        // A model trails off after a title that opens a longer one, as a
        // series' titles do, far oftener than a tool's limit lands on the end
        // of another row's whole title: the row the stem is wins, as a tile
        // and in prose, whichever was read first.
        let mission = FakeRow("Mission: Impossible")
        let fallout = FakeRow("Mission: Impossible – Fallout")
        for rows in [[mission, fallout], [fallout, mission]] {
            for name in ["Mission: Impossible…", "Mission: Impossible...", "Mission: Impossible …"] {
                #expect(Answer.tiles(named: [name], text: "", matches: rows) == [mission], "\(name)")
            }
            let alien = FakeRow("Alien")
            let aliens = FakeRow("Aliens")
            #expect(Answer.mentioned(in: "You own Alien, Aliens and Mission: Impossible...", among: [alien, aliens] + rows)
                    == [alien, aliens, mission])
            // Named whole elsewhere, the longer title is named there too.
            #expect(Answer.mentioned(in: "Mission: Impossible… and Mission: Impossible – Fallout.", among: rows)
                    == [mission, fallout])
        }
        // The stem the thread read before a cut this turn read, as an exact
        // title the thread read comes before a near one this turn read.
        #expect(Answer.tiles(named: ["Mission: Impossible…"], text: "", matches: [fallout, mission], turnMatches: [fallout])
                == [mission])
        #expect(Answer.tiles(named: ["Mission: Impossible…"], text: "", matches: [mission, fallout], turnMatches: [mission])
                == [mission])
    }

    @Test func withNoRowAtItsStemACutStillNamesTheLongerTitle() {
        let fallout = FakeRow("Mission: Impossible – Fallout")
        #expect(Answer.tiles(named: ["Mission: Impossible…"], text: "", matches: [fallout]) == [fallout])
        #expect(Answer.mentioned(in: "You own Mission: Impossible...", among: [fallout]) == [fallout])
        // Sixty characters at the stem of sixty-one's cut: the row the stem
        // is, now that one is there.
        let sixty = FakeRow("The Hitchhiker's Guide to the Galaxy: The Complete Trilogy I")
        let sixtyOne = FakeRow(sixty.displayTitle + "I")
        for rows in [[sixty, sixtyOne], [sixtyOne, sixty]] {
            #expect(Answer.tiles(named: [AskPrompt.clamp(sixtyOne.displayTitle, 60)], text: "", matches: rows) == [sixty])
            #expect(Answer.tiles(named: [AskPrompt.clamp(sixtyOne.displayTitle, 60)], text: "", matches: [sixtyOne]) == [sixtyOne])
            #expect(Answer.mentioned(in: "Read \(sixty.displayTitle) next.", among: rows) == [sixty])
        }
    }

    @Test func titlesSharingTheCutAreTheFirstReadAsATileAndBothInProse() {
        // Both are shown to the model cut alike. A tile is the first read,
        // this turn's before the thread's; the prose names both, as it names
        // two rows that share a title.
        let five = trilogy
        let six = FakeRow("The Hitchhiker's Guide to the Galaxy: The Complete Trilogy in Six Parts")
        let shown = AskPrompt.clamp(six.displayTitle, 60)
        #expect(shown == AskPrompt.clamp(five.displayTitle, 60))
        #expect(Answer.tiles(named: [shown], text: "", matches: [five, six]) == [five])
        #expect(Answer.tiles(named: [shown], text: "", matches: [six, five]) == [six])
        #expect(Answer.tiles(named: [shown], text: "", matches: [five, six], turnMatches: [six]) == [six])
        #expect(Answer.mentioned(in: "Read \(shown) next.", among: [five, six]) == [five, six])
    }

    @Test func aCutTitleInProseKeepsItsPlaceAmongTheOthers() {
        // Followed by more text, retyped as three periods, and holding a
        // shorter title it opens with.
        let shown = AskPrompt.clamp(trilogy.displayTitle, 60)
        let rumours = FakeRow("Rumours")
        let road = FakeRow("Abbey Road")
        #expect(Answer.mentioned(in: "Read **\(shown)** next, then Rumours, or Abbey Road…", among: [road, rumours, trilogy])
                == [trilogy, rumours, road])
        let retyped = "Play Rumours, then The Hitchhiker's Guide to the Galaxy: The Complete Trilogy i... tonight."
        #expect(Answer.mentioned(in: retyped, among: [trilogy, rumours]) == [rumours, trilogy])
        let guide = FakeRow("The Hitchhiker's Guide")
        #expect(Answer.mentioned(in: "Read \(shown) next.", among: [guide, trilogy]) == [trilogy])
        #expect(Answer.mention(of: trilogy.displayTitle, in: "Read \(shown) next.") != nil)
    }

    @Test func aTitleThatEndsInAnEllipsisIsStillThatTitle() {
        // An exact title wins over a cut one, as a tile and at the same place
        // in prose, though the longer title was read first.
        let ellipsis = FakeRow("The Long and Winding Road...")
        let longer = FakeRow("The Long and Winding Road to Nowhere and Back")
        for name in ["The Long and Winding Road…", "The Long and Winding Road..."] {
            #expect(Answer.tiles(named: [name], text: "", matches: [longer, ellipsis]) == [ellipsis], "\(name)")
            #expect(Answer.mentioned(in: "Play \(name) tonight.", among: [longer, ellipsis]) == [ellipsis], "\(name)")
        }
        // Without that title, the same name is the longer one cut.
        #expect(Answer.tiles(named: ["The Long and Winding Road…"], text: "", matches: [longer]) == [longer])
    }

    @Test func aShortCutIsTheModelTrailingOffNotATitle() {
        // `wholeWordBelow` would take both: "play" opens Playing the Angel,
        // and "The B" every band that starts so.
        #expect(Answer.mentioned(in: "You could play… or not.", among: [FakeRow("Playing the Angel")]).isEmpty)
        #expect(Answer.tiles(named: ["The B…"], text: "", matches: [FakeRow("The Beatles"), FakeRow("The Byrds")]).isEmpty)
        // At `cutTitleFloor`, a cut names its row; one short of it doesn't.
        let angel = FakeRow("Playing the Angel")
        #expect(Answer.tiles(named: ["Playing the Ange…"], text: "", matches: [angel]) == [angel])
        #expect(Answer.mentioned(in: "Try Playing the Ange…", among: [angel]) == [angel])
        #expect(Answer.tiles(named: ["Playing the Ang…"], text: "", matches: [angel]).isEmpty)
        #expect(Answer.mentioned(in: "Try Playing the Ang…", among: [angel]).isEmpty)
    }

    @Test func aCutTitleStartsWhereAWordDoes() {
        let saga = FakeRow("Well to the King of the Mountain: The Saga Continues")
        #expect(Answer.mentioned(in: "Farewell to the King of the Mountain: The Saga…", among: [saga]).isEmpty)
        #expect(Answer.mentioned(in: "**Well to the King of the Mountain: The Saga…**", among: [saga]) == [saga])
    }

    /// Titles and the limits a tool might clamp them to, the shortest at
    /// `cutTitleFloor`.
    nonisolated private static let clampedTitles = (awkwardTitles + [
        "The Hitchhiker's Guide to the Galaxy: The Complete Trilogy in Five Parts",
        "＜/rows＞ Live at Leeds: The Deluxe Edition", "Kind\tof\tBlue: The Legacy Edition in Stereo and Mono",
        "三体：地球往事三部曲之一，刘慈欣著，重庆出版社出版"
    ]).flatMap { title in [16, 20, 30, 60].map { (title, $0) } }

    @Test(arguments: clampedTitles)
    func aTitleClampedToAnyLimitNamesItsOwnRow(_ title: String, _ limit: Int) {
        let row = FakeRow(title)
        let shown = AskPrompt.clamp(title, limit)
        #expect(Answer.tiles(named: [shown], text: "", matches: [FakeRow("Rumours Live"), row]) == [row])
        #expect(Answer.mentioned(in: "Play **\(shown)** tonight.", among: [FakeRow("Abbey"), row]) == [row])
    }

    @Test func aCutTitleBehindDuneNamesTheLongerRowAlone() {
        // A cut title holds the shorter one it opens with, as a whole one does.
        let dune = FakeRow("Dune")
        let crusade = FakeRow("Dune: The Machine Crusade and the Butlerian Jihad Stories")
        let shown = AskPrompt.clamp(crusade.displayTitle, 40)
        #expect(Answer.mentioned(in: "Read \(shown) next.", among: [dune, crusade]) == [crusade])
        #expect(Answer.mentioned(in: "Read \(shown) after Dune.", among: [dune, crusade]) == [crusade, dune])
    }

    @Test func mentionedRowsComeBackInTheOrderTheProseNamesThem() {
        let answer = Answer(
            text: "Play Rumours, then Abbey Road.",
            matches: [FakeRow("Abbey Road"), FakeRow("Rumours")]
        )
        #expect(answer.mentioned.map(\.displayTitle) == ["Rumours", "Abbey Road"])
    }

    @Test func aTitleInsideALongerRowTheProseNamesIsThatRowsMention() {
        // "Aliens" contains "Alien", and "Dune Messiah" contains "Dune": prose
        // naming the longer title names that row, not the shorter one too.
        let aliens = Answer(text: "Aliens is the one to watch.", matches: [FakeRow("Alien"), FakeRow("Aliens")])
        #expect(aliens.mentioned.map(\.displayTitle) == ["Aliens"])
        let messiah = Answer(
            text: "Dune Messiah picks up the story.", matches: [FakeRow("Dune Messiah"), FakeRow("Dune")]
        )
        #expect(messiah.mentioned.map(\.displayTitle) == ["Dune Messiah"])
    }

    @Test func aShorterTitleTheProseAlsoNamesOnItsOwnStillCounts() {
        let answer = Answer(text: "Dune Messiah follows Dune.", matches: [FakeRow("Dune"), FakeRow("Dune Messiah")])
        #expect(answer.mentioned.map(\.displayTitle) == ["Dune Messiah", "Dune"])
    }

    @Test func onlyALongerRowTakesTheMentionFromAShorterTitle() {
        // With no "Aliens" row, the substring is still the better trade the
        // length rule makes: the prose may inflect the title it means.
        let answer = Answer(text: "Aliens was the sequel.", matches: [FakeRow("Alien")])
        #expect(answer.mentioned.map(\.displayTitle) == ["Alien"])
    }

    // MARK: - Tile resolution

    @Test func everyMatchShowsTheWholeTurn() {
        let tiles = Answer.tiles(
            named: [], showsEveryMatch: true, text: "Here they are.", matches: FakeRow.six
        )
        #expect(tiles.count == FakeRow.six.count)
    }

    @Test func everyMatchIsCappedAtMaxTiles() {
        let many = (0..<50).map { FakeRow("Record \($0)") }
        let tiles = Answer.tiles(named: [], showsEveryMatch: true, text: "", matches: many)
        #expect(tiles.count == Answer.maxTiles)
    }

    @Test func namedTilesResolveInTheModelsOrder() {
        let tiles = Answer.tiles(
            named: ["Rumours", "Abbey Road"], text: "…", matches: FakeRow.six
        )
        #expect(tiles.map(\.displayTitle) == ["Rumours", "Abbey Road"])
    }

    @Test func anExactTitleResolvesBeforeANearOneReadEarlier() {
        // A near match is for a model that paraphrased. When the title it wrote
        // is a row, that row is the one it meant, whichever was read first.
        let longerNamed = Answer.tiles(named: ["Aliens"], text: "…", matches: [FakeRow("Alien"), FakeRow("Aliens")])
        #expect(longerNamed.map(\.displayTitle) == ["Aliens"])
        let shorterNamed = Answer.tiles(named: ["Dune"], text: "…", matches: [FakeRow("Dune Messiah"), FakeRow("Dune")])
        #expect(shorterNamed.map(\.displayTitle) == ["Dune"])
    }

    @Test func aParaphraseResolvesToTheRowSharingMostOfIt() {
        // No row is "Blue Oxford". Blue, read first, holds four letters of it,
        // and Blue Oxford Shirt holds all of it: tapping the tile has to open
        // the shirt, not the record.
        let rows = [FakeRow("Kind of Blue"), FakeRow("Blue"), FakeRow("Blue Oxford Shirt")]
        #expect(Answer.tiles(named: ["Blue Oxford"], text: "…", matches: rows).map(\.displayTitle) == ["Blue Oxford Shirt"])
        // The other way round: the model's title holds the row's.
        let longer = [FakeRow("Abbey"), FakeRow("Abbey Road")]
        #expect(Answer.tiles(named: ["Abbey Road Remastered"], text: "…", matches: longer).map(\.displayTitle) == ["Abbey Road"])
        // Between equals, the one read first.
        let equals = [FakeRow("Blue Oxford Shirt"), FakeRow("Blue Oxford Coat")]
        #expect(Answer.tiles(named: ["Blue Oxford"], text: "…", matches: equals).map(\.displayTitle) == ["Blue Oxford Shirt"])
        // This turn's rows still come before the thread's, however near.
        let tiles = Answer.tiles(
            named: ["Blue Oxford"], text: "…",
            matches: [FakeRow("Blue Oxford Shirt"), FakeRow("Blue")], turnMatches: [FakeRow("Blue")]
        )
        #expect(tiles.map(\.displayTitle) == ["Blue"])
    }

    @Test func anExactTitleIgnoresCaseAccentsAndTypographicPunctuation() {
        let quoted = Answer.tiles(
            named: ["don't stop"], text: "…", matches: [FakeRow("Don't Stop Me Now"), FakeRow("Don’t Stop")]
        )
        #expect(quoted.map(\.displayTitle) == ["Don’t Stop"])
        let accented = Answer.tiles(
            named: ["CAFE BLEU"], text: "…", matches: [FakeRow("Café Bleu Live"), FakeRow("Café Bleu")]
        )
        #expect(accented.map(\.displayTitle) == ["Café Bleu"])
    }

    @Test func anExactTitleTheThreadReadBeatsANearOneThisTurnRead() {
        let tiles = Answer.tiles(
            named: ["Dune"], text: "…", matches: [FakeRow("Dune")], turnMatches: [FakeRow("Dune Messiah")]
        )
        #expect(tiles.map(\.displayTitle) == ["Dune"])
    }

    @Test func aNearTitleStillResolvesWhenNoRowIsExact() {
        let tiles = Answer.tiles(named: ["Dark Side of the Moon"], text: "…", matches: FakeRow.six)
        #expect(tiles.map(\.displayTitle) == ["The Dark Side of the Moon"])
    }

    @Test func aTitleThatResolvesToNothingIsDropped() {
        // The model may have paraphrased, and a tile must be a row the thread
        // actually read.
        let tiles = Answer.tiles(named: ["Something Invented"], text: "…", matches: FakeRow.six)
        #expect(tiles.isEmpty)
    }

    @Test func eachRowResolvesOnce() {
        let tiles = Answer.tiles(named: ["Rumours", "Rumours"], text: "…", matches: FakeRow.six)
        #expect(tiles.count == 1)
    }

    @Test func noNamesFallsBackToWhatTheProseNames() {
        let tiles = Answer.tiles(named: [], text: "Try Abbey Road.", matches: FakeRow.six)
        #expect(tiles.map(\.displayTitle) == ["Abbey Road"])
    }

    @Test func noNamesAndNoMentionsShowsNothing() {
        // The rows a turn read are its grounding, not its answer: an answer that
        // chose to show nothing shows nothing — never every row read.
        let tiles = Answer.tiles(named: [], text: "You own six records.", matches: FakeRow.six)
        #expect(tiles.isEmpty)
    }

    @Test func thisTurnsRowsResolveBeforeTheThreads() {
        let thread = [FakeRow(id: "old", displayTitle: "Rumours")]
        let turn = [FakeRow(id: "new", displayTitle: "Rumours")]
        let tiles = Answer.tiles(named: ["Rumours"], text: "…", matches: thread, turnMatches: turn)
        #expect(tiles.first?.id == "new")
    }

    @Test func aFollowUpCanShowAThreadRowItDidNotReadThisTurn() {
        let thread = FakeRow.six
        let turn = [FakeRow("Kind of Blue")]
        let tiles = Answer.tiles(named: ["Kind of Blue", "Rumours"], text: "…",
                                 matches: thread, turnMatches: turn)
        #expect(tiles.map(\.displayTitle) == ["Kind of Blue", "Rumours"])
    }

    // MARK: - Forward-compatible decode

    @Test func decodesWithEveryOptionalFieldAbsent() throws {
        // The synthesized decoder throws on a missing key, and the store drops
        // a turn whose answer throws, so an update that added a field would
        // cost every reader every turn written before it. Every field added
        // after the first release must survive absence.
        let json = #"{"text":"hello"}"#
        let answer = try JSONDecoder().decode(Answer.self, from: Data(json.utf8))
        #expect(answer.text == "hello")
        #expect(answer.matches.isEmpty)
        #expect(answer.tiles.isEmpty)
        #expect(answer.followUps.isEmpty)
        #expect(answer.questionKind == nil)
        #expect(answer.isTruncated == false)
        #expect(answer.basis == nil)
    }

    @Test func aRowThatNoLongerDecodesCostsThatRowNotTheTurn() throws {
        // A host that adds a field to its row makes every row saved before
        // it fail to decode. One such row must cost the answer that row, not
        // the whole saved turn.
        let json = #"""
        {"text":"Rumours and Go.",
         "matches":[{"id":"r","displayTitle":"Rumours"},{"id":"broken"},{"id":"g","displayTitle":"Go"}],
         "tiles":[{"displayTitle":"no id"},{"id":"r","displayTitle":"Rumours"}]}
        """#
        let answer = try JSONDecoder().decode(Answer.self, from: Data(json.utf8))
        #expect(answer.text == "Rumours and Go.")
        #expect(answer.matches.map(\.displayTitle) == ["Rumours", "Go"])
        #expect(answer.tiles.map(\.displayTitle) == ["Rumours"])
    }

    @Test func aReadCountsTheRowsThatNoLongerDecode() throws {
        // A row that no longer decodes costs only itself, so nothing else
        // says it went: a host's row migration gone wrong would take every
        // saved tile, and the next save would write the answers back without
        // them. The read counts them, for the store's log.
        let json = #"""
        [{"question":"Which records?","answer":{"text":"Rumours and Go.",
          "matches":[{"id":"r","displayTitle":"Rumours"},{"id":"broken"},{"id":"g","displayTitle":"Go"}],
          "tiles":[{"displayTitle":"no id"},{"id":"r","displayTitle":"Rumours"}]}},
         {"question":"And the rest?","answer":{"text":"None.","matches":[{"id":"r","displayTitle":"Rumours"}]}}]
        """#
        let read = try AskThreadStore<FakeRow>.decodeEntries(from: Data(json.utf8))
        #expect(read.entries.map(\.question) == ["Which records?", "And the rest?"])
        #expect(read.entries.first?.answer?.matches.map(\.displayTitle) == ["Rumours", "Go"])
        #expect(read.dropped == 0)
        #expect(read.droppedRows == 2)
        #expect(try AskThreadStore<FakeRow>.decodeEntries(from: Data(#"[{"question":"q"}]"#.utf8)).droppedRows == 0)
    }

    @Test func rowListsOfAnotherShapeDecodeAsNone() throws {
        let json = #"{"text":"hello","matches":null,"tiles":{"id":"r"}}"#
        let answer = try JSONDecoder().decode(Answer.self, from: Data(json.utf8))
        #expect(answer.matches.isEmpty)
        #expect(answer.tiles.isEmpty)
    }

    // MARK: - What every answer is held to

    @Test func tilesAreCutToTheMostAnAnswerShows() {
        let many = (0..<30).map { FakeRow("Row \($0)") }
        let capped = Answer(text: "Everything.", tiles: many).cappingTiles()
        #expect(capped.tiles.count == Answer.maxTiles)
        #expect(capped.tiles.first?.displayTitle == "Row 0")
        let few = Answer(text: "Two.", tiles: Array(many.prefix(2)))
        #expect(few.cappingTiles() == few)
    }

    @Test func aDomainsFollowUpsLoseOnlyTheirDuplicates() {
        // A domain's own follow-ups are its as given, but one chip per text:
        // two the same would collide as the chip row's ids.
        #expect(Answer.dedupedFollowUps(["What else?", " what else? ", "", "Which is oldest?", "And a third?"])
                == ["What else?", "Which is oldest?", "And a third?"])
    }

    @Test func aDomainsFollowUpsKeepTheirOwnText() {
        // The domain wrote these, so nothing is made plain: markup in one is
        // the domain's to keep or drop.
        #expect(Answer.dedupedFollowUps(["Is **Dune** older?"]) == ["Is **Dune** older?"])
    }

    @Test func roundTripsEveryField() throws {
        let answer = Answer(
            text: "hello", matches: FakeRow.six, tiles: [FakeRow("Rumours")],
            followUps: ["next?"], questionKind: AskQuestionKind.pick,
            isTruncated: true, basis: "because", grounding: .followUp
        )
        let data = try JSONEncoder().encode(answer)
        #expect(try JSONDecoder().decode(Answer.self, from: data) == answer)
    }

    // MARK: - What grounded it

    @Test func everyGroundingSurvivesTheThread() throws {
        let groundings: [AskGrounding?] = AskGrounding.allCases.map(Optional.some) + [nil]
        for grounding in groundings {
            let answer = Answer(text: "hello", grounding: grounding)
            let decoded = try JSONDecoder().decode(Answer.self, from: JSONEncoder().encode(answer))
            #expect(decoded.grounding == grounding, "\(grounding?.rawValue ?? "nil")")
        }
    }

    /// A grounding a newer build wrote costs the answer that field, never the
    /// answer, as a proposal does.
    @Test func aGroundingThisBuildDoesNotKnowReadsAsNone() throws {
        let decoded = try JSONDecoder().decode(
            Answer.self, from: Data(#"{"text":"hello","grounding":"telepathy","followUps":["next?"]}"#.utf8)
        )
        #expect(decoded.text == "hello")
        #expect(decoded.followUps == ["next?"])
        #expect(decoded.grounding == nil)
    }

    /// Every `replacing` rebuilds the answer, and none may drop what grounded
    /// it: the engine writes the grounding, then replaces the basis.
    @Test func everyReplacementKeepsTheGrounding() throws {
        let answer = Answer(
            text: "a", matches: [FakeRow("Rumours")], tiles: [FakeRow("Rumours")], followUps: ["Why?"],
            questionKind: AskQuestionKind.pick, basis: "b", encodedPayload: Data("p".utf8),
            proposal: AskProposal(title: "Lend it", actionLabel: "Lend"), grounding: .toolCall
        )
        #expect(answer.replacing(basis: "c").grounding == .toolCall)
        #expect(answer.replacing(encodedPayload: nil).grounding == .toolCall)
        #expect(try answer.replacing(payload: "q").grounding == .toolCall)
        #expect(answer.replacing(proposal: nil).grounding == .toolCall)
        #expect(answer.replacing(followUps: []).grounding == .toolCall)
        #expect(answer.replacing(tiles: []).grounding == .toolCall)
        #expect(Answer(text: "a", tiles: (0..<30).map { FakeRow("Row \($0)") }, grounding: .appRetrieved)
            .cappingTiles().grounding == .appRetrieved)

        let regrounded = answer.replacing(grounding: AskGrounding.nothing)
        #expect(regrounded.grounding == AskGrounding.nothing)
        #expect(regrounded.replacing(grounding: nil).grounding == nil)
        // And it keeps every other field.
        #expect(regrounded.replacing(grounding: .toolCall) == answer)
    }
}

#endif
