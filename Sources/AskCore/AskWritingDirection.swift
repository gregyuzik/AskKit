package import Foundation

/// Each paragraph of an answer, a question or a chat's title laid out in the
/// direction of the language it is written in.
///
/// Here in AskCore, `package`, because the Ask screen and `AskIntents`'
/// snippet both draw an answer's words and neither links the other.
///
/// **What SwiftUI leaves open.** A `Text` takes its writing direction from
/// `Text.WritingDirectionStrategy.contentBased` unless told otherwise: "the
/// language of the string that is laid out", which for an answer's prose is
/// its characters, and in practice the first letter that has a direction. An
/// Arabic or Hebrew answer often opens a paragraph on a Latin name and quotes
/// English (vultyr's "**GitHub** — …: "Pages is experiencing degraded
/// performance.""), and laid out left to right its phrases and punctuation
/// fall out of order. Foundation's `AttributedString.WritingDirection` says
/// what to do: set the writing direction "to the value equivalent to the
/// `characterDirection` of the primary language in the text. … An Arabic
/// sentence that contains some English words, should use a `rightToLeft`
/// writing direction." This sets that attribute, a paragraph at a time.
///
/// **The primary language is the app's, in a paragraph written in it.** The
/// answer is asked for in the app's language (`AskPrompt`), so a paragraph
/// that holds a letter of it (the locale's `exemplarCharacterSet`) is taken
/// to be in it. Nothing in the text names its language more reliably:
/// `NLLanguageRecognizer` calls both of vultyr's preview paragraphs English
/// at a probability of 1.00, with Arabic or Hebrew given as a hint or a
/// constraint, and counting letters says the same, since the quote's Latin
/// outnumbers the Arabic around it. A paragraph with none of the app's
/// letters keeps SwiftUI's default, so an answer written wholly in English
/// reads left to right in an Arabic app; and an app whose language reads left
/// to right has nothing changed. The reader's own question, and the chat it
/// titles, are held to the same rule: asked in Arabic, it opens on a Latin name
/// as easily. One case reads the other way: an English answer in an Arabic app
/// that names a row titled in Arabic lays that paragraph out right to left, as
/// only the language the turn was told to answer in could tell apart
/// (`anEnglishParagraphNamingAnArabicRowReadsRightToLeft`).
///
/// **An attribute, never a character.** Chunk lengths, link spans, the
/// VoiceOver value and its links rotor, and Copy answer all count the
/// prose's characters, so no bidi mark goes in. The others Apple documents
/// don't fit: a `languageIdentifier`, which `contentBased`'s page lists among
/// its sources, moves nothing (measured on SDK 27, macOS), and
/// `writingDirection(strategy: .layoutBased)` would lay the whole answer out
/// one way, a paragraph quoted wholly in English included.
package nonisolated enum AskWritingDirection {

    /// `text` with each paragraph that holds a letter of `locale`'s language
    /// marked right to left, where that language reads right to left; the
    /// characters unchanged. Anywhere else, `text` as it is.
    package static func directed(_ text: AttributedString, in locale: Locale) -> AttributedString {
        guard locale.language.characterDirection == .rightToLeft,
              let letters = locale.exemplarCharacterSet else { return text }
        // Offsets first, then the writes, each index taken afresh: a write
        // can move every index taken before it (`AskProseLinks.drawn`).
        var paragraphs: [Range<Int>] = []
        var start = 0
        var holdsLetter = false
        for (offset, character) in text.characters.enumerated() {
            if character.isNewline {
                if holdsLetter { paragraphs.append(start..<offset) }
                start = offset + 1
                holdsLetter = false
            } else if !holdsLetter, character.unicodeScalars.contains(where: letters.contains) {
                holdsLetter = true
            }
        }
        if holdsLetter { paragraphs.append(start..<text.characters.count) }
        guard !paragraphs.isEmpty else { return text }
        var directed = text
        for paragraph in paragraphs {
            let lower = directed.characters.index(directed.startIndex, offsetBy: paragraph.lowerBound)
            let upper = directed.characters.index(lower, offsetBy: paragraph.count)
            directed[lower..<upper].writingDirection = .rightToLeft
        }
        return directed
    }

    /// `directed(_:in:)` for words with no markup of their own.
    package static func directed(_ words: String, in locale: Locale) -> AttributedString {
        directed(AttributedString(words), in: locale)
    }
}
