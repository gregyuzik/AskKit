#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation
import Synchronization

/// An order a reader wrote word for word as the app has it on the card: which,
/// with what it says of the values the action needs.
nonisolated struct AskTitledOrder: Sendable {
    nonisolated enum What: Sendable {
        /// The chat's last change undone, or all of them.
        case undo(everything: Bool)
        /// One of the app's actions, about none of its things or about one. About
        /// more only for an action that takes several, where the request names them
        /// one after another (`AskJoinedTitles`).
        case action(AskOrder, about: (need: AskAnyNeed, things: [AskThing])?)
    }

    let what: What

    /// What the pick calls it.
    var name: String {
        switch what {
        case .undo(let everything): everything ? AskPickWords.undoAll : AskPickWords.undo
        case .action(let order, _): order.action.name
        }
    }
}

/// What a request comes to by the titles of the app's cards.
nonisolated enum AskTitledRequest: Sendable {
    case order(AskTitledOrder)
    /// A few orders, each as a request of its own in the reader's words
    /// (`AskJoinedTitles`).
    case several([String])
}

/// Tells whether a request is the title of one card, and nothing besides, with
/// no model (`AskChatActions.readsTitles`).
///
/// **It knows no words.** What a request is held to is what the app itself would
/// write on the card, in whatever language it is running in: the card's title
/// for a thing (`summary:`), the one it has for the thing alone
/// (`AskAction.titled(_:)`), the title of an action that needs nothing, and the
/// chat's own "Undo". So it takes nothing from the model that house rule 7
/// leaves to it: with one word more, or one fewer, the model reads the request.
/// Where a value goes in the sentence is the app's text's to say too, in each
/// language.
///
/// **One action and one thing, or none.** Two that could be meant, a name two
/// things have, and a thing the app's lookup isn't sure of are all left to the
/// model, and so is a question mark at the end. What is wrong here looks like an
/// order understood at once.
///
/// **A value is read by what reads it anywhere** (`AskTimeWords`): a length, a
/// day, a time or a number, where the request can only mean one, and where the
/// words around it are the app's own. "Mute Dune in 2 hours" isn't the "Mute for
/// 2 Hours" on its button.
nonisolated struct AskTitleReader: Sendable {
    let desk: AskOrderDesk
    private let request: String
    /// The same with the full-width commas it was typed with.
    private let typed: String
    /// The same with each comma full-width, whichever was typed, where one could be in
    /// the name of a thing: the app's lookup tells it from a plain one.
    private let inWideCommas: String?
    private let progress: AskTitleProgress
    /// The request as it is compared (`AskPlainTitle`).
    private let plain: String
    private let values: AskValueReader
    /// The request up to each of its words, as it is compared, with what is left
    /// of it there.
    private let openings: [(plain: String, rest: String)]
    /// The request up to each of its characters, as it is compared, with a place
    /// after it. Empty where no title has one.
    private let befores: [(plain: String, end: String.Index)]

    /// The longest request looked at: a title of a few words, and a name.
    static let longest = 200
    /// How long looking may take, with the app's lookups in it. Every request
    /// waits for it, and one that isn't told by then is the model's.
    static let limit = Duration.seconds(1)
    /// How long it may take where little of it is left when that has passed, as on a
    /// busy device (`AskTitleProgress`).
    static let longestLimit = Duration.seconds(3)
    /// The most cards one action is tried as. One with more choices than that
    /// is the model's to read.
    private static let maximumCards = 64

    /// Nil for a request that is no title whatever the app has: a question, by
    /// its mark, and one too long for it.
    ///
    /// - Parameter progress: what is told how far looking has come.
    init?(desk: AskOrderDesk, request: String, progress: AskTitleProgress = AskTitleProgress()) {
        guard request.count <= Self.longest else { return nil }
        plain = AskPlainTitle.of(request)
        guard !plain.isEmpty, !AskPlainTitle.asks(plain) else { return nil }
        self.desk = desk
        // An app's lookup tells a full-width letter from a plain one, and the
        // folding leaves the space.
        let parts = request.split(separator: "，", omittingEmptySubsequences: false).map { part in
            part.folding(options: .widthInsensitive, locale: nil).replacing("\u{3000}", with: " ")
        }
        let request = parts.joined(separator: ",")
        (self.request, typed) = (request, parts.joined(separator: "，"))
        let canHaveOne = parts.count > 1 || request.contains(",") && request.contains(where: AskScripts.writesWordsWithoutSpaces)
        inWideCommas = canHaveOne ? request.replacing(",", with: "，") : nil
        self.progress = progress
        values = desk.reader(of: "")
        openings = Self.cuts(in: request).filter(\.isStart).dropFirst().map { cut in
            (AskPlainTitle.of(String(request[..<cut.index]), keepsStop: true), String(request[cut.index...]))
        }
        // Quotation marks alone, which would be a title with nothing in it.
        .filter { !$0.0.isEmpty }
        befores = desk.actions.words.actions.contains { !$0.titledValue.isEmpty }
            ? request.indices.map { (AskPlainTitle.of(request[..<$0] + Self.place), $0) } : []
    }

    /// Whether a request can be a few titles, one after another.
    enum Several: Sendable {
        case never
        /// Where each is a card with nothing more to say. The answer to a question is
        /// a model's to read, and no model reads this reader's orders.
        case whereNothingIsLeftToAsk
        case always
    }

    /// What the request is by its titles, or nil where it is none, or could be
    /// another.
    nonisolated(nonsending) func request(reading several: Several) async -> AskTitledRequest? {
        var named: [String: [AskThing]] = [:]
        switch await found(naming: &named) {
        case .one(let order): return .order(order)
        case .none where several != .never:
            return await AskJoinedTitles(desk: desk, request: typed, named: named, progress: progress)?.request(canAsk: several == .always)
        case .none, .unsure: return nil
        }
    }

    /// The order the request is, or nil where it is none, or could be another.
    nonisolated(nonsending) func order() async -> AskTitledOrder? {
        var named: [String: [AskThing]] = [:]
        return if case .one(let order) = await found(naming: &named) { order } else { nil }
    }

    /// What was found: nothing, one order, or more than one that could be meant, a
    /// name that the app's lookup isn't sure of among it.
    enum Found: Sendable { case none, one(AskTitledOrder), unsure }

    /// The one order the request is the title of.
    ///
    /// - Parameter named: what the request names, by the kind of thing, or a longer
    ///   one that it is a part of. Left with what the app's lookups found here.
    nonisolated(nonsending) func found(naming named: inout [String: [AskThing]]) async -> Found {
        var found: [AskTitledOrder] = []
        if [AskOrderLines.undoButton, AskOrderLines.undoThis].contains(where: isSaid) { found.append(AskTitledOrder(what: .undo(everything: false))) }
        if isSaid(AskOrderLines.undoThese) { found.append(AskTitledOrder(what: .undo(everything: true))) }
        // What the request names, by the kind of thing. Each of the app's lookups
        // reads all there are, so those of one kind are looked for once, and again
        // only for an action that knows its title without one, and has it here.
        for action in desk.actions.offerable {
            guard let need = action.subject else {
                found += await cards(of: action, about: nil)
                if found.count > 1 { return .unsure }
                continue
            }
            let kind = need.thingKind
            var things = named[kind] ?? []
            if named[kind] == nil || things.isEmpty && fits(action) {
                things = await progress.lookingUp { await need.things(for: AskThingWords("", in: request)) }
                if let inWideCommas {
                    things = (things + (await progress.lookingUp { await need.things(for: AskThingWords("", in: inWideCommas)) })).uniqued()
                }
            }
            named[kind] = things
            for thing in things {
                let cards = await cards(of: action, about: (need, thing))
                guard !cards.isEmpty else { continue }
                found += cards
                progress.hasATitle()
                // By its name, the lookup has to have this one and no other.
                let sure = await progress.lookingUp { await need.things(for: AskThingWords(thing.title, in: request)) }
                guard found.count == 1, sure.map(\.id) == [thing.id] else { return .unsure }
            }
        }
        return found.count > 1 ? .unsure : found.first.map(Found.one) ?? .none
    }

    // MARK: - One action

    private typealias About = (need: AskAnyNeed, thing: AskThing)

    /// The cards of `action`, about one thing or about none, that the request is
    /// the title of.
    private nonisolated(nonsending) func cards(of action: AskAnyAction, about: About?) async -> [AskTitledOrder] {
        let known: [String: AskActionValue] = about.map { [$0.need.name: $0.need.takesSeveral ? .list([$0.thing.id]) : .text($0.thing.id)] } ?? [:]
        let open = action.needs.filter { $0.name != about?.need.name }
        func orders(_ all: [[String: AskActionValue]], isWhole: Bool = false) -> [AskTitledOrder] {
            all.uniqued().map { values in
                var order = AskOrder(action: action, request: request, isFirstOfSeveral: false)
                order.values = values.filter { known[$0.key] == nil }
                // All that its card says is what they want of it, "Stars: none"
                // among it.
                if isWhole { order.leftOut = Set(open.filter { $0.clearsWhenLeftOut && values[$0.name] == nil }.map(\.name)) }
                order.isRead = true
                return AskTitledOrder(what: .action(order, about: about.map { ($0.need, [$0.thing]) }))
            }
        }

        // What its card says, with each value it needs that code can know.
        let needed = open.filter { !$0.isOptional }
        let whole = needed.reduce(into: [known]) { all, need in all = adding(possible(need, beside: about), of: need, to: all) }
        var said: [[String: AskActionValue]] = []
        for values in whole where await isTitle(ofCardWith: values, of: action, about: about) { said.append(values) }
        guard said.isEmpty else { return orders(said, isWhole: true) }
        // With one of those it can do without.
        for need in open where need.isOptional {
            for values in adding(possible(need, beside: about), of: need, to: whole)
            where await isTitle(ofCardWith: values, of: action, about: about) { said.append(values) }
        }
        guard said.isEmpty else { return orders(said, isWhole: true) }

        // What the app calls it with one value more, or turned on or off.
        said += placed(in: action, about: about).map { known.merging($0) { $1 } }

        // What it is called with no more than its thing, and where it needs none
        // its button. What else the action needs is then asked for, unless it is
        // what the request ends with.
        let titles = about.map { about in action.titled.map { $0(about.thing.title) }.filter { names(about.thing, $0) } }
            ?? (needed.isEmpty ? [action.title] : [])
        if titles.contains(where: isSaid) { return orders(said + [known]) }
        if about != nil { for title in titles { said += await ending(title, with: known, of: action, in: open) } }
        for values in whole {
            guard let title = await action.summary(with: values), about.map({ names($0.thing, title) }) ?? true else { continue }
            said += await ending(title, with: values, of: action, in: open)
        }
        return orders(said)
    }

    /// The values `action`'s own titles for one have in the request, or for a
    /// switch those it is a title of.
    private func placed(in action: AskAnyAction, about: About?) -> [[String: AskActionValue]] {
        if !action.titledSwitch.isEmpty, let need = action.needs.first(where: { $0.kind == .onOff }) {
            return action.titledSwitch.flatMap { [($0.on, true), ($0.off, false)] }.filter { isSaid($0.0) }.map { [need.name: .flag($0.1)] }
        }
        guard action.placeable.count == 1, let need = action.placeable.first else { return [] }
        let name = about?.thing.title ?? ""
        return action.titledValue.flatMap { titled -> [AskActionValue] in
            // One can be written for some of the choices alone, and say nothing for the
            // place.
            if case .choice(let choices) = need.kind {
                return choices.filter { choice in
                    let title = titled(name, choice.title)
                    return isSaid(title) && about.map { names($0.thing, title) } ?? true
                }
                .map { .text($0.id) }
            }
            let title = titled(name, Self.place)
            guard about.map({ names($0.thing, title) }) ?? true else { return [] }
            return words(at: title).compactMap { words in
                guard let value = value(of: need, in: words) else { return values.writtenLength(of: need, in: words) }
                return frame(of: value, for: need, in: words, isTyped: true) == Self.place ? value : nil
            }
        }
        .uniqued().map { [need.name: $0] }
    }

    /// What the request has where `title` has the place, and everything round it
    /// as `title` does.
    private func words(at title: String) -> [String] {
        // What breaks off is no title.
        guard !plain.hasSuffix("..") else { return [] }
        return AskPlainTitle.typed(AskPlainTitle.of(title)).flatMap { title -> [String] in
            let around = title.split(separator: Self.place, omittingEmptySubsequences: false)
            guard around.count == 2 else { return [] }
            let (before, after) = (String(around[0] + Self.place), Self.place + around[1])
            return befores.filter { Self.isSame($0.plain, before, beside: request[$0.end]) }.flatMap { _, start in
                let rest = request[start...]
                let ends = rest.indices.dropFirst().filter { end in
                    Self.isSame(AskPlainTitle.of(Self.place + rest[end...]), after, beside: rest[rest.index(before: end)])
                }
                return (ends + [rest.endIndex].filter { _ in after == Self.place }).map { String(rest[..<$0]) }
            }
        }
    }

    /// Whether what was typed beside a value is what a title has beside its place,
    /// where `character` is the value's there. One that sets no words apart has a
    /// space before it or none, as it has in the title it is in.
    private static func isSame(_ typed: String, _ title: String, beside character: Character) -> Bool {
        func close(_ text: String) -> String { text.replacing(" " + place, with: place).replacing(place + " ", with: place) }
        return typed == title || AskScripts.writesWordsWithoutSpaces(character) && close(typed) == close(title)
    }

    /// The values `need` can have on a card the request is the title of: each
    /// there is, for a kind that is a short list, and all that the request can
    /// say of any other that code reads. None for a text or a second thing, which
    /// are in no title but by the reader's own words.
    private func possible(_ need: AskAnyNeed, beside about: About?) -> [AskActionValue] {
        switch need.kind {
        case .onOff, .choice: AskValueReader.choices(for: need).compactMap(\.value)
        case .number: values.words.numbers(in: Self.without(about?.thing, request)).sorted().map(AskActionValue.number).filter(need.takes)
        default: values.readings(of: need, in: Self.without(about?.thing, request))?.compactMap(\.value) ?? []
        }
    }

    private func adding(_ possible: [AskActionValue], of need: AskAnyNeed, to all: [[String: AskActionValue]]) -> [[String: AskActionValue]] {
        guard all.count * possible.count <= Self.maximumCards else { return [] }
        return all.flatMap { values in possible.map { values.merging([need.name: $0]) { $1 } } }
    }

    // MARK: - Comparing

    /// Whether the request is `title`, as the app wrote it.
    private func isSaid(_ title: String) -> Bool { AskPlainTitle.typed(AskPlainTitle.of(title)).contains(plain) }

    /// Whether the request could be one of `action`'s own titles, with some
    /// thing's name in it and some value.
    private func fits(_ action: AskAnyAction) -> Bool {
        let said = plain.filter { $0 != " " }
        return (action.titled.map { $0(Self.namePlace) } + action.titlesWithAValue(for: Self.namePlace, Self.place))
            .flatMap { AskPlainTitle.typed(AskPlainTitle.of($0)) }
            .contains { title in
                let around = title.filter { $0 != " " }.split(omittingEmptySubsequences: false) { [Self.namePlace, Self.place].contains(String($0)) }
                guard around.count > 1, said.hasPrefix(around[0]) else { return false }
                var rest = said.dropFirst(around[0].count)
                return around.dropFirst().allSatisfy { part in
                    guard !part.isEmpty else { return true }
                    guard let place = rest.range(of: part) else { return false }
                    rest = rest[place.upperBound...]
                    return true
                }
            }
    }

    /// Whether `title` names `thing`. One that doesn't says nothing of which is
    /// meant.
    private func names(_ thing: AskThing, _ title: String) -> Bool {
        let name = AskPlainTitle.of(thing.title)
        return !name.isEmpty && AskPlainTitle.of(title).contains(name)
    }

    /// Whether the request is what the card with `values` says: word for word, or
    /// with its one length, day or time written another way, "two weeks" for "2
    /// weeks". Word for word it is that value where it could be another too: "3日"
    /// is three days on a card that says so, and the third elsewhere.
    private nonisolated(nonsending) func isTitle(ofCardWith values: [String: AskActionValue], of action: AskAnyAction, about: About?) async -> Bool {
        guard let title = await action.summary(with: values), about.map({ names($0.thing, title) }) ?? true else { return false }
        guard !isSaid(title) else { return true }
        let timed = action.needs.filter { values[$0.name] != nil && $0.isReadByCode }
        guard timed.count == 1, let value = values[timed[0].name],
              let said = frame(of: value, for: timed[0], in: Self.without(about?.thing, request), isTyped: true),
              let written = frame(of: value, for: timed[0], in: Self.without(about?.thing, title)) else { return false }
        return AskPlainTitle.typed(written).contains(said)
    }

    /// The values of the card where the request is `title` and then one value
    /// more, and nothing else.
    ///
    /// One the action can do without is read only where it is a length. "Lend
    /// Dune tomorrow" has a day in it, and not the one it is due back.
    private nonisolated(nonsending) func ending(
        _ title: String, with known: [String: AskActionValue], of action: AskAnyAction, in open: [AskAnyNeed]
    ) async -> [[String: AskActionValue]] {
        let titles = AskPlainTitle.typed(AskPlainTitle.of(title, keepsStop: true))
        var said: [[String: AskActionValue]] = []
        for (opening, rest) in openings where titles.contains(opening) {
            for need in open where known[need.name] == nil && (!need.isOptional || need.isLength) {
                guard let value = value(of: need, in: rest) else { continue }
                let values = known.merging([need.name: value]) { $1 }
                if await isAll(rest, of: value, for: need, onCardWith: values, of: action) { said.append(values) }
            }
        }
        return said
    }

    /// The value that `rest`, the end of a request, says of `need`.
    private func value(of need: AskAnyNeed, in rest: String) -> AskActionValue? {
        guard case .number = need.kind else { return values.onlyValue(of: need, in: rest) }
        let numbers = values.words.numbers(in: rest)
        guard numbers.count == 1, let number = numbers.first, need.takes(.number(number)) else { return nil }
        return .number(number)
    }

    /// Whether `rest` is `value` and nothing else, or has before it only what the
    /// app writes there, on the card or its button: "for 2 hours", beside "Mute
    /// for 2 Hours".
    private nonisolated(nonsending) func isAll(
        _ rest: String, of value: AskActionValue, for need: AskAnyNeed, onCardWith values: [String: AskActionValue], of action: AskAnyAction
    ) async -> Bool {
        guard let said = frame(of: value, for: need, in: rest, isTyped: true) else { return false }
        guard said != Self.place else { return true }
        for line in [await action.button(with: values), await action.summary(with: values)] {
            guard let line, let written = frame(of: value, for: need, in: line) else { continue }
            let ends = AskPlainTitle.typed(written).contains { text in
                text.hasSuffix(said) && (text.dropLast(said.count).last.map { $0 == " " || AskScripts.writesWordsWithoutSpaces($0) } ?? true)
            }
            if ends { return true }
        }
        return false
    }

    // MARK: - Where a value is

    /// What stands for a value, and for a thing's name, in a text without it.
    private static let place = "\u{FFFD}", namePlace = "\u{FFFC}"

    /// `text` with something else in place of the thing's name, which can have a
    /// length or a number in it: "24 Hours".
    private static func without(_ thing: AskThing?, _ text: String) -> String {
        guard let thing else { return AskMatching.plainPunctuation(text) }
        func plain(_ text: String) -> String { AskMatching.plainDigits(AskMatching.plainPunctuation(text)) }
        return plain(text).replacingOccurrences(
            of: plain(thing.title), with: namePlace, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        )
    }

    /// `text` as it is compared, with a place for the words in it that say
    /// `value`, or nil where it doesn't say that alone.
    ///
    /// Those are the fewest that say it: what can go and leave the value is
    /// beside it, as "for" and "please" are. A length has the words with them
    /// that are of it, though it is said without, as the first of "eine halbe
    /// Stunde" and the last of "30分钟". Where a reader `isTyped` more onto them
    /// than a number or a word has, as in "-5", it is no value.
    private func frame(of value: AskActionValue, for need: AskAnyNeed, in text: String, isTyped: Bool = false) -> String? {
        let cuts = Self.cuts(in: text), starts = cuts.filter(\.isStart).map(\.index), ends = cuts.filter { !$0.isStart }.map(\.index)
        func says(_ range: Range<String.Index>) -> Bool { self.value(of: need, in: String(text[range])) == value }
        guard says(text.startIndex..<text.endIndex), let start = starts.last(where: { says($0..<text.endIndex) }),
              let end = ends.first(where: { $0 > start && says(start..<$0) }) else { return nil }
        var words = start..<end
        if need.isLength {
            let around = starts.filter { $0 <= start }.suffix(4).flatMap { start in ends.filter { $0 >= end }.prefix(4).reversed().map { start..<$0 } }
            words = around.first { says($0) && values.words.isLength(String(text[$0])) } ?? words
        }
        if isTyped, !Self.isTyped(text[words]) { return nil }
        return AskPlainTitle.of(text[..<words.lowerBound] + Self.place + text[words.upperBound...])
    }

    /// Whether `value` has nothing typed onto it that no value has, as "-5" and "#2
    /// hours" do.
    static func isTyped(_ value: some StringProtocol) -> Bool {
        value.first.map { $0.isLetter || $0.isNumber } == true
            && value.allSatisfy { $0.isLetter || $0.isNumber || $0.isWhitespace || joints.contains($0) }
    }

    /// What can stand in a length, a day or a number, beside letters and digits.
    private static let joints: Set<Character> = [".", ",", ":", "'", "’", "-", "٫", "،", "\""]

    /// Where the words of `text` start and end. One of a script that sets none
    /// apart is each of its characters.
    private static func cuts(in text: String) -> [(index: String.Index, isStart: Bool)] {
        var cuts: [(index: String.Index, isStart: Bool)] = [], last: Character?
        for index in text.indices {
            let character = text[index], isSpace = character.isWhitespace, wasSpace = last?.isWhitespace ?? true
            let isApart = !isSpace && !wasSpace && [last, character].compactMap(\.self).contains(where: AskScripts.writesWordsWithoutSpaces)
            if !wasSpace, isSpace || isApart { cuts.append((index, false)) }
            if !isSpace, wasSpace || isApart { cuts.append((index, true)) }
            last = character
        }
        if last?.isWhitespace == false { cuts.append((text.endIndex, false)) }
        return cuts
    }
}

/// How far a look for a title has come, for the deadline it is under: whether what
/// is left is worth waiting for.
///
/// The deadline is for an app's lookup that hangs. One that is under way with no
/// title found can be that. With a title found, all that is left is to make sure of
/// its thing, and with no lookup under way, to compare: both are soon done on a
/// device with time for them.
nonisolated final class AskTitleProgress: Sendable {
    private let state = Mutex((lookups: 0, hasATitle: false))

    var isNearlyDone: Bool { state.withLock { $0.hasATitle || $0.lookups == 0 } }

    func hasATitle() { state.withLock { $0.hasATitle = true } }

    nonisolated(nonsending) func lookingUp<T>(_ lookup: nonisolated(nonsending) () async -> T) async -> T {
        state.withLock { $0.lookups += 1 }
        defer { state.withLock { $0.lookups -= 1 } }
        return await lookup()
    }
}

nonisolated extension AskAnyNeed {
    var isLength: Bool {
        switch kind {
        case .length, .lengthChoice: true
        default: false
        }
    }

    /// Whether `AskTimeWords` reads it.
    var isReadByCode: Bool {
        switch kind {
        case .day, .time, .hours: true
        default: isLength
        }
    }
}

#endif
