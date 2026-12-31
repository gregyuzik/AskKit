import AppIntents

import AskActions
import AskIntents

// Two of the demo's actions in the Shortcuts app. Each action does the work,
// says what it did and has its undo, so what is written here is only what App
// Intents reads from the source as the app is built. A window has the undo with
// `askUndoesIntents()` (`AskKitDemoApp`).

/// "Add a Reminder": one of the assistant's actions, outside its chat.
struct DemoReminderIntent: UndoableIntent {
    static let title: LocalizedStringResource = "Add a Reminder to the Demo"
    static let description = IntentDescription("Keep a reminder in the demo until it quits.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Reminder", requestValueDialog: "What would you like to be reminded of?")
    var what: String
    @Parameter(title: "When")
    var when: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Remind me to \(\.$what)") { \.$when }
    }

    @Dependency private var actions: DemoAssistantActions

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let done = try await run(actions.remind.request(what, when), of: actions.all)
        return .result(dialog: "\(done.line)")
    }
}

/// "Lend Books": one of the library's, done to several books as one change.
struct DemoLendIntent: UndoableIntent {
    static let title: LocalizedStringResource = "Lend Books in the Demo"
    static let description = IntentDescription("Mark books of the demo's as lent.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Books", requestValueDialog: "Which books?")
    var books: [DemoBookEntity]

    static var parameterSummary: some ParameterSummary {
        Summary("Lend \(\.$books)")
    }

    @Dependency private var actions: DemoLibraryActions

    /// Hands the books on, for the shortcut's next action.
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[DemoBookEntity]> {
        try await run(books.map { actions.lend.request($0.id) }, of: actions.all)
        return .result(value: books)
    }

    /// What `DemoLaunchArgument.lends` runs.
    static func lendTwoBooks() async throws {
        let intent = DemoLendIntent()
        intent.books = DemoRow.all.filter { $0.kind == .book }.prefix(2).map(DemoBookEntity.init)
        _ = try await intent(donate: false)
    }
}

/// A book of the demo's, as a shortcut picks one.
nonisolated struct DemoBookEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Book"
    static let defaultQuery = DemoBookQuery()

    let id: String
    let title: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }

    init(_ row: DemoRow) {
        id = row.id
        title = row.title
    }
}

nonisolated struct DemoBookQuery: EnumerableEntityQuery {
    func entities(for identifiers: [String]) async throws -> [DemoBookEntity] {
        identifiers.compactMap { DemoRow.withID($0) }.map(DemoBookEntity.init)
    }

    func allEntities() async throws -> [DemoBookEntity] {
        DemoRow.all.filter { $0.kind == .book }.map(DemoBookEntity.init)
    }
}
