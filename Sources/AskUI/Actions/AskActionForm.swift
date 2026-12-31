#if os(iOS) || os(macOS) || os(visionOS)

import AskActions
import AskCore
import Foundation
import Observation

/// One of the app's actions being filled in by hand: what is chosen so far,
/// what the app refuses of it, and the way on to its card.
///
/// **The app is asked again at every step**, since a form can stay open while
/// what it is about changes under it: another window deletes the book, a
/// purchase takes the action off the list. So nothing here is trusted from when
/// the form opened, and the last word is the card's own check
/// (`AskActionList.proposal(for:)`).
@Observable
final class AskActionForm {
    /// The action as it was when it was chosen, which the form is drawn from.
    let action: AskAnyAction
    /// What the form asks for, in the action's order: every value it needs but
    /// a thing it can do without and the app doesn't list.
    let needs: [AskAnyNeed]
    /// What is chosen, by its need's name, as a request keeps it.
    private(set) var values: [String: AskActionValue] = [:]
    /// The things chosen, by their need's name, for the form to call by name.
    private(set) var things: [String: [AskThing]] = [:]
    /// Why one value won't do, by its need's name.
    var refusals: [String: String] { refused.merging(gone) { $1 } }
    /// Why the action can't be done with what is chosen, where no one value
    /// says it.
    private(set) var refusal: String?
    /// The card is being made, or is up: a second tap does nothing.
    private(set) var isGoingOn = false
    /// How often the form has been left, by which what was under way when it was
    /// goes no further.
    @ObservationIgnored private var timesLeft = 0

    /// What the app refuses of one value, by its need's name.
    private var refused: [String: String] = [:]
    /// What to say of a thing that went while the form was open, by its need's
    /// name, until another is chosen.
    private var gone: [String: String] = [:]
    /// The app has been asked about the thing chosen, or about what the form
    /// opened with: until it has, the other values are the last thing's.
    private(set) var isRead = false
    /// What the action would change, as it is now, as far as the form can show
    /// it.
    private var now: [String: AskActionValue] = [:]
    /// All of it, so that a value too long to show isn't taken for none. Nil
    /// where the app doesn't say (`AskActionList.allNow(for:)`).
    private var allNow: [String: AskActionValue]?
    /// What the app has to choose a text from, by its need's name, for the thing
    /// chosen (`AskActionList.choicesNow(for:)`).
    private var offered: [String: [AskChoice]] = [:]
    /// The names of what the reader chose, which nothing read later replaces.
    @ObservationIgnored private var chosen: Set<String> = []
    /// The app's actions as they are now.
    @ObservationIgnored private let actions: () -> AskChatActions?
    /// Puts the card on the thread, and says whether it is there.
    @ObservationIgnored private let offer: (AskProposal, [String]) async -> Bool

    init(
        _ action: AskAnyAction, from actions: @escaping () -> AskChatActions?,
        offer: @escaping (AskProposal, [String]) async -> Bool
    ) {
        self.action = action
        self.actions = actions
        self.offer = offer
        needs = action.needs.filter(\.canBeFilledIn)
        for need in needs where !need.isOptional { values[need.name] = need.kind.opensOn }
    }

    /// The one thing the action needs, where it needs no more: choosing it is
    /// all there is to do.
    var onlyThing: AskAnyNeed? {
        guard needs.count == 1, let need = needs.first, !need.isOptional, case .thing = need.kind else { return nil }
        return need
    }

    /// How the form asks for `need`: as its kind says, or as one of a few where
    /// the app has some for the thing chosen. What is there now stays among
    /// them, though the app would offer it no more.
    func kind(of need: AskAnyNeed) -> AskNeedKind {
        guard let offered = offered[need.name] else { return need.kind }
        guard case .text(let now) = now[need.name], !offered.contains(where: { $0.id == now }) else { return .choice(offered) }
        return .choice(offered + [AskChoice(now, now)])
    }

    // MARK: - Choosing

    /// Chooses `value`, or nothing, for the need of this name.
    func choose(_ value: AskActionValue?, for name: String) {
        guard values[name] != value else { return }
        chosen.insert(name)
        values[name] = value
        refused[name] = nil
        gone[name] = nil
        refusal = nil
        if let need = needs.first(where: { $0.name == name }), whatIsNowDepends(on: need) { isRead = false }
    }

    /// Whether another choice for `need` can change what the action starts from
    /// (`AskAction.startingFrom(_:)`): its first value, or a thing. Not text,
    /// which changes with each key.
    private func whatIsNowDepends(on need: AskAnyNeed) -> Bool {
        if case .text = need.kind { return false }
        return needs.count > 1 && (need.kind.isThing || need.name == action.needs.first?.name)
    }

    /// Chooses these things for the need of this name: the one, or all of
    /// several.
    func choose(_ things: [AskThing], for need: AskAnyNeed) {
        self.things[need.name] = things
        choose(need.kind.value(of: things), for: need.name)
    }

