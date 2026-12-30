import AppIntents
import Foundation

import AskActions

/// What the library can do, each thing written once: a card runs it, and so
/// does the settings card's Returned button.
///
/// Its words are English literals, as `DemoDomain`'s are.
nonisolated struct DemoLibraryActions: Sendable {
    /// What `lend` and `takeBack` change. Made on the main actor and handed
    /// in, so the settings card that lists them shares them.
    let loans: DemoLoans
    /// What the review editor changes (`DemoReviewEditor`), shared with it for
    /// the same reason.
    let reviews: DemoReviews

    var all: AskActionList {
        AskActionList {
            lend
            takeBack
            review
            years
        }
    }

    /// A book already out is left as it was, with nothing to undo.
    var lend: AskAction<String, DemoLoanChange> {
        AskAction(
            id: "lend",
            title: "Mark as lent",
            detail: "It stays with your books, marked as out on loan.",
            systemImage: "book.closed",
            needs: .thing("book"),
            summary: { DemoRow.withID($0).map { "Mark \($0.displayTitle) as lent" } },
            refusal: Self.isOnTheShelf,
            change: { @MainActor id in
                guard loans.loans[id] == nil else { return .unchanged("\(Self.title(id)) is already marked as lent.") }
                return .changed("Marked \(Self.title(id)) as lent.", undo: loans.change(id, to: UUID().uuidString))
            },
            undo: { @MainActor (change: DemoLoanChange) in loans.undo(change) }
        )
    }

    var takeBack: AskAction<String, DemoLoanChange> {
        AskAction(
            id: "takeBack",
            title: "Returned",
            guide: "mark a lent book as returned",
            systemImage: "book",
            needs: .thing("book"),
            summary: { DemoRow.withID($0).map { "Mark \($0.displayTitle) as returned" } },
            refusal: Self.isOnTheShelf,
            change: { @MainActor id in
                guard loans.loans[id] != nil else { return .unchanged("\(Self.title(id)) isn't out on loan.") }
                return .changed("\(Self.title(id)) is back.", undo: loans.change(id, to: nil))
            },
            undo: { @MainActor (change: DemoLoanChange) in loans.undo(change) }
        )
    }

    /// Opens the editor (`DemoRoutes`), whose Save says what came of it.
    var review: AskAction<String, DemoReviewEdit> {
        AskAction(
            id: "review",
            title: "Write a review",
            detail: "It shows on the book's page.",
            systemImage: "square.and.pencil",
            needs: .thing("book"),
            summary: { DemoRow.withID($0).map { "Review \($0.displayTitle)" } },
            refusal: Self.isOnTheShelf,
            opens: .sheet,
            undo: { @MainActor (edit: DemoReviewEdit) in reviews.undo(edit) }
        )
    }

    /// Opens a page, and has nothing to undo.
    var years: AskAction<Void, Never> {
        AskAction(
            id: "years",
            title: "Show by year",
            detail: "How far back each shelf goes.",
            systemImage: "calendar",
            needs: .nothing,
            summary: { "Your library by year" },
            opens: .page
        )
    }

    private static func title(_ id: String) -> String { DemoRow.withID(id)?.displayTitle ?? "It" }

    private static let isOnTheShelf: @Sendable (String?) async -> String? = { id in
        guard let id, DemoRow.withID(id) == nil else { return nil }
        return "That isn't on the shelf any more."
    }
}

/// What the assistant can do.
nonisolated struct DemoAssistantActions: Sendable {
    /// Where reminders go. Made on the main actor and handed in, so the
    /// settings card that lists them shares it.
    let reminders: DemoReminderList

    var all: AskActionList { AskActionList { remind } }

    /// Its words are the reader's, or the model's reading of them, so the card
    /// shows the reminder as it will be kept.
    var remind: AskAction<(String, String?), DemoReminder> {
        AskAction(
            id: "remind",
            title: "Add Reminder",
            detail: "Kept in this demo until it quits.",
            systemImage: "bell",
            needs: .all(.text("what"), .optional(.text("when"))),
            summary: { what, when in ["Remind you to \(what)", when].compactMap(\.self).joined(separator: " ") },
            change: { @MainActor what, when in
                let reminder = DemoReminder(id: UUID(), text: what, when: when)
                reminders.add(reminder)
                return .changed("Reminder added: \([what, when].compactMap(\.self).joined(separator: ", ")).", undo: reminder)
            },
            undo: { @MainActor (reminder: DemoReminder) in reminders.remove(reminder) ? .undone : .gone }
        )
    }
}

/// "Add a Reminder" in the Shortcuts app: one of the assistant's actions,
/// outside its chat. The action does the work, says what it did and hands the
/// system what undoes it, so what is written here is only what App Intents
/// reads before the app runs.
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
        let done = try await actions.all.run(actions.remind.request(what, when), undoManager: undoManager)
        return .result(dialog: "\(done.line)")
    }
}
