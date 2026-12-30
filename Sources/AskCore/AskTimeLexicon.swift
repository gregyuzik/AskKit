import Foundation

/// What a phrase says about the day.
nonisolated enum AskDayTerm: Hashable {
    case daysFromToday(Int)
    /// A weekday by `Calendar`'s number, and which one when the phrase says so
    /// itself ("i lördags").
    case weekday(Int, AskNamedDay.Which?)
    /// A weekday's name that is another word too, and what makes it a day.
    case weakWeekday(Int)
    case weekdayLead
    case weekend(AskNamedDay.Which?)
    case word(AskDayWord, AskDayWordSide)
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
}

/// The phrases of a calendar's language and of English: `AskTimeLanguage`'s,
/// with the names and numbers Apple's own data has.
nonisolated struct AskTimeLexicon: Sendable {
    let keepsMarks: Bool
    private(set) var days = AskPhraseBook<AskDayTerm>()
    private(set) var parts = AskPhraseBook<AskPartTerm>()
    private(set) var hours = AskPhraseBook<AskHourTerm>()
    private(set) var months = AskPhraseBook<Bool>()
    private let numberPrefixes: Set<Character>
    let numberSuffixes: [String]
    /// Whether a number before a weekday's name counts weeks.
    let weekdaysHoldWeek: Bool
    let unitAloneIsOne: Bool
    let writesTimesWithDot: Bool
    let partsLead: Bool
    let hoursNeedClock: Bool
    let amIsOn: Bool

    init(calendar: Calendar) {
        // A calendar made from an identifier alone has a locale of no language.
        let locale = calendar.locale ?? Locale(identifier: "")
        let languages = AskTimeLanguage.languages(of: locale)
        keepsMarks = AskTimeLanguage.keepsMarks(locale)
        numberPrefixes = languages[0].numberPrefixes
        numberSuffixes = languages[0].numberSuffixes
        weekdaysHoldWeek = languages[0].weekdaysHoldWeek
        unitAloneIsOne = languages[0].unitAloneIsOne
        writesTimesWithDot = languages[0].writesTimesWithDot
        partsLead = languages[0].partsLead
        hoursNeedClock = languages[0].hoursNeedClock
        amIsOn = languages[0].amIsOn

        let notEnglish = Set(Self.phrases(languages[0].notEnglish).map(\.text))
        for (index, language) in languages.enumerated() {
            let isEnglish = index == languages.count - 1
            var named = calendar
            if isEnglish { named.locale = Locale(identifier: "en_US") }
            addDays(language, calendar: named)
            addParts(language)
            addHours(language, calendar: named, notEnglish: notEnglish, isEnglish: isEnglish)
        }
    }

    /// `text` cut into its words, with what is written straight onto a number's
    /// word (`AskTimeLanguage.numberPrefixes`, `numberSuffixes`) as one of its own.
    func tokens(_ text: String) -> [AskTimeText.Token] {
        let tokens = AskTimeText(text, keepsMarks: keepsMarks).tokens
        guard !numberPrefixes.isEmpty || !numberSuffixes.isEmpty else { return tokens }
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
        if let first = word.first, numberPrefixes.contains(first) {
            let split = pair(String(first), word.dropFirst())
            if numberLength(at: 1, in: split) > 0 { return split }
        }
        for suffix in numberSuffixes where word.hasSuffix(suffix) {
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
        for (weekday, list) in language.weakWeekdays { each(list, .weakWeekday(weekday)) }
        each(language.weekdayLeads, .weekdayLead)
        for names in [calendar.monthSymbols, calendar.standaloneMonthSymbols] {
            for (index, name) in names.enumerated() {
                months.add(name, true, keepsMarks: keepsMarks)
                // "בינואר", in January.
                for prefix in language.numberPrefixes { months.add("\(prefix)\(name)", true, keepsMarks: keepsMarks) }
                // Chinese's own are "一月", and a date is written "1月3日".
                if name.hasSuffix("月") { months.add("\(index + 1)月", true, keepsMarks: keepsMarks) }
            }
        }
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
                    AskHourTerm(kind: kind, isUnsure: phrase.signs.contains("?"), needsLead: phrase.signs.contains("^")),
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

    private static let signs: Set<Character> = ["~", "^", "?", "+", "="]

    /// A list's phrases, each with the signs before it (`AskTimeLanguage`).
    private static func phrases(_ list: String) -> [(text: String, signs: Set<Character>)] {
        list.split(separator: ",").map { phrase in
            let phrase = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            return (String(phrase.drop(while: signs.contains)), Set(phrase.prefix(while: signs.contains)))
        }
    }
}
