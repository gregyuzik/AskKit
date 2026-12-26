#if canImport(FoundationModels) && (os(iOS) || os(macOS) || os(visionOS))

public import Foundation

/// The things an app has filed in Spotlight, described once so that Ask can
/// search them.
///
///     let spotlight = AskSpotlightItems(
///         "books and records the reader owns",
///         kinds: ["book": "com.example.library.books", "record": "com.example.library.records"],
///         with: [.releaseDate, .rating]
///     )
///
/// Give it to an `AskSpotlightDomain`, which needs nothing else but a brand,
/// or to an `AskSpotlightTool` among tools of your own.
///
/// **Ask can search only by what is filed.** The words of a title, an author,
/// a genre, a description and the keywords are searched. Say in `with` which
/// items carry a date or a rating: without it the model isn't offered a search
/// by date or an order, so it can't promise one that would find nothing.
nonisolated public struct AskSpotlightItems<Row: AskRow>: Sendable {
    /// What the items are, in a few English words, as the model reads it.
    let things: String
    /// The model's name for each kind, with the domain it is filed under.
    let kinds: [(name: String, domain: String)]
    let fields: Set<AskSpotlightField>
    let inEnglish: Bool
    let makeRow: @Sendable (AskSpotlightRow) async -> Row?
    var index = AskSpotlightIndex.system

    /// The app's things, with a row type of the app's own.
    ///
    /// - Parameters:
    ///   - things: What they are, in a few English words that follow "the":
    ///     "books and records the reader owns".
    ///   - kinds: A singular English name for each kind, with the domain its
    ///     items are filed under: their `domainIdentifier`, or the entity
    ///     type's name for items filed with `indexAppEntities(_:)`. Only these
    ///     domains are searched. With none, everything filed under the app is,
    ///     the system's own things among it, such as the app's windows.
    ///   - fields: Which dates and ratings the items carry.
    ///   - inEnglish: Whether the items are in English whatever language the
    ///     reader asks in, such as a catalog an app ships. Spotlight matches
    ///     words within one language, so the model then translates them. Leave
    ///     it out for items in the reader's own language.
    ///   - row: The app's own row for an item found, by its `id`. Return nil
    ///     for an item the app no longer has, and the answer leaves it out.
    ///     It is asked for every item a search finds, more than the model is
    ///     shown, since the model is told how many there are.
    public init(
        _ things: String,
        kinds: KeyValuePairs<String, String> = [:],
        with fields: Set<AskSpotlightField> = [],
        inEnglish: Bool = false,
        row: @escaping @Sendable (AskSpotlightRow) async -> Row?
    ) {
        self.things = things
        self.kinds = kinds.map { (name: $0.key, domain: $0.value) }
        self.fields = fields
        self.inEnglish = inEnglish
        self.makeRow = row
    }

    /// What of `found` the app still has, each with the app's own row. The
    /// index can hold an item the app has deleted, and only the app can say
    /// so, so it is asked about every one, and a count is of what is there.
    ///
    /// - Throws: `CancellationError` once the task is cancelled.
    func present(among found: [AskSpotlightRow]) async throws -> [(filed: AskSpotlightRow, row: Row)] {
        var present: [(filed: AskSpotlightRow, row: Row)] = []
        for filed in found {
            try Task.checkCancellation()
            if let row = await makeRow(filed) { present.append((filed, row)) }
        }
        return present
    }
}

nonisolated extension AskSpotlightItems where Row == AskSpotlightRow {
    /// The app's things, shown as Spotlight has them. The other initializer
    /// says what each parameter is.
    public init(
        _ things: String, kinds: KeyValuePairs<String, String> = [:],
        with fields: Set<AskSpotlightField> = [], inEnglish: Bool = false
    ) {
        self.init(things, kinds: kinds, with: fields, inEnglish: inEnglish) { $0 }
    }
}

/// A date or a rating that an app files with its items, which Ask can then
/// search and sort by.
///
/// **Open** (`@nonexhaustive`): a later version may add a case, so a host's
/// `switch` over it takes `@unknown default`.
@nonexhaustive
nonisolated public enum AskSpotlightField: Sendable, Hashable {
    /// When the thing itself came out, filed as `contentCreationDate`.
    case releaseDate
    /// When it was added to the app, filed as `addedDate`.
    case dateAdded
    /// How it is rated, filed as `rating`.
    case rating
}

/// One item as Spotlight has it: a row for an app that needs none of its own,
/// and what an app with one makes its row from.
nonisolated public struct AskSpotlightRow: AskRow {
    /// The identifier the item was filed under (`uniqueIdentifier`). For an
    /// item filed with `indexAppEntities(_:)` that is the entity type's name, a
    /// slash and the entity's own id, such as "BookEntity/42".
    public let id: String
    /// Its title, or its display name where it was filed without one.
    public let title: String
    /// Which of the app's kinds it is, by the name the app gave that kind.
    public let kind: String?
    /// The first of its `authorNames`.
    public let creator: String?
    /// Its genre.
    public let genre: String?
    /// Its `contentDescription`.
    public let summary: String?
    /// Its `contentCreationDate`, where the app says it files `.releaseDate`.
    public let released: Date?
    /// Its `addedDate`, where the app says it files `.dateAdded`.
    public let added: Date?
    /// Its `rating`, where the app says it files `.rating`.
    public let rating: Double?

    /// The title, which the model reads and names it by.
    public var displayTitle: String { title }

    /// An item, for a preview or a test of the app's own.
    public init(
        id: String, title: String, kind: String? = nil, creator: String? = nil, genre: String? = nil,
        summary: String? = nil, released: Date? = nil, added: Date? = nil, rating: Double? = nil
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.creator = creator
        self.genre = genre
        self.summary = summary
        self.released = released
        self.added = added
        self.rating = rating
    }
}

#endif
