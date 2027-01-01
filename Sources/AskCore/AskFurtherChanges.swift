/// The changes a request asked for beside the one its turn is about, each as a
/// request of its own in the reader's words
/// (`AskTurnEvent.furtherChanges(_:)`).
///
/// One request can ask for a few changes where the app says so
/// (`AskChatActions.readsSeveral`): "Lend Dune to Ana and rate Emma five stars".
/// They come one at a time, each on a card with its own yes, once the one before
/// it is over.
nonisolated public struct AskFurtherChanges: Codable, Sendable, Equatable {
    /// Those still to come, in the order they were asked for.
    public var next: [String]
    /// Those past the most one request is read for (`most`), which don't come.
    public var leftOut: [String]

    /// The most changes that one request is read for, the first included.
    public static let most = 3

    /// What is to come and what isn't, each as given.
    public init(next: [String], leftOut: [String] = []) {
        self.next = next
        self.leftOut = leftOut
    }

    /// All but the first of `changes`, which is its turn's own, or nil where
    /// there is no other.
    init?(after changes: [String]) {
        guard changes.count > 1 else { return nil }
        self.init(next: Array(changes.prefix(Self.most).dropFirst()), leftOut: Array(changes.dropFirst(Self.most)))
    }
}
