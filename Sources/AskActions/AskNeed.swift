public import Foundation

/// What an action is run with, and how it is kept in a request: a thing of the
/// app's, a switch, a choice, a number, a length of time, a day, some text, or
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
    private let write: @Sendable (Value) -> [String: AskActionValue]
    private let read: @Sendable ([String: AskActionValue]) -> Value?
    /// What is wrong with the values there are, passing over those there
    /// aren't: one that doesn't fit, or one the app's own check refuses
    /// (`refusing(_:)`).
    private let check: nonisolated(nonsending) @Sendable ([String: AskActionValue]) async -> AskActionFailure?
    /// Writes the first of several values by itself, handed in with its type
    /// gone, or nil where there is only one.
    private var writeFirst: (@Sendable (any Sendable) -> [String: AskActionValue]?)?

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
            parts: [AskAnyNeed(name: name, kind: kind)], write: { [name: write($0)] }, read: read,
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

    /// `first`, the first of several values, alone.
    func values(ofFirst first: some Sendable) -> [String: AskActionValue]? { writeFirst?(first) }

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
        need.writeFirst = writeFirst
        return need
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
            name, .choice(choices.map { AskChoice(id: String($0.rawValue), title: title($0)) }),
            text: { String($0.rawValue) }, read: { id in choices.first { String($0.rawValue) == id } }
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

nonisolated private extension Duration {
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
    /// Some text, of no more than `limit` characters: a name, a note.
    public static func text(_ name: String, upTo limit: Int = 500) -> AskNeed {
        AskNeed(name, .text(upTo: limit), text: \.self, read: { $0.count <= limit ? $0 : nil })
    }
}

// MARK: - Several

nonisolated extension AskNeed {
    /// `need`, which may be left out.
    public static func optional<Wrapped>(_ need: AskNeed<Wrapped>) -> AskNeed where Value == Wrapped? {
        AskNeed(
            parts: need.parts.map { AskAnyNeed(name: $0.name, kind: $0.kind, isOptional: true) },
            write: { $0.map(need.write) ?? [:] },
            read: { values in need.parts.allSatisfy { values[$0.name] == nil } ? .some(nil) : need.read(values).map(Optional.some) },
            check: need.check
        )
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
        both.writeFirst = { ($0 as? First).map(first.write) }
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
        all.writeFirst = firstTwo.writeFirst
        return all
    }
}

// MARK: - Read from outside

/// One value an action needs, with its type gone: what a form, a model or a
/// shortcut has to fill in.
nonisolated public struct AskAnyNeed: Sendable, Equatable {
    /// Its name in a request (`AskActionRequest.values`), in English.
    public let name: String
    /// What it is.
    public let kind: AskNeedKind
    /// Whether the action can be run without it.
    public let isOptional: Bool

    init(name: String, kind: AskNeedKind, isOptional: Bool = false) {
        self.name = name
        self.kind = kind
        self.isOptional = isOptional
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
