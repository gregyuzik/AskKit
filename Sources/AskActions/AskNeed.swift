public import Foundation

/// What an action is run with, and how it is kept in a request: a thing of the
/// app's, a switch, a choice or several, a number, a length of time, a day, some text, or
/// several of them.
///
///     needs: .thing("book")
///     needs: .all(.thing("book"), .number("rating", in: 1...5))
///     needs: .nothing
///
/// Each value has a name, which is saved with it, so keep it as you would the
/// action's id.
nonisolated public struct AskNeed<Value: Sendable>: Sendable {
    /// Its values, one by one, for code that fills them in without the types.
    public let parts: [AskAnyNeed]
    fileprivate let write: @Sendable (Value) -> [String: AskActionValue]
    fileprivate let read: @Sendable ([String: AskActionValue]) -> Value?
    /// What is wrong with the values there are, passing over those there
    /// aren't: one that doesn't fit, or one the app's own check refuses
    /// (`refusing(_:)`).
    private let check: nonisolated(nonsending) @Sendable ([String: AskActionValue]) async -> AskActionFailure?
    /// Several values one by one, or none where there is only one.
    private var members: [AskNeedMember] = []

    fileprivate init(
        parts: [AskAnyNeed],
        write: @escaping @Sendable (Value) -> [String: AskActionValue],
        read: @escaping @Sendable ([String: AskActionValue]) -> Value?,
        check: nonisolated(nonsending) @escaping @Sendable ([String: AskActionValue]) async -> AskActionFailure?
    ) {
        self.parts = parts
        self.write = write
        self.read = read
        self.check = check
    }

    /// One value, by its name.
    private init(
        _ name: String, _ kind: AskNeedKind,
        write: @escaping @Sendable (Value) -> AskActionValue, read: @escaping @Sendable (AskActionValue) -> Value?
    ) {
        let read: @Sendable ([String: AskActionValue]) -> Value? = { $0[name].flatMap(read) }
        self.init(
            parts: [AskAnyNeed(name: name, kind: kind) { read([name: $0]) != nil }], write: { [name: write($0)] }, read: read,
            check: { $0[name] == nil || read($0) != nil ? nil : AskActionFailure(.unreadable) }
        )
    }

    /// One value kept as text, by its name.
    private init(
        _ name: String, _ kind: AskNeedKind, text: @escaping @Sendable (Value) -> String, read: @escaping @Sendable (String) -> Value?
    ) {
        self.init(name, kind, write: { .text(text($0)) }, read: { $0.text.flatMap(read) })
    }

    func values(of input: Value) -> [String: AskActionValue] { write(input) }

    /// The input `values` hold, or nil where one is missing, doesn't fit, or
    /// isn't one of these: what was asked for whole, or nothing.
    func input(of values: [String: AskActionValue]) -> Value? { hasOnlyItsOwn(values) ? read(values) : nil }

    /// `some`, those of several values from the one at `index` on, in order.
    func values(of some: [any Sendable], from index: Int = 0) -> [String: AskActionValue]? {
        guard members.count >= index + some.count else { return nil }
        var values: [String: AskActionValue] = [:]
        for (member, value) in zip(members.dropFirst(index), some) {
            guard let written = member.write(value) else { return nil }
            values.merge(written) { $1 }
        }
        return values
    }

    /// The one of several values at `index`, where `values` hold it.
    func value<Each>(at index: Int, in values: [String: AskActionValue], as type: Each.Type) -> Each? {
        members.indices.contains(index) ? members[index].read(values) as? Each : nil
    }

    /// The names of the first `count` of several values.
    func names(ofFirst count: Int) -> Set<String> { members.prefix(count).reduce(into: []) { $0.formUnion($1.names) } }

    /// Why nothing can be done with `values`, which may leave some out, or nil
    /// where it can.
    nonisolated(nonsending) func refusal(knowing values: [String: AskActionValue]) async -> AskActionFailure? {
        hasOnlyItsOwn(values) ? await check(values) : AskActionFailure(.unreadable)
    }

    private func hasOnlyItsOwn(_ values: [String: AskActionValue]) -> Bool {
        values.keys.allSatisfy { name in parts.contains { $0.name == name } }
    }

    // MARK: Refusing one

    /// The same, refused for a value of which `why` has something to say: the
    /// reason, in the reader's language, or nil where it will do.
    ///
    ///     needs: .all(
    ///         .thing("book").refusing { @MainActor id in library.has(id) ? nil : "That book isn't here any more." },
    ///         .text("borrower")
    ///     )
    ///
    /// It is asked as soon as the value is known, so a menu on a book can leave
    /// out what can't be done to that book before a borrower is chosen
    /// (`AskAction.refusal(knowing:)`), and again as the action is run. What
    /// depends on every value at once is the action's own `refusal`.
    public func refusing(_ why: nonisolated(nonsending) @escaping @Sendable (Value) async -> String?) -> AskNeed {
        var need = AskNeed(parts: parts, write: write, read: read, check: { [check, read] values in
            if let failure = await check(values) { return failure }
            guard let value = read(values) else { return nil }
            return await why(value).map { AskActionFailure(.refused, line: $0) }
        })
        need.members = members
        return need
    }

    // MARK: Asking for one

    /// The same, asked for with `question` where a chat has the action and not
    /// this value, in the reader's language.
    ///
    ///     needs: .all(.thing("book"), .text("borrower").asking("Who is it going to?"))
    ///
    /// Put it on the value itself, inside an `all`. A chat asks a question of
    /// AskKit's own for one without.
    public func asking(_ question: String) -> AskNeed { changingParts { $0.question = question } }

    fileprivate func changingParts(_ change: (inout AskAnyNeed) -> Void) -> AskNeed {
        var need = AskNeed(
            parts: parts.map { part in
                var part = part
                change(&part)
                return part
            },
            write: write, read: read, check: check
        )
        need.members = members
        return need
    }
}

