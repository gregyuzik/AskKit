# Changelog

Every notable change to AskKit is recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

While AskKit is at 0.x, a minor version may break the API. A public enum that grows is
`@nonexhaustive`, so a host's `switch` over it takes `@unknown default`, and a new case in it is an
addition. A new case in one of the closed enums (docs/ADOPTING.md's "Switching over AskKit's enums" lists
both kinds) is a breaking change, allowed in a 0.x minor version, because it stops a host's exhaustive
`switch` compiling.

## [Unreleased]

### Added

- **The first screen's sentence can change while the app runs** (`AskScreen.firstScreenSentence(_:)`): what happened
  since the reader was last here, say, in place of the brand's sentence, which is read once as the store is made. A host
  that sets none shows the brand's, as before.
- **A screen can say what it is asked from** (`AskScreen.askedFrom(_:)`): with Ask in a sheet over a page of the app's,
  each question typed there goes with that page's scope, which `AskDomain.scopeLine(for:)` puts into words, so "who has
  this?" has a "this". It is the screen's and not the store's, so the app's Ask tab asks as before. A scope that
  `prefill(_:scope:send:)` left with the draft goes before it, and starters and chips take none.

## [0.13.0] - 2027-01-01

A chat can offer everything an app can do, once the app lists it: from a list to choose from, from a request that is
the title of a card, with no model and in every language, and, where the app turns it on, from a request in the
reader's own words. One request can ask for up to three changes. A card's change can be undone from the card, for as
long as the chat is kept, a card can open a sheet of the app's own that says what came of it, and a tool can read the
day and the hours a request names. An App Intent can run the same actions, and the app can undo them. The keyboard no
longer covers the end of a chat. A host that writes nothing new compiles unchanged, shows no Undo, and has its
hand-offs say that they were opened, as before.

### Added

