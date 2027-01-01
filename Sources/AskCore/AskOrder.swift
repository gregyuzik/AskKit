#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import FoundationModels

/// An order on its way to a card: the action the reader asked for, and what is
/// known so far of what it needs.
nonisolated struct AskOrder: Sendable {
    let action: AskAnyAction
    /// What they said, and nothing of the app's.
    var request: String
    /// They asked for more than this one change, and the card says that it is
    /// for one.
    let isFirstOfSeveral: Bool
    /// What the pick took it to be about. It read the request beside what the
    /// thread was on, so it knows what "it" is, which no form does.
    var thing = ""
    /// What is known, by its need's name.
    var values: [String: AskActionValue] = [:]
    /// The names of things still to be found, by their need's name.
    var names: [String: [String]] = [:]
    /// What was said and reads more than one way, by its need's name: the
    /// readings to choose from, if there are any.
    var unclear: [String: [AskOrderChoice]] = [:]
    /// The titles of the things found, for the next request to go by.
    var titles: [String] = []
    /// The names of values they want taken away, or that there is nothing of to
    /// take away: left out of the card (`AskNeed.optional(_:clearsWhenLeftOut:)`).
    var leftOut: Set<String> = []
    /// The request has been read for its values. Which thing it is about can be
    /// asked before that.
    var isRead = false

    /// What isn't known yet, in the action's order, less a thing the action can
    /// do without and nothing finds by words.
    var open: [AskAnyNeed] {
        action.needs.filter { need in
            (values[need.name] == nil || names[need.name] != nil) && !(need.isThing && need.isOptional && !need.canBeFound)
                && !leftOut.contains(need.name)
        }
    }
    /// One card does it to more than one thing: "delete Jaws and Dune" is one
    /// change where the action takes a list.
    var isForSeveralThings: Bool { values.values.contains { if case .list(let ids) = $0 { ids.count > 1 } else { false } } }
    var asRequest: AskActionRequest { AskActionRequest(action: action.id, values: values) }
    /// What is known of what it changes, less what it is about.
    var changes: [String: AskActionValue] {
        values.filter { name, _ in !action.startsAfter.contains(name) && action.needs.contains { $0.name == name && !$0.isThing } }
    }
    /// They said something of what it changes: a value, or that one is to go.
    var saysAChange: Bool { !changes.isEmpty || !leftOut.isEmpty }
}

/// What the app asked the reader before it could offer an order's card, kept
/// until their next request.
nonisolated struct AskOrderQuestion: Sendable {
    enum Subject: Sendable {
        /// A value the order's action needs.
        case value(AskAnyNeed, of: AskOrder)
        /// Which of the actions with one name the order is for: the order as
        /// it would be for each.
        case action([AskOrder])
        /// Which of a few actions the request is for, where reading it twice
        /// came to more than one (`AskOrderDesk.weigh(_:_:of:)`), or whether it
        /// is for any: the order as it would be for each, best first.
        case reading([AskOrder])
    }

    /// What it is about.
    let subject: Subject
    /// The question, in the reader's language.
    let text: String
    /// Answers the reader can choose, shown as follow-ups.
    let choices: [AskOrderChoice]
    /// The form to open on it, where the reader tapped the action
    /// (`AskAnswer.form`).
    var form: AskActionRequest?
    /// The request the order is the first change of, where that asked for several.
    var whole: String?
    /// The changes of that request still to come, which go on once this is
    /// answered.
    var further: AskFurtherChanges?

    /// What the pick calls the action the order is for.
    var name: String {
        switch subject {
        case .value(_, let order): order.action.name
        case .action(let orders), .reading(let orders): orders.first?.action.name ?? ""
        }
    }

    /// Whether any words can be the answer.
    var isForText: Bool {
        guard case .value(let need, _) = subject, case .text = need.kind else { return false }
        return true
    }

    /// The choice `reply` is, where it is one of them word for word: a chip
    /// tapped, or the same typed. One typed another way, as "resume" for
    /// "Résumé", is a choice where it can only be that one.
    func choice(_ reply: String) -> AskOrderChoice? {
        if let same = choices.first(where: { AskPrompt.asked($0.title) == reply }) { return same }
        let alike = choices.filter { AskMatching.isTitle(AskPrompt.asked($0.title), named: reply) }
        return alike.count == 1 ? alike[0] : nil
    }
}

/// What an order comes to: a card, a question back, or a line that says why
/// there is no card.
nonisolated enum AskOrderStep: Sendable {
    case card(AskProposal, about: [String])
    case asks(AskOrderQuestion)
    case says(String)
    /// The same, where nothing the app has is called what the reader wrote, which
    /// this is.
    case unfound(String)
    /// The same, for what the chat can't do at all: the reply leads to the list
    /// of what it can (`AskAnswer.leadsToActions`).
    case cannot(String)
    /// More than one change, each in the reader's words, of which the turn takes
    /// up the first (`AskEngineTurn.taking(up:)`). None of them has been read yet.
    case several([String])

    var isQuestion: Bool { if case .asks = self { true } else { false } }
}

