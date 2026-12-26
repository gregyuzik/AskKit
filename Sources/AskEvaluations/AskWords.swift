#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)

import AskCore
import Foundation

/// Where a wording is in an answer (`AskWording`).
nonisolated enum AskWords {
    /// Whether `text` holds `wording` as whole words.
    ///
    /// The two are compared with every space alike, since a test types "12 000"
    /// with an ordinary one and an answer in French writes it with one that
    /// doesn't break. Whether what is found stands alone is read off `text`
    /// with its thousands separators still told apart.
    static func hold(_ wording: String, in text: String) -> Bool {
        let needle = plain(wording.trimmingCharacters(in: .whitespacesAndNewlines)).map(spaced)
        let written = plain(text)
        let haystack = written.map(spaced)
        guard !needle.isEmpty else { return false }
        var start = haystack.startIndex
        while let range = haystack[start...].firstRange(of: needle) {
            if standsAlone(range, in: written) { return true }
            start = range.lowerBound + 1
        }
        return false
    }

    /// The wording `text` holds, if it holds one of them.
    static func hold(_ wording: AskWording, in text: String) -> Bool {
        wording.anyOf.contains { hold($0, in: text) }
    }

    /// `text` as two texts are compared: its case, accents, width and
    /// typographic punctuation made plain, and every digit a 0 to 9 one, since
    /// an answer in Arabic can count in "٤".
    private static func plain(_ text: String) -> [Character] {
        let folded = AskMatching.plainPunctuation(text).folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil
        )
        let characters = Array(folded)
        return characters.indices.map { index -> Character in
            let character = characters[index]
            if let digit = digit(character) { return digit }
            // A space that doesn't break is a thousands separator between two
            // digits, as French writes 12 000, and a space anywhere else.
            guard unbreakingSpaces.contains(character) else { return character }
            let isInANumber = index > 0 && index + 1 < characters.count
                && digit(characters[index - 1]) != nil && digit(characters[index + 1]) != nil
            return isInANumber ? groupingSpace : " "
        }
    }

    private static func spaced(_ character: Character) -> Character { character == groupingSpace ? " " : character }

    private static func digit(_ character: Character) -> Character? {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first,
              scalar.properties.numericType == .decimal, let value = character.wholeNumberValue else { return nil }
        return Character(String(value))
    }

    private static let groupingSpace: Character = "\u{202F}"
    private static let unbreakingSpaces: Set<Character> = ["\u{A0}", "\u{202F}", "\u{2007}", "\u{2009}"]
    /// What can stand between two digits of one number: a decimal point or a
    /// thousands separator, the Arabic ones included.
    private static let numberSeparators: Set<Character> = [".", ",", "'", "\u{66B}", "\u{66C}", groupingSpace]

    /// Whether what is at `range` is a word, a number or a phrase of its own,
    /// and not part of a longer one.
    private static func standsAlone(_ range: Range<Int>, in text: [Character]) -> Bool {
        let before = text[..<range.lowerBound]
        let after = text[range.upperBound...]
        if let previous = before.last {
            if joins(previous, text[range.lowerBound]) { return false }
            if text[range.lowerBound].isNumber, numberSeparators.contains(previous),
               before.dropLast().last?.isNumber == true { return false }
        }
        if let next = after.first {
            let last = text[range.upperBound - 1]
            if joins(last, next) { return false }
            if last.isNumber, numberSeparators.contains(next) {
                // "32" is in "$32.00", and not in "32.5" or "32,000".
                let more = after.dropFirst().prefix { $0.isNumber }
                if !more.isEmpty, more.count > 2 || more.contains(where: { $0 != "0" }) { return false }
            }
        }
        return true
    }

    /// Whether two characters side by side are in one word.
    private static func joins(_ left: Character, _ right: Character) -> Bool {
        func isInAWord(_ character: Character) -> Bool { character.isLetter || character.isNumber }
        return isInAWord(left) && isInAWord(right)
            && !AskMatching.writesWordsWithoutSpaces(left) && !AskMatching.writesWordsWithoutSpaces(right)
    }
}

#endif
