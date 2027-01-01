public import AskActions
import Foundation

/// One of the app's things, and what people call it by beside its title: who
/// made it, its brand, a nickname.
nonisolated public struct AskCalledThing: Sendable, Hashable {
    /// The thing, as the app lists it.
    public var thing: AskThing
    /// What else it goes by. Somebody who says "the Coltrane" means what he made,
    /// whatever its title is.
    public var others: [String]
    /// Whether it is one that the action would change. One that isn't is found only
    /// where no other fits the words, so that the action can say why not: the book
    /// that is lent already.
    public var isWanted: Bool

    public init(_ thing: AskThing, others: [String] = [], isWanted: Bool = true) {
        self.thing = thing
        self.others = others
        self.isWanted = isWanted
    }
}

nonisolated extension AskThingWords {
    /// The things among `things` these words can mean, by what people call one:
    /// some words of its title, whoever made it, or how either sounds where the
    /// reader writes another script, as カインド・オブ・ブルー for *Kind of Blue*.
    ///
    ///     .thing("record").found { @MainActor words in
    ///         words.matches(among: library.records.map { AskCalledThing(AskThing($0.id, $0.title), others: [$0.artist]) })
    ///     }
    ///
    /// **Each way is tried only where the one before it finds nothing**: by title,
    /// as `matches(among:)` finds a thing that has no other name; by the words that
    /// it shares with title and maker; by the maker; and by sound. Empty where none
    /// finds it, and never the nearest.
    ///
    /// Nor is a name they wrote that nothing has taken for another in the request:
    /// in "lend Ulysses to Emma", Emma is no book of theirs. Where a model often
    /// takes the wrong name, as Sam in "Sam brought Rumours back", a finder of one
    /// thing can look through all of it next: `AskThingWords("", in: words.request)`.
    public func matches(among things: [AskCalledThing]) -> [AskThing] { AskThingFinder(words: self, things: things).found() }

    /// The words of `text` that can tell one thing from another: not "the" or の,
    /// but a number, or a word of four letters, or of two characters of a script
    /// that says more with each. For a finder of the app's own that has to know
    /// whether anything is left to look for, once it has read what it knows.
    public static func telling(in text: String) -> [String] { AskThingFinder.telling(in: text) }
}

