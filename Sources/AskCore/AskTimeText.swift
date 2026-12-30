import Foundation

/// A text cut into the words, numbers and marks `AskTimeWords` reads.
///
/// Words are lowercased and lose their accents, so "sabado" is "sábado",
/// except in Vietnamese and Thai, whose marks tell words apart ("tôi thử", I
/// try, is not "thứ hai", Monday). A character of a script written without
/// spaces is a word of its own, and so is a Korean one, since Korean writes a
/// particle straight onto its word (`AskScripts`). A number's digits can be
/// any script's.
nonisolated struct AskTimeText {
    struct Token {
        enum Kind: Equatable {
            /// A word as phrases are matched, and with its accents.
            case word(String, marked: String)
            /// "9" or "09".
            case number(Int, digits: Int)
            /// Two numbers with one mark between them: "22:30", "22.30", "1,5".
            case pair(Int, digits: Int, Character, Int, lastDigits: Int)
            /// Numbers joined another way, which name no hour: "30/12".
            case otherNumber
            /// A date in numbers: "2026-12-30", "30.12.2026".
            case date
            /// Punctuation that isn't dropped.
            case mark(Character)
        }

        /// What stands between a token and the one before it.
        enum Gap {
            /// Nothing: "10pm".
            case none
            /// An apostrophe or a period, dropped: "22'den", "p.m.".
            case joint
            /// A hyphen, dropped: "week-end", "3-day", "9am-noon".
            case hyphen
            case space
        }

        var kind: Kind
        var gap: Gap

        /// What a phrase's word is compared with; nil for a mark. A number is
        /// its digits, so that Vietnamese's "thứ 7" is a phrase like any other.
        var word: String? {
            switch kind {
            case .word(let word, _): word
            case .number(let value, _): String(value)
            case .pair, .otherNumber, .date, .mark: nil
            }
        }

        /// The word with its accents, for a phrase that needs them.
        var marked: String? {
            if case .word(_, let marked) = kind { marked } else { word }
        }
    }

    private(set) var tokens: [Token] = []

    init(_ text: String, keepsMarks: Bool) {
        // Compatibility composition makes full-width digits, colons and spaces
        // plain. A half sign would become "1⁄2", so it is written out.
        let plain = text.replacing("½", with: " half ").precomposedStringWithCompatibilityMapping.lowercased()
        // Invisible characters: a right-to-left mark in an Arabic date, the
        // soft hyphens and zero-width spaces in Apple's spelled-out numbers.
        let characters = Array(String(String.UnicodeScalarView(
            plain.unicodeScalars.filter { $0.properties.generalCategory != .format }
        )))
        var gap = Token.Gap.space
        var index = 0

        func add(_ kind: Token.Kind) {
            tokens.append(Token(kind: kind, gap: gap))
            gap = .none
        }

        while index < characters.count {
            let character = characters[index]
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            if character.isWhitespace {
                gap = .space
                index += 1
            } else if Self.digit(character) != nil {
                add(Self.number(in: characters, at: &index))
            } else if Self.isLetter(character) {
                var word = String(character)
                index += 1
                if !AskScripts.writesWordsWithoutSpaces(character) {
                    while index < characters.count, Self.isSpacedLetter(characters[index]) {
                        word.append(characters[index])
                        index += 1
                    }
                }
                add(.word(keepsMarks ? word : Self.folded(word), marked: word))
            } else {
                if Self.isDropped(character, after: index > 0 ? characters[index - 1] : nil, before: next) {
                    if gap == .none { gap = character == "." || Self.apostrophes.contains(character) ? .joint : .hyphen }
                } else {
                    add(.mark(character))
                }
                index += 1
            }
        }
    }

    /// The digits at `index`, with what they are joined to.
    private static func number(in characters: [Character], at index: inout Int) -> Token.Kind {
        func digits() -> (value: Int, count: Int) {
            var value = 0
            var count = 0
            while index < characters.count, let digit = digit(characters[index]) {
                // A longer number is no hour and no length, whatever it is.
                value = min(value * 10 + digit, 1_000_000)
                count += 1
                index += 1
            }
            return (value, count)
        }
        func isJoined(by marks: Set<Character>) -> Bool {
            index + 1 < characters.count && marks.contains(characters[index]) && digit(characters[index + 1]) != nil
        }

        let first = digits()
        var parts: [(mark: Character, value: Int, digits: Int)] = []
        while isJoined(by: [":", ".", ",", "٫", "/"]) {
            let mark = characters[index]
            index += 1
            let part = digits()
            parts.append((mark, part.value, part.count))
        }
        if parts.isEmpty, isJoined(by: ["-"]) {
            // "9-5" is two numbers, and "2026-12-30" one date.
            let start = index
            while isJoined(by: ["-"]) {
                index += 1
                let part = digits()
                parts.append(("-", part.value, part.count))
            }
            if parts.count == 1 {
                index = start
                parts = []
            }
        }
        guard let part = parts.first else { return .number(first.value, digits: first.count) }
        // The seconds of "10:30:05" are left out.
        if parts.count == 1 && part.mark != "/" || parts.count == 2 && parts.allSatisfy({ $0.mark == ":" }) {
            return .pair(first.value, digits: first.count, part.mark, part.value, lastDigits: part.digits)
        }
        let lengths = [first.count] + parts.map(\.digits)
        let isDate = parts.count == 2 && lengths.count { $0 == 4 } == 1 && lengths.count { $0 <= 2 } == 2
        return isDate ? .date : .otherNumber
    }

    static func digit(_ character: Character) -> Int? {
        guard character.unicodeScalars.count == 1, character.unicodeScalars.first?.properties.numericType == .decimal
        else { return nil }
        return character.wholeNumberValue
    }

    /// Whether `character` belongs to a word. Unicode calls the apostrophe
    /// Ukrainian writes in "пʼятниця" a letter, and it is typed as any other
    /// apostrophe, so it isn't one here.
    private static func isLetter(_ character: Character) -> Bool {
        (character.isLetter || character.isNumber && digit(character) == nil) && character != "ʼ"
    }

    /// Whether `character` belongs to a word set apart with spaces.
    private static func isSpacedLetter(_ character: Character) -> Bool {
        isLetter(character) && !AskScripts.writesWordsWithoutSpaces(character)
    }

    private static let apostrophes: Set<Character> = ["'", "’", "‘", "ʼ", "`", "´", "׳", "״"]

    /// Whether `character` is left out with no trace but its gap: an
    /// apostrophe, a period that ends a word or a number, and a hyphen before a
    /// word ("week-end", "3-day") or after a Hebrew prefix ("ב-22:00").
    private static func isDropped(_ character: Character, after previous: Character?, before next: Character?) -> Bool {
        switch character {
        case ".": true
        case "\"": previous.map(isHebrew) == true && next.map(isHebrew) == true
        case "-", "\u{2010}", "־":
            previous.map(isHebrew) == true
                || previous.map { isSpacedLetter($0) || digit($0) != nil } == true && next.map(isSpacedLetter) == true
        default: apostrophes.contains(character)
        }
    }

    private static func isHebrew(_ character: Character) -> Bool {
        character.unicodeScalars.first.map { (0x05D0...0x05EA).contains($0.value) } == true
    }

    /// `word` without its accents. Foundation's `diacriticInsensitive` folding
    /// leaves Arabic's vowel marks and hamzas, so the marks are taken off here;
    /// kana's voicing marks tell letters apart and stay. Turkish's dotless i
    /// and Polish's ł have no mark to take off and are often typed plain.
    private static func folded(_ word: String) -> String {
        let marks = word.decomposedStringWithCanonicalMapping.unicodeScalars.filter {
            $0.properties.generalCategory != .nonspacingMark || $0.value == 0x3099 || $0.value == 0x309A
        }
        return String(String.UnicodeScalarView(marks)).precomposedStringWithCanonicalMapping
            .replacing("ı", with: "i").replacing("ł", with: "l")
    }
}