/// One of several values, with its type gone. It can be several itself.
///
/// Outside `AskNeed`, whose copies AskCore makes too: one nested in a generic
/// type takes that type's metadata to copy, which a release build of a host
/// couldn't link, since nothing outside this file may name it.
nonisolated private struct AskNeedMember: Sendable {
    let names: Set<String>
    let write: @Sendable (any Sendable) -> [String: AskActionValue]?
    let read: @Sendable ([String: AskActionValue]) -> (any Sendable)?

    init<Value>(_ need: AskNeed<Value>) {
        names = Set(need.parts.map(\.name))
        write = { ($0 as? Value).map(need.write) }
        read = { need.read($0) }
    }
}

// MARK: - The kinds

nonisolated extension AskNeed where Value == Void {
    /// Nothing at all.
    public static var nothing: AskNeed { AskNeed(parts: [], write: { _ in [:] }, read: { _ in () }, check: { _ in nil }) }
}

nonisolated extension AskNeed where Value: AskThingID {
    /// One of the app's things, by its id.
    ///
    /// - Parameters:
    ///   - kind: what kind of thing, in English: "book".
    ///   - name: the value's name, where the kind won't do, as for the second
    ///     of two shelves.
    public static func thing(_ kind: String, named name: String? = nil) -> AskNeed {
        AskNeed(name ?? kind, .thing(kind), text: \.thingID, read: Value.init(thingID:))
    }

    /// The same, found by the words somebody used for it: what a chat needs to
    /// offer the action on "the Hobbit".
    ///
    ///     .thing("book").found { @MainActor words in
    ///         words.matches(among: library.books.map { AskThing($0.id, $0.title) })
    ///     }
    ///
    /// - Parameter find: the things the words can mean, the likeliest first.
    ///   With one, the action is offered on it; with several, the reader
    ///   chooses; with none, the chat says that it found nothing. So return
    ///   what fits and never the nearest.
    public func found(by find: @escaping AskAnyNeed.Find) -> AskNeed { changingParts { $0.find = find } }

    /// The same, chosen from `things`: what a form lists and searches.
    ///
    ///     .thing("book").listed { @MainActor in library.books.map { AskThing($0.id, $0.title, detail: $0.author) } }
    ///
    /// Asked each time the list is opened, and again as the reader goes on, so
    /// one deleted meanwhile is told apart. AskCore's `found(among:)` lists
    /// them and finds one by words, from one closure.
    public func listed(by things: @escaping AskAnyNeed.Listing) -> AskNeed { changingParts { $0.listing = things } }
}

