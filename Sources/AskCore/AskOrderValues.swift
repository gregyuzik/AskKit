#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import FoundationModels
import Synchronization

/// One of the values an order can be settled with, as the reader is offered it.
nonisolated struct AskOrderChoice: Sendable, Equatable {
    let title: String
    /// Nil where all it says is which action the order is for.
    let value: AskActionValue?
    /// The id of the action it is for, where that was asked.
    var action: String?
}

/// The generation that fills in what an order's action needs beside the thing
/// it is about: that action's needs and nothing else, so the model has no other
/// field to fill by mistake.
nonisolated struct AskValueForm: Sendable {
    let action: AskAnyAction
    let needs: [AskAnyNeed]

    /// The most tokens the form may take.
    static let maximumTokens = 200

    /// Every field can be left out, a required one too: what the reader didn't
    /// say is asked of them, and a field that has to be filled is filled with
    /// something.
    func form() throws -> AskForm {
        let root = DynamicGenerationSchema(name: "Values", properties: needs.map { need in
            .init(name: need.name, description: AskPickWords.guide(for: need), schema: Self.schema(for: need), isOptional: true)
        })
        return AskForm(
            instructions: AskPickWords.valueInstructions(for: action), schema: try GenerationSchema(root: root, dependencies: []),
            maximumTokens: Self.maximumTokens
        )
    }

    private static func schema(for need: AskAnyNeed) -> DynamicGenerationSchema {
        switch need.kind {
        case .onOff: DynamicGenerationSchema(name: need.name, anyOf: ["on", "off"])
        case .choice(let choices): DynamicGenerationSchema(name: need.name, anyOf: choices.map(\.id))
        case .choices(let choices):
            DynamicGenerationSchema(
                arrayOf: DynamicGenerationSchema(name: need.name, anyOf: choices.map(\.id)), maximumElements: choices.count
            )
        // The range isn't the model's to keep to: held to it, one writes the
        // nearest number it may for a number out of it.
        case .number(_, isWhole: true): DynamicGenerationSchema(type: Int.self)
        case .number: DynamicGenerationSchema(type: Double.self)
        case .things(_, let limit): DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: String.self), maximumElements: limit)
        // Days, times and lengths among them: a model copies words well and
        // turns them into numbers badly (`AskTimeWords`).
        default: DynamicGenerationSchema(type: String.self)
        }
    }
}