/// Finds which of the app's things somebody means by what they call one
/// (`AskThingWords.matches(among:)`).
///
/// It compares what was written with the app's own titles, and knows no words of
/// any language beyond what its script says of it.
nonisolated struct AskThingFinder {
    let words: AskThingWords
    let things: [AskCalledThing]

    func found() -> [AskThing] {
        for way in [byTitle, byWords, byMaker, bySound] {
            let found = way()
            guard !found.isEmpty else { continue }
            let wanted = found.filter(\.isWanted)
            return AskMatching.asWrittenFirst(wanted.isEmpty ? found : wanted, by: words.name) { [$0.thing.title] + $0.others }.map(\.thing)
        }
        return []
    }

    // MARK: - By name

    private func byTitle() -> [AskCalledThing] { those(words.matches(among: things.map(\.thing))) }

    private func byMaker() -> [AskCalledThing] {
        guard !isUnnamed else { return [] }
        let name = AskThingWords(words.name, in: words.name)
        return those(name.matches(among: things.flatMap { thing in thing.others.map { AskThing(thing.thing.id, $0) } }))
    }

    private var isUnnamed: Bool { words.name.allSatisfy(\.isWhitespace) }

    private func those(_ found: [AskThing]) -> [AskCalledThing] {
        let ids = Set(found.map(\.id))
        return ids.isEmpty ? [] : things.filter { ids.contains($0.thing.id) }
    }

    // MARK: - By some of its words

    /// Those that share the most telling words with the name, which has to be
    /// half made of them: "the lego falcon", "blue by coltrane". A word is
    /// telling where few things have it.
    private func byWords() -> [AskCalledThing] {
        let said = Self.telling(in: words.name)
        guard !said.isEmpty else { return [] }
        let things = withItsNumbers()
        let held = things.map { thing in Set(([thing.thing.title] + thing.others).flatMap(Self.tokens)).filter(Self.isTelling) }
        let counts = held.joined().reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        let scores = held.map { tokens -> Double in
            let shared = said.map { word in tokens.filter { Self.isSame(word, $0) } }
            guard shared.count(where: { !$0.isEmpty }) * 2 >= said.count else { return 0 }
            return Set(shared.joined()).reduce(0) { $0 + 1 / Double(counts[$1] ?? 1) }
        }
        guard let best = scores.max(), best > 0 else { return [] }
        return zip(things, scores).filter { $0.1 > best - 0.001 }.map(\.0)
    }

    /// Those with each number the name has, and those with none: "iPhone17" is no
    /// iPhone 16.
    private func withItsNumbers() -> [AskCalledThing] {
        let said = AskMatching.numbers(in: words.name)
        guard !said.isEmpty else { return things }
        return things.filter { thing in
            let its = ([thing.thing.title] + thing.others).map(AskMatching.numbers).reduce(into: Set()) { $0.formUnion($1) }
            return its.isEmpty || said.isSubset(of: its)
        }
    }

    static func telling(in text: String) -> [String] { tokens(text).filter(isTelling) }

    /// The words of `text` written one way, each run of a script by itself:
    /// Japanese puts no space between ゼルダ and の.
    private static func tokens(_ text: String) -> [String] {
        var tokens: [String] = [], last: Script?
        for character in plain(text) {
            guard character.isLetter || character.isNumber || character == "ー" else {
                last = nil
                continue
            }
            let script = character == "ー" ? last ?? .katakana : Script(character)
            if script == last { tokens[tokens.count - 1].append(character) } else { tokens.append(String(character)) }
            last = script
        }
        return tokens
    }

    private enum Script {
        case han, hiragana, katakana, hangul, arabic, other

        init(_ character: Character) {
            self = switch character.unicodeScalars.first?.value ?? 0 {
            case 0x3040...0x309F: .hiragana
            case 0x30A0...0x30FF: .katakana
            case 0x3400...0x9FFF, 0xF900...0xFAFF: .han
            case 0xAC00...0xD7AF, 0x1100...0x11FF: .hangul
            case 0x0600...0x06FF: .arabic
            default: .other
            }
        }
    }

    /// Not "the" or の: a word of four letters, a number, or two characters of a
    /// script that says more with each.
    private static func isTelling(_ word: String) -> Bool {
        guard let first = word.first else { return false }
        return switch Script(first) {
        case .hiragana: word.count > 3
        case .han, .katakana, .hangul: word.count > 1
        case .arabic: bare(word).count > 2
        case .other: word.count > 3 || word.contains(where: \.isNumber)
        }
    }

    /// Whether `said` is `word`, the start of it, or the same with another
    /// ending: "Rumoursa" for Rumours, 젤다를 for 젤다의.
    private static func isSame(_ said: String, _ word: String) -> Bool {
        guard said != word, let first = said.first, let other = word.first else { return true }
        let (script, its) = (Script(first), Script(other))
        guard script == its else { return false }
        switch script {
        case .han, .katakana, .hiragana: return said.contains(word) || word.contains(said)
        case .hangul: return said.commonPrefix(with: word).count >= max(2, word.count - 1)
        case .arabic:
            let (said, word) = (bare(said), bare(word))
            return said.commonPrefix(with: word).count >= max(3, word.count - 1)
        case .other:
            guard !word.contains(where: \.isNumber) else { return false }
            let stem = "aeiouy".contains(word.last ?? " ") ? String(word.dropLast()) : word
            return word.hasPrefix(said) || stem.count > 3 && said.hasPrefix(stem) && said.count - stem.count < 4
        }
    }

    /// An Arabic word less the article and what is written onto it.
    private static func bare(_ word: String) -> String {
        for prefix in ["وال", "بال", "لل", "ال"] where word.hasPrefix(prefix) && word.count > prefix.count + 1 { return String(word.dropFirst(prefix.count)) }
        return word
    }

    private static func plain(_ text: String) -> String {
        AskMatching.plainNumbers(text).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    // MARK: - By its sound

    /// Those whose title or maker, or some words of one, sound as the name does,
    /// where one of the two is in Latin letters and the other isn't: the title,
    /// where a maker's sounds no more like it. Consonants alone, and those that
    /// other scripts don't tell apart as one: カインド is "kaindo".
    private func bySound() -> [AskCalledThing] {
        guard !isUnnamed else { return [] }
        let isLatin = Self.isLatin(words.name), all = Self.sounds(of: Self.tokens(words.name)).joined().count
        // More than half of the name, so that "Pink Floyd" isn't "road".
        let said = Self.heard(words.name).filter { $0.count * 2 > all }
        func fit(_ texts: [String]) -> Int {
            let held = texts.filter { Self.isLatin($0) != isLatin }.flatMap(Self.heard)
            return said.flatMap { one in held.map { Self.fit(one, $0) } }.max() ?? 0
        }
        let things = withItsNumbers()
        let fits = things.map { max(2 * fit([$0.thing.title]), 2 * fit($0.others) - 1) }
        guard let best = fits.max(), best > 0 else { return [] }
        return zip(things, fits).filter { $0.1 == best }.map(\.0)
    }

    /// Every stretch of whole words that has three consonants or more, and the
    /// whole of a shorter text but for its "the" and its numbers, with whether
    /// that opens on a vowel and which it ends on: "Akira", and "Leica", which
    /// isn't LEGO.
    private static func heard(_ text: String) -> [[Character]] {
        let tokens = tokens(text), words = sounds(of: tokens)
        let short = tokens.filter { isTelling($0) && !$0.contains(where: \.isNumber) }.map(bare).joined()
        let all = sounds(of: self.tokens(short)).joined()
        var whole: [[Character]] = []
        if all.count == 2 {
            let vowels: [Character: Character] = ["a": "a", "i": "i", "y": "i", "o": "o", "u": "o", "w": "o"], spelled = latin(short)
            whole = [[vowels[spelled.first ?? " "] == nil ? "-" : "+"] + all + [vowels[spelled.last ?? " "] ?? "-"]]
        }
        // "Thriller" is スリラー, with no r at its end, as "Margaux" is マルゴー.
        let clipped = sounds(of: tokens, isClipped: true)
        return whole + (words == clipped ? [words] : [words, clipped]).flatMap { words in
            words.indices.flatMap { start in (start..<min(words.count, start + 8)).map { Array(words[start...$0].joined()) } }
        }.filter { $0.count > 2 }
    }

    /// A word of `tokens(_:)` in Latin letters.
    private static func latin(_ word: String) -> String {
        guard !word.utf8.allSatisfy({ $0 < 0x80 }) else { return word }
        return plain(word.applyingTransform(.toLatin, reverse: false) ?? word)
    }

    private static func isLatin(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { $0.value < 0x250 || !$0.properties.isAlphabetic }
    }

    /// The consonants of each of `tokens`, the words of one text, but for its
    /// initials and, in Japanese, all that isn't in katakana: what stands between
    /// names (の), and characters whose sound in Chinese says nothing.
    private static func sounds(of tokens: [String], isClipped: Bool = false) -> [String] {
        let scripts = tokens.map { Script($0.first ?? " ") }, isJapanese = scripts.contains(.katakana) || scripts.contains(.hiragana)
        var sounds: [String] = []
        for (word, script) in zip(tokens, scripts) where word.count > 1 && script != .hiragana && !(isJapanese && script == .han) {
            for part in latin(bare(word)).split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
                let sound = consonants(of: Array(part), isVowelless: script == .arabic, isClipped: isClipped)
                if !sound.isEmpty { sounds.append(sound) }
            }
        }
        return sounds
    }

    /// The consonants of a word in Latin letters, those alike as one letter.
    ///
    /// - Parameter isVowelless: whether it was written without its short vowels.
    private static func consonants(of letters: [Character], isVowelless: Bool, isClipped: Bool) -> String {
        var sound = ""
        for (index, letter) in letters.enumerated() {
            let next = letters.indices.contains(index + 1) ? letters[index + 1] : " "
            let one: String = switch letter {
            case "b", "p", "f", "v": "b"
            case "l", "r": "r"
            case "m", "n": "n"
            case "t" where next == "h": "s"
            case "d", "t": "t"
            case "c" where "ehiy".contains(next), "j", "s", "z": "s"
            case "c", "g", "k", "q": "k"
            case "x": sound.last == "k" ? "s" : "ks"
            case let letter where letter.isNumber: String(letter)
            default: ""
            }
            // A double letter is one: "Abbey". Arabic writes none, and leaves
            // the vowel between two out.
            if !isVowelless, let last = sound.last, one == String(last), index > 0, !"aeiouwyh".contains(letters[index - 1]) { continue }
            sound += one
        }
        return isClipped && letters.count > 3 && "rx".contains(letters.last ?? " ") && sound.count > 1 ? String(sound.dropLast()) : sound
    }

    /// How many consonants the two share, or 0 for too few: one in five can be
    /// another.
    private static func fit(_ one: [Character], _ other: [Character]) -> Int {
        let long = max(one.count, other.count)
        guard (long - min(one.count, other.count)) * 5 <= long else { return 0 }
        // The fewest letters to change.
        var row = Array(0...other.count)
        for (i, letter) in one.enumerated() {
            let above = row
            row[0] = i + 1
            for (j, its) in other.enumerated() { row[j + 1] = min(above[j] + (letter == its ? 0 : 1), above[j + 1] + 1, row[j] + 1) }
        }
        let wrong = row.last ?? long
        return wrong * 5 <= long ? long - 2 * wrong : 0
    }
}
