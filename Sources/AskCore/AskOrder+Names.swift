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
        let left = await fitting(named, isWritten: isWritten, reader(of: Self.leavingOut(named, called: name, of: all, in: said)))
        if left.count == 1 {
            var order = left[0].order
            return try await start(&order, in: said, asked: asked)
        }
        // Asked again, and what they answered the first time still counts.
        return await which(left, of: all, isWritten: isWritten)
    }

    /// `all` they said, less the thing's name, which can have a time in it:
    /// "24 Hours". A title is what is left out where the name holds more than
    /// that, as in "Slack for an hour".
    private static func leavingOut(_ named: [Named], called name: String, of all: String, in said: String) -> String {
        let titles = named.flatMap(\.things).map(\.title).filter { AskMatching.isNamed($0, in: name.isEmpty ? said : name) }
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
    /// "GitHub Actions" is a part's before it is GitHub's. With nothing named,
    /// one that needs no thing is meant, unless the thread was on something the
    /// others could be about, which "it" would be.
    private nonisolated(nonsending) func fitting(_ named: [Named], isWritten: Bool, _ reader: AskValueReader) async -> [Named] {
        let found = named.filter { !$0.things.isEmpty }
        guard found.isEmpty else {
            let best = found.compactMap(\.fit).max { $0 < $1 }
            return Self.timed(reader, among: found.filter { named in
                guard let best, let fit = named.fit else { return true }
                return fit == best
            }).left
        }
        let (left, isTold) = Self.timed(reader, among: named)
        let bare = left.filter { $0.order.action.subject == nil }
        // One that has to have a time nobody said is no likelier than the rest.
        guard !isWritten, isTold, !bare.isEmpty, bare.count < left.count else { return left }
        for other in left {
            if let need = other.order.action.subject, await !thingsInTheThread(for: need, in: other.order).isEmpty { return left }
        }
        return bare
    }

    /// Those that take a time that was said, or with none said those that can do
    /// without one, and whether that told anything: where none is left, it is
    /// all of them.
    private static func timed(_ reader: AskValueReader, among named: [Named]) -> (left: [Named], isTold: Bool) {
        let hasLength = reader.words.duration(in: reader.said, now: reader.now) != .notSaid
        let hasHours = reader.words.hours(in: reader.said) != .notSaid
        let taking = named.filter { hasLength && !$0.order.action.lengths.isEmpty || hasHours && !$0.order.action.hours.isEmpty }
        guard taking.isEmpty else { return (taking, true) }
        let without = named.filter { ($0.order.action.lengths + $0.order.action.hours).allSatisfy(\.isOptional) }
        return without.isEmpty ? (named, false) : (without, true)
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
