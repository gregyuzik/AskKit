#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation

/// Which of the actions that share a name an order is for
/// (`AskAction.known(as:)`).
///
/// The model has read the order and chosen the name by then. What is left to
/// tell is which kind of thing was named and whether a time was said, and code
/// tells both from the reader's words without a list of any (house rule 7):
/// the app's lookups find the thing, and `AskTimeWords` the time.
nonisolated extension AskOrderDesk {
    /// Takes an order for one of several actions to the one it is for, or asks
    /// which. `orders` is the order as it would be for each.
    ///
    /// - Parameters:
    ///   - asked: that question and what they answered, where it was asked.
    ///   - thing: what the answer names, or empty.
    nonisolated(nonsending) func tell(
        _ orders: [AskOrder], asked: (question: AskOrderQuestion, reply: String)? = nil, naming thing: String = ""
    ) async throws -> AskOrderStep {
        let orders = orders.map { order in
            var order = order
            if !thing.isEmpty { order.thing = thing }
            return order
        }
        guard let name = orders.first?.thing, let request = orders.first?.request else { return .cannot(AskOrderLines.cannot([])) }
        let all = [request, asked?.reply].compactMap(\.self).joined(separator: "\n")
        // A name is looked for where it was said. With none, in all of it.
        let said = name.isEmpty ? all : thing.isEmpty ? request : asked?.reply ?? request
        let isWritten = AskMatching.says(name, in: said)

        var named: [Named] = []
        for order in orders { named.append(Named(order, things: await order.action.subject?.things(for: AskThingWords(name, in: said)) ?? [], in: said)) }
        var left = Self.fitting(named, reader(of: Self.leavingOut(named.flatMap(\.things).map(\.title), called: name, of: all, in: said)))
        if named.allSatisfy(\.things.isEmpty), let isForNothing = try await isForNothingNamed(left.map(\.order), called: name, asked: asked),
           // A name the pick made up says nothing against it: it stays a choice.
           isForNothing || isWritten || name.isEmpty {
            left = left.filter { $0.order.action.isForNothingNamed == isForNothing }
        }
        if left.count > 1 {
            // One its action refuses now is nothing to choose where another can be done.
            var able: [Named] = []
            for named in left where await refusal(of: named.order, about: named.things) == nil { able.append(named) }
            if !able.isEmpty { left = able }
        }
        if left.count == 1 {
            var order = left[0].order
            return try await start(&order, in: said, asked: asked)
        }
        // Asked again, and what they answered the first time still counts.
        return await which(left, of: all, isWritten: isWritten)
    }

    /// Those of `orders`, the order as it would be for each action of one name,
    /// that the thing and the time in the request leave.
    nonisolated(nonsending) func fitting(_ orders: [AskOrder]) async -> [AskOrder] {
        guard let first = orders.first else { return [] }
        var named: [Named] = []
        for order in orders {
            named.append(Named(order, things: await order.action.subject?.things(for: AskThingWords(first.thing, in: first.request)) ?? [], in: first.request))
        }
        return Self.fitting(named, reader(of: Self.leavingOut(named.flatMap(\.things).map(\.title), called: first.thing, of: first.request, in: first.request))).map(\.order)
    }

    /// `all` they said, less the name of its things, by their `titles`, which can
    /// have a time in it: "24 Hours". A title is what is left out where the name
    /// holds more than that, as in "Slack for an hour".
    static func leavingOut(_ titles: [String], called name: String, of all: String, in said: String) -> String {
        let titles = titles.filter { AskMatching.isNamed($0, in: name.isEmpty ? said : name) }
        return (titles.isEmpty ? [name] : titles).filter { !$0.isEmpty }.reduce(all) { text, title in
            text.replacingOccurrences(of: title, with: " ", options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive])
        }
    }

    /// An order for one of the actions, with the things its lookup has by the
    /// name the reader used.
    private struct Named {
        let order: AskOrder
        let things: [AskThing]
        /// How well the best of `things` fits that name: how much of it the
        /// title accounts for, and then how little else the title has. Nil where
        /// it can't be told, as for one the app finds by a nickname.
        let fit: (Int, Int)?

        init(_ order: AskOrder, things: [AskThing], in said: String) {
            self.order = order
            self.things = things
            let fits = things.map { Self.fit(of: $0.title, named: order.thing, in: said) }
            fit = fits.contains { $0 == nil } ? nil : fits.compactMap(\.self).max { $0 < $1 }
        }

        private static func fit(of title: String, named name: String, in said: String) -> (Int, Int)? {
            func length(_ text: String) -> Int { text.count { $0.isLetter || $0.isNumber } }
            let words = AskMatching.words(of: name)
            if AskMatching.isTitle(title, named: name) || !words.isEmpty && words.allSatisfy({ AskMatching.opensAWord($0, of: title) }) {
                return (length(name), length(name) - length(title))
            }
            return [name, said].contains { AskMatching.isNamed(title, in: $0) } ? (length(title), 0) : nil
        }
    }

    /// Those the order can be for, by its thing and then by its time.
    ///
    /// The thing's lookup has it for some, and the name that fits best counts:
    /// "GitHub Actions" is a part's before it is GitHub's.
    private static func fitting(_ named: [Named], _ reader: AskValueReader) -> [Named] {
        let found = named.filter { !$0.things.isEmpty }
        let best = found.compactMap(\.fit).max { $0 < $1 }
        return timed(reader, among: found.isEmpty ? named : found.filter { named in
            guard let best, let fit = named.fit else { return true }
            return fit == best
        })
    }

    /// Those that take a time that was said, or with none said those that can do
    /// without one, and the one for when nothing is named, which can ask for it.
    /// Where none is left, it is all of them.
    private static func timed(_ reader: AskValueReader, among named: [Named]) -> [Named] {
        let hasLength = reader.words.duration(in: reader.said, now: reader.now) != .notSaid
        let hasHours = reader.words.hours(in: reader.said) != .notSaid
        let taking = named.filter { hasLength && !$0.order.action.lengths.isEmpty || hasHours && !$0.order.action.hours.isEmpty }
        guard taking.isEmpty else { return taking }
        let without = named.filter { $0.order.action.isForNothingNamed || ($0.order.action.lengths + $0.order.action.hours).allSatisfy(\.isOptional) }
        return without.isEmpty ? named : without
    }

    /// Whether an order that nothing was found for is for the action the app
    /// keeps for that (`AskAction.known(as:whenNothingIsNamed:)`), or nil where
    /// it has none among `left`, or it can't be told.
    ///
    /// The pick seldom leaves the thing out: it writes "all services" for "stop
    /// watching everything", as it writes "Ulysses" for a service nobody has.
    /// Which of the two it is, is for the model to say (house rule 7), beside
    /// nothing but these actions. "It", where the thread was on something, is
    /// told in the same way. That takes a generation, for such an order alone.
    nonisolated(nonsending) func isForNothingNamed(
        _ left: [AskOrder], called name: String, asked: (question: AskOrderQuestion, reply: String)? = nil
    ) async throws -> Bool? {
        let actions = left.map(\.action)
        guard actions.contains(where: \.isForNothingNamed) else { return nil }
        var hasOther = false
        for order in left where !order.action.isForNothingNamed {
            guard let need = order.action.subject, name.isEmpty else {
                hasOther = true
                continue
            }
            if await !thingsInTheThread(for: need, in: order).isEmpty { hasOther = true }
        }
        guard hasOther, let request = left.first?.request else { return true }
        do {
            let form = try AskForm(choosing: actions.map(\.id), by: AskPickWords.scopeInstructions(for: actions), locale: locale)
            let id = try AskForm.chosen(in: try await filler.fill(
                form, for: AskPickWords.valuePrompt(request, asked: asked?.question.text, answer: asked?.reply), deadline: deadline
            ))
            return actions.contains { $0.id == id && $0.isForNothingNamed }
        } catch {
            try Task.checkCancellation()
            log.routing("whether an order is for one thing or for all couldn't be told: \(AskTriage.tag(for: error))")
            return nil
        }
    }

    /// Asks which of `named` the order is for, by all they `said`: by its thing
    /// where each is for another one, and by the action otherwise.
    private nonisolated(nonsending) func which(_ named: [Named], of said: String, isWritten: Bool) async -> AskOrderStep {
        let orders = named.map { named in
            var order = named.order
            order.request = said
            return order
        }
        func asks(_ text: String, _ choices: [AskOrderChoice]) -> AskOrderStep {
            .asks(AskOrderQuestion(subject: .action(orders), text: text, choices: choices))
        }
        func asks(_ text: String, about things: [(action: AskAnyAction, thing: AskThing)]) -> AskOrderStep {
            // One name in two kinds is told apart by what would be done to it.
            let shown = things.prefix(Self.maximumChoices).map { AskThing($0.thing.id, $0.thing.title, detail: $0.thing.detail ?? $0.action.title) }
            return asks(things.count > Self.maximumChoices ? AskOrderLines.whichOfMany : text, zip(Self.choices(among: shown), things).map { choice, found in
                AskOrderChoice(title: choice.title, value: choice.value, action: found.action.id)
            })
        }
        let found = named.flatMap { named in named.things.map { (named.order.action, $0) } }
        if named.allSatisfy({ !$0.things.isEmpty }), Set(found.map(\.1)).count == found.count { return asks(AskOrderLines.which, about: found) }
        // Each is for a thing, and nothing has the one named, or none was.
        if found.isEmpty, orders.allSatisfy({ $0.action.subject != nil }) {
            if isWritten, let name = orders.first?.thing { return .unfound(name) }
            var before: [(AskAnyAction, AskThing)] = []
            for order in orders {
                guard let need = order.action.subject else { continue }
                before += await thingsInTheThread(for: need, in: order).map { (order.action, $0) }
            }
            let questions = Set(orders.map { $0.action.subject?.question })
            return asks((questions.count == 1 ? questions.first ?? nil : nil) ?? AskOrderLines.which, about: before)
        }
        let actions = orders.map(\.action)
        return asks(AskOrderLines.which, zip(Self.choices(among: actions.map { AskThing($0.id, $0.title, detail: $0.section) }), actions).map { choice, action in
            AskOrderChoice(title: choice.title, value: nil, action: action.id)
        })
    }
}

#endif
