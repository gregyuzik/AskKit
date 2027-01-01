public import AskActions
public import Foundation

/// What a chat can do for the reader when they ask it to, beside answering
/// (`AskDomain.chatActions`).
///
///     var chatActions: AskChatActions? { AskChatActions(Library.actions) }
///
/// The screen has a list of them to choose from, with no model asked. And each
/// request the model would get is first read on the device: a question goes to
/// the chat as it always did, and an order becomes a card with one of these
/// actions on it, which the reader confirms. `readsOrders` says for which
/// readers. `docs/ACTIONS.md` says what an action needs for either, and
/// `docs/ARCHITECTURE.md` how the reading works.
nonisolated public struct AskChatActions: Sendable {
    /// The app's actions, which the reader can choose from.
    public let list: AskActionList
    /// The actions a request in words can be for: `list`, unless the app gave
    /// the words a list of their own. The chat offers each of them, but for one
    /// that needs a thing the app doesn't say how to find (`AskNeed.found(by:)`).
    public let words: AskActionList
    /// What readers ask for and none of the actions does: what the chat can't
    /// do, and what it answers itself (`AskUncoveredAction.answeredInChat(_:guide:)`).
    /// With any named, each order for one of `list` is checked beside them before
    /// anything comes of it, which is one short generation more, and none for a
    /// question.
    public let uncovered: [AskUncoveredAction]
    /// For which readers a request is read for an order. The list to choose
    /// from is there for every reader, whatever this says.
    public let readsOrders: AskOrderReading
    /// Whether a request that is word for word the title of a card is that card
    /// at once, with no model: "Pack Dune", "Undo". Which titles those are, and
    /// what to add to an action that has none people type, `AskAction.titled(_:)`
    /// says.
    ///
    /// **It goes by the app's own words**, in the language it runs in, and by
    /// nothing else. With one word more, a question mark, or a name that two
    /// things have, the request is read as any other is. It comes before the
    /// app's own answer (`AskDomain.deterministicAnswer(for:)`).
    ///
    /// **Whatever `readsOrders` says**, and with no model on the device, since
    /// none reads it. What a card still needs is asked there too, "For how long?",
    /// where code can read the answer to all of it: any value but a text. A title
    /// that needs a text, such as who it is lent to, is asked about where requests
    /// are read, and so is one with a value that can be taken away
    /// (`AskNeed.optional(_:clearsWhenLeftOut:)`), since "none" is an answer too.
    public let readsTitles: Bool
    /// Whether one of the actions goes and looks at how something is, as
    /// "Check the Waiting List" does, so that "see if my hold has come in" is
    /// an order. Where none does, that is a question like any other.
    public let goesAndLooks: Bool
    /// Whether one of the actions writes down what the reader tells it, as
    /// "Mark as Returned" or "Log a Run" does, so that "Dune is back" and "I ran
    /// five kilometres" are orders. Where none does, each is a remark for the
    /// chat to answer.
    public let writesDown: Bool

    /// Whether one request can ask for a few changes, up to three: "Put Dune on
    /// hold and lend Emma", "Lend Dune, Emma and Persuasion".
    ///
    /// Each comes on a card of its own, one at a time: the next once the reader has
    /// said yes or no to the one before. Nothing is done without its own yes, and
    /// each has its own Undo. Anything else they write ends what hasn't come yet,
    /// and the chat says so.
    ///
    /// **Only where all of it is titles of the app's cards** (`readsTitles`, which
    /// this needs), joined as a list is in the reader's language or by a comma, and
    /// told with no model. So it works where `readsOrders` leaves their language out too, for
    /// titles that are asked about there. With a name in it that is any words, "Lend
    /// Dune to Ana and rate Emma", a request is read as one order, as it is where
    /// this is off: the chat takes up the first and says that its card is for one
    /// change. An action that takes several things (`AskNeed.things(_:upTo:)`) has
    /// them on one card.
    ///
    /// **Off unless you turn it on**, apart from `readsTitles`, since a thread that
    /// an app draws itself over `AskEngine` has to ask for each of the others
    /// (`AskTurnEvent.furtherChanges(_:)`).
    public let readsSeveral: Bool

    /// What the chat can do.
    ///
    /// **The words can have a list of their own**, where what serves a reader
    /// who chooses serves a model badly: one that leaves out an action people
    /// find in the list and never ask for, or has one "mute" where the list has
    /// a row for each kind of alert. Its actions keep their names and their
    /// lines for the model (`AskAction.known(as:)`, `AskAction.guide`) apart
    /// from the titles people see:
    ///
    ///     AskChatActions(Library.actions, inWords: Library.spoken)
    ///
    /// A card from either is run and undone. An action in both, by its `id`, is
    /// `list`'s when it runs.
    ///
    /// - Parameters:
    ///   - list: the app's actions.
    ///   - words: those a request in words can be for, or nil for all of `list`.
    ///   - uncovered: what readers will ask for that isn't in the list. The
    ///     model is held to a closed list, and one that is close to what was
    ///     asked draws it: name what is close and can't be done, such as
    ///     selling a book beside lending one. A few will do. Name there too what
    ///     readers say like an order and the chat answers itself, "show me
    ///     everything by Le Guin", with `AskUncoveredAction.answeredInChat(_:guide:)`.
    ///   - readsOrders: for which readers a request is read for an order:
    ///     every one, unless you say otherwise.
    ///   - readsTitles: whether a request that is the title of a card, and
    ///     nothing more, is that card with no model asked. The app's lookups
    ///     (`AskNeed.found(by:)`) then run for every request, a question too, so
    ///     leave it out where one of them waits for a network.
    ///   - goesAndLooks: whether one of the actions goes and looks at how
    ///     something is, which readers ask for in words close to a question's.
    ///     Leave it out where none does: "see if" is then a question, and the
    ///     model has one thing less to choose between.
    ///   - writesDown: whether one of the actions writes down what the reader
    ///     did, what happened or how a thing is, which they report and don't ask
    ///     for. Leave it out where none does, for the same reason.
    ///   - readsSeveral: whether one request can ask for up to three changes by
    ///     their titles, which then come one after another. It does nothing without
    ///     `readsTitles`.
    public init(
        _ list: AskActionList, inWords words: AskActionList? = nil, uncovered: [AskUncoveredAction] = [],
        readsOrders: AskOrderReading = .always, readsTitles: Bool = false, goesAndLooks: Bool = false, writesDown: Bool = false,
        readsSeveral: Bool = false
    ) {
        self.list = list
        self.words = words ?? list
        self.uncovered = uncovered
        self.readsOrders = readsOrders
        self.readsTitles = readsTitles
        self.goesAndLooks = goesAndLooks
        self.writesDown = writesDown
        self.readsSeveral = readsSeveral
    }

    /// Whether a request is read for an order where the reader uses `locale`, or the
    /// device's own.
    func readsOrders(in locale: Locale?) -> Bool { readsOrders.covers((locale ?? .current).language) }

    /// The list that has the action with this id: the reader's own first.
    package func holding(_ id: String) -> AskActionList { list[id] == nil && words[id] != nil ? words : list }
}

