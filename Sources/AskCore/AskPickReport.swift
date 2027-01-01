/// What came of reading one request ahead of the chat's session, where the
/// domain has actions (`AskDomain.chatActions`): what it was taken for, how
/// long that took, or why it wasn't read. The engine hands one to
/// `AskLogSink.pick(_:)` for each request the model would have got, and for one
/// it told by its title.
nonisolated public struct AskPickReport: Sendable, Equatable {
    /// What the request was taken for.
    ///
    /// **Open** (`@nonexhaustive`): a later version may add a case, so a host's
    /// `switch` over it takes `@unknown default`.
    @nonexhaustive
    nonisolated public enum Outcome: Sendable, Equatable {
        /// A question, which went on to the session.
        case question
        /// A question about doing something in the app, "Can I rate a record?"
        /// or "How do I lend a book?", which went on to the session as any other
        /// does.
        case howTo
        /// An order for the action with this name, which is its id unless it was
        /// given another (`AskAction.known(as:)`), or "undo" or "undo_all" for
        /// changes the chat's own cards made. What came of it is the turn's
        /// answer: a card, or what the app asks or says in place of one.
        case order(String)
        /// An order for something the chat can't do: one the app named
        /// (`AskUncoveredAction.id`), or nil for anything else.
        case uncovered(String?)
        /// What is said like an order and the chat answers itself, by the id the app
        /// gave it (`AskUncoveredAction.answeredInChat(_:guide:)`), which went on to
        /// the session as a question does.
        case answeredInChat(String)
        /// An order the readings of it don't agree on, where the list is long
        /// enough for two: the names of the actions the reader was given to
        /// choose from, best first.
        case unsure([String])
        /// An order for this many changes (`AskChatActions.readsSeveral`). Each is
        /// then read as an order of its own, with a report of its own.
        case several(Int)
        /// It wasn't read, and went on to the session.
        case skipped(Skip)
        /// Reading it failed, with the error's tag (`AskTriage.tag(for:)`), or
        /// ran out of time, "timedOut". It went on to the session.
        case failed(String)
    }

    /// Why a request wasn't read.
    ///
    /// **Open** (`@nonexhaustive`): a later version may add a case, so a host's
    /// `switch` over it takes `@unknown default`.
    @nonexhaustive
    nonisolated public enum Skip: String, Sendable, Equatable, CaseIterable {
        /// It was asked from outside the chat (`AskTurnMode.standalone`), where
        /// there is no card.
        case standalone
        /// "Another pick" asks a question again.
        case reroll
        /// The app wrote it, as a starter is, and knows it for a question.
        case starter
        /// It came with a photo, which an action can't take.
        case photo
        /// The on-device model can't serve, whatever answers the question.
        case noOnDeviceModel
        /// The seam's sessions can't fill a form (`AskSession.fill(_:prompt:maximumTokens:until:)`).
        case unsupported
        /// It was one of the answers the app had offered, said that none of them was
        /// it, or was all of the value that the app had asked for, which code reads.
        case choice
        /// The app has none read in the reader's language
        /// (`AskChatActions.readsOrders`).
        case language
    }

    /// What the request was taken for.
    public let outcome: Outcome
    /// How long reading it took, its check beside what the app can't do
    /// (`AskChatActions.uncovered`) and its second reading included, and not
    /// what came after: for an order, its values and its card.
    public let duration: Duration
    /// Whether it was told for an order by its words being the title of the
    /// action's card, with no model (`AskChatActions.readsTitles`).
    public let isByTitle: Bool

    /// A report with each field as given.
    public init(outcome: Outcome, duration: Duration, isByTitle: Bool = false) {
        self.outcome = outcome
        self.duration = duration
        self.isByTitle = isByTitle
    }

    /// The `[pick]` line: ids of the app's own and nothing the reader said.
    public var line: String {
        let what = switch outcome {
        case .question: "question"
        case .howTo: "question of how to"
        case .order(let id): "order \(id)"
        case .uncovered(let id): "order for what isn't covered\(id.map { " (\($0))" } ?? "")"
        case .answeredInChat(let id): "what the chat answers (\(id))"
        case .unsure(let ids): "order for one of \(ids.joined(separator: ", "))"
        case .several(let count): "order for \(count) changes"
        case .skipped(let why): "skipped, \(why.rawValue)"
        case .failed(let tag): "failed, \(tag)"
        }
        return "[pick] \(what)\(isByTitle ? " by its title" : "") in \(duration.wholeMilliseconds)ms"
    }
}