nonisolated extension AskNeed {
    /// Several of the app's things, by their ids and in order: one at least,
    /// and no more than `limit`.
    public static func things<ID: AskThingID>(_ kind: String, named name: String? = nil, upTo limit: Int) -> AskNeed where Value == [ID] {
        AskNeed(name ?? kind, .things(kind, upTo: limit), write: { .list($0.map(\.thingID)) }, read: { value in
            guard case .list(let ids) = value, (1...max(limit, 1)).contains(ids.count) else { return nil }
            let things = ids.compactMap(ID.init(thingID:))
            return things.count == ids.count ? things : nil
        })
    }

    /// The same, each found by the words somebody used for it, as
    /// `found(by:)` finds one.
    public func found<ID: AskThingID>(by find: @escaping AskAnyNeed.Find) -> AskNeed where Value == [ID] {
        changingParts { $0.find = find }
    }

    /// The same, chosen from `things`, as `listed(by:)` lists them for one.
    public func listed<ID: AskThingID>(by things: @escaping AskAnyNeed.Listing) -> AskNeed where Value == [ID] {
        changingParts { $0.listing = things }
    }
}

nonisolated extension AskNeed where Value == Bool {
    /// On or off.
    public static func onOff(_ name: String = "on") -> AskNeed {
        AskNeed(name, .onOff, write: { .flag($0) }, read: { if case .flag(let isOn) = $0 { isOn } else { nil } })
    }
}

nonisolated extension AskNeed where Value: RawRepresentable, Value.RawValue: LosslessStringConvertible {
    /// One of `choices`, each kept as its raw value and shown as `title` says.
    public static func choice(_ name: String, _ choices: [Value], title: (Value) -> String) -> AskNeed {
        AskNeed(
            name, .choice(choices.map { AskChoice(String($0.rawValue), title($0)) }),
            text: { String($0.rawValue) }, read: { id in choices.first { String($0.rawValue) == id } }
        )
    }
}

nonisolated extension AskNeed {
    /// Several of `choices`, one at least: the seasons a jacket is for. Each is
    /// kept as its raw value and shown as `title` says, in the order of
    /// `choices`, whatever order they were chosen in.
    ///
    ///     needs: .all(.thing("garment"), .optional(.choices("seasons", Season.allCases) { $0.name }))
    ///
    /// Put it in an `optional` where none of them will do, which is nil.
    ///
    /// They are all there is to be, in place of what there was. To add one or
    /// take one out, need a `choice` and an `onOff`.
    public static func choices<Choice: RawRepresentable & Sendable>(
        _ name: String, _ choices: [Choice], title: (Choice) -> String
    ) -> AskNeed where Value == [Choice], Choice.RawValue: LosslessStringConvertible {
        let ids = choices.map { String($0.rawValue) }
        return AskNeed(
            name, .choices(zip(ids, choices).map { AskChoice($0, title($1)) }),
            write: { chosen in
                let chosen = chosen.map { String($0.rawValue) }
                // One that isn't among them is kept, and refused as it is read.
                return .list(ids.filter(chosen.contains) + chosen.filter { !ids.contains($0) })
            },
            read: { value in
                guard case .list(let chosen) = value, !chosen.isEmpty, Set(chosen).count == chosen.count, chosen.allSatisfy(ids.contains) else { return nil }
                return zip(ids, choices).filter { chosen.contains($0.0) }.map(\.1)
            }
        )
    }
}

nonisolated extension AskNeed where Value == Int {
    /// A whole number in `range`.
    public static func number(_ name: String, in range: ClosedRange<Int>) -> AskNeed {
        AskNeed(
            name, .number(Double(range.lowerBound)...Double(range.upperBound), isWhole: true), write: { .number(Double($0)) },
            read: { value in value.number.flatMap(Int.init(exactly:)).flatMap { range.contains($0) ? $0 : nil } }
        )
    }
}

nonisolated extension AskNeed where Value == Double {
    /// A number in `range`.
    public static func number(_ name: String, in range: ClosedRange<Double>) -> AskNeed {
        AskNeed(
            name, .number(range, isWhole: false), write: { .number($0) },
            read: { value in value.number.flatMap { range.contains($0) ? $0 : nil } }
        )
    }
}

