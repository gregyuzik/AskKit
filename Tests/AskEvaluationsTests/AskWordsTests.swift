#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import Foundation
import Testing

@testable import AskEvaluations

/// What counts as an answer saying something.
@Suite(.timeLimit(.minutes(1))) struct AskWordsTests {
    /// A word is found as a whole one, whatever its case, its accents and the
    /// style of its quotation marks, and a number whichever space parts its
    /// thousands.
    @Test(arguments: [
        ("Housekeeping", "You own housekeeping."),
        ("Marquez", "It is by Gabriel García Márquez."),
        ("doesn't", "It doesn’t say."),
        ("Shelf B", "It is on Shelf\u{A0}B."),
        ("4", "You own 4 books."),
        ("4", "You own ٤ books."),
        ("32", "You paid $32.00 for it."),
        ("32", "Du hast 32,00 € bezahlt."),
        ("1984", "Yes: 1984, by Orwell."),
        ("12 000", "Cela vaut 12\u{202F}000 euros."),
        ("12 000", "Cela vaut 12\u{A0}000 euros."),
        ("12\u{202F}000", "Cela vaut 12 000 euros."),
        ("12\u{202F}000", "Cela vaut 12\u{202F}000 euros."),
        ("三体", "你有三体这本书。"),
        ("4", "本は4冊あります。"),
        ("토지", "토지를 읽어 보세요.")
    ]) func aWordingIsFound(wording: String, text: String) {
        #expect(AskWords.hold(wording, in: text))
    }

    /// A word inside a longer one is another word, and a number inside a
    /// longer one another number.
    @Test(arguments: [
        ("dos", "Son todos tuyos."),
        ("Heat", "It is about a theater."),
        ("3", "It is from 1973."),
        ("3", "It is worth 3,000."),
        ("3", "It weighs 3.5 kg."),
        ("3", "Cela vaut 3\u{202F}000 euros."),
        ("2 000", "Cela vaut 12\u{202F}000 euros."),
        ("12 000", "Cela vaut 12\u{202F}000\u{202F}500 euros."),
        ("000", "It is worth 3,000."),
        ("5", "It weighs 3.5 kg."),
        ("", "Anything at all.")
    ]) func aPartOfAWordIsNot(wording: String, text: String) {
        #expect(!AskWords.hold(wording, in: text))
    }

    /// The first place it is part of a longer word doesn't hide the next.
    @Test func aLaterPlaceCounts() {
        #expect(AskWords.hold("3", in: "Of the 1973 records, 3 are yours."))
    }

    @Test func aStringOrAListIsAWording() {
        let says: [AskWording] = ["shelf B", ["4", "four"]]
        #expect(says == [AskWording("shelf B"), AskWording(anyOf: ["4", "four"])])
        #expect(AskWords.hold(says[1], in: "You own four."))
        #expect(!AskWords.hold(says[1], in: "You own five."))
    }
}

/// Which language an answer is taken to be in.
@Suite(.timeLimit(.minutes(1))) struct AskLanguageTests {
    @Test(arguments: [
        ("de", "Du hast vier Bücher in deinem Regal."),
        ("fr", "Vous avez quatre livres sur votre étagère."),
        ("ja", "あなたの本棚には本が四冊あります。"),
        ("zh-Hant", "你的書架上有四本書。"),
        ("en", "You have four books on your shelf.")
    ]) func aSentencesLanguageIsTold(code: String, text: String) throws {
        let found = try #require(AskLanguage.language(of: text))
        #expect(AskLanguage.isSame(found, code), "\(found)")
    }

    /// Four English titles in a German sentence don't make it English, named
    /// or set in bold.
    @Test func namesAreLeftOut() throws {
        let titles = ["The Dispossessed", "Housekeeping", "A Pattern Language"]
        let named = "Dir gehören The Dispossessed, Housekeeping und A Pattern Language."
        #expect(AskLanguage.language(of: named, leavingOut: titles) == "de")
        #expect(AskLanguage.language(of: "Dir gehören **The Dispossessed** und **Housekeeping**.") == "de")
    }

    /// Nothing but a name says nothing of the language.
    @Test func aNameAloneIsNotJudged() {
        #expect(AskLanguage.language(of: "**Housekeeping**") == nil)
        #expect(AskLanguage.language(of: "4") == nil)
    }

    @Test func aRegionIsNotAnotherLanguageAndAScriptIs() {
        #expect(AskLanguage.isSame("pt", "pt-BR"))
        #expect(AskLanguage.isSame("en", "en-Latn-GB"))
        #expect(AskLanguage.isSame("nb", "no"))
        #expect(AskLanguage.isSame("zh-Hant", "zh-TW"))
        #expect(!AskLanguage.isSame("zh-Hant", "zh-Hans"))
        #expect(!AskLanguage.isSame("de", "nl"))
    }

    @Test func aVerdictNamesTheLanguageInEnglish() {
        #expect(AskLanguage.name("de-Latn-DE") == "German")
        #expect(AskLanguage.name("zh-Hant") == "Chinese, Traditional")
        #expect(AskLanguage.name("zh") == "Chinese, Simplified")
    }
}

#endif
