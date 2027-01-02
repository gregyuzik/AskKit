# Adopting AskKit

The README's [Adopt](../README.md#adopt) gets an app answering. This page has the rest: every option,
and what AskKit expects of a host. The doc comments describe each API, and
[ARCHITECTURE.md](ARCHITECTURE.md) how it all works. To ask the model your own questions from your tests
and score the answers, see [EVALUATING.md](EVALUATING.md). To write what your app can do once, for its
buttons, its App Intents and a chat, see [ACTIONS.md](ACTIONS.md). Besides the domain and the screen, a host can
use `AskEval` (scenarios run through a real engine, in the app), `AskLink` (a deep link that prefills the
composer and never sends), `AskProposal`, `AskPrompt`'s clamps and `AskIntents` (one answer outside the
thread, for [Siri and Shortcuts](#siri-and-shortcuts)).

## Install

A target that needs only the engine, or a type such as `AskLink`, takes `AskCore` alone, and one that
needs only actions `AskActions`. `AskEvaluations` and `AskActionsTesting` are for a test target and no
other ([EVALUATING.md](EVALUATING.md), [ACTIONS.md](ACTIONS.md#testing)). The module names are generic, so
check that nothing else in your build is called `AskCore`, `AskUI`, `AskIntents`, `AskActions`,
`AskEvaluations` or `AskActionsTesting`. AskKit has no dependencies of its own. A shared package that also
builds for tvOS or watchOS adds `.tvOS("27.3")` and `.watchOS("27.3")`; an app's project sets its
deployment target itself.

### Platforms

Every product builds for iOS, macOS, visionOS, tvOS and watchOS, so a shared package can depend on them,
but Ask shows only on iOS, macOS and visionOS. On tvOS, AskCore compiles out its Foundation Models half
(`AskDomain` and the engine), and on watchOS also whatever names `SystemLanguageModel`, such as
`AppleModelSeam`; `AppleAskSession` names nothing the watch lacks, and builds there. A target that builds
for tvOS wraps its domain in `#if canImport(FoundationModels) && !os(tvOS)`, as the README's sample
files, `ReadmeDomain.swift` and `ReadmeAssistantDomain.swift`, do. `AskEvaluations` is empty on tvOS, which
has no Evaluations framework: wrap a test that uses it in `#if canImport(Evaluations) && !os(tvOS)`.

### Enhanced Security

A target with Enhanced Security on (`ENABLE_ENHANCED_SECURITY`) builds an arm64e slice for a device and
the Mac, and Xcode builds a package arm64e only when the workspace asks it to: unasked, the slice can't
find AskCore and AskUI, and the build fails. Set `iOSPackagesShouldBuildARM64e`,
`macOSPackagesShouldBuildARM64e` and `visionOSPackagesShouldBuildARM64e` to `YES` in
`WorkspaceSettings.xcsettings`, under your project's `project.xcworkspace/xcshareddata/` or your
workspace's `xcshareddata/`, as the demo does ([DEMO-PROJECT.md](DEMO-PROJECT.md)).

### Versions

At 0.x a minor version may break the API. `from:` takes any release below 1.0.0, and
`.upToNextMinor(from:)` holds you to one minor version.

### Switching over AskKit's enums

An enum that grows is open (`@nonexhaustive`): a `switch` over one needs `@unknown default`, where a case
a later version adds then goes instead of breaking your build. The open ones are `AskError`,
`AskUnavailability`, `AskTier`, `AskActivity`, `AskTurnEvent`, `AskReasoningLevel`, `AskGrounding`,
`AskDiscard.Reason`, `AskRetryAfter`, `AskProposalKind`, `AskProposalOutcome`, `AskOutcome.Miss`,
`AskSpotlightField`, `AskNamedDay`, `AskNamedDay.Which`, `AskPartOfDay`, `AskNamedHours`,
`AskPickReport.Outcome` and `AskPickReport.Skip`; in AskActions
`AskActionOpening`, `AskNeedKind`, `AskActionFailure.Reason` and `AskUndoOutcome`; in AskUI `AskOrigin`,
`AskProposalPhase`, `AskPrivateCloudState` and `AskProseLinkLook`; in AskEvaluations
`AskExpectation.Card`, `AskTurnRecord.Outcome` and `AskTurnRecord.Generation.Purpose`; and in
AskActionsTesting `AskActionProblem.Kind`.

The rest are closed, sets fixed by what they are, which a `switch` covers case by case: `AskTurnMode`,
`AskOutcome.Failure`, `AskGroundingPolicy`, `AskReplyShape`, `AskEvidencePresentation`, `AskPersistence`,
`AskPrivateCloudCompute`, `AskFeedback.Sentiment`, `AskArrival.Kind` and `AskReading`; in AskUI
`AskHandOffOpening`; and in AskActions `AskChange` and `AskActionValue`. A new case in a closed one is a
breaking change, allowed in a 0.x minor version.

## The domain

`brand` and `instructions(…)` have no default, and the tools come from `toolGroups(_:)` or, listed in
one, `makeTools(_:)`: each defaults to the other, and a domain writes one. The two associated types,
`overview()` and `search(_:context:)` have defaults that suit only a domain whose tools read no rows, so
a domain over your data gives all seven:

| Member | What you give it |
|---|---|
| `Row` | An `AskRow`: `Codable`, `Sendable`, `Identifiable` and `Equatable`, with a `displayTitle` the model reads in tool output and writes back when it picks tiles. Rows are written into the thread file, so a field you add later needs a default when it decodes, and a row that won't encode, such as one holding a NaN `Double`, is left out of its answer on disk while the rest of the turn is written. |
| `SearchArguments` | A `@Generable` type, your tool's arguments, so that when the model won't call the tool, the app's own search chooses them as the model would have. |
| `brand` | An `AskBrand`: your copy, the Application Support folder the thread is kept in, and the log subsystem every AskKit logger writes under. `help` is the composer's VoiceOver hint, read after the field's name, "Your question": a brief third-person phrase for what asking gives, such as "Gets answers about your books", not an instruction such as "Ask about your books", since a hint describes "the result of performing an action on the element without identifying the element or the action" (UIKit's `accessibilityHint`). It is never drawn, so an empty field shows nothing. |
| `overview()` | What the reader has to ask about: scopes and counts. |
| `toolGroups(_:)` or `makeTools(_:)` | The tools a session may offer the model, built around the `AskToolContext` it is handed: in groups (`AskToolGroup`), each with an optional sentence, the tiers that offer it and whether only a conversation does, or in one list. [The rules for tools](#the-rules-for-tools) has both. |
| `instructions(tier:isConversation:answerLanguage:)` | The session's instructions: yours, short and in English. AskKit opens them with Apple's sentences for the locale and the language, so they name no language ([The answer's language](#the-answers-language)). |
| `search(_:context:)` | The search the app runs when the model won't call a tool, through the tool's own code. |

### The rules for tools

**A tool is built once per session, and reports every call.** It keeps `context` and nothing per turn.
It runs each call's work in `context.withToolCall(_:_:)`, which notes the call with the collector,
finishes it however the work ends, and only then hands the work's phrase to the relay, since the finish
clears a phrase reported before it. It records every row it shows the model with `record(rows:)`: an
answer's tiles resolve only against recorded rows.

**A tool's output is the reader's data, and AskKit fences it.** Put every field through `AskPrompt.clamp`,
show at most `context.rowLimit` rows, and return the lines bare: no fence of your own, which the grounded
retry would redact, and none of AskKit's tag names (`user_request`, `rows`, `previous_question`,
`previous_answer` and `tool_result`). `clamp` drops what the question path drops, the scalars a reader
can't see (tag characters, bidi controls, a run of joiners), and every C0 and C1 control but the tab and
the line breaks, which it flattens to spaces; swaps straight double quotes for ″ and angle brackets for
lookalikes; holds each character to 16 Unicode scalars and redacts a fence tag in any spelling NFKD maps
to it, then cuts to the limit, so clamping twice changes nothing; its doc comment has the spellings. For
output whose line breaks carry its layout, use `AskPrompt.sanitizeForFence`, which makes the same drops
and swaps the quotes but keeps tabs and line breaks, then `AskPrompt.neuteringTags`, which does the
bracket swap alone.

**A tool that can't read says so by throwing.** Where a store doesn't open or a fetch throws, throw
`AskError.couldNotReadData`, from `search(_:context:)` and `deterministicAnswer(for:)` too. The question
then fails with Try Again under it, in your own words where your domain gives them (`couldNotReadDataLine`).
Never catch the error and return "No books found": the model then tells the reader that they own none. An
overview has no way to fail, so return the last one that could be read, or one whose `total` isn't zero.

**No straight double quotes around a title or a name.** The model copies the quote into its answer,
where it ends the guided-generation string the answer is written in. In vultyr's eval, 6 of 8 answers
that ran to the token cap stopped right where a quoted title would open ("The incident is titled "), and
the rest of the generation ran on to the cap. In Japanese the model closed a string with 」 instead, and
ran away the same way. Leave titles and names bare, as the README's sample does. `AskPrompt.clamp` and
`AskPrompt.sanitizeForFence` turn a straight double quote inside a field into ″, so data such as a 7"
record can't end the answer's string. Put every field through one of the two, as the rule above says: a
clamp of the tool's own misses this.

**A guided string's list of values takes whole values.** A value that begins with a word the model
reaches for captures the whole phrase: once the model writes the word, the list leaves it one value to
finish with. With vultyr's `since` limited to "overnight", "this morning" and "today", "this week" came
out as "this morning" in every language. Taking out the value that began with "this" moved the misread
to the nearest other value, and a longer list brought back a misread that had been fixed. Give the model
a whole value for each thing it can mean, or take an integer, such as a number of days.

**Take a day or an hour as the user's own words, and read it with `AskTimeWords`.** The on-device model
copies the words well and turns them into numbers badly: asked for the hours of "No alerts between 10pm
and 7am" as numbers, it gave a wrong one every time. So the argument is a string, and your code reads it:

```swift
@Generable
nonisolated struct QuietHoursRequest {
    @Guide(description: "The hours the user names, in the user's own words")
    var hours: String
}

/// `set_quiet_hours`: offers to hold reminders back for part of the day.
nonisolated struct SetQuietHours: Tool {
    let name = "set_quiet_hours"
    let description = "Offers to hold reminders back during the hours the user names."

    let context: AskToolContext<Book>
    let words: AskTimeWords

    @concurrent func call(arguments: QuietHoursRequest) async throws -> String {
        await context.withToolCall { _ in
            switch words.hours(in: arguments.hours) {
            case .said(.span(let from, let until)):
                let quiet = QuietHours(from: from, until: until)
                let said = await context.offer {
                    try AskProposal(title: quiet.title, actionLabel: "Set", payload: quiet)
                }
                return (said, report: nil)
            case .unclear:
                return ("Nothing was offered. Ask the user if they mean morning or evening hours.", report: nil)
            default:
                return ("Nothing was offered. Ask the user from when until when.", report: nil)
            }
        }
    }
}
```

It reads a day (`day(in:)`, or `date(in:now:)` for its date), a part of the day, hours and a length
(`length(in:)`, or `duration(in:now:)` for how long it is), in the language of the calendar you give it, one of AskKit's 25, and in English. The calendar needs a locale, which
`Calendar.current` has. An answer is `.notSaid`, `.said` with the value, or `.unclear` with every reading the
words leave open, such as 9:00 and 21:00 for "at 9", and that one is for the reader to settle: ask, or offer
one on the card. "January 3" is one day (`.said`) and, without its year, two dates: take the one ahead or the
one behind, as your tool looks. Give it only words the model copied out for an argument, since it can't tell
what a request is for. Building one makes its lists of words, so keep it for as long as the calendar stays
the same.
A time is an `AskClockTime`, which [an action](ACTIONS.md) takes as it is. It is declared in `AskActions`,
so a target built with `MemberImportVisibility` imports that too to read its `hour`. A length is a `Duration`,
which an action's `.length` need takes where it is in the range or on the list you gave.

**`context.rowLimit` caps what a result shows, not what a tool reads.** Read all that the call asks
about, show the first `rowLimit` rows in the order that matters, and say how many more there were, as
the README's sample does with `found`. Capped before the read, the rest go unread and unsaid, and the
model answers as if they held nothing.

**The search is written once.** `search(_:context:)` runs the tool's own code, so the grounded retry reads
and records the rows the tool would have.

**A first answer calls a tool before it is written.** Under `.retrieval` and `.toolCall`, a request on a
session that has read nothing has to call one of the session's tools before it answers, on the device and
on Private Cloud Compute alike. The limit is the device's alone: every request there makes at most three
calls. Any of the tools meets it, a proposing tool too, and that call grounds the answer as any call does:
count, in your eval, which tool a session's first call goes to. A call that reads nothing grounds an
answer of none, so a search that matches nothing reads the whole shelf and says so, as the README's sample
does. The demo's returned nothing for words its rows lack, and a Japanese question about records before
1975, searched as "1975", was answered "none" 9 of 9 times; reading the whole shelf, it named records 6 of
6.

**Where one read answers the question, stop the model at it.** The on-device model often calls again
after a read that answered the question, and the rows it adds reach the answer and its tiles. Return true
from `answersAfterFirstCalls` and a request's tools go off after its first step, whose calls at once all
run.

**Where your domain also proposes changes, have the search say what it is for.** Asked to lend or retire
something, the model looks it up before it proposes, whatever the instructions say, so one step would end
at the search. Give each tool that reads an argument, `purpose`, with the choices "question", "add" and
"change", and a guide that says when: "add if they ask to add something or say they got it. change if they
ask to lend, take back, open, seal or retire something, or say they did." The model chose rightly on 33 of
35, in four languages. Then call `context.readsForChange()`, and the model's next step has to call a tool
of a `conversationOnly` group, and the answer follows. Leaving the proposing tools on after every search
instead had the model offer to add a film the reader owned when asked what to watch.

- **On "change", call it only when the read found the item.** The step it adds can't say that there is no
  such item, so "Lend Inception to Sam", with no Inception, should end at the search. An "add" goes on from
  a search that found nothing.
- **On "change", leave out a status the model filtered by.** "Lend Jaws to Sam" came with the status "on
  loan", which Jaws didn't have yet, so the search said there was no Jaws.
- **Let the tool that proposes take a whole row for a title.** The model copies "Abbey Road — The Beatles
  (1969)" as it read it.

**A tool can ask the model.** Run its generation through `AskGenerationGate.run`, as anywhere else in
your app: in a tool that an on-device turn's model called, it goes ahead inside the turn, while the
app's other generations wait. The turn's deadline keeps running, so keep the tool's own generation short.
Call `run` from the tool's own task or from one it starts with `Task { }`; a `Task.detached` doesn't know
its turn, and waits for the turn that is waiting for it. A tool that stops its generation and answers
without it returns once that generation has ended. All this holds in a session `AppleModelSeam` made, a
seam that wraps it included. In a session your own seam builds, the tool's generation waits for the turn.

**A search takes lists, so several things are one call.** Asked about several things, the model writes a
call for each, all in one step, and a call past a request's three still costs the model its writing.
With the demo's one query and one kind, "Which of those is the oldest?" searched each title the turn had
read, up to 8 calls in English and German and 15 in Japanese, and a question across the shelves searched
each kind. "Tools use guided generation for the `Arguments` property" ("Expanding generation with tool
calling"): give a search's words and its category as lists, each bounded with `maximumCount(_:)`, as the
README's `BookQuery` and the demo's `DemoSearchArguments` do. The model wrote 3.20 calls in a demo
follow-up, up to 14, with one query, and 1.08, none over 2, with the lists, the titles listed in one call.

**On device, five tools at most, in groups.** Apple's guidance is "Provide no more than three to five
tools per request" ("Managing the context window", *Use tool calling efficiently*): each tool's
definition rides every request, and with ten tools they took 1,898 of the on-device window's 8,192
tokens. Declare the tools in `toolGroups(_:)`, in the order they matter, and AskKit holds each
on-device session to five:

```swift
func toolGroups(_ context: AskToolContext<Book>) -> [AskToolGroup] {
    [
        AskToolGroup(tools: [SearchBooks(context: context)]),
        AskToolGroup(tiers: [.privateCloud], tools: [SummarizeShelf(context: context)]),
        AskToolGroup(
            "Call add_book only when the reader asks to add a book.",
            conversationOnly: true,
            tools: [AddBook(context: context)]
        ),
    ]
}
```

- **The set is chosen per session, never per turn.** As it builds a session, the engine keeps the groups
  whose `tiers` hold the session's tier, leaves out a `conversationOnly` group outside a conversation
  (put every proposing tool in one), and on device keeps the first group and each later one that keeps
  the session at five tools or under. A later, smaller group may still fit where one before it didn't.
  The set stays for the session's life ([house rule 6](ARCHITECTURE.md#5-the-house-rules)).
- **A group's sentence goes with its tools.** It is optional, and best left out: one short imperative
  sentence, only for what the tools' descriptions can't say. The engine ends your instructions with the
  kept groups' sentences, as one paragraph, so no sentence names a tool the session lacks. Name a
  group's tools only in its sentence: where your `instructions(…)` or `promptPrefix` name a tool the
  session lacks, the engine logs a domain mistake.
- **What the engine logs**, each a fault under your `logSubsystem` and a `routing` line to a log you
  pass: a group the five left out, and a first group of more than five, which it keeps whole, each once
  an engine. A domain that writes `makeTools(_:)` gets one group of all its tools, kept whole, and the
  same line past five.

The evals of the three apps built on AskKit measured these too, on Apple's on-device model:
- **Counts before the total.** A stats tool that opened on the closet's total had counts answered with
  it, so each group's count goes on its own line, and the total after them.
- **The reader's words, matched to the rows'.** Asked in German and Japanese, the model searched an
  English-tagged closet for "Grün" and "緑" and found nothing. Klosyt's search reads the app's own words
  for its colours and categories that match nothing as the tags the rows are filed under, and green
  answers went from 1 of 3 and 0 of 3 to 3 of 3.
- **No argument the model has to make up.** A search whose empty query means everything takes the query
  as optional.
- **Guide patterns.** Apple's model refuses a `@Guide` pattern with a bracketed class, `\S`, `\p{L}` or a
  lookahead. `.` works but cost about 82 s an answer; an alternation of the characters allowed works.
- **A dozen runs.** Three runs can't tell a prompt change from noise: one scenario's Korean pairing went
  4 of 6 one night and 4 of 12 the next. Run each scenario 12 times, and count the proposing tools'
  calls as well as the answers. [EVALUATING.md](EVALUATING.md) has the runner that does both.

### Actions and settings

**A tool never changes anything itself.** It offers to, on a card, and `performWithUndo(_:)` makes the
change once the reader confirms it. `context.offer(_:)`, called inside the tool's `withToolCall`, puts the card up and
returns what the tool tells the model:

```swift
@Generable
nonisolated struct NewBook: Codable {
    var bookTitle: String
}

/// `add_book`: offers to put a book on the reader's shelf.
nonisolated struct AddBook: Tool {
    let name = "add_book"
    let description = "Offers to add a book the user names to their shelf."

    let context: AskToolContext<Book>

    @concurrent func call(arguments: NewBook) async throws -> String {
        await context.withToolCall { _ in
            let title = AskPrompt.clamp(arguments.bookTitle, AskPrompt.shortClamp)
            let said = await context.offer {
                try AskProposal(title: "Add \(title)", actionLabel: "Add", payload: NewBook(bookTitle: title))
            }
            return (said, report: nil)
        }
    }
}
```

In a chat the card is the whole answer. The model writes nothing once one is up, the answer's `text` is
empty, and AskKit says over the card, in the reader's language, that nothing changes until they choose its
button. So the card's `title` and `detail` have to say on their own what will happen.

An answer holds one card. Asked for two changes at once, it offers the first, and the line over it says to
ask again for another. (A chat with actions can [go on to the next](ACTIONS.md#several-changes-in-one-request).) Where a card can't be made there is none, the model answers, and the log says why. A
tool that has to know whether its card is up reads `context.collector.turnProposal`.

**A chat can offer everything your app has an action for**, with no tool for any of it: write the actions once and
give the domain the list, `chatActions` ([From a chat](ACTIONS.md#from-a-chat)). The tools below are for a card the
model works out from what it read, and go on working beside a list.

**If your app does it elsewhere too, write it once.** An [action](ACTIONS.md) has the check, the line and the
undo, and a button and an App Intent run the same one. A tool offers it in one call, which makes the card from the
action's own words, or returns why it can't be done now:

```swift
return (await context.offer(actions.lend.request(book.id, borrower), from: actions.all), report: nil)
```

The domain hands the card back to the list, and what is below about undo is done:

```swift
func performWithUndo(_ proposal: AskProposal) async throws -> AskPerformed {
    try await actions.all.perform(proposal)
}

func undo(_ performed: AskPerformed, of proposal: AskProposal) async throws -> String? {
    try await actions.all.undo(performed, of: proposal)
}
```

A domain with other cards reads their payloads first. For an action that opens something, your
`AskHandOffRouter` (below) reads the card's `AskActionRequest`, finds what to open with the action's
`input(of:)`, and has the sheet say `finished(AskPerformed(actions.review.done("Saved.", undo: edit)))`.

**For the app's own on/off settings the tool is written.** Describe each setting Ask may change, once:

```swift
nonisolated enum ShelfSettings {
    static let all = [
        AskSetting(
            id: "dailyPick",
            title: String(localized: "Daily Pick"),
            isOn: { Shelf.shared.dailyPick },
            set: { Shelf.shared.setDailyPick($0) }
        ),
    ]
}
```

Then give the list to every half: the tool that offers a change, the `performWithUndo(_:)` that makes it
and the `undo(_:of:)` that takes it back:

```swift
func toolGroups(_ context: AskToolContext<Book>) -> [AskToolGroup] {
    [
        AskToolGroup(tools: [SearchBooks(context: context)]),
        AskToolGroup(conversationOnly: true, tools: [
            AddBook(context: context),
            AskSettingTool(ShelfSettings.all, context: context),
        ]),
    ]
}

func performWithUndo(_ proposal: AskProposal) async throws -> AskPerformed {
    if let change = proposal.payload(as: AskSettingRequest.self) {
        return try await change.applyWithUndo(to: ShelfSettings.all)
    }
    guard let book = proposal.payload(as: NewBook.self) else { throw AskProposalFailure() }
    return AskPerformed("Added", undo: await Shelf.shared.add(book.bookTitle))
}

func undo(_ performed: AskPerformed, of proposal: AskProposal) async throws -> String? {
    if let change = proposal.payload(as: AskSettingRequest.self) {
        return try await change.undo(performed, in: ShelfSettings.all)
    }
    guard let added = performed.undo(as: AddedBook.self), await Shelf.shared.remove(added) else {
        throw AskProposalFailure(line: "This was edited since, so it was left as it is.")
    }
    return nil
}
```

The model can pick only an id from the list, so leave out what a question should never change, such as a
purchase. `title` is the name your settings screen shows, and the rest of the card's words are AskKit's,
in its 25 languages. The closures run on the main actor, and `set` does everything your own switch does. A
setting that can't work yet, such as a reminder while notifications are off for your app, says so through
`refusal:` in place of a card.

**A card's change can be undone from it** for as long as the chat is kept: after a relaunch, and in an
earlier chat opened again. `AskPerformed` is the card's line and an undo value, any `Encodable` of yours up
to `AskPerformed.maxUndoBytes` as JSON, 8 MiB, and `undo(_:of:)` is handed both back, perhaps weeks later and in
a newer version of your app. That is room for what every item of a bulk change was. AskKit keeps a heavy value in a
file of its own beside the chats and removes it with the last chat that has the change, so keep none yourself. So never put anything back unseen: keep in the undo value what the change
wrote, compare it with what is there now, and where they differ change nothing and throw an
`AskProposalFailure` whose line says so, in the reader's language. The card shows that line under what it
did, which still stands. `AddedBook` is the book as the app keeps it, so a book renamed since is no longer
equal to the one the card added, and `remove` leaves it. A setting compares for itself.

The undos of a chat are carried out one after another, in the order the reader chose them. One that hasn't
returned in ten seconds holds up the others no longer, but its own card offers nothing until it returns, so
give an undo that can hang, such as a request, a time limit, and throw where it passes.

A change that can't be taken back, such as a message sent, returns `AskPerformed(line)`, and its card shows
no Undo. Where none of yours can, write `perform(_:)`, which returns the line alone.

**The system's Undo works too, with nothing to set up**: ⌘Z, Edit > Undo, the three-finger gestures and, on
iPhone, a shake reach the change through the window's own undo stack while its chat is on screen, and Redo
makes it again, by another call of `performWithUndo(_:)`. A shake goes to the first responder, so AskKit's
screen is that while the window has something to undo and nothing else is: in a text field a shake is about what
was typed there. A control of your own asks the store: `canUndoProposal(_:)` and
`undoProposal(_:undoManager:)` for one turn's card, and `undoChanges(_:undoManager:)` for several, such as
`store.undoableTurns`, one after another with the newest first. Hand each your view's
`@Environment(\.undoManager)`.

**A card can open a sheet or a page of yours instead**, for what the reader has to do themselves: an editor
filled in, the camera, a file picker, a paywall, a list. Offer it with `kind: .handOff`, and conform a class to
`AskHandOffRouter`, which opens it:

```swift
@Observable
final class ShelfRoutes: AskHandOffRouter {
    var adding: Adding?
    var page: Page?

    nonisolated enum Page: Hashable { case statistics }

    struct Adding: Identifiable {
        let id = UUID()
        let book: NewBook
        let report: AskHandOffReport
    }

    func open(_ proposal: AskProposal, reporting report: AskHandOffReport) -> AskHandOffOpening {
        guard let book = proposal.payload(as: NewBook.self) else {
            page = .statistics
            return .opened
        }
        adding = Adding(book: book, report: report)
        return .willReport
    }
}
```

Keep one in each screen's `@State`, so a sheet comes up over the chat it was opened from:

```swift
AskScreen(store: store)
    .sheet(item: $routes.adding) { adding in
        BookEditor(adding.book) { saved in
            adding.report.finished(AskPerformed("Added \(saved.title)", undo: saved))
        }
    }
    .askItemDestination(item: $routes.page) { _ in StatisticsPage() }
    .environment(\.askDraftOpener, AskDraftOpenAction(routes))
```

`.opened` is for a page, or anything you have nothing to say about after: the card says it was opened.
`.willReport` is for a sheet, and the card then says what `finished(_:)` or `failed(_:)` says, with Undo where
there is an undo value, which `undo(_:of:)` is handed. Closed any other way, the card says it wasn't done and
offers it again. **You say nothing for that**, as long as the report is in the sheet's item and nowhere else:
SwiftUI lets the item go as the sheet closes, and the report goes with it. Where you present some other way, or
keep the report elsewhere, call `cancelled()` as it closes, and let the report go: until it goes, VoiceOver's focus
stays off the card. Work that goes on after the sheet has closed can keep the report until it is done.

What a sheet says reaches the card after New Chat too. If the app quits with it open, the card says it can't
tell, and opens it again; so open the sheet on what is there now, and never assume nothing was saved. A page's
`askItemDestination(item:destination:)` goes after your rows' own ([below](#opening-an-item)). Keep a
permanent change, such as emptying a trash, on its page, with the confirmation you already have there. What a
sheet did has Undo and no Redo, since only the reader can do it again. A control of your own that stands for
the card calls `openProposal(_:with:undoManager:)`.

**A setting kept in `UserDefaults`** reads it from a property on the main actor, where the closures run:

```swift
nonisolated enum ShelfSettings {
    @MainActor private static let defaults = UserDefaults(suiteName: "group.com.example.shelf")!

    static let all = [
        AskSetting(
            // …
            isOn: { defaults.bool(forKey: "dailyPick") },
            set: { defaults.set($0, forKey: "dailyPick") }
        ),
    ]
}
```

`UserDefaults` isn't `Sendable`, so without `@MainActor` the property doesn't compile, nor does a closure
that takes the defaults in from a nonisolated function. A settings object of your own that is on the main
actor works the same way.

### Isolation and instructions

AskKit builds with main-actor default isolation and `NonisolatedNonsendingByDefault`. In a target that
does too, mark the types AskKit uses off the main actor `nonisolated`, as the samples do (a `Codable`
payload you record needs it, or its conformance is main-actor isolated), and mark a tool's `call`
`@concurrent`, since an `async` function that isn't runs on its caller's actor. A target with neither
setting needs neither keyword: AskKit's public API is `nonisolated` throughout.

Keep `instructions` as minimal as possible, on both tiers, naming only tools the session holds. Apple's
"Managing the context window": "Provide only the information the model needs for the specific task.
Avoid lengthy background information, policies, or unnecessary context. Reduce prompts to no more than
three paragraphs in length." Its `Instructions` page: "Use concise and imperative language". Three
paragraphs is the ceiling, not the target: past it, your tool groups' paragraph included and AskKit's
locale and language sentences not, the engine logs a domain mistake, once a process. Put mappings, such
as which word means which category, in `@Guide`s and tool descriptions, where the model reads them as it
uses them, as short phrases ("Limit tool descriptions and `@Guide` annotations to short phrases").
[The rules for tools](#the-rules-for-tools) has what was measured on Apple's model.

### The answer's language

AskKit follows Apple's practice in [Supporting languages and locales with Foundation
Models](https://developer.apple.com/documentation/foundationmodels/supporting-languages-and-locales-with-foundation-models).
Write your instructions, tool descriptions and `@Guide`s in English, and name no language in them: the
engine opens every session's instructions with Apple's sentences. The first is the person's locale in
Apple's exact phrase, "The person's locale is ja_JP.", which Apple says "comes from the model's
training, and reduces the possibility of hallucinations in multilingual situations"; as in Apple's
sample, it reads `Locale.current` and is left out for U.S. English. The second, "You MUST respond in
Japanese.", comes wherever the seam names a language, since the model otherwise answers in the language
of its inputs. On device the engine says the second again at the end of every prompt it sends, after the
question, since the model reads your tools' English output straight before it answers: Apple's
"Prompting an on-device foundation model" says to "Try repeating key instructions at the end of your
input". `AppleModelSeam` names one only once the tier's `supportsLocale(_:)` says it writes it.
Where that says no, or can't say, it names none, and the answer is written in English, with neither
sentence for a locale in another language. A request that still throws
`LanguageModelError.unsupportedLanguageOrLocale` fails the turn as `.modelUnavailable(.languageNotSupported)`.
`answerLanguage` still reaches `instructions(…)`, for a domain that needs the language for anything else.

### Optional members

Everything else has a default, and each member's doc comment says what it does. The ones you will reach
for first:

| Member | Default | What it is for |
|---|---|---|
| `starters(overview:window:)` | none | The first screen's questions, and the coaching under a refused or ungrounded answer. `window` is the most that show at once: three on iOS, eight on macOS and visionOS, fewer where the screen is short. |
| `grounding` | `.retrieval` | Which answers are kept: those grounded in your data, with the grounded retry (`.retrieval`); those a tool call grounded (`.toolCall`); or every answer, recording what grounded it (`.notRequired`). |
| `questionKinds` | lookup, count, pick, every match, yes or no, other | The kinds your questions come in. List `superlative` if a reader can ask for the oldest or the best: its tiles then leave out a runner-up its answer goes on to name. Without it, a superlative arrives as a pick. |
| `evidence(for:)` | `.counted` | The line under an answer: AskKit's count of the rows it read, your own words (`.line`), or none. |
| `answersAfterFirstCalls` | false | Whether an on-device answer reads in one step, where the model would otherwise call again after a read that answered it. Set it when each tool returns all an answer needs. |
| `replyShape` | `.full` | The answer, its question kind, its tiles and the follow-ups (`.full`), or the answer and follow-ups alone (`.prose`). On the device the prose schema costs 124 tokens of the window, the full one 337. |
| `promptLines(question:overview:)` | none | Lines such as today's date, sent when a question starts a fresh session. |
| `promptPrefix` | empty | Fixed words that open every prompt. Keep them byte-stable: a warm session caches them. |
| `phrase(for:)`, `basis(for:)`, `evidenceScope(from:)` | none | The wait row's words for a tool event, a factual line under an answer's tiles, and the part of your data the evidence line names. |
| `chatActions` | none | What the chat can do when asked to, from your app's [actions](ACTIONS.md#from-a-chat). The screen then has a list of them to choose from, and each request is read for an order before the session gets it, for every reader or [in the languages you name](ACTIONS.md#the-list-first-and-words-by-language). |
| `perform(_:)` or `performWithUndo(_:)`, with `undo(_:of:)` | throws | Carries out a proposal the reader confirmed, and takes it back ([Actions and settings](#actions-and-settings)). |
| `deterministicAnswer(for:)`, `answersWithoutModel` | none, false | An answer with no model, such as small talk, whose payload is your own type and whose throw fails the turn, and whether such answers cover your starters. If they do, a device where nothing can serve keeps the starters and the composer under its reason, and closes on your brand's `disclosureSentenceWithoutModel` in place of `disclosureSentence`, where you give one. |
| `turnDeadline` | 45 seconds | How long one turn may run, counted from the question. |
| `rowLimit(for:)`, `maxTurns(for:)` | 40 and 8 on Private Cloud Compute, 12 and 3 on the device | The rows a tool result may show, and the turns a session carries before it rolls over. |

### A domain without rows

A domain whose tools work something out or act names neither associated type (its `Row` is `AskNoRow`
and its `SearchArguments` `AskNoSearchArguments`) and leaves `overview()` and `search(_:context:)` to
their defaults. Its `grounding` decides what becomes of an answer no tool grounded: under `.notRequired`
it is kept, and the line under it says it isn't from the app's data. With no rows to show, it asks for
`.prose` replies. A proposing tool works as it does over rows, and `evidence(for:)` words the line under
an answer a tool grounded, which AskKit's count of rows leaves out when the tool read none. The demo's
assistant does both.

## Searching what is already in Spotlight

An app whose things are in Spotlight already needs no search tool. This is a whole domain, over the books
such an app files:

```swift
/// Ask over the books this app files in Spotlight.
nonisolated struct SpotlightLibrary: AskSpotlightDomain {
    // What they are, and the `domainIdentifier` the app files them under.
    let spotlight = AskSpotlightItems("books the reader owns", kinds: ["book": "com.example.mylibrary.books"])

    let brand = AskBrand(
        title: "Ask My Library",
        appDirectory: "MyLibrary",
        logSubsystem: "com.example.mylibrary",
        help: "Gets answers about your books",
        firstScreenHeadline: "Ask about your books",
        firstScreenSentence: "Find, count and compare what is on your shelves.",
        nothingToAskCopy: "Add a book to start asking.",
        disclosureSentence: "Questions are answered on this device.",
        scopeCaveat: "Ask reads only your library. It can't search the web, and it can be wrong."
    )
}
```

Give it to the engine as in the README (`AskEngine(domain: SpotlightLibrary(), seam: seam)`). The tool,
`search_items`, finds books by the words of their title, author, genre, keywords and description, and by
meaning where no word matches. An answer's tiles show the titles. To [open one](#opening-an-item), its id
is the `uniqueIdentifier` you filed. An app can search Spotlight on iOS, macOS and visionOS alone, so a
target that also builds for tvOS or watchOS wraps the domain in `#if os(iOS) || os(macOS) || os(visionOS)`.

**Say what your items are.** `kinds` gives each kind a singular name in English and the domain its items
are filed under. For items filed with `indexAppEntities(_:)` that is the entity type's name, such as
`"BookEntity"`, and their ids begin with it: `BookEntity/42`. Only these domains are searched.

**File a name with each item.** Apple's `CSSearchableItem` page asks for `title`, `displayName` and
`contentType` at a minimum. An answer shows the title, or the display name where there is none, and an item
with neither is left out.

**Say which dates and ratings they carry.** Ask can search only by what is filed. With
`with: [.releaseDate, .dateAdded, .rating]` the model can also ask for the oldest, for what was added last
month or for the highest rated. Those read `contentCreationDate`, `addedDate` and `rating` on the items'
`CSSearchableItemAttributeSet`. Leave out what you don't file, and the model isn't offered it.

**Say if they are in English for everyone.** Spotlight matches words within one language. The search takes
the reader's own words, which suits things the reader named. For a catalog that is in English whatever
language the reader asks in, add `inEnglish: true`, and the model translates what it looks for.

**Rows and tools of your own** fit in. Name your row type with `typealias Row = Book`, and end
`AskSpotlightItems(…)` with a closure that finds the app's own book: `{ found in await shelf.book(found.id) }`.
Return nil for one that is gone, and no answer shows it. To add tools, write `toolGroups(_:)` and list
`AskSpotlightTool(spotlight, context: context)` first. Anything else the domain fills in, such as
`instructions(…)`, you can write too.

When Spotlight is slow or fails, the model is told that the search didn't work, not that nothing was
found, and the log says why (category `ask`).

**Try it on a Mac or a device first.** An item can be found only once Spotlight has taken it in, and until
then a search finds nothing, with no error. On a Mac that took about two seconds. On a busy iPhone simulator
(iOS 27.3) it took more than a minute, and once an app's items weren't found in seven. Where a simulator
finds nothing, wait and ask again before looking for a mistake in the app.

## The seam, the store and the screen

**The seam.** `AppleModelSeam` owns what the process knows about its models: which tier can serve, the
cooldown after a failure, the quota and the generation gate. Build one for the process, and one
`AskEngine(domain:seam:)` per thread. `privateCloudCompute:` has no default: `.declared` only if your
entitlements file holds the Private Cloud Compute entitlement, `.undeclared` otherwise.

A host that already routes its own model calls can bridge its router to `AskModelSeam` instead, wrapping
each session in `AppleAskSession`, so Ask and its other features share one cooldown and one generation
gate. That gate is the process's one, where the seam's on-device generations wait: run your own through
`AskGenerationGate.run`, which waits there too. A bridge that is an actor runs `withGeneration`'s body off
itself, as `AppleModelSeam` does: the engine's work on each snapshot runs in it, and on the actor it would
hold every other call to the seam. The seam logs a generation it presumes wedged under its
`logSubsystem:`; pass your brand's, so its lines sit with the engine's.

A session of your own, one the bridge doesn't wrap in `AppleAskSession`, starts empty: the engine opens
its first prompt with a recap of the thread, unless the session writes the thread's record into itself
(`seed(_:)`). A session the engine builds to warm a thread ahead of its next question is offered the
record too, and let go if it refuses it.

**The store.** `AskConversationStore` holds the turns, the turn in flight and the draft. Make one for the
life of the app, outside any view: a Mac `NavigationSplitView` rebuilds its detail on every sidebar
change, so a store owned by a view would lose the thread, and a turn in flight with it. Making the store
reads nothing; the screen reads the saved thread as it appears. A store on an engine of your own
(`AskAnswering`) reads a turn that names a tier as a model's: it shows at most two of its answer's
follow-ups, each one line of at most 80 characters, without repeats or what a reply's structure left
after the question, as a chat read back shows them. A turn that names none keeps its follow-ups as
given.

**The screen.** `AskScreen` sets no title of its own: show it in a `NavigationStack` titled with
`store.brand.title`, where its toolbar's New Chat, History (for a domain that keeps its thread) and tier
caption can render. Its options are `accent:`, `spectrum:`, `nothingToAskAction:`, `onAttach:` and
`composerAccessory:`, which takes the photo button's place and leaves `onAttach:` unused. Modifiers are
the only way to replace AskKit's mark and tiles with your views, in any order: `mark(_:)`, `tiles(_:)`,
`evidenceDisclosure(_:)` and `answerFooter(_:)`. A `tiles` builder is handed the rows; the turn and the
rows; or the turn, the rows and an `open` closure, nil where nothing opens. Return an `AskTileGrid`, so
the tiles arrive one at a time. A value a builder captures reaches answers already on screen only through
`buildersDepend(on:)`. `proseLinkLook(_:)` sets how the names an answer's prose links look: `.automatic`,
the default, or `.prose`, in the prose's own color and always underlined, for an accent close to your
prose's color or faint against a ground of your own. `quietTextColor(_:)` sets the color of the quieter
text, such as the line under an answer: AskKit's own gray holds 4.5:1 on white, black and the system's grays, and can fall
under it on a colored ground of yours. visionOS doesn't read it: the ground there is the system's glass, as light as
the room behind it, where the quieter text is the system's primary one and smaller. `firstScreenSentence(_:)` puts a
line of yours under the first screen's headline in place of your brand's sentence, for one that changes while the app
runs, such as what happened since the reader was last here. `askedFrom(_:)` says which page of yours the screen stands
over, for a sheet over a book: each question typed there goes with that scope, as one from `prefill(_:scope:send:)` does.

An empty overview shows the nothing-to-ask screen only when your brand gives `nothingToAskCopy`, with a
button only when you pass `nothingToAskAction:` (an `AskNothingToAskAction`: its label and what it
does). On iPhone Duo's inner display the screen arranges itself around the fold, with nothing to wire.

## Opening an item

An answer names your reader's items in its tiles, in the list behind its evidence line and in its prose.
One modifier opens them from all three:

```swift
NavigationStack {
    AskScreen(store: store)
        .askItemDestination(for: Book.ID.self) { id in
            if let book = library.book(id) { BookPage(book: book) }
        }
}
```

AskKit pushes the page. From a tile it grows out of the tile; from a line of text it is a plain push. Give
no page for an item you no longer have, as the `if let` does, and nothing opens: a chat saved last month
can name a book deleted since. The closure runs several times a trip, at the tap and each time SwiftUI draws
the page, so look the item up by its id, or remember it, and don't read your whole library there.

| You want | Write |
|---|---|
| Tiles of your own | `AskItemLink(id: book.id) { BookCover(book: book) }` in your `AskTileGrid`. It is the button and the zoom, plain unless you pass a `style:` of your own. AskKit's own tiles need nothing. |
| To go back to the thread from code, or to know which item is open | `.askItemDestination(item: $openBook) { id in … }`, with `@State private var openBook: Book.ID?`. Nil closes the page. |
| An item's page that pushes values (`NavigationLink(value:)`) | `.askItemDestination(for: Book.ID.self, path: $path) { id in … }`, with the stack's own path. Without it, the item's page comes straight back on top of the next one. |
| A window or a sheet, as on the Mac | `.askItemOpener(for: Book.ID.self) { id in openWindow(value: id) }` |
| An object of your own that opens items | Conform it to `AskItemRouter`, and set `.environment(\.askItemOpener, AskItemOpenAction(router))`. Keep it in `@State`: a new object redraws every tile in the thread. |

With none of these, tiles open nothing and the prose has no links.

**Pages of your own over the screen.** A page with a large title can hang the app when it's pushed while
the screen's navigation bar is minimized. So the screen keeps its bar open while a page is up, and has to
hear of every one. With `path:` it hears of each page on the path, yours too. Without a path, push yours
with a second modifier, after the one for your items:
`.askItemDestination(item: $chart) { ChartPage(chart: $0) }`. A page you push any other way needs
`.environment(\.askItemIsPushed, chart != nil)` on the screen. The composer's face in a tab bar slot goes by
it too: it leaves as the page comes in, and for a page the screen isn't told of only once that has settled.

**The list behind the evidence line** is ready made:

```swift
AskScreen(store: store)
    .evidenceDisclosure { turn in
        AskEvidenceRows(turn.answer?.matches ?? []) { book in
            AskEvidenceRow(book, detail: book.author, opens: library.has(book.id))
        }
    }
```

It lists every row the turn read, in order. A row is a button, and plain text where `opens` is false. A
detail the title already contains is left out. Put `.appEntityIdentifier(…)` on a row and Siri knows what
"this" is.

## Optional pieces

| Piece | How | Notes |
|---|---|---|
| Names in the prose that open their rows | `askItemDestination` or `askItemOpener`, as [above](#opening-an-item) | In the screen's accent, underlined under Button Shapes, Differentiate Without Color and Increase Contrast (on visionOS in the system's primary color, always underlined). An accent under 4.5:1 on white or on a dark window, or `.proseLinkLook(.prose)` on the screen, draws them in the prose's own color, your foreground style's where you set one, always underlined. An opener for another id type than your rows' opens nothing, and AskKit logs that once per id type. |
| Everything the app can do, from the chat | `AskDomain.chatActions`, an `AskChatActions` over your `AskActionList` | [Chosen from a list](ACTIONS.md#the-list-to-choose-from), which needs no model, or asked for in words, which needs the on-device one and can be [left off, or on in some languages](ACTIONS.md#the-list-first-and-words-by-language) ([From a chat](ACTIONS.md#from-a-chat)). |
| Actions the model proposes | A tool offers an `AskProposal`, and you implement `AskDomain.performWithUndo(_:)` and `undo(_:of:)`, or `perform(_:)` alone ([Actions and settings](#actions-and-settings)) | The payload is your own `Encodable` value, stored as JSON and read with `payload(as:)`; `try AskProposal(…, payload:)` throws only for a value JSON can't hold, such as a NaN or a `Data`. Only the reader's tap on the answer's card reaches it, off the main actor and once AskKit has saved the yes, so it runs at most once per yes, and an undo at most once per Undo. One that throws can be confirmed again, so make a part-way failure safe to rerun. To open a sheet or a page of yours instead, offer a `.handOff`, conform a class to `AskHandOffRouter` and set `askDraftOpener` to `AskDraftOpenAction(router)`, kept in `@State` as an `AskItemRouter` is; a sheet reports what came of it, and `performWithUndo(_:)` is then never called. An `AskDraftRouter` (`func open(_ proposal: AskProposal)`) is one that reports nothing. Put a proposing tool in a `conversationOnly` group. |
| A photo or a scan | `acceptsPhotoAttachments`, `AskScreen(store:onAttach:)` and `store.attachPhoto(_:label:reference:)`, or `AskScreen(store:composerAccessory:)` | The composer has one accessory button: yours (`AskComposerAccessory`), which wins when you pass both, or the photo button. The photo goes to whichever model answers, the on-device one by default; a model that can't see fails the question with `.photosNotSupported`. On iOS and macOS an image pasted into the field attaches too, with no label (VoiceOver calls it "Photo attached") and no reference. |
| A spectrum look | `AskScreen(store:spectrum:)` with `.aurora`, or `AskSpectrum([…])` of your colors | The reveal's caret takes a gradient of the colors; the rest keeps `accent`, the composer's send circle included. Increase Contrast puts the accent back. |
| The Ask tab's glyph | An SF Symbol such as `Image(systemName: "text.bubble.badge.sparkles")`, or a custom symbol through `Image(_:)`, as the tab's `Label` icon | In one color like the bar's other items; AskKit ships none, and the bar swaps in the `.fill` variant itself, a custom symbol's `.fill` sibling included. The demo wears `askkit.bubbles`, a custom symbol in its asset catalog; `Image(systemName:)` finds only SF Symbols. With `.symbolRenderingMode(.palette)` (sparkles first, bubble second) the bar draws the colors as given and doesn't mark the selection, so pass a fixed selected color, resolved for the color scheme: in a tab item's palette, `.tint` and `Color.accentColor` come out system blue, `.primary` black on a dark bar, and a gradient its first color. |
| The tab bar slot (iOS) | `.askComposerSlot(store, isEnabled:)` on the `TabView` that holds Ask, with `.tabBarMinimizeBehavior(.onScrollDown)` | The composer's face rides in the tab view's bottom accessory, beside the minimized tab bar. It does nothing on macOS and visionOS, so a shared host needs no `#if`. |
| The menu bar | `.commands { AskCommands(store: ask.store) }` on the scene, or `AskCommands(isEnabled: ask.store.hasTurns) { … }` when your New Chat does more than start over | New Chat (⇧⌘N), Earlier Chats and Actions (⇧⌘K) in the File menu on the Mac and on iPad, then Send (⌘Return) and Stop (⌘.), for the focused window's composer, and Copy Question, Copy Answer, Edit & Resend and Ask Again, for its newest turn. The ones named without a shortcut have none. Not on visionOS: wrap it in `#if os(iOS) || os(macOS)` in a scene shared with it, as the demo's `App.swift` does. |
| Entry points | `store.prefill(_:scope:send:)` and `store.focusComposer()` | `prefill` puts a question in the composer and the reader in front of it. `AskLink` builds and reads `<scheme>://ask?q=…` links, and a link only ever prefills. `scope` is your id for where the question came from, and `scopeLine(for:)` tells the prompt what it means. |
| The settings card | `AskPrivateCloudCard(store: ask.store)` in your settings | Where answers come from, and why, with no toggle. `AskPrivateCloudCard(store:onRunEval:)` adds a row that runs your evaluation where diagnostics are on: a Debug build, a TestFlight build (the Mac's too) once StoreKit has said so (`AskDiagnostics.isTestFlight`), or wherever you set `AskDiagnostics.enabledByApp`. A build under App Review most likely reads as TestFlight, so pass `showsDiagnostics:` to keep the rows from a reviewer. |
| The tips | `try Tips.configure()` in your `App.init`, after `Tips.hideAllTipsForTesting()` for screenshot and UI-test launches | AskKit never configures TipKit: an app that does gets AskUI's three tips beside its own, at its own `displayFrequency`, and one that doesn't sees none. They teach the menu on a question (its Copy Answer copies a whole answer in one tap, where the answer's prose selects with the system's menu), "Don't Suggest This" on a starter, and deleting one chat. A tip shows only while its surface is on screen and uncovered, the starter's from the reader's second visit to Ask on, and goes once the reader has done what it says or closed it. |
| One answer outside the thread | `AskEngine.answerOnce(_:)`, or [Siri and Shortcuts](#siri-and-shortcuts) for an App Intent | It shares nothing with the thread. `text` can hold Markdown, because AskKit asks the model for names in bold, and a `Text` given a string draws the asterisks; `plainText` is the same words without them. |
| Siri and UI tests | `.appEntityIdentifier(…)` on each tile your `AskTileGrid` draws, and on each `AskEvidenceRow`; `AskAccessibility` | An annotation lets Siri resolve "this" to the item the reader means (`AskDefaultTiles` carries none). Every control has an `ask.*` identifier, so one UI-test recipe drives every host. |

## Siri and Shortcuts

An App Intent that does one thing of your app's runs its [action](ACTIONS.md#from-an-app-intent) in one call, and
the app's windows can undo it. One of yours can also ask a question and show the answer on a card. Both take the
`AskIntents` library, which is a product of its own so that an app with no such intent doesn't link App Intents.

```swift
import AppIntents
import AskCore
import AskIntents
import SwiftUI

struct AskLibraryIntent: LongRunningIntent, CancellableIntent {
    static let title: LocalizedStringResource = "Ask My Library"
    static let description = IntentDescription("Answers a question about the books you own.")
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(
        title: "Question",
        description: "The question in your own words, about your books, their authors or your loans",
        requestValueDialog: "What would you like to know about your books?"
    )
    var question: String

    static var parameterSummary: some ParameterSummary {
        Summary("Ask my library \(\.$question)")
    }

    @Dependency private var engine: AskEngine<LibraryDomain>

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        let answer = try await engine.answerOnce(question, for: self)
        return .result(
            value: answer.plainText,
            dialog: IntentDialog(full: "\(answer.plainText)", supporting: ""),
            view: AskAnswerSnippet(answer) { book in
                AskSnippetRow(book.title, detail: Text(book.author), opens: book.link) {
                    Image(systemName: "book.closed")
                }
            }
        )
    }
}
```

`book.link` is your app's own link to the book, such as an `AskLink`. The engine is the one your screen
uses. Keep it in a property of the README's `LibraryAsk`, and hand it over in your `App`'s `init`, since
the system starts the app with no window to run an intent:

```swift
init() {
    let ask = LibraryAsk()
    _ask = State(initialValue: ask)
    AppDependencyManager.shared.add { ask.engine }
}
```

- **Say what the question can be about.** Shortcuts shows the intent's description and the parameter's, and
  the summary is the sentence its editor shows for the action. A parameter the summary leaves out isn't in
  the editor at all.
- **The answer can take its time.** The system stops an intent after 30 seconds in the background unless
  it goes on reporting progress. `answerOnce(_:for:)` does that, so leave `progress` and
  `performBackgroundTask` alone. `within: .seconds(20)` gives up sooner, and `after: { … }` runs a step of
  yours before the question, such as reading the weather.
- **Let its errors out of `perform()`.** It throws an `AskError`, which Siri and Shortcuts say in the
  reader's language, or a `CancellationError` when it was stopped. AskKit logs which, under your brand's
  `logSubsystem` (category `intent`).
- **The dialog has two texts.** Siri reads `full` where there is no screen, such as on AirPods, and shows
  `supporting` above the card. The card has the answer already, so `supporting` is empty: a dialog of one
  text would show the answer twice.
- **The card** has the answer's words, then up to three of its rows, or fewer where the words or the type
  need the room. The rows are `answer.snippetRows`: its tiles, or the rows its words name where it has
  none. A count or a total is words alone. The system draws the card outside your app, once, so load a
  row's picture before you return. `AskSnippetRow` is a picture, a title, a detail and a link, and a row
  can be any view.
- **To hand the items to a shortcut**, return your entities for `answer.snippetRows` as the value, and a
  shortcut gets the items the card shows, and any more the card had no room for.
- **If your intents live in a package that an extension links too**, give each one an App Shortcut runs
  `static var allowedExecutionTargets: ExecutionTargets { .main }`. Otherwise the system decides which
  process runs it ("Control where intents run", in Apple's "Adopting App Intents to support system
  experiences"). It may ask the extension, which has no `AppShortcutsProvider`, and then tapping an item's
  tile in Shortcuts adds nothing.
- **Say who may ask.** An answer is about the reader's own things, and App Intents' default,
  `.alwaysAllowed`, runs an intent on a locked device: anyone near it could ask Siri and hear one.
  `.requiresAuthentication` has the device unlocked first. When the question is asked on one device and
  answered on another, either one unlocked will do, so where your data can't be read while its device is
  locked, take `.requiresLocalDeviceAuthentication`. Leave the default only for an app whose answers
  anyone may hear.
- **The rest is yours**: the title, the phrases, how much of the answer Siri reads, and asking again for a
  blank question, which `answerOnce(_:for:)` fails at once without asking a model.

The card is on iOS, macOS and visionOS, and `answerOnce(_:for:)` on watchOS too.

## Private Cloud Compute

The tier needs the managed entitlement `com.apple.developer.private-cloud-compute`, which Apple grants to
eligible developers on request ([Accessing Private Cloud Compute](https://developer.apple.com/private-cloud-compute/));
your declaration of it, `AskPrivateCloudCompute.declared`; a network connection; and some of the reader's
daily quota. **It answers only the turns that need it**: the on-device model takes every question it
can, photos included, and Private Cloud Compute takes a question only when the device can't serve, or a
turn the device's window can't hold, handed over once. Without the entitlement, every question goes to
the on-device model.

**A development build never reaches it by default.** Two checks stand in the way, which
ARCHITECTURE.md's [Entitlements](ARCHITECTURE.md#entitlements) and
[The development park](ARCHITECTURE.md#the-development-park) describe in the order they run:
- **The entitlement.** A request from a process without it is a fatal trap, not an error, so the seam
  sends one only when you declared it and the running build doesn't prove it absent. TestFlight and App
  Store builds carry no profile, so your declaration is all there is: declare it only when your
  entitlements file grants it.
- **The development park.** The daily quota belongs to the iCloud account, and every development run
  would spend the developer's own, so `AskDevelopmentPark` keeps development builds off the tier. A
  parked process sends the tier nothing, and its caption says "On device". **TestFlight and App Store
  builds are never parked.**

To measure the tier in a development run, opt in from a build signed with the entitlement:
`ASK_LIVE_PCC=1` in the environment (`yes` and `true` work too), the launch argument `-ASK_LIVE_PCC YES`,
or your own closure passed to `AskDevelopmentPark.setAppOptIn(_:)`. The opt-in lifts the park and
nothing else: a process outside an app's context, such as a command-line tool, still fails every request
at once with `LanguageModelError` −1 (`ModelManagerError 1001`), at
[Private Cloud Compute's context gate](ARCHITECTURE.md#private-cloud-computes-context-gate).

**The daily quota.** Once the reader's quota is spent, the seam holds the tier until the reset.
Questions the device can serve go on as before; a turn that outgrows the device's window fails there
rather than being handed over; and where the on-device model can't serve, a question fails at once with
the quota's line, asking the tier nothing. The banner saying when the quota comes back shows only once a
question has failed on it (`AskConversationStore.showsQuotaBanner`), and stays until the reset or the
chat ends: a host that mounts `AskQuotaBanner` itself reads that, not `status.quotaReached`, which the
settings card's status line reads. Opening the screen warms no session, since a warm session there spends a request: AskKit warms
one once the reader starts a question, by typing it or editing one a link left in the composer. On the
device, which has no quota, the engine also warms as a turn ends and as a chat opens from history.

**Holding every model call.** For a run that must not depend on a model, such as a store-screenshot
capture, pass a closure to `AskInferenceHold.setHeld(_:)`. While it says so, no model is asked anything
([The inference hold](ARCHITECTURE.md#the-inference-hold) says what the seam reads instead),
`AskGenerationGate.run` throws `AskInferenceHold.HeldError` for your own generations, and the screen shows
the intro a reader with a working model sees, in any language and on any simulator.

## What is stored, and where

The engine writes nothing to disk. AskUI's store keeps the thread, through AskCore's `AskThreadStore` and
`AskThreadArchive`; a host that takes AskCore alone keeps it in storage of its own.

With `persistence` at its default, `.thread`, the store keeps these under
`Application Support/<appDirectory>/`, your `AskBrand.appDirectory`. That must be one folder name: not
empty, not `.` or `..`, with no `/`; with any other, the stores read and write nothing and AskKit logs a
fault. An unsandboxed Mac app's Application Support is shared by every app the user runs, so take a name
no other app would, such as your bundle identifier: Delete All Chats deletes every chat file in the
folder, whichever app wrote it.

| Path | Holds |
|---|---|
| `ask-thread.json` | The chat on screen, its newest 50 turns: each question, the prose, the answer with the rows behind it (your `Row` values, encoded), any failure, the model that answered, when it was asked, and the reader's thumbs. A photo is kept as its label and your reference, never its pixels. |
| `ask-thread-undo/` | What takes back a card's change, where it is over 4 KB of your JSON: one `<id>.json` each, named in the chat's turn and removed with the last chat that names it, or once it is used. A lighter one is in the chat's own file. |
| `threads/` | The earlier chats, at most 50, in the same format: `index.json` and one `<id>.json` each. |
| `feedback/` | Feedback attachments, at most 10, only where diagnostics are on and the reader rated an answer. They leave the device only when the reader shares them from the settings card. |
| `ask-thread-unreadable-<id>.json`, `ask-thread-original-<id>.json` | A thread this build couldn't decode, or read only in part, set aside whole until a launch that reads it puts it back. |

A turn is written when it ends, never while it streams. Writes are atomic, off the main actor, excluded
from backup, and under complete file protection except on a Mac, where they keep the system's default
class, readable from the first unlock until restart
([Persistence and history](ARCHITECTURE.md#persistence-and-history) says why, and which builds count).
`persistence: .perLaunch` keeps the thread for the process only. An app that saved chats under `.thread`
and moves to `.perLaunch` leaves those files on the device, where no screen shows or deletes them: call
`AskConversationStore.deleteSavedChats()` at launch. It deletes them all, leaves the chat on screen alone
and returns whether they are gone, which they may not be on a locked device; with none left it does nothing.

**What a turn sends to Private Cloud Compute.** On the device, nothing leaves it. On Private Cloud
Compute a turn sends your instructions, your tools' definitions and AskKit's reply schema; the prompt
(when a session starts fresh, your `promptPrefix`, a recap of the thread's last exchanges and your
`promptLines`; on a follow-up, the titles the last answer named; a scope line for a question asked from
one part of your app; and the question, clamped to 500 characters and fenced); what your tools return;
the grounded retry's request and rows, when the model won't search; and a photo with your label, when
the question has one. AskKit makes no network requests of its own, other than watching whether the
device is online. Tell the reader what leaves the device in
[`AskBrand.disclosureSentence`](../Sources/AskCore/AskBrand.swift).

**The privacy manifest.** `AskCore`'s resource bundle carries a
[`PrivacyInfo.xcprivacy`](../Sources/AskCore/Resources/PrivacyInfo.xcprivacy), so your app's privacy
report includes AskKit's part with nothing more from you. It declares the two required-reason APIs
AskCore calls: user defaults (`CA92.1`), read only for the launch's own arguments (`ASK_LIVE_PCC`), and
the file timestamp (`C617.1`), a chat file's modification date inside your app's container. It declares
no tracking, no tracking domains and no collected data: AskKit sends nothing to its developer or any
third party. `AskUI` calls none of these APIs and carries no manifest.

## Localization

The screen ships in 25 languages, `en ar cs da de es es-MX fr he id it ja ko nb nl pl pt-BR ru sv th tr uk
vi zh-Hans zh-Hant`, from three String Catalogs: AskUI's for the screen, AskCore's for the error lines and
the card that changes one of your settings, and AskActions' for the few lines an action or its undo has
where you gave none.

Your copy is yours to localize: AskKit shows your `AskBrand`'s strings, your starters and what your
domain returns, such as `phrase(for:)` and `basis(for:)`, as you give them. Resolve each from your own
catalog with `String(localized:)`; in a Swift package, `String(localized: "…", bundle: #bundle)`, since
a bare call searches the app's main bundle and returns the key.

AskKit's languages appear only where your app declares them. An app with no catalog of its own supports
only its development language, so AskKit shows that one whatever the reader's. Declare yours with String
Catalogs or `CFBundleLocalizations` in your Info.plist, as the demo does. [TRANSLATION.md](../TRANSLATION.md)
has each locale's rules.