nonisolated extension AskNeed where Value == Duration {
    /// A length of time in `range`, such as how long to mute something for.
    ///
    /// It is kept as its seconds, a number: an action that took a
    /// `.number(_:in:)` of seconds can take this in its place, and still reads
    /// what it saved. `AskTimeWords.duration(in:now:)` reads one from what the
    /// reader said, and `Duration.UnitsFormatStyle` says one in their language.
    public static func length(_ name: String, in range: ClosedRange<Duration>) -> AskNeed {
        let seconds = range.lowerBound.seconds...range.upperBound.seconds
        return AskNeed(name, .length(range), write: { .number($0.seconds) }, read: { value in
            // Compared as numbers, since a `Duration` made of one it can't hold
            // traps. The nearest number to a bound can be just past it.
            guard let number = value.number, seconds.contains(number) else { return nil }
            return min(max(.seconds(number), range.lowerBound), range.upperBound)
        })
    }

    /// One of `choices`, lengths of time, kept as `length(_:in:)` keeps one.
    public static func length(_ name: String, oneOf choices: [Duration]) -> AskNeed {
        AskNeed(name, .lengthChoice(choices), write: { .number($0.seconds) }, read: { value in
            value.number.flatMap { number in choices.first { $0.seconds == number } }
        })
    }
}

nonisolated extension Duration {
    /// Its seconds as a request keeps them. Whole ones come out whole, which
    /// one length divided by another doesn't promise.
    var seconds: Double { Double(components.seconds) + Double(components.attoseconds) * 1e-18 }
}

nonisolated extension AskNeed where Value == AskDay {
    /// A day.
    public static func day(_ name: String) -> AskNeed { AskNeed(name, .day, text: \.description, read: AskDay.init) }
}

nonisolated extension AskNeed where Value == AskClockTime {
    /// A time of day.
    public static func time(_ name: String) -> AskNeed { AskNeed(name, .time, text: \.description, read: AskClockTime.init) }
}

nonisolated extension AskNeed where Value == AskHours {
    /// From one time of day to another.
    public static func hours(_ name: String) -> AskNeed { AskNeed(name, .hours, text: \.description, read: AskHours.init) }
}

nonisolated extension AskNeed where Value == String {
    /// Some text, of no more than `limit` characters: a note. A form's field
    /// for it grows with it, and Return starts a new line, unless it is of 80
    /// characters or fewer.
    public static func text(_ name: String, upTo limit: Int = 500) -> AskNeed {
        AskNeed(name, .text(upTo: limit), text: \.self, read: { $0.count <= limit ? $0 : nil })
    }

    /// Text that goes on one line, of no more than `limit` characters: a name,
    /// a title. A form's field for it stays one line, and Return ends the
    /// typing.
    ///
    /// It is kept as `text(_:upTo:)` keeps one, so an action can take either in
    /// the other's place and still read what it saved.
    public static func line(_ name: String, upTo limit: Int = 500) -> AskNeed {
        text(name, upTo: limit).changingParts { $0.isOneLine = true }
    }

    /// A line that names a `kind` of thing the app has no list of, in English: a
    /// person, a shop, a place.
    ///
    ///     needs: .all(.thing("book"), .line("borrower", naming: "person"))
    ///
    /// A form shows the same field. Where a request in words says it, the model
    /// is asked for a person and not for some words, and "I lent Dune to Chloé"
    /// gives the name alone. What the app does have a list of is a `thing(_:named:)`.
    public static func line(_ name: String, naming kind: String, upTo limit: Int = 500) -> AskNeed {
        line(name, upTo: limit).changingParts { $0.namedKind = kind }
    }
}

// MARK: - Several