/// Reads an action's values: from a form the model filled in, or from the
/// reader's words alone.
nonisolated struct AskValueReader: Sendable {
    /// What came of reading one.
    enum Reading: Sendable, Equatable {
        case value(AskActionValue)
        case notSaid
        /// Something was said that leaves more than one reading, or none that
        /// fits: the readings to choose from, if there are any.
        case unclear([AskOrderChoice])
    }

    let words: AskTimeWords
    let now: Date
    /// What the reader said, all of it.
    let said: String
    /// The name of the value they were just asked for.
    let asked: String?

    init(locale: Locale?, now: Date, said: String, asked: String? = nil) {
        self.asked = asked
        var calendar = Calendar.current
        if let locale { calendar.locale = locale }
        words = Self.words(for: calendar)
        self.now = now
        self.said = said
    }

    /// The words of each calendar read by so far, which is one for most readers:
    /// their lists take longer to make than a request takes to read, and an order
    /// is read several times.
    private static let made = Mutex<[Calendar: AskTimeWords]>([:])

    private static func words(for calendar: Calendar) -> AskTimeWords {
        if let words = made.withLock({ $0[calendar] }) { return words }
        let words = AskTimeWords(calendar: calendar)
        made.withLock { $0[calendar] = words }
        return words
    }

    /// `need`'s value in a form. Things aren't read here: their names are for
    /// the app to find.
    func value(of need: AskAnyNeed, in form: GeneratedContent) -> Reading {
        switch need.kind {
        case .onOff:
            guard let text = text(of: need, in: form) else { return .notSaid }
            return .value(.flag(text == "on"))
        case .choice(let choices):
            guard let id = text(of: need, in: form), choices.contains(where: { $0.id == id }) else { return .notSaid }
            return .value(.text(id))
        case .choices(let choices):
            // In the list's own order, each once, as the need keeps them.
            let named = (try? form.value([String].self, forProperty: need.name)) ?? []
            let ids = choices.map(\.id).filter(named.contains)
            return ids.isEmpty ? .notSaid : .value(.list(ids))
        case .number(let range, let isWhole):
            guard let number = try? form.value(Double.self, forProperty: need.name) else { return .notSaid }
            // A field for a number is filled in with one, whether or not they
            // gave any. Asked for it, "top marks" is one too.
            guard need.name == asked || words.numbers(in: said).contains(number.magnitude) else { return .notSaid }
            guard range.contains(number), !isWhole || number == number.rounded() else { return .unclear(Self.choices(for: need)) }
            return .value(.number(number))
        case .text(let limit):
            // Held to the reader's own words: a name nobody said is made up.
            guard let text = text(of: need, in: form), AskMatching.says(text, in: said) else { return .notSaid }
            return text.count <= limit ? .value(.text(text)) : .unclear([])
        default:
            guard let text = text(of: need, in: form) else { return .notSaid }
            // One that isn't the reader's own words, as "Saturday" for
            // "Samstag", says only that there is something to read.
            return value(of: need, in: AskMatching.says(text, in: said) ? text : said)
        }
    }

    /// `need`'s value in `text`, for a kind code can read: a day, a time, the
    /// hours, a length.
    func value(of need: AskAnyNeed, in text: String) -> Reading {
        guard let choices = readings(of: need, in: text) else { return .notSaid }
        if choices.count == 1, let value = choices[0].value { return .value(value) }
        if choices.isEmpty, case .lengthChoice = need.kind { return .unclear(Self.choices(for: need)) }
        return .unclear(choices)
    }

    /// The one value of `need` that all of `text` can say, for the same kinds, or
    /// nil where it says nothing of it or leaves anything open.
    func onlyValue(of need: AskAnyNeed, in text: String) -> AskActionValue? {
        let isSaid = switch need.kind {
        case .day: words.date(in: text, now: now).isSaid
        case .time, .hours: words.hours(in: text).isSaid
        case .length, .lengthChoice: words.duration(in: text, now: now).isSaid
        default: false
        }
        guard isSaid, case .value(let value) = value(of: need, in: text) else { return nil }
        return value
    }

    /// The length `text` is where nothing but one is meant and it is just what
    /// the system writes for it, though the words can mean something else: "3日"
    /// is three days, and the third of a month. Nil for any other kind.
    func writtenLength(of need: AskAnyNeed, in text: String) -> AskActionValue? {
        guard need.isLength else { return nil }
        let written = words.duration(in: text, now: now).readings.filter {
            AskPlainTitle.of(Self.shown($0, in: words.calendar.locale ?? .current)) == AskPlainTitle.of(text)
        }
        guard written.count == 1, need.takes(.length(written[0])) else { return nil }
        return .length(written[0])
    }

    /// What `text` can say of `need`, for the same kinds, each as a reader is
    /// shown it; or nil where it says nothing of it. A day is the one they said,
    /// with its year, where `text` has less of it.
    func readings(of need: AskAnyNeed, in text: String) -> [AskOrderChoice]? {
        switch need.kind {
        case .day: readings(words.date(in: text, of: said, now: now)) { days(in: $0) }
        case .time: readings(words.hours(in: text)) { if case .at(let time) = $0 { [choice(time)] } else { [] } }
        case .hours: readings(words.hours(in: text)) { if case .span(let from, let until) = $0 { [choice(from, until)] } else { [] } }
        case .length(let range): readings(words.duration(in: text, now: now)) { range.contains($0) ? [Self.choice($0)] : [] }
        case .lengthChoice(let choices): readings(words.duration(in: text, now: now)) { choices.contains($0) ? [Self.choice($0)] : [] }
        default: nil
        }
    }

    /// The names of the things a form holds for `need`.
    func names(of need: AskAnyNeed, in form: GeneratedContent) -> [String] {
        let names = if case .things = need.kind { try? form.value([String].self, forProperty: need.name) } else { text(of: need, in: form).map { [$0] } }
        return (names ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// What to choose from where nothing was said, for a kind that is a short
    /// list.
    static func choices(for need: AskAnyNeed) -> [AskOrderChoice] {
        switch need.kind {
        case .onOff: [
            AskOrderChoice(title: AskSetting.actionLabel(on: true), value: .flag(true)),
            AskOrderChoice(title: AskSetting.actionLabel(on: false), value: .flag(false))
        ]
        case .choice(let choices): choices.map { AskOrderChoice(title: $0.title, value: .text($0.id)) }
        case .choices(let choices): choices.map { AskOrderChoice(title: $0.title, value: .list([$0.id])) }
        case .lengthChoice(let lengths): lengths.map(choice)
        case .number(let range, isWhole: true) where range.upperBound - range.lowerBound < 5:
            stride(from: range.lowerBound, through: range.upperBound, by: 1).map {
                AskOrderChoice(title: $0.formatted(.number.precision(.fractionLength(0))), value: .number($0))
            }
        default: []
        }
    }

    // MARK: -

    private func text(of need: AskAnyNeed, in form: GeneratedContent) -> String? {
        let text = (try? form.value(String.self, forProperty: need.name))?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }

    /// What `named` can be. Something said that is none of what the need takes,
    /// such as an hour where hours are wanted, is unclear with nothing to choose
    /// from.
    private func readings<Named>(_ named: AskReading<Named>, _ choices: (Named) -> [AskOrderChoice]) -> [AskOrderChoice]? {
        if case .notSaid = named { nil } else { named.readings.flatMap(choices) }
    }

    /// Each day of `interval`, which is two for a weekend.
    private func days(in interval: DateInterval) -> [AskOrderChoice] {
        sequence(first: interval.start) { words.calendar.date(byAdding: .day, value: 1, to: $0) }
            .prefix { $0 < interval.end }
            .map { start in
                AskOrderChoice(
                    title: start.formatted(.dateTime.weekday(.wide).day().month(.wide).year()),
                    value: .text(AskDay(start, in: words.calendar.timeZone).description)
                )
            }
    }

    private func choice(_ time: AskClockTime) -> AskOrderChoice { AskOrderChoice(title: shown(time), value: .text(time.description)) }

    private func choice(_ from: AskClockTime, _ until: AskClockTime) -> AskOrderChoice {
        AskOrderChoice(title: "\(shown(from)) – \(shown(until))", value: .text(AskHours(from: from, until: until).description))
    }

    private static func choice(_ length: Duration) -> AskOrderChoice {
        AskOrderChoice(title: shown(length, in: .current), value: .length(length))
    }

    private static func shown(_ length: Duration, in locale: Locale) -> String {
        length.formatted(.units(allowed: [.weeks, .days, .hours, .minutes, .seconds], width: .wide).locale(locale))
    }

    private func shown(_ time: AskClockTime) -> String {
        let date = words.calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: now) ?? now
        return date.formatted(date: .omitted, time: .shortened)
    }
}

#endif