- **An App Intent runs one of your actions in one call, and your app can undo it** (`AskIntents`,
  [docs/ACTIONS.md](docs/ACTIONS.md#from-an-app-intent)). `UndoableIntent.run(_:of:onUndo:)` checks, asks first where
  the action says to, does it, and says a refusal in the action's own words. Given several requests it makes one
  change of them. `askUndoesIntents()` on a window's root has the window undo what an intent did, also when the app
  had no window as it ran, and says why where an undo puts nothing back. `AskIntentUndo` is for a window that isn't
  SwiftUI's.
- **A chat can offer everything an app can do** (`AskDomain.chatActions`,
  [docs/ACTIONS.md](docs/ACTIONS.md#from-a-chat)). A domain gives its `AskActionList`, and each request is read on the
  device before the chat's model gets it: a question goes on as before, and "lend Dune to Ana" becomes a card with
  that action on it. AskKit finds the thing by the app's own lookup (`AskNeed.found(by:)`), reads days, times and
  lengths from the reader's words, a day with the year they wrote, asks for what they left out
  (`AskNeed.asking(_:)`), and says so where the chat can't do it (`AskUncoveredAction`) rather than offer what comes
  closest. "Undo that" and "undo everything" are one card that names the last change still standing, or all of this
  chat's (`AskProposal.undoes`), and a yes to it undoes
  them newest first. It needs the on-device model. A domain that gives none runs no extra generation and works as
  before, as do the tools a domain offers cards with.
- **Everything the chat can do, as a list to choose from, with no model**
  ([docs/ACTIONS.md](docs/ACTIONS.md#the-list-to-choose-from)). A domain with `chatActions` has a list of them in the
  chat, searchable and in the app's own sections (`AskActionSection`). Choosing one asks for what it needs with the
  system's controls, starting from what is there now (`AskAction.startingFrom(_:)`), says there what the action
  refuses, and puts the same card on the thread as a request in words. It opens from the bar's Actions button, from a
  chip on the first screen and under an answer that says something can't be done in the chat, and from `AskCommands`
  (⇧⌘K). An action that needs one of the app's things is on it once the app lists them: `AskNeed.found(among:)` lists
  and finds a thing from one closure, and `listed(by:)` goes with a `found(by:)`. A domain with no actions shows
  nothing new.
- **Whose requests are read for an order is the app's to say** (`AskChatActions.readsOrders`,
  [docs/ACTIONS.md](docs/ACTIONS.md#the-list-first-and-words-by-language)): every reader's (`.always`, the default),
  nobody's (`.never`), or those of readers who use one of the languages named (`.in("en", "de", "pt-BR")`). So a chat
  can start with the list to choose from alone, and have words read in each language once they are measured there.
  Where they aren't read, a turn is what it is in a chat with no actions.
- **A request that is the title of a card is that card at once, with no model** (`AskChatActions.readsTitles`, off unless
  you turn it on, [docs/ACTIONS.md](docs/ACTIONS.md#a-request-that-is-a-cards-title)). "Pack Dune" is held against the
  titles your cards have, in the language your app runs in, and only if all of it is one: a word more, a question mark or
  two things of that name, and the model reads it as before. `AskAction.titled(_:)` gives the title people type to an
  action whose card says more, "Lend Dune" for "Lend Dune to Ana". It works with no on-device model and where
  `readsOrders` leaves the reader's language out. What such a card still needs is asked for there too, "For how long?",
  where code can read every answer: anything but a text and a value that can be taken away. `AskPickReport.isByTitle`, and a record's `pick`, say that an order was
  read so.
- **An answer to what the chat asked for needs no model where it is that value and no more**
  ([docs/ACTIONS.md](docs/ACTIONS.md#from-a-chat)): "2 hours" or "for 2 hours" to "For how long?", a number, a day, a
  time, hours, yes or no for a switch, a choice by its title and a thing by its whole title, in all 25 languages. What
  isn't such a value goes to the model as before. If the model can't be reached the chat asks again in place of an error,
  and a card the chat's own model offers after such a question is shown only if its value is one the answer says.
- **A title people type can have a value in it, where each language puts it** (`AskAction.titled(_:)` with two places).
  With "Put %1$@ on hold for %2$@" in the app's catalog, and "%1$@ für %2$@ zurücklegen" in German, "Put Dune on hold for
  two weeks" is that card at once in each language. The value is a length, a day, a time, hours, a number or a choice, and
  only what says that and no more: "about two weeks" is the model's. A switch has two such titles, `titled(on:off:)`, on
  an action and on an `AskSetting`, and an action about no thing one with its value in it, "Switch to %@ mode". In
  Turkish a name takes whichever ending it needs, where the app's text has one.
- **One request can ask for up to three changes** (`AskChatActions.readsSeveral`, off unless you turn it on,
  [docs/ACTIONS.md](docs/ACTIONS.md#several-changes-in-one-request)), where all of it is titles of the app's cards
  (`readsTitles`): "Put Dune on hold and lend Emma", or "Lend Dune, Emma and Persuasion". No model tells them: what joins
  them is what Foundation joins a list with in the reader's language, a comma of any script, and in Japanese と and in
  Korean 와, 과 and 하고 after a name. Anything else in the request leaves it to be read as one order, as before. Where `readsOrders` leaves the
  reader's language out it works for titles that need no model: none of them may ask for a text. The first card says what is still to come, and the
  next comes once the reader has said yes or no to it. Each has its own yes and its own Undo. Something else asked in
  between ends the rest, and the thread says what was left out, as it does for those past the third. A thread drawn over
  `AskEngine` hears of them in `AskTurnEvent.furtherChanges(_:)` (`AskFurtherChanges`) and asks for each with
  `ask(change:before:scope:undoable:)`. New cases: `AskTurnEvent.furtherChanges`, `AskOrigin.furtherChange` and
  `AskPickReport.Outcome.several`.
- **An action and a switch can have a few titles that people type.** `AskAction.titled(_:)` and `titled(on:off:)`, and
  `AskSetting`'s, add one with each call, up to four of a kind, so "Stop watching Dune" and "Remove Dune" are both that
  card at once. Two actions that have one in common are named in `AskActionList.mistakes`. An empty title is none, so one
  can be written for some of an action's choices alone.
- **The app's own "Which one?" has its answers to tap in a new chat**, in a chat that reads titles (`readsTitles`). The
  `followUps` of an answer from `deterministicAnswer(for:)` came up only once a model had answered something.
- **An order is checked beside what the app says it can't do.** Where a domain names some (`AskChatActions.uncovered`),
  each request read as an order for one of its actions is read once more, with that action and those alone to choose
  from, so "put the drill up for sale" is told that it can't be done here in place of a card for whatever came
  closest. A check that fails leaves the order as it was. A question is read once, as before, and an app that names
  nothing it can't do runs no check.
- **What is said like an order and the chat answers itself goes to the chat**
  (`AskUncoveredAction.answeredInChat(_:guide:)`, [docs/ACTIONS.md](docs/ACTIONS.md#from-a-chat)). "Show me everything
  by Le Guin" was a card for the nearest action, a choice, or told that it can't be done. An app names it once in
  `uncovered`, for all that its tools find, count, list and suggest, and the request is then answered as a question is.
  `AskPickReport.Outcome` has a case for it (`answeredInChat`). A chat that names none reads what it did, to the word.
  Where readings differ on whether a request is that or an action, the action is offered only where what was named says
  that it was meant: a thing of that name to change, a title of more than one word to open, or an action that needs no
  thing and has the name in its own title. One that is asked about first (`isConfirmedFirst`) never is.
- **An app can say which of its actions opens one item** (`AskAction.openingOneItem()`, and `AskAnyAction`'s), and not a
  shelf or a kind. "Open Dune" and "go to the page for the Peregrine" are then offered as that where a reading had the
  request for the chat to answer, and "show me my novels" and "everything by Le Guin" are still the chat's. An app that
  doesn't say is read as it was.
- **A thing can be found by what people call it** (`AskThingWords.matches(among:)` for `AskCalledThing`,
  [docs/ACTIONS.md](docs/ACTIONS.md#from-a-chat)): by some words of its title, by who made it, or by how either sounds
  where the reader writes another script, as カインド・オブ・ブルー for *Kind of Blue*. `AskThingWords.telling(in:)` gives the
  words of a text that tell one thing from another, for a finder of the app's own. A list of thousands is made ready to
  be found in by title once, and again when a title in it changes, so a request no longer waits for it. A number in a
  name is that number whole and by its value, however it is written: "Air Max 97" is no Air Max 9, and "Volume 1" is
  Volume 01. Where both Agent 7 and Agent 007 are there, the one written as the reader has it is meant.
- **An order for one of many actions is read twice, and where it isn't clear the reader chooses**
  ([docs/ACTIONS.md](docs/ACTIONS.md#from-a-chat)). With 16 actions or more, in two sections or more, the second reading
  goes by the sections. Where both come to one action it is the card, as before. Where they don't, the chat asks "Did you
  mean one of these?", with up to three actions to tap and a last one for none of them, which the chat then answers. One
  that is tapped leads to its card, or to its form with what was said filled in, and nothing is done by the tap. Each
  says the day, the time or the length that was asked for, as its card's button will: "Hold for 7 days: Dune". A
  question is read once, as before. `AskActionSection` takes a `guide` for the model, `AskExpectation.Card` has a case
  for a card or a choice (`offeredOrAmongChoices`) with a metric of its own (`AskMetric.choice`), and
  `AskPickReport.Outcome` one for an order that isn't clear (`unsure`).
- **The chat asks less often which action was meant, and sooner.** What an action's own check refuses now is no row where
  another can be done, nor is an action that has no use for the thing that was named, and two actions of one title for
  one thing are one row. Where one is left it is the card, and where all are refused the chat says why. A reader who
  asks for what is so already, to take the star off something with none, is told that, with the other action to say yes
  or no to. Where both readings are about one thing, those two are offered with no third looked for. And a day, a time,
  hours or a length that is all there is to know is read with no form of the model's.
- **What kind of request it is is told before any action is looked for**
  ([docs/ACTIONS.md](docs/ACTIONS.md#from-a-chat)). One short form, with none of the app's actions in it, tells an order
  from a question. So "How do I lend a book?" goes to the chat's model more often, where it could be taken for the
  order, and every question gets there sooner. A card comes a little later: 2.5 s in place of 2.2 on the demo's actions.
  An app says what else its actions are asked for by: `AskChatActions.writesDown` where one writes down what readers
  report ("Dune is back"), and `goesAndLooks` where one goes and looks ("see if my copy has come in"). Set the first if
  readers tell your app what they did, since without it most of that is now a question. In the log a question on how to
  do something is `AskPickReport.Outcome.howTo`. A session of your own that fills in forms (`AskSession.fill`), as a
  stand-in for a model does, is asked for this one ahead of each request's others.
- **What only one reading of an order makes something of is offered too**, where a list is long enough to be read twice: an
  order the first reading has for nothing in the list, or that the guardrails refuse beside all of it. So is what else an
  order can be for where nothing in the app has the name in it, with the action it was read as.
- **A value that leaving out takes away is taken away in words only where that was asked for**
  (`AskNeed.optional(_:clearsWhenLeftOut:)`, [docs/ACTIONS.md](docs/ACTIONS.md#from-a-chat)). "Correct what I paid for
  Dune" says no price, and was a card that clears it. An action that says so has the price asked for, "take the price off
  Dune" still clears it, and a card for something else of the thing keeps what is there (`AskAction.startingFrom(_:)`).
  `optional(_:)` is as it was, and so is every form.
- **A text can name a kind of thing** (`AskNeed.line(_:naming:upTo:)`): a person, a shop, a place. In words the model is
  asked for one of those, and gives the name where it gave the sentence.
- **What wasn't said of a value isn't on the card.** The sentence that has the thing's own name in it, "Chloé has Dune
  right now", is no borrower of Dune, and is asked for. And an order that fills a `.choice(…)` or `.choices(…)` whose
  title it doesn't say now runs one short generation more, about a second. Unless that has it too, one the action can do
  without is left off the card, and one it needs is asked for, as in "can I change the theme?". No app has to ask for
  either, and no form on screen changes.
- **The words can have a list of their own** (`AskChatActions(_:inWords:uncovered:readsOrders:)`,
  [docs/ACTIONS.md](docs/ACTIONS.md#words-for-fewer-actions-than-the-list)): an action can be on the list to choose from
  and not be offered for words, or be known to the model by another name there. An action taken from the list, its types
  gone, can be given a name and a guide for that (`AskAnyAction.known(as:guide:whenNothingIsNamed:)`).
- **Several actions can share one name in the pick** (`AskAction.known(as:)`,
  [docs/ACTIONS.md](docs/ACTIONS.md#one-verb-for-several-actions)): "mute" for a service and for a part of one. The
  model chooses the name, and AskKit the action, by the thing that was named or by whether a length or hours were
  said, or it asks which. The id stays what a saved card keeps. `AskActionList.mistakes`, and so the test kit, names two
  that nothing tells apart. One of them can be for when nothing is named (`known(as:whenNothingIsNamed:)`), so "stop
  watching everything" isn't asked which, nor offered with the one for a single thing where two readings differ.
- **The last card draws fewer orders to its own thing.** Where an order is read twice and names nothing, the second
  reading is made without the card: after one for Dune, "no more suggestions" can't be taken for Dune's by both, and
  where they differ the chat asks which was meant. "Lend it too" is about Dune as before, and no order takes longer. An
  order for an action that takes a thing, and names none ("I want to rate a book"), can still get the card's. Nor does
  the card make a question of an order: "I want to write a review of it" is told once more without it, as any question
  right after a card is, which waits as long again for that as it did to be told.
- **An order to turn on what is on already says so**, in place of a card that changes nothing.
- **Which way an order turns a switch is read twice.** Where the two readings differ, the chat asks "On or off?" with
  both to tap, in place of a card for one of them that can be the wrong one. That takes one short generation more, for
  an order that turns something on or off alone.
- **`AskNeed.choices(_:_:title:)`**, several of a list: the seasons a jacket is for. `AskNeedKind` has a case for it,
  `choices`.
- **`AskAction.refusing(_:)`** adds a check of the app's to an action written elsewhere, in the reader's words: a chat's
  setting, whose own `refusal` is written for the model, can say that notifications are off before a form turns a
  reminder on.
- **`AskAction.startingFrom(_:)` can read two choices**, a thing and which of its fields, and a form follows both
  until the reader writes. An empty form is no order to clear what the app couldn't read or the form can't show.
- **`AskAction.suggesting(_:)`**, what a form starts from where nothing is in force, such as hours for a schedule that
  is off. It can be gone on with as it stands. `AskActionList.valuesSuggested(for:)` reads it for a form of a host's
  own.
- **`AskAction.offering(_:from:)`**, what a text is chosen from for the thing chosen: the grades a coin has, where a
  comic has others. The form lists them in place of a field to type in, and `AskActionList.choicesNow(for:)` reads
  them for a form of a host's own. `AskChoice` has a public `init(_:_:)`.
- **`AskNeed.line(_:upTo:)`**, text that goes on one line, such as a name: Return in a form's field for it ends the
  typing, where a `text` of more than 80 characters takes a new line. A value saved by one is read by the other.
  `AskAnyNeed.isOneLine` tells them apart.
- **`AskAnswering.offer(_:about:for:)`** puts a card on the thread that no model offered, as a turn whose
  `AskOrigin` is `.action`. An engine of a host's own has a default for it.
- **An evaluation can check an action's card**: `AskExpectation.values` is what it is to be done with, a record has how
  the request was read (`AskTurnRecord.pick`), and `AskLogSink.pick(_:)` hands a host the same.
  `AskExpectation.reading` says what it should be read as, a question, an order or something the app can't do, with
  `AskMetric.reading` for the rate: "can I sort my books?" taken for an order may show no card and still be wrong.
- **`AskActions`, a library that describes what an app can do, runs it and undoes it**
  ([docs/ACTIONS.md](docs/ACTIONS.md)). An `AskAction` is written once, with what it needs, the check that says why
  it can't be done now, its line and its undo, and a button, an App Intent and a chat's card all run it through an
  `AskActionList`. A change can't be written without its undo, and an undo leaves alone what was changed since
  (`AskRewrite`, `AskUndoOutcome`). It imports neither Foundation Models, SwiftUI nor App Intents, so an app with no
  Ask screen can use it alone.
- **What an action says and refuses can depend on what was asked.** `button:` and `consequence:` write a card's
  button and the line under its summary from the action's input, as `summary:` writes its title. `AskNeed.refusing(_:)`
  puts a check on one value, and `refusal(knowing:)`, on an action or a list, asks "can this one be muted at all?"
  before the rest is chosen.
- **A length of time an action needs**, as a `Duration`: `.length(_:in:)` for any in a range, and `.length(_:oneOf:)`
  for a list. `AskTimeWords.duration(in:now:)` reads one from the reader's words, a half and a quarter with it in every
  language: "for the next hour and a half", "2 1/2 hours", "anderthalb Stunden".
- **`AskActionsTesting`**, for a test target: it runs each of an app's actions, undoes it, and names any that doesn't
  put things back, writes over a later change, is refused before everything it needs is known though it can be done,
  or has no sample. An action that only checks something, or opens a page on the web, has a sample that says it
  changes nothing (`AskActionSample(changingNothing:)`), and is named if it does.
- **An action on a card.** `AskToolContext.offer(_:from:)` offers one, `AskActionList.perform(_:)` and `undo(_:of:)`
  are a domain's `performWithUndo(_:)` and `undo(_:of:)`, and `AskPerformed(_:)` takes what a sheet's action did.
  Both take a request as well as a card, for a card an earlier version of the app saved, and `AskSetting.action`
  is one of the chat's settings as an action, with the card the tool offers, so the app lists it with the rest.
- **Undo on a card.** `AskDomain.performWithUndo(_:)` carries out a proposal and returns an `AskPerformed`, the
  card's line with an undo value of the app's own, and `AskDomain.undo(_:of:)` is handed both back when the
  reader chooses Undo: on any turn, after a relaunch, and in an earlier chat opened again. The app can refuse
  with a line of its own, so an edit made since is left alone, and the card shows it. The intent to undo is
  saved before the app is asked, so it happens at most once. Both have defaults: `performWithUndo(_:)` calls
  `perform(_:)`, whose changes have no Undo.
- **An undo value can weigh 8 MiB** (`AskPerformed.maxUndoBytes`, `AskActionUndo.maxBytes`), so a bulk change
  undoes whole. One over 4,096 bytes is kept in a file beside the chats, under the protection they have and out of
  backups, before the card says that the change was made. AskKit removes it once it is used, and with the last chat
  that has the change. A card whose file has gone says that it can no longer be undone.
- **The undos of a chat are carried out one after another**, since a later change can rest on an earlier one,
  and one the app hasn't returned from in ten seconds holds up the other cards no longer. One still waiting is
  saved as nothing yet: an app that quits, or a chat that leaves the screen, leaves its change done, with its
  Undo.
- **`AskSettingRequest.applyWithUndo(to:)` and `undo(_:in:)`**: a setting a card changed goes back to what it
  was, unless it has been changed since.
- **The system's Undo and Redo** reach a card's change through the window's undo stack: Command-Z, Edit > Undo,
  a shake and the three-finger gestures.
- **`AskConversationStore.undoProposal(_:undoManager:)`, `canUndoProposal(_:)`, `undoableTurns` and
  `undoChanges(_:undoManager:)`**, for a host's own control: one turn's change, or several, newest first.
  `confirmProposal(_:undoManager:)` puts the change on a window's undo stack.
- **`AskProposalOutcome.undoing` and `.undone`, and in AskUI's `AskProposalPhase` `.undoing`, `.undone`,
  `.undoFailed`, `.undoUnknown`, `.redoing` and `.redoFailed`.** Both are open enums. 0.12.0 opens a chat this
  version saved: a change that can be undone reads as done, however much its undo weighs, and an undone one as one it
  can't tell about.

- **A sheet a card opens says what came of it.** `askDraftOpener` takes an `AskHandOffRouter`, whose
  `open(_:reporting:)` is handed an `AskHandOffReport`. A sheet that keeps it says `finished(_:)`, with a line and
  an undo value as `performWithUndo(_:)` returns them, `failed(_:)` or `cancelled()`, and one that closes without
  a word wasn't done. The card shows it, with Undo or an offer to open it again, the saved chat keeps it and the
  model is told. A page returns `.opened`, and the card says so. `AskDraftRouter` is now an `AskHandOffRouter`
  that reports nothing, so a host that conforms to it compiles and behaves as it did.
- **A card whose sheet was open when the app quit** says it can't tell whether it was done, and opens it again.
- **`AskConversationStore.openProposal(_:with:undoManager:)`**, for a host's own control.
- **`AskProposalOutcome.cancelled`, `AskProposalPhase.handingOff`, `.cancelled` and `.handOffUnknown`, and
  `AskAccessibility.proposalOpenAgain`.** 0.12.0 opens a chat this version saved: what a sheet finished reads as
  done, and one closed or still open as one it can't tell about.

- **`AskTimeWords` reads the day, the hours and the length a request names**, in AskKit's 25 languages: "next
  Saturday", "10 pm to 7 am", "22 bis 7 Uhr", "夜10時から朝7時", "half an hour". It is for a tool's argument: the
  on-device model copies the reader's words well and turns them into numbers badly, so the tool takes the words.
  `AskReading` keeps what wasn't said apart from what can't be told, with every reading of the latter, so "at 9"
  is 9:00 and 21:00 and the caller asks. The calendar and the time it is now are passed in.
  "Not before 9" is after 9, and "don't call before 9", whose "not" could be either's, can't be told. A date with
  its month is read as Apple's formatters write it, in words and in numbers, and with a year also where the day comes
  after the month in a language that has it first ("mayo 12, 2027").
  A length can be a whole one ("einen ganzen Tag", "一整天"), the next one with a number or none ("for the next hour",
  "pendant les 8 prochaines heures", "خلال الأربع ساعات القادمة"), a small one ("na godzinkę", "una horita") or have its
  "for" written onto it ("bir saatliğine", "לשעה"). How often is none ("1日3回"), nor is "for next week", a date.
  `AskNamedDay`, `AskPartOfDay`, `AskClockTime` and `AskNamedHours` are what it answers with.

### Changed

- **The line over a card that opens something reads "Choose “Add” to open this in the app. Nothing changes just
  by opening it."** It said that the card opens a form, and not every one does. The model is told so too.

### Fixed

- **The end of the thread comes up with the keyboard.** A reader at the end of a chat who tapped the field had the
  last answer under the keyboard, half of it or more on an iPad on its side, with no way to see what they were asking
  about but to scroll. It stays as far over the composer as it was now, on the keyboard's own animation, and goes back
  down with it. A reader who had scrolled up stays where they are.
- **Opening a saved chat no longer logs "onScrollGeometryChange tried to update multiple times per frame"**, at
  launch or from the list of chats. AskKit scrolled to the chat's end once for every height its rows were measured at,
  and now leaves the scroll view to keep its end by itself.
- **A keyboard that goes as a sheet over Ask is updated no longer starts the sheet over.** In an app with tabs and
  the composer's slot, going on from a form that was typed in, or from a search of the things, put the card on the
  chat and left the list of actions over it, back at its top.
- **The list of actions closes once its card is on the chat, though SwiftUI builds its sheet again on the way.** On
  iPad, with the keyboard minimized to its bar, a form that was typed in last left the list over the card, back at its
  top.
- **What came of a card is brought into view.** At the accessibility text sizes the reason an Undo was refused
  could sit behind the composer until the reader scrolled.
- **docs/ADOPTING.md's `perform(_:)` returned `String`, which Swift doesn't take for the requirement's
  `String?`**: a host that copied it had every confirmed card fail with "That didn't work". Check that yours
  returns `String?`.
- **The list of actions, the list of chats and every alert of AskKit's open whatever else is coming up.** Asked for
  while a popover or a sheet of the app's was on its way in, one didn't open, and no later tap opened it until the app
  was started again. It waits for that now, and opens in its place on the same tap.
- **The first three-finger swipe undoes a card's change.** It did nothing where no field had had the keyboard yet: iOS
  only set up its undo gesture, and the second swipe undid. The view that hears a shake for the chat has that done
  ahead now, for anything the window can undo and not only the chat's changes. On an iPad a first swipe can still miss.
- **A shake of an iPhone asks whether to undo a card's change**, as docs/ADOPTING.md said it did, and to redo one that
  was undone. It did nothing. In a text field it is still about what was typed there.
- **A model that becomes available is heard of whenever it does.** A change that came just as AskKit read the last one
  could be missed, and Ask went on saying that the model was still downloading.
- **An answer or a question no longer loses its last line to "…" with room below it.** A turn offered a hair
  less height than its words need, as in a narrow pane, gave up a whole line.
- **On the Mac a card's main button can be read in a window that isn't active.** The system draws the button gray
  there, and words that are black on a light accent stayed black, on dark gray in dark mode. They take the system's
  label color there now, whatever the accent, and so do those of the first screen's button.
- **The thread reaches its end as a card lands.** In a frame that came late the glide there could step twice; SwiftUI
  dropped the second step, logged "onChange(of: Date) action tried to update multiple times per frame", and put the
  thread back, which ended the glide short of the new card. It takes one step for each frame now, and the same warning
  about an answer's words (`Array<AskRevealChunk>`) is gone too.
- **And as the rest of an answer lands before the thread has set off.** On a busy phone the follow-ups, or a host's
  card, could come between an answer's tiles and the first frame of the thread's way down to them. The scroll view had
  then taken the thread to its end by itself, the first step took it back up, and it rested there with the last of the
  answer under the composer and the tab bar. The thread goes on from where it is now.
- **On Vision Pro a card's second button can be read.** Not Now and Undo were white on white, and so were Show
  Options and the button that opens a card's sheet again; Try Again was filled with a tint the host set. They have
  the system's own look there now. iPhone, iPad and Mac are as they were.
- **And so can its main button on a light accent.** White on a yellow is black now, and black on any accent white falls
  short on, the system blue included, as on the other platforms.
- **In an Arabic or a Hebrew app a card reads as the question over it does.** A title that opens on a Latin name and
  goes on in the app's language read left to right on the card, and right to left in the bubble. So do the lines of
  the list of actions and of its forms.
- **A form in the list of actions shows the whole of its title on iPhone and iPad**, on as many lines as it takes: the
  bar cut a long one, in German or at a large text size. Its Continue is dim while it can't be used, in an app that
  sets a text color at its root too, and a number to step to opens on none in place of the lowest.
- **On Vision Pro a button lights once as the reader looks at it.** The suggested questions, the composer's
  buttons, the evidence line and AskKit's other plain buttons lit twice, once in their own shape and once
  4 points outside it, so they shone too bright.
- **A process that runs thousands of generations no longer crashes on the closure `AskInferenceHold.setHeld(_:)`
  or `AskDevelopmentPark.setAppOptIn(_:)` took.** Swift wrapped it once more at each read
  (swiftlang/swift#54724), until calling it overflowed the stack: past 5,000 reads on a secondary thread. A
  question reads each ten times or so, so a batch or a long test run could meet it, and hardly a chat.
- **The quieter text on visionOS can be read over a lit room.** The second lines in the list of actions were 3.3:1 on
  its glass. They, and the quieter text of every other screen, are now as clear as the titles over them, and smaller.

## [0.12.0] - 2026-12-26

A name is bold as it is written, and the screen hears by itself that a model has finished downloading.
VoiceOver follows what changes on the Ask screen, links in an answer can be read whatever the app's accent, and
iPad's menu bar has Ask's commands. Menu icons and AskKit's quieter text are easier to read in dark mode and in
an app that sets text colors of its own. What a reader does to a card is kept, as a chat opens and during the
next question, and a Siri question leaves the open chat its cards. An evaluation no longer counts an answer it
couldn't judge as right. A host that wrote a session or an engine of its own has one method to change, and one
that names `AskQuestionKind.showNoTiles` or a piece of the screen has that to change (all below); any other
updates with no change to its code.

### Added

- **`AskEvaluations`: what a run couldn't judge.** `AskTurnRecord.isUnjudged` is true for an answer with no
  fault found and a check that couldn't be made, and `AskEvaluationReport.Tally.unjudged` counts them.
- **`AskTurnRecord.tierChoice`: the engine's line on the tier it chose**, which was one of the lines in `log`.
- **`AskError.couldNotReadData`: a tool can say that the app's own data couldn't be read.** Throw it from a
  tool, from `search(_:context:)` or from `deterministicAnswer(for:)`, and the question fails with Try Again
  under it. A tool that says it found nothing instead has the model tell the reader that they own nothing.
  `AskError` is an open enum, so a `switch` over it that ends in `@unknown default` still compiles.
- **`AskDomain.couldNotReadDataLine`: the app's own line under such a question**, such as "Couldn't read your
  library just now. Please try again." With none, the default, the line is "Couldn't answer that just now.
  Please try again."
- **`AskScreen.quietTextColor(_:)`: the color of the screen's quieter text**, for a screen on a colored
  ground. AskKit's gray is measured on white, black and the system's grays, and on a pink like #F2A6A6 it is
  3.5:1. With no color the text is that gray, as before.
- **`AskConversationStore.deleteSavedChats()`: delete the chats an earlier version of the app saved.** For an
  app whose domain moved from `AskPersistence.thread` to `.perLaunch`: the chats saved before stayed on the
  device with no screen to show or delete them. It says whether every one is gone. On a domain that keeps its
  chats it deletes nothing, since Delete All Chats is the reader's there.
- **`AskCommands` on iPad**: New Chat, Send, Stop and the newest turn's Copy Question, Copy Answer, Edit &
  Resend and Ask Again are in the File menu of iPad's menu bar, as they are on the Mac. A host that wrapped its
  `.commands` in `#if os(macOS)` widens it to `#if os(iOS) || os(macOS)`.
- **Earlier Chats in the menu bar**, under New Chat: it opens the focused window's list. It is disabled in an
  app that keeps no chats, and while the list is on screen beside iPhone Duo's fold.
- **`AskEvaluations`: a question you ask in the app and in a test is written once.** `AskSample(_:)` makes a
  sample of an `AskScenario`, the question `AskEval` asks in the app, with its `id`, its `scope` and what it
  expects, and `AskExpectation(_:)` makes the expectation alone. The same checks judge both, so an answer that is
  wrong in the app is wrong in the test. Add what only the test knows:
  `AskSample(scenario) { $0.names = ["The Dispossessed"] }`.
- **`AskExpectation.grounding`, `AskExpectation.onlyIfRead` and `AskExpectation.Card.anyOffered`**: whether
  something grounds the answer, titles it may name only where it read them, and a card, whichever it is. A
  scenario could ask for each of these already. The first two have metrics, `AskMetric.grounding` and
  `AskMetric.onlyIfRead`. An expectation that sets none of them is checked as before, and a call to
  `AskExpectation`'s initializer compiles as it is.
- **`AskThreadEntry.id`: a saved turn's own id**, the one its `AskTurn` has. Code of your own that decodes
  `[AskThreadEntry<Row>]`, such as a widget's, can tell one turn from another by it. A turn saved by an earlier
  version has none in its file and gets the same one at every read. Files written now still open in an app built
  with an earlier AskKit, and the other way round.

### Changed

- **A session of your own has one `stream` to write (breaking).** `AskSession` had four, each with a default
  that dropped what the next one carried. `stream(_:)` is the one the engine calls, and the only one now. In
  a type that conforms to `AskSession`, replace `stream(prompt:temperature:reasoningLevel:includeSchemaInPrompt:)`,
  or the form with `images` or `shape`, with `stream(_ request: AskGenerationRequest)`, and read
  `request.prompt`, `request.temperature` and the rest from it. A session that takes no photo now fails one
  itself, with `AskError.photosNotSupported` where `request.images` isn't empty, which the default did for
  it. `AppleAskSession`'s other three forms are gone too: call `stream(AskGenerationRequest(prompt:temperature:includeSchemaInPrompt:))`.
- **An engine of your own has one `ask` to write (breaking).** In a type that conforms to `AskAnswering`, replace
  `ask(_:mode:)` and `ask(_:mode:images:)` with `ask(_:mode:images:scope:)`, the one the store calls. An engine
  that reads no photos fails a question that has one with `AskError.photosNotSupported`, and one that reads no
  scopes ignores `scope`. `AskEngine` keeps its shorter forms, so a host that asks AskKit's own engine changes
  nothing.
- **An answer an evaluation couldn't judge is neither right nor wrong.** A `tools` expectation can ask a model
  to compare an argument (`.naturalLanguage`), and where that model failed the check counted as passed. Now
  `AskTurnRecord.isRight` is false for such an answer, its metric is ignored, so no rate counts it, and the
  report says "not judged" and gives the reason under its table. A check of your own that throws still fails
  the answer.
- **A run's records are for you alone to read.** They hold whole prompts and what your tools returned, so
  `AskEvaluations` makes their folder and files readable by their owner only. A folder that is there already
  keeps its permissions.
- **A link in an answer is underlined wherever color alone wouldn't do.** Where the app's accent is under 4.5:1
  on the screen's ground, as the system blue is on white, a name that opens its row is drawn in the answer's own
  color and underlined. An accent that passes keeps its color, and is underlined under Button Shapes,
  Differentiate Without Color and Increase Contrast.
- **A row behind the evidence line is never cut.** Its detail goes under its title where one line doesn't hold
  both, at every text size, and a long title wraps.
- **Menu items and buttons share one style of capitals in English**: Copy Question, Copy Answer, Ask Again,
  Don't Suggest This, Earlier Chats, Current Chat, Show Options, Not Now and Jump to Latest. A UI test that
  finds one by its old English label no longer does; find it by its identifier (`AskAccessibility`).
- **A `.partial` event can hold a `**` that nothing closes yet.** A bold name comes with its opening mark
  from its first letter, where the mark and the name used to come together once the name was finished. AskUI
  draws it bold as it is written. If your app draws partials itself, close an open `**` at the end of its
  line, or draw the text from `.answer` alone.
- **Typing a question builds the question bar and nothing around it.** Each letter also built the first screen
  or the chat's scroll view again.
- **The pieces `AskScreen` is built from are internal now (breaking).** An app customizes the screen with its
  builders and modifiers, and public, each piece kept the screen from changing. An app that names none of these
  changes nothing. Gone from the public API, with what to use instead:
  - the views `AskComposer`, `AskChipRow`, `AskFirstScreen`, `AskNewChatButton`, `AskHistoryButton`,
    `AskJumpToLatestPill` and `AskTierCaption`, and the modifiers `askTierCaption(_:)` and
    `askReadingColumn()`: use `AskScreen`, or for the last `frame(maxWidth: AskLayout.readingWidth)`. For New
    Chat of your own, a button that calls `startOver()` and is enabled while `hasTurns`; for the chats, a list
    of `history` and `currentSummary`; for the tier's name in a bar, `status.nextTier` in your own words.
  - `AskLayout.starterBank` and `AskLayout.tileColumns(for:tallestAspect:spacing:)`: `AskTileGrid` lays
    pictures out in those columns unless you give it columns of your own.
  - `AskAnnouncement`, `AskStage` and `AskPendingPhoto`: AskKit tells VoiceOver how a turn ended. For a card
    your own control confirms, speak `proposalAnnouncement`.
  - of `AskConversationStore`: `threadGeneration`, `lastTerminalTurn`, `overview`, `declinedStarters`,
    `hasRestored`, `composerFocusRequest`, `pendingPhoto`, `removePhoto()`, `decline(_:)`, `retry(_:)`,
    `askAgain(_:)`, `rerollPick(_:)`, `offersHistory`, `stage`, `unavailability`, `captionTier`, `followUps`,
    `offersAnotherPick` and `offersFeedback`. Read `status` for `unavailability` and the tier,
    `availableStarters` for what `declinedStarters` left out, and your domain for `overview()`. To ask a turn's
    question again, call `ask(_:origin:)` with it.
- **`AskQuestionKind.showNoTiles` is `AskQuestionKind.numberOrYesNo` (breaking).** The set is the same: a count,
  a total and a yes-or-no. The old name said what it no longer decides, since a yes-or-no can show tiles.
- **A tile with a button style of your own (`AskItemLink(id:style:)`) keeps its type in a grid.** The whole link
  was an `AnyView`. It looks, presses and reads to VoiceOver as it did.
- **`AskTurn.id` is kept when a turn is read back.** It was new at every read, so a chat opened again, or read at
  the next launch, had other ids than before. Where your app keeps something by a turn's id, it now finds the same
  turn again. A turn saved with no date, by a version before 0.1.0, still gets a new id at each read. Two `AskTurn`s
  with one id no longer always compare equal: a turn read back lacks its photo's pixels and its origin, and `==`
  compares those too.

### Fixed

- **Translations agree with each other and with Apple's terms.** On a Mac, the line that Private Cloud Compute
  isn't available says "this Mac" in every language, and wording is corrected in 21 of them.
- **A number is found in an answer whichever space parts its thousands.** "12 000" typed with an ordinary space
  never matched an answer that wrote it with a no-break one, as French and other languages do.
- **`ASK_EVAL_ONLY` takes a question with a comma in it**, and setting `AskEvaluationRun.runs` under 1 asks
  once, as making a run with such a count did already.
- **A report names the records it couldn't read**, a file or the whole folder, where it left them out and gave
  its totals as if they had never been there.
- **An evaluation of a sample with a `locale` opens every request for that locale**, the follow-ups' own
  request included, and a turn that starts over no longer counts the rows it read before.
- **docs/ADOPTING.md says who may ask an App Intent.** App Intents' default runs one on a locked device, so an
  intent that answers about the reader's own things sets `authenticationPolicy`. It also says that a first
  answer has to call a tool on Private Cloud Compute too: only the limit of three calls is the device's alone.
- **README.md's sample conversion keeps the digits it is given.** 1234.567 km came to "1.23457e+06 m".
- **A question from Siri or Shortcuts no longer costs the chat its cards.** In an app whose domain sets
  `answersAfterFirstCalls` and keeps its proposing tools in a `conversationOnly` group, an `answerOnce(_:)` on
  the screen's engine left the open chat answering a request for a change in words, with no card to confirm,
  until its next new session.
- **What became of a card is kept when it lands during the next question.** Confirm a card and ask something at
  once, and the model went on being told that the change wasn't confirmed, or that nobody knew whether it had
  worked, for as long as the chat remembered the card.
- **The question bar in a tab bar slot leaves as an item's page comes in**, where it stood over the page for
  about half a second after the page was up. A push swiped back before the page has settled brings it back.
  It goes with every page AskKit pushes (`askItemDestination`), and with one of the app's own that sets
  `askItemIsPushed`. For any other page it still leaves once the page is up.
- **Menu icons follow dark mode in an app that sets more than one text color at its root.** Under
  `foregroundStyle(_:_:)`, or its form with three, the icons in the menus of a suggestion, a question and an
  earlier chat could be black on a dark menu. They now match the menu's words, as they did in an app that
  sets one color or none.
- **In the Chats sheet, an earlier chat's title and date are in the text's colors, not the accent.** In dark
  mode the date was half of the accent, 2.07:1 on its row with the system blue. It is now 4.72:1.
- **The quota banner and the one for a chat that couldn't be read take an app's second text color in dark
  mode**, not half of its first, where the app sets both.
- **Quieter text holds 4.5:1 in light mode in three more places**: the date of the open chat beside iPhone
  Duo's fold, on its wash of the accent; the line under "No earlier chats"; and the detail of an
  `AskSnippetRow` on a Siri or Shortcuts card, which was 3.44:1 on white.
- **A yes, a no or a thumb given to a saved answer as the app opens is kept.** Until the engine had taken the
  chat's last turns, what the reader did to a card on screen wasn't saved, and the next launch asked again.
- **The first question of a launch is warmed for while a slow `overview` is still out.** The model's session was
  warmed once the overview had been read, so in an app whose overview takes a while, a reader who typed at once
  got no warm.
- **An earlier chat deleted just after New Chat ends it stays deleted, and tapped, it opens.** Where the chat
  had been opened while the device couldn't write to its storage, its row in the list named a chat that isn't
  on disk until the list was read again: deleted, the chat came back, and tapped, it looked gone.
- **New Chat after a chat that couldn't be read no longer leaves the new one unsaved** when that chat's file had
  already gone.
- **A tile or a card tapped twice before its page comes in opens one page.** The second tap pushed the item
  again (`askItemDestination(for:path:destination:)`), or opened the app's editor again.
- **The button on the question bar in a tab bar slot runs the action the app passed last.** It ran the one from
  before, where the action changed and its symbol didn't.
- **On visionOS, Return while an input method is composing goes to the input method**, as on iPhone, iPad and
  the Mac. Typing Japanese, Chinese or Korean on a hardware keyboard, it could send the text unconverted.
- **A photo pasted into the question that can't be read says so**, where the paste did nothing. A pasted photo
  is also read with its long side at 4,096 pixels at most, so a small file with huge dimensions can't take the
  device's memory.
- **An answer's text no longer waits for the clock when the clock is set back.** Text that had just come in
  stayed invisible until the clock caught up.
- **Dates such as "Yesterday" change at the start of the day** where daylight saving begins at midnight and the
  day starts at one.
- **An item's detail shows when its title only holds it inside another word**: "Martin Eden" no longer hides
  "Art".
- **`askDrawsAtRest` draws a picture that lands late at full strength**, as it does everything else, where a UI
  test could catch it fading in.
- **VoiceOver's focus goes on when the control it was on goes.** Jump to Latest takes it to what the newest
  turn has to read, Don't Suggest This to the chip beside the one it took, and Remove photo to the question's
  field. New Chat where Ask can't serve takes it to the reason, not to a disabled field.
- **VoiceOver hears what only the screen said**: that an answer is a card waiting for a yes, where it heard
  "Answer ready"; that a saved chat couldn't be opened; that a photo has been attached; and that a question or
  an answer has been copied. Where the caption naming what answers is an item of its own in the bar, it says
  what it names: "Answering: On device".
- **A card's confirm button keeps its name for VoiceOver while the app works**, where it had none until the action
  was over.
- **A card whose outcome isn't known says so**: "Can't tell whether this was done", where it stood with no
  buttons and no line after the app quit in the middle of the action.
- **A question, a chat's title and a Siri or Shortcuts card read right to left in an Arabic or Hebrew app**
  when their first word is a Latin name, as the answer already did.
- **The thumbs under an answer take `quietTextColor(_:)`**, as the line beside them does.
- **A date in the list of chats starts with a capital** where it stands alone: "Yesterday".
- **The mark between an evidence row's title and its detail is the language's own**, a full-width dot in
  Japanese.
- **A name the model is still writing is bold from its first letter**, and the line it is on no longer moves
  when the closing mark arrives. An answer you stopped, or one the deadline cut, keeps the name bold when the
  chat is opened again.
- **"Apple Intelligence is still downloading" goes away by itself when the download ends.** The screen heard of
  it only after a question, and the composer was off for the same reason.
- **Private Cloud Compute's "available" is no longer believed for as long as the app runs.** It is read again
  once the answer is a minute old, as a passing fault is, and when the model says it has changed.
- **A title matches in Turkish and Azerbaijani whichever way the model wrote its I.** An English title in
  capitals, INCEPTION for "Inception", showed no tile and no link there.
- **Spotlight's total counts only what your `row:` closure still returns**, so a deleted item is neither
  counted nor offered. An app with one kind of thing is no longer searched for that kind's name.
- **An Ask link's question and a suggested question can't hide text from the reader.** Characters that draw
  nothing go, and a long run of blanks becomes one space. Hangul and Khmer words are untouched.
- **A thumb on an answer its session rolled back saves no feedback attachment**, where it saved one that ended
  at the answer before: a card, or an answer AskKit stopped because the model had lost its place.
- **An older question isn't dropped when AskKit asks again after stopping an answer.** What the new session
  has no room for is summarized, and the chat says so.
- **A draft gets its warm session when it begins while another is being made**, where only Private Cloud
  Compute can serve.
- **A question asked while your app holds inference (`AskInferenceHold`) fails the same way in a chat already
  under way as in a new one**, as `AskError.couldNotAnswer`.
- **The size limit on a saved chat holds for a file that is a symbolic link**: the size of what it points at is
  what counts.
- **The two follow-up questions AskKit asks for on their own quote the question and the answer as data**, in
  the fences every other prompt uses. When that request fails, the log says so.
- **New Chat as a chat's first answer lands starts a new chat.** Tapped in the moment the answer was being filed,
  it cleared the screen, and the next question still went on with the old conversation.

## [0.11.0] - 2026-12-21

AskKit now needs 27.3 on every platform, and on the watch what a tool throws reads as it does everywhere
else. No API changes: a host already on 27.3 updates with no change to its code.

### Changed

- **AskKit's deployment target is 27.3 on every platform**, where it was 27.2. A host target or package
  that deploys under 27.3 no longer builds against it: raise its deployment target to 27.3, or hold
  AskKit at 0.10 with `.upToNextMinor(from: "0.10.1")`. Building takes Xcode 27.3 or later.

### Added

- **Each metric of `AskMetric` has a description**, which says what it measures.

### Fixed

- **On the watch, what a tool throws reads as it does everywhere else.** `AskTriage` left the session's
  `ToolCallError` out of the watch's build, so an `AskError` or a cancellation thrown by a tool read there as
  a model fault, and its tag didn't say what the tool threw.

## [0.10.1] - 2026-12-14

The end of a chat stays in view when a tap opens the minimized tab bar, and when the composer closes
with a hardware keyboard connected.

### Fixed

- **Tapping the minimized tab bar takes the end of the chat up with it.** With the composer in the tab bar's
  slot, the bar opened over the last 56 pt of a chat left at its end. The chat now moves up as the bar opens,
  and one you have scrolled up stays where it is.
- **Closing the composer with a hardware keyboard connected leaves the chat where it was.** With the composer
  in the tab bar's slot, opening and closing it at the end of a chat left the last 56 pt under the composer,
  and moved a chat scrolled up less than that from its end.

## [0.10.0] - 2026-12-14

Ask reaches more of an app: what it already has in Spotlight, with no search tool to write
(`AskSpotlightDomain`), its settings, changed on a card (`AskSettingTool`), and Siri and Shortcuts
(`AskIntents`). `AskEvaluations` puts your own questions to the model from your tests and scores the answers.
A card is now the whole answer, AskKit can open an item's page itself (`askItemDestination`), and the first
screen, the composer and the chat move as one piece, with the keyboard and as an answer comes in. The API
check counts one break: `AskAnswer.tiles(named:…)` takes the question's kind, and a call without it still
compiles.

### Added

- **`AskEvaluations`: ask the model your own questions from your tests, and score the answers.** A new
  product, for a test target only, on Apple's Evaluations framework. An `AskEvaluation` puts each
  `AskSample`, a question on its own, a chat's first or a follow-up, through your domain and the real
  engine, and holds the answer to an `AskExpectation`: what it names and says, what it must never say,
  its tiles, its card, its tool calls and its language, with checks of your own beside them.
  `AskEvaluationReport` lines up runs under different labels, question by question. A turn that threw, an
  answer your app gave without the model and a question no model could serve are each counted apart, and
  never as right. [docs/EVALUATING.md](docs/EVALUATING.md) starts with the smallest example.
- **`AskAnswer.plainText`: an answer's words without their Markdown.** AskKit asks the model for names in
  bold, so `text` can hold `**Kind of Blue**`, and a `Text` given that string, as on a Siri card, draws the
  asterisks. `plainText` reads the Markdown as AskUI does, bold against Chinese and Japanese punctuation
  included, and keeps line breaks. Use it for an App Intent's dialog and card.
- **`AskDomain.answersAfterFirstCalls`: an on-device answer that reads in one step.** The on-device model
  often calls a tool again after a read that already answered the question, which takes longer and adds
  rows that don't belong to the answer. Return true when each of your tools returns all an answer needs.
  It is false by default, and changes nothing on Private Cloud Compute. A seam of your own finds what to do
  in `AskGenerationRequest.toolsAfterFirstCalls`.
- **`AskToolContext.readsForChange()`: the card after the search.** Asked to lend or retire something, the
  model looks it up first. Under `answersAfterFirstCalls`, call this from the tool that looked it up, once
  it has found it, and the model's next step has to propose the change. Without it, such a request ends at
  the search. Give that tool an argument in which the model says "question", "add" or "change".
- **A tool can ask the model.** A domain's tool can run a generation of its own through
  `AskGenerationGate.run` while its on-device turn is answering, as Apple's Foundation Models skill shows.
  It used to wait for the turn that was waiting for it, until the turn ran out of time. The app's other
  generations still wait for the turn.
- **`AskToolContext.offer(_:)`: a tool offers a card in one call.** A proposing tool gives it a closure that
  makes the `AskProposal`. It records the card and returns the text for the model: the proposal's receipt,
  or why there is no card (the answer already holds another, or this one couldn't be made). Each way out is
  logged, with none of the card's words. `AskCollector.record(proposal:)` and the receipts still work on
  their own.
- **`AskAnswering.noteOutcome(_:of:)`: an engine hears what became of a card.** The store calls it as the
  reader says yes and once the outcome is known, so `AskEngine` tells the model the truth about it later. It
  does nothing by default, for an engine of your own. A session of your own that takes a seed
  (`AskSession.seed(_:)`) reads it in the output of the tool that offered the card
  (`AskExchange.toolEntries`), on an older exchange too, and in the exchange's reply.
- **`AskGenerationRequest.endsAtCard`**, for a session of your own: end the request at the step that puts a
  card up. One that goes on is let go of at its first words.
- **`AskSettingTool`: Ask can turn your app's settings on or off.** Describe each setting Ask may change as
  an `AskSetting`, once. The tool, `change_setting`, offers a change on a card, and only to a setting in
  your list. In `perform(_:)`, `AskSettingRequest.apply(to:)` makes the change the reader confirmed. The
  card's words come in AskKit's 25 languages. A setting's `isOn`, `refusal` and `proposal(on:)` are public,
  so your tests can check each one in your list. A payload an app saved as
  `{"kind":"setting","setting":"…","on":true}` reads as an `AskSettingRequest`.
- **AskKit opens an item's page itself: `askItemDestination`.** One modifier on the screen pushes your page
  for a tile, a row behind the evidence line or a name in the prose. From a tile the page grows out of the
  tile. An item your app no longer has opens nothing. The screen keeps its navigation bar open while the
  page is up, so a host no longer has to remember `askItemIsPushed` for it: a page with a large title can
  hang the app when it's pushed while the bar is minimized. AskKit keeps track of the open item, or you do
  (`item:`), or your stack's path does (`path:`), and then your own pages on that path are covered too. For
  a window or a sheet, `askItemOpener(for:perform:)` hands the id to a closure. A router of your own and
  `askItemIsPushed` work as before.
- **`AskItemLink`: a tile that opens its item.** It is the button and the zoom in one, for tiles of your
  own, in a plain button style or the `style:` you give it. AskKit's own tiles use it.
- **`AskEvidenceRows` and `AskEvidenceRow`: the list behind the evidence line**, ready made for
  `evidenceDisclosure(_:)`. Every row the turn read, in order, each a button where the item can still be
  opened and plain text where it can't. The list's identifier is `AskAccessibility.evidenceRows`.
- **Ask over what your app already has in Spotlight, with no search tool to write.** An `AskSpotlightDomain`
  needs a brand and one description of your items, an `AskSpotlightItems`: what they are, the domain each
  kind is filed under, and which dates and ratings they carry. The tool, `search_items`
  (`AskSpotlightTool`), looks by words first and by meaning where no word matches, and is offered dates and
  an order only where your items have them. Answers show `AskSpotlightRow`s, or rows of your own from one
  closure. Say `inEnglish: true` where the items are in English for every reader. iOS, macOS and visionOS.
  [docs/ADOPTING.md](docs/ADOPTING.md#searching-what-is-already-in-spotlight) has a whole domain.
- **`AskIntents`: one answer for Siri and Shortcuts.** A library of its own, for an app with an App Intent that
  asks. `AskEngine.answerOnce(_:for:)`, called from the intent's `perform()`, asks one question outside the
  chat and reports progress until the answer comes, because the system stops an intent after 30 seconds in
  the background unless it does. `within:` gives up sooner, and `after:` runs a step of the app's before the
  question. `AskAnswerSnippet` is the card: the answer's words, then up to three of its rows, each drawn as
  an `AskSnippetRow` or a view of the app's own. `AskAnswer.snippetRows` is those rows, for an intent that
  returns them to a shortcut: the answer's tiles, or the rows its words name where it has none, and none
  for a count or a total. docs/ADOPTING.md's "Siri and Shortcuts" has a whole intent.
- **An App Intent can throw an `AskError` as it is.** It conforms to
  `CustomLocalizedStringResourceConvertible`, as Apple's `AppIntentError` page asks, so Siri and Shortcuts
  say its line in the language the person asked in, not the app's.

### Changed

- **A card is the whole answer.** When a tool offers something in a chat, the model no longer writes a
  sentence beside the card, which could say the change was already made. AskKit's own line stands over the
  card while it waits: "Nothing changes until you choose “Turn On”." It goes once the reader has answered.
  Asked for two changes at once, the line also says to ask again for the other. The line that says what the
  answer read, and the thumbs, stand under the card, as they stand under an answer's words. The card comes up
  as soon as the tool has run. Such an answer's `text` is empty and it has no follow-ups, so look at
  `proposal` where you read an answer's words, in an evaluation too. Chats saved before keep their sentence,
  and an answer outside a chat (`answerOnce(_:)`) is as it was.
- **`AskAnswer.tiles(named:for:showsEveryMatch:text:matches:turnMatches:)` takes the question's kind.**
  `for:` is nil by default, so a call without it still compiles. If your `refine` calls it, pass the first
  answer's `questionKind`: a count or a total then shows no tiles, and a superlative leaves out its
  runner-up.
- **A photo waiting to be sent is just the photo, with an ✕ on its corner.** The "Photo attached" line and the
  glass behind it are gone, and the photo is bigger. VoiceOver still says "Photo attached" and your label.
- **A yes-or-no can show tiles.** Nothing else about it changes: it has no basis line and no "Another
  pick". `AskQuestionKind.showNoTiles` still lists it, and no longer says which answers show tiles.
- **The first screen slides up whole with the keyboard.** The gaps between its lines no longer close, and
  the headline, the sentence and the caveat fade together where the keyboard leaves no room for them. On a
  tall phone the headline used to stay; an iPad held upright still shows all of it.
  At rest the column sits a little lower on an iPhone, an iPad and the Mac, in the middle of the space over
  the composer.
- **Your mark stays on the first screen while the reader types.** It stands over the suggestions, in the middle
  of the room the words leave, and gets there on the keyboard's own animation. The words are all but gone by
  the time it reaches them. Where that is too little room for it, on a short phone or with a photo waiting, it
  fades too. On iOS the mark you draw is now in a hosting controller, with the environment of the screen
  around it.

### Fixed

- **The chat no longer jumps as an answer ends.** With its tiles and its follow-ups landing a moment apart,
  the chat could stand still for half a second and then jump to its end, 389 pt in one frame. Every scroll
  the screen makes of its own is now one glide, which what lands on the way only carries further. It stops
  under a finger. A chat you open is at its end from the start.
- **A follow-up you tap no longer drops the chat.** The chat fell by the height of the suggestions, 190 pt,
  and came back up. It stays where it is now, and the suggestion carries all its words across to become the
  question; it used to be cut short on the way.
- **A name in bold is bold from its first letter.** While the answer was being written, the name came up with
  its asterisks, moved as they went, and faded in a second time. An answer stopped inside a name keeps it
  bold, in `AskAnswer.plainText` too.
- **The first words take the wait row's place without moving the chat**, and no longer show through it.
- **The wait row keeps its height as its second phrase comes in.** On iOS the line kept for it was 14 pt at
  every text size, so the chat moved 4 pt at the default size and 45 pt at the largest.
- **The first screen and the composer move with the keyboard as one piece.** The mark, the suggestions, the
  composer and the copy going away each ran on an animation of its own, and the suggestions trailed the
  keyboard by about an eighth of a second. Everything now starts with the keyboard, moves on its spring and
  turns back with it: the keyboard coming and going, a suggestion tapped, New Chat, and the composer rising
  out of a tab bar's slot.
- **A tap counts while the screen is still moving.** A suggestion or Send tapped while the first screen slid
  up did nothing.
- **Dragging the screen takes the keyboard and the composer down together.** The composer used to drop behind
  the keyboard at once and leave it to finish alone.
- **A suggestion you dismiss goes smoothly**, and the others close up after it. They used to jump.
- **Opening an item and coming back leaves the chat where it was.** With the navigation bar minimized, each
  trip to an item's page could bring the reader back 54 pt from where they were. The bar now minimizes and
  opens without moving the chat under it.
- **A card you answer at the end of the chat stays where it is.** The chat could be left past its end, with
  empty space under the card until the next scroll, most of all when the tap also put the keyboard away.
- **Back from an item, the end of the chat is where it was with the composer in the tab bar's slot.** Opened
  from the end of a chat, an item's page used to leave it 56 pt lower, its last lines under the composer.
- **The end of the chat stays over the composer in the tab bar's slot.** Once the tab bar had minimized and
  opened again, the chat's last 56 pt ended under the composer.
- **An item's page shrinks back into its tile** with `askItemDestination(for:)` and
  `askItemDestination(item:)`, as it did with a path. Back used to take it off the screen in one frame. And
  the way back no longer asks your closure for the page again.
- **A photo moves the first screen with it** as it arrives over the composer or is taken out. The first
  screen used to jump.
- **Typing on a hardware keyboard moves nothing.** In a tab bar's slot, the composer takes the place of the
  face it looks like. The suggestions used to jump up and slide back.
- **A tap on the empty space around the first screen puts the keyboard away.** Only the column and a little
  under it did.
- **The question's menu opens where you click on the Mac.** Its first item is now "Copy question", in every
  language: macOS adds an empty row above a menu item called just "Copy", which put the menu 33 pt too high.
  The item in the File menu has the new name too.
- **The question's menu and a suggestion's show their icons on the Mac.**
- **A tip no longer comes up over your photo picker.** Opened from the composer's button with the keyboard up,
  the picker took the keyboard down, which read as the first screen coming clear: the "Hide a Suggestion" tip
  came up over the picker, which took no taps until the tip was closed. The tips now wait for the next
  question once that button, or a `composerAccessory` of yours, has been tapped.
- **The tiles under an answer are the things it names.** The on-device model could name the right thing
  and then list everything it had read, so the pictures contradicted the words. Now a thing it listed
  gets no tile when the words name only others, and "which is my oldest?" shows the oldest without the
  runner-up its next sentence names. That last one needs `superlative` in your `questionKinds`.
- **"Don't suggest this" works wherever its menu opens.** Where the menu lay over another chip, a tap on it
  could do nothing.

## [0.9.2] - 2026-12-08

Answers show the tiles they mean again.

### Fixed

- **Answers show the tiles they mean again.** Since 0.9.0 the on-device model could mark a pick, a
  superlative or a pairing as showing everything it read, which tiled every row, and could file a
  how-many question as `other`, which put tiles under a number. `AskReply`'s guides for
  `showsEveryMatch` and `questionKind` now say when each applies. The schema is 337 tokens, up from
  309, and the on-device budget follows it.

## [0.9.1] - 2026-12-08

A photo can be sent on its own, with no words.

### Changed

- **A photo can be sent on its own.** With a photo waiting and the field empty, the send circle fills and
  sends it, and so do a hardware Return, ⌘Return, the Mac's Send item and the face in a host's slot. The
  engine takes an empty question that carries an image (it threw `.couldNotAnswer`), and writes no words
  for the reader: the model gets the photo's line, an empty `<user_request>` and the picture. So a
  domain's `promptLines(question:overview:)`, `isRerollable(_:question:)` and search can see an empty
  question; `deterministicAnswer(for:)` isn't asked about a photo alone. The turn's `question` and its
  chat's `AskThreadSummary.title` are empty, and AskKit's list of chats draws "Photo" for such a title.
  A composer a host builds itself (`AskComposer`) still sends only words.

## [0.9.0] - 2026-12-08

A domain declares its tools in groups (`AskToolGroup`, `AskDomain.toolGroups(_:)`), and AskKit holds an
on-device session to Apple's five tools and logs instructions past three paragraphs, as "Managing the
context window" asks. Private Cloud Compute's sessions are built from the same tool-calling profile, so a
first answer there calls a tool too. What AskKit says to the model is as short as Apple asks: `AskReply`'s
schema falls from 705 tokens to 309, and the on-device budget follows it. The send circle wears the
host's accent only while it sends or stops, the photo button wears the photo library's glyph, and an image
pasted into the field on iOS and macOS attaches as the question's photo.

### Added

- **`AskToolGroup` and `AskDomain.toolGroups(_:)`: a domain declares its tools in groups, and AskKit
  holds each on-device session to Apple's five.** A group is a sentence and the tools it names, kept or
  dropped together, as Apple bundles instructions with their tools ("Composing dynamic sessions with
  instructions and profiles", and the Origami sample), with the tiers that offer it
  (`tiers`, every tier by default) and whether only a conversation does (`conversationOnly`, for
  proposing tools). As it builds a session, never per turn, the engine keeps the groups for the
  session's tier and conversation, and on device the first of them and each later one that keeps the
  session at five tools or under ("Provide no more than three to five tools per request"). It ends the
  domain's instructions with the kept groups' sentences, as one paragraph, so the tools and the words
  come from one choice. The sentence is optional: one short imperative sentence, for what the tools'
  descriptions can't say. AskKit keeps a value of its own because the 27.2 SDK's `DynamicInstructions`
  give no way to read their tools back. `toolGroups(_:)` defaults to one group of `makeTools(_:)`'s
  tools, kept whole, and `makeTools(_:)` now defaults to none, so a domain writes one or the other: a
  domain that writes `makeTools(_:)` alone builds and runs as before.
- **Four new domain mistakes, each a fault under the brand's `logSubsystem` and a `routing` line to a
  host's sink.** An on-device group the limit of five leaves out, once an engine for each group, and a
  first group past five, which is kept whole, once an engine: for a domain that writes `makeTools(_:)`
  alone, the line it had. Instructions or a `promptPrefix` that name a tool the session lacks, by a
  group's tier, conversation or the limit, once an engine. And instructions past Apple's three
  paragraphs ("Reduce prompts to no more than three paragraphs in length"), the groups' paragraph
  included and AskKit's locale and language sentences not, on both tiers, once a process.
- **A notice when an on-device session costs more than AskKit's budgets assume.** Where the engine
  counts an on-device session's instructions, tools and reply schema, as it seeds one, a count past the
  2,819 tokens the turn limit and the seed's fallback were measured with is a `routing` line, once a
  process.
- **An image pasted into Ask's field attaches as the question's photo**, on iOS and macOS, for a domain
  that accepts photos: the Edit menu's Paste and ⌘V alike, through SwiftUI's
  `pasteDestination(for:action:validator:)` on the field. It goes through
  `AskConversationStore.attachPhoto` with no label and no reference, so its chip, its thumbnail over the
  question and the model that reads it are a picked photo's. Text pastes as before, and a domain that
  takes no photos sees no change. visionOS has no `pasteDestination` in its 27.2 SDK, so an image paste
  there still does nothing. A composer a host builds itself (`AskComposer`) pastes text alone.

### Changed

- **The photo button's glyph is `photo.on.rectangle.angled`**, the photo library's, in place of `photo`
  (`AskComposerAccessory.photo(_:)`): a tap picks from the library. A question's photo that hasn't drawn
  yet keeps `photo`, since it stands for one picture.
- **House rules 3 and 6.** Instructions are as minimal as possible, on both tiers, with three paragraphs
  Apple's ceiling, not the target, and an on-device session holds at most five tools, from the domain's
  groups. A session's tool set is chosen per session, by tier and conversation, never per turn, as
  Apple's "Optimizing key-value caching in language model sessions" asks ("define your instructions and
  tools up front, and don't change them over the lifetime of the session").
- **What AskKit itself says to the model is as short as Apple's guidance asks.** "Managing the context
  window": "Limit tool descriptions and @Guide annotations to short phrases", and "Reduce prompts to no
  more than three paragraphs". Every `@Guide` of `AskReply` and `AskProseReply` is a short phrase, with
  the constraints carrying the rules (`.anyOf` the question kinds, `.count` the chips, `.maximumCount`
  the tiles), and the text that only corrected a model's mistakes is gone: by the on-device model's
  count `AskReply`'s schema falls from 705 tokens to 309 and `AskProseReply`'s from 186 to 124, saved
  on every session's first request. The question kind's guide keeps a gloss of `pick`, `suggestion`,
  `pairing` and `wear` alone, whose names don't say what they mean, and drops the examples once
  measured against misfilings, so a host that relied on them may see its kinds filed differently. The
  follow-ups request asks for its chips with the reply's own guide, after one sentence of
  instructions. The follow-up's referent and the grounded retry's planner share one line, "The last
  answer was about: …", with no line on what "those" refers to; a recap opens with its titles, with no
  header; "Another pick"'s steer reads "Choose a pick other than: …"; a photo's line reads "A photo is
  attached"; a tool call past the request's limit returns "Not run: tool call limit reached."; and the
  grounded retry's rows follow "Answer only from these, without searching again:", fenced and redacted
  as before. Apple's own locale and language sentences are as they were. No API changes.
- **Private Cloud Compute's sessions are built from the same tool-calling profile as on-device ones.**
  `AppleModelSeam` builds a Private Cloud Compute session with a tool to call from
  `AskToolCallingProfile`, its model the tier's, as Apple's Origami sample builds every mode from one
  `DynamicProfile` and picks the model per profile (`OrchestratorProfile`'s `.model(serverModel)`). So
  under `.retrieval` and `.toolCall` a request there on a session that has read nothing calls a tool
  before it writes, as Apple's `RecipeDynamicProfile` does, and a follow-up on the thread's rows that
  calls nothing and names none of them is asked again with a call, where before only the grounded retry
  caught an answer that read nothing. Private Cloud Compute's requests keep no call limit: the three
  calls stay on device, where they were measured. Its window, its uncapped answers, its planner and its
  failure handling are as before. House rule 2 now names every tier the profile holds. No API changes.
- **The composer's send circle wears the host's accent, and only while it sends or stops.** With a
  spectrum set, the circle was a gradient of it whatever it did, so every app passing `.aurora` had a
  blue-to-violet circle beside its theme's accent, the loudest thing on the screen. It is now a flat
  fill of `accent`, the theme's color, while a tap on it sends a draft or stops a turn, and with the
  field empty its focus arrow or keyboard chevron stands bare on the capsule, as the accessory button's
  glyph does, at the same size and in the same hit region, with a ring under Button Shapes; Messages'
  send is prominent only with something to send, and Liquid Glass keeps tint for the primary action.
  The face in a host's tab bar slot does the same. A spectrum now colors the streaming caret alone:
  `AskScreen(store:spectrum:)` keeps the parameter, and `AskSpectrum.init(_:)` no longer asks for
  colors white holds 3:1 on. Labels, identifiers and shortcuts are as they were. No API changes.
- **The demo and README's Adopt samples declare as few words as their tools need.** The demo's
  assistant declares its tools in groups (`toolGroups(_:)`): the converter first, with "Call
  convert_units for any unit conversion.", and the reminder in a `conversationOnly` group with the
  sentence its instructions used to add by hand, so its own instructions are empty. The library's
  instructions are one sentence, "Call search_my_things first, and name only titles it returns.", and
  README's samples one line each. None restates the answer's length or plain prose, which the
  answer's own guide already says.
- **The on-device seed's fallback budget follows `AskReply`'s shorter schema.** Where the engine has no
  count of an on-device session's own fixed cost (a host's session, or a count that failed or ran past
  the turn's deadline), it budgets the session at 2,819 tokens, not 3,210: instructions 612 and ten
  tools 1,898, as measured for 0.1.0, and the schema's 309 by the on-device model's count. A seed
  planned that way holds up to 1,494 tokens of the 8,192-token window, not 1,103, so it keeps an older
  exchange it used to recap. The seeded session's worst turn still ends at 7,781, since the seed takes
  what the fixed cost leaves, and the notice for a costlier session starts past 2,819.
- **`AskBrand.help`'s documentation asks for a hint that says what asking gives**, in the third person,
  such as "Gets answers about your books", not an instruction such as "Ask about your books": UIKit's
  `accessibilityHint` describes "the result of performing an action on the element without identifying
  the element or the action". ADOPTING.md says the same.

## [0.8.1] - 2026-12-08

Ask answers on the device by default, photos included, and asks Private Cloud Compute only when the
device can't serve or a turn outgrows the device's window, so Private Cloud Compute's daily quota goes
further. The quota banner shows only once Private Cloud Compute has refused a question for that quota,
the composer shows no placeholder, and a host can draw an answer's prose links in the prose's own
colour. One removal: `AskTier.readsPhotos`, since every tier now reads photos.

### Added

- **`AskScreen.proseLinkLook(_:)` and `AskProseLinkLook`: a host chooses how the names an answer's
  prose links look.** `.automatic`, the default, is the look so far: the screen's accent, underlined
  under Button Shapes, and on visionOS the system's primary color, always underlined, so a host that
  sets nothing draws as before. `.prose` draws each link in the prose's own color, always underlined,
  on every platform: its contrast is the prose's, and the underline marks it without relying on
  color, for a host whose accent is close to its prose's color or faint against its ground, as
  vultyr's terminal themes are. The prose's color is its foreground style, a host's own where it sets
  one above the screen, and the underline is drawn in it too. Either way only a link's color and
  underline change, so a link that lands while the prose streams moves no glyph. `AskProseLinkLook`
  is open (`@nonexhaustive`). Seen in a Mac render under a red foreground style; not yet seen on an
  iPhone or Apple Vision Pro.
- **`AskConversationStore.showsQuotaBanner`: whether the quota banner shows.** True once a question in
  the chat has failed because Private Cloud Compute's daily quota is spent (`AskError.quotaReached`),
  until the mirror says the quota is back, or New Chat, Delete All or opening an earlier chat ends the
  chat. A host that mounts `AskQuotaBanner` itself reads this rather than `status.quotaReached`.

### Changed

- **The quota banner shows only once Private Cloud Compute has refused a question for its daily
  limit.** With the device answering first, the banner went up whenever the quota was spent, over
  answers the device gave all the same. Now it shows once a turn fails as `AskError.quotaReached`:
  Private Cloud Compute was asked and refused it, or was held as spent and asked nothing, a turn the
  device handed over included. It stays through the device's answers after it and goes at the reset,
  and a quota spent again afterwards brings it back only with another refused question. New Chat,
  Delete All and opening an earlier chat take it away with the question it explained; the next question
  that needs Private Cloud Compute puts it back. VoiceOver speaks its line as it arrives, as before.
  An overflow on the device that a spent quota kept from being handed over still fails as
  `AskError.contextTooLarge`, with no banner. `AskModelStatus.quotaReached` is unchanged, and the
  settings card's status line still reads it.
- **Ask answers on the device by default, and asks Private Cloud Compute only when a turn needs it.**
  Private Cloud Compute answered every turn it could, so readers spent its daily quota, which belongs to
  their iCloud account, on questions the device could answer. Now `AppleModelSeam` lists the on-device
  model first, as Apple's "Adding server-side intelligence with Private Cloud Compute" asks ("Start with
  the on-device model … If you determine your feature needs more reasoning capability or context size,
  then use PCC"), and Private Cloud Compute takes a turn only in two cases. One is a device that can't
  serve: Apple Intelligence off, still downloading, or not writing the app's language. The other is a
  turn the device's window can't hold, even after the engine's own rollover: the engine hands it over,
  once, to Private Cloud Compute, whose window is four times larger, with the thread so far
  (`AskError.contextTooLarge` from the device; a refusal, an ungrounded answer or a request or photo the
  device can't take is never handed over). A Private Cloud Compute turn doesn't stick: once the device can
  serve, the next question goes back to it, with a recap. A spent quota now touches only the turns that
  need Private Cloud Compute. The settings card's line under its status says so: "Answers come from the
  on-device model, and from Apple's Private Cloud Compute when a question needs the larger model", or
  "Answers come from Apple's Private Cloud Compute" where the device can't serve. A seam of a host's own
  keeps its own order: the engine still runs a turn on the first servable tier it lists.
- **A photo goes to the on-device model too.** The on-device model reads images ("Analyzing images with
  multimodal prompting": "Perform image analysis with the on-device model first"), so a question with a
  photo goes to whichever tier takes the turn, the device by default, with its line in the prompt, and a
  hand-down or a hand-over takes it along. A model that can't see fails the turn with
  `.photosNotSupported`, as before. The photo chip's "Photos need Private Cloud Compute" line is gone,
  and the thread's "This answer read your words only." now shows only where the app answered on its own,
  or where a thread read back says so.
- **The composer shows no placeholder: an empty field is empty.** The host's hint (`AskBrand.help`)
  was drawn in the empty field, on the composer and on its face in a host's slot, as words the reader
  hadn't typed in the place their own go. Now only what the reader types is drawn there. The hint stays
  the field's VoiceOver hint, read after its name, "Your question", and Voice Control and Full Keyboard
  Access know an empty field by that name alone, as they know a field with a draft by its opening words
  and its name. An empty field is still one line tall, so the first letter typed moves nothing.
  `AskComposer`'s `placeholder:` keeps its name and is now the field's accessibility hint only. No API
  changes. Seen on the iPhone 18 Pro simulator, light and dark, and on the face in the slot.

### Removed

- **`AskTier.readsPhotos`.** Every tier reads photos, so the property, true for `.privateCloud` alone,
  has nothing left to say. A host that read it sends a photo to whichever tier answers. This is a break
  in the API in a patch release, made there because no host the maintainers know of reads it.

### Fixed

- **An Arabic or Hebrew answer reads right to left, even where a paragraph opens on a Latin name.** A
  paragraph such as "**GitHub** — …: "Pages is experiencing degraded performance."" was laid out left
  to right, from its first letter, as SwiftUI's default writing direction lays out any text, so its
  phrases and punctuation came out of order. In an app whose language reads right to left, a paragraph
  of the answer that holds a letter of that language now reads right to left, as Foundation's
  `AttributedString.WritingDirection` asks for "an Arabic sentence that contains some English words",
  while the answer streams and once it has settled. The follow-up questions under it and the line
  saying what it stood on take the same rule. A paragraph with none of the app's letters keeps
  SwiftUI's default, so an answer written wholly in English still reads left to right there, and an
  app in a left-to-right language draws as before. Only an attribute changes: the characters, and so
  links, VoiceOver's value and rotor, and Copy answer, are as they were. One case reads the other way:
  in an Arabic app, a paragraph of an English answer that names a row titled in Arabic reads right to
  left.

## [0.8.0] - 2026-12-07

Seven additions, eleven changes and forty-one fixes, and no break in the API: every new `AskSession`
requirement is defaulted, so a session of a host's own needs no change. On device, a session's first
answer is grounded as it is written, the engine owns the conversation and seeds a new session from it,
the next question's session is made ready while the reader reads, and a runaway is stopped where it
shows. The names an answer's prose gives its rows open them, as its tiles do.

### Added

- **A row the answer names in its prose opens it, as its tile does.** Where the prose names a row the
  turn read, the first place it names each one is a link in the screen's accent, underlined under
  Button Shapes, that opens the row through the host's `askItemOpener`. A host with no opener draws
  the prose as before. The links are AskKit's, never the model's: the model's are still stripped, and
  each of these opens only its row. Which words name which row is how `AskAnswer.mentioned` reads them,
  in the text as drawn: the longer title wins, a title cut short counts, a short title only as a word,
  and a title two rows share links to the one the tiles chose, or to neither. While the answer streams,
  a name links once it and its row are both in, as a change of color that moves no word, and nothing
  linked is unlinked. A restored chat links again from the rows saved with each answer. Each link is an
  action on the answer, "Open “…”" in all 25 languages, and an entry in VoiceOver's links rotor, not yet
  heard under VoiceOver. An
  opener can be asked for a row deleted since its chat was saved, as a tile already could: the demo's
  opens nothing for one.

- **`AskSession.seed(_:)`, `AskSession.newestToolEntries()` and `AskExchange`: the engine owns the
  conversation, and a session it can't go on from is replaced by one it seeds** (#159, plan.md §2B). The
  engine keeps a record of the thread's last three exchanges, each an `AskExchange`: its prompt as sent,
  without its photo lines, and its reply as the reader was shown it, every field of the reply shape
  written (the prose, the kind, whether it showed every match, its tiles' titles and its chips, a
  follow-ups request's included), and for the newest the tool calls and outputs its session's
  transcript held, which `AppleAskSession` keeps when the SDK rolls a stopped exchange back. After a
  runaway, a stop, the token cap, a failure, the deadline, a rollover, a hand-down or a relaunch, the
  next question builds a new session and the engine writes into it, before its first request, the
  newest exchanges that fit its window, then asks a follow-up's prompt, the referent straight before
  the question, on it. Exchanges that don't fit are recapped ahead of that prompt. A seeded session
  carries the thread's rows, so a follow-up naming one is grounded as on the session it replaced, and
  an ungrounded answer on it gets the grounded retry, whose planner is told what the last answer was
  about. A relaunched thread is seeded with its questions, prose and titles, and no rows. In plan.md's
  trial on device, whose seed was the whole record (about 2,100 tokens, the SDK's own prompts and every
  exchange's tool entries), a seeded next ask lost the referent 0.28 of the time in Japanese and 0.05 in
  English, against 0.93 and 0.45 for a fresh session with the recap, in about half its time; after a
  runaway, it ran away 2 times in 8 against 7 in 8 on the session that ran away. `AppleAskSession`
  writes each exchange as a prompt in its shape's response format, the first carrying the schema, the
  newest's tool entries, and the reply as a structured response; it seeds only a session with no
  request yet. Both requirements are defaulted, to seed nothing and keep no tool entries (nil), so a
  session of a host's own needs no change and opens with the recap, as before.

- **`AskGenerationRequest` and `AskSession.stream(_:)`: a generation as one request, with the tool
  calling the engine asks of it.** The engine streams every turn through `stream(_:)`, whose request
  holds the prompt, its photos, the temperature, the reasoning level, the schema flag and the reply
  shape, and two settings set after it is made: `requiresToolCall`, the request has to call a tool
  before it answers (its tools required until its first call and allowed after it), and
  `maximumToolCalls`, the calls it may make before its tools are off. The requirement is defaulted to
  the shaped stream, which asks the model for neither, so a session of a host's own needs no change and
  runs as before. `AppleAskSession` holds a request to them only on a session `AppleModelSeam` built on
  device (Changed, below).

- **A generation's tool calls are counted from `AskSession.newestToolEntries()`.** The engine judges a
  turn grounded by whether the model called a tool, and read a host's tool, which no collector hears,
  only from the transcript's count before and after a generation, which races the SDK's rollback of a
  generation the engine let go of. Where a session keeps its newest generation's tool entries, the
  engine counts the calls in them instead, while the answer streams, where a runaway is stopped, and
  after it. `AppleAskSession` reads that generation's tool entries from the response's snapshots
  (`ResponseStream.Snapshot.transcriptEntries`), no longer copying the session's whole transcript at
  each one. Defaulted to nil, so a session of a host's own needs no change and is counted by its
  transcript, as before.

- **`AskSession.tokenCount(of:)` and `AskSession.fixedTokenCost(for:)`: a seed is planned from the
  model's own count.** On device the engine asks the new session what it holds before its first prompt
  (its instructions, its tools' definitions and the reply's schema) and what each exchange a seed may
  write costs, rendered as the seed writes it, and plans the seed from those counts, inside the turn's
  deadline: "Use `tokenCount(for:)` to understand how many tokens your prompt, instruction, or tool
  uses" ("Managing the context window"). A host with three tools is no longer budgeted as one with ten,
  so an older exchange a larger seed holds isn't recapped. A fixed cost or a count that is nil, or comes
  too late, plans the whole seed from characters against the measured fixed cost, as before; the two
  are never mixed. `AppleAskSession` counts where `AppleModelSeam` built it on device, with
  `SystemLanguageModel.tokenCount(for:)`, which needs no session, each fixed cost once a process; Private
  Cloud Compute's, a host router's and every session on watchOS count nothing. Both default to nil, so a
  session of a host's own needs no change. The routing log says which the seed was planned from, and
  with the counts, the fixed cost and how long they took; in the docs probe 130 seeds of 131 were
  planned from counts.

- **`AskThreadTail.followUps` and `AskThreadTail.questionKind`: a thread read back keeps each answer's
  chips and question kind**, through `init(question:answer:rowTitles:followUps:questionKind:)`; the
  initializer without them is as it was and gives none. AskUI's store fills them from the answers the
  thread file already holds, whose format is unchanged, and the engine seeds a restored exchange with
  them: its reply's real kind and its chips, and no tiles for a count, a total or a yes-or-no, which
  showed none, where it was seeded with kind `other`, no chips under a schema that asks for two, and its
  titles as tiles. On device with an answer language, a restored exchange's prompt ends with it, as
  every prompt the engine sends there does. "The model follows patterns established in earlier turns"
  ("Optimizing key-value caching in language model sessions"). Whether a restored answer showed every
  match isn't kept, so it is seeded as not.

- **A domain with more than five tools on device is logged.** The first time an engine builds an
  on-device session whose `makeTools(_:)` gave more than five tools, it logs a domain mistake, a fault
  under the brand's `logSubsystem` and a `routing` line to a host's log, once an engine. Apple's
  guidance is "Provide no more than three to five tools per request" ("Managing the context window"),
  and each tool's definition takes window from every turn. The tool set is still the domain's.

### Changed

- **The next question's session is made ready while the reader reads** (house rule 6, amended). On
  the device, as a thread's turn ends and as a chat opens from history (`resume(from:)`), and on either
  tier as the draft begins (`prewarm()`): a kept conversation that can go on has its own session
  prewarmed with its next follow-up's opening, the referent's line, and nothing built beside it; one that
  can't (a runaway, the cap, a Stop, a failure, the deadline, a rollover, a hand-down, a relaunch) is
  replaced by a session built, seeded with the record, given the thread's rows and prewarmed with the
  opening of the prompt the next question sends on it, which that question takes without seeding again.
  That is Apple's sample for a session that can't go on ("Managing the context window", *Handle context
  window errors*): seed a new session, then `newSession.prewarm()`. Apple: "The session starts without a
  KV cache, so the model reprocesses the full transcript on the first call to `respond(to:options:)` or
  `prewarm(promptPrefix:)`", and a restored session is prewarmed "before the person's next prompt
  arrives --- at least one to two seconds in the future" ("Optimizing key-value caching in language model
  sessions"). In plan.md's trial the seed's prefill, at the question, took a seeded next ask to 4.75 s
  in Japanese against going on's 2.90 s; built as the turn ended, 40 of 40 forced rebuilds in the docs
  probe took a ready warm, 1,570 of their first request's 1,572 input tokens cached. A reply shown with
  no chips is seeded with none. A session that refuses the seed, a host's own or one whose newest
  exchange the window can't fit, is let go, and the question builds its own. A warm runs no generation
  and is kept once its session's prewarm returns: a question never waits on one, and stops the one being
  made, which then keeps nothing. Whatever changes the record (a question, a thread read back, New Chat)
  lets the warm go. Private Cloud Compute builds a warm only as the draft begins, since a build there
  spends a request of the daily quota, and `AskEval` warms only as a draft would, its questions coming
  back to back. A warm for a thread that has said nothing still goes with the last screen
  (`forgetWarmIfEmpty()`); one for a kept thread stays while it is kept.

- **On device, a session's first answer is grounded as it is written** (plan.md §2A, step 4). Under
  `.retrieval` and `.toolCall`, a request on an on-device session that has read nothing, a fresh
  session's first or a seeded one's whose thread carried no rows (after a relaunch), has to call a tool
  before it answers, so no first answer is thrown away and no planner runs; a seed that carried the
  thread's rows starts in Apple's default mode, `.allowed` (below). `AppleModelSeam` builds an on-device
  session with a tool to call from a `LanguageModelSession.DynamicProfile` (`AskToolCallingProfile`)
  whose tool calling is required until the request's first call and allowed after it, Apple's
  `RecipeDynamicProfile` sample ("Expanding generation with tool calling", *Configure the tool calling
  mode*): asked per request instead, `.required` called tools until the turn's deadline, 23 and 26
  times, and answered nothing. In plan.md's architecture trial and its re-measure, every first ask
  called a tool and ended by itself (60 of 60), in 0.58× main's median time in Japanese and 0.95× in
  English, with no copies. On that path the grounded retry's re-ask no longer runs, so #163, the
  ordinary re-ask copying the app's rows into its answer, can't happen there; it still can where the
  retry remains: a session of a host's own, one with no tool or on a model that calls none, Private
  Cloud Compute, and a session seeded with the thread's rows whose answer names none of them, calls
  nothing and is stopped as a runaway.
- **On device, a request makes at most three tool calls.** Under `.retrieval` and `.toolCall`, an
  on-device request's tools are off from its third call (`AskContinuation.onDeviceToolCallsPerRequest`),
  so the model answers from what they found, and the routing log says when one reached them. A session
  held to its first call looked the last answer's titles up one search at a time when asked a Japanese
  follow-up, up to 22 calls and 23 s. The limit binds where the calls run: a call past it, one of a
  step's parallel calls included, never reaches the host's tool, and the model reads a fixed line saying
  the limit is reached in its place (one step made 19 calls in 21.9 s in the final rule run). A tool of
  such a session therefore reaches the model wrapped, with its name, description and arguments
  unchanged. Private Cloud Compute and `.notRequired` set no limit.
- **README.md's sample search and the demo's take lists, so several things are one call.** `BookQuery`
  takes `queries: [String]` where it took `words`, and the demo's `DemoSearchArguments` `queries` and
  `kinds` (a `@Generable` `DemoRow.Kind`) where it took `query` and `kind`, each bounded with
  `maximumCount(_:)`; each entry finds what it found alone, and the call reads them together, each row
  once. With one query, the model asked about several things wrote a call for each, all in one step, and
  a call past the request's three still cost its writing: "Which of those is the oldest?" searched each
  title the turn had read, up to 8 calls in English and German and 15 in Japanese. With the lists, the
  demo's follow-ups made 1.08 calls each and none more than 2, against 3.20 and up to 14, and
  docs/ADOPTING.md's rules for tools asks the same of a host's search.
- **The demo's search reads the whole shelf of the kinds asked when nothing matched, and says so**, as
  README.md's sample does. It matches English words, never a year or a word in another language, and on
  device a first answer is held to a call, so a call that read nothing grounded an answer of none: asked
  "Which records came out before 1975?" in Japanese, the model searched the records for "1975" and said
  there were none, 9 of 9 times, with the draft's warm and without, and follow-ups that changed the
  subject to planing wood or a summer wedding read nothing 5 times in 6 and said there was nothing, over
  an evidence line that counted the thread's earlier rows. With the whole shelf, the Japanese question
  named records 6 of 6 times and those follow-ups named what they found 6 of 6. docs/ADOPTING.md's
  first-call rule asks the same of a host's search.
- **On device, a follow-up on the thread's rows that calls nothing and names none of them is asked
  again with a call.** Under `.retrieval` and `.toolCall`, a kept conversation's follow-up, or a seed's
  that carried the thread's rows, unless the app retrieved for the conversation, runs in Apple's default
  mode, `.allowed`, within the request's three calls: "By default, the model decides whether to call a
  tool based on the prompt" ("Expanding generation with tool calling", *Configure the tool calling
  mode*). One that calls nothing and whose prose names none of the thread's rows, such as a follow-up
  that changed the subject, is thrown away unseen and asked again, once, on the same session, held to a
  call, where it used to fail with coaching on a kept conversation and get the grounded retry on a
  seeded one. The routing log says when one is asked again.

- **On device, every prompt ends with the answer's language.** Where the seam names a language, each
  prompt the engine streams on device, a first ask, a kept or seeded follow-up and both re-asks, ends
  after its fenced question with the instructions' "You MUST respond in …" again, and the record keeps
  it with the prompt. The model reads its tools' English output straight before it answers, and with
  the language said only at the top of the instructions, Korean asks in the docs probe were in Korean 38
  of 48 times. Apple's "Prompting an on-device foundation model": "Try repeating key instructions at the
  end of your input". The prompt's opening is unchanged. Private Cloud Compute's prompts, the planner's
  and the follow-ups request's take no line. A tool call past its request's limit now returns only
  "Not run: this request has reached its limit of tool calls.", without the English order to answer.

- **After an answer the token cap cut, or a runaway the engine stopped, the next question starts a
  new session, seeded with the thread's record** (`AskSession.seed(_:)`, under Added), or opened with
  the recap where the session can't be seeded. The runaway is on the session, and the next request on
  it ran away too 24 times in 28 in #145's runs; a stopped one is rolled back out of the session's
  transcript, the turn the reader saw with it. The stream reports `.summarized` only when a recap is
  in the prompt: a seed that holds the whole record tells none.
- **A seeded session writes the reply's schema with its first prompt alone.** The seed's first prompt
  carries it, as a session's first request does, so neither the request after it nor the grounded
  retry's re-ask on it sends the schema again: "If you've already made a similar request or provided
  examples in your instructions, you can exclude the schema in subsequent requests" ("Analyzing the
  runtime performance of your Foundation Models app", *Reduce token consumption*). On device a session
  with ten tools takes a seed of at most 1,103 tokens on 8,192: 85% of the window, 6,963, less the
  1,800-token reserve, its fixed cost of about 3,210 and one measured follow-up of 850, so a seeded
  session takes a second turn before it rolls over, and its worst turn ends at 7,781, inside the window.
- **`AppleModelSeam.withGeneration(onDevice:_:)` runs its body on no actor.** It ran on the seam's, so
  an engine's work on each snapshot of a generation held every other caller of the seam through it:
  other engines' reads of the tiers, the mirror's refreshes and the failures its sessions note. The
  protocol's signature is as it was, and the API check can't see the change: a body that read
  `#isolation` found the seam there, and finds nil now.
- **A saved turn carries the stamp of the reply reader that read it.** The engine reads a model's
  reply in one place, `AskReplyReader`, and everything after it, AskUI's store, the thread on disk and
  the recap, trusts what it kept. Each turn in `ask-thread.json` and the filings is written with a
  `replyReader` number and reads back exactly as it was saved, a newer build's number included. A turn
  with none, which an earlier build saved, is read once as the thread is read (Fixed, below) and stamped,
  so the next write keeps what that read left. Builds before this one ignore the key. AskUI's store shows
  and saves an answer as its engine gave it, a host's own engine's included, as 0.7.3 did.

### Fixed

- **On visionOS the rows an answer's prose names read clearly as links.** They were drawn in the
  screen's accent, and its blue in body text read faintly on the window's glass. There they now keep
  the prose's own color and are always underlined, as Apple's guidance for visionOS asks: color used
  sparingly on glass, text in the system's white, and links that don't rely on color alone. iOS and
  the Mac keep the accent, underlined under Button Shapes, and the links' actions and rotor are as
  they were.
- **A request cut at the deadline, or one that failed, counts the tool calls its snapshots carried.**
  `AskTurnStats.toolCalls`, its `[turn]` line and what an eval reads of a step read 0 for a step of
  fourteen calls that failed at the deadline. A generation that started grounded, under `.notRequired`
  or on rows the app retrieved, never read its session's count while it streamed, and once the deadline
  had passed nothing was read again; now a session that keeps its newest generation's entries, as
  `AppleAskSession` does, is read at each snapshot. A generation that threw logged no stats at all, so
  `lastTurnStats` stayed empty; it logs them now, its calls among them.
- **On device a runaway is stopped where it shows, not left to run to the token cap.** A runaway, the
  model losing its place in the reply and writing the reply's structure on as text, spent the rest of
  the 1,024-token answer cap, about 20 s, on tokens the reader never sees (#145, #151). The engine now
  lets the generation go at the first snapshot whose structure nothing the model writes next can undo:
  in the answer, a mark that closes nothing before a `}` or `]` that closes nothing, a control token or
  a fence whose line has ended; in the last follow-up, the chip cut a finished reply's chips get. What
  it keeps is what the finished reply would have kept: a finished answer, not `AskAnswer.isTruncated`,
  with the kind, tiles and chips the model had finished, and no refine pass. A stopped answer the turn
  throws away as ungrounded gets the grounded retry on a new session seeded with it as its reader kept
  it, every field written (`AskSession.seed(_:)`, under Added). A runaway that stalls, sending nothing
  until the cap, runs on to it, whose last snapshot carries the rest of its sentence. A stop after 3 s
  of silence, tried in the generations a turn throws away, stopped none in the final rule run's 314
  asks: on device a first answer is held to a tool call (Changed, above). An answer the stop or the cap
  left with no follow-ups asks for two on their own, from a new session with no tools, told only the
  question and the answer: about a second, after the prose is drawn, and a failure leaves the answer
  with none. Private Cloud Compute, with no cap, is never stopped and never asks.
- **An answer the token cap cut after the model ended its prose is finished.** On device a runaway
  takes its prose for finished, closes the field with `」` or `,` and writes the reply's structure on as
  text until the 1,024-token cap (#145). Cut there in its prose, such an answer read as truncated, "Answer
  cut short" under prose that was whole. Where its last text shows the model closed the field
  (`」, `, a key on a line of its own, a `}` that closes nothing, a trailing `,` straight after a
  sentence's end), it is now a finished answer, not `AskAnswer.isTruncated`, with no kind, tiles or
  chips, which the model never began. Prose the cap cut mid-sentence, a trailing comma after a word
  included, is truncated as before. Of the 62 generations the cap cut in their prose in #145's latest
  run on main's engine, 53 now read as finished: 51 end where their sentence did, and 2 ended in a
  bracket or a fence the residue cut missed, which it now takes too (#160, below).
- **A follow-up the model closed with `」]}` keeps its question whatever it wrote after the brackets**
  (#158). A chip such as `どの本が一番古いですか？」]}``` ``` 質問の種類は…` lost its tail only where
  everything after the brackets was the reply's structure, so more than one code fence, or prose,
  after them kept it whole, past the length guard, and the chip was dropped. A `]` or `}` that closes
  nothing is now the reply's straight after a corner bracket the chip never opened, or with a control
  token or a fence's backticks after it, whatever follows them. Of 41 replies recorded on device that the
  cap cut in their follow-ups, 37 now keep two chips where 27 did; none of 5,924 finished chips is cut
  differently.
- **A reply the token cap cut in its follow-ups keeps its finished answer.** On device the 1,024-token
  answer cap is reached only by runaways: the model writes its reply, loses its place in it, and spends
  the rest of the cap, about 20 s, on tokens the reader never sees (#145). About a third of them happen
  in the last follow-up, after the prose, the kind and the tiles were finished, and such a reply read
  as truncated, "Answer cut short" under a whole answer, with no kind and no chips. It is now a finished
  answer, not `AskAnswer.isTruncated`, its prose cleaned as a finished one's, with its kind, its tiles
  and every follow-up before the last, and the last too where the model closed it and wrote the reply's
  structure after it, as a runaway does. No refine pass runs on it, as none runs on a truncated one. A
  reply the cap cut sooner is truncated as before. Any session that sets
  `AskReplySnapshot.reachedTokenCap` gets the same. The cap stays at 1,024: counted with the on-device
  tokenizer, a legitimate reply with long titles in a script that tokenizes densely can pass it, so a
  lower one would cut such replies (#151).
- **In Thai, an answer's words finish drawing in as they arrive.** A chunk's sweep was spread over the
  glyphs it draws, and its clock counted its characters, so where a tone mark or a vowel above its
  consonant draws as glyphs of its own, the clock stopped first. The end of the chunk then waited
  part-drawn through a lull in the stream, and snapped to full as the turn ended. The sweep now spans
  the chunk's characters, the count its clock keeps, in every script.
- **A bank of tiles asked how wide it could be lays out, at that width, the row it answered with.**
  Asked with an unbounded width, in a `.fixedSize()`, a horizontal `ScrollView` or a `ViewThatFits`, an
  `AskTileGrid` answered with every tile in one row at its columns' maximum. Placed at that width, it
  counted its columns from the minimum, as any bounded width does, and where that row held a column more
  than it had tiles it shared the width among them all: four tiles in `AskLayout.tileColumns(for:)`'s
  columns answered 424 pt and were laid out at 78.4 pt, under heights measured at 100. Such a bank now
  answers with its row at the minimum, which it lays out again when placed there, and
  `AskTileColumns.fit(in:)` answers an unbounded width at the minimum too. AskKit's own screen never
  offers a bank an unbounded width.
- **A tap on the Ask screen puts away the composer's keyboard and no other.** On iOS, a tap on the
  thread or the first screen resigned whatever field held the keyboard in the screen's window, so a field
  of the host's own lost it: one beside the screen, such as a search field in an iPad sidebar, as the
  reader tapped the thread, and one in the thread's content, such as a `TextField` in an
  `answerFooter`, on the turn after the tap that focused it, so it could never keep the keyboard. A tap
  now puts the keyboard away only while the composer has focus, and every way out (the tap, Done, the
  composer's chevron and a turn starting) resigns only while the composer still has the keyboard as the
  resign runs, so a tap that moves the reader from the composer to a host's field in the thread leaves
  that field its keyboard.
- **The demo's search folds its words by no locale's rules.** It folded the rows and the query in the
  reader's locale, so under Turkish "Isle" folded to "ısle", with a dotless ı, and "isle" missed Fair Isle
  Vest. It passes `locale: nil` now, as README.md's sample does.
- **`scripts/release.sh` says when CHANGELOG.md has the version's heading more than once.** It ended
  with awk's "newline in string" and status 2, and no `release:` line saying why.
- **A Private Cloud Compute that says nothing until the deadline cools the tier.** A generation there
  that the turn's deadline gave up on having sent no snapshot and no tool call, as on a connection half
  open that never throws a timeout of its own, failed the turn as `AskError.couldNotAnswer` and cooled
  nothing, so the next question, Try Again's included, went back to it and could wait the whole deadline
  again. One asked with half the deadline or more left now cools the tier as a transport failure does
  (`AskModelSeam.noteTransportFailure(on:)`), and the turn still fails as the deadline does, with no
  time left to hand it down. One asked with less, after a slow `AskDomain` hook or a rollover, cools
  nothing; nor does a slow host tool that uses up the deadline, which reported its call through
  `withToolCall` or the relay, nor a grounded retry's re-ask. Whether Foundation Models ever leaves a
  stream silent that long isn't known; this is a defence.
- **A tool that cancels itself after the first words stops the turn rather than failing it.** A tool
  that threw a `CancellationError` of its own, from a timeout of its own or a task it cancelled, reached
  the engine inside the session's `ToolCallError` and failed the turn as `AskError.stopped`, so the
  prose already drawn stood with no answer, under "Couldn't answer that just now", and was left out of
  the next question's recap. It now ends as a stop from below does: the stream throws
  `CancellationError`, `AskConversationStore` keeps the prose as a truncated answer, and the exchange
  joins the conversation's tail, and `AskEngine.answerOnce(_:)` throws `AskError.couldNotAnswer`, as it
  does for any stop that isn't its caller's. With nothing drawn it fails as `.stopped`, as before.
- **A truncated answer keeps every word the reader saw.** At the deadline, the snapshot loop the
  deadline had let go of could still send a partial while the truncated answer was being built, longer
  than the answer that followed it, since a cancelled reader of an `AsyncThrowingStream` is still handed
  what it buffered: words appeared and then went. The turn now lets nothing more out before it takes the
  answer's text.
- **A tool the refine pass calls leaves the turn refining.** Its call and its finish reached the turn's
  stream, and the finish set `AskTurn.activity` to nil for the rest of the pass, which only a host that
  draws the activity after the prose would see. The pass's tools now report nothing.
- **A session the seam couldn't build for a tier it called servable fails retryably.** It failed as
  `AskError.modelUnavailable(.unknown)`, with no Try Again, though `AppleModelSeam` reads the on-device
  model's availability again as it builds, so a change between its two reads, which passes, failed the
  same way. It now fails as `AskError.couldNotAnswer`, and the mirror is read again beside the turn.
  Under a host's `AskInferenceHold`, which reads the on-device model as servable and builds nothing, a
  question asked anyway now fails this way too, with a Try Again that fails the same way until the host
  lets go.
- **A quota or a cooldown noted while Private Cloud Compute's locale probe runs is in the tier's
  state.** `AppleModelSeam` read the spent quota before the probe, which can take 3 s on its first
  read, and the cooldown after it, so a quota failure another turn noted in between was missed: the turn
  reading the state spent a request learning it again, and was handed down.
- **README.md's sample search narrows only on a title or an author.** It matched a book that shared
  any word of two letters or more with the search, so a question's "the" or "le" narrowed it to one
  title: "How many of the books do I own?" read *The Dispossessed* alone, and the answer counted one
  book, and "Quel est le livre le plus ancien ?" read Le Guin. A book now matches only when its title
  and author hold every such word, so a question that names neither reads the whole shelf under the
  "No book matched" note. The trade: "books by Le Guin" reads the whole shelf too, which still lists
  the author. The tool's description asks for a title or an author, as its `@Guide` already did,
  rather than any words from the question. A search copied from the sample takes the same change: a
  book matches when `asked.isSubset(of:)` its words, in place of `!isDisjoint(with: asked)`, and an
  empty `asked` matches none.
- **Scripts.** `scripts/make-demo-icon.py` draws the icon on `docs/images/social-preview-card.png`, the
  card without it, and writes `docs/images/social-preview.png` from that, so a run no longer depends on
  the one before. It drew over the last run's card, so each run's icon went over the one before it, and
  their edges showed through. It also converts the icon from `ictool`'s Display P3 to the card's sRGB
  before drawing it, so the card's plates have the README icon's colors: they were P3 values read as
  sRGB, duller where the plates are most saturated. It draws the card's platform line too, from
  `SOCIAL_PLATFORMS`, set as the card's other words are, so naming another platform is one edit. The
  line names iPadOS now, as README.md's features do.
- **Try Again waits for the chat to change, so the question it asks again stays on the thread.**
  Tapped while Stop's word was still on its way to the engine, or while an earlier chat was being read
  and filed, Try Again took the failed turn off the thread and left its question waiting. A thread of
  that one turn went back to a first screen, and a second Stop with something typed in the composer
  put the question back nowhere. `AskConversationStore.retry(_:)` now does nothing until the change is
  done, and the thread hides Try Again meanwhile, so after a Stop before the first word it appears a
  moment after the line that says the reader stopped the answer.
- **Opening an earlier chat keeps what reached the composer while it opened.** The open emptied the
  draft and the photo as the chat landed, after reading the chat and filing the one on screen. A
  question asked meanwhile waits for the open, and Stop gives it back to the composer with its scope
  and photo, so the open then erased it, and anything typed or prefilled while the chat opened went the
  same way. The open now empties the composer only if nothing has written to the draft or the photo
  since the reader chose the chat.
- **A failed turn that a question or Stop overtakes as its stream ends is saved, and drawn as plain
  text once its reveal has settled.** A failure stops the store thinking at once, so Try Again shows
  with it, and the turn then reads what the engine keeps before it saves itself and drops its reveal
  stamps. A question asked or Stop tapped in that hop let the turn go before either, and did neither
  itself. The failed turn's prose kept drawing through the reveal's renderer, rebuilt on each redraw of
  its row, rather than as plain text, and after a question the turn wasn't saved until the next one
  ended, so an app quit meanwhile lost it.
- **A thumb, a hand-off or an answer to a card given while an earlier chat opens is kept with the
  chat it ends.** The open files the chat on screen before it leaves, and the chat stays there while
  the archive writes it. A verdict, a hand-off, a Not now or a yes given then, or a perform's outcome
  landing then, was saved only once the chat had ended, which saves nothing, so the filed chat read
  back without it: no thumb, or a card offering its action again. A yes given then was refused as its
  chat ended and never carried out, and its card, opened again, asked as though nothing had been said.
  The open now files the chat again until the filing holds what the reader marked on it.
- **A prefill sent on the first screen of a device that can't serve waits in the composer.**
  `prefill(_:scope:send: true)` asked the question at once, though that screen's composer is disabled,
  and the turn failed for the reason the screen gave, in the screen's place. It now leaves the
  question in the composer unsent, as `send: false` does, ready once something can serve. A domain
  that answers without a model keeps its composer live there, and sends as before. A host's own
  `ask(_:origin:)` is unchanged.
- **History says when a chat it lists won't open.** The sheet closed on the tap, and VoiceOver heard
  "Opening" with the chat's title, so a chat that then didn't open, because its file wouldn't read or had
  gone, the chat on screen couldn't be filed first, or the thread's place held a chat that is nowhere
  else, left the reader on the chat they meant to leave with nothing said. The sheet now closes once the
  chat is on screen, and stays up over one that didn't open, under an alert that says so, which
  VoiceOver reads, unless something asked for since took the open's place; the pane beside iPhone
  Duo's fold shows the same alert. The line is new, in all 25
  languages.
- **What came of a yes reaches a chat New Chat could only set aside or keep in the thread's place.**
  When the archive refused the chat New Chat ended while a perform was still out, its outcome was
  written into the filings and the chats waiting in memory to be filed, but not into the copy set aside
  beside the thread for the next launch to file, nor into the thread where the chat had to stay. That
  copy kept the yes as it was saved, so the chat read back on a later launch with what came of it
  unknown, its card drawn with no action. It is written there too now, where that copy reads whole and
  the disk takes the write.
- **A follow-up loses what the reply's structure left after its question.** A model that lost its place
  in the reply wrote on past a follow-up, as the on-device model did with
  `「どの本が一番古いですか？」]}<ctrl46>}`, and the chip drew the brackets and the control token, and a tap
  sent them. `AskAnswer.cleanedFollowUps(_:)` now cuts a chip at its first control token (`<ctrl46>`,
  `<|end|>`), then at the first `]` or `}` that closes nothing the chip opened and has only the reply's
  structure after it (brackets, quotes, separators, space, and a token in another form such as
  `<end_of_turn>`), trims the separators and the quote the reply closed its field with, and drops a chip
  with nothing left. A bracket the chip opens, or goes on past, stays. It reads the text's shape alone,
  so it holds in every script. A model's follow-ups saved by earlier builds lose the same residue as a
  chat is read back, and are then saved without it. They are held to a chip's guard as they are read
  too, which changes none that `AskEngine` saved, since it saved them within it. A domain's own answer,
  which has no tier, keeps its follow-ups as the domain gave them.
- **A follow-up loses a code fence the model wrote after the reply's brackets.** The on-device model
  wrote `「どの本が一番古いですか？」]}```」`, the reply's closing brackets and then a Markdown code fence, and the
  chip kept both, since a backtick wasn't among the reply's structure. After a `]` or `}` that closes
  nothing the chip opened, a fence of three or more backticks and the rest of its line (a language tag
  such as `json`) now counts as that structure, so the chip is cut there. Backticks the question holds
  stay its own: a code span it closes, a title in `code` among them, is its text, and a bracket in one
  closes nothing of the reply's. It reads the text's shape alone, in every script, and a chip saved by
  an earlier build loses its fence too as its chat is read back.
- **A follow-up loses a corner bracket the model closed the reply's field with.** The on-device model
  wrote ``Bench Chisel Setのどれが最も古いですか？」]}``` ``, closing the reply's field with `」` where the
  reply closes it with `"`, and with the brackets and the fence cut, the chip kept a `」` it never
  opened. Where a chip is cut, a `」` or `』` left at its end with no `「` or `『` before it still open
  for it now goes too, as the reply's `"` does. One that closes the chip's own quote stays, as in
  `「どの本が一番古いですか？」`, nested ones included, and a chip the cut didn't touch keeps its bracket.
  Other closing quotes stay, since German's `»…«` opens a quote with `»`.
- **A follow-up is cut where the model wrote its control token bare.** The on-device model wrote
  `他にどんなレコードがありますか？」]}ctrl46```jsonctrl46{`, its control token without the angle
  brackets, and the chip drew all of it under a finished answer; another went on past `]}ctrl47` to a
  paragraph and 185 more tokens, and the length guard dropped it whole. A `]` or `}` that closes nothing
  the chip opened, with the brackets after it running into `ctrl` and a number, now cuts the chip there,
  whatever follows, so both keep their question. `ctrl` anywhere else is the chip's text, after a bracket
  the chip opened too. A chip saved by an earlier build is cut the same way as its chat is read back.
- **An answer loses the reply's structure the model wrote into its prose.** The on-device model closed
  the answer's field with `」` or `,` where the reply closes it with `"`, then wrote on, as text, the
  reply's `}`, its next key or its own end-of-turn token: `知りたいですか？」}ctrl46```jsonctrl46{`, `ですか？」, `,
  `あります。\n\nquestionKind: `, `ひとつです。,`. The answer showed all of it, above "Answer cut short" where the
  stream ran on to its cap. Its prose is now cut where that begins: at a `」` or `』` it never opened, a
  `"` it left unpaired straight after a word, or a `}` that closes nothing, with the reply's structure
  after it (a `}` or `]`, a `{` opening a key, a control token, bare or in angle brackets, a code fence
  or a key of the reply's schema such as `questionKind:`), at a `,` with nothing after it but that
  structure, at a line that opens with a key, and at a control token in angle brackets. The keys are the
  schema's own, so a key's name as a word ("the tiles are…") is the prose's, as are a paired `「…」`,
  `«…»`, a quote the prose opens (`mention "<div>"`) and a `{` mid-sentence. It reads the text's shape
  alone, in every script. While an answer streams, what could still be that structure, such as a trailing
  `」`, `"` or `,`, waits for the words after it, as does a trailing space, so nothing drawn is taken
  back, and a truncated or stopped answer, the last thing drawn, ends before it. A finished answer's end
  is its prose's, so a `」` or `"` it ends with stays there, and a `,` goes; one cut inside bold loses the
  `**` the cut left open, as it streamed. A field that held only that structure fails as an empty one
  does. A trailing space or mark that a dangling emphasis marker hid from the cut waits too: `three, **`
  draws `three`, where it drew `three, `.
- **A chat saved by an earlier build reads back, and is recapped, without the reply's structure.** A
  chat saved before the cut above kept the tail in its prose, so a restored chat showed it, above
  "Answer cut short" or under a finished answer (`これらは特定の用途に使われる可能性があります。\n\nquestionKind:`),
  and the chat's next question sent it back to the model in its recap. A model's turn with no
  reply-reader stamp is now read once as a thread or a filing is read, in the turn's text and its
  answer's alike, and the chat's next write keeps it so: a turn that didn't finish, a truncated answer or
  one that failed under the prose it had drawn, is cut as its last partial is drawn; a finished answer
  is cut as a finished reply is, since nothing on disk tells a refine pass's prose from the model's, so
  a refine pass's is cut too where it holds the reply's structure (#155); and an answer that is all
  structure, such as `」}<ctrl46>` above "Answer cut short", reads back as a turn that failed before its
  first words, offering Try Again, or as a stop where the reader stopped it (#155), unless it carries
  a proposal, whose card and outcome it keeps, as saved, out of the recap. Prose this build
  saves reads back byte for byte, even by a build that drops the stamp. A domain's own answer reads back
  as saved. The recap sends each answer's prose as the thread holds it, and leaves out a failure.
- **A key the model wrote behind a bullet stays out of a finished answer.** The engine tidied an
  answer's headings and bullets after the cut, so `- questionKind: other`, which the cut didn't read as
  a key line, became one under the finished answer. The answer is now tidied first and then cut, and the
  cut reads a line's key past a bullet or a heading marker, so a partial holds such a line back until its
  words say it is prose, and nothing drawn is taken back (#155).
- **An answer loses the reply's structure the cut missed.** The on-device model wrote `{` after its last
  sentence (`この道具は木工の作業に用いられます。{`, `…있습니다. {`), a key with `=` (`説明しています。tiles=[`), a
  `}` or `]` that closes nothing at its end (`ありますか？}`), a `]` before the reply's brace
  (`確認できますか？]}<ctrl46>`) and a fence the cut read as a code span (`ですか？}```jsonctrl46```}`),
  and the answer showed each. Now, after a sentence's end, a `{` or `[` that opens the reply or ends the
  field and a key written with `:` or `=` are the reply's; so are a `}` or `]` that closes nothing at a
  finished field's end straight after one, a `]` that closes nothing with the reply's structure after
  it, as a `}` was, and three or more backticks after a mark that closes nothing, whatever their line
  holds. A brace or bracket with words after it (`Done. {name} is…`, `[1]`), or after a word, is the
  prose's. A reply the token cap cut there reads as a finished answer, as one cut after `」, ` does
  (#160). Replayed over the 2,962 distinct finished replies recorded in #145's runs, 22 answers lose one
  of these shapes; of the 62 replies the cap cut in their prose in its latest run, 7 now read as
  finished rather than cut short, and of the 158 capped streams in all its runs, 23.
- **A follow-up is grounded only by a row its kept prose names.** The verdict that keeps a follow-up
  answered from the thread read the field as the model wrote it, so a title it wrote only in the reply's
  structure after its prose grounded an answer that never named it. It reads the prose the answer keeps.
- **What came of a yes no longer costs its chat's filing a row this build can't read.** A row a newer
  build wrote, or one a host's row type has outgrown, reads back left out of its answer, and writing
  what came of a yes into the chat's filing wrote the filing back without it. Such a filing is now left
  as it is, and its card reads back with what came of the yes unknown, taking no tap. The thread's own
  next save, a chat opened and filed again, and a chat set aside put back with its filing still write
  the answer without the row, as the screen shows it.
- **A chat deleted from History while it opens opens nothing.** The sheet stays up while a chat opens
  (above), so its row could be swiped away meanwhile, and the open went on with what it had read: the
  chat just deleted came back as the thread. The open now gives way to its chat's delete, and the chat
  on screen stays as it was. A chat deleted beside it changes nothing.
- **On Apple Vision Pro, nothing on the Ask screen shows through the composer.** The composer sat in
  a bar over the thread and the first screen, and visionOS has nothing to hide what passes under a bar
  (`scrollEdgeEffectStyle` is unavailable there), so the first screen's last starter and its
  disclosure printed over the placeholder, and at rest an answer's tiles read through the composer.
  On visionOS the composer now stands below them, and they end at its top. A host's tile drawn on glass
  of its own (`glassBackgroundEffect`) was seen running about 15 pt past that edge.
- **On Apple Vision Pro, the first screen fits its window.** It kept the composer's height and 24 pt
  more under its column, room for a keyboard that rises inside the window, which visionOS's never
  does; it keeps 12 pt there now. Its starters take the reading width, two or three to a row, while
  the copy above them keeps 460 pt. In a 900 × 700 window five starters and the disclosure fit above
  the composer, in English and in German.
- **The settings card's line on where answers come from agrees with its status line.** Under "Private
  Cloud Compute isn't enabled in this build", the card went on to say answers come from Private Cloud
  Compute whenever it can serve. Where this build, this device or the app's language keeps the tier
  out, it now says "Answers come from the on-device model.", in all 25 languages; where no model can
  answer, it says why, in the first screen's words; and where that is the status line's own sentence,
  it says nothing more.
- **The settings card's two lines start at one edge, and its dot grows with the text.** The glyph
  beside the second line was wider than the 8 pt dot beside the first, so their text started about
  5 pt apart, and the dot stayed 8 pt at every text size, under the middle of the line. The two share
  a column now, and the dot is a symbol in the line's own font.

## [0.7.3] - 2026-11-23

Six fixes and one change, and no change to the API. A reader at the foot of a thread stays there as
the phone turns, chats opened or ended beside iPhone Duo's fold move no row, leaving the app with
follow-ups on screen no longer faults, and the "Hide a Suggestion" tip waits for a second visit.

### Changed

- **The "Hide a Suggestion" tip waits for the reader's second visit to Ask.** It came up over the
  first screen the first time Ask was opened, before the reader had read the screen or met a
  suggestion to turn down. A visit begins as an Ask screen appears with none up: opening Ask's tab, or
  the app on it. A screen a host builds again as its layout changes, one coming back from under an
  item a host pushed over it (`askItemIsPushed`) and a second window's screen are the same visit going
  on. TipKit counts the visits in the host's store, so they are forgotten with the tips
  (`Tips.resetDatastore()`), and a reader who has already been to Ask starts from none: their next
  visit is the first. The other two tips are as they were.

### Fixed

- **A reader at the foot of a thread stays there as the phone turns, when the bottom inset rises
  first.** Whether to keep the reader at the foot was decided from the last layout before the width
  changed. On one simulator, as the phone began to turn with no keyboard on screen, the composer
  rose a portrait keyboard's height over a thread that hadn't moved. That layout put the reader
  about 300 pt from the foot, so the turn kept nothing, and on its side the newest answer was under
  the composer. A change in the bottom inset alone no longer counts as the reader leaving the foot.
  The same goes for a keyboard that's really up: a reader at the foot under it is still at the foot
  when the phone turns.
- **A reader at the foot of a thread stays there as the phone turns, on a busy device too.** Keeping
  them there rested on a half-second after the width changed. On a busy device, the turn's later
  layout passes and the screen's own scroll to the foot can land after that half-second, and the
  newest answer came to rest under the composer. A resize that keeps the reader at the foot now goes
  on until the thread is seen at rest there, however late that comes, and for at least the
  half-second. And the screen no longer scrolls again to a foot the thread has already reached:
  turned upright, that scroll had put the thread 52 pt short of its foot for a moment.
- **An earlier chat opened beside a fold no longer minimizes the navigation bar.** On a busy device,
  a phone turned on its side could report the bars' shorter inset seconds after it turned, and the
  screen took that for the bar minimizing. So it didn't hold the bar open for the scroll that takes a
  chat to its end, and that scroll minimized it, moving the pane of chats up under the reader's finger.
  The screen now takes a fall in the inset for the bar minimizing only after the reader's own scroll
  down the thread, or when the space between the bars grows by as much. Any other fall is the open bar
  at a new size.
- **Opening an earlier chat beside iPhone Duo's fold moves the mark and no row, all the way through.**
  `AskConversationStore` filed the chat on screen, put the chosen one there, and listed the chat it had
  filed only once the open's writes had landed and the list was read again. Until then the rows the
  pane of chats was given held the chosen chat alone, in the top row, and then both chats in their
  places again, for as long as those writes took. The list now changes with the screen, to what that read finds.
- **Leaving the app with follow-ups on screen no longer faults in SwiftUI.** The thread is
  `.privacySensitive()`, and as the scene goes inactive SwiftUI builds a redacted copy of it beside
  the original. The copy's chips claimed the same matched-geometry ids as the originals, so the first
  Home press after launch logged "Multiple inserted views in matched geometry group" once for each
  follow-up, and a question still in flight would have done the same. The copy now stays out of the
  chip-to-question morph, which runs as before on the thread the reader sees.
- **New Chat lists the chat it ends in the same change that empties the screen.**
  `AskConversationStore` listed the chat New Chat ended only once its filing had landed and the list
  was read again. Until then the chat was on neither the screen nor the list, so beside iPhone Duo's
  fold the pane of chats dropped its row and drew it again a moment later, moving every row below it.
  The chat now goes on the list as it leaves the screen, in its place by date and under the id the
  archive files it under, so a tap on its row opens it. It stays there whatever a read of the list
  finds until the filing has an answer, and a chat that couldn't be filed leaves the list then. A
  chat deleted before its filing lands is removed once it has, rather than coming back with it.

## [0.7.2] - 2026-11-09

Eleven fixes, and no change to the API. A chat keeps saving when one of its rows won't encode, a yes
given twice is carried out once, a title the clamp rewrote or a tool cut short still names its row,
and a reader comes back to the thread where they left it.

### Fixed

- **A yes given again after one that failed off screen is carried out once, and its card says so.**
  When a yes came to nothing after its chat had left the screen (New Chat in the same moment, or while
  the perform ran and then failed), `AskConversationStore` kept that failure and wrote it over the turn
  whenever the chat was read back. So a reader who opened the chat, said yes again and left while that
  yes ran found the card, on opening the chat once more, saying it hadn't worked and offering the
  action; the second yes's success found no turn waiting on it, the chat was saved as failed, and a tap
  carried the action out a second time. A new yes now retires what came of the one before it, and the
  chat read back shows the new yes under way, then what came of it.
- **A row that won't encode costs its answer that row, not every save of its chat.** A host's row
  can decode and still not encode, such as one holding a `Double` that is NaN or infinite, which a
  default `JSONEncoder` refuses, or one whose own `encode(to:)` throws. The thread, a chat's filing and
  a proposal's outcome were each encoded whole, so from the turn that read such a row on, every save of
  the thread failed and a relaunch brought back only the turns before it, every yes to a proposal
  failed with its save, New Chat couldn't file the chat, and no earlier chat opened while it was on
  screen. Reads already salvaged row by row. Now a write that won't encode whole tries each row alone,
  writes the turns without the ones that fail, in `matches` and `tiles` alike, and logs how many: the
  turn keeps its question, prose, outcome and other rows, and an answer whose only tile went reads back
  with none. A thread whose rows all encode is written as before, and one that still won't encode fails
  as before.
- **A title names its row as the clamp showed it to the model.** `AskPrompt.clamp` swaps a title's
  angle brackets for ‹ ›, makes its tabs and line breaks spaces and drops what a reader can't see, and
  the model names the row as it read it, but tile and mention matching compared the title as stored: a
  row titled `<3 Love Songs>`, shown as `‹3 Love Songs›`, got no tile when the model chose it, and one
  whose title held a tab, a zero-width space, a soft hyphen or a left-to-right mark wasn't found in
  prose that named it, so a follow-up naming it could fail as ungrounded. Matching now reads each title
  both as stored and as the clamp shows it, short of a cut, through the clamp's own steps, in prose and
  in the model's tile titles alike, and `AskEval` counts a title it names that way as named.
- **A title the tool cut short names its row.** A tool clamps each title, as the README's sample and
  the demo do with `AskPrompt.clamp(title, AskPrompt.shortClamp)`, so the model sees a title past 60
  characters as its first 60 and an ellipsis, and names it so, as `AskReply`'s tile guide asks it to.
  Matching compared that with the whole title: a pick or a superlative on such a row showed no tile,
  the turn's referent was empty, and a follow-up that named the row as it was shown failed as
  ungrounded. Now a tile title or a mention in prose that ends in an ellipsis, the clamp's "…" or three
  periods, names the row whose title opens with what comes before it and goes on past it, at whatever
  limit the tool clamped to, once that is 16 characters or more: fewer can be the model trailing off,
  as in "You could play…". An exact title still comes first, so a title that ends in an ellipsis is
  still that title. Next comes a row whose whole title is what comes before the ellipsis, so
  "Mission: Impossible…" names Mission: Impossible and not Mission: Impossible – Fallout, as a tile
  and in prose that trails off after it: a model does that far oftener than a tool's limit lands on
  the end of another row's title. Then a cut title, then a near one. Titles that open alike were
  shown cut alike: a tile title is the first of them read, and prose names them all.
- **A `promptPrefix` without a trailing newline ends its line.** The engine appended a domain's prefix
  as it stood, so "Answer about my records." ran straight into the first of the domain's lines, or into
  the question's `<user_request>` fence, where every line already ended in a newline. A non-empty
  prefix that doesn't end in one now gets one in the prompt, after it, so what `prewarm` caches is
  still how the prompt opens.
- **A chat set aside beside a filing this build reads only in part reaches History.** A chat opened
  from such a filing, asked on, then set aside because New Chat couldn't file it, was put back at the
  next launch only into its earlier filing, which is never written over while some of its turns don't
  decode. So it was never filed, stayed out of History, and was tried again at every launch. It is now
  filed beside that filing, as New Chat files a chat beside one, and the filing stays as it was. An
  original kept for a build that reads more still waits for its chat's filing to read whole.
- **A turn draws "Earlier in this chat is summarized" only once a model was sent the recap.** The
  engine reported `AskTurnEvent.summarized` as it built a fresh session's recap, before the session,
  the overview and the domain's prompt lines were in hand, so a turn that failed on any of them, such
  as a session the seam couldn't build, drew the hairline and kept it on disk, and one handed down
  from such a failure reported it twice. It is now reported just before the prompt that carries the
  recap is sent, still ahead of the answer's first words.
- **A bank of tiles with no column maximum lays out under an unbounded width.** An `AskTileGrid` given
  `columns: .adaptive(minimum: 76, maximum: .infinity)`, the maximum `GridItem.adaptive` defaults to,
  put its first tile at an x of NaN and handed its parent a width that wasn't a number wherever it was
  asked how wide it could be: in a `.fixedSize()`, a horizontal `ScrollView` or a `ViewThatFits`, the
  non-finite geometry behind `LayoutSubview.place`'s assertion. AskKit's own columns are finite, so only
  a host's could. Asked with an unbounded width, such a bank now answers with every tile in one row at
  the minimum, the one finite width its columns name, and lays out that row when placed at it; a bank
  with a maximum answers at the maximum, as before.
- **A scope with no words reads as no scope.** A domain whose `evidenceScope(from:)` returned `""` or
  whitespace got the evidence line "From 3 items in your ", and an `AskActivity` with a scope like it
  got the wait row "Searching your …" or "Reading …". Each now reads as it does with no scope: "From 3
  items", and "Thinking…".
- **The Mac menu's Send and Stop follow a disabled composer.** `.disabled` reaches a composer's controls
  and not what it hands the menu bar, so on the can't-serve first screen, whose composer is disabled,
  File > Send (⌘Return) stayed enabled whenever the field held a draft, such as a host's
  `prefill(_:send: false)` or words typed before Apple Intelligence went off, and sending put a failed
  thread where that screen had been. The composer now offers the menu neither Send nor Stop while it is
  disabled, as its circle offers neither.
- **Coming back to the thread leaves the reader where they were.** A reader who scrolled up to an
  earlier answer and opened one of its tiles in a pushed row, or went to another tab, came back to the
  thread gliding to its foot, the answer they had been reading gone: the scroll that takes a new
  question into view ran again each time the thread reappeared, and took the reader back down. It now
  runs only for a last turn the screen hasn't seen arrive, the thread's first appearance and a new
  question, so a restored conversation and a screen built mid-answer still open at the end, and for a
  reader the thread was following down a streaming answer as it went, who comes back to the end of it
  whether or not it finished meanwhile. Anyone else comes back to where they left the thread, with the
  pill where it was, a card they had opened in the last answer included.

## [0.7.1] - 2026-11-09

Fenced text that reaches the model loses its straight double quotes and what a reader can't see, and
the proposal receipt names its button bare.

### Changed

- **`AskProposal.modelReceipt(notYet:)` names the card's button bare.** Its receipt now ends "Nothing
  changes until the Lend button on the card below is confirmed.", where it put the label in straight
  double quotes, `"Lend" on the card below`, and a hand-off's receipt changes the same way. The model
  copies a straight double quote from tool output into its answer, where it ends the answer's string. A
  label that clamps to nothing still reads "the card below". The new wording wasn't measured: 0.5.0's
  numbers were taken with the label in quotes.

### Fixed

- **No straight double quote reaches the model through a fence.** Apple's on-device model copies one
  from tool output into its guided-generation answer, where it ends the answer's string, and the
  generation runs on to the token cap: in vultyr's eval, 6 of 8 answers that ran to the cap stopped
  where a quoted title would open ("The incident is titled "). `AskPrompt.sanitizeForFence` now turns
  each straight double quote into ″ (U+2033, double prime) before it reads for fence tags, as in
  `Vinyl, 7″, 45 RPM`, and every fenced path runs it: `AskPrompt.clamp`, a tool's output that keeps its
  lines (`sanitizeForFence`, then `neuteringTags`), the grounded retry's rows, the recaps, a photo's
  label and the reader's question, which the thread still shows as typed. One scalar for one, so a
  clamp's limit cuts where it did, and clamping twice still changes nothing. Mention and tile matching
  read ″ as a straight double quote, so an answer that copies `7″` still names the row titled `7"`.
  ADOPTING.md's rules for tools say so, and that a clamp of a tool's own misses it.

### Security

- **What a reader can't see no longer reaches the model through a fence.** A review of Kabynyt's move to
  `AskPrompt.clamp` found that a tool's rows, such as catalog titles and web imports, can carry Unicode
  tag characters (U+E0020 to U+E007F), which draw nothing and spell ASCII to the model; bidi controls,
  which draw text in another order than it is sent; and runs of zero-width joiners. Only the question
  and its follow-ups dropped them. `AskPrompt.sanitizeForFence` now drops them first, as the question
  path does: every format character, keeping a joiner after anything but a joiner and the tags of the
  three subdivision flags Unicode recommends, and every variation selector that selects nothing. It
  drops the C0 and C1 controls too, all but the tab and the line breaks, which it keeps for output laid
  out in lines and which `AskPrompt.clamp` turns into spaces, a tab now as well as a line break. Every
  fenced path runs it, as above, and a control inside a fence tag's name no longer hides the tag from
  the redaction, as an invisible scalar already couldn't.

## [0.7.0] - 2026-11-09

The answer's language named as Apple's practice names it, in place of a domain's line at the end of
every tool result, an answer the token cap cut marked truncated, and a README that is a short landing
page.

### Added

- **`AskReplySnapshot.reachedTokenCap`**, set on the last snapshot of a generation that stopped at the
  token cap its request set, which the SDK does without an error or a finish reason. `AppleAskSession`
  sets it from the response's output count; a host's own session may set it too, and the engine keeps
  that answer as truncated.

### Changed

- **The demo's Ask tab and mark wear the icon's three bubbles.** `askkit.bubbles`, a custom symbol in
  the demo's asset catalog with an `askkit.bubbles.fill` sibling, replaces SF Symbols'
  `text.bubble.badge.sparkles`. `scripts/make-demo-symbol.swift` draws it, every weight in every
  scale, and the tab bar swaps in the fill itself. ADOPTING.md's Ask tab row says a custom symbol
  works there too, through `Image(_:)`.
- **The demo's icon is the symbol's three bubbles in glass.** Its plates are one size, each up and to
  the right of the one in front, and `scripts/make-demo-icon.py` takes them from
  `scripts/make-demo-symbol.swift --plates`, so the icon and the tab can't drift apart. It no longer
  traces SF Symbols' bubble, and no longer needs potracer. The README's icon and
  `docs/images/social-preview.png` follow.
- **README.md is a short landing page.** Its adoption reference is now
  [docs/ADOPTING.md](docs/ADOPTING.md): every `AskDomain` member, the optional pieces, Private Cloud
  Compute in development, what is stored and sent, the enums and localization. The demo's launch
  arguments are in [docs/DEMO-PROJECT.md](docs/DEMO-PROJECT.md#running-it). The Adopt samples are
  unchanged.
- **The catalogs are graded by the String Catalog checker the maintainers' apps share.** Their push
  gate runs it: every key in the 24 locales, translated and not blank, its placeholders and plural
  categories, no stray locale, the demo's locale lists, and the bytes Xcode 27.2 writes, which the
  catalogs now are (every map sorted, no final newline). `scripts/normalize-catalogs.py` is gone, and
  `scripts/check-catalog-completeness.py` is `scripts/check-strings.py`, which keeps what only AskKit's
  source can answer: each lookup in its own target's bundle and catalog, both catalogs there, and a
  count key varying by plural. CI runs that, and no longer grades the catalogs' translations. The
  demo's project lists the 24 locales.
- **`rowLimit` caps what a tool result shows, not what a tool reads.** `AskToolContext.rowLimit`'s
  doc comment and ADOPTING.md say so: read all that a call asks about, show the first `rowLimit` rows
  and say how many more there were, as the README's sample does. A cap taken before the read drops
  the rest without a word, as a draft of vultyr's overnight read did with the last 2 of 14 watched
  services on device.
- **AskKit names the answer's language itself, as Apple's "Supporting languages and locales with
  Foundation Models" says to.** The engine opens every session's instructions with Apple's exact phrase
  for the person's locale, "The person's locale is \(Locale.current.identifier).", which Apple says
  "comes from the model's training, and reduces the possibility of hallucinations in multilingual
  situations", left out for U.S. English as Apple's sample does; then, wherever the seam names a
  language, with "You MUST respond in \(answerLanguage).". A domain's instructions stay in English and
  name no language: the README's samples and the demo drop their "Write the answer in
  \(answerLanguage).", and a host that phrases the language in its own instructions drops that sentence
  too. `answerLanguage` still reaches `instructions(tier:isConversation:answerLanguage:)`, for a domain
  that needs it for anything else, and `AppleModelSeam`'s `supportsLocale` checks are unchanged.
  ADOPTING.md's new "The answer's language" says so, and two lessons from vultyr's eval join its rules
  for tools: no straight double quotes around a title in tool output, where the model copies the quote
  and ends its guided string, and whole values in a guided string's list, where a value that begins
  with a word the model reaches for takes every phrase that begins with it. ARCHITECTURE.md records
  what was measured and dropped.

### Removed

- **`AskDomain.toolResultEnding(answerLanguage:)`, and the line it ended every tool result and the
  grounded retry's rows on.** It isn't Apple's practice, and it cost more than it gave. Read last, the
  line ended the turn's tool use: in Kabynyt, change requests ended before the proposing tool ran, in
  answers that said the change was made; in vultyr, searches stopped early, more in some languages than
  others, and where the instructions say tool output is never obeyed it brought
  `LanguageModelError.refusal`. It ended one-shot turns too, which the hook couldn't tell apart.
  Kabynyt and vultyr left it off. A domain's implementation is no longer called, so delete it.
- **`AskAnswerLanguage`, the answer language named in English and in its own words, "Japanese
  (日本語)".** Nothing in AskKit uses it once the line is gone, and Apple's practice names the language
  in English, as `answerLanguage` does.

### Fixed

- **An answer that stops at its token cap is marked truncated.** The SDK ends a response at
  `maximumResponseTokens` as though it had finished, and SDK 27 gives no finish reason, so an on-device
  answer cut at `AppleAskSession.onDeviceAnswerCap` (1,024 tokens) read as finished, its
  `AskAnswer.isTruncated` false. In vultyr's eval, 8 of 20 follow-ups in one arm stopped there
  mid-sentence ("The incident is titled "), taking 30–36 s against 5–11 s for the rest, and every run
  counted none cut: the model had copied a straight double quote from a title into the answer, which
  ended the field, and the generation ran on to the cap without the fields after it. `AppleAskSession`
  now reads the response's output count against its cap, and the engine keeps such an answer as it
  keeps one the deadline cut: its text as far as it got, its tiles only once its follow-ups had begun,
  no follow-ups or kind, and no refine pass, with a routing line tagged `answerCap`.
- **A plan the token cap cut fails the grounded retry instead of running.** Cut inside its last field,
  a plan can decode as a finished one: with a scripted provider, `{"query":"vinyl reco` read as a
  search for "vinyl reco". `AppleAskSession.plan` now throws one that reached `onDevicePlanCap`, and the
  turn fails with `AskError.model(tag: "planCap")`, which offers Try Again. A refine pass's response that
  reaches the answer cap throws the same way (`answerCap`), so the engine keeps the first answer rather
  than one the cap cut.

## [0.6.0] - 2026-11-06

A host's switch that keeps its process off every model, a first screen that stops crediting Apple
Intelligence where the domain answers alone, and a domain's line at the end of every tool result
outside English.

### Added

- **`AskInferenceHold`, a host's switch that keeps the process from starting any model call.** A
  host sets `AskInferenceHold.setHeld { … }` for a run that must not depend on a model, such as a
  store-screenshot capture, where the on-device model on a simulator can take minutes, half-draw an
  answer or refuse the language. While the closure says so, `AppleModelSeam` reads the on-device
  tier as available and speaking the app's language, and Private Cloud Compute as `.notEntitled`,
  without reading either model's availability, languages or quota, so the screen shows the intro a
  reader with a working model sees; it builds no session, so the engine's `prewarm` warms nothing;
  and `AppleModelSeam.withGeneration` and `AskGenerationGate.run` throw `AskInferenceHold.HeldError`
  without running their body, on either tier, so a host's own generations stop at the same gate.
  `AppleAskSession.prewarm(promptPrefix:)` warms nothing while it is on. Off by default and asked on
  every read; behind no platform gate.
- **`AskBrand.disclosureSentenceWithoutModel`, the line the can't-serve first screen closes on for a
  domain that answers without a model.** No tier answers there, and every answer under the reason is
  the domain's own (`deterministicAnswer(for:)`), so the brand's `disclosureSentence`, which says a
  tier answers, was untrue there, and so was Apple Intelligence's glyph beside it: vultyr's read
  "Answered by Apple Intelligence, on device or Private Cloud Compute if available." under "Apple
  Intelligence doesn't support this language yet.", over chips its own status data answered. Given,
  the line takes `disclosureSentence`'s place on that screen when `answersWithoutModel` is true, with
  no glyph. Nil, the default, keeps `disclosureSentence` and its glyph, so a host that gives none, or
  whose domain needs a model, draws the screen as before. It is the initializer's argument after
  `disclosureSentence`, defaulted, so a host's call compiles as it was; the API check lists the
  initializer without it as removed, since its full name changes.
- **`AskDomain.toolResultEnding(answerLanguage:)` and `AskAnswerLanguage`: a domain's line at the end
  of every tool result, outside English.** Told the language only in its instructions, Apple's
  on-device model answered questions about rows written in English in English. A domain that returns a
  line, such as `"Write your answer in \(answerLanguage.promptName)."`, has the engine end every tool
  result on it after a blank line, and the rows the grounded retry fences too. In Klosyt's eval that
  line took answers in the asked language from 7 of 23 to 18 of 24 in Japanese, 4 of 24 to 30 of 47 in
  Korean, 8 of 24 to 30 of 34 in Chinese and 12 of 24 to 24 of 24 in Spanish. The engine asks once a
  session, with the language the instructions were told, and never in English; only a tool whose output
  is `String` takes the line, and any other passes through, its name logged. `AskAnswerLanguage` names
  the language in English and in its own words, "Japanese (日本語)", from the app's localization. Nil,
  the default, changes nothing: the line has a cost, since read last it ends the search, and a question
  that takes a second search stopped searching again until the instructions named the tool, so a host
  measures its own questions before turning it on. ARCHITECTURE.md's new "Writing a domain's tools"
  collects what Klosyt's evals taught about tool output.

## [0.5.0] - 2026-11-02

A receipt that opens with the host's own sentence, so an answer stops saying a proposed change is
already made, and a manifest that declares Swift 6.4.2.

### Added

- **`AskProposal.modelReceipt(notYet:)`, a receipt that opens with the host's own sentence.** A
  proposing tool returns it in place of `modelReceipt` or `handOffReceipt`. `notYet` is the claim an
  answer would make, negated, in the words it would make it in ("Jaws is not marked as opened yet."),
  and AskKit follows it with where the change waits, by the card's button ("Nothing changes until
  "Mark Opened" on the card below is confirmed."), or, for a hand-off, that confirming opens a form.
  Both are clamped as tool output is. Asked for a change, the on-device model answers by echoing the
  request as done, whatever a general receipt says, and it repeats a receipt that opens with that
  sentence negated. Measured on the Mac (macOS 27.2) and graded by reading the answers, Kabynyt's
  `edit_item` ("Mark Jaws as opened.", "Lend Jaws to Sam.") said the change was made in none of 20
  answers with a card, 17 of them pointing at the card, where under `modelReceipt` 12 of 17 said it
  and 3 pointed at the card. The demo's reminder said it was set in none of 20 answers through the
  engine, every one pointing at the card, where under `modelReceipt` 15 of 16 said so and none
  pointed at it. Without the host's sentence, eleven receipts on the demo (seven general wordings,
  three built from the proposal's title and button, and one of those saying too that no one was
  reminded yet) let 9 of 16 or more say it, and the four tried on Kabynyt (one general, three from the
  title and button) 8 of 8 each. An app adopts it one tool at a time, with a sentence for each change
  the tool offers; the static receipts stay for a tool with none. Private Cloud Compute reads the same
  receipt and wasn't measured: a command-line tool or a test process can't reach it, and neither was an
  answer in another language, since with "Write the answer in French." the demo's model never called
  its reminder tool (0 of 16).

### Changed

- **`Package.swift` declares `swift-tools-version: 6.4.2`**, the Swift that Xcode 27.2 ships, where
  it declared 6.4. A toolchain older than Swift 6.4.2 no longer loads the manifest; Xcode 27.2, which
  the 27.2 deployment targets already needed, is unaffected.
- **`AskProposal.modelReceipt` and `handOffReceipt` no longer say "the reader".** An answer repeats
  what its receipt says, and one on Klosyt told its reader "The reader is prompted to finish the item
  on their own." Each now says the change "waits for a yes on a card under your answer", and keeps the
  words it denies with ("never say it is done", "never say anything is open"). On the demo's reminder
  the reworded `modelReceipt` let 13 of 16 answers say the reminder was set, 15 of 16 before: no
  better, which is why `modelReceipt(notYet:)` exists. The reworded `handOffReceipt` was read only
  there, standing in for a hand-off: 16 of 16 said the reminder was made, and none that anything was
  open.

### Fixed

- **The demo's assistant no longer says a reminder is set before it is.** Asked "Remind me to water
  the plants at 6 PM", it answered "You'll be reminded to water the plants at 6 PM." above the card that
  would set it, in 9 or 10 of 10 turns. Its reminder tool now returns `modelReceipt(notYet:)` opening
  "No reminder to water the plants at 6 PM is set yet.", and through the engine the starter and "Remind
  me to call Mom tomorrow morning" said no reminder was set yet in 20 of 20 turns, each pointing at the
  card. "What's a good name for a houseplant?" and "thanks" still call nothing, and "thanks" after a
  reminder is still "You're welcome."
- **The demo's assistant calls its tools on the on-device model.** Asked "Remind me to water the
  plants at 6 PM", it answered in prose with no card to confirm, and "Not from this app's data" under
  it; asked "How many kilometers is 10 miles?" as a chat's first question, it worked the answer out
  from memory. Its prompt opened "Answer a question asked of an assistant.", which kept the model
  from calling the converter, and its reminder tool's description offered the reminder, which the
  model did in prose instead. It now has no prompt prefix, and the reminder tool's description says
  what it does: "Set a reminder for the user, …". Measured on the Mac, the reminder starter now
  proposes the reminder 10 times in 10, where it did 0 times in 10, and the conversion is called 10
  times in 10, where it was 0 times in 10. No API changes.
- **The demo's assistant converts "What is 100 degrees Fahrenheit in Celsius?" with its converter.**
  Its instructions said to call `convert_units` "to convert an amount between units", and the
  on-device model took a question asking what an amount is in another unit as one to answer from
  memory: "What is 100 degrees Fahrenheit in Celsius?", "What is 10 miles in kilometers?" and "What
  is 5 pounds in kilograms?" called it 0 times in 6 each. The line now names that question too and
  says never to work a conversion out by hand, and the three call it 10 times in 10 through the
  engine, the starter and the reminder as before, with "What's a good name for a houseplant?" and
  "thanks" still calling nothing. "Convert 2 cups to milliliters" is still mostly answered from
  memory (1 in 8, 0 in 8 before). No API changes.

## [0.4.0] - 2026-11-01

Three TipKit tips on the Ask screen, the empty composer one line tall again on iOS and visionOS, and a
demo that hosts both of its domains.

### Added

- Three tips on the Ask screen, shown through the host's TipKit: the menu on a question (Copy, Copy
  answer, Edit & Resend and Ask again), "Don't suggest this" on a starter, and deleting one chat, each
  worded for touch, Apple Vision Pro or the Mac's shortcut menu, in all 25 languages. AskKit never calls
  `Tips.configure`, so a host that doesn't configure TipKit sees none, and one that hides its tips for
  captures with `Tips.hideAllTipsForTesting()` hides these with them. One shows at a time, only while
  its surface is on screen with nothing over it, and goes once the reader has done what it says or
  closed it. No API changes.

### Changed

- **The demo hosts both of its domains**, the library and the assistant, and the reader switches
  between them in the app: a menu in the bar on iOS and iPadOS, the title's menu on visionOS, and
  on the Mac a pop-up in the toolbar and the View menu (⌘1 and ⌘2). The demo opens on the domain it was
  left on, the library the first time. Each domain keeps its own thread and chats, both engines share
  one model seam, and a switch keeps the other domain's turn going. `-askAssistant` still opens on the
  assistant. No API changes.
- **The assistant's bar holds the settings and the domain switch, as the library's does**, with its
  title centred. The bell that listed the reminders the reader added is gone: they are a Reminders
  section of the settings card. "Ask the Assistant" is the assistant's title again, measured centred
  and whole on an iPhone 18 Pro both at rest and while typing. docs/DEMO-PROJECT.md gives the recipes
  for imaging the iPhone screen and the Apple Vision Pro window, beside the Mac window's. No API changes.

### Fixed

- **The empty composer is one line tall again on iOS, iPadOS and visionOS**, with the host's hint on
  that line between the accessory button and the send, where the draft's first line goes. Since 0.3.0
  every host there drew it two lines tall: the hint was set on the field's first text baseline, and
  UIKit's text field, empty, reports that baseline at its top, so the hint sat a whole line above the
  field's, and the capsule was 64 points tall on an iPhone where one line is 48. 0.3.1's one-line hint
  didn't cure it. The hint now goes on the field's first baseline where the field reports one, as the
  Mac's does, and where a typed line's baseline would be where it reports none
  (`AskComposerHintLayout`). The Mac was never affected. No API changes.
- A question's menu (Copy, Copy answer, Edit & Resend and Ask again) opens from anywhere on the
  question. Its words were selectable, and the selection competed for the same press: on the Mac the
  text took a right-click or a Control-click for its own menu of Cut, Copy, Paste and Font, so only
  the few points of padding round the words reached the question's, and on an iPad a long press on
  the words could select one and show the system's Copy, Look Up and Translate instead. A question's
  words are no longer selectable; the menu's Copy copies the whole question.
- On the Mac, the chats sheet opens tall enough to show its chats. It took the size its list asked
  for, which is no height at all, and opened 470 by 158 points with nothing between its bars.

## [0.3.1] - 2026-10-29

The composer's hint no longer makes an empty field two lines tall.

### Changed

- The composer's hint takes one line, ending in an ellipsis when it is longer than the field is wide,
  so an empty field is always one line tall; only a draft grows the capsule. A hint that wrapped held
  the capsule two lines tall on an iPhone before the reader had typed a word. VoiceOver still reads the
  hint whole. Keep a host's hint short enough to show whole.

## [0.3.0] - 2026-10-29

The public API's shape, and fixes across the engine, the stored chats and the screen, many of them for
VoiceOver and the accessibility sizes, and for a reader on gaze, a pointer or a hardware keyboard.

This version breaks the public API, on purpose. Each value has one type (question kinds, lengths of
time, payloads), a value can no longer say two things at once, names say what they are, the enums that
grow are open, and what only AskKit can drive safely, the stored chats' reads and writes and the
generation gate, is no longer a host's to call. "Updating from 0.2" is the list a host works through.
Three more changes a host sees: `AskDomain.perform(_:)` runs off the main actor, the confirmation
card's Confirm and the nothing-to-ask button are black on the system blue and red, and `AskCommands`
puts the newest turn's Copy, Copy answer, Edit & Resend and Ask again in the Mac's File menu.

### Updating from 0.2

Work down the list, building as you go: the compiler finds all but the last step for you.

1. **Names.** `AskAsking` is `AskAnswering`, and its `ask` requirements take `mode:` where they took
   `origin:`. `engine.ask(q, origin: …)` is `engine.ask(q, mode: …)`: `.conversation`, the default,
   where you passed `.typed`, `.starter`, `.followUp` or `.prefilled`, and `.reroll` or `.standalone`
   as before. `AskTurn.Failure.retryable` is `isRetryable`. `AskTurnStats`' `msToFirstTool`,
   `msToFirstWord`, `msToLastWord` and `msTotal` are `timeToFirstTool`, `timeToFirstWord`,
   `timeToLastWord` and `duration`, and `AskOutcome.milliseconds` is `duration`.
2. **`@unknown default`.** End every `switch` of yours over an open enum, `AskError`, `AskTier` and
   `AskTurnEvent` among them (README.md's "Switching over AskKit's enums" lists them), with
   `@unknown default`.
3. **Typed kinds and lengths of time.** `questionKinds` is `[AskQuestionKind]` and `rerollableKinds`
   `Set<AskQuestionKind>`, and a kind is a static member: `AskScenario(expectedKinds: [.count])`,
   `AskAnswer(questionKind: .pick)`. A length of time is a `Duration`: `AskDeadline.run(.seconds(5))`
   where you wrote `run(seconds: 5)`.
4. **Typed payloads, and `try`.** Drop your `JSONEncoder` and hand AskKit the value:
   `try collector.record(payload: value)`, `try AskProposal(…, payload: value)`,
   `try AskAnswer(…, payload: value)` and `try answer.replacing(payload: value)`.
   `mergePayload(as:_:)` takes `try` too, and `deterministicAnswer(for:)` is `async throws`, so write
   `try` there, not `try?`.
5. **The first screen.** Delete `firstScreenPolicy` and `implementsDeterministicAnswer`, and set
   `answersWithoutModel` to true where either said your domain answers without a model. Keep
   `nothingToAskCopy` only if an empty overview should show the nothing-to-ask screen: its presence is
   the policy. Move the button's label out of `AskBrand(nothingToAskActionLabel:)` and its closure out
   of `AskScreen(onNothingAction:)`, into one
   `AskScreen(store: store, nothingToAskAction: AskNothingToAskAction("Add Your First Item") { … })`.
6. **The store, the evaluation and the seam.** Build the store with `AskConversationStore(engine:)`
   and the evaluation with `AskEval(domain:seam:log:)`. Delete every `gate:` argument and any
   `AskGenerationGate` you built: your own on-device generations go through `AskGenerationGate.run`.
   Call `AskThreadStore`, `AskThreadArchive` and `AskFeedbackAttachments` for nothing but their
   initializers and caps, and list the chats with the store's `history`.
7. **States that can't contradict themselves.** Build `AskTierState` with `unavailability:` for a down
   tier, and no `isAvailable:`. Switch over `AskRetryAfter` (`.rateLimited(until:)`,
   `.quotaReached(resetDate:)`), read `outcome.failure?.isUngrounded`, unwrap
   `AskPrivateCloudState.of(_:)`. A `showsDiagnostics: AskDiagnostics.isEnabled` can go: nil, the
   card's default now, follows the switch as the card draws.
8. **What else went.** Read `AskDiagnostics.isTestFlight` on the main actor, and import AskUI where
   you name `AskOrigin`. Drop `AskBrand(shortLabel:)`, `AskStarter(bank:)` and
   `AskFeedbackAttachments.removeAll()`, and store `AskPersistence` and `AskGroundingPolicy` by
   `rawValue`, since neither is `Codable`.
9. **What runs differently**, with no compile error: `store.ask(q, origin: .reroll)` runs as Another
   pick, an empty overview with no `nothingToAskCopy` shows the ready screen, and a
   `deterministicAnswer(for:)` that throws fails the turn.

### Added

- **`AskError.requestNotSupported`**, for a request the model answering can't take: a capability it
  lacks (tool calling, guided generation, reasoning), a generation guide it doesn't support, or prompt
  content it can't process. These were `LanguageModelError`'s three `unsupported…` cases, which fell
  to the retryable `.model(tag:)`. It offers no Try Again and no coaching, is never handed down to the
  other tier, and reads "Couldn't answer that. The model doesn't support what this app asks of it." in
  all 25 languages. Where the photo is what the model can't take (`unsupportedCapability` for
  `vision`, or unsupported content that carries the picture), the turn fails with
  `.photosNotSupported`.
- **`AskConversationStore(engine:)`**, which reads the engine's domain (`AskEngine.domain`, now
  public), so the store can't draw, keep and perform by a second copy of the domain that differs from
  the one the engine answers by. `AskConversationStore(domain:engine:)` is for an `AskAnswering`
  engine of a host's own, which carries no domain.
- **`AskPrompt.fenceTags` and `AskEngine.restartFloor` are public**, read-only: the tag names a tool's
  output must not use, and the 10 s of its deadline a turn that has drawn prose needs left to be asked
  again from the start (house rule 5).
- **`AppleAskSession` builds on watchOS**, so a host's own router can wrap its sessions in it there.
  `AppleModelSeam` is still compiled out on watchOS.

### Changed

- **The public enums that grow are open (`@nonexhaustive`)**: `AskError`, `AskUnavailability`,
  `AskTier`, `AskActivity`, `AskTurnEvent`, `AskReasoningLevel`, `AskGrounding`, `AskDiscard.Reason`,
  `AskRetryAfter`, `AskProposalKind`, `AskProposalOutcome`, `AskOutcome.Miss`, `AskOrigin`,
  `AskStage.Phase`, `AskProposalPhase` and `AskPrivateCloudState`. A host's `switch` over one needs
  `@unknown default`, or it doesn't compile, and a case a later version adds lands there instead of
  breaking the build. The closed ones, `AskTurnMode`, `AskOutcome.Failure`, `AskGroundingPolicy`,
  `AskReplyShape`, `AskEvidencePresentation`, `AskPersistence`, `AskPrivateCloudCompute`,
  `AskFeedback.Sentiment`, `AskChipRow.Kind` and `AskArrival.Kind`, are still switched over case by
  case.
- **Question kinds are a type, `AskQuestionKind`**, so a domain can't misspell one. A kind is a static
  member (`.count`, `.pick`, …), not a `String`: a typo such as `"cuont"` made the model's correct
  count read as `other`, and show tiles. `AskDomain.questionKinds` is `[AskQuestionKind]` and
  `rerollableKinds` `Set<AskQuestionKind>`, and `AskAnswer`, `AskFeedback`, `AskScenario`,
  `AskOutcome` and `AskOutcome.Miss` carry kinds too. `AskQuestionKind(rawValue:)` never fails, and a
  kind is stored as its bare word, so saved chats read back unchanged. The model is offered the same
  eleven words, and the `[feedback]` line and the evaluation's table print them as before.
- **The engine runs a turn in a mode, and the store keeps where its question came from.**
  `AskEngine.ask` takes `mode: AskTurnMode` (`.conversation`, the default; `.reroll`, with Another
  pick's steer at temperature 0.8; `.standalone`, a one-shot that neither reads nor replaces the kept
  conversation) in place of `origin:`. `AskOrigin` moves from AskCore to AskUI with the same name, and
  says only where a question came from: `.typed`, `.starter`, `.followUp`, `.prefilled` or `.reroll`,
  with no `.standalone`, raw value or `Codable`. `AskTurn.origin`, `AskTurn`'s initializer and
  `AskConversationStore.ask(_:origin:)` take AskUI's, and a target that imports AskCore alone no
  longer has the type.
- **The store asks every origin as itself.** `store.ask(q, origin: .reroll)` runs as Another pick,
  hotter and steered away from the last answer's picks, where it was asked as a typed question, and
  leaves the composer's draft, photo and scope where they are.
- **`AskAsking` is `AskAnswering`**, since the conformer answers and the store asks, and its `ask`
  requirements take `mode: AskTurnMode`. `AskTurn.Failure.retryable` is `isRetryable`, its
  initializer's label included, as `AskError.isRetryable` already says it; a thread file's
  `failureIsRetryable` key is unchanged.
- **An evaluation builds its own engine**: `AskEval(domain:seam:log:)`, in place of
  `AskEval(engine:)`. Handed the thread's engine, the evaluation reset it before its first scenario,
  dropping the reader's conversation and warm session and leaving the store's `hasKeptConversation`
  stale. It can share the thread's domain and seam.
- **A payload is your own value, which AskKit encodes as JSON.** `AskCollector.record(payload:)`,
  `AskProposal(…, payload:)`, `AskAnswer(…, payload:)` and `AskAnswer.replacing(payload:)` take your
  value (`some Encodable & Sendable`, or `some Encodable` for a proposal), where they took `Data`, and
  throw the encoder's `EncodingError` for a value that doesn't encode, such as a NaN, and for a
  `Data`, which is a payload already encoded. An oversize payload still makes `record(payload:)`
  return `false`, which a tool can tell the model. `mergePayload(as:_:)` throws for a result that
  doesn't encode, where it returned `false`. A proposal or an answer with no payload takes the
  initializer without one, which doesn't throw. Payloads in chat files 0.2.0 wrote still read back.
- **`AskDomain.deterministicAnswer(for:)` is `async throws`.** A throw fails the turn and asks no
  model: an `AskError` thrown is the turn's own, a `CancellationError` is a stop, and anything else is
  logged by its tag and fails the turn as `AskError.model(tag:)`, which Try Again retries. No tier is
  read, cooled or handed down.
- **A first screen's copy is its policy.** An empty overview shows the nothing-to-ask screen only when
  the brand gives `nothingToAskCopy`, and the ready screen otherwise, whatever the overview counts.
  `AskFirstScreenPolicy` and `AskDomain.firstScreenPolicy` are gone. A domain that doesn't retrieve
  and gives the copy is logged as a mistake when the engine is built, since its default overview is
  always empty; the engine logs five mistakes, where it logged seven.
- **The nothing-to-ask button is one value**: `AskScreen(store:nothingToAskAction:)` takes an
  `AskNothingToAskAction("Add Your First Item") { … }`, its label and what it does together, and the
  screen draws the button exactly when it has one. `AskBrand.nothingToAskActionLabel`,
  `AskScreen(onNothingAction:)` and `AskFirstScreen(policy:onNothingAction:)` are gone;
  `AskFirstScreen` takes `answersWithoutModel:` and `nothingToAskAction:`.
- **A domain says it answers without a model in one word**, `AskDomain.answersWithoutModel`, false by
  default, which keeps the starters and a live composer under the can't-serve screen's reason. It
  replaces `implementsDeterministicAnswer` and the policy's `answersWithoutModel`.
- **Every length of time is a `Duration`.** `AskTurnStats`' `msToFirstTool`, `msToFirstWord`,
  `msToLastWord` and `msTotal` are `timeToFirstTool`, `timeToFirstWord` and `timeToLastWord`, which
  are optional, and `duration`; `AskOutcome.milliseconds` is `duration`; `AppleModelSeam`'s
  `reprobeInterval` and `transportCooldown` are `.seconds(60)`. `AskTurnStats`' `==` compares the
  durations themselves. The `[stream]` line and the evaluation's table print what they did, in whole
  milliseconds under the same headers.
- **A tier's state, a retry-after reading and an evaluation's failure can't contradict themselves.**
  `AskTierState` is available unless it gives a reason: its initializer drops `isAvailable:`, and
  `isAvailable` reads `unavailability == nil`, so a host's own seam passes `unavailability:` for a
  tier that is down. `AskRetryAfter` is an enum, `.rateLimited(until:)` or
  `.quotaReached(resetDate:)`, in place of `date` and `isQuota`. `AskOutcome.failure` is an
  `AskOutcome.Failure`, `.error(AskError)`, `.untyped(tag:)` or `.noAnswer`, whose `description` is
  the text the table printed, and `AskOutcome.isUngrounded` is `failure?.isUngrounded`.
- **The thread store, the archive and the feedback attachments read and write for the store alone.**
  Their reads and writes, `load()`, `save(_:)`, `clear()`, `summaries()`, `entries(for:)`,
  `archive(_:at:)`, `remove(_:)`, `removeAll()`, `save(_:sentiment:at:)` and `urls()`, are `package`:
  the rules that make them safe live in `AskConversationStore`, and a host's own `clear()` could
  delete the only copy of a chat the store held. A host builds the three only to hand them to the
  store, to keep their files in a folder of its own, and reads their caps. It lists the chats through
  the store's `history`, and shares the feedback attachments from `AskPrivateCloudCard`'s diagnostics
  row. What a read of the thread returns, `AskThreadRead`, is `package` too: nothing public returns
  it. A widget that reads the chats from an App Group folder decodes `threads/<id>.json` as
  `[AskThreadEntry<Row>]`. `ci.sh api` prints no break for these, since it counts `package` as API.
- **`AskDiagnostics.isTestFlight` reads StoreKit's app transaction**: true for one StoreKit verified
  as signed in the sandbox, read once a process off the main actor. A Mac TestFlight build turns
  diagnostics on as an iOS one does, so it no longer needs `enabledByApp`. The flag is `@MainActor`,
  where it was a nonisolated `static let`, and observable: false until StoreKit answers, and in a
  Debug build, which never asks. A host reads it on the main actor. A build under App Review most
  likely reads true too; nothing public in 27.2 tells the two apart on every platform.
- **`AskPrivateCloudState.of(_:)` returns nil until the mirror has heard from its seam**, where it
  returned `.serving`, so a host's own settings row can't claim Private Cloud Compute on a build that
  has none.
- **`AskPrivateCloudCard(showsDiagnostics:)` takes a `Bool?`, nil by default**, which reads
  `AskDiagnostics.isEnabled` as the card draws, so the rows appear once StoreKit says this is a
  TestFlight build. A host that passed `AskDiagnostics.isEnabled` leaves the argument out.
- **AskKit builds with Swift 7's `InternalImportsByDefault` and `ImmutableWeakCaptures`, and its own
  code with strict memory safety.** A module is imported `public` only where AskKit's public API names
  it, and nothing is re-exported, so a host's code changes only if it used a member of a module AskKit
  imports without importing that module itself, which `MemberImportVisibility` already refuses. Reduce
  Motion's fades are spelled `AnyTransition(.opacity)`, the same fade.
- **`AskDomain.perform(_:)` runs off the main actor.** The store calls it from a `@concurrent`
  function, as it reads `overview()`, so a `nonisolated` perform no longer runs on the main actor in a
  host built with `NonisolatedNonsendingByDefault`, and `photoThumbnail(for:)` is read the same way. A
  perform that touches main-actor state hops there itself.
- **Confirm and the nothing-to-ask button hold their words to 4.5:1 on the accent**, text's bar rather
  than a glyph's 3:1. On the system blue, #007AFF and the system red they are black, where white was
  3.2 to 4.0:1, and a dark accent keeps white. On visionOS the label is the bordered style's own.
- **`AskCommands` adds the newest turn's Copy, Copy answer, Edit & Resend and Ask again** to the Mac's
  File menu, after Stop: the items of a question's own menu, acting on the newest turn of the focused
  window's thread, with no shortcuts. They are enabled while the thread has a turn, and Copy answer
  once that turn's answer has words.
- **Logging.** `AskOSLogSink` logs routing at notice, where it was info, and the domain mistakes the
  engine finds as it is built are faults.
- **`AskAnswering.recordFeedback`'s `isLatestTurn` is false while diagnostics are off**, and
  `declinedStarters` no longer holds declined follow-ups.
- **An `AskComposer` a host draws outside `AskScreen` puts its keyboard away from the chevron by
  writing its focus binding**, rather than resigning the key window's first responder.
- **The push gate fails when fewer than 1,640 package tests run**, where it was 600, and
  `ci.sh test-ios` when fewer than 1,580 pass, so an over-tight `#if` can no longer compile out a big
  test file unnoticed, such as AskConversationStoreTests' 236 or AskEngineTests' 228.
- **README.md's two Adopt samples are built and run under the package's posture too**, in
  `AskReadmeApproachableTests`, as well as under none in `AskCrossPostureTests`: a host on Xcode's app
  template, with main-actor default isolation and `NonisolatedNonsendingByDefault`, copies code proven
  under its own settings. The cross-posture tests call the public API they hadn't named.
- **The demo builds with Enhanced Security on**: pointer authentication, which adds an arm64e slice on
  a device and the Mac, and the hardened-process entitlements, which take effect in a signed build.
  README's Install tells a host that turns Enhanced Security on to set `iOSPackagesShouldBuildARM64e`,
  `macOSPackagesShouldBuildARM64e` and `visionOSPackagesShouldBuildARM64e` in its workspace settings;
  without them the arm64e slice can't find AskCore and AskUI, and the build fails.

### Removed

- **A generation gate of a host's own.** `AskGenerationGate.init(logSubsystem:)` is gone, and so is
  `gate:` on `AskGenerationGate.run`, `AppleModelSeam.init(status:privateCloudCompute:logSubsystem:)`
  and `AppleModelSeam.make(privateCloudCompute:logSubsystem:)`, and `AskGenerationGate.shared` is no
  longer public: no public API takes a gate, and the gate has no member a host could call. Every
  on-device generation in the process, Ask's and the host's own through `AskGenerationGate.run`, waits
  at the one gate, so none can run beside another. A seam's generation the gate presumes wedged is
  still logged under the seam's `logSubsystem`.
- **`AskDeadline.run(seconds:_:)`.** `run(_:_:)` takes a `Duration`, so `run(seconds: 5)` is
  `run(.seconds(5))`, and the NaN and infinity cases went with the `TimeInterval`. A deadline past
  about 68 years still sets no timer.
- **`AskBrand.shortLabel`** and its initializer's argument, which AskKit never read, and
  **`AskStarter.bank`** and its initializer's argument, which nothing read.
- **`Codable` on `AskPersistence` and `AskGroundingPolicy`**, which nothing encodes: store a
  `rawValue`.
- **`AskFeedbackAttachments.removeAll()`.** The store removes the attachments with their chat.

### Fixed

- **The engine and the seam.**
  - When Private Cloud Compute is held off only by its cooldown and nothing below can serve, Try Again
    asks it again, instead of failing with the on-device model's reason and no Try Again. When its
    day's quota is spent and nothing below can serve, a question fails at once with the quota's line
    and the reset the banner shows, and spends no request; Try Again asks once the quota resets. Either
    way New Chat no longer shows the can't-serve screen for it.
  - A timeout on Private Cloud Compute is an outage: the turn is handed down and the tier cools.
  - A session a host's router answers with on another tier decides the turn's photos and the triage
    of its failures, so an on-device session answering for Private Cloud Compute is sent no photo and
    cools nothing. The grounded retry asks no planner for a domain whose `SearchArguments` is
    `AskNoSearchArguments`.
  - A follow-up no longer starts drawing on a title under four characters that ends the partial, so it
    no longer fails as ungrounded under prose already on screen.
  - An answer a domain gives without a model, and a refined one, are held to the collector's limits.
    The session's tool count, usage and window, and the prewarm's own warm, are read inside the turn's
    deadline.
  - A stopped or timed-out turn holds the generation gate until its on-device generation has returned,
    the refine pass's included, so the next generation can't start beside one still unwinding.
  - An on-device generation of `AppleModelSeam`'s that the generation gate presumes wedged is logged
    under the seam's `logSubsystem`, beside its other lines. A host's own generation through
    `AskGenerationGate.run` is logged under the app's bundle identifier, as before.
  - `AppleModelSeam`'s cooldowns, quota hold and availability cache run on the monotonic clock, and
    hold a reset date a day at most. An on-device language read made while the model was still
    downloading is read again, and overlapping status refreshes can't publish an older reading over
    a newer one.
  - `AskTriage` reads an `AskError` as itself and a cancellation as `.stopped`, bare or inside a
    `ToolCallError`. An `AskEval` run that ends with neither an answer nor an error reads "no answer".
- **The stored chats.**
  - A proposal is carried out only once the reader's yes is on disk. A yes the disk refuses, or whose
    chat ends before it is saved, isn't carried out, and the card says it couldn't be done. An outcome
    a later AskKit wrote reads back as a perform nothing has answered, so its card takes no tap rather
    than offering the action again.
  - An iPhone or iPad app on a Mac and a Mac Catalyst build write without complete file protection, as
    the native Mac build always has, so a chat on a Mac keeps the system's default class,
    CompleteUntilFirstUserAuthentication. On macOS 27.2 complete protection fails every write while
    the Mac is locked, sandboxed or not, and the native Mac build has no moment to try a refused write
    again, so every turn written then would be lost; SECURITY.md and the README say so.
  - A folder or chat index that won't list no longer counts as empty, so Delete All Chats keeps owing
    what it couldn't delete. An earlier chat no longer opens over a chat New Chat couldn't file, and
    the turns asked while such a chat holds the thread's place are kept.
  - File errors are logged by domain and code, rows that no longer decode are counted in the log, and
    no file past 64 MiB is read or written. A per-launch domain retries the feedback attachments it
    couldn't delete.
- **The screen.**
  - Try Again keeps the prose a failed turn had drawn and asks again below it, and doesn't show while a
    question waits to be asked. A question stopped before it was asked goes back to the composer. A
    follow-up and a starter with matching words and id no longer hide each other.
  - A screen built while an answer is streaming, in a second window or a rebuilt split view's detail,
    follows the answer and offers Jump to latest. Putting the keyboard away, as a question starts, from
    Done, the composer's chevron or a tap on the thread, resigns only in the screen's own window, so it
    can't take another window's keyboard, and AskKit no longer reaches for `UIApplication.shared` to
    put it away.
  - The composer's hint wraps to as many lines as the field grows to, four at most, and the capsule
    grows to hold it, so it no longer ends in an ellipsis at the accessibility sizes. The capsule's
    tint is worked out on the accent as the screen resolves it, its High Contrast variant included.
  - At the accessibility sizes the quota and unreadable-chat banners scroll within half the screen
    rather than pushing the thread off it, and the pending photo's glass materializes as it comes and
    goes.
  - The quota's reset names its day: a reset later today as its time, one on a later day as its
    weekday, date and time, and one already past not at all, in the same words on the card and the
    banner.
  - A hardware Return while an input method is composing, typing Japanese, Chinese or Korean, goes to
    the input method to confirm its conversion and sends nothing, on the Mac and on iOS in
    `AskScreen`. The composer could take that Return before the input method had it, as a send or as
    nothing to send, and on iOS, whose draft holds the reading being converted, the send was the
    question unconverted. On visionOS, and on iOS in a composer a host draws outside `AskScreen`, a
    Return is routed as before.
  - The evaluation row runs once per tap: scrolled away and back, or under a page pushed and popped,
    it no longer starts over and spends Private Cloud Compute's quota again. A chat's "when" in the
    list of chats stays current while it's on screen.
  - The thread's follow-up and coaching chips and Try Again are fills rather than glass, so they read
    cleanly under the glass bar. The nothing-to-ask button wears the accent the host handed
    `AskScreen`, not the app's, as the tint its label is judged on, so a host's `.tint` around the
    screen can't put the label on a fill it wasn't checked against.
- **Accessibility.**
  - VoiceOver stays on the turn when Private Cloud Compute hands down or the conversation rolls over,
    and Try Again under prose a failed turn keeps takes it to the wait row of the question asked below.
    A failure, or a proposal's outcome the reader waited on, is heard once: read where VoiceOver's focus
    lands on its line, or announced about a second after it lands where the focus never reached it,
    rather than announced and then read.
  - Opening an earlier chat from the pane beside iPhone Duo's fold keeps VoiceOver on the row tapped,
    which becomes the open chat, and VoiceOver says which chat is opening, from the pane and from the
    sheet. The open chat's check shows under Bold Text too.
  - "Show options" reads at 4.5:1: `.primary` on the settings card and the quota banner, where the
    accent fell short, and semibold on the banner, so it still stands apart from its sentence.
  - The tier caption leading an iPad's bar stops growing at the largest size short of the accessibility
    sizes, and shows the Large Content Viewer past it. Try Again and the confirmation card's buttons
    wrap at the accessibility sizes, and the first screens hide the host's mark from VoiceOver
    themselves.
  - The photo above a question and the pending photo keep their colors under Smart Invert, the pending
    photo's Remove button holds 3:1, and the wait row's separator is translated.
  - On visionOS and under an iPad's pointer, every bare button lights in its own shape as the reader
    looks at it or points at it: the composer's circles and the face's, the chips, the thumbs, the
    evidence line, the pill, the pending photo's Remove, the default tiles, and the chats pane's rows
    and trash. None lights while it is disabled.
  - On the Mac, every glyph-only button shows its label as a help tag.
  - Under Button Shapes, a bare glyph wears a ring in its own color, and a bare line of words is
    underlined: the accessory button and the face's, the thumbs and the chats pane's trash take the
    ring, and the evidence line and the face's line the underline.
- **Scripts.** `scripts/normalize-catalogs.py` writes a catalog whole or not at all, so an interrupted
  run no longer leaves it truncated.
- **The documentation.** The README and `docs/ARCHITECTURE.md` say what this release changed, among
  them that a proposal runs at most once for each yes, and that `starters(overview:window:)`'s
  `window` is a maximum.
- **README and demo.** README.md's sample search lists the whole shelf when no word of the question
  matches, so "How many books do I own?" counts the books instead of calling the shelf empty. It
  matches whole words, ignores one-letter ones and treats digits as words, so "Le Guin" no longer finds
  "Alexander" and "1984" finds *1984*. The demo records only the rows it shows the model, so an
  answer's tiles and the count under it are rows the model read. Its own screens draw secondary text at
  AskKit's contrast, and its sheets close with the system's localized close button. The demo's iOS app
  supports all four orientations on iPad, so its device build no longer warns that every orientation
  must be supported unless the app requires full screen; it stays resizable, with no
  `UIRequiresFullScreen`.

### Security

- **What reaches the prompt.** Every question, and each question a restored thread's recap quotes,
  drops the characters the reader can't see (tag characters, bidi controls and the other invisible
  format characters) before it is clamped. `AskPrompt.clamp` and the question's clamp are idempotent:
  a character the 16-scalar cap cuts no longer joins the character after it or the "…", so clamping a
  field again changes nothing. A photo's label reaches the prompt clamped, redacted and fenced in
  `<rows>`, as titles do.
- **Backups.** A write whose file the system won't exclude from backup fails, and is tried again,
  rather than leaving a chat in a backup.
- **CI.** The setup action fails on a runner that isn't GitHub-hosted, so a change that sends
  pull requests' code to a self-hosted runner shows on its first run.

## [0.2.0] - 2026-10-28

A privacy manifest for AskCore, and a plainer composer that no longer needs Xcode's Metal Toolchain to
build. The public API is unchanged.

### Added

- **A privacy manifest for AskCore.** `AskCore`'s resource bundle carries a `PrivacyInfo.xcprivacy`, so
  an app that embeds AskKit gets a complete privacy report. It declares the two required-reason APIs
  AskCore calls: user defaults for `CA92.1`, read only for the launch's own arguments (`ASK_LIVE_PCC`),
  and the file timestamp for `C617.1`, the modification date of a chat file in the app's own container.
  It declares no tracking and no collected data: AskKit sends nothing to its developer or any third
  party. AskUI calls none of these APIs, and carries no manifest.

### Removed

- **The Glass Rod round the composer.** The spectrum look's clear glass tube of colors round the
  composer's rim, there at rest and drifting while a turn was in flight, was too distracting, and the
  composer was better without it: it is plain glass again, in the accent's tint. A spectrum tints the
  send circle and the streaming caret, on the slot's face too, and nothing else. With the rod went
  AskUI's only Metal shader, so building AskKit no longer needs Xcode's Metal Toolchain.

## [0.1.0] - 2026-10-27

The first public release: a complete Ask screen over Apple's Foundation Models, for any kind of app. A
reader asks in their own words and gets a short answer, from the app's data, through the tools the app
gives the model, or from the model alone where the app allows it. The app implements one protocol,
`AskDomain`, and AskKit supplies the engine (`AskCore`) and the SwiftUI screen (`AskUI`).

It needs Xcode 27.2 or later on a Mac with Apple silicon, Swift 6.4, and Xcode's Metal Toolchain
component (`xcodebuild -downloadComponent MetalToolchain`), since AskUI compiles a Metal shader. Every
platform's deployment target is 27.2. The on-device model needs Apple Intelligence on the reader's
device, and Private Cloud Compute, which is optional, needs Apple's managed entitlement.

### Added

- **`AskCore`, the engine**, with no UI. A domain gives it a brand, tools and instructions; one over the
  app's own rows adds its row type, its search's arguments, an overview and a search, and one whose
  tools read no rows leaves those to their defaults.
  - Private Cloud Compute answers when it can serve and the on-device model when it can't, behind one
    model seam (`AskModelSeam`, which `AppleModelSeam` implements). When Private Cloud Compute goes out
    mid-turn, the turn is handed down once to the on-device model. The seam sends Private Cloud Compute
    nothing unless the host declares the entitlement, and keeps a development build off it unless the
    run opts in (`ASK_LIVE_PCC=1`), so the developer's own daily quota isn't spent.
  - Grounding is the domain's policy (`AskGroundingPolicy`). `.retrieval`, the default, keeps only
    answers grounded in the app's data, and when a first answer read nothing it runs the app's own
    search and asks again (the grounded retry). `.toolCall` keeps answers a tool call grounded, and
    `.notRequired` keeps every answer. Each answer records what grounded it (`AskAnswer.grounding`).
  - Actions the model proposes (`AskProposal`), which the reader confirms on a card before the domain's
    `perform(_:)` carries them out, or which open the app's own editor.
  - The line under an answer is the domain's (`AskDomain.evidence(for:)`): AskKit's count of the rows
    it read, the domain's own words, or no line. An answer nothing grounded says it isn't from the
    app's data.
  - A reply with no tiles, for a domain whose answers never show any (`AskReplyShape.prose`): on the
    device its schema costs 192 tokens of the window where the full reply's costs 704.
  - A conversation that carries from turn to turn, one deadline over the whole turn (the domain's
    hooks, every generation, the grounded retry and the hand-down), and every failure triaged into an
    `AskError` with a line for the reader.
  - Tool calls through `AskToolContext.withToolCall(_:_:)`, fields through `AskPrompt.clamp`, and what
    AskKit composes fenced, with its fence tags redacted in any spelling that compatibility
    decomposition (NFKD) maps to the tag once marks are dropped.
  - `AskLink`, a deep link that prefills the composer and never sends; `AskEngine.answerOnce(_:)`, one
    answer outside the thread, for a Siri intent; and `AskEval`, which runs scenarios through a real
    engine.
- **`AskUI`, the Ask screen** for iOS, macOS and visionOS, and the `AskConversationStore` that drives
  it, which keeps the thread and the earlier chats on disk, where no failed write or interrupted change
  drops a chat.
  - The first screen with the app's starters; the thread, with the wait row, the prose as it streams,
    the app's tiles, the evidence line, the confirmation card and follow-up chips; chat history; the
    composer in the tab bar slot on iOS; menu commands on the Mac (`AskCommands`); and
    `AskPrivateCloudCard` for the app's settings.
  - A host sets its own views with modifiers on `AskScreen(store:)`, and opens a tile's row or a
    hand-off's editor through a class of its own conformed to `AskItemRouter` or `AskDraftRouter`.
  - **The spectrum look**, opt-in: `AskScreen(store:spectrum:)` takes an `AskSpectrum`, such as
    `.aurora`. Its colors light the Glass Rod, a clear glass tube round the composer's rim drawn by a
    Metal shader, there at rest and drifting while a turn is in flight, and the send circle and the
    streaming caret take a gradient of them. Increase Contrast puts the accent back and drops the rod,
    and Reduce Motion holds its colors still.
  - On iPhone Duo's inner display the screen arranges itself around the fold.
- **Strings in 25 languages**, in two String Catalogs, with a check that fails a missing locale, plural
  or placeholder.
- **Five platforms.** Both libraries compile for iOS, macOS, visionOS, tvOS and watchOS, so a host's
  shared package can link them on every platform it ships. The screen shows on iOS, macOS and visionOS.
- **A demo app** for iOS, macOS and visionOS: a library of thirty items behind one search tool, or,
  with `-askAssistant`, an assistant with no rows of its own that converts units and proposes
  reminders. A launch argument sets up each state of the screen, and `-askScriptedAnswer` answers
  without a model.

[Unreleased]: https://github.com/gregyuzik/AskKit/compare/v0.13.0...HEAD
[0.13.0]: https://github.com/gregyuzik/AskKit/compare/v0.12.0...v0.13.0
[0.12.0]: https://github.com/gregyuzik/AskKit/compare/v0.11.0...v0.12.0
[0.11.0]: https://github.com/gregyuzik/AskKit/compare/v0.10.1...v0.11.0
[0.10.1]: https://github.com/gregyuzik/AskKit/compare/v0.10.0...v0.10.1
[0.10.0]: https://github.com/gregyuzik/AskKit/compare/v0.9.2...v0.10.0
[0.9.2]: https://github.com/gregyuzik/AskKit/compare/v0.9.1...v0.9.2
[0.9.1]: https://github.com/gregyuzik/AskKit/compare/v0.9.0...v0.9.1
[0.9.0]: https://github.com/gregyuzik/AskKit/compare/v0.8.1...v0.9.0
[0.8.1]: https://github.com/gregyuzik/AskKit/compare/v0.8.0...v0.8.1
[0.8.0]: https://github.com/gregyuzik/AskKit/compare/v0.7.3...v0.8.0
[0.7.3]: https://github.com/gregyuzik/AskKit/compare/v0.7.2...v0.7.3
[0.7.2]: https://github.com/gregyuzik/AskKit/compare/v0.7.1...v0.7.2
[0.7.1]: https://github.com/gregyuzik/AskKit/compare/v0.7.0...v0.7.1
[0.7.0]: https://github.com/gregyuzik/AskKit/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/gregyuzik/AskKit/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/gregyuzik/AskKit/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/gregyuzik/AskKit/compare/v0.3.1...v0.4.0
[0.3.1]: https://github.com/gregyuzik/AskKit/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/gregyuzik/AskKit/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/gregyuzik/AskKit/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/gregyuzik/AskKit/releases/tag/v0.1.0