nonisolated extension AskNeed {
    /// `need`, which may be left out.
    ///
    /// Where leaving it out takes away what is there, say so:
    /// `optional(_:clearsWhenLeftOut:)`.
    public static func optional<Wrapped>(_ need: AskNeed<Wrapped>) -> AskNeed where Value == Wrapped? {
        AskNeed(
            parts: need.parts.map { part in
                var part = part
                part.isOptional = true
                return part
            },
            write: { $0.map(need.write) ?? [:] },
            read: { values in need.parts.allSatisfy { values[$0.name] == nil } ? .some(nil) : need.read(values).map(Optional.some) },
            check: need.check
        )
    }

    /// `need`, which may be left out, and where `clears` is true is taken away by
    /// that: a rating with no stars is none.
    ///
    ///     needs: .all(.thing("book"), .optional(.number("stars", in: 1...5), clearsWhenLeftOut: true))
    ///
    /// A form is the same either way: what it leaves empty is what the reader
    /// left empty. In words, leaving something out says nothing. So a chat takes
    /// away only what they asked to have taken away, keeps what is there where
    /// they said something else of the thing (`AskAction.startingFrom(_:)`), and
    /// asks for the value where they said neither.
    public static func optional<Wrapped>(_ need: AskNeed<Wrapped>, clearsWhenLeftOut clears: Bool) -> AskNeed where Value == Wrapped? {
        optional(need).changingParts { $0.clearsWhenLeftOut = clears }
    }

    /// Two values, each by a name of its own.
    public static func all<First, Second>(_ first: AskNeed<First>, _ second: AskNeed<Second>) -> AskNeed where Value == (First, Second) {
        var both = AskNeed(
            parts: first.parts + second.parts,
            write: { first.write($0.0).merging(second.write($0.1)) { $1 } },
            read: { values in
                guard let first = first.read(values), let second = second.read(values) else { return nil }
                return (first, second)
            },
            check: { values in
                if let failure = await first.check(values) { return failure }
                return await second.check(values)
            }
        )
        both.members = [AskNeedMember(first), AskNeedMember(second)]
        return both
    }

    /// Three values, each by a name of its own. For more, put one `all` in
    /// another.
    public static func all<First, Second, Third>(
        _ first: AskNeed<First>, _ second: AskNeed<Second>, _ third: AskNeed<Third>
    ) -> AskNeed where Value == (First, Second, Third) {
        let firstTwo = AskNeed<(First, Second)>.all(first, second)
        var all = AskNeed(
            parts: firstTwo.parts + third.parts,
            write: { firstTwo.write(($0.0, $0.1)).merging(third.write($0.2)) { $1 } },
            read: { values in
                guard let two = firstTwo.read(values), let third = third.read(values) else { return nil }
                return (two.0, two.1, third)
            },
            check: { values in
                if let failure = await firstTwo.check(values) { return failure }
                return await third.check(values)
            }
        )
        all.members = [AskNeedMember(first), AskNeedMember(second), AskNeedMember(third)]
        return all
    }
}

// MARK: - Read from outside

/// One value an action needs, with its type gone: what a form, a model or a
/// shortcut has to fill in.
///
/// Two are equal where they ask for the same thing in the same words, however
/// each is found.
nonisolated public struct AskAnyNeed: Sendable, Equatable {
    /// Looks for what somebody's words mean among the app's things.
    public typealias Find = nonisolated(nonsending) @Sendable (AskThingWords) async -> [AskThing]
    /// Lists all of the app's things a value can be, in the app's own order.
    public typealias Listing = nonisolated(nonsending) @Sendable () async -> [AskThing]

    /// Its name in a request (`AskActionRequest.values`), in English.
    public let name: String
    /// What it is.
    public let kind: AskNeedKind
    /// Whether the action can be run without it.
    public internal(set) var isOptional: Bool
    /// Whether it is text that goes on one line (`AskNeed.line(_:upTo:)`).
    public internal(set) var isOneLine = false
    /// What kind of thing the text names, in English (`AskNeed.line(_:naming:upTo:)`).
    package internal(set) var namedKind: String?
    /// Whether to leave it out is to take away what is there
    /// (`AskNeed.optional(_:clearsWhenLeftOut:)`).
    package internal(set) var clearsWhenLeftOut = false
    /// What to ask the reader for it, in their language, where the app wrote
    /// that (`AskNeed.asking(_:)`).
    public internal(set) var question: String?
    var find: Find?
    var listing: Listing?
    private let fits: @Sendable (AskActionValue) -> Bool

    init(name: String, kind: AskNeedKind, isOptional: Bool = false, fits: @escaping @Sendable (AskActionValue) -> Bool = { _ in true }) {
        self.name = name
        self.kind = kind
        self.isOptional = isOptional
        self.fits = fits
    }

    /// Whether it can be `value`: one of its kind, in its range or among its
    /// choices. What the app refuses of it is the action's to say
    /// (`AskActionList.refusal(knowing:)`).
    public func takes(_ value: AskActionValue) -> Bool { fits(value) }

    /// Whether the app says how to find it by words (`AskNeed.found(by:)`).
    public var canBeFound: Bool { find != nil }

    /// The things `words` can mean, the likeliest first: none for a value that
    /// isn't a thing, or one the app doesn't say how to find.
    nonisolated(nonsending) public func things(for words: AskThingWords) async -> [AskThing] {
        await find?(words) ?? []
    }

    /// Whether the app lists the things it can be (`AskNeed.listed(by:)`).
    public var canBeListed: Bool { listing != nil }

    /// Every thing it can be, in the app's own order: none for a value that
    /// isn't a thing, or one the app doesn't list.
    nonisolated(nonsending) public func things() async -> [AskThing] {
        await listing?() ?? []
    }

    package var isText: Bool { if case .text = kind { true } else { false } }

    /// Whether it is text of a few words, a name or a title, which goes on one
    /// line: what `line(_:upTo:)` is for, or any of 80 characters or fewer.
    package var isShort: Bool { if case .text(let limit) = kind { isOneLine || limit <= 80 } else { false } }

    public static func == (lhs: AskAnyNeed, rhs: AskAnyNeed) -> Bool {
        lhs.name == rhs.name && lhs.kind == rhs.kind && lhs.isOptional == rhs.isOptional && lhs.isOneLine == rhs.isOneLine
            && lhs.question == rhs.question && lhs.namedKind == rhs.namedKind && lhs.clearsWhenLeftOut == rhs.clearsWhenLeftOut
    }
}

