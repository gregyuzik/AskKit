/// What came of taking a change back.
///
/// **Whole or not at all, and only where what it wrote is still there.** What
/// was changed since, on this device or another, is the reader's, and an undo
/// leaves it alone.
///
/// **Open** (`@nonexhaustive`): a later version may add a case, so a `switch`
/// over it takes `@unknown default`.
@nonexhaustive
nonisolated public enum AskUndoOutcome: Sendable, Equatable {
    /// It is as it was before the change.
    case undone
    /// It was changed since, or this change has been taken back already. It
    /// stays as it is.
    case changedSince
    /// It was deleted for good.
    case gone
    /// It can't be put back here and now, for a reason of the app's, which it
    /// says in the reader's language. Nothing was changed.
    case refused(String)
    /// It couldn't be read or saved. Nothing was changed, and it can be tried
    /// again.
    case notSaved
    /// The app no longer has the action, or can't read what it kept.
    case unknown

    /// Why nothing was put back, in the reader's language, or nil where it was.
    public var line: String? {
        switch self {
        case .undone: nil
        case .changedSince: AskActionWords.changedSince
        case .gone: AskActionWords.gone
        case .refused(let line): line
        case .notSaved: AskActionWords.notSaved
        case .unknown: AskActionWords.unknown
        }
    }
}

/// A value a change wrote over, and what it wrote: what an undo needs to keep
/// of it.
///
///     struct Rename: Codable { let book: String; let name: AskRewrite<String> }
///
///     guard let book = library.book(rename.book) else { return .gone }
///     return try rename.name.putBack(over: book.name) { try library.rename(book, to: $0) }
///
/// For several fields that go back together, make them one `Value`: with one
/// of them changed since, none is put back.
nonisolated public struct AskRewrite<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public let before: Value
    public let after: Value

    public init(before: Value, after: Value) {
        self.before = before
        self.after = after
    }

    /// Has `write` put `before` back, where `now`, what is there, still is what
    /// was written.
    ///
    /// Read `now` where nothing can come between the two, as on the main actor
    /// with no `await`.
    public func putBack(over now: Value, _ write: (Value) throws -> Void) rethrows -> AskUndoOutcome {
        guard now == after else { return .changedSince }
        try write(before)
        return .undone
    }
}