/// Takes an order from what the pick made of it to its card. Code does all of
/// it but one generation, which fills in the values the action needs beside
/// its thing (`AskValueForm`).
///
/// **It never guesses.** A name nothing has is said to be, two things of one
/// name are the reader's to choose between, and a value they didn't give or
/// that reads two ways is asked for.
nonisolated struct AskOrderDesk: Sendable {
    let actions: AskChatActions
    let filler: AskFormFiller
    let log: any AskLogSink
    let locale: Locale?
    /// The turn's.
    let deadline: ContinuousClock.Instant
    /// What the thread was last on, for a thing the reader didn't name: its
    /// last card and the titles of its last answer.
    var thread = ""
    /// The chat's cards whose change can be undone, newest first, or nil where
    /// whoever asked didn't say (`AskQuestionNotes.undoable`).
    var undoable: [AskProposal]?
    /// The request is one of several changes that one request asked for.
    var isOneOfSeveral = false

    /// The most choices offered at once: what fits under an answer and can be
    /// read at a glance.
    static let maximumChoices = 5

    // MARK: Taking one

    /// A new order: `pick` made of `request`, for the action the pick calls
    /// `id`, or for nothing the chat can do.
    nonisolated(nonsending) func take(_ pick: AskPick, for id: String?, of request: String) async throws -> AskOrderStep {
        var orders = orders(for: id, from: pick, of: request)
        guard !orders.isEmpty else {
            if let id, AskPickWords.undoIDs.contains(id) { return try undo(everything: id == AskPickWords.undoAll, isFirstOfSeveral: pick.isFirstOfSeveral) }
            if let line = actions.uncovered.first(where: { $0.id == id })?.line { return .cannot(line) }
            return .cannot(AskOrderLines.cannot(await possible()))
        }
        guard orders.count == 1 else { return try await tell(orders) }
        let order = orders[0], step = try await start(&orders[0])
        guard isOneOfSeveral, case .unfound(let name) = step else { return step }
        return try await aboutTheLast(order, ratherThan: name) ?? step
    }

    /// What `order`, one change of several, comes to for the thing the one before
    /// was about, or nil where nothing says that it is about that.
    ///
    /// "Rate Abbey Road and note that its sleeve is torn" is written out as "note
    /// that its sleeve is torn", and there is no sleeve among their records. It is
    /// about the last one where the name nothing has is a part of the text: nobody
    /// asked for the sleeve, as they do in "and lend Ulysses to Sam".
    private nonisolated(nonsending) func aboutTheLast(_ order: AskOrder, ratherThan name: String) async throws -> AskOrderStep? {
        guard let need = order.action.subject, order.action.needs.contains(where: \.isText) else { return nil }
        let before = await thingsInTheThread(for: need, in: order)
        guard before.count == 1 else { return nil }
        var order = order
        order.thing = before[0].title
        let step = try await start(&order)
        let isInAText = order.action.needs.contains { need in
            if need.isText, case .text(let text) = order.values[need.name] { AskMatching.says(name, in: text) } else { false }
        }
        return isInAText ? step : nil
    }

    /// `request` as `pick` has it, for each of the actions the pick calls `name`.
    func orders(for name: String?, from pick: AskPick, of request: String) -> [AskOrder] {
        actions.offerable.filter { $0.name == name }.map {
            AskOrder(action: $0, request: request, isFirstOfSeveral: pick.isFirstOfSeveral, thing: pick.thing)
        }
    }

    /// The first steps of `order`: whether its action can be done at all, and
    /// the thing it is about, looked for in what they `said`, or in the request.
    /// Where which action it is for was asked, `asked` has what they answered,
    /// which is read for its values too.
    nonisolated(nonsending) func start(
        _ order: inout AskOrder, in said: String? = nil, asked: (question: AskOrderQuestion, reply: String)? = nil
    ) async throws -> AskOrderStep {
        if let refusal = await actions.words.refusal(knowing: order.asRequest) { return .says(refusal.line) }
        // The thing the pick copied is the first one the action can't do
        // without. Several are the form's to list, and so is one that can be
        // left out: "a note: buy milk" is about milk, and no shelf.
        if let need = order.action.subject, case .thing = need.kind {
            if let step = await find([order.thing], for: need, in: &order, answered: said) { return step }
        }
        return try await asked == nil ? goOn(&order) : fillIn(&order, asked: asked)
    }

    /// The first steps of `order`, one that was offered or could have been, with
    /// the things found for it: they are looked for once more.
    nonisolated(nonsending) func start(over order: AskOrder) async throws -> AskOrderStep {
        var order = order
        order.titles = []
        return try await start(&order)
    }

    /// A card that takes back the chat's last change still standing, or all of
    /// them, and names each. The reader confirms it like any other: "undo that"
    /// can be heard where nobody meant it, and which change was the last can be
    /// a surprise.
    private func undo(everything: Bool, isFirstOfSeveral: Bool) throws -> AskOrderStep {
        guard let undoable else { return .says(AskOrderLines.undo) }
        guard !undoable.isEmpty else { return .says(AskOrderLines.nothingToUndo) }
        var card = try AskProposal(undoing: everything ? undoable : [undoable[0]])
        if isFirstOfSeveral, !everything { card.isFirstOfSeveral = true }
        return .card(card, about: [])
    }

    /// An order written word for word as its card has it (`AskTitleReader`), which
    /// needs no form: what it says of its values has been read.
    nonisolated(nonsending) func take(_ titled: AskTitledOrder) async throws -> AskOrderStep {
        switch titled.what {
        case .undo(let everything): return try undo(everything: everything, isFirstOfSeveral: false)
        case .action(var order, let about):
            if let about, let step = await add(about.thing, for: about.need, in: &order) { return step }
            await keepWhatIsNotSaid(in: &order)
            return try await settle(&order, isTitle: true)
        }
    }

    /// Keeps what is there now of each value `order`'s card would take away with
    /// no word of it: its title is the same with the value and without. Where the
    /// app doesn't say what is there, each is still to be asked for.
    private nonisolated(nonsending) func keepWhatIsNotSaid(in order: inout AskOrder) async {
        guard order.action.saysWhatIsNow else { return order.leftOut = [] }
        guard !order.leftOut.isEmpty, let now = await actions.words.start(for: order.asRequest).now else { return }
        for name in order.leftOut {
            guard let value = now[name], order.action.needs.contains(where: { $0.name == name && $0.takes(value) }) else { continue }
            let kept = await order.action.summary(with: order.values.merging([name: value]) { $1 })
            guard await order.action.summary(with: order.values) == kept else { continue }
            order.values[name] = value
            order.leftOut.remove(name)
        }
    }

    /// The order `question` was about, with one of its choices.
    nonisolated(nonsending) func take(_ choice: AskOrderChoice, for question: AskOrderQuestion) async throws -> AskOrderStep {
        var order: AskOrder
        let need: AskAnyNeed?
        switch question.subject {
        case .value(let asked, of: let asking): (order, need) = (asking, asked)
        case .action(let orders):
            guard let chosen = orders.first(where: { $0.action.id == choice.action }) else { return .cannot(AskOrderLines.cannot(await possible())) }
            // One that says the action alone leaves the thing to look for.
            guard choice.value != nil else {
                order = chosen
                return try await start(&order)
            }
            (order, need) = (chosen, chosen.action.subject)
        case .reading(let orders):
            guard let index = question.choices.firstIndex(of: choice), orders.indices.contains(index) else {
                return .cannot(AskOrderLines.cannot(await possible()))
            }
            return try await start(over: orders[index])
        }
        guard let need, let value = choice.value else { return try await goOn(&order) }
        if need.isThing {
            if let step = await add(AskThing(value.id, choice.title), for: need, in: &order) { return step }
        } else {
            order.values[need.name] = value
        }
        return try await goOn(&order)
    }

    /// Whether an order for the action the reader was just asked about is their
    /// answer to that: "four stars", to a rating with no number, names nothing
    /// of the app's but what the order has already.
    ///
    /// "Rate Ulysses four stars", after "Rate Dune", isn't one, though the app
    /// has no Ulysses: it opens as the order did and names something else. A
    /// name in an answer that opens another way can be the answer's own word,
    /// as "stars" is, so it is one.
    nonisolated(nonsending) func isAnswer(_ pick: AskPick, for id: String, in reply: String, to question: AskOrderQuestion) async -> Bool {
        guard case .value(let asked, let order) = question.subject, id == order.action.name, !asked.isThing else { return false }
        guard let need = order.action.needs.first(where: \.isThing) else { return true }
        let known = switch order.values[need.name] {
        case .text(let id): [id]
        case .list(let ids): ids
        default: [String]()
        }
        let found = await need.things(for: AskThingWords(pick.thing, in: reply))
        guard found.isEmpty else { return found.allSatisfy { known.contains($0.id) } }
        let opening = [reply, order.request].map { AskMatching.words(of: $0).first ?? "" }
        return !AskMatching.says(pick.thing, in: reply) || !AskMatching.isTitle(opening[0], named: opening[1])
    }

    /// The order `question` was about, with what the reader said to it.
    nonisolated(nonsending) func take(_ reply: String, naming thing: String, for question: AskOrderQuestion) async throws -> AskOrderStep {
        var order: AskOrder
        let need: AskAnyNeed
        switch question.subject {
        case .value(let asked, of: let asking): (order, need) = (asking, asked)
        case .action(let orders): return try await tell(orders, asked: (question, reply), naming: thing)
        case .reading(let orders): return try await take(reply, choosingFrom: orders, in: question) ?? .asks(question)
        }
        if need.isThing {
            let rest = order.names[need.name]?.dropFirst() ?? []
            if let step = await find([thing] + rest, for: need, in: &order, answered: reply) { return step }
            return try await goOn(&order)
        }
        if case .value(let value) = reader(of: reply).value(of: need, in: reply) {
            order.values[need.name] = value
            return try await goOn(&order)
        }
        return try await fillIn(&order, asked: (question, reply))
    }

    /// The next step of `order`, once what it waited for is known: its values,
    /// where the request hasn't been read for them, and then its card.
    private nonisolated(nonsending) func goOn(_ order: inout AskOrder) async throws -> AskOrderStep {
        order.isRead ? try await settle(&order) : try await fillIn(&order, asked: nil)
    }

    // MARK: The things

    /// Finds the things called `names` and gives them to `need`, or says or
    /// asks what stands in the way. An empty name is looked for in the whole
    /// request. The first can be one they `answered` with when asked, and is
    /// then looked for in that, as the others are in the request.
    private nonisolated(nonsending) func find(
        _ names: [String], for need: AskAnyNeed, in order: inout AskOrder, answered: String? = nil
    ) async -> AskOrderStep? {
        for (index, name) in names.enumerated() {
            order.names[need.name] = Array(names[index...])
            let said = index == 0 ? answered ?? order.request : order.request
            let found = await need.things(for: AskThingWords(name, in: said))
            let things = await able(found, for: need, in: order)
            switch things.count {
            case 0:
                // Said only of a name they wrote. One the model came up with
                // is as good as none.
                guard !AskMatching.says(name, in: said) else { return .unfound(name) }
                guard !need.isOptional else { break }
                return .asks(AskOrderQuestion(
                    subject: .value(need, of: order), text: need.question ?? AskOrderLines.which,
                    choices: Self.choices(among: Array(await thingsInTheThread(for: need, in: order).prefix(Self.maximumChoices)))
                ))
            case 1:
                if let step = await add(things[0], for: need, in: &order) { return step }
            case 2... where need.takesSeveral && Self.names(name, each: things):
                for thing in things {
                    if let step = await add(thing, for: need, in: &order) { return step }
                }
            default:
                return .asks(AskOrderQuestion(
                    subject: .value(need, of: order), text: things.count > Self.maximumChoices ? AskOrderLines.whichOfMany : AskOrderLines.which,
                    choices: Self.choices(among: Array(things.prefix(Self.maximumChoices)))
                ))
            }
        }
        order.names[need.name] = nil
        return nil
    }

    /// Whether `name` is a list of `things`, each by its title: "Emma and Dune",
    /// which an answer to "which one" is one name for. Two of one title aren't
    /// told apart by it.
    static func names(_ name: String, each things: [AskThing]) -> Bool {
        Set(things.map(\.title)).count == things.count && things.allSatisfy { AskMatching.isNamed($0.title, in: name) }
    }

    /// The app's things that a request names, as far as they tell whether it is for
    /// more than one change.
    struct NamedThings: Sendable {
        /// Each by its title, and no title twice.
        var things: [AskThing] = []
        /// Those of which the order is for one alone: none where it takes several.
        var single: [AskThing] = []
        /// Those of `single` that the pick took the order to be about, where that is
        /// more than one.
        var both: [AskThing] = []
        /// Those the pick took it to be about where it is for several at once, which
        /// have one card, and there is more than one.
        var together: [AskThing] = []
        /// Whether the order has no place for something they said: for a second one
        /// where it takes one, for one that isn't in what the pick wrote, "The
        /// Dispossessed is back, and pack the jacket", and for a day, a time or a
        /// length that the action has no use for, "turn on the daily pick and send it
        /// at 8 am".
        var leavesSomethingOut = false
    }

    /// What `request` names, beside an order for one of `meant`, the actions
    /// `pick` is for.
    ///
    /// Only a thing of the action's own kind is left out where it takes more than
    /// that: "lend Dune to Emma" has Emma for a name, and a note can say when.
    nonisolated(nonsending) func named(beside pick: AskPick, for meant: [AskAnyAction], in request: String) async -> NamedThings {
        var all: [String: [AskThing]] = [:]
        for need in actions.offerable.compactMap(\.subject) where all[need.thingKind] == nil {
            all[need.thingKind] = await need.things(for: AskThingWords("", in: request))
        }
        // A lookup can come back with more than is named, and a title can be a
        // part of another's: "Kind of Blue" for "leave Rumours and Blue out".
        var titles: Set<String> = []
        let things = AskMatching.named(in: request, among: all.values.flatMap(\.self)).filter { titles.insert($0.title).inserted }
        let kinds = Set(meant.compactMap(\.subject).map(\.thingKind))
        let own = Set(kinds.flatMap { all[$0] ?? [] }.map(\.title)), ofItsKind = things.filter { own.contains($0.title) }
        let takesSeveral = meant.contains { $0.subject?.takesSeveral == true }, single = takesSeveral ? [] : ofItsKind
        let canHoldAName = meant.contains { action in
            action.needs.contains { need in
                if case .text = need.kind { true } else { need.isThing && need.name != action.subject?.name }
            }
        }
        // "Go ahead and…" counts as the book too: it costs that request a form, and
        // not counted, "Go is back, and clear the history" would lose a change. And
        // "And Then There Were None" is the one with dots before it.
        let isOut = (canHoldAName ? ofItsKind : things).contains { thing in
            !AskMatching.isNamed(thing.title, in: pick.thing) && !AskMatching.says(thing.title, in: pick.thing)
        } || !canHoldAName && !meant.isEmpty
            && saysATime(Self.leavingOut(things.map(\.title) + [pick.thing], called: "", of: request, in: request), unusedBy: meant)
        let meantToo = AskMatching.named(in: pick.thing, among: ofItsKind), areSeveral = meantToo.count > 1
        return NamedThings(
            things: things, single: single, both: areSeveral && !takesSeveral && !pick.isFirstOfSeveral ? meantToo : [],
            together: areSeveral && takesSeveral ? meantToo : [], leavesSomethingOut: single.count > 1 || isOut
        )
    }

    /// Whether `text` has a day, a time or a length that none of `actions` takes.
    private func saysATime(_ text: String, unusedBy actions: [AskAnyAction]) -> Bool {
        let reader = reader(of: text), needs = actions.flatMap(\.needs)
        let takesHours = needs.contains { $0.kind == .time || $0.kind == .hours }, takesALength = actions.contains { !$0.lengths.isEmpty }
        return !takesHours && reader.words.hours(in: text) != .notSaid
            || !takesALength && reader.words.duration(in: text, now: reader.now) != .notSaid
            || !needs.contains { $0.kind == .day } && reader.words.date(in: text, now: reader.now) != .notSaid
    }

    /// The things the thread was last on, to choose from where the reader named
    /// none. "Give it four stars" is about one of them more often than not, and
    /// which is theirs to say.
    nonisolated(nonsending) func thingsInTheThread(for need: AskAnyNeed, in order: AskOrder) async -> [AskThing] {
        thread.isEmpty ? [] : await able(await need.things(for: AskThingWords("", in: thread)), for: need, in: order)
    }

    /// The names a form listed for `need`, less each that nobody wrote and
    /// nothing has. Where nothing has any of them, the thing the pick took it
    /// to be about, if the action needs one: a form can't tell what "it" is, and
    /// can list the verb of "pack it" for want of a name. Not where another of
    /// the action's needs has that thing: "put Dune on a shelf" names no shelf.
    private nonisolated(nonsending) func names(_ listed: [String], for need: AskAnyNeed, in order: AskOrder) async -> [String] {
        var (names, isAnyFound) = ([String](), false)
        for name in listed {
            let isFound = await !need.things(for: AskThingWords(name, in: order.request)).isEmpty
            if isFound || AskMatching.says(name, in: order.request) { names.append(name) }
            if isFound { isAnyFound = true }
        }
        let isTaken = order.action.needs.contains { other in
            other.isThing && other.name != need.name && (order.values[other.name] != nil || order.names[other.name]?.contains(order.thing) == true)
        }
        guard !isAnyFound, !isTaken, !order.thing.isEmpty, !need.isOptional else { return names }
        let isThePicks = await !need.things(for: AskThingWords(order.thing, in: order.request)).isEmpty
        return names.isEmpty || isThePicks ? [order.thing] : names
    }

    /// `things` less those the action refuses, unless it refuses them all,
    /// where the one it is refused for says why. "Dune is back" is about the
    /// Dune that was lent.
    nonisolated(nonsending) func able(_ things: [AskThing], for need: AskAnyNeed, in order: AskOrder) async -> [AskThing] {
        guard things.count > 1, case .thing = need.kind else { return things }
        var able: [AskThing] = []
        for thing in things where await refusal(of: order, about: [thing]) == nil { able.append(thing) }
        return able.isEmpty ? things : able
    }

    /// Why `order`'s action can't be done now to any of `things`, or with none
    /// of them why it can't be done at all; nil where it can.
    nonisolated(nonsending) func refusal(of order: AskOrder, about things: [AskThing]) async -> AskActionFailure? {
        guard let need = order.action.subject, !things.isEmpty else { return await actions.words.refusal(knowing: order.asRequest) }
        var first: AskActionFailure?
        for thing in things {
            var asked = order
            asked.values[need.name] = need.takesSeveral ? .list([thing.id]) : .text(thing.id)
            guard let refusal = await actions.words.refusal(knowing: asked.asRequest) else { return nil }
            first = first ?? refusal
        }
        return first
    }

    /// Gives `thing` to `need`, or says why the action can't be done to it.
    private nonisolated(nonsending) func add(_ thing: AskThing, for need: AskAnyNeed, in order: inout AskOrder) async -> AskOrderStep? {
        if case .things = need.kind {
            let ids = if case .list(let ids) = order.values[need.name] { ids } else { [String]() }
            order.values[need.name] = .list((ids + [thing.id]).uniqued())
        } else {
            order.values[need.name] = .text(thing.id)
        }
        order.titles.append(thing.title)
        order.names[need.name] = order.names[need.name].map { Array($0.dropFirst()) }.flatMap { $0.isEmpty ? nil : $0 }
        return await actions.words.refusal(knowing: order.asRequest).map { .says($0.line) }
    }

    /// Two things of one title are told apart by what else the app says of
    /// them, or by their place.
    static func choices(among things: [AskThing]) -> [AskOrderChoice] {
        let titles = things.map(\.title)
        let named = things.map { thing in
            guard titles.count(where: { $0 == thing.title }) > 1, let detail = thing.detail else { return thing.title }
            return "\(thing.title) (\(detail))"
        }
        return things.enumerated().map { index, thing in
            let place = named[...index].count { $0 == named[index] }
            return AskOrderChoice(title: place > 1 ? "\(named[index]) \(place.formatted())" : named[index], value: .text(thing.id))
        }
    }

    // MARK: The values

    /// Has the model fill in what `order` still needs, and reads it.
    ///
    /// A form that fails leaves its values unsaid, and the reader is asked for
    /// the first the action can't do without.
    private nonisolated(nonsending) func fillIn(
        _ order: inout AskOrder, asked: (question: AskOrderQuestion, reply: String)?
    ) async throws -> AskOrderStep {
        let open = order.open
        order.isRead = true
        order.unclear = [:]
        // A length, a time or a day is read by code from what the form has
        // copied. Where that is all there is to know, and the request can only
        // mean one, there is nothing left for a form to tell.
        let said = asked == nil ? values(saidIn: order, about: order.titles) : []
        guard said.count < open.count else {
            for (need, choice) in said { order.values[need.name] = choice.value }
            return try await settle(&order)
        }
        let need: AskAnyNeed? = if case .value(let need, _) = asked?.question.subject { need } else { nil }
        let reader = reader(of: [order.request, asked?.reply].compactMap(\.self).joined(separator: "\n"), asked: need?.name)
        var filled: GeneratedContent?
        do {
            filled = try await filler.fill(
                try AskValueForm(action: order.action, needs: open).form(),
                for: AskPickWords.valuePrompt(order.request, asked: asked?.question.text, answer: asked?.reply), deadline: deadline
            )
        } catch {
            try Task.checkCancellation()
            log.routing("an order's values couldn't be read: \(AskTriage.tag(for: error))")
        }
        for need in open where !need.isThing {
            switch filled.map({ reader.value(of: need, in: $0) }) {
            case .value(.text(let text)) where need.isText && need.name != reader.asked && Self.isNoValue(text, of: need, in: order): break
            case .value(let value):
                // One of a list is written as readily where they said none.
                guard try await isSaid(value, of: need, in: order, by: reader, asked: asked) else { break }
                order.values[need.name] = value
            case .unclear(let choices): order.unclear[need.name] = choices
            case .notSaid, nil: break
            }
        }
        // Asked for the way itself, they have just said it.
        if let way = open.first(where: { $0.kind == .onOff }), way.name != need?.name, case .flag(let isOn) = order.values[way.name],
           try await isReadAsTheOther(than: isOn, in: order, asked: asked) {
            order.values[way.name] = nil
            order.unclear[way.name] = AskValueReader.choices(for: way)
        }
        // Asked for what can be taken away, "nothing, take it off" is an answer.
        if let asked, let need, need.clearsWhenLeftOut, order.values[need.name] == nil, order.unclear[need.name] == nil,
           try await isTakenAway(need, in: order, asked: asked) { order.leftOut.insert(need.name) }
        // Something asked for in so many words, and answered in some that no
        // form made anything of, is those words.
        if let asked, let need, case .text(let limit) = need.kind, order.open.contains(where: { $0.name == need.name }), asked.reply.count <= limit {
            order.values[need.name] = .text(asked.reply)
        }
        // After every value, since one of these can end in a question, and all
        // the names before the first is looked for: the request isn't read
        // again once that is answered.
        for need in open where need.isThing {
            guard let filled else { break }
            let names = await names(reader.names(of: need, in: filled), for: need, in: order)
            if !names.isEmpty { order.names[need.name] = names }
        }
        for need in open where need.isThing {
            if let names = order.names[need.name], let step = await find(names, for: need, in: &order) { return step }
        }
        return try await settle(&order, asked: need?.name)
    }

    /// Whether `text`, which a form has for `need`, is no value of it: the name of
    /// the thing the order is about, or on one line the sentence that has that in
    /// it. "Chloé has Dune right now" is no borrower of Dune.
    ///
    /// It goes by what the model wrote beside what the app has. A name said a
    /// second time is a value, as in "call Dune Dune Messiah", and a note can have
    /// anything in it but the name alone.
    private static func isNoValue(_ text: String, of need: AskAnyNeed, in order: AskOrder) -> Bool {
        // What nothing was found by is no name: it can be the value itself.
        let names = order.titles.isEmpty ? [] : (order.titles + [order.thing]).filter { !$0.isEmpty }
        let isName = names.contains { AskMatching.isTitle($0, named: text) }
        guard isName || need.isShort else { return false }
        if isName || names.contains(where: { AskMatching.isNamed($0, in: text) }) {
            let name = names.first { AskMatching.isNamed($0, in: order.request) }
            return !AskMatching.says(text, in: name.map { AskMatching.leavingOut($0, onceOf: order.request) } ?? order.request)
        }
        return AskMatching.says(order.request, in: text)
    }

    /// Whether `value`, which a form has for `need`, was said at all. Only what is
    /// of a list and can be left out is in doubt, since a form writes one of a list
    /// as readily where they said none, or all of it: the request says it by its
    /// title, or one more form, of nothing else, has it too.
    private nonisolated(nonsending) func isSaid(
        _ value: AskActionValue, of need: AskAnyNeed, in order: AskOrder, by reader: AskValueReader,
        asked: (question: AskOrderQuestion, reply: String)?
    ) async throws -> Bool {
        guard need.isOptional, need.name != reader.asked else { return true }
        let (choices, ids): ([AskChoice], [String]) = switch (need.kind, value) {
        case (.choice(let choices), .text(let id)): (choices, [id])
        case (.choices(let choices), .list(let ids)): (choices, ids)
        default: ([], [])
        }
        let chosen = choices.filter { ids.contains($0.id) }
        guard !chosen.isEmpty, !chosen.contains(where: { AskMatching.says($0.title, in: reader.said) }) else { return true }
        // All there is to choose is what it writes where it was told nothing.
        guard chosen.count == 1 || chosen.count < choices.count else { return false }
        do {
            let form = try AskForm(
                choosing: choices.map(\.id) + [AskPickWords.none], by: AskPickWords.saidInstructions(for: order.action, need, choices), locale: locale
            )
            let id = try AskForm.chosen(in: try await filler.fill(
                form, for: AskPickWords.valuePrompt(order.request, asked: asked?.question.text, answer: asked?.reply), deadline: deadline
            ))
            return ids.contains(id)
        } catch {
            try Task.checkCancellation()
            log.routing("whether an order says its \(need.name) couldn't be told: \(AskTriage.tag(for: error))")
            return false
        }
    }

    /// Whether they want `need`, of which they said no value, taken away. One
    /// that can't be told says no, and the value is asked for.
    private nonisolated(nonsending) func isTakenAway(
        _ need: AskAnyNeed, in order: AskOrder, asked: (question: AskOrderQuestion, reply: String)? = nil
    ) async throws -> Bool {
        do {
            let form = try AskForm(
                choosing: [AskPickWords.change, AskPickWords.takeAway], by: AskPickWords.leavingOutInstructions(for: order.action, need), locale: locale
            )
            return try AskForm.chosen(in: try await filler.fill(
                form, for: AskPickWords.valuePrompt(order.request, asked: asked?.question.text, answer: asked?.reply), deadline: deadline
            )) == AskPickWords.takeAway
        } catch {
            try Task.checkCancellation()
            log.routing("whether an order takes its \(need.name) away couldn't be told: \(AskTriage.tag(for: error))")
            return false
        }
    }

    /// What becomes of each of `needs`, which are taken away when they are left
    /// out, where no value of them was said
    /// (`AskNeed.optional(_:clearsWhenLeftOut:)`): left out where they want that,
    /// or there is nothing of it now; what it is now where they said something
    /// else, another of them to take away included; and otherwise still to be
    /// asked for. A card's title says what it leaves out (`AskTitledOrder`), so no
    /// form is run for it.
    private nonisolated(nonsending) func keepOrLeaveOut(_ needs: [AskAnyNeed], in order: inout AskOrder, isTitle: Bool) async throws {
        guard !needs.isEmpty else { return }
        let now = await actions.words.start(for: order.asRequest).now
        func isNothingNow(_ need: AskAnyNeed) -> Bool { order.action.saysWhatIsNow && now?[need.name] == nil }
        for need in needs {
            if order.saysAChange, isNothingNow(need) {
                order.leftOut.insert(need.name)
            } else if !isTitle, try await isTakenAway(need, in: order) {
                order.leftOut.insert(need.name)
            }
        }
        // Only now is it known whether one of them was to be taken away.
        guard order.saysAChange else { return }
        for need in needs where !order.leftOut.contains(need.name) {
            if let value = now?[need.name], need.takes(value) {
                order.values[need.name] = value
            } else if isNothingNow(need) {
                order.leftOut.insert(need.name)
            }
        }
    }

    /// Whether a second reading has the switch in `order` the other way than
    /// `isOn`, so that which way is the reader's to say.
    ///
    /// The form with the values writes one way as readily where it guessed, as a
    /// pick writes an action (`AskPartPicker`), and a card for the wrong way
    /// looks like one for the right one. This asks for nothing but the way,
    /// beside what the setting does. It takes a generation, for an order that
    /// turns something on or off alone, and one that fails says nothing against
    /// the first. An action with two switches isn't read again: the words name
    /// one setting.
    private nonisolated(nonsending) func isReadAsTheOther(
        than isOn: Bool, in order: AskOrder, asked: (question: AskOrderQuestion, reply: String)?
    ) async throws -> Bool {
        guard order.action.needs.count(where: { $0.kind == .onOff }) == 1 else { return false }
        do {
            let form = try AskForm(
                choosing: [AskPickWords.turnOn, AskPickWords.turnOff], by: AskPickWords.wayInstructions(for: order.action), locale: locale
            )
            let way = try AskForm.chosen(in: try await filler.fill(
                form, for: AskPickWords.valuePrompt(order.request, asked: asked?.question.text, answer: asked?.reply), deadline: deadline
            ))
            return (way == AskPickWords.turnOn) != isOn
        } catch {
            try Task.checkCancellation()
            log.routing("whether an order turns something on or off couldn't be read again: \(AskTriage.tag(for: error))")
            return false
        }
    }

    /// The card, or what the reader is asked first.
    ///
    /// - Parameters:
    ///   - asked: the name of the value they were just asked for.
    ///   - isTitle: whether the request is the title of a card, which no form is
    ///     run for.
    private nonisolated(nonsending) func settle(_ order: inout AskOrder, asked: String? = nil, isTitle: Bool = false) async throws -> AskOrderStep {
        let unsaid = order.open.filter { $0.clearsWhenLeftOut && $0.name != asked && order.unclear[$0.name] == nil && order.names[$0.name] == nil }
        try await keepOrLeaveOut(unsaid, in: &order, isTitle: isTitle)
        for need in order.open
            where !need.isOptional || need.clearsWhenLeftOut || order.unclear[need.name] != nil || order.names[need.name] != nil {
            if let names = order.names[need.name] {
                if let step = await find(names, for: need, in: &order) { return step }
                continue
            }
            let choices = order.unclear[need.name].flatMap { $0.isEmpty ? nil : $0 } ?? AskValueReader.choices(for: need)
            return .asks(AskOrderQuestion(
                subject: .value(need, of: order), text: need.question ?? AskOrderLines.question(for: need),
                choices: Array(choices.prefix(Self.maximumChoices))
            ))
        }
        do {
            var card = try await actions.words.proposal(for: order.asRequest)
            if let line = await already(order) { return .says(line) }
            if order.isFirstOfSeveral, !order.isForSeveralThings { card.isFirstOfSeveral = true }
            return .card(card, about: order.titles)
        } catch let refusal as AskActionFailure {
            return .says(refusal.line)
        }
    }

    /// What to say of `order` where it turns something on or off that is so
    /// already, or nil where there is something to change, or the app doesn't
    /// say how it is (`AskAction.startingFrom(_:)`).
    ///
    /// It names the way it was read, so a reader who asked for the other sees
    /// that. A card never has the opposite of what is in force for that reason
    /// alone: it has what was read from the request.
    private nonisolated(nonsending) func already(_ order: AskOrder) async -> String? {
        // What it is about, a thing and which of its alerts, is no change.
        let said = order.changes
        let isOn = order.action.needs.lazy.filter { $0.kind == .onOff }.compactMap { need in
            if case .flag(let isOn) = said[need.name] { isOn } else { nil }
        }.first
        guard let isOn else { return nil }
        let now = await actions.words.valuesNow(for: order.asRequest)
        // One that is there and is to go is a change too.
        guard order.leftOut.allSatisfy({ now[$0] == nil }) else { return nil }
        return said.allSatisfy { now[$0.key] == $0.value } ? AskOrderLines.already(order.action.title, isOn: isOn) : nil
    }

    func reader(of said: String, asked: String? = nil) -> AskValueReader {
        AskValueReader(locale: locale, now: .now, said: said, asked: asked)
    }

    /// The first few titles of what can be done now.
    private nonisolated(nonsending) func possible() async -> [String] {
        let offerable = Set(actions.offerable.map(\.id))
        return await actions.words.offered().filter { offerable.contains($0.id) }.prefix(4).map(\.title)
    }
}