/// One of the app's things as somebody is asked about it: its id, and its name.
nonisolated public struct AskThing: Codable, Sendable, Hashable, Identifiable {
    /// Its id, as a request keeps it (`AskThingID.thingID`).
    public let id: String
    /// Its name, as the app shows it.
    public let title: String
    /// What tells it from another of the same name, in the reader's language:
    /// its year, or where it is kept. A list shows it under the name, and a chat
    /// only where two have one name.
    public let detail: String?

    public init(_ id: some AskThingID, _ title: String, detail: String? = nil) {
        self.id = id.thingID
        self.title = title
        self.detail = detail
    }
}

/// The words somebody used for one of the app's things.
nonisolated public struct AskThingWords: Sendable, Hashable {
    /// What they called it: "the Hobbit". Empty where they named nothing.
    public let name: String
    /// All they said: "Lend the Hobbit to Ana".
    public let request: String

    public init(_ name: String, in request: String) {
        self.name = name
        self.request = request
    }
}

/// What a value an action needs is, and which case of `AskActionValue` keeps
/// it.
///
/// **Open** (`@nonexhaustive`): a later version may add a case, so a `switch`
/// over it takes `@unknown default`.
@nonexhaustive
nonisolated public enum AskNeedKind: Sendable, Equatable {
    /// One of the app's things, of this kind: its id, as `.text`.
    case thing(String)
    /// Up to this many of the app's things, of this kind: their ids, as
    /// `.list`.
    case things(String, upTo: Int)
    /// On or off, as `.flag`.
    case onOff
    /// One of these: its id, as `.text`.
    case choice([AskChoice])
    /// Several of these, one at least: their ids, as `.list`.
    case choices([AskChoice])
    /// A number in a range, whole or not, as `.number`.
    case number(ClosedRange<Double>, isWhole: Bool)
    /// A length of time in a range: its seconds, as `.number`.
    case length(ClosedRange<Duration>)
    /// One of these lengths of time: its seconds, as `.number`.
    case lengthChoice([Duration])
    /// A day, as `.text`: `AskDay.description`.
    case day
    /// A time of day, as `.text`: `AskClockTime.description`.
    case time
    /// From one time of day to another, as `.text`: `AskHours.description`.
    case hours
    /// Text of no more than this many characters, as `.text`.
    case text(upTo: Int)
}

/// One of the choices a value is held to.
nonisolated public struct AskChoice: Sendable, Equatable, Identifiable {
    /// What a request keeps.
    public let id: String
    /// What the reader sees.
    public let title: String

    public init(_ id: String, _ title: String) {
        self.id = id
        self.title = title
    }
}

/// An id of one of the app's things, which can be kept as text and read back.
///
/// `String` and `UUID` are. A type of the app's own conforms by saying how.
nonisolated public protocol AskThingID: Sendable, Equatable {
    /// The id as text, the same for its thing's life.
    var thingID: String { get }

    /// The id `thingID` was, or nil for text that isn't one.
    init?(thingID: String)
}

nonisolated extension String: AskThingID {
    public var thingID: String { self }

    public init?(thingID: String) { self = thingID }
}

nonisolated extension UUID: AskThingID {
    public var thingID: String { uuidString }

    public init?(thingID: String) { self.init(uuidString: thingID) }
}
