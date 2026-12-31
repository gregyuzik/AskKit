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
        let said = thing.isEmpty ? request : asked?.reply ?? request
        let isWritten = AskMatching.says(name, in: said)

        var named: [Named] = []
        for order in orders { named.append(Named(order, things: await order.action.subject?.things(for: AskThingWords(name, in: said)) ?? [], in: said)) }
        // A time is looked for outside the thing's name, which can have one in
        // it: "7 Days".
        let spoken = [request, asked?.reply].compactMap(\.self).joined(separator: "\n")
        let left = Self.fitting(await fitting(named, isWritten: isWritten), reader(of: name.isEmpty ? spoken : spoken.replacing(name, with: " ")))
        if left.count == 1 {
            var order = left[0].order
            return try await start(&order, asked: asked)
        }
        return await which(left, isWritten: isWritten)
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

    /// Those whose lookup has the thing named, by the name that fits best:
    /// "GitHub Actions" is a part's before it is GitHub's. With nothing named,
    /// those that need nothing, unless the thread was on a thing the others
    /// could mean, which "it" would be.
    private nonisolated(nonsending) func fitting(_ named: [Named], isWritten: Bool) async -> [Named] {
        let found = named.filter { !$0.things.isEmpty }
        guard found.isEmpty else {
            let best = found.compactMap(\.fit).max { $0 < $1 }
            return found.filter { named in
                guard let best, let fit = named.fit else { return true }
                return fit == best
            }
        }
        let bare = named.filter { $0.order.action.subject == nil }
        guard !isWritten, !bare.isEmpty else { return named }
        for other in named {
            if let need = other.order.action.subject, await !thingsInTheThread(for: need, in: other.order).isEmpty { return named }
        }
        return bare
    }

    /// Those that take a time that was said, or with none said those that can do
    /// without one.
    private static func fitting(_ named: [Named], _ reader: AskValueReader) -> [Named] {
        guard named.count > 1 else { return named }
        let hasLength = reader.words.duration(in: reader.said, now: reader.now) != .notSaid
        let hasHours = reader.words.hours(in: reader.said) != .notSaid
        let taking = named.filter { hasLength && !$0.order.action.lengths.isEmpty || hasHours && !$0.order.action.hours.isEmpty }
        guard taking.isEmpty else { return taking }
        let without = named.filter { ($0.order.action.lengths + $0.order.action.hours).allSatisfy(\.isOptional) }
        return without.isEmpty ? named : without
    }

    /// Asks which of `named` the order is for: by its thing where each is for
    /// another one, and by the action otherwise.
    private nonisolated(nonsending) func which(_ named: [Named], isWritten: Bool) async -> AskOrderStep {
        let orders = named.map(\.order)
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
            if isWritten, let name = orders.first?.thing { return .says(AskOrderLines.notFound(name)) }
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
