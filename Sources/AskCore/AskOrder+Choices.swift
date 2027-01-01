#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation

/// What two readings of one order come to (`AskPartPicker`): the action both
/// have it for, or the few that either has, for the reader to choose from.
///
/// Code compares what the model wrote, and never the reader's words (house
/// rule 7).
nonisolated extension AskOrderDesk {
    /// The most actions to choose from. Few enough to read before one is
    /// tapped, and a fourth reading there is none of.
    static let maximumReadings = 3

    enum Weighed: Sendable {
        /// The order, as the reading has it that knows most of what it is about.
        case agreed(AskPick, for: String)
        /// They differ, and one is all there is to choose of what they came to
        /// (`useful(_:)`), or is the one action there is and says why it can't be
        /// done now.
        case settled(Candidate)
        /// They differ, and of what they came to only the first here can be done
        /// now, or neither can.
        case settledByNow(Candidate, over: Candidate)
        /// What each reading came to, the first one's first.
        case unsure([[Candidate]])
    }

    /// Weighs `first` against `second`, nil where it couldn't be made or is for
    /// no action of the app's: one reading alone isn't sure of it either.
    nonisolated(nonsending) func weigh(_ first: AskPick, _ second: AskPick?, of request: String) async -> Weighed {
        guard case .order(let name?) = first.kind else { return .unsure([]) }
        let one = await candidates(first, for: name, of: request)
        var two: [Candidate] = []
        if let second, case .order(let other?) = second.kind {
            two = await candidates(second, for: other, of: request)
            if other == name {
                let (here, there) = (Set(one.flatMap(\.things).map(\.id)), Set(two.flatMap(\.things).map(\.id)))
                if here.isEmpty || here.isStrictSuperset(of: there), !there.isEmpty { return .agreed(second, for: name) }
                if there.isEmpty || here.isSubset(of: there) { return .agreed(first, for: name) }
            }
        }
        let useful = Self.useful([one, two]), left = Self.few(of: useful), isSettled = !one.isEmpty && !two.isEmpty && left.count == 1
        guard let best = left.first, best.refusal != nil || isSettled && best.hasItsThing else { return .unsure([one, two]) }
        let refused = useful.joined().first { $0.refusal != nil && $0.order.action.name != best.order.action.name && !$0.isOneRow(with: best) }
        return refused.map { .settledByNow(best, over: $0) } ?? .settled(best)
    }

    /// Whether `readings` all found the same for what the order is about, and
    /// differ in what to do with it.
    static func areAboutOneThing(_ readings: [[Candidate]]) -> Bool {
        let things = Set(readings.joined().map(\.things))
        return readings.allSatisfy { !$0.isEmpty } && things.count == 1 && things != [[]]
    }

    /// The few to choose from, best first: what the readings came to, and what
    /// the order is for if it is for none of that, as `other` has it.
    nonisolated(nonsending) func few(of readings: [[Candidate]], or other: AskPick?, for request: String) async throws -> [Candidate] {
        var readings = readings
        if let other, case .order(let name?) = other.kind { readings.append(await candidates(other, for: name, of: request)) }
        for index in readings.indices { readings[index] = try await scoped(readings[index]) }
        return Self.few(of: readings)
    }

    /// The few to choose from where both readings have an order for `name`, and
    /// nothing has the name they wrote for its thing: what `other` has it for,
    /// and then the same action, for a thing to be chosen in a list. Nil where
    /// `other` is no better: it needs a thing too, and found none, or can't be
    /// done now.
    ///
    /// A name nothing has can say that the order was misread, "no more
    /// suggestions every day" as leaving out something called that, as well as
    /// that the app doesn't know what they call it.
    nonisolated(nonsending) func few(besides pick: AskPick, for name: String, or other: AskPick, of request: String) async -> [Candidate]? {
        guard case .order(let found?) = other.kind else { return nil }
        let others = await candidates(other, for: found, of: request).filter { $0.hasItsThing && $0.refusal == nil }
        guard !others.isEmpty else { return nil }
        // Without the name, or to choose it would only say once more that
        // nothing has it.
        let unnamed = AskPick(kind: pick.kind, thing: "", isFirstOfSeveral: pick.isFirstOfSeveral)
        return Self.few(of: [others, await candidates(unnamed, for: name, of: request)])
    }

    /// One reading's `candidates`, where nothing was found by the name it has
    /// and the app keeps one of them for nothing named: that one alone where
    /// the name was "everything", and last where it was somebody's or something's
    /// (`isForNothingNamed(_:called:asked:)`).
    ///
    /// Only here, once the readings differ: an order they agree on is told so on
    /// its way to its card (`tell(_:asked:naming:)`).
    private nonisolated(nonsending) func scoped(_ candidates: [Candidate]) async throws -> [Candidate] {
        guard candidates.count > 1, candidates.allSatisfy(\.things.isEmpty), let name = candidates.first?.order.thing,
              let isForNothing = try await isForNothingNamed(candidates.map(\.order), called: name) else { return candidates }
        let kept = candidates.filter { $0.order.action.isForNothingNamed }
        return isForNothing ? kept : candidates.filter { !$0.order.action.isForNothingNamed } + kept
    }

    /// The question that offers `candidates` to choose from, best first, and a
    /// last answer that it is none of them. It opens with why `refused`, which
    /// the order can be for too, can't be done now.
    nonisolated(nonsending) func question(offering candidates: [Candidate], ratherThan refused: Candidate? = nil) async -> AskOrderQuestion {
        var orders: [AskOrder] = [], rows: [AskThing] = []
        for candidate in candidates {
            let (order, row) = await worded(candidate)
            orders.append(order)
            rows.append(AskThing(order.action.id, row, detail: order.action.section))
        }
        let choices = zip(Self.choices(among: rows), orders).map { AskOrderChoice(title: $0.title, value: nil, action: $1.action.id) }
        let asks = orders.count == 1 ? AskOrderLines.didYouMeanThis : AskOrderLines.didYouMean
        return AskOrderQuestion(
            subject: .reading(orders), text: [refused?.refusal?.line, asks].compactMap(\.self).joined(separator: "\n\n"),
            choices: choices + [AskOrderChoice(title: AskOrderLines.none(of: orders.count), value: nil)]
        )
    }

    /// `candidate`'s order with what code can read of its values, and what its
    /// row says: the action in the words of its card's button where those say
    /// each value read, "Mute for 2 Hours: Slack", and by its title with the
    /// values after it where they don't.
    ///
    /// The order keeps the values, so the card has what the row said. The rest,
    /// such as a rating, take a generation to read, and the row leaves them out:
    /// there are up to three orders here, and one of them at most is wanted.
    private nonisolated(nonsending) func worded(_ candidate: Candidate) async -> (order: AskOrder, row: String) {
        var order = candidate.order
        let values = values(saidIn: order, about: candidate.things.map(\.title))
        for (need, choice) in values { order.values[need.name] = choice.value }
        let things = order.titles.isEmpty ? nil : order.titles.formatted(.list(type: .and))
        guard !values.isEmpty else { return (order, Self.row(order.action.title, about: things)) }

        var known = order.values
        if things != nil, let need = order.action.subject {
            known[need.name] = need.takesSeveral ? .list(candidate.things.map(\.id)) : .text(candidate.things[0].id)
        }
        if let button = await actions.words.button(of: AskActionRequest(action: order.action.id, values: known)) {
            let read = reader(of: button)
            if values.allSatisfy({ read.value(of: $0.need, in: button) == $0.choice.value.map(AskValueReader.Reading.value) }) {
                let isNamed = order.titles.allSatisfy { AskMatching.isNamed($0, in: button) }
                return (order, Self.row(button, about: isNamed ? nil : things))
            }
        }
        let said = values.map(\.choice.title).formatted(.list(type: .and))
        return (order, Self.row(order.action.title, about: things.map { "\($0) (\(said))" } ?? said))
    }

    private static func row(_ action: String, about: String?) -> String { about.map { AskOrderLines.choice(action, about: $0) } ?? action }

    /// The values of `order` that code can read in the request, a day, a time or
    /// a length outside the names of its things, `titles`, each where it can only
    /// be one. None where the order is the first of several, since it can be
    /// another's. One said where two are needed is either's, and isn't told.
    func values(saidIn order: AskOrder, about titles: [String]) -> [(need: AskAnyNeed, choice: AskOrderChoice)] {
        guard !order.isFirstOfSeveral else { return [] }
        let reader = reader(of: Self.leavingOut(titles, called: order.thing, of: order.request, in: order.request))
        let said: [(need: AskAnyNeed, choice: AskOrderChoice)] = order.open.compactMap { need in
            guard let readings = reader.readings(of: need, in: reader.said), readings.count == 1 else { return nil }
            return (need, readings[0])
        }
        return said.filter { one in said.count { $0.choice.value == one.choice.value } == 1 }
    }

    /// The order the reader means by `reply`, of those they were offered, typed
    /// and not tapped: "the first one". Nil where it is none of them, for the
    /// chat to answer.
    ///
    /// Which one is the model's to say, as everything told from their words is.
    nonisolated(nonsending) func take(_ reply: String, choosingFrom orders: [AskOrder], in question: AskOrderQuestion) async throws -> AskOrderStep? {
        let ids = Array(AskPickWords.places.prefix(orders.count)), request = orders.first?.request ?? ""
        do {
            let form = try AskForm(
                choosing: ids + [AskPickWords.none],
                by: AskPickWords.choiceInstructions(for: zip(ids, question.choices).map { ($0, $1.title) }), locale: locale
            )
            let id = try AskForm.chosen(in: try await filler.fill(
                form, for: AskPickWords.valuePrompt(request, asked: question.text, answer: reply), deadline: deadline
            ))
            guard let index = ids.firstIndex(of: id) else { return nil }
            return try await start(over: orders[index])
        } catch let error where !(error is AskActionFailure) {
            try Task.checkCancellation()
            log.routing("which of the actions offered an answer is for couldn't be told: \(AskTriage.tag(for: error))")
            return .asks(question)
        }
    }

    // MARK: What a reading comes to

    /// An order as one reading has it, with the things it can be about.
    struct Candidate: Sendable {
        var order: AskOrder
        let things: [AskThing]

        /// Why it can't be done now, to any of them, or nil where it can.
        let refusal: AskActionFailure?

        /// Whether the app has what it is about, or it is about no thing.
        var hasItsThing: Bool { !things.isEmpty || order.action.subject == nil }

        /// Whether anything but the one reading says that `request` is an order
        /// for this, where another has it for the chat to answer itself.
        ///
        /// A reading alone says it as readily of "suggest a book for the train".
        /// What was named says more, by what the action does:
        /// - One that needs no thing has nothing to be found, so it counts where
        ///   what was named is in its own title: "lay the library out as a list"
        ///   and "Show the Library".
        /// - One that changes a thing counts where that has the name: not
        ///   something a wide lookup came back with.
        /// - One that opens a thing is what the chat's answer does for "my
        ///   records" too, whose tiles open. It counts for a title in more than
        ///   one word, which is no kind of thing. One that opens an item, by the
        ///   app's word for it (`AskAction.openingOneItem()`), counts for the one
        ///   item that its title was named by, whole or in part. Not by who made
        ///   it: "everything by Le Guin" finds the one book of hers there is.
        /// - One that is asked about first, as what deletes is, never counts, nor
        ///   does one that can't be done now.
        func isMeant(by request: String) -> Bool {
            guard refusal == nil, !order.action.isConfirmedFirst else { return false }
            let name = order.thing
            guard order.action.subject != nil else { return AskMatching.isMostly(name, in: order.action.title) }
            return things.contains { thing in
                let isNamed = [name, request].contains { AskMatching.isNamed(thing.title, in: $0) }
                guard order.action.opens == nil else {
                    return isNamed && thing.title.contains { $0.isWhitespace || $0.isPunctuation }
                        || order.action.opensOneItem && things.count == 1 && (isNamed || Self.goes(thing, by: name))
                }
                return isNamed || AskMatching.words(of: name).contains { AskMatching.opensAWord($0, of: thing.title) }
            }
        }

        /// Whether `thing` would be found by `name` with nothing known of it but
        /// its title.
        private static func goes(_ thing: AskThing, by name: String) -> Bool {
            !AskThingWords(name, in: name).matches(among: [AskCalledThing(AskThing(thing.id, thing.title))]).isEmpty
        }
    }

    /// `pick` as an order for each action it can be for: one, or those of a
    /// name that its thing and its time leave (`tell(_:asked:naming:)`), which
    /// here is no question of its own.
    nonisolated(nonsending) func candidates(_ pick: AskPick, for name: String, of request: String) async -> [Candidate] {
        let orders = orders(for: name, from: pick, of: request)
        var candidates: [Candidate] = []
        for order in orders.count > 1 ? await fitting(orders) : orders {
            var order = order, things: [AskThing] = []
            if let need = order.action.subject {
                things = await able(await need.things(for: AskThingWords(order.thing, in: request)), for: need, in: order)
                // Said only of what it is: one thing, or several each by name.
                if things.count == 1 || need.takesSeveral && Self.names(order.thing, each: things) { order.titles = things.map(\.title) }
            }
            candidates.append(Candidate(order: order, things: things, refusal: await refusal(of: order, about: things)))
        }
        return candidates
    }

    /// The few to choose from: the best of each reading, then the next of each,
    /// and one action for one thing once. A reading that has the action and not
    /// the thing says nothing the one that has both doesn't.
    private static func few(of readings: [[Candidate]]) -> [Candidate] {
        let readings = possible(useful(readings))
        var few: [Candidate] = []
        for place in 0 ..< (readings.map(\.count).max() ?? 0) {
            for candidate in readings.compactMap({ $0.indices.contains(place) ? $0[place] : nil }) {
                if let same = few.firstIndex(where: { $0.isOneRow(with: candidate) }) {
                    if few[same].things.isEmpty { few[same] = candidate }
                } else {
                    few.append(candidate)
                }
            }
        }
        return Array(few.prefix(maximumReadings))
    }

    /// `readings` less each action that has no use for the thing it was read
    /// with, where another is about that. "Emma" with the action that sets the
    /// quiet hours is a reading of the book, and a guess at what to do with it.
    private static func useful(_ readings: [[Candidate]]) -> [[Candidate]] {
        let things = readings.joined().flatMap(\.things)
        return readings.map { reading in
            reading.filter { candidate in
                let name = candidate.order.thing
                return candidate.canUse(name) || !things.contains { AskMatching.isTitle($0.title, named: name) }
            }
        }
    }

    /// `readings` less what its action refuses now, where something else can be
    /// done: to choose it would only say why not. A thing and its opposite are
    /// told apart by that, since a book on the shelf can be lent and not taken
    /// back. Where all of it is refused it stays, and a refusal is the answer.
    private static func possible(_ readings: [[Candidate]]) -> [[Candidate]] {
        guard readings.joined().contains(where: { $0.refusal == nil }) else { return readings }
        return readings.map { $0.filter { $0.refusal == nil } }
    }
}

