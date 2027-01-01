import AskActions
import Foundation

/// The engine's own rules for reading a title or a word in an answer, for
/// AskKit's other modules.
///
/// `AskEvaluations` holds an answer to the titles and words a test names, and
/// reads them as the engine reads the model's: a rule of its own could call a
/// tile wrong that the engine had put there by name.
nonisolated package enum AskMatching {
    /// The same title, whatever its case, its accents and the style of its
    /// punctuation, as stored or as a tool's clamp showed it
    /// (`AskAnswer.titleEquals(_:name:)`).
    package static func isTitle(_ title: String, named name: String) -> Bool {
        AskAnswer<AskNoRow>.titleEquals(title, name: name)
    }

    /// Whether `text` names the title, whole or cut short before an ellipsis
    /// (`AskAnswer.mention(of:in:locale:)`).
    static func isNamed(_ title: String, in text: String) -> Bool {
        AskAnswer<AskNoRow>.mention(of: title, in: text) != nil
    }

    /// The things `text` names, in the order it names them, each outside every
    /// longer title it names (`AskAnswer.mentioned(in:among:locale:)`).
    static func named(in text: String, among things: [AskThing]) -> [AskThing] {
        let possible = those(of: things) { $0.possible(in: text) }
        return AskAnswer<AskThingRow>.mentioned(in: plainDigits(text), among: possible.map { AskThingRow(thing: $0) }).map(\.thing)
    }

    /// Those of `things` whose title could have `text` in it, for a rule to read: all
    /// it would find are among them (`AskTitleList`).
    static func those(of things: [AskThing], holding text: String) -> [AskThing] {
        those(of: things) { $0.possible(holding: text) }
    }

    private static func those(of things: [AskThing], _ possible: (AskTitleList) -> [Int]) -> [AskThing] {
        guard things.count >= AskTitleLists.shortest else { return things }
        return possible(AskTitleLists.shared.list(of: things.map(\.title))).map { things[$0] }
    }

    /// Whether `request` can only mean the thing by `title`, which it names. A
    /// title of one word can be an everyday word, as "Go" is, so one is a title
    /// where it is written as one, and not where any word has a capital.
    static func writes(_ title: String, in request: String) -> Bool {
        guard words(of: title).count < 2 else { return true }
        let request = plainPunctuation(request)
        return request.range(of: plainPunctuation(title)).map { $0.lowerBound > request.startIndex } ?? false
    }

    /// `text` without the first place it names `title`, or as it is where it
    /// doesn't.
    static func leavingOut(_ title: String, onceOf text: String) -> String {
        guard let place = AskAnswer<AskNoRow>.mention(of: title, in: text) else { return text }
        return plainPunctuation(text).replacingCharacters(in: place, with: " ")
    }

    /// Whether `request` holds `text`, whatever its case, accents, spaces and
    /// punctuation: what a model says the reader wrote, and what they did.
    static func says(_ text: String, in request: String) -> Bool {
        func letters(_ text: String) -> String {
            String(plainDigits(text).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber })
        }
        let text = letters(text)
        return !text.isEmpty && letters(request).contains(text)
    }

    /// The words of `name` long enough to look for: two characters, or one in a
    /// script whose words are.
    static func words(of name: String) -> [String] {
        plainPunctuation(name).split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { $0.count > 1 || $0.contains(where: writesWordsWithoutSpaces) }
    }

    /// Whether one of `title`'s words starts with `word`, whatever its case and
    /// accents. Anywhere will do in a script that writes its words together.
    static func opensAWord(_ word: String, of title: String) -> Bool {
        let title = plainDigits(plainPunctuation(title)), word = plainDigits(word), comparison = AskTitleComparison(.current)
        var start = title.startIndex
        while start < title.endIndex, let found = comparison.range(of: word, in: title, within: start..<title.endIndex) {
            if cutsANumber(found, in: title) {
                start = title.index(after: found.lowerBound)
                continue
            }
            guard found.lowerBound > title.startIndex else { return true }
            let before = title[title.index(before: found.lowerBound)]
            if !(before.isLetter || before.isNumber) || writesWordsWithoutSpaces(before) { return true }
            start = title.index(after: found.lowerBound)
        }
        return false
    }

    /// Whether the place has part of a number at one of its ends, as "Air Max 9" has in
    /// "Air Max 97" and "Windows 3" in "Windows 3.11". A number is one word, and a part
    /// of it is another number.
    static func cutsANumber(_ range: Range<String.Index>, in text: String) -> Bool {
        func isDigit(_ character: Character?) -> Bool { character.flatMap(AskTimeText.digit) != nil }
        func goesOn(_ beside: some Sequence<Character>) -> Bool {
            var next = beside.makeIterator()
            guard let first = next.next() else { return false }
            return isDigit(first) || ".,٫".contains(first) && isDigit(next.next())
        }
        let place = text[range]
        return isDigit(place.last) && goesOn(text[range.upperBound...]) || isDigit(place.first) && goesOn(text[..<range.lowerBound].reversed())
    }

    /// The numbers in `text`, each whole, written onto a word or not.
    static func numbers(in text: String) -> Set<String> {
        Set(plainDigits(text).split { AskTimeText.digit($0) == nil }.map(String.init))
    }

    /// `text` with the digits of every script as 0 to 9, character for character.
    static func plainDigits(_ text: String) -> String {
        guard text.utf8.contains(where: { $0 > 0x7F }) else { return text }
        return String(text.map { character in AskTimeText.digit(character).map { Character("\($0)") } ?? character })
    }

    /// Whether more of `name` is in `title` than isn't, by its words: "the
    /// library" in "Show Library", and "books by Le Guin" in no "Show by Year".
    static func isMostly(_ name: String, in title: String) -> Bool {
        let words = words(of: name), known = words.filter { opensAWord($0, of: title) }
        return known.joined().count * 2 > words.joined().count
    }

    /// `text` with its typographic quotation marks, dashes and ellipses made
    /// plain (`AskAnswer.plainPunctuation(_:)`).
    package static func plainPunctuation(_ text: String) -> String {
        AskAnswer<AskNoRow>.plainPunctuation(text)
    }

    /// Whether `character`'s script writes the next word straight on, with no
    /// space between (`AskScripts`).
    package static func writesWordsWithoutSpaces(_ character: Character) -> Bool {
        AskScripts.writesWordsWithoutSpaces(character)
    }
}

/// One of an app's things, as the title rules read a row.
nonisolated private struct AskThingRow: AskRow {
    let thing: AskThing
    var id: String { thing.id }
    var displayTitle: String { AskMatching.plainDigits(thing.title) }
}
