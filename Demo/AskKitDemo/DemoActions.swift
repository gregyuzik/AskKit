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
            AskActionSection("Loans", guide: "lending books and getting them back") {
                lend
                takeBack
                loanLength
            }
            AskActionSection("Your Things", guide: "one of their things: its rating, notes and details, when it is suggested, packing it") {
                review
                rate
                note
                detail
                bought
                goodFor
                rest
                pack
            }
            AskActionSection("The Library", guide: "the whole library: its name and order, a new shelf, the daily pick and quiet hours") {
                shelf
                libraryName
                years
                sort
                dailyPick
                pickTime
                quietHours
            }
        }
    }

    /// A book already out can't be chosen, and one lent since its card came up
    /// is left as it was, with nothing to undo.
    var lend: AskAction<String, DemoLoanChange> {
        AskAction(
            id: "lend",
            title: "Mark as lent",
            detail: "It stays with your books, marked as out on loan.",
            guide: "mark a book as lent out to someone",
            systemImage: "book.closed",
            needs: Self.book.refusing { @MainActor id in
                loans.loans[id] == nil ? nil : "\(Self.title(id)) is already marked as lent."
            },
            summary: { DemoRow.withID($0).map { "Mark \($0.displayTitle) as lent" } },
            change: { @MainActor id in
                guard loans.loans[id] == nil else { return .unchanged("\(Self.title(id)) is already marked as lent.") }
                return .changed("Marked \(Self.title(id)) as lent.", undo: loans.change(id, to: UUID().uuidString))
            },
            undo: { @MainActor (change: DemoLoanChange) in loans.undo(change) }
        )
    }

    /// Lists the books that are out alone.
    var takeBack: AskAction<String, DemoLoanChange> {
        AskAction(
            id: "takeBack",
            title: "Returned",
            guide: "a book is back, returned by who had it",
            systemImage: "book",
            needs: Self.book.listed { @MainActor in
                DemoRow.all.filter { loans.loans[$0.id] != nil }.map(\.thing)
            },
            summary: { DemoRow.withID($0).map { "Mark \($0.displayTitle) as returned" } },
            refusal: { @MainActor _ in loans.loans.isEmpty ? "Nothing is out on loan." : nil },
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
            needs: .all(Self.thing, .number("stars", in: 1...5).asking("How many stars?")),
            summary: { id, stars in "Give \(Self.title(id)) \(stars) of 5" },
            change: { @MainActor id, stars in change(\.ratings, of: id, to: stars, "\(Self.title(id)): \(stars) of 5.") },
            undo: { @MainActor (change: DemoThingChange<Int>) in choices.undo(change.value, of: \.ratings[change.thing]) }
        )
        .startingFrom { @MainActor id in choices.values.ratings[id] }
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
        .startingFrom { @MainActor id in choices.values.notes[id] }
    }

    /// One of a thing's details, chosen after the thing: what is there now
    /// depends on both.
    var detail: AskAction<(String, DemoChoices.Detail, String?), DemoDetailChange> {
        AskAction(
            id: "detail",
            title: "Edit a detail",
            guide: "write down where something is kept, where it came from or what is written in it",
            systemImage: "square.and.pencil",
            needs: .all(
                Self.thing, .choice("detail", DemoChoices.Detail.allCases) { $0.name }.asking("Which detail?"),
                .optional(.line("text", upTo: 80).asking("What should it say?"))
            ),
            summary: { id, detail, text in "\(Self.title(id)), \(detail.name.lowercased()): \(text ?? "nothing")" },
            change: { @MainActor id, detail, text in
                let value = choices.set(\.[detail, of: id], to: text)
                return .changed("\(detail.name): \(text ?? "nothing").", undo: DemoDetailChange(thing: id, detail: detail, value: value))
            },
            undo: { @MainActor (change: DemoDetailChange) in
                choices.undo(change.value, of: \.[change.detail, of: change.thing])
            }
        )
        .startingFrom { @MainActor id, detail in choices.values[detail, of: id] }
    }

    /// Titled with its field alone, as an app's own screen would call it, so its
    /// card has words for what the button does.
    var bought: AskAction<(String, AskDay, String?), DemoThingChange<DemoChoices.Purchase>> {
        AskAction(
            id: "bought",
            title: "Date bought",
            guide: "set the day they bought something, and where",
            systemImage: "calendar.badge.plus",
            needs: .all(Self.thing, .day("day").asking("When did you buy it?"), .optional(.text("shop", upTo: 40).asking("Where from?"))),
            summary: { id, day, _ in "\(Self.title(id)): bought on \(day.shown)" },
            button: { _ in "Set Date" },
            consequence: { _, _, shop in shop.map { "From \($0)." } },
            change: { @MainActor id, day, shop in
                change(\.purchases, of: id, to: DemoChoices.Purchase(day: day, shop: shop), "\(Self.title(id)): bought on \(day.shown).")
            },
            undo: { @MainActor (change: DemoThingChange<DemoChoices.Purchase>) in choices.undo(change.value, of: \.purchases[change.thing]) }
        )
        .startingFrom { @MainActor id in choices.values.purchases[id].map { ($0.day, $0.shop) } }
    }

    /// Several of a list, or none of it. Titled with its field too.
    var goodFor: AskAction<(String, [DemoChoices.Occasion]?), DemoThingChange<[DemoChoices.Occasion]>> {
        AskAction(
            id: "goodFor",
            title: "Good for",
            guide: "set what something is good for: a trip, a quiet evening, guests, a gift",
            systemImage: "hand.thumbsup",
            needs: .all(Self.thing, .optional(.choices("occasions", DemoChoices.Occasion.allCases) { $0.name }.asking("What is it good for?"))),
            summary: { id, occasions in "\(Self.title(id)): \(Self.shown(occasions))" },
            button: { _ in "Set Occasions" },
            change: { @MainActor id, occasions in
                change(\.occasions, of: id, to: occasions, "\(Self.title(id)): \(Self.shown(occasions)).")
            },
            undo: { @MainActor (change: DemoThingChange<[DemoChoices.Occasion]>) in choices.undo(change.value, of: \.occasions[change.thing]) }
        )
        .startingFrom { @MainActor id in choices.values.occasions[id] }
    }

    var rest: AskAction<(String, Duration), DemoThingChange<Date>> {
        AskAction(
            id: "rest",
            title: "Leave out of picks",
            guide: "stop suggesting something for a while",
            systemImage: "moon.zzz",
            needs: .all(Self.thing, .length("length", in: .seconds(86_400) ... .seconds(365 * 86_400))),
            summary: { id, length in "Leave \(Self.title(id)) out for \(length.shown)" },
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
            guide: "pack things for a trip",
            systemImage: "bag",
            needs: .things("thing", named: "things", upTo: 5).found(among: Self.things),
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

    /// Text and one of many, with no thing to choose first.
    var shelf: AskAction<(String, DemoChoices.Shelf.Year), AskRewrite<[DemoChoices.Shelf]>> {
        AskAction(
            id: "shelf",
            title: "New shelf",
            guide: "make a new shelf for the things of one year",
            systemImage: "books.vertical",
            needs: .all(.line("name"), .choice("year", DemoChoices.Shelf.Year.all, title: \.name).asking("Which year?")),
            summary: { name, year in "New shelf for \(year.name): \(name)" },
            change: { @MainActor name, year in
                .changed("Made the shelf \(name).", undo: choices.set(\.shelves, to: choices.values.shelves + [DemoChoices.Shelf(name: name, year: year)]))
            },
            undo: { @MainActor (shelves: AskRewrite<[DemoChoices.Shelf]>) in choices.undo(shelves, of: \.shelves) }
        )
    }

    /// Text alone.
    var libraryName: AskAction<String, AskRewrite<String?>> {
        AskAction(
            id: "libraryName",
            title: "Name the library",
            guide: "give the library a name",
            systemImage: "character.cursor.ibeam",
            needs: .line("name"),
            summary: { "Call the library \($0)" },
            change: { @MainActor name in .changed("The library is called \(name).", undo: choices.set(\.libraryName, to: name)) },
            undo: { @MainActor (name: AskRewrite<String?>) in choices.undo(name, of: \.libraryName) }
        )
        .startingFrom { @MainActor in choices.values.libraryName }
    }

    var sort: AskAction<DemoChoices.Order, AskRewrite<DemoChoices.Order>> {
        AskAction(
            id: "sort", title: "Sort the library", guide: "sort the library by title, year or kind", systemImage: "arrow.up.arrow.down",
            needs: .choice("order", DemoChoices.Order.allCases) { $0.name }.asking("How should it be sorted?"),
            summary: { "Sort the library \($0.name.lowercased())" },
            get: { @MainActor in choices.values.order }, set: { @MainActor in choices.set(\.order, to: $0) },
            line: { "Sorted \($0.name.lowercased())." }
        )
    }

    var dailyPick: AskAction<Bool, AskRewrite<Bool>> {
        AskAction(
            id: "dailyPick", title: "Daily pick", guide: "turn the daily pick on or off", systemImage: "sparkles",
            needs: .onOff(), summary: { "Turn the daily pick \($0 ? "on" : "off")" }, button: { $0 ? "Turn On" : "Turn Off" },
            get: { @MainActor in choices.values.dailyPick }, set: { @MainActor in choices.set(\.dailyPick, to: $0) },
            line: { $0 ? "A pick comes every day." : "No more daily picks." }
        )
    }

    var pickTime: AskAction<AskClockTime, AskRewrite<AskClockTime>> {
        AskAction(
            id: "pickTime", title: "Time of the daily pick", guide: "set when the daily pick comes", systemImage: "clock",
            needs: .time("time"), summary: { "Send the daily pick at \($0.shown)" }, button: { _ in "Set Time" },
            get: { @MainActor in choices.values.pickTime ?? DemoChoices.usualPickTime },
            set: { @MainActor in choices.set(\.pickTime, to: $0) }, line: { "The daily pick comes at \($0.shown)." }
        )
    }

    var loanLength: AskAction<Duration, AskRewrite<Duration>> {
        AskAction(
            id: "loanLength", title: "Length of a loan", guide: "set how long books are lent for", systemImage: "hourglass",
            needs: .length("length", oneOf: DemoChoices.loanLengths), summary: { "Make loans last \($0.shown)" }, button: { _ in "Set Length" },
            get: { @MainActor in choices.values.loanLength ?? DemoChoices.loanLengths[1] },
            set: { @MainActor in choices.set(\.loanLength, to: $0) }, line: { "Books are lent for \($0.shown)." }
        )
    }

    var quietHours: AskAction<AskHours, AskRewrite<AskHours?>> {
        AskAction(
            id: "quietHours",
            title: "Set quiet hours",
            guide: "set the hours with no notifications",
            systemImage: "bell.slash",
            needs: .hours("hours"),
            summary: { "Quiet from \($0.from.shown) to \($0.until.shown)" },
            change: { @MainActor hours in .changed("Quiet from \(hours.from.shown) to \(hours.until.shown).", undo: choices.set(\.quietHours, to: hours)) },
            undo: { @MainActor (hours: AskRewrite<AskHours?>) in choices.undo(hours, of: \.quietHours) }
        )
        .startingFrom { @MainActor in choices.values.quietHours }
        .suggesting { AskHours("22:00-07:00") }
    }

    /// Sets what `part` holds for one thing.
    @MainActor private func change<Value>(
        _ part: WritableKeyPath<DemoChoices.Values, [String: Value]>, of id: String, to value: Value?, _ line: String
    ) -> AskChange<DemoThingChange<Value>> {
        .changed(line, undo: DemoThingChange(thing: id, value: choices.set(part.appending(path: \.[id]), to: value)))
    }

    private static func shown(_ occasions: [DemoChoices.Occasion]?) -> String {
        occasions.map { "good for " + $0.map { $0.name.lowercased() }.formatted(.list(type: .and)) } ?? "no occasions set"
    }

    private static func title(_ id: String) -> String { DemoRow.withID(id)?.displayTitle ?? "It" }

    /// One of the library's books. Looked for among everything, so that a
    /// record asked for is told apart from a book that isn't there, and listed
    /// among the books alone.
    private static let book = AskNeed<String>.thing("book").found(among: things)
        .listed { DemoRow.all.filter { $0.kind == .book }.map(\.thing) }
        .refusing { id in
            guard let row = DemoRow.withID(id) else { return "That isn't on the shelf any more." }
            return row.kind == .book ? nil : "\(row.title) isn't a book."
        }

    private static let thing = AskNeed<String>.thing("thing").found(among: things)

    private static let things: AskAnyNeed.Listing = { DemoRow.all.map(\.thing) }
}

nonisolated private extension DemoRow {
    /// The row as an action's list shows it.
    var thing: AskThing { AskThing(id, title, detail: year.formatted(.number.grouping(.never))) }
}

nonisolated extension AskDay {
    var shown: String { start()?.formatted(date: .long, time: .omitted) ?? description }
}

nonisolated extension AskClockTime {
    /// As the reader's clock shows it, which its `description` isn't.
    var shown: String {
        let midnight = Date(timeIntervalSinceReferenceDate: 0)
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = .gmt
        return midnight.addingTimeInterval(Double(hour * 60 + minute) * 60).formatted(style)
    }
}

nonisolated private extension Duration {
    var shown: String { formatted(.units(allowed: [.weeks, .days], width: .wide)) }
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
