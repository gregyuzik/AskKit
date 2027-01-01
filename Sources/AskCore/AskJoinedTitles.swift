#if canImport(FoundationModels) && !os(tvOS)

import AskActions
import Foundation

/// Tells whether a request is a few cards' titles one after another, and nothing
/// besides, with no model (`AskChatActions.readsSeveral`): "Lend Dune and rate
/// Emma five stars", or one title with a few names in its place, "Lend Dune, Emma
/// and The Hobbit".
///
/// **All of it has to be titles** (`AskTitleReader`), each of one card for sure. A
/// thing nothing has, a "don't", a word more or a question leaves the whole of it
/// to the model as one order. So no order is taken apart, and no change is made
/// up.
///
/// **What joins them is what Foundation joins a list with** in the reader's
/// language (`ListFormatStyle`), since a list of such words of our own would be one
/// for every language, **and a comma** of any script: Foundation joins a Chinese
/// list with 、 and 和, and people type ， between two sentences. A comma or a word
/// that stands in the name of one of the app's things joins nothing there, as in
/// "War and Peace", and a comma between two digits is the number's.
///
/// **Japanese and Korean join two names by a word that Foundation has in no
/// list** (`particles(after:locale:)`): と, and 와, 과 or 하고. Each is part of other
/// words too, and と after a verb is "if". So it joins only what stands right after
/// one of the app's names, with a name or a whole title after it.
///
/// **Once, or not at all.** Where the request can be taken apart in two ways, or
/// has the same order twice, it is the model's too.
nonisolated struct AskJoinedTitles: Sendable {
    /// A place where one thing ends and the next begins, with the spaces round it.
    private struct Joint: Hashable {
        let start: String.Index
        let end: String.Index
        /// Whether the next begins in the same word, as Arabic and Hebrew write it.
        let isWrittenOn: Bool
    }

    /// One title, or one with a few names in its place, which is as many orders or
    /// one for an action that takes several things.
    private struct Part {
        let requests: [String]
        let orders: [AskTitledOrder]
    }

    /// How a request is taken apart from some place on.
    private enum Reading {
        case none, one([Part]), unsure
    }

    private let desk: AskOrderDesk
    /// What the request names, by the kind of thing (`AskTitleReader.found(naming:)`).
    private let named: [String: [AskThing]]
    /// Where it names them.
    private let names: Set<Range<String.Index>>
    /// The request, and the same with plain punctuation, which names are looked
    /// for in and every place is of.
    private let request: String, plain: String
    /// Where its words end, with no final stop, which is the whole request's.
    private let end: String.Index
    private let widths: AskPlainWidths
    private let joints: [Joint]
    private let progress: AskTitleProgress

    /// The most places looked at. A request with more is a text.
    private static let mostJoints = 12

    /// Nil for a request that nothing in could be joined at.
    ///
    /// - Parameters:
    ///   - named: what the app's lookups found in the whole of it.
    ///   - progress: what is told how far looking has come.
    nonisolated(nonsending) init?(desk: AskOrderDesk, request: String, named: [String: [AskThing]], progress: AskTitleProgress) async {
        let request = request.withoutDirections, plain = Self.plain(request), locale = desk.locale ?? .current
        guard let widths = AskPlainWidths(request, plain: plain) else { return nil }
        var named = named
        let writtenOn = Set(Self.joints(in: plain, outside: [], locale: locale).filter(\.isWrittenOn).map(\.end)).sorted(by: >)
        if !writtenOn.isEmpty, writtenOn.count <= Self.mostJoints {
            // A lookup that reads words doesn't see a name that "and" is written
            // onto.
            let apart = writtenOn.reduce(into: plain) { $0.insert(" ", at: $1) }
            for (kind, need) in Dictionary(desk.actions.offerable.compactMap(\.subject).map { ($0.thingKind, $0) }, uniquingKeysWith: { first, _ in first }) {
                let more = await progress.lookingUp { await need.things(for: AskThingWords("", in: apart)) }
                named[kind] = ((named[kind] ?? []) + more).uniqued()
            }
        }
        let names = named.values.joined().flatMap { Self.places(of: $0, in: plain, locale: locale) }
        let joints = Self.joints(in: plain, outside: names, locale: locale)
        guard !joints.isEmpty, joints.count <= Self.mostJoints else { return nil }
        (self.desk, self.request, self.named, self.names) = (desk, request, named, Set(names))
        (self.plain, self.widths, self.joints, self.progress) = (plain, widths, joints, progress)
        end = AskPlainTitle.stop(endingIn: plain).flatMap { stop in names.contains { $0.contains(stop) } ? nil : stop } ?? plain.endIndex
    }

    /// - Parameter canAsk: whether one of a few may leave something to ask. Where it
    ///   may not, all of the request is left as it is for one that does.
    nonisolated(nonsending) func request(canAsk: Bool) async -> AskTitledRequest? {
        var known: [String.Index: Reading] = [:]
        guard case .one(let parts) = await reading(from: plain.startIndex, &known) else { return nil }
        let orders = parts.flatMap(\.orders)
        guard Set(orders.map(Key.init)).count == orders.count else { return nil }
        let requests = parts.flatMap(\.requests)
        guard requests.count > 1 else { return orders.first.map(AskTitledRequest.order) }
        if !canAsk { for order in orders where await !desk.leavesNothingToAsk(order) { return nil } }
        return .several(requests)
    }

    /// What tells one order from another.
    private struct Key: Hashable {
        let name: String, things: [String], values: [String: AskActionValue]

        init(_ order: AskTitledOrder) {
            guard case .action(let asked, let about) = order.what else {
                (name, things, values) = (order.name, [], [:])
                return
            }
            (name, things, values) = (asked.action.id, about?.things.map(\.id) ?? [], asked.values)
        }
    }

    // MARK: - Taking it apart

    /// The request from `start` on as titles, each up to a joint or the end.
    private nonisolated(nonsending) func reading(from start: String.Index, _ known: inout [String.Index: Reading]) async -> Reading {
        if let reading = known[start] { return reading }
        var reading = Reading.none
        for joint in joints.filter({ $0.start > start }).map(Optional.some) + [nil] {
            // Out of time, with the request the model's already.
            guard !Task.isCancelled else { return .unsure }
            let part: Part
            switch await self.part(start ..< (joint?.start ?? end)) {
            case .none: continue
            case .unsure: return .unsure
            case .one(let parts): part = parts[0]
            }
            let rest = if let joint { await self.reading(from: joint.end, &known) } else { Reading.one([]) }
            switch (rest, reading) {
            case (.none, _): continue
            case (.one(let parts), .none): reading = .one([part] + parts)
            default: return .unsure
            }
        }
        known[start] = reading
        return reading
    }

    /// The request from one place to another as one title, with one name or a few.
    private nonisolated(nonsending) func part(_ range: Range<String.Index>) async -> Reading {
        guard let text = words(range) else { return .none }
        switch await found(text) {
        case .one(let order): return .one([Part(requests: [text], orders: [order])])
        case .unsure: return .unsure
        case .none: break
        }
        // Each name in the place of all of them.
        let names = names(in: range)
        guard names.count > 1, let first = names.first, let last = names.last else { return .none }
        var requests: [String] = [], orders: [(order: AskOrder, need: AskAnyNeed, thing: AskThing)] = []
        for name in names {
            guard let text = words(range.lowerBound ..< first.lowerBound, name, last.upperBound ..< range.upperBound) else { return .none }
            switch await found(text) {
            case .one(let titled):
                guard case .action(let order, let about?) = titled.what, let thing = about.things.first else { return .none }
                requests.append(text)
                orders.append((order, about.need, thing))
            case .unsure: return .unsure
            case .none: return .none
            }
        }
        let (order, need, _) = orders[0]
        guard orders.allSatisfy({ $0.order.action.id == order.action.id && $0.order.values == order.values }) else { return .none }
        let things = orders.map(\.thing)
        guard case .things(_, let most) = need.kind else {
            return .one([Part(requests: requests, orders: orders.map { AskTitledOrder(what: .action($0.order, about: ($0.need, [$0.thing]))) })])
        }
        // One card has them all.
        guard things.count <= most, Set(things.map(\.id)).count == things.count else { return .none }
        var all = order
        all.request = text
        return .one([Part(requests: [text], orders: [AskTitledOrder(what: .action(all, about: (need, things)))])])
    }

    /// The order `text` is the title of. None for the chat's own "Undo", which is
    /// for a change that is done.
    private nonisolated(nonsending) func found(_ text: String) async -> AskTitleReader.Found {
        // With nothing for a kind it names no thing of, an action's own lookup is
        // asked: what can be watched no more isn't what can be watched.
        var named = named.mapValues { things in
            AskMatching.asWritten(things.filter { !Self.places(of: $0, in: Self.plain(text), locale: desk.locale ?? .current).isEmpty }, in: text)
        }
        guard let found = await AskTitleReader(desk: desk, request: text, progress: progress)?.found(naming: &named) else { return .none }
        if case .one(let order) = found, case .undo = order.what { return .none }
        return found
    }

    /// The names that follow one on another in `range`, each with the quotation
    /// marks round it, or none where there are two such rows.
    private func names(in range: Range<String.Index>) -> [Range<String.Index>] {
        let all = names.map { Self.quoted($0, in: plain) }
            .filter { range.contains($0.lowerBound) && $0.upperBound <= range.upperBound }
        // The longest that starts there, and the most that follow.
        func row(from name: Range<String.Index>) -> [Range<String.Index>] {
            for joint in joints where joint.start == name.upperBound {
                guard let next = all.filter({ $0.lowerBound == joint.end }).max(by: { $0.upperBound < $1.upperBound }) else { continue }
                return [name] + row(from: next)
            }
            return [name]
        }
        let rows = all.map(row).filter { $0.count > 1 }
        // "Children of Dune" and no "Dune", where both are there.
        guard let longest = rows.max(by: { ($0.count, $1[0].lowerBound) < ($1.count, $0[0].lowerBound) }) else { return [] }
        return rows.allSatisfy { $0.last == longest.last } ? longest : []
    }

    /// The reader's own words at `ranges`, one after another.
    private func words(_ ranges: Range<String.Index>...) -> String? {
        var text = ""
        for range in ranges where !range.isEmpty {
            guard let place = widths.characters(of: range, in: plain) else { return nil }
            text += request.dropFirst(place.lowerBound).prefix(place.count)
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    // MARK: - What joins them

    /// The places in `text` where Foundation would join a list, or where anyone
    /// types a comma, but for those inside one of `names` and a comma in a number.
    ///
    /// A comma and the word for "and" are one place, in a language that sets none
    /// before it in a list too: two whole sentences can have both.
    private static func joints(in text: String, outside names: [Range<String.Index>], locale: Locale) -> [Joint] {
        var found: Set<Joint> = [], commas: Set<Joint> = []
        for joiner in joiners(before: text.split(whereSeparator: \.isWhitespace).map(String.init), locale: locale).union(typedCommas) {
            let core = joiner.trimmingCharacters(in: .whitespacesAndNewlines)
            // Thai sets only a space between the first two of three.
            guard !core.isEmpty else { continue }
            let places = text.ranges { text.range(of: core, options: .caseInsensitive, range: $0, locale: locale) }
            for place in places where !names.contains(where: { $0 != place && $0.contains(place.lowerBound) }) && !isInANumber(place, in: text) {
                var (start, end) = (place.lowerBound, place.upperBound)
                while start > text.startIndex, text[text.index(before: start)].isWhitespace { start = text.index(before: start) }
                while end < text.endIndex, text[end].isWhitespace { end = text.index(after: end) }
                // A word stands apart where Foundation sets it apart.
                let isApart = (!isWord(core.first) || joiner.first?.isWhitespace != true || start < place.lowerBound)
                    && (!isWord(core.last) || joiner.last?.isWhitespace != true || end > place.upperBound)
                guard isApart, start > text.startIndex, end < text.endIndex else { continue }
                let isWrittenOn = core.contains(where: \.isLetter) && end == place.upperBound && !AskScripts.writesWordsWithoutSpaces(text[end])
                found.insert(Joint(start: start, end: end, isWrittenOn: isWrittenOn))
                if !core.contains(where: \.isLetter) { commas.insert(Joint(start: start, end: end, isWrittenOn: false)) }
            }
        }
        // What is left of the second begins inside the first, and joins nothing by
        // itself.
        let both = commas.flatMap { comma in
            found.filter { !commas.contains($0) && $0.start > comma.start && $0.start <= comma.end && $0.end > comma.end }
                .map { Joint(start: comma.start, end: $0.end, isWrittenOn: $0.isWrittenOn) }
        }
        found.formUnion(both)
        for name in names where text[name].count > 1 {
            let name = quoted(name, in: text), particles = particles(after: text[name], locale: locale)
            let rest = text[name.upperBound...].drop(while: \.isWhitespace)
            guard let particle = particles.first(where: rest.hasPrefix), let end = text.index(rest.startIndex, offsetBy: particle.count, limitedBy: text.endIndex),
                  !names.contains(where: { $0.contains(rest.startIndex) }) else { continue }
            let next = text[end...].drop(while: \.isWhitespace)
            if !next.isEmpty { found.insert(Joint(start: name.upperBound, end: next.startIndex, isWrittenOn: false)) }
        }
        return found.filter { joint in !found.contains { $0.start < joint.start && joint.start < $0.end } }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }

    /// What people write onto `name` to join another to it, where Foundation's list
    /// has another word: 、 in Japanese, 및 in Korean.
    ///
    /// 와 comes after a vowel and 과 after a consonant, so 바나나과 is the banana family
    /// and no banana and something else. A name in other letters can be read either
    /// way.
    private static func particles(after name: Substring, locale: Locale) -> [String] {
        switch locale.language.languageCode {
        case .japanese: return ["と"]
        case .korean:
            let last = name.last { $0.isLetter || $0.isNumber }.map { String($0).precomposedStringWithCanonicalMapping.unicodeScalars.first?.value ?? 0 } ?? 0
            guard (0xAC00...0xD7A3).contains(last) else { return ["하고", "와", "과"] }
            return ["하고", (last - 0xAC00) % 28 == 0 ? "와" : "과"]
        default: return []
        }
    }

    /// The commas people type between two sentences, though Foundation's list has
    /// none of them in Arabic, Chinese, Japanese and Thai. A full-width one is plain
    /// here (`plain(_:)`).
    private static let typedCommas: Set<String> = [",", "،"]

    /// Whether the comma at `place` has a digit right before it and one right after,
    /// as in "1,5". Between two numbers there is a space.
    private static func isInANumber(_ place: Range<String.Index>, in text: String) -> Bool {
        func isDigit(_ character: Character?) -> Bool { character?.unicodeScalars.first?.properties.numericType == .decimal }
        return typedCommas.contains(String(text[place])) && isDigit(text[..<place.lowerBound].last) && isDigit(text[place.upperBound...].first)
    }

    /// `text` with plain punctuation, its commas among it, and plain digits.
    private static func plain(_ text: String) -> String {
        AskMatching.plainDigits(AskMatching.plainPunctuation(text)).replacing("，", with: ",")
    }

    private static func isWord(_ character: Character?) -> Bool {
        character.map { $0.isLetter && !AskScripts.writesWordsWithoutSpaces($0) } ?? false
    }

    /// What Foundation writes between the last two of a list and before them, in
    /// each of its widths: " and ", ", and ", " & " and ", " in English.
    ///
    /// - Parameter words: those a list could go on with. In a few languages the word
    ///   depends on the one after it: in Spanish "y" is "e" before "Inés", and in
    ///   Hebrew it is written onto a Hebrew word and has a hyphen before another.
    private static func joiners(before words: [String], locale: Locale) -> Set<String> {
        let mark = "\u{FFFC}"
        var joiners: Set<String> = []
        for width in [ListFormatStyle<StringStyle, [String]>.Width.standard, .short, .narrow] {
            let style = ListFormatStyle<StringStyle, [String]>.list(type: .and, width: width).locale(locale)
            for word in Set(words + [mark]) {
                for list in [[mark, word], [mark, mark, word]] {
                    let text = list.formatted(style).withoutDirections
                    guard text.hasPrefix(mark), text.hasSuffix(word) else { continue }
                    joiners.formUnion(text.dropFirst().dropLast(word.count).split(separator: mark, omittingEmptySubsequences: true).map(String.init))
                }
            }
        }
        return joiners
    }

    // MARK: - Names

    /// Everywhere `text` has the title of `thing`, whatever its case and accents.
    /// In a longer word too: Arabic and Hebrew write "and" onto a name.
    private static func places(of thing: AskThing, in text: String, locale: Locale) -> [Range<String.Index>] {
        let title = AskMatching.plainNumbers(plain(thing.title).withoutDirections), comparison = AskTitleComparison(locale), numbers = AskPlainNumbers(text)
        guard !title.isEmpty else { return [] }
        return numbers.plain.ranges { comparison.range(of: title, in: numbers.plain, within: $0) }
            .filter { !AskMatching.cutsANumber($0, in: numbers.plain) }.map(numbers.inText)
    }

    /// `name` with the quotation marks round it, and the spaces in them.
    private static func quoted(_ name: Range<String.Index>, in text: String) -> Range<String.Index> {
        func opening() -> String.Index? {
            text[..<name.lowerBound].lastIndex { !$0.isWhitespace }.flatMap { AskPlainTitle.isQuotation(text[$0]) ? $0 : nil }
        }
        func closing() -> String.Index? {
            text[name.upperBound...].firstIndex { !$0.isWhitespace }.flatMap { AskPlainTitle.isQuotation(text[$0]) ? text.index(after: $0) : nil }
        }
        guard let start = opening(), let end = closing() else { return name }
        return quoted(start ..< end, in: text)
    }
}

nonisolated private extension String {
    /// It without the marks that set the direction of a part of it, which nobody
    /// sees and Foundation sets in a list of both.
    var withoutDirections: String { String(String.UnicodeScalarView(unicodeScalars.filter { !$0.properties.isBidiControl })) }
}

nonisolated extension String {
    /// Every place that `next` finds in it, which has the first in what is left.
    func ranges(_ next: (Range<Index>) -> Range<Index>?) -> [Range<Index>] {
        var places: [Range<Index>] = [], start = startIndex
        while start < endIndex, let place = next(start ..< endIndex), !place.isEmpty {
            places.append(place)
            start = index(after: place.lowerBound)
        }
        return places
    }
}

#endif