    /// Adds `thing` to several, or takes it out again.
    func toggle(_ thing: AskThing, for need: AskAnyNeed) {
        let chosen = things[need.name] ?? []
        choose(chosen.contains { $0.id == thing.id } ? chosen.filter { $0.id != thing.id } : chosen + [thing], for: need)
    }

    /// The ids chosen for a need that takes several of a list.
    func chosenIDs(for need: AskAnyNeed) -> [String] {
        if case .list(let ids) = values[need.name] { ids } else { [] }
    }

    /// Adds `choice` to those of `choices` chosen, or takes it out again, in the
    /// list's own order: the same ones always read the same, whichever was
    /// chosen first.
    func toggle(_ choice: AskChoice, of choices: [AskChoice], for need: AskAnyNeed) {
        let chosen = chosenIDs(for: need)
        let ids = choices.map(\.id).filter { chosen.contains($0) != ($0 == choice.id) }
        choose(ids.isEmpty ? nil : .list(ids), for: need.name)
    }

    // MARK: - What the app says of it

    /// Reads what the action would change, for the values the reader hasn't
    /// chosen, and what the app refuses of those there are. The form asks each
    /// time one changes.
    func settle() async {
        guard let list = actions()?.list else { return }
        let read = request
        let allNow = await list.allNow(for: read)
        let now = (allNow ?? [:]).filter { name, value in needs.contains { $0.name == name && $0.takes(value) } }
        let thingsNow = await things(in: now)
        let offered = await list.choicesNow(for: read)
        guard !Task.isCancelled, read == request else { return }
        (self.now, self.allNow) = (now, allNow)
        self.offered = offered
        letGoOfWhatIsntOffered()
        for need in needs where !chosen.contains(need.name) {
            if need.kind.isThing {
                things[need.name] = thingsNow[need.name]
                values[need.name] = need.kind.value(of: thingsNow[need.name] ?? [])
            } else {
                let value = now[need.name] ?? (need.isOptional ? nil : need.kind.opensOn)
                if values[need.name] != value { values[need.name] = value }
            }
        }

        let asked = request
        var found: [String: String] = [:]
        // With nothing chosen, what is refused is the action, and no value's.
        if await list.refusal(knowing: AskActionRequest(action: action.id)) == nil {
            for need in needs {
                // One it can't be at all is the form's to say, not the app's.
                guard let value = asked.values[need.name], need.takes(value) else { continue }
                found[need.name] = await list.refusal(knowing: AskActionRequest(action: action.id, values: [need.name: value]))?.line
            }
        }
        let fits = needs.allSatisfy { need in asked.values[need.name].map(need.takes) ?? true }
        let whole = found.isEmpty && fits ? await list.refusal(knowing: asked)?.line : nil
        // What was chosen since is asked about by its own reading.
        guard !Task.isCancelled, asked == request else { return }
        if refused != found { refused = found }
        if refusal != whole { refusal = whole }
        if !isRead { isRead = true }
    }

    /// Forgets a choice the reader made for the last thing and can't make for
    /// this one.
    private func letGoOfWhatIsntOffered() {
        for need in needs where offered[need.name] != nil && chosen.contains(need.name) {
            guard case .choice(let choices) = kind(of: need), case .text(let id) = values[need.name] else { continue }
            if !choices.contains(where: { $0.id == id }) { chosen.remove(need.name) }
        }
    }

    /// The things among `values`, by their need's name, as the app lists them
    /// now: only their names say on screen which they are.
    private func things(in values: [String: AskActionValue]) async -> [String: [AskThing]] {
        var things: [String: [AskThing]] = [:]
        for need in needs where need.kind.isThing && !chosen.contains(need.name) {
            let ids = switch values[need.name] {
            case .text(let id): [id]
            case .list(let ids): ids
            default: [String]()
            }
            guard !ids.isEmpty else { continue }
            let listed = await need.things()
            things[need.name] = ids.compactMap { id in listed.first { $0.id == id } }
        }
        return things
    }

    /// Whether the card can be asked for: everything the action can't do
    /// without is there, nothing is refused, and it would change something.
    var canGoOn: Bool { !isGoingOn && isReady }

    private var isReady: Bool {
        isRead && refused.isEmpty && refusal == nil && !changesNothing
            && needs.allSatisfy { need in values[need.name].map(need.takes) ?? need.isOptional }
    }

    /// Everything the app says it would change reads so already, where there is
    /// nothing now and nothing is chosen among it.
    private var changesNothing: Bool {
        guard let allNow else { return false }
        return needs.allSatisfy { need in
            // The thing it is done to isn't among what it changes.
            allNow[need.name] == values[need.name] || allNow[need.name] == nil && need.kind.isThing && !need.isOptional
        }
    }

    private var request: AskActionRequest { AskActionRequest(action: action.id, values: values) }

    // MARK: - Going on

