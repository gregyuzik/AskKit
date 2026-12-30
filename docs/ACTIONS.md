# Writing what your app can do once

An app does the same thing from several places: a button, an App Intent, a menu, a chat. `AskActions` lets
it write each thing once, with the check that says when it can't be done, the line that says what was done
and the undo, and has every place run that.

It is a library of its own. It has no chat in it, needs no model and imports neither SwiftUI nor App
Intents, so an app that wants nothing else from AskKit can use it, and so can a widget, a watch app or a TV
app. `AskCore` depends on it to put an action [on a chat's card](#from-a-chat).

- [Writing actions](#writing-actions), and [words and checks that depend on what was asked](#words-and-checks-that-depend-on-what-was-asked)
- [Running one](#running-one): from a screen, an App Intent, a chat, a list of commands
- [Undo](#undo)
- [Testing](#testing)
- [What is saved](#what-is-saved)

## Writing actions

Add the `AskActions` product to your app (`.product(name: "AskActions", package: "AskKit")` in a
`Package.swift`). Say what each action needs, what it does and how it is taken back, and list them. The code
on this page is [`LibraryActions.swift`](../Tests/AskCrossPostureTests/LibraryActions.swift), which AskKit's
tests compile and run. `Library` is the app's own store, and knows nothing of actions, and `hold` is
[below](#words-and-checks-that-depend-on-what-was-asked):

```swift
/// Which book was lent, and who had it before and since.
nonisolated struct Loan: Codable {
    let book: String
    let borrower: AskRewrite<String?>
}

nonisolated struct LibraryActions: Sendable {
    let library: Library

    /// One of the library's books, which is what most of these need.
    var book: AskNeed<String> {
        .thing("book").refusing { @MainActor id in
            library.titles[id] == nil ? String(localized: "That book isn't in your library.") : nil
        }
    }

    var lend: AskAction<(String, String), Loan> {
        AskAction(
            id: "lend",
            title: String(localized: "Mark as Lent"),
            systemImage: "book.closed",
            needs: .all(book, .text("borrower")),
            summary: { @MainActor book, borrower in
                library.titles[book].map { String(localized: "Lend \($0) to \(borrower)") }
            },
            change: { @MainActor book, borrower in
                let loan = Loan(book: book, borrower: AskRewrite(before: library.borrowers[book], after: borrower))
                library.setBorrower(borrower, of: book)
                return .changed(String(localized: "Lent to \(borrower)."), undo: loan)
            },
            undo: { @MainActor (loan: Loan) in
                guard library.titles[loan.book] != nil else { return .gone }
                return loan.borrower.putBack(over: library.borrowers[loan.book]) { library.setBorrower($0, of: loan.book) }
            }
        )
    }

    var sortByAuthor: AskAction<Bool, AskRewrite<Bool>> {
        AskAction(
            id: "sortByAuthor",
            title: String(localized: "Sort by Author"),
            systemImage: "arrow.up.arrow.down",
            needs: .onOff(),
            get: { @MainActor in library.sortsByAuthor },
            set: { @MainActor in library.setSortsByAuthor($0) },
            line: { $0 ? String(localized: "Sorted by author.") : String(localized: "Sorted by title.") }
        )
    }

    var statistics: AskAction<Void, Never> {
        AskAction(
            id: "statistics", title: String(localized: "Show Statistics"), systemImage: "chart.bar",
            needs: .nothing, opens: .page
        )
    }

    var all: AskActionList {
        AskActionList {
            lend
            hold
            sortByAuthor
            statistics
        }
    }
}
```

Everything an action says is yours and in the reader's language, but for `id` and `guide`, which nobody
reads: a short English phrase for a reader that isn't a person, where the id doesn't say.

**What it needs** is typed, and arrives in the closures as it was written: a `String` and a `String` here.

| Need | What the closures get |
|---|---|
| `.thing("book")`, `.things("book", upTo: 20)` | The id of one of your things, or several: a `String`, a `UUID`, or a type of yours that conforms to `AskThingID` |
| `.onOff()` | `Bool` |
| `.choice("theme", Theme.allCases) { $0.name }` | One of a list, such as an enum's cases |
| `.number("rating", in: 1...5)` | An `Int` or a `Double` in a range |
| `.length("for", in: .seconds(60)...(.seconds(86_400)))`, `.length("for", oneOf: choices)` | A `Duration`: any in a range, or one of a list |
| `.day("due")`, `.time("at")`, `.hours("quiet")` | `AskDay`, `AskClockTime`, `AskHours` (`from:` and `until:`) |
| `.text("note", upTo: 200)` | `String` |
| `.optional(.text("note"))` | The same, or nil |
| `.all(.thing("book"), .text("borrower"))` | Two or three values. Put one `all` in another for more. |
| `.nothing` | `Void` |

**How it runs** is one of two things. An action with a `change:` changes something, and has to come with an
`undo:`: without one it doesn't compile. An action that `opens:` a sheet or a page changes nothing itself.
What can't be taken back, such as emptying a trash, is of the second kind: open the page that does it, where
you already ask first.

**A closure runs where it is called from.** One that touches the main actor's state is marked `@MainActor`
before its parameters, as here, and one that has to stay off it, such as reading a large file,
`@concurrent`.

**Every check is asked everywhere**: before the action is offered, and again as it runs. One about a single
value goes on its need, with `refusing`, as `book` does here. One about the app, or about several values
together, is the action's `refusal:`, whose input is nil where not everything is chosen yet. For a line only the
work can know, throw `AskActionFailure("There's no room on that shelf.")`. Any other error thrown reads "That
didn't work", and the log has its domain and code, since its description isn't written for a reader.

### Words and checks that depend on what was asked

`title` and `detail` are the action's own. Where they should say what this request would do, write them from its
input, as `summary:` is:

```swift
nonisolated extension LibraryActions {
    var hold: AskAction<(String, Duration), Hold> {
        AskAction(
            id: "hold",
            title: String(localized: "Put on Hold"),
            systemImage: "hourglass",
            needs: .all(book, .length("for", in: .seconds(86_400)...(.seconds(30 * 86_400)))),
            button: { _, length in
                String(localized: "Hold for \(length.formatted(.units(allowed: [.days, .hours], width: .wide)))")
            },
            consequence: { @MainActor book, _ in
                library.borrowers[book].map { String(localized: "\($0) has it now.") }
            },
            change: { @MainActor book, length in
                let hold = Hold(book: book, length: AskRewrite(before: library.holds[book], after: length))
                library.setHold(length, on: book)
                return .changed(String(localized: "On hold."), undo: hold)
            },
            undo: { @MainActor (hold: Hold) in
                hold.length.putBack(over: library.holds[hold.book]) { library.setHold($0, on: hold.book) }
            }
        )
    }
}
```

- **`button:`** is the button that does it, "Hold for 7 days", and **`consequence:`** is what follows from it,
  under the summary. Either may be nil, which leaves `title` or `detail`. A card uses both, and any other place
  reads them with `button(of:)` and `consequence(of:)`.
- **"Can this one be held at all?"** is asked with the book alone, before a length is chosen, so a menu can leave
  the action out. It takes the first of the action's values, and asks what its need refuses and what the action
  refuses with nothing chosen:

  ```text
  if let refusal = await actions.hold.refusal(knowing: "b1") { … refusal.line … }
  ```

  `AskActionList.refusal(knowing:)` asks the same of a request with only some of its values.
- **A length of time** is kept as its seconds. From words, [`AskTimeWords`](ADOPTING.md#the-rules-for-tools) in
  AskCore reads one as a `Duration`, "for a week" and "7 days" alike, which a need takes if it is in its range or
  on its list: `words.duration(in: arguments.length, now: .now)`. A day is 24 hours there, and a month as many days
  as the one that begins now.

## Running one

An action makes a typed request, and the list runs it:

```text
let done = try await actions.all.run(actions.lend.request("b1", "Ana"))
done.line   // "Lent to Ana."
done.undo   // what takes it back
```

### From a screen

```swift
struct LendButton: View {
    let book: String
    let borrower: String
    let actions: LibraryActions

    @State private var failure: String?
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        Button(actions.lend.title, systemImage: actions.lend.systemImage) {
            Task.immediate { await lend() }
        }
        .alert(failure ?? "", isPresented: Binding { failure != nil } set: { _ in failure = nil }) {}
    }

    private func lend() async {
        do {
            try await actions.all.run(actions.lend.request(book, borrower), undoManager: undoManager)
        } catch {
            failure = error.line
        }
    }
}
```

`undoManager:` puts the change on the window's undo stack, so Command-Z and a shake take it back, and Redo
makes it again. An undo that does nothing says why to `onUndo:`. `Task.immediate` starts the work before the
tap returns, so a switch whose action stays on the main actor is drawn as it was set.

The library opens nothing. An action that `opens` something is the screen's to open: read what to open it
with from `statistics.input(of: request)`, and have the sheet say what it did with `done(_:undo:)`, which
can be undone as any change can.

### From an App Intent

The parameters become the request, and the rest is the action's:

```swift
struct LendBookIntent: UndoableIntent {
    static let title: LocalizedStringResource = "Lend a Book"
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Book") var book: BookEntity
    @Parameter(title: "Borrower") var borrower: String

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let actions = LibraryActions(library: .shared), request = actions.lend.request(book.id, borrower)
        if actions.lend.isConfirmedFirst, let summary = await actions.all.summary(of: request) {
            try await requestConfirmation(dialog: "\(summary)")
        }
        let done = try await actions.all.run(request, undoManager: undoManager)
        return .result(dialog: "\(done.line)")
    }
}
```

- **Two things are readable before it runs.** `needsApp` is true where the action opens something: only an
  intent that brings your app to the front can do that. `isConfirmedFirst` is true where you said to ask
  first though it can be undone, and `summary(of:)` is what to ask.
- **Running needs no window.** An intent can run with the app in the background and the device locked, so an
  action's work must not count on a view. If it may only be done by whoever can unlock the device, say so in
  the intent's `authenticationPolicy`.
- **Let its errors out of `perform()`.** Siri and Shortcuts say an `AskActionFailure`'s line.
- **`UndoableIntent`** gives the intent the undo manager of whoever ran it, or nil.
- **The intent's title is its own.** App Intents reads it from your code before the app runs, so it has to
  be a literal, and so do its parameters'.

### From a chat

In an app with an [Ask screen](ADOPTING.md), a tool offers an action on a card, and the domain hands the
card back to the list ([Actions and settings](ADOPTING.md#actions-and-settings)):

```text
return (await context.offer(actions.lend.request(book.id, borrower), from: actions.all), report: nil)
```

**The settings that chat may change** ([`AskSetting`](ADOPTING.md#actions-and-settings)) are actions already:
list them with `for setting in settings { setting.action }`, and hand their cards to the list with
`perform(change.actionRequest)`.

**A chat that had cards before it had actions** has some saved, each holding what your app wrote then. Keep
that type, read it as the action's request, and the list runs and undoes the old card too:

```text
if let old = proposal.payload(as: LendRequest.self) {
    return try await actions.all.perform(actions.lend.request(old.book, old.borrower))
}
```

### From a list of commands

`offered()` is the actions that can be done now, and each says its `title`, `systemImage`, `detail` and
`needs`, with the types gone. A form, a shortcut or a model that fills those needs in by name makes an
`AskActionRequest(action:values:)`. It is checked as it runs: a value that is missing, unknown, of the wrong
kind or out of range is refused, and nothing is done.

## Undo

**Whole or not at all, and only where what it wrote is still there.** An undo can be asked for long after,
when the reader or another device has changed the same thing since. So keep in the undo value what the
change wrote as well as what was there, and put nothing back over anything else. `AskRewrite` is that rule
for one value, or for several fields that go back together:

```text
AskRewrite(before: "Dune", after: "Dune Messiah").putBack(over: book.name) { library.rename(book, to: $0) }
```

An undo returns what came of it, and each has a line in the reader's language:

| `AskUndoOutcome` | When |
|---|---|
| `.undone` | It is as it was. |
| `.changedSince` | It was changed again, or this was undone already. It stays as it is. |
| `.gone` | It was deleted for good. |
| `.refused("…")` | It can't be done here and now, for a reason of yours. An `AskActionFailure` your undo throws reads as this. |
| `.notSaved` | It couldn't be saved. Any other error your undo throws reads as this, and it can be tried again. |
| `.unknown` | This version of the app no longer has the action, or can't read what it kept. |

A setting needs no undo of its own: give `get:`, `set:` and `line:` in place of `change:` and `undo:`, as
`sortByAuthor` does.

## Testing

Add `AskActionsTesting` to your test target, never to the app. Give it a sample of each action, with how the
same thing could change again meanwhile, and a way to read everything the actions can change:

```swift
    @Test func everyActionCanBeTakenBack() async {
        let library = Library(), actions = LibraryActions(library: library)
        let problems = await actions.all.problems(
            with: [
                AskActionSample(actions.lend.request("b1", "Ana")) { @MainActor in library.setBorrower("Ben", of: "b1") },
                AskActionSample(actions.hold.request("b1", .seconds(7 * 86_400))) { @MainActor in library.setHold(nil, on: "b1") },
                AskActionSample(actions.sortByAuthor.request(true)) { @MainActor in library.setSortsByAuthor(false) },
                AskActionSample(opening: actions.statistics.request())
            ],
            reading: { [AnyHashable(library.borrowers), AnyHashable(library.holds), AnyHashable(library.sortsByAuthor)] }
        )
        #expect(problems.isEmpty, "\(problems)")
    }
```

It runs each action, undoes it and compares, asks for the undo again, then runs it once more, changes the
thing in between and checks that the undo leaves that alone. It also asks as a menu does, with nothing chosen
and with one value known, and names an action that is refused then though it can be done. An action with no
sample is a problem too, so the test fails when someone adds one and forgets it. The list's own mistakes, such
as two actions with one id, are named as well.

## What is saved

A request and an undo value are both `Codable`, so a chat, a file or a queue can keep them for weeks:

```json
{"kind":"action","action":"lend","values":{"book":"b1","borrower":"Ana"}}
```

Keep an action's `id` and its values' names for its life, and widen what it needs rather than narrow it. What was
saved is checked against what the action needs now, since only that is known to be safe to run:

| Since it was saved | A request | An undo value |
|---|---|---|
| A need was added that is `.optional`, a range widened, a choice added | Runs | Undoes |
| A choice dropped, a range narrowed, a value renamed or no longer needed, a need added that isn't optional | Is refused, "This app can no longer do that.", and nothing is done | Undoes: it rests on the action's `id` and on the value's own type |
| The type of the undo value changed so that the old one doesn't decode | Runs | Is `.unknown` |
| The action is gone | Is refused | Is `.unknown` |

**In a chat**, a card is saved with the words it had, so one that was confirmed still says what it said and what
came of it after a relaunch, whatever the action says now, and its Undo is offered. One still to confirm offers
what it offered, and is checked as it is confirmed.

**An undo value may weigh `AskActionUndo.maxBytes`** as JSON, 8 MiB, which holds what every item of a bulk change
was. Keep ids and values in it, never a picture. The change is made by then, so a heavier value is left out and
logged as a fault, and the change has no undo. A chat keeps a value over a few kilobytes in a file of its own beside
its chats, and removes the file with the last chat that has the change
([Persistence and history](ARCHITECTURE.md#persistence-and-history)); you write nothing for that. An intent's undo is
on the undo manager the system handed it, in memory, and needs no file. A place of your own that keeps an
`AskActionUndo` for later keeps its bytes and removes them.
