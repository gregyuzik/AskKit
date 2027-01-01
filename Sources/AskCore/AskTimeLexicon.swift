import Foundation

/// What a phrase says about the day.
nonisolated enum AskDayTerm: Hashable {
    case daysFromToday(Int)
    /// A weekday by `Calendar`'s number, and which one when the phrase says so
    /// itself ("i lördags").
    case weekday(Int, AskNamedDay.Which?)
    /// A weekday's name that is another word too, and what makes it a day.
    case weakWeekday(Int, isShort: Bool)
    case weekdayLead
    case weekend(AskNamedDay.Which?)
    case word(AskDayWord, AskDayWordSide)
}

/// A month by `Calendar`'s number.
nonisolated struct AskMonthTerm: Hashable {
    var month: Int
    /// Whether its day can stand after it: "January 3", 1月3日.
    var leadsDay: Bool
    /// An abbreviation: "Jan".
    var isShort: Bool
}

/// How a locale writes a month and a day in numbers, as `DateFormatter` has it.
nonisolated struct AskNumericDate {
    let isDayFirst: Bool
    /// "/", "." or "-".
    let mark: Character
    /// Whether a space follows the mark: Czech's "23. 1.".
    let isSpaced: Bool

    init(_ locale: Locale) {
        let pattern = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: locale) ?? ""
        isDayFirst = Self.isDayFirst(pattern)
        mark = pattern.first { $0 == "." || $0 == "-" } ?? "/"
        isSpaced = pattern.contains(where: \.isWhitespace)
    }

    static func isDayFirst(_ pattern: String) -> Bool {
        guard let day = pattern.firstIndex(of: "d"), let month = pattern.firstIndex(where: { "ML".contains($0) }) else { return false }
        return day < month
    }
}

/// What a phrase says about the part of the day; nil for a phrase that only
/// holds such a word.
nonisolated struct AskPartTerm: Hashable {
    var part: AskPartOfDay?
    /// Whether it makes the number beside it an hour.
    var makesHour = true
    var isOnlyBesideHour = false
}

/// What a phrase says about hours or a length.
nonisolated struct AskHourTerm: Hashable {
    enum Kind: Hashable {
        case word(AskHourWord)
        /// Before an hour, which half of the day it is in.
        case leadingHalf(AskHourWord)
        case number(Int)
        case numberAndHalf(Int)
        /// A hundred or a thousand, which a number beside it is part of.
        case largeNumber
        case offset(Int)
        case offsetNumber(Int)
        /// Half an hour before this hour: "полдесятого".
        case halfBefore(Int)
        case length(AskTimeUnit, Int)
    }

    var kind: Kind
    /// Whether the word can mean something else.
    var isUnsure = false
    /// Whether it counts only after a word such as "until".
    var needsLead = false
    /// Whether it counts only where its sentence ends.
    var needsEnd = false

    /// Whether it says nothing but beside a length.
    var isOfLengthsOnly: Bool { if case .word(let word) = kind { word.isOfLengthsOnly } else { false } }
}

