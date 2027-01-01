#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation

/// Reads the answer to a value the app asked for (`AskOrderQuestion`), with no
/// model: "2 hours", "for two hours", "on Saturday", "four", "yes", or a choice or
/// one of the app's things by its title.
///
/// **All of the answer is one value of the kind asked for, or a model reads it.**
/// Beside it can be only the small words such a value comes with in the reader's
/// language (`AskAnswerWords`). So a new request in an answer's place, "mute it" or
/// "what's lent?", is never taken for one, and neither is what comes near to one:
/// "in 2 hours", "not Saturday", "2 or 3".
///
/// **That keeps house rule 7.** Code chooses a value among those the question was
/// for, and tells nobody what a request wants: that was settled before it was asked.
/// A text can be any words, so none is read here.
nonisolated struct AskAnswerReader: Sendable {
    let desk: AskOrderDesk
    let question: AskOrderQuestion
    let reply: String
    private let need: AskAnyNeed
    private let order: AskOrder
    private let values: AskValueReader

    /// Nil for a question that isn't for a value.
    init?(desk: AskOrderDesk, question: AskOrderQuestion, reply: String, now: Date = .now) {
        guard case .value(let need, of: let order) = question.subject else { return nil }
        (self.desk, self.question, self.reply, self.need, self.order) = (desk, question, reply, need, order)
        values = AskValueReader(locale: desk.locale, now: now, said: AskMatching.plainPunctuation(reply), asked: need.name)
    }

    // MARK: The whole answer

    /// The value that all of the answer is, as one of the question's choices, or nil
    /// for a model to read it.
    nonisolated(nonsending) func choice() async -> AskOrderChoice? {
        if let choice = question.choice(reply) { return choice }
        let plain = AskPlainTitle.of(reply)
        guard reply.count <= AskTitleReader.longest, !plain.isEmpty, !AskPlainTitle.asks(plain) else { return nil }
        switch need.kind {
        case .text: return nil
        case .thing, .things:
            // By its whole title, which nothing else the app has can be meant by.
            let things = await need.things(for: AskThingWords(reply, in: reply))
            guard things.count == 1, AskPlainTitle.of(things[0].title) == plain else { return nil }
            return AskOrderChoice(title: things[0].title, value: .text(things[0].id))
        // Each there is, and not only those there was room for under the question.
        case .choice, .choices:
            let named = AskValueReader.choices(for: need).filter { AskPlainTitle.of($0.title) == plain }
            return named.count == 1 ? named[0] : nil
        case .onOff: return isOn.map { AskOrderChoice(title: reply, value: .flag($0)) }
        default:
            return value(of: need).map { AskOrderChoice(title: reply, value: $0) }
        }
    }

    private var isOn: Bool? { AskAnswerWords.of(desk.locale ?? .current).isOn(reply) }

    /// The number, length, day, time or hours that all of the answer is, where the
    /// action can take it. A number that can be below zero has its sign.
    private func value(of need: AskAnyNeed) -> AskActionValue? {
        let isNegative = isSigned(need) && values.said.first.map { $0 == "-" || $0 == "−" } == true
        let said = isNegative ? String(values.said.dropFirst()) : values.said
        guard AskTitleReader.isTyped(said), let value = value(of: need, in: said) else { return nil }
        let signed = if isNegative, let number = value.number { AskActionValue.number(-number) } else { value }
        return need.takes(signed) ? signed : nil
    }

    private func isSigned(_ need: AskAnyNeed) -> Bool {
        if case .number(let range, isWhole: _) = need.kind { range.lowerBound < 0 } else { false }
    }

    private func value(of need: AskAnyNeed, in said: String) -> AskActionValue? {
        let words = values.words
        switch need.kind {
        case .number: return words.onlyNumber(in: said).map(AskActionValue.number)
        case .length, .lengthChoice: return words.onlyLength(in: said, now: values.now).map(AskActionValue.length)
        case .day where words.isDay(said), .time where words.isHours(said), .hours where words.isHours(said):
            return values.onlyValue(of: need, in: said)
        default: return nil
        }
    }

    // MARK: A card made of it

    /// Whether `card`, which the chat's own model offered after this answer, can be
    /// for what was asked: the value asked for has to be one the answer says, and
    /// what was known already is as it was, or said anew. A card for anything but
    /// the action asked about is the chat's own business.
    nonisolated(nonsending) func allows(_ card: AskProposal) async -> Bool {
        guard let request = request(of: card), request.action == order.action.id else { return true }
        for need in order.action.needs {
            let value = request.values[need.name]
            guard need.name == self.need.name || order.values[need.name].map({ $0 != value }) == true else { continue }
            guard let value, await isSaid(value, of: need) else { return false }
        }
        return true
    }

    private func request(of card: AskProposal) -> AskActionRequest? {
        card.payload(as: AskActionRequest.self) ?? card.payload(as: AskSettingRequest.self)?.actionRequest
    }

    /// Whether the answer says `value` of `need`, beside whatever else it says.
    private nonisolated(nonsending) func isSaid(_ value: AskActionValue, of need: AskAnyNeed) async -> Bool {
        func isNamed(_ choices: [AskChoice], _ ids: [String]) -> Bool {
            !ids.isEmpty && ids.allSatisfy { id in choices.contains { $0.id == id && AskMatching.isNamed($0.title, in: reply) } }
        }
        let ids = switch value {
        case .text(let id): [id]
        case .list(let ids): ids
        default: [String]()
        }
        switch need.kind {
        case .thing, .things:
            let named = await need.things(for: AskThingWords("", in: reply)).map(\.id)
            return !ids.isEmpty && ids.allSatisfy(named.contains)
        case .choice(let choices), .choices(let choices): return isNamed(choices, ids)
        // A way is said in so many forms that only the plainest are sure.
        case .onOff: return isOn.map { .flag($0) == value } ?? false
        case .text: return if case .text(let text) = value { AskMatching.says(text, in: reply) } else { false }
        // "Minus" is a word of each language, so where one can be below zero only an
        // answer that is the number and no more is sure.
        case .number where isSigned(need): return self.value(of: need) == value
        case .number: return if case .number(let number) = value { values.words.numbers(in: values.said).contains(number) } else { false }
        default: return self.value(of: need) == value || values.readings(of: need, in: values.said)?.contains { $0.value == value } == true
        }
    }
}

/// Ends a generation whose card had a value the answer to the app's question doesn't
/// say (`AskAnswerReader.allows(_:)`): the turn asks the question once more.
nonisolated struct AskValueUnsaid: Error {}

#endif
