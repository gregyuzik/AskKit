import AskActions

/// Reads the hours and the lengths a text names. `AskTimeWords` says what for.
nonisolated struct AskHourReader {
    /// One place in the text that names hours.
    struct Expression {
        /// The first token it takes, once `expressions()` has it.
        var start = 0
        var end: Int
        var readings: [AskNamedHours]
        var isUnsure = false
        /// Whether it could as well be a length: "2 heures".
        var isMaybeLength = false
        /// The parts of the day its hours are said with.
        var parts: [AskPartOfDay] = []
    }

    /// One time, with every hour it can be.
    private struct Time {
        var end: Int
        /// Minutes after midnight.
        var minutes: [Int]
        /// Whether the hour can only be one of a 24-hour clock's: "22", "07".
        var is24Hour = false
        /// Whether nothing says which half of the day it is in.
        var isOpen = false
        /// Whether a colon, "o'clock" or "in the morning" makes it a time.
        var hasClock = false
        /// Whether what makes it a time is a word for hours too: "2 heures".
        var isMaybeLength = false
        /// Whether "at" is before it, or a part of the day.
        var hasLead = false
        var isSpelled = false
        var isUnsure = false
        /// The hour alone, where minutes were said with it.
        var hourAlone: [Int] = []
        var part: AskPartOfDay?
        var before = Before()
    }

    /// What was said before a number that its hour depends on.
    private struct Before {
        var part: AskPartOfDay?
        var half: AskHourWord?
        var isSmallHours = false

        /// Whether what was said has `hour` in it.
        func holds(_ hour: Int) -> Bool {
            if let half { return (half == .pm) == (hour >= 12) }
            return part?.hours.contains(hour) == true
        }
    }

    private let tokens: [AskTimeText.Token]
    private let lexicon: AskTimeLexicon
    private let hourMatches: [[(count: Int, value: AskHourTerm)]]
    private let partMatches: [[(count: Int, value: AskPartTerm)]]
    private let dayCounts: [Int]
    /// The tokens of dates with a month's name, whose numbers are no hours.
    private let dates: [Range<Int>]

    init(_ tokens: [AskTimeText.Token], lexicon: AskTimeLexicon) {
        self.tokens = tokens
        self.lexicon = lexicon
        hourMatches = tokens.indices.map { lexicon.hours.matches(at: $0, in: tokens) }
        partMatches = tokens.indices.map { lexicon.parts.matches(at: $0, in: tokens) }
        dates = AskDateReader(tokens, lexicon: lexicon).dates().filter(\.isNamed).map(\.range)
        dayCounts = tokens.indices.map { lexicon.days.matches(at: $0, in: tokens).first?.count ?? 0 }
    }

    // MARK: Hours

    /// The hours named, each turned round where a "not" says so.
    func expressions() -> [Expression] {
        let found = plainExpressions()
        let nots = nots(outside: found)
        return nots.isEmpty ? found : found.map { negated($0, by: nots) }
    }

    private func plainExpressions() -> [Expression] {
        var found: [Expression] = []
        var at = 0
        while at < tokens.count {
            if var expression = expression(at: at) {
                expression.start = at
                found.append(expression)
                at = max(expression.end, at + 1)
            } else {
                at += unread(at: at)
            }
        }
        return found
    }

    /// How many tokens to pass over where nothing was read, so that no part of
    /// a longer phrase is read by itself: "twenty-one" isn't one.
    private func unread(at index: Int) -> Int {
        let part = partMatches[index].first?.count ?? 0
        guard let count = hourMatches[index].first?.count, count >= part else { return max(part, 1) }
        let isBeforeHour = longest(at: index).contains { match in
            switch match.value.kind {
            case .leadingHalf, .offset: true
            default: false
            }
        }
        return isBeforeHour ? 1 : count
    }

    // MARK: Not

    /// Every "not" of the text but those that are part of an hour's own phrase,
    /// as in "no later than 10 pm".
    private func nots(outside found: [Expression]) -> [Range<Int>] {
        var nots: [Range<Int>] = []
        var index = 0
        while index < tokens.count {
            if let expression = found.first(where: { $0.start <= index && index < $0.end }) {
                index = expression.end
            } else if let count = count(.not, at: index) ?? (hasNotWrittenOn(index) ? 1 : nil) {
                nots.append(index..<index + count)
                index += count
            } else {
                index += max(hourMatches[index].first?.count ?? 1, 1)
            }
        }
        return nots
    }

    /// Whether the word at `index` is a verb with its "not" written onto it, or
    /// may be: Czech's "neposílej" is, and "nemocnice" is a hospital.
    private func hasNotWrittenOn(_ index: Int) -> Bool {
        guard case .word(let word, let marked) = tokens[index].kind, word.count >= 5, hourMatches[index].isEmpty,
              partMatches[index].isEmpty, dayCounts[index] == 0 || isNoDay(at: index)
        else { return false }
        let prefix = lexicon.language.notPrefix
        return !prefix.isEmpty && marked.hasPrefix(prefix) || lexicon.language.notSuffixes.contains(where: word.hasSuffix)
    }

    /// Whether a phrase that only holds a day's word is at `index`.
    private func isNoDay(at index: Int) -> Bool {
        if case .word(.nothing, _) = lexicon.days.matches(at: index, in: tokens).first?.value { true } else { false }
    }

    /// `expression` as the text's `nots` leave it. "Not before 9" is after it.
    /// With a "not" elsewhere, as in "don't call before 9", the hours meant are
    /// those before 9 or those after, and it is both.
    private func negated(_ expression: Expression, by nots: [Range<Int>]) -> Expression {
        var expression = expression
        let before = nots.first { $0.upperBound == expression.start }
        let isBeside = before != nil || lexicon.language.notFollows && nots.contains { $0.lowerBound == expression.end }
        let turned = expression.readings.compactMap(\.turnedRound)
        guard !turned.isEmpty, turned.allSatisfy(\.isBound) else {
            // "Not at 9", "not between 10 and 7": no hour is said for certain. A
            // "no" elsewhere, as in "no alerts between 10 and 7", is the
            // request's, and the hours are the ones it names.
            guard isBeside else { return expression }
            expression.readings += turned
            expression.isUnsure = true
            return expression
        }
        guard nots.contains(where: { isOneSentence($0, expression) }) else { return expression }
        if let before, belongs(before, to: expression) {
            expression.readings = turned
        } else {
            expression.readings += turned
            expression.isUnsure = true
        }
        return expression
    }

    /// Whether the "not" right before `expression` is about its hour, and not
    /// about a verb. A word that is also "to" makes no bound of its own: "nicht
    /// bis 22 Uhr" isn't after it.
    private func belongs(_ not: Range<Int>, to expression: Expression) -> Bool {
        guard count(.to, at: expression.start) == nil else { return false }
        if count(.notHour, at: not.lowerBound) == not.count { return true }
        // "Nicht vor 9 Uhr." is, and "Nicht vor 9 Uhr stören" may not be.
        return count(.notHourAlone, at: not.lowerBound) == not.count
            && isEdge(not.lowerBound - 1) && isEdge(afterDays(expression.end))
    }

    /// Whether the text starts or ends at `index`, or a mark is there.
    private func isEdge(_ index: Int) -> Bool {
        guard tokens.indices.contains(index) else { return true }
        if case .mark = tokens[index].kind { return true }
        return false
    }

    /// Whether no mark that ends a sentence is between the two. A period leaves
    /// none (`AskTimeText`), so one doesn't count.
    private func isOneSentence(_ not: Range<Int>, _ expression: Expression) -> Bool {
        let between = min(not.upperBound, expression.end)..<max(not.lowerBound, expression.start)
        return !tokens[between].contains { token in
            if case .mark(let mark) = token.kind { Self.sentenceEnds.contains(mark) } else { false }
        }
    }

    private static let sentenceEnds: Set<Character> = ["!", "?", ";", "。", "؟"]

    private func expression(at start: Int) -> Expression? {
        var index = start
        var shared: AskPartOfDay?
        if let part = part(at: start) {
            let next = afterDays(start + part.count)
            if frame(at: next) != nil { (shared, index) = (part.term.part, next) }
        }
        guard let frame = frame(at: index) else {
            guard let first = time(at: start) else { return nil }
            return named(first, from: start)
        }
        guard var first = time(at: index + frame.count, before: Before(part: shared), hasLead: true) else { return nil }
        if frame.words.isDisjoint(with: [.from, .between, .after]) {
            guard isTime(&first, from: index, isFramed: true) else { return nil }
            // Dutch's "voor 2 uur" is before two, and for two hours.
            first.isMaybeLength = first.isMaybeLength && count(.lasting, at: index) != nil
            first.end += count(.untilPost, at: first.end) ?? 0
            return expression(first) { .until($0) }
        }
        if let second = second(after: first, isBetween: frame.words.contains(.between)) {
            return span(first, second.time, isDash: second.isDash, end: second.end, from: index, isFramed: true)
        }
        // "From 2 to 3 days": its other end is no time, so neither is it.
        guard first.hasClock || !isJoinedToNumber(first.end) else { return nil }
        guard frame.words.contains(.after), isTime(&first, from: index, isFramed: true) else { return nil }
        first.end += count(.afterPost, at: first.end) ?? 0
        return expression(first) { .after($0) }
    }

    /// The hours a time names that no word like "after" comes before.
    private func named(_ time: Time, from start: Int) -> Expression? {
        var first = time
        // Before a stretch: Turkish's "9'a 10 var" is ten to nine, and no 9 to 10.
        if var moved = moved(first) {
            guard isTime(&moved, from: start) else { return nil }
            return expression(moved) { .at($0) }
        }
        if let second = second(after: first, isBetween: false) {
            var expression = span(first, second.time, isDash: second.isDash, end: second.end, from: start, isFramed: false)
            // "Ten to seven" is a stretch, and 6:50.
            if first.isSpelled, let minutes = clockMinutes(at: start), let to = count(.minutesTo, at: minutes.end),
               !first.hasClock, let hour = clock(at: minutes.end + to, before: Before()) {
                expression?.readings += shifted(hour, by: -minutes.count).minutes.map { .at(AskClockTime(minutes: $0)) }
                expression?.isUnsure = true
            }
            return expression
        }
        // "At 9 or 10 pm", and "at 9 and 10 pm".
        if let joint = count(.or, at: first.end) ?? count(.and, at: first.end), var other = self.time(at: first.end + joint),
           first.hasClock || first.hasLead || other.hasClock || other.hasLead {
            first.hasLead = true
            other.hasLead = true
            guard isTime(&first, from: start), isTime(&other, from: start) else { return nil }
            return Expression(
                end: other.end, readings: (first.minutes + other.minutes).map { .at(AskClockTime(minutes: $0)) },
                isUnsure: true, parts: [first.part, other.part].compactMap(\.self)
            )
        }
        // "A las 9 y 10" is ten past nine, or nine and ten.
        if first.hasLead, let and = count(.minutesAnd, at: first.end), let other = self.time(at: first.end + and),
           case .number(let minutes, _) = tokens[first.end + and].kind, minutes < 60 {
            let times = first.minutes + first.minutes.map { $0 + minutes } + other.minutes
            return Expression(end: other.end, readings: times.map { .at(AskClockTime(minutes: $0)) }, isUnsure: true)
        }
        guard first.hasClock || first.hasLead || !isJoinedToNumber(first.end) else { return nil }
        let end = first.end
        if let post = count(.afterPost, at: end) ?? count(.fromPost, at: end) {
            first.end += post
            guard isTime(&first, from: start, isFramed: true) else { return nil }
            return expression(first) { .after($0) }
        }
        if let post = count(.untilPost, at: end) {
            first.end += post
            guard isTime(&first, from: start, isFramed: true) else { return nil }
            return expression(first) { .until($0) }
        }
        if let post = count(.beforePost, at: end) {
            first.end += post
            guard isTime(&first, from: start, isFramed: true) else { return nil }
            guard !first.hourAlone.isEmpty else { return expression(first) { .until($0) } }
            // 9時5分前 is five to nine, or before 9:05.
            let early = zip(first.hourAlone, first.minutes).map { AskNamedHours.at(AskClockTime(minutes: 2 * $0 - $1)) }
            return Expression(
                end: first.end, readings: early + first.minutes.map { .until(AskClockTime(minutes: $0)) },
                isUnsure: true, parts: [first.part].compactMap(\.self)
            )
        }
        guard isTime(&first, from: start) else { return nil }
        return expression(first) { .at($0) }
    }

    private func expression(_ time: Time, _ named: (AskClockTime) -> AskNamedHours) -> Expression {
        Expression(
            end: time.end, readings: time.minutes.map { named(AskClockTime(minutes: $0)) },
            isUnsure: time.isUnsure || time.minutes.isEmpty, isMaybeLength: time.isMaybeLength, parts: [time.part].compactMap(\.self)
        )
    }

    /// A stretch between two times, with every way to read the two together.
    private func span(
        _ first: Time, _ second: Time, isDash: Bool, end: Int, from start: Int, isFramed: Bool
    ) -> Expression? {
        var (first, second) = (first, second)
        let hasClock = first.hasClock || second.hasClock
        if hasClock {
            first.hasClock = true
            second.hasClock = true
        }
        let isFramed = isFramed || first.hasLead || second.hasLead
        // One hour of a 24-hour clock says which clock the other is on.
        if first.is24Hour, second.isOpen { second = on24Hours(second) }
        if second.is24Hour, first.isOpen { first = on24Hours(first) }
        // "9 – 11 PM", as Apple's own formatter writes a stretch within one half.
        if isDash, first.isOpen, !second.isOpen, let until = second.minutes.first, second.minutes.count == 1,
           let from = first.minutes.first(where: { $0 / 720 == until / 720 }), from < until {
            first.minutes = [from]
        }
        // "In the evening from 7 to 9" and "午後3時から5時" are one part of the
        // day at both ends, and "tonight from 10 to 7" isn't.
        if second.isOpen, first.minutes.count == 1,
           let until = second.minutes.first(where: { first.before.holds($0 / 60) }), until > first.minutes[0] {
            second.minutes = [until]
        }
        let isDescending24 = first.minutes.count == 1 && second.minutes.count == 1 && first.minutes[0] > second.minutes[0]
        second.end = end
        guard isTime(&second, from: start, isFramed: isFramed) else { return nil }
        let isUnsure = first.isUnsure || second.isUnsure && !(isDescending24 && !second.minutes.isEmpty)
        let readings = first.minutes
            .flatMap { from in second.minutes.map { (from, $0) } }
            .filter { $0.0 != $0.1 }
            .sorted { length($0) < length($1) }
            .map { AskNamedHours.span(from: AskClockTime(minutes: $0.0), until: AskClockTime(minutes: $0.1)) }
        return Expression(
            end: end, readings: readings, isUnsure: isUnsure || readings.isEmpty, parts: [first.part, second.part].compactMap(\.self)
        )
    }

    private func length(_ span: (Int, Int)) -> Int {
        span.1 > span.0 ? span.1 - span.0 : span.1 - span.0 + 1440
    }

    /// `time`, whose half of the day isn't said, as a 24-hour clock has it.
    private func on24Hours(_ time: Time) -> Time {
        var time = time
        // The two readings are twelve hours apart, and "12" is noon.
        if let minutes = time.minutes.first { time.minutes = [minutes < 60 ? minutes + 720 : minutes] }
        time.isOpen = false
        return time
    }

    /// The time a stretch ends at, after the words that join it to `first`.
    private func second(after first: Time, isBetween: Bool) -> (time: Time, isDash: Bool, end: Int)? {
        var index = first.end
        guard index < tokens.count else { return nil }
        var isDash = false
        var isPair = false
        if let dash = dash(at: index) {
            index += dash
            isDash = true
        } else if let from = count(.fromPost, at: index) {
            index += from
        } else if let to = count(.to, at: index) {
            index += to
        } else if let and = count(.and, at: index) {
            index += and
            // "After 10 pm and until 7 am".
            if let until = count(.until, at: index) { index += until } else { isPair = true }
        } else if let until = count(.until, at: index) {
            index += until
        } else {
            return nil
        }
        guard let second = time(at: index, hasLead: true) else { return nil }
        var end = second.end
        if let post = count(.untilPost, at: end) {
            end += post
        } else if let suffix = count(.to, at: end), tokens[end].gap != .space {
            end += suffix
        }
        if let post = count(.betweenPost, at: end) {
            end += post
            isPair = false
        }
        return isPair && !isBetween ? nil : (second, isDash, end)
    }

    /// Whether a number follows a word or mark that joins two.
    private func isJoinedToNumber(_ index: Int) -> Bool {
        guard index < tokens.count else { return false }
        guard let joint = dash(at: index) ?? count(.to, at: index) ?? count(.and, at: index) ?? count(.or, at: index)
        else { return false }
        return number(at: index + joint) != nil
    }

    /// Whether what was read is an hour, and not only a number. Marks it unsure
    /// when words that can't be read follow, as in "at 20 dollars".
    private func isTime(_ time: inout Time, from start: Int, isFramed: Bool = false) -> Bool {
        if time.hasClock {
            guard isAfterLasting(start) else { return true }
            // "For 2 h" is a length, and "for 2 h in the afternoon" could be either.
            if time.isMaybeLength, time.isOpen || time.is24Hour { return false }
            if time.isMaybeLength { time.isUnsure = true }
            return true
        }
        guard !time.isSpelled || !lexicon.language.hoursNeedClock else { return false }
        let isFramed = isFramed || time.hasLead
        // A number by itself was copied out as the hour, and "an hour" wasn't.
        guard isFramed || start == 0 && time.end == tokens.count && count(.one, at: 0) == nil else { return false }
        guard isUnknownWord(at: time.end) else { return true }
        guard !time.isSpelled else { return false }
        time.isUnsure = true
        return true
    }

    /// Whether a word that only a length follows is right before `index`.
    private func isAfterLasting(_ index: Int) -> Bool {
        (1...4).contains { back in
            guard index >= back, let count = count(.lasting, at: index - back) else { return false }
            return count == back && self.count(.at, at: index - back) == nil
        }
    }

    /// Whether the text goes on with a word or a number that nothing here reads.
    private func isUnknownWord(at index: Int) -> Bool {
        guard index < tokens.count else { return false }
        return switch tokens[index].kind {
        case .mark: false
        case .number, .pair, .otherNumber, .date: true
        case .word:
            (hourMatches[index].allSatisfy(\.value.isOfLengthsOnly) || count(.not, at: index) != nil)
                && partMatches[index].isEmpty && dayCounts[index] == 0
        }
    }

    // MARK: One time

    /// The time at `start`, with the words before its number. After minutes
    /// counted from it, it has none of its own (`isAfterMinutes`), so "ten to ten
    /// to ten" isn't followed down however long it is.
    private func time(at start: Int, before: Before = Before(), hasLead: Bool = false, isAfterMinutes: Bool = false) -> Time? {
        var before = before
        var index = start
        var hasPart = false
        var hasAt = false
        words: while index < tokens.count {
            // Noon, unless a number follows: "中午12点" is twelve at midday.
            if let noon = noon(at: index, isAfterLead: hasLead || hasAt), number(at: noon.end) == nil { return noon }
            if let (count, half) = leadingHalf(at: index) {
                before.half = half
                index += count
            } else if let part = part(at: index) {
                before.part = part.term.part
                index = afterDays(index + part.count)
                hasPart = true
            } else if let at = count(.at, at: index) {
                index += at
                hasAt = true
            } else if let article = count(.article, at: index), count(.one, at: index) == nil {
                index += article
            } else if let small = count(.smallHours, at: index) {
                before.isSmallHours = true
                index += small
            } else {
                break words
            }
        }
        let shifted = isAfterMinutes ? nil : shiftedClock(at: index, before: before, hasAt: hasAt)
        guard var time = shifted ?? clock(at: index, before: before) else {
            // "At a quarter": an hour is said, in a way this doesn't work out.
            // Hebrew's "שעה ורבע" is an hour and a quarter.
            guard hasAt, index < tokens.count, count(.quarter, at: index) != nil, count(.hours, at: start) == nil else { return nil }
            return Time(end: index + 1, minutes: [], hasClock: true)
        }
        time.hasLead = hasLead || hasAt || hasPart
        time.before = before
        if hasAt { time.isMaybeLength = false }
        guard !time.hasClock, isUnknownWord(at: time.end) else { return time }
        // "This morning 9 people came."
        if hasPart, !hasAt, !hasLead { return nil }
        if hasAt, time.isSpelled {
            // "At nine remind me" has an hour, and "at one point" none.
            guard !time.minutes.contains(60) else { return nil }
            time.isUnsure = true
            time.isSpelled = false
        }
        return time
    }

    private func noon(at index: Int, isAfterLead: Bool) -> Time? {
        for (count, term) in longest(at: index) {
            guard case .word(let word) = term.kind, word == .noon || word == .midnight else { continue }
            var end = index + count
            let isBeforeWord = [AskHourWord.untilPost, .afterPost, .fromPost, .beforePost].contains { self.count($0, at: end) != nil }
            guard !term.needsLead || isAfterLead || isBeforeWord else { continue }
            // "Midi et demi" is 12:30.
            let extra = extraMinutes(at: end, isAfterClock: false)
            if let extra { end = extra.end }
            let minutes = (word == .noon ? 720 : 1440) + (extra?.minute ?? 0)
            return Time(end: end, minutes: [minutes % 1440], hasClock: true, isUnsure: term.isUnsure)
        }
        return nil
    }

    /// A time said by the minutes before or after an hour.
    private func shiftedClock(at start: Int, before: Before, hasAt: Bool) -> Time? {
        for (count, term) in longest(at: start) {
            switch term.kind {
            case .offset(let minutes):
                guard let hour = clock(at: start + count, before: before, isAfterOffset: true), hour.end > start + count,
                      !isUnit(at: hour.end)
                else { continue }
                return shifted(hour, by: minutes)
            case .halfBefore(let value):
                let part = part(at: start + count)
                let said = Before(part: part?.term.part ?? before.part)
                guard var hour = resolved(value, digits: 1, before: said, end: start + count + (part?.count ?? 0)) else { continue }
                hour.part = said.part
                return shifted(hour, by: -30)
            case .word(.minutesToLead):
                guard let minutes = clockMinutes(at: start + count), let hour = clock(at: minutes.end, before: before) else { continue }
                return shifted(hour, by: -minutes.count)
            default: continue
            }
        }
        guard let minutes = clockMinutes(at: start), minutes.end < tokens.count else { return nil }
        let past = count(.minutesPast, at: minutes.end)
        guard let word = past ?? count(.minutesTo, at: minutes.end) else {
            // "10 minutos antes de las 9": before and until are one word here.
            guard minutes.hasUnit, let frame = frame(at: minutes.end), frame.words.isDisjoint(with: [.from, .between]),
                  let hour = time(at: minutes.end + frame.count, hasLead: true, isAfterMinutes: true)
            else { return nil }
            return frame.words.contains(.after) ? shifted(hour, by: minutes.count) : Time(end: hour.end, minutes: [], hasClock: true)
        }
        // "10 to 7" is a stretch, and "at ten to seven" isn't.
        let isStretch = count(.to, at: minutes.end) != nil
        let isSpelled = if case .word = tokens[start].kind { true } else { false }
        guard minutes.hasUnit || (isStretch ? hasAt && isSpelled : minutes.count % 5 == 0),
              let hour = time(at: minutes.end + word, before: before, hasLead: true, isAfterMinutes: true)
        else { return nil }
        return shifted(hour, by: past == nil ? -minutes.count : minutes.count)
    }

    /// Minutes counted from an hour: "ten", "10 minutes", "a quarter", "2 hours".
    private func clockMinutes(at index: Int) -> (count: Int, end: Int, hasUnit: Bool)? {
        guard index < tokens.count else { return nil }
        if let quarter = count(.quarter, at: index), !isUnit(at: index + quarter) { return (15, index + quarter, true) }
        if let length = length(at: index, isAfterLasting: isAfterLasting(index)), !length.isMaybeHour, let minutes = length.minutes {
            return (minutes, length.end, true)
        }
        guard let number = number(at: index), number.minute == nil, (1...59).contains(number.value) else { return nil }
        // "一刻", one quarter.
        if let quarter = count(.quarter, at: number.end) { return (number.value * 15, number.end + quarter, true) }
        return (number.value, number.end, false)
    }

    private func shifted(_ time: Time, by minutes: Int) -> Time {
        var time = time
        time.minutes = time.minutes.map { ($0 + minutes + 1440) % 1440 }
        if time.isOpen { time.minutes.sort() }
        time.hasClock = true
        time.isMaybeLength = false
        time.hourAlone = []
        return time
    }

    /// `time` moved by minutes said after it: "9時の30分前", "9'u 10 geçe".
    private func moved(_ time: Time) -> Time? {
        let joint = [AskHourWord.article, .fromPost, .to].lazy.compactMap { count($0, at: time.end) }.first
        guard let minutes = clockMinutes(at: time.end + (joint ?? 0)),
              minutes.hasUnit || joint != nil && !lexicon.language.numberSuffixes.isEmpty
        else { return nil }
        let before = count(.beforePost, at: minutes.end)
        guard let post = before ?? count(.afterPost, at: minutes.end) else { return nil }
        var moved = shifted(time, by: before == nil ? minutes.count : -minutes.count)
        moved.end = minutes.end + post
        return moved
    }

    /// The hour at `start` and what follows it: "9:30 pm", "9 Uhr 30".
    private func clock(at start: Int, before: Before, isAfterOffset: Bool = false) -> Time? {
        var start = start
        while start < tokens.count, let article = count(.at, at: start) ?? count(.article, at: start), number(at: start) == nil {
            start += article
        }
        guard start < tokens.count else { return nil }
        if let noon = noon(at: start, isAfterLead: true) { return noon }
        guard var number = number(at: start, isAfterOffset: isAfterOffset), isApart(start, number.end),
              !isLargeNumber(at: number.end), start == 0 || !isLargeNumber(at: start - 1)
        else { return nil }
        var end = number.end
        // "1,5" and "1.5" are no times.
        guard number.minute == nil || number.isColon || number.isDotted && number.fractionDigits == 2 else { return nil }
        // "930pm" and "kl. 2200".
        if number.minute == nil, (3...4).contains(number.digits), halfOfDay(at: end) != nil || number.digits == 4 && isAfterAt(start) {
            number.minute = number.value % 100
            (number.value, number.digits) = (number.value / 100, number.digits - 2)
        }
        var minute = number.minute
        var hasClock = number.minute != nil && number.isColon || before.half != nil || before.isSmallHours
        var isMaybeLength = false
        var half = before.half
        var counting: AskHourWord?
        var isUnsure = false

        if minute == nil, let extra = extraMinutes(at: end, isAfterClock: false) { (minute, end) = extra }
        for word in [AskHourWord.clock24, .eveningClock, .clock] {
            guard let count = count(word, at: end) else { continue }
            isMaybeLength = !hasClock && before.part == nil && self.count(.hours, at: end) != nil
            hasClock = true
            counting = word
            end += count
            break
        }
        // A little (一点) and once (一時) are "one o'clock" too.
        if number.isSpelled, number.value == 1, counting == .clock, tokens[start].word?.first.map(AskScripts.writesWordsWithoutSpaces) == true,
           before.half == nil, before.part == nil { return nil }
        if counting != nil, minute == nil, let extra = extraMinutes(at: end, isAfterClock: true) {
            // "9 Uhr 30 Leute" could be nine o'clock and thirty people.
            isUnsure = isUnknownWord(at: extra.end) && tokens[end].gap == .space && self.number(at: end)?.end == extra.end
            if !isUnsure {
                isMaybeLength = isMaybeLength && count(.minutesLess, at: end) == nil
                (minute, end) = extra
            }
        }
        if let (count, word) = halfOfDay(at: end) {
            half = word
            hasClock = true
            isMaybeLength = false
            end += count
        }
        // "At a" has no one in it, and Russian's "в час" is at one.
        if number.isArticle, counting == nil, count(.clock, at: start) == nil { return nil }
        guard hasClock || !isUnit(at: end) else {
            // "2 дня" is two in the afternoon after a word like "at", and two
            // days elsewhere. By itself it could be either.
            guard let part = part(at: end), part.term.isOnlyBesideHour else { return nil }
            let isAlone = start == 0 && end + part.count == tokens.count
            guard isAlone || isAfterClockWord(start) else { return nil }
            var time = resolved(number.value, digits: number.digits, before: Before(part: part.term.part), end: end + part.count)
            time?.isUnsure = isAlone
            time?.isMaybeLength = isAlone
            time?.part = part.term.part
            return time
        }
        if number.isDotted, !hasClock, !lexicon.language.writesTimesWithDot, !isAfterAt(start) { return nil }
        guard minute ?? 0 < 60 else { return hasClock ? Time(end: end, minutes: [], hasClock: true) : nil }

        var said = before
        said.half = half
        var part: (count: Int, term: AskPartTerm)?
        var partStart = end
        if half == nil, !(before.part != nil && lexicon.language.partsLead) {
            part = self.part(at: end)
            if part == nil, dayCounts.indices.contains(end), dayCounts[end] > 0 {
                partStart = afterDays(end)
                part = self.part(at: partStart)
            }
            // "明天10点下午3点": the afternoon is the next hour's.
            if let found = part, lexicon.language.partsLead, self.number(at: partStart + found.count) != nil { part = nil }
        }
        if let part {
            said.part = part.term.part
            hasClock = hasClock || part.term.makesHour
            isMaybeLength = false
            end = partStart + part.count
        }
        guard var time = resolved(number.value, digits: number.digits, before: said, end: end, minute: minute ?? 0, counting: counting)
        else { return hasClock ? Time(end: end, minutes: [], hasClock: true) : nil }
        time.hasClock = hasClock
        time.isMaybeLength = isMaybeLength
        time.isSpelled = number.isSpelled
        time.isUnsure = time.isUnsure || isUnsure
        time.part = said.part
        time.before = before
        if let minute, minute > 0 { time.hourAlone = time.minutes.map { $0 - minute } }
        return time
    }

    /// The hours of a 24-hour clock that `value` can be; nil when no clock has it.
    private func resolved(
        _ value: Int, digits: Int, before: Before, end: Int, minute: Int = 0, counting: AskHourWord? = nil
    ) -> Time? {
        var time = Time(end: end, minutes: [])
        let isTwelve = (1...12).contains(value)
        switch (counting, before.isSmallHours ? .am : before.half) {
        case (.eveningClock, _):
            guard (1...6).contains(value) else { return nil }
            time.minutes = [(18 + value) % 24]
        case (.clock24, _):
            guard value <= 24 else { return nil }
            time.minutes = [value % 24]
            time.is24Hour = true
        case (_, .am?):
            guard isTwelve || value == 0 else { return nil }
            time.minutes = [value % 12]
        case (_, .pm?):
            guard value < 24 else { return nil }
            // "午後0時" is noon.
            time.minutes = [value % 12 + 12]
        default:
            guard value <= 24 else { return nil }
            let both = [value % 12, value % 12 + 12]
            let fitting = before.part.map { part in both.filter(part.hours.contains) } ?? []
            if value == 0, before.part?.hours.contains(12) == true {
                time.minutes = [12]
            } else if !isTwelve {
                time.minutes = [value % 24]
                time.is24Hour = true
                time.isUnsure = before.part.map { !$0.hours.contains(value % 24) } ?? false
            } else if fitting.count == 1 {
                time.minutes = fitting
            } else if digits == 2, value < 10, before.part == nil {
                time.minutes = [value]
                time.is24Hour = true
            } else {
                time.minutes = both
                time.isOpen = true
            }
        }
        time.minutes = time.minutes.map { ($0 * 60 + minute + 1440) % 1440 }
        return time
    }

    /// The minutes said after an hour, or after "o'clock".
    private func extraMinutes(at index: Int, isAfterClock: Bool) -> (minute: Int?, end: Int)? {
        guard index < tokens.count else { return nil }
        if let half = count(.halfAfter, at: index), !isUnit(at: index + half) { return (30, index + half) }
        if let less = count(.minutesLess, at: index), let minutes = clockMinutes(at: index + less) {
            return (-minutes.count, minutes.end)
        }
        if let quarter = count(.quarter, at: index), !isUnit(at: index + quarter) { return (15, index + quarter) }
        if let and = count(.minutesAnd, at: index), let number = number(at: index + and), number.minute == nil, number.value < 60 {
            // "A las 9 y 10" is one time or two, and "a las nueve y diez" one.
            let unit = count(.minutes, at: number.end)
            guard number.isSpelled || unit != nil || number.value > 24 || count(.and, at: index) == nil else { return nil }
            return (number.value, number.end + (unit ?? 0))
        }
        guard isAfterClock, let number = number(at: index), number.minute == nil, number.value < 60 else { return nil }
        if let quarter = count(.quarter, at: number.end) { return (number.value * 15, number.end + quarter) }
        if let unit = count(.minutes, at: number.end) { return (number.value, number.end + unit) }
        guard number.isSpelled ? number.value >= 10 : number.digits == 2, !isUnit(at: number.end), count(.clock, at: number.end) == nil
        else { return nil }
        return (number.value, number.end)
    }

    // MARK: Lengths

    struct Length {
        var end: Int
        /// By unit, the longest first; empty for one this can't work out.
        var amounts: [(unit: AskTimeUnit, count: Int)]
        /// Whether its unit is a word for an hour too: "2 heures".
        var isMaybeHour = false
        /// Whether it is one of its unit, said without a number.
        var isOne = false
        /// Whether its unit can mean something else: "3日" is three days, and
        /// the third.
        var isUnsure = false

        /// The whole of it in minutes; nil when it has days.
        var minutes: Int? {
            guard !amounts.isEmpty else { return nil }
            var total = 0
            for amount in amounts {
                switch amount.unit {
                case .minutes: total += amount.count
                case .hours: total += amount.count * 60
                case .days, .weeks, .months: return nil
                }
            }
            return total
        }
    }

    /// The lengths the text names, and whether one can't be told.
    func lengths() -> (lengths: [Length], isUnsure: Bool) {
        var found: [Length] = []
        var isUnsure = false
        var isAfterLasting = false
        let hours = expressions().filter { !$0.isMaybeLength }
        var index = 0
        while index < tokens.count {
            if let length = length(at: index, isAfterLasting: isAfterLasting) {
                let end = length.end
                // "2 дня" in "в 2 дня" is an hour, as "7 h" is in "de 22 h à 7 h".
                let isHour = hours.contains { $0.start < end && index < $0.end }
                if isHour || length.isOne && isRate(index) || isHowOften(end) {
                    index = end
                } else {
                    let unit = length.amounts.count == 1 ? length.amounts[0].unit : nil
                    func other(_ number: Number?) -> [Length] {
                        guard let number, let unit else { return [] }
                        return [Length(end: end, amounts: amounts(number, of: unit))]
                    }
                    // "2 or 3 days" is either, and so is "a day or two".
                    let named = other(numberJoined(before: index)) + [length] + other(numberJoined(after: end))
                    isUnsure = isUnsure || length.isUnsure || named.count > 1 || length.isMaybeHour && part(at: end) != nil
                    found += named
                    index = end
                }
                isAfterLasting = false
                continue
            }
            let words = longest(at: index)
            let step = max(partMatches[index].first?.count ?? 0, words.first?.count ?? 1, 1)
            isAfterLasting = count(.lasting, at: index) != nil
            index += step
        }
        return (found.filter { !$0.amounts.isEmpty }, isUnsure || found.contains { $0.amounts.isEmpty })
    }

    /// Whether the text is one length and has no word beside it.
    var isLength: Bool {
        if length(at: 0)?.end == tokens.count { return true }
        // "En halvtime", whose article is read past.
        guard let one = count(.one, at: 0) else { return false }
        return [AskHourWord.halfHour, .quarterHour].contains { word in count(word, at: one).map { one + $0 } == tokens.count }
    }

    /// The length that is all there is, but for one of the phrases `before` and one
    /// of those `after`: "for two hours", "zwei Stunden lang".
    func onlyLength(before: Set<[String]>, after: Set<[String]>) -> Length? {
        func phrase(_ range: Range<Int>) -> [String] { tokens[range].map { $0.word ?? "" } }
        for start in tokens.indices where start == 0 || before.contains(phrase(0..<start)) {
            let one = count(.one, at: start) ?? 0
            let half = one == 0 ? nil : [AskHourWord.halfHour, .quarterHour].contains { count($0, at: start + one) != nil } ? start + one : nil
            for first in [start, half].compactMap(\.self) {
                guard let length = length(at: first, isAfterLasting: start > 0), !length.amounts.isEmpty else { continue }
                if length.end == tokens.count || after.contains(phrase(length.end..<tokens.count)) { return length }
            }
        }
        return nil
    }

    /// Whether the text is a time, or the hours between two, from its first word to
    /// its last: "at 9 pm", "from 10 pm to 7 am".
    var isHours: Bool {
        let expressions = expressions()
        return expressions.count == 1 && expressions[0].start == 0 && expressions[0].end == tokens.count
    }

    /// Whether the text is one number from its first word to its last. An article
    /// is none ("a", "une"), and neither is a time ("4:30").
    var isNumber: Bool { number(at: 0).map { $0.end == tokens.count && !$0.isArticle && !$0.isColon } ?? false }

    /// The length at `start`, its smaller units with it: "1 hour 30 minutes".
    private func length(at start: Int, isAfterLasting: Bool = false) -> Length? {
        guard var length = oneUnit(at: start) ?? comingUnit(at: start) ?? unitAlone(at: start, isAfterLasting: isAfterLasting) else { return nil }
        while let last = length.amounts.last, length.end < tokens.count {
            var next = length.end
            if case .mark(",") = tokens[next].kind { next += 1 } else if let and = count(.and, at: next) { next += and }
            guard next < tokens.count else { break }
            if let more = oneUnit(at: next), let amount = more.amounts.first, amount.unit < last.unit {
                length.amounts += more.amounts
                length.end = more.end
                length.isMaybeHour = false
            } else if last.unit == .hours, next == length.end, let minutes = minutesAfterHours(at: next) {
                length.amounts.append((.minutes, minutes.count))
                length.end = minutes.end
            } else {
                break
            }
        }
        return length
    }

    /// The minutes of "1h30", and of "1h 30m", whose "m" is a meter elsewhere.
    private func minutesAfterHours(at index: Int) -> (count: Int, end: Int)? {
        guard case .number(let minutes, let digits) = tokens[index].kind, minutes < 60 else { return nil }
        if index + 1 < tokens.count, tokens[index + 1].word == "m" { return (minutes, index + 2) }
        return digits == 2 && tokens[index].gap == .none ? (minutes, index + 1) : nil
    }

    /// A unit that is one of it with no number: Russian's "на час", for an hour,
    /// and Hebrew's "יום שלם", a whole day.
    private func unitAlone(at start: Int, isAfterLasting: Bool) -> Length? {
        guard lexicon.language.unitAloneIsOne, count(.coming, at: start) == nil, let (count, unit, isWhole) = unit(at: start) else { return nil }
        let end = start + count
        // By itself, or with more after it: "שעה ו-30 דקות".
        let more = end < tokens.count ? oneUnit(at: end + (self.count(.and, at: end) ?? 0)) : nil
        let hasMore = more?.amounts.first.map { $0.unit < unit } ?? false
        guard hasMore || isWhole || isAfterLasting && number(at: end) == nil || start == 0 && end == tokens.count else { return nil }
        return withPart(Length(end: end, amounts: [(unit, 1)]))
    }

    /// "The next hour", which has no number. A longer unit is a date then: "for
    /// next week". Without a "for" it can be another thing, as German's
    /// "Stunde" is a lesson too, and "the next hour's train" is none.
    private func comingUnit(at start: Int) -> Length? {
        guard count(.coming, at: start) != nil, let (count, unit, _) = unit(at: start), unit <= .hours else { return nil }
        let end = start + count
        guard end == tokens.count || tokens[end].gap != .joint else { return nil }
        let isLed = isLed(start)
        // "Until the next hour" and "at the next hour" are a time of day.
        guard isLed || ![AskHourWord.at, .until, .after, .from].contains(where: { isAfter($0, start) || isAfter($0, start - 1) }) else { return nil }
        return withPart(Length(end: end, amounts: [(unit, 1)], isUnsure: !isLed))
    }

    /// Whether a word that only a length follows is before `index`, with an
    /// article between them or none: "for the".
    private func isLed(_ index: Int) -> Bool { isAfterLasting(index) || isAfterLasting(index - 1) }

    private func isAfter(_ word: AskHourWord, _ index: Int) -> Bool {
        (1...4).contains { index >= $0 && count(word, at: index - $0) == $0 }
    }

    private func oneUnit(at start: Int) -> Length? {
        guard start < tokens.count else { return nil }
        for (count, term) in longest(at: start) {
            switch term.kind {
            case .length(let unit, let amount):
                guard !term.needsEnd || isEdge(start + count), !term.needsLead || isLed(start) else { continue }
                return withPart(Length(end: start + count, amounts: [(unit, amount)], isOne: amount == 1, isUnsure: term.isUnsure))
            case .numberAndHalf(let value):
                guard let (unitCount, unit, _) = unit(at: start + count) else { continue }
                return Length(end: start + count + unitCount, amounts: unit == .hours ? [(.hours, value), (.minutes, 30)] : [])
            case .word(.halfHour):
                return Length(end: start + count, amounts: [(.minutes, 30)])
            case .word(.quarterHour):
                return Length(end: start + count, amounts: [(.minutes, 15)])
            default: continue
            }
        }
        // "Hora y media", and Hebrew's "שעה וחצי", an hour and a half.
        if let hours = count(.hours, at: start), let part = partOfAnHour(at: start + hours) {
            return Length(end: part.end, amounts: [(.hours, 1), (.minutes, part.minutes)], isUnsure: part.isUnsure)
        }
        if let part = fraction(at: start), let (count, unit) = unit(at: start + 1).map({ ($0.count, $0.unit) }) ?? oneNamed(at: start + 1) {
            return Length(end: start + 1 + count, amounts: unit == .hours ? [(.minutes, part)] : [])
        }
        var index = start
        if let half = aHalf(at: index) {
            index += half
            index += count(.one, at: index) ?? 0
            guard let (count, unit) = unit(at: index).map({ ($0.count, $0.unit) }) ?? oneNamed(at: index) else { return nil }
            return Length(end: index + count, amounts: unit == .hours ? [(.minutes, 30)] : [])
        }
        guard let number = number(at: start), isApart(start, number.end) else { return nil }
        index = number.end
        if start > 0, isLargeNumber(at: start - 1) { return nil }
        if isLargeNumber(at: index) {
            while isLargeNumber(at: index) || self.number(at: index) != nil { index = self.number(at: index)?.end ?? index + 1 }
            guard let (count, _, _) = unit(at: index) else { return nil }
            return Length(end: index + count, amounts: [])
        }
        let value = number.value
        // "Les trois prochains quarts d'heure".
        let coming = count(.coming, at: index) ?? 0
        if let quarters = count(.quarterHour, at: index + coming) {
            return Length(end: index + coming + quarters, amounts: [(.minutes, value * 15)])
        }
        // "2 1/2 hours".
        if number.minute == nil, let part = fraction(at: index), let (count, unit, _) = unit(at: index + 1) {
            return Length(end: index + 1 + count, amounts: unit == .hours ? [(.hours, value), (.minutes, part)] : [])
        }
        // Swedish's "två och en halvtimme".
        if number.isSpelled, let and = count(.and, at: index), let half = [0, count(.one, at: index + and) ?? 0].lazy.compactMap({ one in
            self.count(.halfHour, at: index + and + one).map { one + $0 }
        }).first {
            return Length(end: index + and + half, amounts: [(.hours, value), (.minutes, 30)])
        }
        // "To en halv time" has no "and", as it is said.
        let half = (count(.halfAfter, at: index) ?? aHalf(at: index, needsOne: true)).flatMap { unit(at: index + $0) == nil ? nil : $0 }
        index += half ?? 0
        guard let (count, unit, _) = unit(at: index), !number.isColon else { return nil }
        let isMaybeHour = self.count(.clock, at: index) != nil
        var length = Length(
            end: index + count, amounts: [(unit, value)], isMaybeHour: isMaybeHour, isOne: number.isArticle,
            // Japanese's "十分" is also enough.
            // "丸1日" is a whole day, and no first of the month.
            isUnsure: longest(at: index).contains { $0.value.isUnsure } && !isAfterWhole(start) || self.count(.nothing, at: start) != nil
        )
        if half != nil {
            length.amounts = unit == .hours ? [(.hours, value), (.minutes, 30)] : []
        } else {
            length.amounts = amounts(number, of: unit)
        }
        return withPart(length)
    }

    /// `length` with the part of one more that is said after its unit: "une
    /// heure et demie", "the next hour and a quarter".
    private func withPart(_ length: Length) -> Length {
        guard length.end < tokens.count, length.amounts.count == 1, let amount = length.amounts.first else { return length }
        var length = length
        if amount.unit == .hours, let part = partOfAnHour(at: length.end) {
            length.end = part.end
            length.amounts.append((.minutes, part.minutes))
            length.isUnsure = length.isUnsure || part.isUnsure
        } else if amount.unit != .hours, let half = count(.halfAfter, at: length.end) {
            length.end += half
            length.amounts = []
        }
        return length
    }

    /// The part of an hour at `index`, right after a whole one: "and a half",
    /// "et quart", "y tres cuartos", and "e venti" where nothing follows it.
    private func partOfAnHour(at index: Int) -> (minutes: Int, end: Int, isUnsure: Bool)? {
        if let half = count(.halfAfter, at: index) {
            // "An hour and half an hour".
            if let (count, unit) = oneNamed(at: index + half), unit == .hours { return (30, index + half + count, false) }
            return (30, index + half, longest(at: index).contains { $0.value.kind == .word(.halfAfter) && $0.value.isUnsure })
        }
        if let quarter = count(.quarter, at: index) { return (15, index + quarter, false) }
        let and = index + (count(.and, at: index) ?? 0)
        if let quarter = count(.quarter, at: and) { return (15, and + quarter, false) }
        guard let number = number(at: and), number.minute == nil, !number.isArticle else { return nil }
        if number.value == 3, let quarters = count(.quarter, at: number.end) { return (45, number.end + quarters, false) }
        return (10...59).contains(number.value) && isApart(and, number.end) && isEdge(number.end) ? (number.value, number.end, false) : nil
    }

    /// The minutes of an hour's "1/2", "1/4" or "3/4" at `index`.
    private func fraction(at index: Int) -> Int? {
        guard index < tokens.count, case .pair(let part, _, "/", let whole, _) = tokens[index].kind, [2, 4].contains(whole), 0 < part, part < whole
        else { return nil }
        return 60 * part / whole
    }

    /// How many tokens "half" or "a half" takes at `index`.
    private func aHalf(at index: Int, needsOne: Bool = false) -> Int? {
        let one = count(.one, at: index)
        guard one != nil || !needsOne else { return nil }
        return count(.half, at: index + (one ?? 0)).map { $0 + (one ?? 0) }
    }

    private func amounts(_ number: Number, of unit: AskTimeUnit) -> [(unit: AskTimeUnit, count: Int)] {
        guard let fraction = number.minute else { return [(unit, number.value)] }
        return fractional(number.value, fraction, digits: number.fractionDigits, of: unit)
    }

    /// "1.5 hours" in hours and minutes. A part of another unit is no whole
    /// number of any, and so can't be told.
    private func fractional(_ whole: Int, _ fraction: Int, digits: Int, of unit: AskTimeUnit) -> [(unit: AskTimeUnit, count: Int)] {
        var scale = 1
        for _ in 0..<min(digits, 6) { scale *= 10 }
        // "1,000" is a thousand.
        guard digits != 3 else { return [] }
        guard fraction > 0 else { return [(unit, whole)] }
        guard unit == .hours, fraction * 60 % scale == 0 else { return [] }
        let minutes: (unit: AskTimeUnit, count: Int) = (.minutes, fraction * 60 / scale)
        return whole == 0 ? [minutes] : [(.hours, whole), minutes]
    }

    /// The unit at `index`, with a "whole" on either side of it or a "next"
    /// before it, and whether a "whole" follows it.
    private func unit(at index: Int) -> (count: Int, unit: AskTimeUnit, isWhole: Bool)? {
        let whole = count(.whole, at: index) ?? count(.coming, at: index) ?? 0
        for (word, unit) in [
            (AskHourWord.minutes, AskTimeUnit.minutes), (.hours, .hours), (.days, .days), (.weeks, .weeks), (.months, .months)
        ] {
            guard let count = count(word, at: index + whole) else { continue }
            let after = self.count(.whole, at: index + whole + count)
            return (whole + count + (after ?? 0), unit, after != nil)
        }
        return nil
    }

    private func isAfterWhole(_ index: Int) -> Bool {
        (1...2).contains { index >= $0 && count(.whole, at: index - $0) == $0 }
    }

    /// A phrase that says one of a unit: English's "an hour", in "half an hour".
    private func oneNamed(at index: Int) -> (count: Int, unit: AskTimeUnit)? {
        for (count, term) in longest(at: index) {
            if case .length(let unit, 1) = term.kind { return (count, unit) }
        }
        return nil
    }

    private func isUnit(at index: Int) -> Bool {
        guard index < tokens.count else { return false }
        return unit(at: index) != nil || count(.quarterHour, at: index) != nil || isMonth(at: index)
    }

    private func isMonth(at index: Int) -> Bool {
        index < tokens.count && !lexicon.months.matches(at: index, in: tokens).isEmpty
    }

    /// Whether the "an hour" at `index` is a speed's or a wage's: "60 miles an
    /// hour", and not "at 5 for an hour".
    private func isRate(_ index: Int) -> Bool {
        (1...2).contains { back in
            guard index >= back, back == 1 || longest(at: index - 1).isEmpty || isUnit(at: index - 1) else { return false }
            return switch tokens[index - back].kind {
            case .number, .pair: true
            default: false
            }
        }
    }

    /// Whether how many times comes after a length that ends at `end`: "一天三次"
    /// and "1時間に1回" are how often, and nothing that long.
    private func isHowOften(_ end: Int) -> Bool {
        let next = lexicon.isLink(end, in: tokens) ? end + 1 : end
        return number(at: next).flatMap { count(.times, at: $0.end) } != nil
    }

    /// The first number of "2 or 3 days" and "two to three days", where `index`
    /// is at the second.
    private func numberJoined(before index: Int) -> Number? {
        guard index > 0 else { return nil }
        // The hyphen of "2-3 days" is no token.
        let isHyphen = dash(at: index) == 0
        let end = isHyphen ? index : index - 1
        guard isHyphen || isJoint(at: end) else { return nil }
        return (1...3).lazy.reversed().compactMap { back in
            end >= back ? number(at: end - back) : nil
        }.first { $0.end == end && !$0.isColon }
    }

    /// The second number of "a day or two", which has no unit of its own.
    private func numberJoined(after index: Int) -> Number? {
        guard index < tokens.count, let or = count(.or, at: index), let number = number(at: index + or), !number.isColon,
              !isUnit(at: number.end), clock(at: index + or, before: Before())?.hasClock != true
        else { return nil }
        return number
    }

    private func isJoint(at index: Int) -> Bool {
        dash(at: index) == 1 || [AskHourWord.to, .or, .and].contains { count($0, at: index) == 1 }
    }

    // MARK: Words and numbers

    /// The longest phrases at `index`. One of `lexicon.parts` that is longer
    /// hides them: "after noon" isn't said in Arabic's "بعد الظهر", the afternoon.
    private func longest(at index: Int) -> [(count: Int, value: AskHourTerm)] {
        guard hourMatches.indices.contains(index), let count = hourMatches[index].first?.count,
              count >= partMatches[index].first?.count ?? 0
        else { return [] }
        return hourMatches[index].filter { $0.count == count }
    }

    /// How many tokens `word` takes at `index`; nil when it isn't there.
    private func count(_ word: AskHourWord, at index: Int) -> Int? {
        longest(at: index).first { $0.value.kind == .word(word) }?.count
    }

    /// The words at `index` that say how a time is meant.
    private func frame(at index: Int) -> (count: Int, words: Set<AskHourWord>)? {
        let longest = longest(at: index)
        let words = Set(longest.compactMap { match -> AskHourWord? in
            guard case .word(let word) = match.value.kind else { return nil }
            return [.from, .between, .after, .until].contains(word) ? word : nil
        })
        guard let count = longest.first?.count, !words.isEmpty else { return nil }
        return (count, words)
    }

    private func part(at index: Int) -> (count: Int, term: AskPartTerm)? {
        guard partMatches.indices.contains(index), let (count, term) = partMatches[index].first, term.part != nil,
              count >= hourMatches[index].first?.count ?? 0
        else { return nil }
        return (count, term)
    }

    private func halfOfDay(at index: Int) -> (count: Int, half: AskHourWord)? {
        if let am = count(.am, at: index) {
            let next = index + am
            let isOn = lexicon.language.amIsOn && next < tokens.count && tokens[next].word != nil && hourMatches[next].isEmpty
            return isOn ? nil : (am, .am)
        }
        return count(.pm, at: index).map { ($0, .pm) }
    }

    private func leadingHalf(at index: Int) -> (count: Int, half: AskHourWord)? {
        for (count, term) in longest(at: index) {
            if case .leadingHalf(let half) = term.kind { return (count, half) }
        }
        return nil
    }

    /// Past the days named at `index`, so that a part of the day and its hour
    /// are found on either side: "at 9 tomorrow evening".
    private func afterDays(_ index: Int) -> Int {
        var index = index
        while index < tokens.count {
            if dayCounts[index] > 0, count(.at, at: index) == nil, frame(at: index) == nil, number(at: index) == nil {
                index += dayCounts[index]
            } else if case .mark(",") = tokens[index].kind, count(.at, at: index + 1) != nil {
                index += 1
            } else {
                break
            }
        }
        return index
    }

    private func isAfterAt(_ index: Int) -> Bool {
        (1...4).contains { index >= $0 && count(.at, at: index - $0) == $0 }
    }

    /// Whether a word an hour follows is right before `index`: "at", "until".
    private func isAfterClockWord(_ index: Int) -> Bool {
        isAfterAt(index) || (1...4).contains { back in
            index >= back && (frame(at: index - back)?.count == back || count(.to, at: index - back) == back)
        }
    }

    private func isLargeNumber(at index: Int) -> Bool {
        longest(at: index).contains { $0.value.kind == .largeNumber }
    }

    /// How many tokens the dash at `index` takes: none for a hyphen between a
    /// time and a word, as in "9am-noon".
    private func dash(at index: Int) -> Int? {
        guard index < tokens.count else { return nil }
        if case .mark(let mark) = tokens[index].kind { return AskTimeText.dashes.contains(mark) ? 1 : nil }
        return tokens[index].gap == .hyphen ? 0 : nil
    }

    private struct Number {
        var value: Int
        var digits = 1
        /// The second number of a pair: minutes, or a decimal's fraction.
        var minute: Int?
        var fractionDigits = 0
        var isColon = false
        var isDotted = false
        var isSpelled = false
        var isArticle = false
        var end: Int
    }

    /// Every number there is, in digits or in words, whatever it counts.
    func numbers() -> Set<Double> {
        Set(tokens.indices.compactMap { number(at: $0) }.map { number in
            guard number.isDotted || number.fractionDigits > 0, !number.isColon, let fraction = number.minute else { return Double(number.value) }
            return Double("\(number.value).\(String(repeating: "0", count: max(0, number.fractionDigits - String(fraction).count)))\(fraction)") ?? Double(number.value)
        })
    }

    private func number(at index: Int, isAfterOffset: Bool = false) -> Number? {
        guard index < tokens.count, !dates.contains(where: { $0.contains(index) }) else { return nil }
        switch tokens[index].kind {
        case .number(let value, let digits):
            return Number(value: value, digits: digits, end: index + 1)
        case .pair(let value, let digits, let mark, let minute, let minuteDigits):
            guard mark != ":" || minuteDigits == 2, mark != "/" else { return nil }
            return Number(
                value: value, digits: digits, minute: minute, fractionDigits: minuteDigits,
                isColon: mark == ":", isDotted: mark == ".", end: index + 1
            )
        case .otherNumber, .date, .mark: return nil
        case .word: break
        }
        for (count, term) in hourMatches[index] {
            switch term.kind {
            // Vietnamese's "không" is zero, and not.
            case .number(0) where self.count(.not, at: index) == count && self.count(.clock, at: index + count) == nil: return nil
            case .number(let value): return Number(value: value, isSpelled: true, end: index + count)
            case .offsetNumber(let value) where isAfterOffset: return Number(value: value, isSpelled: true, end: index + count)
            default: continue
            }
        }
        if let one = count(.one, at: index) { return Number(value: 1, isSpelled: true, isArticle: true, end: index + one) }
        return nil
    }

    /// Whether the number between `start` and `end` stands by itself, and isn't
    /// in "iPhone18", "$9", "9th" or "9%".
    private func isApart(_ start: Int, _ end: Int) -> Bool {
        if start > 0, tokens[start].gap == .none {
            switch tokens[start - 1].kind {
            case .mark(let mark):
                if !AskTimeText.dashes.contains(mark), !Self.openers.contains(mark) { return false }
            case .word(let word, _):
                if let last = word.last, !AskScripts.writesWordsWithoutSpaces(last), hourMatches[start - 1].isEmpty { return false }
            case .number, .pair, .otherNumber, .date: break
            }
        }
        guard end < tokens.count else { return true }
        switch tokens[end].kind {
        case .mark(let mark):
            return !(mark.isCurrencySymbol || ["%", "٪", "°", "‰", "+", "×", "*", "=", "/"].contains(mark))
        case .word(let word, _):
            guard tokens[end].gap == .none, let first = word.first, !AskScripts.writesWordsWithoutSpaces(first) else { return true }
            return !(hourMatches[end].isEmpty && partMatches[end].isEmpty)
        case .number, .pair, .otherNumber, .date: return true
        }
    }

    private static let openers: Set<Character> = ["(", "[", "/", ",", ";", ":", "\"", "“", "„", "«", "「", "『", "（", "、", "。", "@", "،", "!", "?"]
}
