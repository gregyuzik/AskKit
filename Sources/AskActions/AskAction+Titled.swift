import Foundation

/// What an action about one of the app's things is called, and what it says of
/// some values, for a chat that reads a request by its title
/// (`AskChatActions.readsTitles` in AskCore).
nonisolated extension AskAction {
    /// The same, called `title` where all that is known is the thing it is
    /// about: what a reader types who knows what they want.
    ///
    ///     lend.titled { String(localized: "Lend \($0)") }
    ///
    /// **Only for an action whose `summary` says more than the thing**, "Lend
    /// Dune to Ana", or says it in words nobody types, "Mark Dune as lent". A
    /// summary such as "Pack Dune" is that title already.
    ///
    /// Or for one whose lookup knows other things than that of the actions of its
    /// kind above it in the list, as "Stop Watching" and "Watch" may: what a
    /// request names is otherwise looked for once for each kind of thing.
    ///
    /// Write it as the app's own commands are written, in each language: with
    /// the name as it stands, and with nothing around it that depends on the
    /// name.
    ///
    /// **Each call adds one**, for an action that people ask for in a few ways:
    ///
    ///     unwatch.titled { String(localized: "Stop watching \($0)") }
    ///         .titled { String(localized: "Remove \($0)") }
    ///
    /// A few, and no more than `AskActionList.mistakes` lets by: what is said in
    /// ever more ways is a model's to read. It tells of two actions about one kind
    /// of thing that have a title in common too, which a model then tells apart as
    /// if neither had it.
    ///
    /// **Where the action is about no thing, it is for the one value it needs**,
    /// with a place for it, as the title with two has (below):
    ///
    ///     quietHours.titled { String(localized: "No alerts from \($0)") }
    ///     theme.titled { String(localized: "Switch to \($0) mode") }
    ///
    /// - Parameter title: the title, for the title of the first thing the
    ///   action needs, which has to be in it.
    public func titled(_ title: @escaping @Sendable (String) -> String) -> AskAction {
        var action = self
        if erased.subject == nil, !erased.placeable.isEmpty {
            action.erased.titledValue.append { _, value in title(value) }
        } else {
            action.erased.titled.append(title)
        }
        return action
    }

    /// The same, called `title` with one value more in it: for how long, until
    /// when, how many, which of its choices.
    ///
    ///     hold.titled { String(localized: "Put \($0) on hold for \($1)") }
    ///
    /// **The value goes where your text has it**, so the translator puts it where
    /// the language does, before the verb or with a word of its own: "%1$@ für
    /// %2$@ zurücklegen". A request with a length, a day, a time, the hours or a
    /// number there, and your text around it, is that card. A choice is there by
    /// its own title, as it stands. Where that needs another form in the sentence,
    /// write the sentence out for each in `summary`.
    ///
    /// **An empty title is none**, for a request and among the list's `mistakes`. So
    /// one written for some of the choices alone gives "" for any other value, and for
    /// the mark that stands for one where a list is checked.
    ///
    /// It goes beside the title for the thing alone, and isn't needed where
    /// `summary` says the value. Each call adds one here too.
    ///
    /// - Parameter title: the title, for the title of the first thing the
    ///   action needs and the words for the value, both of which have to be in it.
    ///   The action needs one value of those kinds and no more, though it can be
    ///   optional.
    public func titled(_ title: @escaping @Sendable (_ thing: String, _ value: String) -> String) -> AskAction {
        var action = self
        // About no thing it is a mistake, which the list names as it does for
        // any title with a place for one.
        if erased.subject == nil { action.erased.titled.append { title($0, "") } } else { action.erased.titledValue.append(title) }
        return action
    }

    /// The same, for a switch: what a reader types to turn it on, and to turn it
    /// off.
    ///
    ///     dailyPick.titled(on: String(localized: "Turn on the daily pick"), off: String(localized: "Turn off the daily pick"))
    ///
    /// Two sentences, since a language can say one of them another way. It isn't
    /// needed where `summary` says both. Each call adds two more, "Show the daily
    /// pick" and "Hide the daily pick". AskCore's `AskSetting` takes them itself,
    /// for the action it gives.
    public func titled(on: String, off: String) -> AskAction where Input == Bool {
        var action = self
        action.erased.titledSwitch.append((on, off))
        return action
    }
}

nonisolated extension AskAnyAction {
    /// The most titles of one kind an action has.
    static let mostTitles = 4

    /// What a request can be the title of it by, as another action's is compared
    /// with it: a mark where the thing's name goes and another for the value, and
    /// the kind of thing, which tells two that share a title. `isOwn` is false for
    /// a button's words, which two actions in different sections may share.
    var claims: [(title: String, key: [String?], isOwn: Bool)] {
        let name = "\u{FFFC}", value = "\u{FFFD}", kind = told.kind
        let own = titled.map { $0(name) } + titlesWithAValue(for: name, value) + titledSwitch.flatMap { [$0.on, $0.off] }
        let button = subject == nil && needs.allSatisfy(\.isOptional) ? [title] : []
        return (own.map { ($0, true) } + button.map { ($0, false) }).filter { !$0.0.allSatisfy(\.isWhitespace) }.map { title, isOwn in
            (title, [kind, title.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)], isOwn)
        }
    }

    /// Its titles with a value in them, about `name` and with `value` for the value.
    /// One that says nothing for that, and is written for some of the choices alone,
    /// gives those.
    package func titlesWithAValue(for name: String, _ value: String) -> [String] {
        titledValue.flatMap { titled -> [String] in
            let title = titled(name, value)
            guard title.allSatisfy(\.isWhitespace), placeable.count == 1, case .choice(let choices) = placeable[0].kind else { return [title] }
            return choices.map { titled(name, $0.title) }
        }
    }

    /// The values a title can have a place for (`AskAction.titled(_:)`), which
    /// has to be one: each that code reads from a request, and a choice.
    package var placeable: [AskAnyNeed] {
        needs.filter { need in
            switch need.kind {
            case .number, .length, .lengthChoice, .day, .time, .hours, .choice: true
            default: false
            }
        }
    }

    /// What running it with `values` would do, in the app's own words, or nil
    /// where it has none for them: not its title, as
    /// `AskActionList.summary(of:)` says then.
    nonisolated(nonsending) package func summary(with values: [String: AskActionValue]) async -> String? { await says.summary(values) }

    /// What the button that runs it with `values` says, or nil where that is
    /// its title.
    nonisolated(nonsending) package func button(with values: [String: AskActionValue]) async -> String? { await says.button(values) }
}
