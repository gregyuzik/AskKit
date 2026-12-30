import AppIntents
import Foundation

import AskActions
import AskCore

/// What the library can do, each thing written once: the chat offers it when
/// the reader asks (`DemoDomain.chatActions`), a card runs it, and so does the
/// settings card's Returned button.
///
/// Its words are English literals, as `DemoDomain`'s are.
nonisolated struct DemoLibraryActions: Sendable {
    /// What `lend` and `takeBack` change. Made on the main actor and handed
    /// in, so the settings card that lists them shares them.
    let loans: DemoLoans
    /// What the review editor changes (`DemoReviewEditor`), shared with it for
    /// the same reason.
    let reviews: DemoReviews
    /// What the rest of them change.
    let choices: DemoChoices

    var all: AskActionList {
        AskActionList {
            lend
            takeBack
            review
            rate
            note
            rest
            pack
            years
            sort
            dailyPick
            quietHours
        }
    }

    /// A book already out is left as it was, with nothing to undo.
    var lend: AskAction<String, DemoLoanChange> {
        AskAction(
            id: "lend",
            title: "Mark as lent",
            detail: "It stays with your books, marked as out on loan.",
            guide: "mark a book as lent out to someone",
            systemImage: "book.closed",
            needs: Self.book,
            summary: { DemoRow.withID($0).map { "Mark \($0.displayTitle) as lent" } },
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
            guide: "mark a lent book as returned, back home",
            systemImage: "book",
            needs: Self.book,
            summary: { DemoRow.withID($0).map { "Mark \($0.displayTitle) as returned" } },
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
            guide: "write a review of a book",
            systemImage: "square.and.pencil",
            needs: Self.book,
            summary: { DemoRow.withID($0).map { "Review \($0.displayTitle)" } },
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
            guide: "open the page of the library by year",
            systemImage: "calendar",
            needs: .nothing,
            summary: { "Your library by year" },
            opens: .page
        )
    }

    var rate: AskAction<(String, Int), DemoThingChange<Int>> {
        AskAction(
            id: "rate",
            title: "Rate",
            guide: "give something a rating in stars",
            systemImage: "star",
            needs: .all(Self.thing, .number("stars", in: 1...5)),
            summary: { id, stars in "Give \(Self.title(id)) \(stars) of 5" },
            change: { @MainActor id, stars in change(\.ratings, of: id, to: stars, "\(Self.title(id)): \(stars) of 5.") },
            undo: { @MainActor (change: DemoThingChange<Int>) in choices.undo(change.value, of: \.ratings[change.thing]) }
        )
    }

    var note: AskAction<(String, String), DemoThingChange<String>> {
        AskAction(
            id: "note",
            title: "Add a note",
            guide: "write a note on something they own",
            systemImage: "note.text",
            needs: .all(Self.thing, .text("note", upTo: 200)),
            summary: { id, note in "Note on \(Self.title(id)): “\(note)”" },
            change: { @MainActor id, note in change(\.notes, of: id, to: note, "Noted on \(Self.title(id)).") },
            undo: { @MainActor (change: DemoThingChange<String>) in choices.undo(change.value, of: \.notes[change.thing]) }
        )
    }

    var rest: AskAction<(String, Duration), DemoThingChange<Date>> {
        AskAction(
            id: "rest",
            title: "Leave out of picks",
            guide: "stop suggesting something for a while",
            systemImage: "moon.zzz",
            needs: .all(Self.thing, .length("length", in: .seconds(86_400) ... .seconds(365 * 86_400))),
            summary: { id, length in "Leave \(Self.title(id)) out for \(length.formatted(.units(allowed: [.weeks, .days], width: .wide)))" },
            change: { @MainActor id, length in
                change(\.rests, of: id, to: .now + length / .seconds(1), "\(Self.title(id)) stays out of the picks.")
            },
            undo: { @MainActor (change: DemoThingChange<Date>) in choices.undo(change.value, of: \.rests[change.thing]) }
        )
    }

    /// Several things on one card.
    var pack: AskAction<[String], AskRewrite<[String]>> {
        AskAction(
            id: "pack",
            title: "Put in the bag",
            guide: "pack things in the travel bag",
            systemImage: "bag",
            needs: .things("thing", named: "things", upTo: 5).found(by: Self.find),
            summary: { "Pack " + $0.map(Self.title).formatted(.list(type: .and)) },
            change: { @MainActor ids in
                let bag = choices.values.bag
                let more = ids.filter { !bag.contains($0) }
                guard !more.isEmpty else { return .unchanged("Already in the bag.") }
                return .changed("In the bag.", undo: choices.set(\.bag, to: bag + more))
            },
            undo: { @MainActor (bag: AskRewrite<[String]>) in choices.undo(bag, of: \.bag) }
        )
    }

    var sort: AskAction<DemoChoices.Order, AskRewrite<DemoChoices.Order>> {
        AskAction(
            id: "sort", title: "Sort the library", guide: "sort the library by title, year or kind", systemImage: "arrow.up.arrow.down",
            needs: .choice("order", DemoChoices.Order.allCases) { $0.name },
            summary: { "Sort the library \($0.name.lowercased())" },
            get: { @MainActor in choices.values.order }, set: { @MainActor in choices.set(\.order, to: $0) },
            line: { "Sorted \($0.name.lowercased())." }
        )
    }

    var dailyPick: AskAction<Bool, AskRewrite<Bool>> {
        AskAction(
            id: "dailyPick", title: "Daily pick", guide: "turn the daily pick on or off", systemImage: "sparkles",
            needs: .onOff(), summary: { "Turn the daily pick \($0 ? "on" : "off")" },
            get: { @MainActor in choices.values.dailyPick }, set: { @MainActor in choices.set(\.dailyPick, to: $0) },
            line: { $0 ? "A pick comes every day." : "No more daily picks." }
        )
    }

    var quietHours: AskAction<AskHours, AskRewrite<AskHours?>> {
        AskAction(
            id: "quietHours",
            title: "Set quiet hours",
            guide: "set the hours with no notifications",
            systemImage: "bell.slash",
            needs: .hours("hours"),
            summary: { "Quiet from \($0.from) to \($0.until)" },
            change: { @MainActor hours in .changed("Quiet from \(hours.from) to \(hours.until).", undo: choices.set(\.quietHours, to: hours)) },
            undo: { @MainActor (hours: AskRewrite<AskHours?>) in choices.undo(hours, of: \.quietHours) }
        )
    }

    /// Sets what `part` holds for one thing.
    @MainActor private func change<Value>(
        _ part: WritableKeyPath<DemoChoices.Values, [String: Value]>, of id: String, to value: Value, _ line: String
    ) -> AskChange<DemoThingChange<Value>> {
        .changed(line, undo: DemoThingChange(thing: id, value: choices.set(part.appending(path: \.[id]), to: value)))
    }

    private static func title(_ id: String) -> String { DemoRow.withID(id)?.displayTitle ?? "It" }

    /// One of the library's books. Looked for among everything, so that a
    /// record asked for is told apart from a book that isn't there.
    private static let book = AskNeed<String>.thing("book").found(by: find).refusing { id in
        guard let row = DemoRow.withID(id) else { return "That isn't on the shelf any more." }
        return row.kind == .book ? nil : "\(row.title) isn't a book."
    }

    private static let thing = AskNeed<String>.thing("thing").found(by: find)

    private static let find: AskAnyNeed.Find = { words in words.matches(among: DemoRow.all.map { AskThing($0.id, $0.title) }) }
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
