#if os(iOS) || os(macOS) || os(visionOS)

import AskActions
import AskCore
import SwiftUI

/// The system's control for one value an action needs. It shows what the form
/// has for it, so what is on screen is what goes on the card.
struct AskNeedControl: View {
    let form: AskActionForm
    let need: AskAnyNeed
    /// What the value is asked with, which names the control.
    let question: String

    @Environment(\.timeZone) private var timeZone

    var body: some View {
        switch form.kind(of: need) {
        case .thing, .things:
            things
        case .onOff:
            // Named by the action where the app asks nothing of its own: a
            // switch called "On or off?" says nothing of what it switches.
            Toggle(need.question ?? form.action.title, isOn: Binding { value == .flag(true) } set: { choose(.flag($0)) })
        case .choice(let choices):
            choice(of: choices)
        case .choices(let choices):
            several(of: choices)
        case .number(let range, let isWhole):
            if Self.isStepped(range, isWhole: isWhole) {
                stepper(range)
            } else {
                AskNumberField(question: question, isOptional: need.isOptional, range: range, value: value, onChange: choose)
            }
        case .length(let range):
            AskLengthPicker(range: range, length: length ?? AskLengthUnit.opensOn(range), question: question) { choose(.length($0)) }
        case .lengthChoice(let choices):
            Picker(question, selection: Binding { length } set: { choose($0.map(AskActionValue.length)) }) {
                if need.isOptional || length == nil { unchosen.tag(Duration?.none) }
                ForEach(choices, id: \.self) { Text(AskLengthUnit.words($0)).tag(Duration?.some($0)) }
            }
        case .day:
            DatePicker(question, selection: day, displayedComponents: .date)
        case .time:
            AskTimePicker(title: question, time: value?.text.flatMap(AskClockTime.init) ?? .nextHour) { choose(.text($0.description)) }
        case .hours:
            hours
        case .text(let limit):
            AskTextField(question: question, isOptional: need.isOptional, limit: limit, isOneLine: need.isOneLine || limit <= 80, text: value?.text ?? "") { text in
                choose(text.allSatisfy(\.isWhitespace) ? nil : .text(text))
            }
        }
    }

    private var value: AskActionValue? { form.values[need.name] }

    private var length: Duration? { value?.number.map(Duration.seconds) }

    /// What stands where nothing is chosen: that nothing will do, or that
    /// something is to be.
    private var unchosen: Text { Text(need.isOptional ? AskActionLines.none : AskActionLines.choose) }

    private func choose(_ value: AskActionValue?) { form.choose(value, for: need.name) }

    // MARK: - A thing, or several