/// The phrases of a calendar's language and of English: `AskTimeLanguage`'s,
/// with the names and numbers Apple's own data has.
nonisolated struct AskTimeLexicon: Sendable {
    let keepsMarks: Bool
    private(set) var days = AskPhraseBook<AskDayTerm>()
    private(set) var parts = AskPhraseBook<AskPartTerm>()
    private(set) var hours = AskPhraseBook<AskHourTerm>()
    private(set) var months = AskPhraseBook<AskMonthTerm>()
    /// The calendar's own language, for the rules it is read by.
    let language: AskTimeLanguage
    let numericDate: AskNumericDate
    let isGregorian: Bool
    /// The small words an answer has beside its value, in that language and in English.
    let answers: (beforeLength: Set<[String]>, afterLength: Set<[String]>, besideDay: Set<String>)

    init(calendar: Calendar) {
        // A calendar made from an identifier alone has a locale of no language.
        let locale = calendar.locale ?? Locale(identifier: "")
        let languages = AskTimeLanguage.languages(of: locale)
        keepsMarks = AskTimeLanguage.keepsMarks(locale)
        language = languages[0]
        numericDate = AskNumericDate(locale)
        isGregorian = calendar.identifier == .gregorian
        let (answers, keepsMarks) = ([AskAnswerWords.of(locale), .english], keepsMarks)
        func phrases(_ list: KeyPath<AskAnswerWords, String>) -> [[String]] {
            answers.flatMap { Self.phrases($0[keyPath: list]) }.map { AskTimeText($0.text, keepsMarks: keepsMarks).tokens.compactMap(\.word) }
        }
        self.answers = (Set(phrases(\.beforeLength)), Set(phrases(\.afterLength)), Set(phrases(\.besideDay).joined()))

        let notEnglish = Set(Self.phrases(languages[0].notEnglish).map(\.text))
        for (index, language) in languages.enumerated() {
            let isEnglish = index == languages.count - 1
            var named = calendar
            if isEnglish { named.locale = Locale(identifier: "en_US") }
            addDays(language, calendar: named)
            // French's "mon" is my, so English's own short names are read in
            // English alone.
            if index == 0 { addShortNames(language, calendar: named) }
            addMonths(language, calendar: named, isEnglish: isEnglish, hasShortNames: index == 0)
            addParts(language)
            addHours(language, calendar: named, notEnglish: notEnglish, isEnglish: isEnglish)
        }
    }

    /// `text` cut into its words, with what is written straight onto a number's
    /// word (`AskTimeLanguage.numberPrefixes`, `numberSuffixes`) as one of its own.
    func tokens(_ text: String) -> [AskTimeText.Token] {
        let tokens = AskTimeText(text, keepsMarks: keepsMarks).tokens
        guard !language.numberPrefixes.isEmpty || !language.numberSuffixes.isEmpty else { return tokens }
        // Past "עשרים ואחת", twenty-one, whose own "and" stays.
        var end = 0
        return tokens.indices.flatMap { index in
            end = max(end, index + numberLength(at: index, in: tokens))
            return index < end ? [tokens[index]] : split(tokens[index])
        }
    }

    private func split(_ token: AskTimeText.Token) -> [AskTimeText.Token] {
        guard case .word(let word, _) = token.kind else { return [token] }
        func pair(_ first: some StringProtocol, _ second: some StringProtocol) -> [AskTimeText.Token] {
            [
                AskTimeText.Token(kind: .word(String(first), marked: String(first)), gap: token.gap),
                AskTimeText.Token(kind: .word(String(second), marked: String(second)), gap: .none)
            ]
        }
        if let first = word.first, language.numberPrefixes.contains(first) {
            let split = pair(String(first), word.dropFirst())
            if numberLength(at: 1, in: split) > 0 { return split }
        }
        for suffix in language.numberSuffixes where word.hasSuffix(suffix) {
            let split = pair(word.dropLast(suffix.count), suffix)
            if numberLength(at: 0, in: split) > 0 { return split }
        }
        return [token]
    }

    /// How many words the number at `index` is, "half" counted too; 0 when
    /// there is none.
    private func numberLength(at index: Int, in tokens: [AskTimeText.Token]) -> Int {
        guard case .word = tokens[index].kind else { return 0 }
        return hours.matches(at: index, in: tokens).first { match in
            switch match.value.kind {
            case .number, .word(.halfAfter): true
            default: false
            }
        }?.count ?? 0
    }

    // MARK: Looking

    /// Whether `year` is one people name in the calendar, or is none. The 2200 of
    /// "January 3 2200" is an hour, and Thai's 2570 is 2027 in another calendar.
    func isLikely(_ year: Int?) -> Bool { year.map { !isGregorian || (1900...2199).contains($0) } ?? true }

    /// Whether one of `words` is at `index`, and takes `count` tokens where that is given.
    func says(_ words: Set<AskHourWord>, at index: Int, in tokens: [AskTimeText.Token], count: Int? = nil) -> Bool {
        tokens.indices.contains(index) && hours.matches(at: index, in: tokens).contains { match in
            guard case .word(let word) = match.value.kind else { return false }
            return words.contains(word) && (count == nil || match.count == count)
        }
    }

    /// Whether a small word that can stand before a day is at `index`: "on".
    func isLink(_ index: Int, in tokens: [AskTimeText.Token]) -> Bool {
        tokens.indices.contains(index)
            && days.matches(at: index, in: tokens).contains { if case .word(.link, _) = $0.value { true } else { false } }
    }

    /// Whether a number, in digits or in words, ends right before `index`.
    func isAfterNumber(_ index: Int, in tokens: [AskTimeText.Token]) -> Bool {
        guard index > 0 else { return false }
        if case .number = tokens[index - 1].kind { return true }
        return (1...3).contains { back in
            index >= back && hours.matches(at: index - back, in: tokens).contains { match in
                guard match.count == back, case .number = match.value.kind else { return false }
                return true
            }
        }
    }

    /// Whether a word that no list here has is at `index`.
    func isUnknownWord(at index: Int, in tokens: [AskTimeText.Token]) -> Bool {
        guard tokens.indices.contains(index), case .word = tokens[index].kind else { return false }
        return days.matches(at: index, in: tokens).isEmpty
            && hours.matches(at: index, in: tokens).allSatisfy(\.value.isOfLengthsOnly)
            && parts.matches(at: index, in: tokens).isEmpty
    }

    // MARK: Days

    private mutating func addDays(_ language: AskTimeLanguage, calendar: Calendar) {
        func each(_ list: String, _ term: AskDayTerm, runsOn: Bool = false) {
            for phrase in Self.phrases(list) {
                days.add(
                    phrase.text, term, keepsMarks: keepsMarks,
                    runsOn: runsOn && Self.isLongEnoughToRunOn(phrase.text), needsAccents: phrase.signs.contains("=")
                )
            }
        }

        for (count, list) in language.days { each(list, .daysFromToday(count)) }
        for (which, list) in language.weekends { each(list, .weekend(which)) }
        for (word, list) in language.dayWords {
            if word == .weekend {
                each(list, .weekend(nil))
            } else {
                each(list, .word(word, language.dayWordSide), runsOn: word == .nothing)
            }
        }
        for (weekday, name) in Self.weekdayNames(calendar) {
            each(name, .weekday(weekday, nil), runsOn: true)
            if let last = language.lastWeekday { each(last.before + name + last.after, .weekday(weekday, .last)) }
            for morning in Self.phrases(language.morningAfterWeekday) {
                each("\(name) \(morning.text)", .weekday(weekday, nil))
                parts.add("\(name) \(morning.text)", AskPartTerm(part: .morning), keepsMarks: keepsMarks)
            }
            for (part, list) in language.compoundParts {
                for compound in Self.phrases(list) {
                    for link in ["", "s"] {
                        parts.add(name + link + compound.text, AskPartTerm(part: part), keepsMarks: keepsMarks, runsOn: true)
                    }
                }
            }
        }
        for (weekday, list) in language.weekdays { each(list, .weekday(weekday, nil), runsOn: true) }
        for (weekday, list) in language.weekdayStems { each(list, .weekday(weekday, nil), runsOn: true) }
        for (weekday, list) in language.weakWeekdays { each(list, .weakWeekday(weekday, isShort: false)) }
        each(language.weekdayLeads, .weekdayLead)
    }

    /// The calendar's abbreviations of its weekdays ("Fri", "ven.").
    private mutating func addShortNames(_ language: AskTimeLanguage, calendar: Calendar) {
        let (weak, left) = (Self.names(language.weakShortNames), Self.names(language.unreadShortNames))
        for names in [calendar.shortWeekdaySymbols, calendar.shortStandaloneWeekdaySymbols] {
            // Japanese's and Korean's are one character: 水 is water.
            for (index, name) in names.enumerated() where name.count > 1 && !left.contains(Self.name(name)) {
                let term = weak.contains(Self.name(name)) ? AskDayTerm.weakWeekday(index + 1, isShort: true) : .weekday(index + 1, nil)
                for prefix in [""] + language.numberPrefixes.map(String.init) {
                    days.add(prefix + name, term, keepsMarks: keepsMarks, needsAccents: true)
                }
            }
        }
    }

    private mutating func addMonths(_ language: AskTimeLanguage, calendar: Calendar, isEnglish: Bool, hasShortNames: Bool) {
        let pattern = DateFormatter.dateFormat(fromTemplate: "MMMMd", options: 0, locale: calendar.locale)
        let leadsDay = isEnglish || !AskNumericDate.isDayFirst(pattern ?? "d")
        let left = Self.names(language.unreadShortNames)
        func add(_ names: [String], isShort: Bool) {
            for (index, name) in names.enumerated() where !isShort || !left.contains(Self.name(name)) {
                let term = AskMonthTerm(month: index + 1, leadsDay: leadsDay, isShort: isShort)
                // "בינואר", in January.
                for prefix in [""] + language.numberPrefixes.map(String.init) {
                    months.add(prefix + name, term, keepsMarks: keepsMarks, needsAccents: isShort)
                }
                // Chinese's own are "一月", and a date is written "1月3日".
                if name.hasSuffix("月") { months.add("\(index + 1)月", term, keepsMarks: keepsMarks) }
            }
        }
        add(calendar.monthSymbols, isShort: false)
        add(calendar.standaloneMonthSymbols, isShort: false)
        guard hasShortNames else { return }
        add(calendar.shortMonthSymbols, isShort: true)
        add(calendar.shortStandaloneMonthSymbols, isShort: true)
    }

    private static func names(_ list: String) -> Set<String> {
        Set(phrases(list).map { name($0.text) })
    }

    /// An abbreviation without its period, to compare.
    private static func name(_ text: String) -> String {
        text.lowercased().filter { $0 != "." }
    }

    private static func weekdayNames(_ calendar: Calendar) -> [(weekday: Int, name: String)] {
        zip(calendar.weekdaySymbols, calendar.standaloneWeekdaySymbols).enumerated().flatMap { index, names in
            Set([names.0, names.1]).map { (index + 1, $0) }
        }
    }

    /// A name shorter than this is the start of too many other words.
    private static func isLongEnoughToRunOn(_ phrase: String) -> Bool {
        (phrase.split(separator: " ").last?.count ?? 0) >= 5
    }

    // MARK: Parts of the day

    private mutating func addParts(_ language: AskTimeLanguage) {
        func add(_ list: String, _ part: AskPartOfDay?) {
            for phrase in Self.phrases(list) {
                let term = AskPartTerm(
                    part: part,
                    makesHour: !phrase.signs.contains("~") && !language.hoursNeedClock,
                    isOnlyBesideHour: phrase.signs.contains("^")
                )
                parts.add(phrase.text, term, keepsMarks: keepsMarks, needsAccents: phrase.signs.contains("="))
            }
        }
        for (part, list) in language.parts { add(list, part) }
        add(language.notAPart, nil)
        // Noon and midnight are times, and say the part of the day too.
        for (word, part) in [(AskHourWord.noon, AskPartOfDay.midday), (.midnight, .night)] {
            for phrase in Self.phrases(language.hourWords[word] ?? "") where phrase.signs.isEmpty { add(phrase.text, part) }
        }
    }

    // MARK: Hours and lengths

    private mutating func addHours(_ language: AskTimeLanguage, calendar: Calendar, notEnglish: Set<String>, isEnglish: Bool) {
        func add(_ list: String, _ kind: AskHourTerm.Kind) {
            for phrase in Self.phrases(list) where !isEnglish || !notEnglish.contains(phrase.text) {
                hours.add(
                    phrase.text,
                    AskHourTerm(
                        kind: kind, isUnsure: phrase.signs.contains("?"), needsLead: phrase.signs.contains("^"),
                        needsEnd: phrase.signs.contains("$")
                    ),
                    keepsMarks: keepsMarks, isSuffix: phrase.signs.contains("+"), needsAccents: phrase.signs.contains("=")
                )
            }
        }

        for (word, list) in language.hourWords {
            let isLeading = language.partsLead && (word == .am || word == .pm)
            add(list, isLeading ? .leadingHalf(word) : .word(word))
        }
        for (symbol, word) in [(calendar.amSymbol, AskHourWord.am), (calendar.pmSymbol, .pm)] {
            add(symbol, language.partsLead ? .leadingHalf(word) : .word(word))
        }
        for (number, list) in language.andAHalf { add(list, .numberAndHalf(number)) }
        for (minutes, list) in language.offsets { add(list, .offset(minutes)) }
        for (number, list) in language.numbers { add(list, .number(number)) }
        for (number, list) in language.offsetNumbers {
            add(list, .offsetNumber(number))
            if !language.halfPrefix.isEmpty { add(language.halfPrefix + list, .halfBefore(number)) }
        }
        for (unit, counts) in language.lengths {
            for (count, list) in counts { add(list, .length(unit, count)) }
        }

        let formatter = NumberFormatter()
        formatter.locale = calendar.locale
        formatter.numberStyle = .spellOut
        func spelled(_ number: Int) -> String {
            formatter.string(from: number as NSNumber) ?? ""
        }
        for number in 0...99 { add(spelled(number), .number(number)) }
        // "Hundred", without the one or two that is counted in front of it.
        for (number, count) in [(100, 1), (200, 2), (1000, 1)] {
            let (name, counted) = (spelled(number), spelled(count))
            add(name.hasPrefix(counted) ? String(name.dropFirst(counted.count)) : name, .largeNumber)
        }
    }

    // MARK: Lists

    private static let signs: Set<Character> = ["~", "^", "?", "+", "=", "$"]

    /// A list's phrases, each with the signs before it (`AskTimeLanguage`).
    private static func phrases(_ list: String) -> [(text: String, signs: Set<Character>)] {
        list.split(separator: ",").map { phrase in
            let phrase = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            return (String(phrase.drop(while: signs.contains)), Set(phrase.prefix(while: signs.contains)))
        }
    }
}
