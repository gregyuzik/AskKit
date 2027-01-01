import Foundation

/// A request and a card's title in the form they are compared in, whole against
/// whole: without the case, accents, width, kind of digits, zeros before a number,
/// quotation marks and final stop that a reader leaves out or types another way.
///
/// Nothing else is taken off. A question mark, a dash or one word more makes it
/// another text. `AskTitleComparison` is for a title looked for inside a text,
/// where it can say how far that title runs, and leaves the quotes and the width
/// to whoever calls it.
nonisolated enum AskPlainTitle {
    /// `text` in that form.
    ///
    /// - Parameter keepsStop: whether a final stop is left, for a text that more
    ///   follows on.
    static func of(_ text: String, keepsStop: Bool = false) -> String {
        // The marks that set the direction of a name, and a soft hyphen.
        let visible = String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .format }))
        let characters = Array(AskTimeText.folded(
            AskMatching.plainPunctuation(visible).precomposedStringWithCompatibilityMapping.lowercased().replacing("ß", with: "ss")
        ))
        var plain = "", hasSpace = false
        for (index, character) in characters.enumerated() where !isQuote(at: index, in: characters) {
            if character.isWhitespace {
                hasSpace = true
                continue
            }
            // Chinese and Japanese set a Latin name apart or don't.
            if hasSpace, let last = plain.last, ![last, character].contains(where: AskScripts.writesWordsWithoutSpaces) { plain.append(" ") }
            hasSpace = false
            plain += AskTimeText.digit(character).map(String.init) ?? (hyphens.contains(character) ? "-" : String(character))
        }
        plain = AskMatching.plainNumbers(plain)
        guard !keepsStop, let stop = Self.stop(endingIn: plain) else { return plain }
        plain.remove(at: stop)
        return plain.last == " " ? String(plain.dropLast()) : plain
    }

    /// Where `text` has its final stop, if it ends with one and doesn't break off.
    static func stop(endingIn text: String) -> String.Index? {
        guard let stop = text.last, stops.contains(stop), text.dropLast().last != stop else { return nil }
        return text.index(before: text.endIndex)
    }

    /// Whether a text in that form ends as a question does.
    static func asks(_ plain: String) -> Bool { plain.last.map { ["?", "؟"].contains($0) } ?? false }

    /// What a reader types for `plain`, a title in that form: itself, but where a
    /// language has more forms of an ending for a name than an app, which doesn't
    /// know the name, can write.
    ///
    /// In Korean an app writes both forms of a particle, "을(를)", and a reader the
    /// one the name takes. In Turkish it writes one of the eight, "%@'i", and a
    /// reader the one that goes with the name's last vowel, "Dune'u", "Emma'yı".
    /// Its apostrophe is gone where no letter is before it, as after "1984" and
    /// the place for a name.
    static func typed(_ plain: String) -> [String] {
        if let ending = turkishEnding(in: plain) {
            return ["i", "u", "yi", "yu"].map { plain.replacingCharacters(in: ending, with: $0) }
        }
        guard let both = koreanParticle(in: plain) else { return [plain] }
        let (before, rest) = (plain[..<both.place.lowerBound], typed(String(plain[both.place.upperBound...])))
        return [both.first, both.second, both.first + both.second, String(plain[both.place])].flatMap { particle in
            rest.map { before + particle + $0 }
        }
    }

    /// The ending a word has after an apostrophe, or after what no letter of it is:
    /// the "i" of "dune'i" and of "1984i", with a "y" before it or not.
    private static func turkishEnding(in plain: String) -> Range<String.Index>? {
        for index in plain.indices where "iu".contains(plain[index]) {
            let end = plain.index(after: index)
            guard end == plain.endIndex || plain[end].isWhitespace else { continue }
            var start = index
            if start > plain.startIndex, plain[plain.index(before: start)] == "y" { start = plain.index(before: start) }
            guard start > plain.startIndex else { continue }
            let mark = plain.index(before: start)
            let isEnding = plain[mark] == "'" ? mark > plain.startIndex && plain[plain.index(before: mark)].isLetter
                : plain[mark].isNumber || "?!.)\u{FFFC}".contains(plain[mark])
            if isEnding { return start ..< end }
        }
        return nil
    }

    /// The first "을(를)", and the two forms in it.
    private static func koreanParticle(in plain: String) -> (place: Range<String.Index>, first: String, second: String)? {
        func isHangul(_ character: Character) -> Bool { character.unicodeScalars.first.map { (0xAC00...0xD7A3).contains($0.value) } ?? false }
        for open in plain.indices where plain[open] == "(" && open > plain.startIndex {
            let form = plain[plain.index(before: open)], inside = plain[open...].dropFirst().prefix(2)
            guard isHangul(form), let other = inside.first, isHangul(other), inside.last == ")" else { continue }
            return (plain.index(before: open) ..< inside.endIndex, String(form), String(other))
        }
        return nil
    }

    private static let stops: Set<Character> = [".", "。"]
    private static let hyphens: Set<Character> = ["\u{2010}", "\u{2212}"]
    /// Those that are a letter's inside a word.
    private static let quotes: Set<Character> = ["'", "\"", "׳", "״", "′"]
    private static let brackets: Set<Character> = ["«", "»", "‹", "›", "„", "‚", "‟", "‛", "「", "」", "『", "』", "《", "》", "〈", "〉", "〝", "〞", "〟"]

    /// Whether `character` is a quotation mark, or one that can be a letter's too.
    static func isQuotation(_ character: Character) -> Bool { brackets.contains(character) || quotes.contains(character) }

    /// Whether the character there is a quotation mark round something, and no
    /// letter's: an apostrophe inside a word and the mark of a Hebrew acronym
    /// stay.
    private static func isQuote(at index: Int, in characters: [Character]) -> Bool {
        let character = characters[index]
        guard !brackets.contains(character) else { return true }
        guard quotes.contains(character) else { return false }
        guard index > 0, index + 1 < characters.count else { return true }
        return ![characters[index - 1], characters[index + 1]].allSatisfy { $0.isLetter && !AskScripts.writesWordsWithoutSpaces($0) }
    }
}