    private var things: some View {
        NavigationLink(value: AskActionPage.things(need.name, of: form, leadsOn: false)) {
            if let chosen = form.things[need.name], !chosen.isEmpty {
                Text(chosen.map(\.title), format: .list(type: .and))
            } else {
                unchosen.foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - One of a few

    /// Whether so many choices go in a menu, where a few are all in view.
    static func isMenu(_ choices: [AskChoice]) -> Bool { choices.count > 7 }

    @ViewBuilder
    private func choice(of choices: [AskChoice]) -> some View {
        let picker = Picker(question, selection: Binding { value?.text } set: { choose($0.map(AskActionValue.text)) }) {
            if need.isOptional || Self.isMenu(choices) && value == nil { unchosen.tag(String?.none) }
            ForEach(choices) { Text($0.title).tag(String?.some($0.id)) }
        }
        if Self.isMenu(choices) {
            picker
        } else {
            picker.pickerStyle(.inline).labelsHidden()
        }
    }

    /// Each as a row with a checkmark: no system picker takes several from a
    /// list in a form.
    private func several(of choices: [AskChoice]) -> some View {
        let chosen = form.chosenIDs(for: need)
        return ForEach(choices) { choice in
            AskChoiceRow(title: choice.title, line: nil, isChosen: chosen.contains(choice.id)) {
                form.toggle(choice, of: choices, for: need)
            }
        }
    }

    // MARK: - A number

    /// Whether a number is stepped to, where a long way to one is typed.
    nonisolated static func isStepped(_ range: ClosedRange<Double>, isWhole: Bool) -> Bool {
        isWhole && range.upperBound - range.lowerBound <= 30
    }

    /// None until the reader has stepped to one, and back to none from the
    /// lowest where none will do. A way with no step left is dimmed.
    private func stepper(_ range: ClosedRange<Double>) -> some View {
        let number = value?.number
        let toNone: (() -> Void)? = number != nil && need.isOptional ? { choose(nil) } : nil
        return Stepper(
            label: {
                LabeledContent(question) {
                    if let number { Text(number, format: .number).monospacedDigit() } else { unchosen }
                }
            },
            onIncrement: Self.next(after: number, up: true, in: range).map { next in { choose(.number(next)) } },
            onDecrement: Self.next(after: number, up: false, in: range).map { next in { choose(.number(next)) } } ?? toNone
        )
    }

    /// The number a step up or down from `number` leads to, or nil where there
    /// is none. From none it is up to the lowest.
    nonisolated static func next(after number: Double?, up: Bool, in range: ClosedRange<Double>) -> Double? {
        guard let number else { return up ? range.lowerBound : nil }
        let next = up ? number + 1 : number - 1
        return range.contains(next) ? next : nil
    }

    // MARK: - A day, and hours

    /// The day as the picker has one, a moment of it where the reader is: the
    /// picker marks today, which in another zone can be another day.
    private var day: Binding<Date> {
        Binding {
            (value?.text.flatMap(AskDay.init) ?? AskDay(.now, in: timeZone)).start(in: timeZone) ?? .now
        } set: {
            choose(.text(AskDay($0, in: timeZone).description))
        }
    }

    @ViewBuilder private var hours: some View {
        let hours = value?.text.flatMap(AskHours.init) ?? AskHours(from: .nextHour, until: .nextHour)
        AskTimePicker(title: AskActionLines.from, time: hours.from) { choose(.text(AskHours(from: $0, until: hours.until).description)) }
        AskTimePicker(title: AskActionLines.until, time: hours.until) { choose(.text(AskHours(from: hours.from, until: $0).description)) }
    }
}

/// A time of day, in a zone with no summer time, whose every minute there is.
private struct AskTimePicker: View {
    let title: String
    let time: AskClockTime
    let onChange: (AskClockTime) -> Void

    var body: some View {
        DatePicker(
            title,
            selection: Binding {
                Date(timeIntervalSinceReferenceDate: Double(time.minutes) * 60)
            } set: {
                onChange(AskClockTime(minutes: Int($0.timeIntervalSinceReferenceDate / 60)))
            },
            displayedComponents: .hourAndMinute
        )
        .environment(\.timeZone, .gmt)
    }
}

/// A length of time as a number and its unit.
private struct AskLengthPicker: View {
    let range: ClosedRange<Duration>
    let length: Duration
    let question: String
    let onChange: (Duration) -> Void

    /// The unit chosen, kept apart from the length: 60 minutes are an hour, and
    /// the picker stays on minutes where the reader put it.
    @State private var chosenUnit: AskLengthUnit?

    var body: some View {
        let unit = chosenUnit ?? AskLengthUnit.of(length, in: range)
        let amount = unit.amount(of: length)
        HStack(spacing: 0) {
            Picker(question, selection: Binding { amount } set: { onChange(unit.length($0)) }) {
                ForEach(unit.listed(in: range, with: amount), id: \.self) { Text($0, format: .number).tag($0) }
            }
            let units = AskLengthUnit.offered(in: range, with: length)
            if units.count > 1 {
                Picker(question, selection: Binding { unit } set: { choose($0, amount: amount) }) {
                    ForEach(units) { Text($0.name(amount)).tag($0) }
                }
            } else {
                Text(unit.name(amount))
            }
        }
        .labelsHidden()
        #if !os(macOS)
        .pickerStyle(.wheel)
        #endif
    }

    /// The same number of another unit, or the nearest there is of it.
    private func choose(_ unit: AskLengthUnit, amount: Int) {
        guard let amounts = unit.amounts(in: range) else { return }
        chosenUnit = unit
        onChange(unit.length(min(max(amount, amounts.lowerBound), amounts.upperBound)))
    }
}

/// A number to type, read as the reader's language writes one.
private struct AskNumberField: View {
    let question: String
    let isOptional: Bool
    let range: ClosedRange<Double>
    let value: AskActionValue?
    let onChange: (AskActionValue?) -> Void

    @State private var text = ""

    var body: some View {
        TextField(text: $text, prompt: AskActionLines.prompt(isOptional: isOptional)) { Text(question) }
            .labelsHidden()
            .accessibilityLabel(question)
            #if !os(macOS)
            // The pad of digits has no minus.
            .keyboardType(range.lowerBound < 0 ? .numbersAndPunctuation : .decimalPad)
            #endif
            .onChange(of: value, initial: true) { _, value in
                // What was typed here stays as it was typed.
                guard value != AskNumberText.value(of: text) else { return }
                text = value?.number.map(AskNumberText.text) ?? ""
            }
            .onChange(of: text) {
                let read = AskNumberText.value(of: text)
                if read != value { onChange(read) }
            }
    }
}

/// A number as the reader's language writes it, and read back the same: a form
/// that rounded what it opens on would offer that as a change.
nonisolated enum AskNumberText {
    static func text(_ number: Double) -> String { number.formatted(.number.grouping(.never).precision(.significantDigits(1...17))) }

    /// What a form keeps of `text`: nothing of a blank, and what is no number as
    /// it was typed, which the need doesn't take. Kept as nothing, it would clear
    /// what the reader meant to change.
    static func value(of text: String) -> AskActionValue? {
        if text.allSatisfy(\.isWhitespace) { return nil }
        return number(in: text).map(AskActionValue.number) ?? .text(text)
    }

    static func number(in text: String) -> Double? { try? Double(text, format: .number) }
}

/// Text to type, held to the length the action takes.
private struct AskTextField: View {
    let question: String
    let isOptional: Bool
    let limit: Int
    /// A line for a name, whose Return ends the typing, or as many as it takes
    /// for a note, whose Return starts another.
    let isOneLine: Bool
    let text: String
    let onChange: (String) -> Void

    @State private var typed = ""

    var body: some View {
        // The question stands over the field, so it isn't said again in it.
        TextField(text: $typed, prompt: AskActionLines.prompt(isOptional: isOptional), axis: isOneLine ? .horizontal : .vertical) { Text(question) }
            .labelsHidden()
            .accessibilityLabel(question)
            .onChange(of: text, initial: true) { _, text in
                // Blank is nothing in the form, and is what was typed here.
                if typed != text, !(text.isEmpty && typed.allSatisfy(\.isWhitespace)) { typed = text }
            }
            .onChange(of: typed) {
                if typed.count > limit { typed = String(typed.prefix(limit)) }
                if typed != text { onChange(typed) }
            }
    }
}

#endif