/// For which readers a chat with actions reads each request for an order
/// (`AskChatActions.readsOrders`), by the language they use.
///
///     AskChatActions(Library.actions, readsOrders: .never)
///     AskChatActions(Library.actions, readsOrders: .in("en", "de", "pt-BR"))
///
/// How well a request is read differs by language and by the app's own actions,
/// so an app can start with the list to choose from alone, and turn the reading
/// on in each language it has measured (`docs/EVALUATING.md`).
///
/// **The language is the reader's**, `Locale.current`'s, which is what the model
/// that reads a request is told they use. AskKit never works out what language a
/// question is in, here or for its answer: an English request on a phone in
/// German is read where German is.
///
/// **Where a request isn't read**, the turn is what it is in a chat with no
/// actions, and the model is told of none. "Undo that" in words goes with it,
/// since that same reading is what tells it from a question: each card keeps
/// its Undo. What is a card by its title alone is one all the same
/// (`AskChatActions.readsTitles`).
nonisolated public struct AskOrderReading: Sendable, Equatable {
    /// The languages to read requests in, or nil for all.
    let languages: [Locale.Language]?

    /// Every request, whatever language the reader uses.
    public static let always = AskOrderReading(languages: nil)

    /// No request: the reader chooses from the list.
    public static let never = AskOrderReading(languages: [])

    /// The requests of readers who use one of these languages, each by its
    /// identifier: "en", "pt-BR", "zh-Hans".
    ///
    /// One named without a region covers all of its regions, as "de" covers
    /// German in Austria, and one named with a region covers that region alone,
    /// or the countries in it, as "es-419" covers Latin America's.
    /// A script counts always, and is the likeliest where you name none: "zh" is
    /// "zh-Hans", and "zh-Hant" is a language of its own.
    public static func `in`(_ identifiers: String...) -> AskOrderReading {
        .in(identifiers.map(Locale.Language.init(identifier:)))
    }

    /// The same, from a list of languages.
    public static func `in`(_ languages: [Locale.Language]) -> AskOrderReading {
        AskOrderReading(languages: languages)
    }

    /// Whether the requests of a reader who uses `language` are read.
    func covers(_ language: Locale.Language) -> Bool {
        guard let languages else { return true }
        return languages.contains { named in
            guard named.isSpoken(as: language) else { return false }
            guard let place = named.region, let readers = language.filledIn.region else { return true }
            return place.holds(readers)
        }
    }

    /// The identifiers named that are no language's, "jp" for Japanese among
    /// them, which no reader uses.
    var strangers: [String] {
        (languages ?? []).filter { $0.filledIn.languageCode?.isISOLanguage != true }.map(\.minimalIdentifier)
    }
}

