# Writing what your app can do once

An app does the same thing from several places: a button, an App Intent, a menu, a chat. `AskActions` lets
it write each thing once, with the check that says when it can't be done, the line that says what was done
and the undo, and has every place run that.

It is a library of its own. It has no chat in it, needs no model and imports neither SwiftUI nor App
Intents, so an app that wants nothing else from AskKit can use it, and so can a widget, a watch app or a TV
app. `AskCore` depends on it to put an action [on a chat's card](#from-a-chat), and `AskIntents` runs one
[from an App Intent](#from-an-app-intent).

- [Writing actions](#writing-actions), and [words and checks that depend on what was asked](#words-and-checks-that-depend-on-what-was-asked)
- [Running one](#running-one): from a screen, an App Intent, a chat, a list of commands
- [Undo](#undo)
- [Testing](#testing)
- [What is saved](#what-is-saved)

## Writing actions

Add the `AskActions` product to your app (`.product(name: "AskActions", package: "AskKit")` in a
`Package.swift`). Say what each action needs, what it does and how it is taken back, and list them. The code
on this page is [`LibraryActions.swift`](../Tests/AskCrossPostureTests/LibraryActions.swift), which AskKit's
tests compile and run. `Library` is the app's own store, and knows nothing of actions. `books`, which only a
[chat](#from-a-chat) needs, [`hold`](#words-and-checks-that-depend-on-what-was-asked) and
[`title`](#the-list-to-choose-from) are below:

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
        .thing("book").found(among: books).refusing { @MainActor id in
            library.titles[id] == nil ? String(localized: "That book isn't in your library.") : nil
        }
    }

    var lend: AskAction<(String, String), Loan> {
        AskAction(
            id: "lend",
            title: String(localized: "Mark as Lent"),
            systemImage: "book.closed",
            needs: .all(book, .text("borrower").asking(String(localized: "Who is it going to?"))),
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
            AskActionSection(String(localized: "Your Books")) {
                lend
                hold
                title
            }
            AskActionSection(String(localized: "The Library")) {
                sortByAuthor
                statistics
            }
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
| `.choices("seasons", Season.allCases) { $0.name }` | Several of a list, in its order: an array, of one at least. They replace what was there. To add one or take one out, use `.all(.choice(…), .onOff())` |
| `.number("rating", in: 1...5)` | An `Int` or a `Double` in a range |
| `.length("for", in: .seconds(60)...(.seconds(86_400)))`, `.length("for", oneOf: choices)` | A `Duration`: any in a range, or one of a list |
| `.day("due")`, `.time("at")`, `.hours("quiet")` | `AskDay`, `AskClockTime`, `AskHours` (`from:` and `until:`) |
| `.text("note", upTo: 200)` | `String` |
| `.line("name")` | `String`, on one line: Return in a form's field for it ends the typing |
| `.line("borrower", naming: "person")` | The same, for the name of something you keep no list of. A form shows it as any line, and [in words](#from-a-chat) it is asked for as a person |
| `.optional(.text("note"))` | The same, or nil |
| `.optional(.number("stars", in: 1...5), clearsWhenLeftOut: true)` | The same, where nil takes away what is there |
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

Link `AskIntents`, and an intent for one of your actions is its parameters and one call:

```swift
struct LendBookIntent: UndoableIntent {
    static let title: LocalizedStringResource = "Lend a Book"
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Book") var book: BookEntity
    @Parameter(title: "Borrower") var borrower: String

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let actions = LibraryActions(library: .shared)
        let done = try await run(actions.lend.request(book.id, borrower), of: actions.all)
        return .result(dialog: "\(done.line)")
    }
}
```

- **The action's own check decides**, and what it says in refusing is what Siri and Shortcuts say: let the
  error out of `perform()`.
- **It asks first where you said to** (`isConfirmedFirst`): the action's summary, what follows from it, and its
  button. What can't be done isn't asked about, and a no ends the intent.

What it did can be undone in your app, as if it had been done there. That takes one line on the root of each
window:

```swift
struct LibraryScene: Scene {
    var body: some Scene {
        WindowGroup {
            LendButton(book: "b1", borrower: "Ana", actions: LibraryActions(library: .shared))
                .askUndoesIntents()
        }
    }
}
```

Several things are one change, so one Undo takes all of it back. Each is checked before the first is done, and
nothing found is nothing done:

```swift
struct LendBooksIntent: UndoableIntent {
    static let title: LocalizedStringResource = "Lend Books"
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Books") var books: [BookEntity]
    @Parameter(title: "Borrower") var borrower: String

    @MainActor func perform() async throws -> some IntentResult {
        let actions = LibraryActions(library: .shared)
        try await run(books.map { actions.lend.request($0.id, borrower) }, of: actions.all)
        return .result()
    }
}
```

**The undo.** The system can launch your app with no window to run an intent, and the undo manager it gives the
intent then is no window's, or there is none. So the undo waits, and the first window with `askUndoesIntents()`
to come in front takes it. It is lost if the app is closed before that, as a window's undos are when it closes.

- An undo that puts nothing back says why in an alert: the thing was changed since, or it is gone.
  `askUndoesIntents { outcome in … }` says it your way instead (`outcome.line`).
- For work of your own after an undo, pass `run(_:of:onUndo:)` a closure. It is told of every undo.
- `askUndoesIntents()` also keeps a hidden view as the window's first responder while there is something to undo
  and nothing else is it. Without one, a shake reaches nobody and the first three-finger swipe only has UIKit
  set up its undo gesture, so it takes a second one to undo. The view brings up no keyboard and gives way to
  any field, and it works for the undos your screens register themselves.
- A window that isn't SwiftUI's calls `AskIntentUndo.shared.handOver(to:onRefusal:)` as it comes in front.

**What stays yours to write.** App Intents reads an intent's type as your app is built, before anything runs:
its title, its parameters' and their summary have to be literals in the intent itself, and so does its
`authenticationPolicy`, which one from a protocol extension doesn't reach. Give an action that only whoever can
unlock the device may do a policy of its own.

- **Running needs no window.** An intent can run with the app in the background and the device locked, so an
  action's work must not count on a view. `needsApp` is true where the action opens something: only an intent
  that brings your app to the front can do that.
- **Keep an intent whose undo matters in the app.** In an extension its undo has no window to go to. Where the
  type is in both, have it run in the app with `static var allowedExecutionTargets: IntentExecutionTargets { .main }`.
- `AskIntents` links `AskCore`, for [an answer from the chat](ADOPTING.md), and compiles on all five platforms.
  An app with no chat links it for the actions alone, and no model is asked for anything.

### From a chat

An app with an [Ask screen](ADOPTING.md) gives its domain the list, and the chat can do all of it, asked for in
words or [chosen from a list](#the-list-to-choose-from):

```text
var chatActions: AskChatActions? { actions.forChat }
```

```swift
nonisolated extension LibraryActions {
    /// The books there are, for the chat to list and to find one among.
    @MainActor func books() async -> [AskThing] {
        library.titles.map { AskThing($0.key, $0.value) }.sorted { $0.title < $1.title }
    }

    /// What the chat can do, what readers ask of it that it can't, and what its
    /// model answers from the domain's tools.
    var forChat: AskChatActions {
        AskChatActions(all, uncovered: [
            AskUncoveredAction("sell", guide: "sell a book or give it away"),
            AskUncoveredAction("buy", guide: "buy a new book", line: String(localized: "New books are in the Shop.")),
            .answeredInChat("find", guide: "show, list, count or suggest some of their books, to read here in the chat")
        ])
    }
}
```

Each request in words is read on the device before the chat's model sees it: first for what kind it is, and only an
order then for which of your actions. A question goes on to that model as it always did, "Can I lend a book?" and "How
do I lend one?" like any other. "Lend Dune to Ana" is an order, and becomes a card with your action on it, which the
reader still confirms. No tool is written for any of it, and the domain's `performWithUndo(_:)` and `undo(_:of:)` run
an action's card without a line of yours: one you write for other cards calls the list for these, as
[below](#a-tool-that-offers-one).

**With 16 actions or more, an order is read twice**, the second time by the list's sections. Where the readings agree it
is the card, and where they don't, the chat asks "Did you mean one of these?" with up to three actions to tap, each with
the thing it found, and a last one for none of them, which the chat then answers. A day, a time or a length they said is
on its row too, in the words of your `button:` where those say it, "Hold for 7 days: Dune", and after your title where
they don't. Tapping one leads to its card, or to its form with what was said filled in. What your action's check refuses
now isn't among them where another can be done, so "take the star off Dune" isn't asked about where only that can be:
write the check, and the chat has less to ask. An order's card comes about a second later for the second reading, and
a question's answer no later. The chat asks as well where only one of the two makes anything of
an order, and where both have it for a thing that nothing is called and it can be for another action.

- **Give the list sections** (`AskActionSection`), of what belongs together to a reader. A list with none is read once.
- **Give each a `guide`**, the line the second reading goes by, in English like an action's:
  `AskActionSection(String(localized: "Your Books"), guide: "lending a book, holding one and naming it")`.
- **A screen of your own** has the same answer: the question is its text, and the actions and the last one are its
  `followUps`. Ask the one the reader chose, as you ask any follow-up.

What the chat needs of an action:

- **Its things have to be found by words.** `found(among:)` takes the things there are, and finds one by its title.
  Where a thing has a nickname, or there are too many to list, write `found(by:)` instead: it is handed what the
  reader called the thing and all they said, and returns what that can be. One found is put on the card, a few are
  offered to choose from, and with none the chat says it couldn't find it. So never return the nearest. An action
  with a thing that can't be found is left out of the chat, and the log says so.
- **People call a thing by some words of its title, or by who made it**, and in Japanese write カインド・オブ・ブルー for
  *Kind of Blue*. Hand `words.matches(among:)` what else each goes by, `AskCalledThing(thing, others: [artist])`, and
  it finds those too, in `found(by:)`. Looking through 5,000 things took a fifth of a second on a Mac, and half a second
  for a name in another script than theirs, so read them off the main actor. A number in a name is that number whole: "Air Max 97"
  finds no Air Max 9. It is the same however it is written: "Volume 1" finds Volume 01, and of Agent 7 and Agent 007 the
  one written as the reader has it comes first, or alone where the name is all of its title. An action that would change nothing about
  some of them, as for a book that is lent already, says so with `isWanted: false`: one is found only where no other has
  the name, for your check to say why not.
- **Say what it is where its id doesn't.** The model chooses from the ids, each with its `guide` and then its title,
  which has the words your readers ask for it in. "mark a book as lent" is a good guide: a few plain English words, and
  none that name another action.
- **A question for what is missing.** "Lend Dune" has no borrower, so the chat asks for one. `asking(_:)` is your
  question. Without it AskKit asks its own, such as "For how long?", with the choices under it where there are
  only a few.
- **Say so where one writes down what readers report**: `AskChatActions(all, writesDown: true)`. "Dune is back" and "I
  lent it to Ana" ask for nothing, so without it most of these go to the chat's model as remarks. And where one goes
  and looks, as "Check the Waiting List" would, `goesAndLooks: true` makes "see if my copy has come in" an order for it.
  Both are close to a question, so each is an order only once it has been read as one twice. Leave out what no action
  does, and the model has a kind less to choose from.
- **Name what is close and can't be done.** The model has to choose from a list, and what is nearest to
  the request draws it. With "sell a book" on the list, "sell Dune" is that, and the chat says it can't be done here
  and names some of what can, or says your `line`. Each order is then checked once more beside these alone, which
  catches most of what the reading took for an action, and makes an order's card come about a second later. The second
  reading of a long list has them on it already, so there it's checked only where that one failed. A question is told
  ahead of all this, whatever you name.
- **Name what the chat answers itself.** "Show me everything by Le Guin" and "pick me something for a rainy evening"
  are said like orders, and your domain's tools answer them. Without a name for that on the list they are taken for
  whatever action is nearest, or the chat says it can't be done. `.answeredInChat("find", guide: "…")` in `uncovered` is
  that name, and a request read as it goes on to the chat's model as a question does. One line does for all that the
  model finds, counts, lists and suggests. End its guide with "to read here in the chat" where an action of yours opens
  a screen, since "show" can be for either. Where one reading has a request for that and another for an action, the
  action is offered to say yes or no to only where what was named says that it was meant, and else the chat answers:
  - One that changes a thing is, where that goes by the name: "Write a review: Dune".
  - One that opens a thing is, for a title in more than one word. The chat's answer shows "my records" too, and its
    tiles open them. Say `.openingOneItem()` of an action that opens the page of one item, and not a shelf's or a
    kind's, and it is for a title of one word and a part of one too: "open Dune", "go to the Peregrine". Only the title
    counts, and only where it finds one item: "everything by Le Guin" is the chat's with one book of hers there.
  - One that needs no thing is only by a name that's in its title: "lay the library out as a list" and "Show the
    Library". "Sort everything by kind" names nothing that title has, and goes to the chat. So title it with the words
    your readers use for it.
  - One that is asked about first (`isConfirmedFirst`), as what deletes is, never is, nor one that can't be done now.

Days, times, hours and lengths are read by [`AskTimeWords`](ADOPTING.md#the-rules-for-tools) from the reader's own words,
and what reads two ways is asked. Nothing is guessed: a number or a name the reader didn't write is asked for too. So is
a name that comes back with the whole sentence in it, as "Dune is with Chloé" for the borrower of Dune, which
`.line("borrower", naming: "person")` has less often than `.line("borrower")`.

**A `.choice(…)` or `.choices(…)` can cost an order one short form more**, and you don't turn this on. A model chooses one
of a list as readily where none was said. So where the order's form has one whose title the request doesn't say, the chat
asks the model again, for that value alone. Unless it gets the same, one the action can do without is left off the card,
and one it needs is asked for: "can I change the theme?" gets the themes to choose from. That took 1.1 s at the median on
a Mac, for each such value. One that is said by its title costs nothing, and a card from a form or a button is as it was.

**Say which values are taken away by leaving them out**: `.optional(_:clearsWhenLeftOut: true)`. Your `change:` gets nil
for a price the reader never said, as it does for one they want gone, and "correct what I paid for Dune" would be a card
that clears it. With it the chat takes away only what they ask to have taken away, "take the price off Dune", and asks for
the price otherwise. Where they said something else of the thing, the day they bought it and not the shop, the card keeps
the shop there is, which it knows from [`startingFrom(_:)`](#the-list-to-choose-from). A form is the same with it and
without.

A switch that is the way they want it has no card: the chat says that it's on already, where the action says how it is now
(`startingFrom(_:)`, or its `get`).
Which way they want it is read twice, and where the readings differ the chat asks "On or off?". It is read beside the
action's `guide` and title, so let those say what is on when it is on: "show the covers larger", and not "covers".
"Mute it", "and Emma too" and "turn it off again" are about what the last answer or card was about. An order that names
nothing and doesn't point back, as "I want to rate a book" after a card for Dune, can come to a card for Dune too,
whose `summary:` says so. Asked for two changes at once, the chat offers the first and says that another takes another
request, unless you have it [go on to the next](#several-changes-in-one-request).

**"Undo that" and "undo everything" work with nothing more from you.** The chat answers with a card that names the
last change still standing, or every one this chat made, and a yes to it undoes each as its own card's Undo does. A
thread you draw yourself over `AskEngine` hands in what can be undone (`ask(_:mode:images:scope:isStarter:undoable:)`)
and undoes what the card names (`AskProposal.undoes`).

**An answer to what the chat asked for is read without a model** where all of it is one value, in every language
AskKit speaks: "2 hours" or "for 2 hours" to "For how long?", a number, a day, a time or hours, yes, no, on or off for a
switch, a choice by its title, and a thing by its whole title where only one has it. You don't turn this on. Anything
else is the model's to read, a text (`.text`, `.line`) always, and a new request in an answer's place is that request. If
the model can't be reached, the chat asks again instead of failing. If the chat's own model gets the answer and offers a
card for the same action, its value has to be one the answer says, or the chat asks again.

**Reading words needs the on-device model**, whichever model answers the questions. Without it every request goes to
the chat's model as in a domain with no actions, which offers nothing, and the list below is the way to an action. One
that is a card's own title [needs no model](#a-request-that-is-a-cards-title), where you turn that on. A
question asked with a photo, one of your starters and
"Another pick" aren't read, and an App Intent's one-shot question never is. Which readers' requests are read
[is yours to say](#the-list-first-and-words-by-language).
[ARCHITECTURE.md](ARCHITECTURE.md#an-order) says how it works and what it was measured to do, and
[EVALUATING.md](EVALUATING.md#orders) how to ask your own actions of it.

#### One verb for several actions

A reader says "show Dune" and "show Ana", and never which of your actions they mean. Two ids that differ only in
that are hard for a model to choose between, so give both one name:

```swift
nonisolated extension LibraryActions {
    @MainActor func people() async -> [AskThing] {
        Set(library.borrowers.values).sorted().map { AskThing($0, $0) }
    }

    /// "Show Dune", "show Ana" and "show them all": one verb.
    var toShow: AskActionList {
        AskActionList {
            AskAction(
                id: "showBook", title: String(localized: "Show Book"), guide: "show a book or somebody who has one",
                systemImage: "book", needs: book, opens: .page
            )
            .known(as: "show")
            .openingOneItem()
            AskAction(
                id: "showBorrower", title: String(localized: "Show Borrower"),
                systemImage: "person", needs: AskNeed<String>.thing("person").found(among: people), opens: .page
            )
            .known(as: "show")
            AskAction(
                id: "showLent", title: String(localized: "Show Everything Lent"), guide: "show every book that is lent",
                systemImage: "tray.full", needs: .nothing, opens: .page
            )
            .known(as: "show", whenNothingIsNamed: true)
        }
    }
}
```

The model then chooses "show", and AskKit the action, by what was named: `showBook` where a book has that name,
`showBorrower` where a person has. A length of time or hours that were said tell two actions apart in the same way,
"mute it" from "mute it for an hour". Where neither does, the reader is asked "Which one do you mean?", with the things
or the actions to choose between.

**One can be for when nothing is named**, or for all of them at once (`whenNothingIsNamed`): `showLent` above, a switch
for every alert beside "mute" for one, or the page that stops everything beside "stop watching" for one. Without it
those requests are asked which one they mean. A name nothing has isn't one of them: "show Ulysses" is told that it
couldn't be found. The model tells the two apart, in one more short reading that no other order takes. A card only opens
the page of a change that can't be undone, whichever way it was asked for.

- **The id stays what a saved card keeps**, so a name can be given to an action that has shipped, and changed later.
- **The name is one line to the model**, with every guide the actions have and then their titles. One guide that covers
  them all is enough.
- **A switch is one action**, with an `onOff`, and not one to turn it on and one to turn it off under two ids or one name:
  two that say the same but for that are chosen between badly.
- **They have to differ** in the kind of thing they need first (`.thing("book")`), or in taking a length or hours. Two
  that don't are among the list's `mistakes`, which [the test kit](#testing) reports. An on or off, a choice, a number
  or a text tells nothing apart.

#### Words for fewer actions than the list

What reads well as a list can be too much for words: 30 fields of a form, each an action. So give the words a list of
their own, and the reader still has all of it to tap:

```swift
nonisolated extension LibraryActions {
    /// All of it to choose from, and less of it in words.
    var withFewerWords: AskChatActions {
        AskChatActions(
            all,
            inWords: AskActionList {
                AskActionSection(String(localized: "Your Books"), guide: "lending a book and keeping one aside") {
                    lend
                    hold.known(as: "keep_aside")
                }
                AskActionSection(String(localized: "The Library")) { statistics }
            },
            uncovered: forChat.uncovered
        )
    }
}
```

An action is one, whichever list has it: the same id needs the same values in both, or it is among the `mistakes`. In the
words' list it can have another name for the model (`known(as:)`) and stand in another section. One taken from the list, its
types gone, can have both a name and a guide there: `action.known(as: "keep_aside", guide: "put a book aside for later")`.

#### The list to choose from

`chatActions` also puts a list of the actions in the chat, for somebody who would rather choose than type, and for a
device or a language the model doesn't serve. No model is asked: they choose an action, fill in what it needs and
get the card a request would have. It opens from the bar's Actions button, from "Choose an action" on the first
screen and under an answer that says something can't be done here, and from the menu bar with
[`AskCommands`](ADOPTING.md#optional-pieces) (⇧⌘K).

There is nothing to write for one action. The form comes from its `needs`: a switch, a menu, a date, and for a
thing a list to search, whose rows have an `AskThing`'s `detail` under its title. What `refusing` and `refusal:` say
is said there, ahead of the card. Six things make it read well:

- **A thing has to be listed.** `found(among:)` lists it and finds it, from one closure; where you wrote
  `found(by:)`, add `listed(by:)`. An action that needs a thing nothing lists is left out of the list, and one with
  a thing it can do without is asked for without it.
- **`AskActionSection` gives the list its sections**, in your order. An order in words is
  [read by them too](#from-a-chat), once the list is long.
- **`startingFrom(_:)` says what is there now**, so that a form opens on it: the title a new one replaces. A form
  left as it opened changes nothing and can't be gone on with. A setting written with `get:` needs none. Where the
  value depends on two choices, a thing and which of its fields, the closure takes both. The form asks again when
  either changes, and keeps what the reader has written themselves:

```swift
        .startingFrom { @MainActor book, field in library.details[book]?[field] }
```

  An action whose value is `.optional` needs it most. Return nil where nothing is there, or where you can't read what
  is: a form that is empty for that reason is no order to clear it, and only a reader who clears the field gives one.
  Without `startingFrom` a field left empty is a value left out.
- **`suggesting(_:)` says what to start from where nothing is there**: hours for a schedule that is off. It isn't in
  force, so the reader can go on with it as it stands:

```swift
        .startingFrom { @MainActor in library.quietHours }
        .suggesting { AskHours("22:00-07:00") }
```

- **`offering(_:from:)` lists what a text can be for the thing chosen**: the grades a coin has, where a comic has
  others. The form has them to choose from, and a field to type in for a thing with none. Refuse what isn't one of
  them all the same, since a request can hold any text.
- **A title can be the field alone.** `title` below is "Title" in the list, where its section says whose. A card
  has no section, so give such an action a `summary:` that says what will happen and a `button:` with a verb:

```swift
nonisolated extension LibraryActions {
    /// Named for the field it fills in, as the app's own form names it.
    var title: AskAction<(String, String), Retitling> {
        AskAction(
            id: "title",
            title: String(localized: "Title"),
            guide: "change the title of a book",
            systemImage: "character.cursor.ibeam",
            needs: .all(book, .line("title")),
            summary: { @MainActor book, title in
                library.titles[book].map { String(localized: "Rename \($0) to \(title)") }
            },
            button: { _, _ in String(localized: "Change Title") },
            change: { @MainActor book, title in
                guard let before = library.titles[book] else { throw AskActionFailure() }
                library.setTitle(title, of: book)
                return .changed(String(localized: "Renamed."), undo: Retitling(book: book, title: AskRewrite(before: before, after: title)))
            },
            undo: { @MainActor (change: Retitling) in
                guard let title = library.titles[change.book] else { return .gone }
                return change.title.putBack(over: title) { library.setTitle($0, of: change.book) }
            }
        )
        .startingFrom { @MainActor book in library.titles[book] }
    }
}
```

#### The list first, and words by language

How well a request is read differs by language, and by what your own actions are called. So a chat can start with the
list alone, and have requests read in each language once you have asked your own actions of it there:

```swift
nonisolated extension LibraryActions {
    /// The list to choose from, and no request read for an order.
    var toChooseFrom: AskChatActions { AskChatActions(all, readsOrders: .never) }

    /// The same list, and requests read in the languages they were read well in.
    var forMeasuredLanguages: AskChatActions {
        AskChatActions(all, uncovered: forChat.uncovered, readsOrders: .in("en", "de", "ja"))
    }
}
```

1. **Start with the list alone**, `.never`. `uncovered` is for the reading, so the list needs none.
2. **Measure**, on a domain that gives `.always` whatever the app gives: a request in a language you leave out isn't
   read there either. [EVALUATING.md](EVALUATING.md#orders) says how, with a `locale` on each sample.
3. **Name the languages that did well**, with `.in(…)`. With nothing said, requests are read for every reader.

**The language is the reader's**, `Locale.current`'s, which is what the model that reads a request is told they use.
AskKit never works out what language a question is in, here or for its answer, so an English request on a phone in
German is read where you name German. "de" covers German in Austria too, "pt-BR" is Brazil's alone, and "es-419" is
Spanish in each country of Latin America. The two ways of writing Chinese are apart: "zh-Hans", which "zh" means, and
"zh-Hant".

**Where requests aren't read, a question is answered as in a chat with no actions**: nothing runs ahead of it, the
model is told of none, and your own tools go on offering their cards. So there:

- **An order in words offers nothing** unless a tool of yours does. The chat's model answers it in its own words, and
  the "Choose an action" chip isn't under that answer: only the reading can tell that something can't be done here.
  Where no model can answer, the chip is there as before.
- **"Undo that" in words doesn't undo**, since the same reading is what tells it from a question. Undo is on each
  change's own card, for one chosen from the list as for any other.

#### A request that is a card's title

"Pack Dune" is what the card for it says already, so no model has to read it. Turn on `readsTitles`, and a request that
is the title of one of your cards, and nothing more, is that card at once:

```swift
nonisolated extension LibraryActions {
    /// What a reader types word for word as the app has it is a card at once.
    var inTheAppsWords: AskChatActions {
        AskChatActions(
            AskActionList {
                lend.titled { String(localized: "Lend \($0)") }
                hold
                    .titled { String(localized: "Put \($0) on hold") }
                    .titled { String(localized: "Reserve \($0)") }
                    .titled { String(localized: "Put \($0) on hold for \($1)") }
                sortByAuthor.titled(on: String(localized: "Sort by author"), off: String(localized: "Sort by title"))
                statistics
            },
            readsTitles: true
        )
    }
}
```

A request is held against what you have written:

| What it is held against | For | Example |
|---|---|---|
| The card's title, `summary:` | every value it can have: on and off, each choice, and the numbers, days, times and lengths in the request | "Keep Dune for 2 weeks" |
| `titled { … $0 … }` | an action about a thing | "Lend Dune" |
| `titled { … $0 … $1 … }` | the same with one value in it: a length, a day, a time, the hours, a number or a choice | "Put Dune on hold for 2 weeks" |
| `titled { … $0 … }` on an action about no thing | its one value, of the same kinds | "No alerts from 10 pm to 7 am", "Switch to Dark mode" |
| `titled(on:off:)`, on an action or an `AskSetting` | a switch, turned on and turned off | "Turn on quiet hours" |
| `title` | an action that needs nothing | "Show Statistics" |
| The Undo button's words, AskKit's own | the last change still standing | "Undo" |

- **Write one line, `titled(_:)`, and only where `summary:` isn't what people type**: it says more than the thing ("Lend
  Dune to Ana"), says it in other words ("Mark Dune as lent"), or isn't there. "Pack Dune" needs nothing.
- **Write one more where the action takes a value the card's title doesn't say**, such as how long a hold is for. `$1` is
  where the value goes, and the catalog's text has it where each language does: "%1$@ für %2$@ zurücklegen",
  "%1$@を%2$@取り置きして". The reader types the value as they like there, "zwei Stunden" or "2 Stunden". An action with two
  such values can't have one, and says so among the list's `mistakes`. Tell your translators that it is an order people
  type and nobody is shown, short, with the name and the value as they stand.
- **Write a few where people say it in a few ways**: each call adds one, "Put Dune on hold" and "Reserve Dune". Up to four
  of a kind for one action; more is a mistake, since what has ever more ways to be said is the model's to read. So is a
  title that two actions about one kind of thing have: neither would get it, and `mistakes` names both. Two about different
  kinds may share one, "Remove" for a book and for a shelf, as what the reader names tells which.
- **A choice is there by its own title**, whatever the case: "Switch to \($0) mode" is "Switch to dark mode" for one called
  "Dark". Where a language gives it another ending in the sentence, write each sentence out in `summary:`.
- **An empty title is none.** A `titled { … }` that has a sentence for some of the choices alone gives "" for the rest, and
  for any other text it is handed: the list tries it with a mark in the value's place to look for `mistakes`.
- **A switch has two**, since "Turn on" and "Turn off" aren't one sentence with a word in it in every language, and two
  more with each further call. A setting has them where you list it, and its card is called by its name as before:

  ```text
  AskSetting(id: "quietHours", title: String(localized: "Quiet Hours"), isOn: { … }, set: { … })
      .titled(on: String(localized: "Turn on quiet hours"), off: String(localized: "Turn off quiet hours"))
  ```
- **All of the request has to be the title.** Case, accents, the width of letters, quotes and a full stop at the end
  don't count. One word more, a second name or a "not", and the model reads it as before. So does anything with a
  question mark at its end, "Lend Dune?" and a book called "Who Goes There?" alike.
- **One action and one thing.** Two books called Dune, or two actions with one title, and it goes the usual way.
- **A value left over at the end is read with no line of yours**, by the code that reads it from any order, where it stands
  alone or after the words your own button or title has before it: "Keep Dune 2 weeks", and "for 2 weeks" where the button
  says "Keep for 2 weeks". What the action still needs is asked for, as ever: "Lend Dune" asks who to. Something it can do
  without is read there only if it is a length, so "Lend Dune tomorrow" is the model's.
- **Your checks run as ever**, and a refusal is said as ever. It is a card, and nothing is done until they tap it.
- **It is matched in the language your app is running in**, the one your titles are in, and no other. Where a language
  changes the name itself, as Polish and Czech do, a request with the name changed goes to the model. Turkish sets the
  ending apart: write the one in your text as "%@'i", and "Dune'u" and "Emma'yı" are read for it too.
- **Titles come first**, before `deterministicAnswer(for:)` too, so your own answer has no need to tell one from a question.
  Only a title with something still to ask for comes after it.
- **Your lookups run for every request** with no question mark, each kind of thing once, before anything else does. One
  that isn't back within a second is let go of, and the request goes the usual way. Once a title is found and there is only
  its thing to make sure of, it has up to three, for a device that is busy. Leave `readsTitles` out where a lookup waits
  for a network.
- **A long list is made ready once** (`words.matches(among:)`), and again when a title in it changes. With 5,000 things a
  request took a few thousandths of a second on a Mac.
- **Ask "Which one?" yourself**, if you like, in `deterministicAnswer(for:)`, with your cards' titles as its `followUps`.
  They show in a new chat too, where nothing has been answered yet, since each is a card by itself.

**It works where no words are read too**: for a language `readsOrders` leaves out, under `.never`, and with no on-device
model. That setting is for how well a model reads each language, and here none does. What you get there is the card, a
refusal, "Undo", and a question where something is still to be known: "Put Dune on hold" asks for how long, and code
[reads the answer](#from-a-chat). An answer it can't read goes to the chat's model, whose card for the same action has to
have a value the answer says, or the chat asks again. With no model to read it, it asks again too.

- **Everything the action asks for has to be of a kind code can read**: a length, a number, a day, a time, hours, on or
  off, a choice, or one of your things by its whole title. A title that needs a text, "Lend Dune", goes to the chat's model
  where orders aren't read, since any words at all can answer "Who to?".
- **So does one with a value that can be taken away** (`clearsWhenLeftOut: true`), since "none" is an answer to it too.

A starter, a photo, "Another pick" and an App Intent's question aren't held against titles, as they aren't read for an
order.

#### Several changes in one request

"Put Dune on hold and lend Emma" is two titles. Turn on `readsSeveral` beside `readsTitles`, and the chat takes them one
after the other, up to three:

```swift
nonisolated extension LibraryActions {
    /// "Put Dune on hold and lend Emma" is two cards, one after the other.
    var severalAtOnce: AskChatActions {
        AskChatActions(inTheAppsWords.list, uncovered: forChat.uncovered, readsTitles: true, readsSeveral: true)
    }
}
```

- **All of it has to be titles**, each as above and of one card for sure: a few whole ones, or one with a few names in its
  place, "Lend Dune, Emma and Persuasion", "Put Dune and Emma on hold for two weeks". One word more, a thing that isn't
  there, a "don't" in one of them or a question mark, and the whole is read as one order, as it is without this. So is a
  request for the same thing twice, and one with a name that is any words, "Lend Dune to Ana and lend Emma to Sam", since
  only the reader's own sentence says where that ends.
- **What joins them is what Foundation joins a list with** in the reader's language (`ListFormatStyle`), such as "and" and
  "&" in English and "、" in Japanese, or a comma, which people type between two sentences in every language: ",", "，" or
  "،". The comma in "1,5" is the number's. Japanese and Korean join by "と", and by "와", "과" and "하고", too, right after
  a name of two characters or more. Other words for it, "and then", are the model's to read. A name with such a word or a
  comma in it, "War and Peace", is one name.
- **One card at a time, each with a yes of its own.** The first card says which are still to come. Once the reader has
  said yes or no to it, the next comes by itself, under their own words for it. Nothing does them all at once. A card that
  opens a sheet of yours holds the next back until the sheet is gone.
- **Each is its own change**: its check, its Undo, and its place in "undo everything". "Undo that", Command-Z and a shake
  take back the last one.
- **One that can't be done says so when it comes, and the others still do.** One that lacks something asks for it, and the
  next waits for the answer.
- **Something else in between ends the rest.** The thread says which were left out, as it does for those past the third,
  and for the ones that hadn't come when a chat is opened again later.
- **An action that takes several things has them on one card**: "Pack the jacket and the boots" for a
  `.things("thing", upTo: 5)`. Where it takes one, "Lend Dune and Emma" is two cards.
- **No model is asked whether it is several**, and nothing it is asked is any different with this on.

It has a switch of its own because a thread you draw yourself has more to do for it (below). Where no order is read
(`readsOrders`) it works in each language your app has for the titles that are
[asked about there](#a-request-that-is-a-cards-title), and for those with nothing to ask: "Emma is back and put Dune on
hold" asks for how long once Emma is done. With one that needs a text, "Emma is back and lend Dune", the chat's model has
the whole request as it was written. An App Intent's question never has a card, so it has none to go on to.

A thread you draw yourself over `AskEngine` hears of them in `AskTurnEvent.furtherChanges(_:)`, and asks for each once the
one before it is over (`ask(change:before:scope:undoable:)`).

#### A tool that offers one

A tool can still offer an action itself, for what it works out from what it reads. The domain hands the card back to
the list ([Actions and settings](ADOPTING.md#actions-and-settings)):

```text
return (await context.offer(actions.lend.request(book.id, borrower), from: actions.all), report: nil)
```

**The settings that chat may change** ([`AskSetting`](ADOPTING.md#actions-and-settings)) are actions already:
list them with `for setting in settings { setting.action }`, and hand their cards to the list with
`perform(change.actionRequest)`. A setting's `refusal` is written for the model. What the reader is to be told, such
as that notifications are off, goes on its action: `setting.action.refusing { … }`.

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
                AskActionSample(actions.title.request("b1", "Arrakis")) { @MainActor in library.setTitle("Dune", of: "b1") },
                AskActionSample(actions.sortByAuthor.request(true)) { @MainActor in library.setSortsByAuthor(false) },
                AskActionSample(opening: actions.statistics.request())
            ],
            reading: {
                [AnyHashable(library.borrowers), AnyHashable(library.holds), AnyHashable(library.titles), AnyHashable(library.sortsByAuthor)]
            }
        )
        #expect(problems.isEmpty, "\(problems)")
    }
```

It runs each action, undoes it and compares, asks for the undo again, then runs it once more, changes the
thing in between and checks that the undo leaves that alone. It also asks as a menu does, with nothing chosen
and with one value known, and names an action that is refused then though it can be done. An action with no
sample is a problem too, so the test fails when someone adds one and forgets it. The list's own mistakes, such
as two actions with one id, or with one name and nothing to tell them apart, are named as well.

An action that opens something in the app with nothing to undo has `AskActionSample(opening:)`. One that runs and
changes nothing, a check or a page on the web, has `AskActionSample(changingNothing:)`: it is run once, and named if
anything you read has changed or if it kept an undo. It does run, so have it reach nothing outside the test.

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