    /// Puts the action's card on the thread, or says here why there is none:
    /// a thing gone since it was chosen, or what the action's own check says.
    ///
    /// - Parameter settlingFirst: whether the app has yet to be asked about what
    ///   is chosen, as where a tap on a thing is all there was to do.
    /// - Returns: whether the card is there, and so is the reader. One who left
    ///   while it was being made gets none, and one who left as it went up is
    ///   led nowhere by it.
    func goOn(settlingFirst: Bool = false) async -> Bool {
        guard !isGoingOn, settlingFirst || canGoOn else { return false }
        let timesLeft = timesLeft
        isGoingOn = true
        if settlingFirst { await settle() }
        var isThere = false
        if timesLeft == self.timesLeft, isReady { isThere = await putTheCardUp(unlessLeftSince: timesLeft) }
        guard timesLeft == self.timesLeft else { return false }
        if !isThere { isGoingOn = false }
        return isThere
    }

    private func putTheCardUp(unlessLeftSince timesLeft: Int) async -> Bool {
        for need in needs {
            guard let chosen = things[need.name], !chosen.isEmpty else { continue }
            let there = Set(await need.things().map(\.id))
            guard timesLeft == self.timesLeft else { return false }
            guard let gone = chosen.first(where: { !there.contains($0.id) }) else { continue }
            choose(chosen.filter { there.contains($0.id) }, for: need)
            self.gone[need.name] = AskActionLines.gone(gone.title)
            return false
        }
        do {
            let card = try await (actions()?.list ?? AskActionList {}).proposal(for: request)
            // The app can take a while to answer, and the reader can have left.
            guard timesLeft == self.timesLeft else { return false }
            return await offer(card, needs.flatMap { things[$0.name] ?? [] }.map(\.title))
        } catch {
            guard timesLeft == self.timesLeft else { return false }
            refusal = (error as? AskActionFailure ?? AskActionFailure()).line
            return false
        }
    }

    /// The reader has gone back from the page they went on from, or closed the
    /// list: no card comes of what was under way, and the form can be gone on
    /// with again.
    func leave() {
        timesLeft += 1
        isGoingOn = false
    }

    // MARK: - The things to choose from

    /// A thing the reader can choose, or can't, and why.
    nonisolated struct Candidate: Identifiable, Equatable {
        let thing: AskThing
        let refusal: String?

        var id: String { thing.id }
    }

    /// The things `need` can be, those the action can be done to first.
    func candidates(for need: AskAnyNeed) async -> [Candidate] {
        guard let list = actions()?.list else { return [] }
        return await Self.candidates(for: need, of: action.id, in: list)
    }

    /// The most things asked about one by one before they are shown. Past it a
    /// thing is asked about once it is chosen.
    nonisolated private static let mostAskedAbout = 500

    /// Off the main actor, since the app is asked about each of them.
    @concurrent nonisolated private static func candidates(for need: AskAnyNeed, of action: String, in list: AskActionList) async -> [Candidate] {
        let things = await need.things()
        guard things.count <= mostAskedAbout else { return things.map { Candidate(thing: $0, refusal: nil) } }
        var able: [Candidate] = [], refused: [Candidate] = []
        for thing in things {
            guard !Task.isCancelled, let value = need.kind.value(of: [thing]) else { break }
            let refusal = await list.refusal(knowing: AskActionRequest(action: action, values: [need.name: value]))
            if let refusal {
                refused.append(Candidate(thing: thing, refusal: refusal.line))
            } else {
                able.append(Candidate(thing: thing, refusal: nil))
            }
        }
        return able + refused
    }
}

/// By identity: one form, whatever is chosen in it.
extension AskActionForm: nonisolated Hashable {
    nonisolated static func == (lhs: AskActionForm, rhs: AskActionForm) -> Bool { lhs === rhs }

    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

nonisolated extension AskNeedKind {
    /// These things as a request keeps them, or nil for none.
    func value(of things: [AskThing]) -> AskActionValue? {
        guard let first = things.first else { return nil }
        return if case .things = self { .list(things.map(\.id)) } else { .text(first.id) }
    }

    /// What a control for it shows before the reader has touched it, so what is
    /// on screen is what goes on the card. Nil for one that shows nothing
    /// chosen: a thing, a choice, text, or a number to type, whose lowest is
    /// seldom the one meant, and is a price of nothing.
    var opensOn: AskActionValue? {
        switch self {
        case .onOff: .flag(true)
        case .number(let range, let isWhole): AskNeedControl.isStepped(range, isWhole: isWhole) ? .number(range.lowerBound) : nil
        case .length(let range): .length(AskLengthUnit.opensOn(range))
        case .day: .text(AskDay(.now).description)
        case .time: .text(AskClockTime.nextHour.description)
        case .hours: .text(AskHours(from: .nextHour, until: AskClockTime(minutes: AskClockTime.nextHour.minutes + 8 * 60)).description)
        default: nil
        }
    }
}

nonisolated extension AskClockTime {
    /// The next full hour, where a time to choose opens.
    static var nextHour: AskClockTime {
        AskClockTime(minutes: (Calendar.current.component(.hour, from: .now) + 1) * 60)
    }
}

#endif
