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

    /// Whether `name` is the title, as `isTitle(_:named:)` has it, with each number by
    /// its value: "Volume 1" is Volume 01.
    static func isCalled(_ title: String, _ name: String) -> Bool {
        isTitle(plainNumbers(title), named: plainNumbers(name))
    }

    /// Whether `text` names the title, whole or cut short before an ellipsis
    /// (`AskAnswer.mention(of:in:locale:)`), with each number by its value.
    static func isNamed(_ title: String, in text: String) -> Bool {
        AskAnswer<AskNoRow>.mention(of: plainNumbers(title), in: plainNumbers(text)) != nil
    }

    /// The things `text` names, in the order it names them, each outside every
    /// longer title it names (`AskAnswer.mentioned(in:among:locale:)`).
    static func named(in text: String, among things: [AskThing]) -> [AskThing] {
        let possible = those(of: things) { $0.possible(in: text) }
        return asWritten(AskAnswer<AskThingRow>.mentioned(in: plainNumbers(text), among: possible.map { AskThingRow(thing: $0) }).map(\.thing), in: text)
    }

    /// `things` that `text` names by the value of their numbers, less each that it
    /// doesn't write as its title does where it writes another so: of Agent 7 and
    /// Agent 007, "agent 007" is the second, and "agent 07" either.
    static func asWritten(_ things: [AskThing], in text: String) -> [AskThing] {
        guard things.count > 1 else { return things }
        let text = plainDigits(text)
        func isWritten(_ thing: AskThing) -> Bool { AskAnswer<AskNoRow>.mention(of: plainDigits(thing.title), in: text) != nil }
        return things.filter { thing in
            let others = things.filter { $0.title != thing.title && isCalled($0.title, thing.title) }
            return others.isEmpty || isWritten(thing) || !others.contains(where: isWritten)
        }
    }

    /// `things`, those first that have each number of `name` as it is written there.
    static func asWrittenFirst<Thing>(_ things: [Thing], by name: String, texts: (Thing) -> [String]) -> [Thing] {
        let said = digits(in: plainDigits(name))
        guard things.count > 1, !said.isEmpty else { return things }
        let marked = things.map { thing in (thing, said.isSubset(of: texts(thing).flatMap { digits(in: plainDigits($0)) })) }
        return marked.filter(\.1).map(\.0) + marked.filter { !$0.1 }.map(\.0)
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
        let request = plainNumbers(plainPunctuation(request))
        return request.range(of: plainNumbers(plainPunctuation(title))).map { $0.lowerBound > request.startIndex } ?? false
    }

    /// `text` without the first place it names `title`, or as it is where it
    /// doesn't.
    static func leavingOut(_ title: String, onceOf text: String) -> String {
        let numbers = AskPlainNumbers(plainPunctuation(text))
        guard let place = AskAnswer<AskNoRow>.mention(of: plainNumbers(title), in: numbers.plain) else { return text }
        return numbers.text.replacingCharacters(in: numbers.inText(place), with: " ")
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
    /// script whose words are. A number is as its value is written.
    static func words(of name: String) -> [String] {
        plainNumbers(plainPunctuation(name)).split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { $0.count > 1 || $0.contains(where: writesWordsWithoutSpaces) }
    }

    /// Whether one of `title`'s words starts with `word`, one of `words(of:)`, whatever
    /// its case and accents. Anywhere will do in a script that writes its words together.
    static func opensAWord(_ word: String, of title: String) -> Bool {
        let title = plainNumbers(plainPunctuation(title)), comparison = AskTitleComparison(.current)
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

    /// The numbers in `text`, each whole and by its value, written onto a word or not.
    static func numbers(in text: String) -> Set<String> { digits(in: plainNumbers(text)) }

    /// Each row of digits in `text`.
    private static func digits(in text: String) -> Set<String> {
        Set(text.split { AskTimeText.digit($0) == nil }.map(String.init))
    }

    /// `text` with each number as its value is written (`AskPlainNumbers`).
    static func plainNumbers(_ text: String) -> String { AskPlainNumbers(text).plain }

    /// `text` with `place` for everywhere it has `title`, whatever its case, accents
    /// and width, each number by its value. Its digits are plain.
    static func replacing(_ title: String, in text: String, with place: String) -> String {
        let numbers = AskPlainNumbers(text), title = plainNumbers(title)
        let found = numbers.plain.ranges { numbers.plain.range(of: title, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], range: $0) }
        var left = "", end = numbers.text.startIndex
        for range in found.map(numbers.inText) where range.lowerBound >= end {
            left += numbers.text[end..<range.lowerBound] + place
            end = range.upperBound
        }
        return left + numbers.text[end...]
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
    var displayTitle: String { AskMatching.plainNumbers(thing.title) }
}

nonisolated extension String {
    /// Every place that `next` finds in it, which has the first in what is left.
    func ranges(_ next: (Range<Index>) -> Range<Index>?) -> [Range<Index>] {
        var places: [Range<Index>] = [], start = startIndex
        while start < endIndex, let place = next(start ..< endIndex), !place.isEmpty {
            places.append(place)
            start = index(after: place.lowerBound)
        }
        return places
    }
}