/// Something readers ask a chat for that none of the app's actions does, so that
/// the chat doesn't offer what comes closest: it says that it can't be done, or
/// answers it itself.
///
///     AskUncoveredAction("sell", guide: "sell a book or give it away")
///     AskUncoveredAction.answeredInChat("find", guide: "show, list, count or suggest some of their books, to read here in the chat")
nonisolated public struct AskUncoveredAction: Sendable, Identifiable {
    /// Its name in code. No action in the list has it.
    public let id: String
    /// What it is, in a short English phrase: "sell a book or give it away".
    public let guide: String
    /// What to answer, in the reader's language: where to do it, or why it
    /// can't be done. Nil says that it can't be done here, and what can. Nil too
    /// for what the chat answers itself.
    public let line: String?
    /// Whether the chat answers it itself (`answeredInChat(_:guide:)`).
    public let isAnsweredInChat: Bool

    /// Something the chat can't do, and says so.
    public init(_ id: String, guide: String, line: String? = nil) {
        self.init(id, guide: guide, line: line, isAnsweredInChat: false)
    }

    private init(_ id: String, guide: String, line: String?, isAnsweredInChat: Bool) {
        self.id = id
        self.guide = guide
        self.line = line
        self.isAnsweredInChat = isAnsweredInChat
    }

    /// Something that is said like an order and that the chat's own model and
    /// tools answer: "show me everything by Le Guin", "pick me something for a
    /// rainy evening".
    ///
    /// The model that looks for an action has to choose from the list, and takes
    /// one of these for whatever comes closest. Named there, it is this, and the
    /// request goes on to the chat as a question does, with no card and nothing
    /// said. Where one reading of it has this and another an action, that is
    /// offered to say yes or no to only where what was named says that it was
    /// meant, as the book in "write a review of Emma" does, and a no goes to the
    /// chat. An action that needs no thing counts by its title, one that opens a
    /// thing by a title of more than one word, or by any word of it where the app
    /// says that it opens one item (`AskAction.openingOneItem()`), and one that is
    /// asked about first (`isConfirmedFirst`) never does. One of these is enough for
    /// all the chat reads, lists and suggests.
    ///
    /// - Parameter guide: what it is, in a short English phrase that says it is
    ///   to read in the chat: an app with an action that opens a screen of theirs
    ///   has "show" in both.
    public static func answeredInChat(_ id: String, guide: String) -> AskUncoveredAction {
        AskUncoveredAction(id, guide: guide, line: nil, isAnsweredInChat: true)
    }
}

nonisolated extension AskThingWords {
    /// The things among `things` these words can mean, by title: those named
    /// so, whatever their case and accents, or else those whose title holds
    /// every one of the words ("ring lord"), or else those whose title the
    /// words hold ("the Hobbit book"). A number is one word, and the same number only:
    /// "Air Max 97" is no Air Max 9. It is the same however it is written, as 1, 01 and ١
    /// are, and of two things that differ in that alone the one written as the words
    /// have it is meant.
    ///
    ///     .thing("book").found { @MainActor words in
    ///         words.matches(among: library.books.map { AskThing($0.id, $0.title) })
    ///     }
    ///
    /// With no name, or with one the reader didn't write and nothing has, as
    /// where the model translated it, those the whole request names. Empty
    /// where nothing fits, and never the nearest.
    ///
    /// `AskCalledThing` in place of `AskThing` finds one by who made it too, and in
    /// another script.
    public func matches(among things: [AskThing]) -> [AskThing] {
        guard !name.isEmpty else { return AskMatching.named(in: request, among: things) }
        // A name they did write is the only one looked for: in "lend Ulysses to
        // Emma", with no Ulysses, Emma is no book of theirs.
        guard !AskMatching.says(name, in: request) else { return named(among: things) }
        // One they didn't is what the chat was on before, which "it" means and
        // "and The Hobbit too" doesn't.
        let written = AskMatching.named(in: request, among: things).filter { AskMatching.writes($0.title, in: request) }
        guard written.isEmpty else { return written }
        let found = named(among: things)
        return found.isEmpty ? AskMatching.named(in: request, among: things) : found
    }

    private func named(among things: [AskThing]) -> [AskThing] {
        let plain = AskMatching.plainNumbers(name)
        let same = AskMatching.those(of: things, holding: name).filter { AskMatching.isTitle(AskMatching.plainNumbers($0.title), named: plain) }
        guard same.isEmpty else { return AskMatching.asWritten(same, in: name) }
        // A number tells one from another though it is a single digit.
        let digits = plain.split { !$0.isLetter && !$0.isNumber }.filter { $0.count == 1 && $0.allSatisfy(\.isNumber) }
        let words = AskMatching.words(of: name) + digits.map { String($0) }
        let holding = words.first.map { first in
            AskMatching.those(of: things, holding: first).filter { thing in words.allSatisfy { AskMatching.opensAWord($0, of: thing.title) } }
        } ?? []
        return holding.isEmpty ? AskMatching.named(in: name, among: things) : AskMatching.asWrittenFirst(holding, by: name) { [$0.title] }
    }
}
