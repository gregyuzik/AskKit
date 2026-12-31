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
    /// What the form opens on, as far as it can show it: what is there now, or
    /// what the app suggests where nothing is.
    private var opening: [String: AskActionValue] = [:]
    /// What is there now, all of it, so that a value too long to show isn't
    /// taken for none, and never what is only suggested. Nil where the app
    /// doesn't say, or couldn't (`AskActionList.start(for:)`).
    private var inForce: [String: AskActionValue]?
    /// What the app has to choose a text from, by its need's name, for the thing
    /// chosen (`AskActionList.choicesNow(for:)`).
    private var offered: [String: [AskChoice]] = [:]
    /// The names of what the reader chose, which nothing read later replaces.
    private var chosen: Set<String> = []
    /// The value that changed last is typed, so the next key may follow at once.
    @ObservationIgnored private(set) var isBeingTyped = false
    /// The app's actions as they are now.
    @ObservationIgnored private let actions: () -> AskChatActions?
    /// Puts the card on the thread, and says whether it is there.
    @ObservationIgnored private let offer: (AskProposal, [String]) async -> Bool

    /// - Parameter request: what the reader has said of it already, which the
    ///   form opens on as if they had chosen it there.
    init(
        _ action: AskAnyAction, saying request: AskActionRequest? = nil, from actions: @escaping () -> AskChatActions?,
        offer: @escaping (AskProposal, [String]) async -> Bool
    ) {
        self.action = action
        self.actions = actions
        self.offer = offer
        needs = action.needs.filter(\.canBeFilledIn)
        for need in needs {
            if let said = request?.values[need.name] {
                values[need.name] = said
                chosen.insert(need.name)
            } else if !need.isOptional {
                values[need.name] = need.kind.opensOn
            }
        }
    }

    /// The one thing the action needs, where it needs no more: choosing it is
    /// all there is to do.
    var onlyThing: AskAnyNeed? {
        guard needs.count == 1, let need = needs.first, !need.isOptional, case .thing = need.kind else { return nil }
        return need
    }

    /// How the form asks for `need`: as its kind says, or as one of a few where
    /// the app has some for the thing chosen. What the form opened on stays among
    /// them, though the app would offer it no more.
    func kind(of need: AskAnyNeed) -> AskNeedKind {
        guard let offered = offered[need.name] else { return need.kind }
        guard case .text(let text) = opening[need.name], !offered.contains(where: { $0.id == text }) else { return .choice(offered) }
        return .choice(offered + [AskChoice(text, text)])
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
        guard let need = needs.first(where: { $0.name == name }) else { return }
        isBeingTyped = need.kind.isText
        if formStartsAnew(with: need) {
            isRead = false
            letGoOfWhatWasCleared()
        }
    }

    /// Whether another choice for `need` can change what the rest of the form
    /// opens on (`AskAction.startingFrom(_:)`), or what it offers: one the
    /// action is about, its first value, or a thing. A first text the app reads
    /// nothing for isn't, since it changes with each key.
    private func formStartsAnew(with need: AskAnyNeed) -> Bool {
        if action.startsAfter.contains(need.name) { return true }
        return needs.count > 1 && !need.kind.isText && (need.kind.isThing || need.name == action.needs.first?.name)
    }

    /// Forgets what the reader left empty of the rest: it was cleared of what
    /// they were on, and would clear what the next one has, unseen.
    private func letGoOfWhatWasCleared() {
        chosen = chosen.filter { values[$0] != nil || action.startsAfter.contains($0) }
    }

    /// Chooses these things for the need of this name: the one, or all of
    /// several.
    func choose(_ things: [AskThing], for need: AskAnyNeed) {
        self.things[need.name] = things
        // None is a choice too, where the form showed none for want of what is
        // there.
        chosen.insert(need.name)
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

    /// Reads what the action would change, or what the app suggests, for the
    /// values the reader hasn't chosen, and what the app refuses of those there
    /// are. The form asks each time one changes.
    func settle() async {
        guard let list = actions()?.holding(action.id) else { return }
        await nameWhatWasSaid()
        guard !Task.isCancelled else { return }
        let read = request
        let (inForce, suggested) = await list.start(for: read)
        let opening = action.fitting(inForce ?? [:]).merging(action.fitting(suggested)) { now, _ in now }
        let openingThings = await things(in: opening)
        let offered = await list.choicesNow(for: read)
        guard !Task.isCancelled, read == request else { return }
        (self.opening, self.inForce) = (opening, inForce)
        self.offered = offered
        letGoOfWhatIsntOffered()
        for need in needs where !chosen.contains(need.name) {
            if need.kind.isThing {
                things[need.name] = openingThings[need.name]
                values[need.name] = need.kind.value(of: openingThings[need.name] ?? [])
            } else {
                let value = opening[need.name] ?? (need.isOptional ? nil : need.kind.opensOn)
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

    /// Finds the things the form was opened on, which it has by their ids: one
    /// the app no longer lists is nothing chosen.
    private func nameWhatWasSaid() async {
        for need in needs where need.kind.isThing && chosen.contains(need.name) && things[need.name] == nil {
            let ids = Self.ids(in: values[need.name]), listed = await need.things()
            guard !Task.isCancelled, things[need.name] == nil else { return }
            choose(ids.compactMap { id in listed.first { $0.id == id } }, for: need)
        }
    }

    /// The things a value names.
    private static func ids(in value: AskActionValue?) -> [String] {
        switch value {
        case .text(let id): [id]
        case .list(let ids): ids
        default: []
        }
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
            let ids = Self.ids(in: values[need.name])
            guard !ids.isEmpty else { continue }
            let listed = await need.things()
            things[need.name] = ids.compactMap { id in listed.first { $0.id == id } }
        }
        return things
    }

    /// Whether the card can be asked for: everything the action can't do
    /// without is there, nothing is refused, and it would change something the
    /// reader can see.
    var canGoOn: Bool { !isGoingOn && isReady }

    private var isReady: Bool {
        isRead && refused.isEmpty && refusal == nil && !changesNothing && !clearsWhatIsUnseen
            && needs.allSatisfy { need in values[need.name].map(need.takes) ?? need.isOptional }
    }

    /// Everything the action would change reads so already, where the app says
    /// how that is now: an empty form where nothing is there, or where what is
    /// there couldn't be read, is no order to clear it. Whatever else it is
    /// about, a thing and which of its fields, isn't among what it changes.
    private var changesNothing: Bool {
        guard action.saysWhatIsNow else { return false }
        return needs.allSatisfy { action.startsAfter.contains($0.name) || inForce?[$0.name] == values[$0.name] }
    }

    /// There is something now that the form can't show, such as a text longer
    /// than the action takes, and the reader hasn't said what becomes of it.
    private var clearsWhatIsUnseen: Bool {
        needs.contains { values[$0.name] == nil && inForce?[$0.name] != nil && !chosen.contains($0.name) }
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
            let card = try await (actions()?.holding(action.id) ?? AskActionList {}).proposal(for: request)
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
        guard let list = actions()?.holding(action.id) else { return [] }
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
    var isText: Bool { if case .text = self { true } else { false } }

    /// These things as a request keeps them, or nil for none.
    func value(of things: [AskThing]) -> AskActionValue? {
        guard let first = things.first else { return nil }
        return if case .things = self { .list(things.map(\.id)) } else { .text(first.id) }
    }

    /// What a control for it shows before the reader has touched it, so what is
    /// on screen is what goes on the card. Nil for one that shows nothing
    /// chosen: a thing, a choice, text, or a number, whose lowest is seldom the
    /// one meant: one star, or a price of nothing.
    var opensOn: AskActionValue? {
        switch self {
        case .onOff: .flag(true)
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