private nonisolated extension AskOrderDesk.Candidate {
    /// Whether the two are one to choose: one action for one thing, or two that
    /// the app calls the same, done to the same thing.
    func isOneRow(with other: Self) -> Bool {
        if order.action.id == other.order.action.id { return things == other.things || things.isEmpty || other.things.isEmpty }
        return order.action.title == other.order.action.title && !things.isEmpty && things == other.things
    }

    /// Whether the action needs anything that could be called `name`: a thing,
    /// words of the reader's own, or a choice of that title.
    func canUse(_ name: String) -> Bool {
        order.action.needs.contains { need in
            switch need.kind {
            case .onOff, .number, .length, .lengthChoice, .day, .time, .hours: false
            case .choice(let choices), .choices(let choices): choices.contains { AskMatching.isTitle($0.title, named: name) }
            default: true
            }
        }
    }
}

// MARK: - Kept with the answer

nonisolated extension AskOrderQuestion {
    /// The orders offered, where it is which of a few actions a request is for.
    var offered: [AskOrder]? { if case .reading(let orders) = subject { orders } else { nil } }

    /// What the thread keeps of them, for a chat opened again to take one.
    var kept: [AskActionChoice]? {
        offered.map { orders in
            zip(orders, choices).map { order, choice in
                AskActionChoice(
                    title: choice.title, systemImage: order.action.systemImage, action: order.action.id, thing: order.thing,
                    isFirstOfSeveral: order.isFirstOfSeveral, values: order.values.isEmpty ? nil : order.values
                )
            }
        }
    }

    /// The question a chat was left on, from what the thread kept, or nil where
    /// the app has none of those actions any more.
    init?(restoring kept: [AskActionChoice], of request: String, in actions: AskChatActions) {
        let there = kept.compactMap { choice in actions.words[choice.action].map { (choice, $0) } }
        guard !there.isEmpty else { return nil }
        self.init(
            subject: .reading(there.map { choice, action in
                AskOrder(
                    action: action, request: request, isFirstOfSeveral: choice.isFirstOfSeveral, thing: choice.thing, values: choice.values ?? [:]
                )
            }),
            text: there.count == 1 ? AskOrderLines.didYouMeanThis : AskOrderLines.didYouMean,
            choices: there.map { AskOrderChoice(title: $0.title, value: nil, action: $1.id) }
                + [AskOrderChoice(title: AskOrderLines.none(of: there.count), value: nil)]
        )
    }

    /// The request the actions were offered for, where `reply` says that it was
    /// for none of them: the last choice, or the request once more. A request in
    /// the very words of an action's row is that action when it is said again,
    /// which is what a tap on the row says.
    func declined(by reply: String) -> String? {
        guard let request = offered?.first?.request else { return nil }
        guard reply == request else { return choice(reply) == choices.last ? request : nil }
        return choices.dropLast().contains { AskPrompt.asked($0.title) == reply } ? nil : request
    }

    /// The action's form with what is known filled in, where a value is all
    /// that is asked for. Not where it is which of a few things, which a list of
    /// all of them says less well, nor where a form can't show all that it takes
    /// or all that is known.
    var formRequest: AskActionRequest? {
        guard case .value(let need, let order) = subject, !need.isThing || choices.isEmpty else { return nil }
        let request = order.asRequest
        let isShown = order.action.needs.allSatisfy { $0.canBeFilledIn || $0.isOptional && request.values[$0.name] == nil }
        return isShown ? request : nil
    }
}

#endif