nonisolated extension AskAnyNeed {
    /// The kind of thing it is, or nothing for a value.
    var thingKind: String {
        switch kind {
        case .thing(let kind), .things(let kind, _): kind
        default: ""
        }
    }

    var takesSeveral: Bool { if case .things = kind { true } else { false } }

    var isThing: Bool {
        switch kind {
        case .thing, .things: true
        default: false
        }
    }
}

nonisolated private extension AskActionValue {
    /// The id a choice among things holds.
    var id: String { if case .text(let id) = self { id } else { "" } }
}

// MARK: - What it says

/// What the app says or asks where an order has no card yet, in the reader's
/// language. An app writes its own question for a value (`AskNeed.asking(_:)`)
/// and its own line for what it can't do (`AskUncoveredAction.line`).
nonisolated package enum AskOrderLines {
    static func notFound(_ name: String) -> String {
        String(localized: "Couldn't find “\(AskPrompt.clampQuestion(name))”.", bundle: #bundle,
               comment: "Answer in Ask when the reader asks the app to do something to one of their things, such as a book, and nothing they have is called that. The argument is the name as they wrote it.")
    }

    static var which: String {
        String(localized: "Which one do you mean?", bundle: #bundle,
               comment: "Answer in Ask when the reader asks the app to do something to one of their things and named none, or a name that fits more than one. Below it are the ones it can be, to choose from, or they type the name. \"One\" is a thing of the app's, such as a book, a service or a setting, so use a word or a gender that fits any.")
    }

    static var whichOfMany: String {
        String(localized: "Which one do you mean? There are more than these, so you can also type its full name.", bundle: #bundle,
               comment: "Answer in Ask when the reader asks the app to do something to one of their things and the name they used fits many of them. Below it are the first five, to choose from. \"One\" is a thing of the app's, such as a book, a service or a setting, so use a word or a gender that fits any.")
    }

    /// That a switch is the way it was asked to be.
    static func already(_ title: String, isOn: Bool) -> String {
        isOn
            ? String(localized: "“\(title)” is already on.", bundle: #bundle,
                     comment: "Answer in Ask when the reader asks the app to turn a setting on and it is on, so there is nothing to change. The argument is the setting's name as the app shows it, such as “Daily Pick”, in quotation marks: it can be a noun of any gender, a plural or a command, so word it to fit any.")
            : String(localized: "“\(title)” is already off.", bundle: #bundle,
                     comment: "Answer in Ask when the reader asks the app to turn a setting off and it is off, so there is nothing to change. The argument is the setting's name as the app shows it, such as “Daily Pick”, in quotation marks: it can be a noun of any gender, a plural or a command, so word it to fit any.")
    }

    static var didYouMean: String {
        String(localized: "Did you mean one of these?", bundle: #bundle,
               comment: "Answer in Ask when the reader asks the app to do something and it isn't clear which of the app's actions they want. Below it are two or three of them to choose from, each as a row such as “Mark as Lent: Dune”, and then “None of these”.")
    }

    static var didYouMeanThis: String {
        String(localized: "Did you mean this?", bundle: #bundle,
               comment: "Answer in Ask when the reader asks the app to do something and it isn't clear that they want the one action found for it. Below it is that action as a row to tap, such as “Mark as Lent: Dune”, and then “Not this one”.")
    }

    /// The last row under `count` actions to choose from.
    package static func none(of count: Int) -> String {
        guard count == 1 else {
            return String(localized: "None of these", bundle: #bundle,
                          comment: "The last row under “Did you mean one of these?” in Ask, after two or three of the app's actions, such as “Mark as Lent: Dune”: the reader wanted none of them, and the chat answers what they wrote instead.")
        }
        return String(localized: "Not this one", bundle: #bundle,
                      comment: "The last row under “Did you mean this?” in Ask, after one of the app's actions, such as “Mark as Lent: Dune”: the reader didn't want it, and the chat answers what they wrote instead.")
    }

    /// One of the actions to choose from, and the thing it would be done to.
    static func choice(_ action: String, about thing: String) -> String {
        String(localized: "\(action): \(thing)", bundle: #bundle,
               comment: "A row in Ask that offers one of the app's actions for one of the reader's things. The first argument is the action as the app's button says it, such as “Mark as Lent”, and the second the thing, such as the book “Dune”. Only the punctuation between them is translated.")
    }

    static var undo: String {
        String(localized: "To undo a change, use Undo on its card.", bundle: #bundle,
               comment: "Answer in Ask when the reader asks to undo a change they made in this chat. Each change is a card in the chat, and Undo is the button on it.")
    }

    static var nothingToUndo: String {
        String(localized: "There's no change in this chat to undo.", bundle: #bundle,
               comment: "Answer in Ask when the reader asks to undo what they did in this chat, and nothing they did in it can be undone, or all of it has been.")
    }

    static var undoThis: String {
        String(localized: "Undo this change", bundle: #bundle,
               comment: "Title of a card in Ask when the reader asks to undo the last thing they did in this chat. Below it is that one change as its own card named it, such as “Mark Dune as lent”, and then a button, Undo.")
    }

    static var undoThese: String {
        String(localized: "Undo these changes", bundle: #bundle,
               comment: "Title of a card in Ask when the reader asks to undo everything they did in this chat. Below it are the changes, one on each line, as their own cards named them, such as “Mark Dune as lent”, and then a button, Undo.")
    }

    static var undoButton: String {
        String(localized: "Undo", bundle: #bundle,
               comment: "Button on a card in Ask that names one or more changes the reader made in this chat: puts all of them back as they were. The word the system's own Edit menu uses.")
    }

    /// That it can't be done, and some of what can.
    static func cannot(_ possible: [String]) -> String {
        guard !possible.isEmpty else {
            return String(localized: "That can't be done in this chat.", bundle: #bundle,
                          comment: "Answer in Ask when the reader asks the app to do something the chat can't do.")
        }
        return String(localized: "That can't be done in this chat. Some of what can: \(quoted(possible)).", bundle: #bundle,
                      comment: "Answer in Ask when the reader asks the app to do something the chat can't do. The argument is a list of a few things it can do, each the label of a button in quotation marks, such as “Mark as Lent”, “Write a Review” and “Change Theme”.")
    }

    /// `lines` as a list, each in the quotation marks of the reader's language.
    package static func quoted(_ lines: [String]) -> String {
        let (opening, closing) = (Locale.current.quotationBeginDelimiter ?? "“", Locale.current.quotationEndDelimiter ?? "”")
        return lines.map { opening + $0 + closing }.formatted(.list(type: .and))
    }

    /// What to ask for `need`, where the app wrote nothing.
    static func question(for need: AskAnyNeed) -> String {
        switch need.kind {
        case .thing, .things, .choice, .choices: which
        case .onOff:
            String(localized: "On or off?", bundle: #bundle,
                   comment: "Question in Ask when the reader asks the app to change a setting that is on or off, and it isn't clear which they want.")
        case .number(let range, let isWhole):
            number(range, isWhole: isWhole)
        case .length, .lengthChoice:
            String(localized: "For how long?", bundle: #bundle,
                   comment: "Question in Ask when the reader asks the app to do something for a length of time, such as to mute something, and didn't say how long.")
        case .day:
            String(localized: "Which day?", bundle: #bundle,
                   comment: "Question in Ask when the reader asks the app to do something on a day, and didn't say which, or it could be more than one. Below it may be the dates it can be, to choose from.")
        case .time:
            String(localized: "At what time?", bundle: #bundle,
                   comment: "Question in Ask when the reader asks the app to do something at a time of day, and didn't say when, or it could be morning or evening. Below it may be the times it can be, to choose from.")
        case .hours:
            String(localized: "From when to when?", bundle: #bundle,
                   comment: "Question in Ask when the reader asks the app to do something between two times of day, such as to be quiet at night, and didn't say from when to when.")
        case .text:
            String(localized: "What should it say?", bundle: #bundle,
                   comment: "Question in Ask when the reader asks the app to write something down, such as a name or a note, and didn't say what.")
        }
    }

    private static func number(_ range: ClosedRange<Double>, isWhole: Bool) -> String {
        let style = FloatingPointFormatStyle<Double>.number.precision(isWhole ? .fractionLength(0) : .fractionLength(0...2))
        return String(localized: "What number, from \(range.lowerBound.formatted(style)) to \(range.upperBound.formatted(style))?", bundle: #bundle,
                      comment: "Question in Ask when the reader asks the app for something that takes a number, such as a rating, and gave none or one that is too low or too high. The arguments are the lowest and the highest number it can be.")
    }
}

#endif
