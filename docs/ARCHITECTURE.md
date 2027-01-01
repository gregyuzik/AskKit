# AskKit architecture

AskKit gives any app an Ask screen: a reader asks in their own words, and a language model answers
briefly from the app's own data, through the tools the app gives it, or alone where the app allows. A
tool can also propose an action, which the app carries out only once the reader confirms it. Apple's
Foundation Models write the answer: the on-device model by default, and Private Cloud Compute when a
turn needs it, because the device can't serve or the turn outgrows the device's window. AskKit is what each such app would otherwise write itself: model routing, grounding, keeping
a conversation going, error handling and the screen.

This document is for a developer adopting or changing AskKit. It describes behavior and its reasons;
doc comments describe the API. Where this document and the code disagree, the code is right.

1. [The package](#1-the-package)
2. [The life of a turn](#2-the-life-of-a-turn)
3. [The engine](#3-the-engine)
4. [The screen](#4-the-screen)
5. [The house rules](#5-the-house-rules)
6. [Rejected designs](#6-rejected-designs)
7. [Glossary](#7-glossary)

## 1. The package

| Target | What it holds |
|---|---|
| `AskActions` | What an app can do: its actions, the list that runs and undoes them, and what is saved of each ([ACTIONS.md](ACTIONS.md)). Depends on nothing here, and imports no Foundation Models, SwiftUI or App Intents. |
| `AskCore` | The engine, the model seam, triage, persistence and the evaluation harness. No UI. Depends on `AskActions`, for the card that offers one. |
| `AskUI` | The Ask screen, the conversation store that drives it, and a settings card. Depends on `AskCore`. |
| `AskIntents` | One answer for an App Intent and the snippet under it, and an action run from one, with its undo in the app's window. Depends on `AskCore`. A library of its own because it links App Intents ([An answer for an App Intent](#an-answer-for-an-app-intent), [An action for an App Intent](#an-action-for-an-app-intent)). |
| `AskEvaluations` | What a host's tests ask its questions with, on Apple's Evaluations framework ([EVALUATING.md](EVALUATING.md)). Depends on `AskCore`. Only a test target links it. |
| `AskActionsTesting` | What a host's tests try its actions with ([ACTIONS.md](ACTIONS.md#testing)). Depends on `AskActions`. Only a test target links it. |
| `AskActionsTests`, `AskCoreTests`, `AskUITests`, `AskIntentsTests`, `AskEvaluationsTests` | Swift Testing suites. |
| `AskCrossPostureTests` | Calls the public API, and in a file of its own the SPI, from a target with no settings. |
| `AskReadmeApproachableTests` | README.md's two samples, ADOPTING.md's, EVALUATING.md's and ACTIONS.md's, `AskCrossPostureTests`' `ReadmeDomain.swift`, `ReadmeAssistantDomain.swift`, `SpotlightLibrary.swift`, `LibraryAnswers.swift` and `LibraryActions.swift` through symlinks, built again, and the README's and ACTIONS.md's run, under the package's posture, whose main-actor default isolation and `NonisolatedNonsendingByDefault` Xcode's app template turns on too. Not under strict memory safety, which the template doesn't. |

The libraries compile for iOS, macOS, visionOS, tvOS and watchOS 27.3, since a host's shared package
may link them on every platform it ships. Ask shows only where AskUI's views compile: iOS, macOS and
visionOS. AskCore's Foundation Models half is compiled out on tvOS, and anything naming
`SystemLanguageModel` on watchOS too, which has the framework but no on-device model. The rest builds
on all five, so a widget can build an Ask link (`AskLink`) where Ask never shows.
`.claude/references/platform-gates.md` has how to list the gates and the files that break the pattern.

**Concurrency posture.** Every target but `AskCrossPostureTests` builds with main-actor default
isolation, `NonisolatedNonsendingByDefault`, `InferIsolatedConformances`, `MemberImportVisibility`,
`ExistentialAny`, `InternalImportsByDefault` and `ImmutableWeakCaptures`, and the libraries and
their tests with strict memory safety too. So an `import` is internal unless a public or `@inlinable`
signature (`public import`) or only a `package` one (`package import`) names its module, and every
unsafe use is marked `unsafe`, with why it is sound. A host needn't share the posture, so the public API
of AskActions, AskCore and AskEvaluations spells out its isolation: value types, protocols and extensions are
`nonisolated`, the stateful parts actors and the screen's state `@MainActor`. `AskCrossPostureTests` has
no settings, on purpose: it fails to compile when public API it calls has picked up a main-actor
conformance, which no target sharing the posture can catch (`.claude/references/concurrency.md`).

**Public, SPI and internal.** A host builds its Ask from the public API:
- the domain and its values, the seam, the engine, the store and the screen;
- the views a host draws in the screen's builders (`AskTileGrid` in `AskTileColumns`, `AskItemLink`,
  `AskEvidenceRows` and `AskEvidenceRow`, `AskAnswerCard`, `askArrival`), and those drawn where it has
  none (`AskDefaultMark`, `AskDefaultTiles`);
- what opens an item: `askItemDestination`, which pushes its page, and `askItemOpener(for:perform:)`;
- what a tool calls: `AskToolContext.withToolCall(_:_:)`, `AskCollector`, `AskActivityRelay.report(_:)`
  `AskPrompt`'s clamps, and `AskTimeWords`, which reads the day, the hours and the length a few words name;
- what a refine pass calls to choose its tiles and clean its follow-ups the engine's way:
  `AskAnswer.tiles(named:for:showsEveryMatch:text:matches:turnMatches:)`, given the first answer's
  `questionKind`, and `AskAnswer.cleanedFollowUps(_:)`;
- in AskActions, an action, its list and what they return, and in AskCore the card that offers one
  (`AskActionList.proposal(for:)`, `perform(_:)` and `undo(_:of:)`);
- in AskIntents, what an App Intent calls: `AskEngine.answerOnce(_:for:)`, `AskAnswerSnippet` and
  `AskSnippetRow`, and for an action `UndoableIntent.run(_:of:onUndo:)`, with `askUndoesIntents(_:)` and
  `AskIntentUndo` for the app's windows;
- for a host with more of its own, `AppleAskSession` and `AskTriage.retryAfter(from:)` for a seam over
  its own model router, and `AskAnswering` for its own engine behind the store.

The pieces `AskScreen` assembles are internal (the composer, first screens, chip rows, toolbar buttons,
tier caption and jump pill), and so is what they alone read of the store: a host customizes the screen
through its builders and modifiers, so AskKit can redraw a piece without breaking one. A host can still
mount the quota banner itself (`AskQuotaBanner`), and list the chats itself, from the store's `history`
and `currentSummary`. SPI
(`@_spi(AskKitInternal)`) is what AskKit drives itself and a host reaches only from its own tests or a
live evaluation, such as `AskCollector.beginTurn()` and `AskPrompt.promptText`, and the stand-in a
preview, the demo or a UI test arranges the screen around (`AskSimulatedFold`). Only a file that
spells its import `@_spi(AskKitInternal) import AskCore` (or `AskUI`) sees it; a plain `import`
elsewhere in the module and `@testable import` don't. An SPI declaration keeps its `nonisolated`
spelling. Everything else is internal, or `package` where AskUI or a test target importing AskCore
without `@testable` (`AskUITests`) reads it. AskKit has no third-party dependencies.
[CONTRIBUTING.md](../CONTRIBUTING.md#pull-requests) says which changes between public and `package` the
API check can't print, and how each is recorded.

**The demo.** `Demo/` is an iOS, macOS and visionOS app hosting two domains, a library behind one search
tool and an assistant with no rows, each with a store that lives as long as the app (`DemoHost`);
[DEMO-PROJECT.md](DEMO-PROJECT.md) describes it and how to run it. Holding no Private Cloud Compute
entitlement, declaring none to its seam and parked besides, it always answers on device
([Entitlements](#entitlements), [the development park](#the-development-park)).

### What a host supplies

A host supplies one type, an `AskDomain`, and wires it to a seam, an engine, a store and the screen.
[ADOPTING.md](ADOPTING.md) is the reference for both: [The domain](ADOPTING.md#the-domain) has the
members with no default, [Optional members](ADOPTING.md#optional-members) the defaults a host reaches
for first, [A domain without rows](ADOPTING.md#a-domain-without-rows) a domain whose tools read none,
and [The seam, the store and the screen](ADOPTING.md#the-seam-the-store-and-the-screen) the wiring.
Each member with a default is documented on `AskDomain`, and `Demo/AskKitDemo/App.swift` is the shape
to copy.

**Which answers are kept** is the domain's `grounding`, one `AskGroundingPolicy` for its life
([house rule 2](#5-the-house-rules)): [step 8](#2-the-life-of-a-turn) of a turn says what each policy does
with a turn that ends ungrounded, and `AskGroundingPolicy`'s cases say which domain each is for.

**Which first screen an empty overview gets** is the brand's: with `nothingToAskCopy`, the
nothing-to-ask screen, for a domain whose every question is about rows the reader owns; without it,
the ready screen, whatever the overview counts ([The first screens](#the-first-screens)). A domain that
doesn't retrieve but gives the copy is logged as it is built: its default overview, `.empty`, would
show that screen to every reader.

**A domain whose tools read no rows** names neither type: `Row` is then `AskNoRow`, a stand-in nothing
needs to record, and `SearchArguments` is `AskNoSearchArguments`, which has no fields. Under
`.retrieval` its grounded retry asks no planner, having nothing to choose, and the default
`search(_:context:)` fails the turn as ungrounded; the engine logs such a domain once, as it is built.

Two defaults are traps: `promptPrefix` must stay byte-stable, because a warm session caches it, and
`promptLines(question:overview:)` is asked only when a question starts a fresh session, or when a
seeded one's grounded retry plans.

## 2. The life of a turn

The store runs step 1, the engine (`AskEngine`, an actor) steps 2 to 10, the store and screen step 11.

**The actor holds the thread; the work is values it awaits.** `AskEngine` keeps the conversation, its
record, the warms and the turn in flight, and chooses the tier. What it hands out is
`AskEngineSetup` (the domain, the seam, the log, the clock) and `AskEngineTurn` (the question and its
deadline), and nothing it hands them to can write the thread:

| Type | What it does |
|---|---|
| `AskGeneration` | One prompt on one session: streams it, judges it and answers, with tiles, follow-ups and the refine pass |
| `AskVerdict` | What grounds an answer, and what the policy keeps, asked of each partial and of the finished prose |
| `AskOrderTaker` | A request read for an order ahead of the session, once or twice, and an order taken to its card ([An order](#an-order)) |
| `AskTitleReader` | A request that is the title of a card, found with no model ([An order by its title](#an-order-by-its-title)) |
| `AskAnswerReader` | An answer to what the app asked for, read with no model, and what a card after it may say ([An answer to a question](#an-answer-to-a-question)) |
| `AskFreshAttempt` | A question on a new session: the seed or the recap, the first prompt, and the grounded retry (`AskAppSearch`) |
| `AskSessionMaker` | Builds a session with its tools and instructions, and has `AskDomainChecks` check them |
| `AskSeeder` | Plans what of the record fits a new session, and writes it there |
| `AskWarmer` | The next question's session made ready ahead of it, which `AskWarms` keeps |

Each runs on the engine's actor, its caller's, so it can interleave with the engine only where it awaits.

1. **Asked.** The reader types a question or taps a starter or a follow-up, or the host prefills the
   composer (`AskConversationStore.prefill`). A URL can come from anywhere, so a deep link (`AskLink`)
   only prefills, without its line breaks, long gaps or what draws nothing (tag characters, bidi
   controls, every other format or default-ignorable character): the reader sends only what the
   composer showed. The store appends
   a turn that keeps its origin (`AskOrigin`) and calls the engine's `ask` in a turn mode
   (`AskTurnMode`): `.reroll` for Another pick, `.conversation` otherwise. `ask` returns an
   `AsyncThrowingStream` of `AskTurnEvent`s; dropping it cancels the turn.
2. **One turn at a time.** A new question, always the newer intent, cancels the turn in flight and waits
   for it to finish, since two generations on one session throw. Each takes a number before it waits,
   and one overtaken meanwhile, by a newer question or its chat's end, stands down rather than cancel
   the newer one's turn. A one-shot turn (`AskTurnMode.standalone`), such as an intent answered through
   `answerOnce(_:)`, is exempt.
3. **One deadline.** Everything the turn waits on before its answer shares one deadline from the
   question, `turnDeadline` (45 s by default): the domain's hooks (`deterministicAnswer(for:)`,
   `overview()`, `promptLines(question:overview:)`, the refine pass), reading the tiers' states,
   session builds and the session's reads (tool calls, usage, window), every generation, the grounded
   retry's planner and search, and a hand-down. A hook or read still running at the deadline is
   abandoned, so one that never returns can't hold the turn, or every later question. An abandoned
   on-device generation still holds the generation gate until it returns, within the holder's 90 s
   ([the generation gate](#the-deadline-and-the-generation-gate)), so the next on-device question
   waits there, inside its own deadline.
4. **The question.** It loses what draws nothing, as a link's does, then is trimmed and clamped to 500
   characters of at most 16 Unicode scalars each; an empty one with no photo fails at once. A photo
   alone is a question, with its words empty and nothing written for the reader in their place, and the
   domain's answer without a model isn't asked about it. Where the domain's chat reads titles, a request
   that is one of a card's is that card, and the whole turn ([by its title](#an-order-by-its-title)). That is
   first, so that the domain's own answer doesn't have to know a title from a question. A domain's answer without
   a model (`deterministicAnswer(for:)`: small talk, or a starter where nothing can serve) is the whole
   turn, and so is a throw from it, which asks no model and reads, cools and hands down no tier: an
   `AskError` is the turn's error, a cancellation a stop, and anything else is logged by its tag
   (`AskTriage.tag(for:)`) and fails the turn as `.model(tag:)`, which Try Again retries, as a failed
   domain search does.
5. **The tier.** The engine reads every tier's state once (`AskModelSeam.tierStates()`). A servable tier
   is available, speaks the answer language, has quota left and isn't cooling down. The on-device model,
   listed first, serves whenever it can, a question with a photo included, since it reads images too.
   Private Cloud Compute serves when the device can't, and takes over, once, a turn the device's window
   can't hold ([the hand-over](#the-hand-down)). With nothing servable, Private Cloud Compute takes the
   turn anyway when held off only by its cooldown, since the outage that cooled it was a turn's error, which Try Again
   retries ([house rule 1](#5-the-house-rules)). With its quota spent it takes the turn too, but is asked
   nothing: the turn fails at once as `AskError.quotaReached`, with the mirror's reset date, since until
   then every request would fail the same way and spend one. Otherwise the turn fails with the reason
   (`AskError.modelUnavailable`). The first event is `.tier`, even the spent tier's.

   **Then an order, in a domain with actions** (`AskDomain.chatActions`). One short generation on the
   device, on a session of its own and whatever tier the turn is on, tells what kind of request it is: a
   question goes on to step 6 as it would have, half a second or so later, and an order never gets there. The
   next ones say which action it is for. Code takes it to a card, or to what the app asks or says in place of
   one, and that is the turn's answer ([An order](#an-order)).
   The wait row says what it says of a turn that hasn't called a tool yet. A domain without actions, or one
   that has no request read in the reader's language, runs nothing here.
6. **The session.**
   - **Continuing.** The thread's kept conversation continues when it is on this tier, under the
     domain's turn limit, not flagged for a fresh session and not due to roll over, with a prompt of a
     line per photo, the scope line, "Another pick"'s steer when rerolling, the referent ("The last answer
     was about: …") when the last answer named rows, and the fenced question, but not
     the domain's `promptLines`; on device, the answer's language again after the question
     ([Prompts and fences](#prompts-and-fences)). On device its session was warmed with that prompt's
     opening, the referent's line, as the turn before ended or the draft began
     ([the warm](#continuation-tail-referent-recap-rollover)).
   - **Seeded.** Otherwise, when the thread has said something, a new session starts with the thread's
     **record** written into it before its first request (`AskSession.seed(_:)`): the newest exchanges
     that fit its window, each its prompt as sent and its reply as the reader was shown it, the newest
     with the rows its tools read ([Continuation](#continuation-tail-referent-recap-rollover)). Usually
     **the warm** built it, seeded it and warmed it with this prompt's opening before the question came,
     as the turn before ended, as the thread was read back or as the draft began, and the question takes
     it as it is, on the same tier and under 300 s old: whatever changed the record since let it go.
     Otherwise one built now is seeded here. Its collector takes the thread's rows,
     and its prompt is a follow-up's: a recap of any exchanges the seed left out (reported as
     `.summarized`, then only), a line per photo, the scope line, the steer when rerolling, the referent
     and the fenced question, with the answer's language after it on device. It runs the turn as a
     fresh session does, the grounded retry included, but its first request has to call a tool before it
     answers only where the thread carried no rows
     ([retrieval before the answer](#tiers-and-the-seam)). One whose first request outgrows the window
     is asked again once, at once, on a fresh session opened with a recap.
   - **Fresh.** Otherwise a fresh session starts, as a seeded one does, with a prompt of the domain's
     `promptPrefix`, a recap when the thread has a record the session couldn't take (reported as
     `.summarized`): a host's session that doesn't seed, or a record whose newest exchange doesn't fit
     the window; the domain's `promptLines`, the scope line, the steer when rerolling, a line per photo,
     and the question fenced in `<user_request>`, with the answer's language after it on device. Under
     `.retrieval` and `.toolCall` its first request has to call a tool before it answers, and on device
     every request makes at most three ([retrieval before the answer](#tiers-and-the-seam)).
7. **Streaming.** The model streams an `AskReply`, its fields in a load-bearing order: `answer` first, so
   the prose can stream; `questionKind` before the tile choice it drives; then `showsEveryMatch` and
   `tiles`; `followUps` last. Under `.prose` it streams an `AskProseReply`: the same `answer` and
   `followUps`, nothing between.
   - The domain's tools run as the model calls them, each call's work in
     `AskToolContext.withToolCall(_:_:)`, which notes the call with the session's `AskCollector`,
     finishes it however the work ends, and only then hands the work's phrase to `AskActivityRelay`, in
     the order `AskToolContext` gives. Inside it, a tool that reads rows records them in the collector,
     and one that proposes an action records the proposal. The wait row shows the reports (`.activity`)
     and counts any rows (`.rowsRead`).
   - Only prose the turn will keep reaches the screen, as `.partial` events: under `.notRequired`, which
     discards nothing ungrounded, from the first token; under `.retrieval` and `.toolCall`, once the turn
     is grounded. It is grounded when the model called a tool, the app searched for it (the grounded
     retry), or, on a follow-up, the turn read rows or the prose names a row the thread has read.
   - **One reader.** The model's raw text is read in one place, the reply reader (`AskReplyReader`):
     each snapshot once, as it arrives, and the reply the stream ended on once (step 9). What it keeps
     is what the turn measures, judges, draws, answers with and saves, and nothing after it cleans that
     again ([Persistence and history](#persistence-and-history)).
   - Each `.partial` is the prose as far as it can be drawn (`AskReplyReader.partial(_:)`). A model that
     takes its prose for finished and loses its place in the reply writes the reply's structure into
     the field as text: the on-device model closes it with `」` or `,` where the reply closes it with
     `"`, then writes the reply's `}`, its next key or its end-of-turn token (`知りたいですか？」}ctrl46`,
     `あります。\n\nquestionKind: `). The prose is cut where that begins, read from the text's shape
     (`AskReplyResidue`): a `」` or `』` it never opened, a `"` it left unpaired straight after a word,
     or a `}` or `]` that closes nothing, with that structure after it; a `,` with nothing but it after
     it; after a sentence's end, a `{` or `[` that opens the reply or a key, `=` in its colon's place
     included (`です。tiles=[`); a line that opens with a key of the reply's schema, past a bullet or a
     heading marker; a control token in angle brackets. What could still turn out to be that
     structure, such as a trailing `」`, `"`, `,`, `}` or `]`, a `{` after a sentence's end or a key
     half-written, waits for the words after it, as do a trailing space and a dangling emphasis marker,
     and the cut runs again on what that trim leaves (`three, **` draws `three`). So the drawn prose
     only ever grows (house rule 5), and a truncated or stopped answer, the last partial drawn, ends
     before the structure.
   - **On device a runaway is stopped where it shows** (`AskRunaway`), not left to spend the rest of
     the answer cap, about 20 s (#145, #151). A runaway that cycles keeps sending snapshots with the
     reply's structure in the field the model is writing. The engine lets the generation go at the
     first one whose structure nothing the model writes next can undo: in the answer while no later
     field has begun, a mark that closes nothing before a `}` or `]` that closes nothing, a control
     token, or a fence whose line has ended (`AskReplyResidue.decidedCut(in:)`); in the last
     follow-up, step 9's chip cut by what a streaming chip can't take back. A key decides nothing
     there, since the model has written one into prose it then went on from, and nor does what a
     partial holds back: 26 finished Japanese answers ended `」,` and went on to their kind, tiles and
     follow-ups. A runaway that stalls sends nothing after a mid-sentence snapshot until the cap, and
     runs on to it: in a stall the snapshots stop, not the prose, and in 3 of the 4 such stalls #145's
     pilot recorded snapshot by snapshot, the cap's last snapshot finished the sentence the stall had
     cut, where a stop at the stall would draw it cut mid-word. A stop after some seconds of silence
     has nothing to stop in the generations a turn throws away either: on device a session's first
     request is held to a tool call, so it writes nothing ungrounded.
     Letting the stream go cancels the generation, and the session rolls the stopped
     exchange, prompt, tool calls and all, back out of its transcript soon after the generation
     returns. So the stopped turn's tool calls are counted from the tool entries its
     session kept of the generation (`AskSession.newestToolEntries()`, which `AppleAskSession` reads
     from the response's snapshots, and, from a host's session that keeps none, the transcript's count
     as the stop fires), the same entries the record keeps, and the next question
     starts a new session seeded with the record, which holds the reply as the reader saw it and never
     the runaway. A stopped first answer the grounded retry throws away enters the record too: its
     prompt as sent and the reply as the reader kept it (`AskReplyReader.keptReply(_:read:)`), its prose
     without the runaway, and, stopped in its follow-ups, its kind, tiles and the follow-ups it
     finished; every field it never reached is written empty, never left out. The re-ask runs on a new
     session seeded with it: with the exchange rolled out, the rows the re-ask carries would follow
     nothing of the model's own, and on device the model copies rows it meets so (#114; 2 of 10 such
     re-asks in #145's first run). An older exchange that seed has no room for, now that the stopped one
     takes some, is recapped in the re-ask's prompt. A session that can't be seeded gets a re-ask, on the session it has,
     that carries the recap, steer and photo the first prompt did.
8. **The grounding verdict.** Every policy judges grounded by that test; the domain's `grounding` decides
   what becomes of a stream that ends ungrounded:
   - **`.retrieval`**, the default. A fresh or seeded session gets the grounded retry: the stream reports
     `.restarted` on the same tier; the model, offered no tools, can only reply with a search, filling in
     the domain's `SearchArguments`; the app runs `AskDomain.search`; and the question is asked again
     with the rows fenced in `<tool_result>` as data. `AskNoSearchArguments` has nothing to fill in, so no
     planner is asked and the search runs with no arguments; the planner, which sees no transcript, is
     told what the thread's last answer was about (#159). It is not shown a question's photo, so for a photo
     alone it chooses from the domain's lines and that referent, and the re-ask runs on the session that saw
     the picture. The conversation counts as retrieved by the
     app from then on, and so does one seeded with the exchange that holds the app's rows. An ungrounded follow-up on a kept conversation fails with coaching.
     On either tier the retry is the fallback: a session that holds its first request to a tool call
     ([retrieval before the answer](#tiers-and-the-seam)) has no ungrounded first answer, and a follow-up
     on the thread's rows that calls nothing and names none of them is asked again with a call, so the retry
     runs where a session can't hold a request to a call (a host's own, or one with no tool, or on a model
     that calls none), and on a seeded session whose re-ask names nothing either.
   - **`.toolCall`**: the same without the retry, so an ungrounded answer fails with coaching at once,
     on a fresh session as on a kept conversation, bar the re-ask with a call of a follow-up on the
     thread's rows, which is a tool call too.
   - **`.notRequired`**: it is kept, so no turn fails as ungrounded.

   The answer records what grounded it: a tool call, the app's search, the thread's rows on a follow-up,
   or nothing (`AskAnswer.grounding`).
9. **The answer.** The reply becomes an `AskAnswer` (`AskReplyReader.reply(_:stoppedAt:)`). Its prose loses
   headings and bullets, then what the reply's structure left after it, cut as step 7 cuts a partial but
   by the structure the model wrote out alone, since a finished field's end is the prose's (a `」` or
   `"` it ends with stays, a `,` goes, as do a `{`, `[`, `}` or `]` there after a sentence's end, and so
   does a `**` the cut parted from its partner, as it did while it streamed). Tidied first, a key the
   model wrote behind a bullet is cut as the key line it becomes (#155). A reply with no prose before
   that structure fails as an empty one. Its question kind is normalized to the domain's vocabulary, and
   its follow-ups are cleaned: cut where the reply's
   structure ran into them (a control token such as `<ctrl46>`, or a `]` or `}` the chip never opened:
   straight after a corner bracket it never opened either (`ですか？」]}`), with a control token
   written bare such as `ctrl46` or a Markdown code fence's backticks straight after it, whatever
   follows those, or with only that structure after it, a fence such as `` ```json `` included), made plain
   text (their Markdown read as the prose's, what draws nothing dropped as from a link's question),
   since a chip shows its text as it is and a tap asks it, a run of three blanks or more made one space,
   then kept only as one line of at most 80
   characters, without repeats, two at most. Its tiles are rows the turn or the thread read, at most 24,
   chosen in this order:
   1. none for a count or a total;
   2. for a superlative whose prose names a row, the rows named by the end of the sentence that names the
      first: a tie shows both, and a runner-up in a later sentence doesn't show. A domain that doesn't
      list `superlative` never gets this rule, its kinds being normalized first;
   3. when the model says the answer is every match (`showsEveryMatch`), the rows this turn read, never
      for a follow-up that read nothing, which has no set to show whole;
   4. otherwise the rows that both the model's titles resolve to and its prose names, in the titles'
      order, since the on-device model names the right row and then lists every row it read. Where they
      share none, the titles' rows, as prose in another language can translate a title. Where no title
      resolves, the prose's.

   A title resolves exactly, then to the whole title before a name's ellipsis, then to a title the tool
   cut short, then nearly, this turn's rows before the thread's at each, and of near ones to the row
   sharing the most of the title. The prose names a row by its title, never by one inside a longer title
   it names, and a title that a row of this turn and one of the thread's share is this turn's.

   Under `.prose` the model chose nothing: the kind is `other`, with no tiles, not even rows the prose
   names.

   A reply that stopped at its token cap (1,024 tokens on device; Private Cloud Compute's sessions have
   none) is one the SDK ends as though it had finished, with no error and no reason, so the session marks
   its last snapshot from the response's output count (`AskReplySnapshot.reachedTokenCap`). Judged as any
   answer is, its routing line tagged `answerCap`, it is read as a runaway stopped where it showed (step
   7) is (`AskReplyReader.reply(_:stoppedAt:)`), and no refine pass runs on either. Cut or stopped in its prose where the model had closed the
   field and written the reply's structure after it (`AskReplyResidue.showsTheFieldEnded`: `」, `, a key
   on a line of its own, a `}` that closes nothing; a trailing `,`, `{`, `[`, `}` or `]` only straight after a
   sentence's end),
   its prose is whole, and it is a finished answer with no kind, tiles or follow-ups, which the model
   never began. Cut in its prose with nothing to say so, it is truncated by the deadline's rule (step
   10). Cut or stopped in its follow-ups, after its prose, kind and tiles were finished, it is a finished
   answer, with every follow-up before the last and the last only where the model closed it and wrote
   the reply's structure after it (`AskReplyReader.chipsFinishedBeforeTheCap(_:)`), as an on-device runaway
   does (#145). A finished answer either way left with no follow-ups asks for them on their own
   (`AskFollowUpsRequest`): two questions from a new session with no tools, through the generation gate
   and inside the turn's deadline, told only the question and the answer, in the answer's language
   (Apple's opening, as every session's instructions have it). It runs once the prose is drawn, the
   answer lands with what it gave, and a failure leaves the answer with none, so nothing is taken back
   (house rule 5); in #145's first run, as a shadow, it took 1.1 s and gave two clean Japanese
   follow-ups in 52 of 60. A truncated answer asks for none, as the deadline's don't. Either way the
   runaway is on the session, or, stopped, rolled back out of it with the turn, so the next question
   starts a new session seeded with the record, which holds the answer as shown, the chips that request
   gave included. On device the cap is reached by runaways, never by long prose
   ([Tiers and the seam](#tiers-and-the-seam)). A plan or a
   refine pass's response that reaches its cap throws instead, since cut inside its last field either
   can decode as a finished one: the plan fails the turn (`planCap`), and the refine pass keeps the first
   answer (`answerCap`).

   Tiles get the domain's basis line, if it writes one, except a yes-or-no's. A proposal or payload a tool
   recorded rides along. A payload, the domain's own `Encodable` value, is encoded as JSON by AskKit and
   decoded by `payload(as:)`; a value JSON can't hold, or a `Data`, throws as it is recorded. A domain's
   refine pass then runs on the same session, the stream reporting `.refining` when it first asks the
   model and the store recording that as the turn's activity (`AskActivity.refiningKey`), which the
   tools that model calls leave as it is: they report nothing. A failure or a timeout keeps the first
   answer; a refined one is cleaned and cut the same way and keeps the first answer's payload, proposal
   and grounding where it brings none. The stream ends with `.answer`; the mirror's refresh runs beside
   the turn, so nothing follows.
10. **Failures.** Any failure is triaged into an `AskError`, never shown as the SDK's text
    ([Triage](#triage)); a Private Cloud Compute outage is handed down once, and an overflow on the
    device handed over once ([The hand-down](#the-hand-down)). If the deadline passes with prose the policy keeps on screen, that prose
    becomes the answer, flagged as truncated, with the model's tiles and basis line only if the model had
    begun its follow-ups, its last field; a reply that stopped at its token cap in its prose, with nothing
    to say the model ended it, is kept the same way (step 9). Otherwise the turn fails. A stop from below once prose is drawn, as a tool's own
    cancellation is, ends the turn as a stop, which keeps that prose as its answer.
11. **Reveal and persistence.** The store applies each event to its `AskTurn`; the screen draws the prose
    in as it arrives (the reveal), then the answer's other pieces in waves. On `AskTurnEvent.restarted`
    the store clears what the thrown-away attempt left (house rule 5): a Stop before the new attempt's
    first words keeps nothing, and the turn says the reader stopped it. When the turn ends, VoiceOver
    hears the ending, and the store writes the thread if the domain keeps it.

## 3. The engine

### Tiers and the seam

`AskTier` has two cases: `.onDevice`, the on-device system model, with an 8,192-token window and no
quota; and `.privateCloud`, the larger model, with a 32,768-token window and a daily quota. Both read
photos, and a session reads its window at runtime. **The device comes first** ([house rule
1](#5-the-house-rules)): `AppleModelSeam` lists it ahead of Private Cloud Compute, as Apple's "Adding
server-side intelligence with Private Cloud Compute" says to: "Start with the on-device model … If you
determine your feature needs more reasoning capability or context size, then use PCC." Its table gives
the on-device model no limit and Private Cloud Compute a "Limit per day" (and the device a 4K window,
where AskKit's sessions report 8,192). "Analyzing images with multimodal prompting" analyzes images
"with the on-device model first", so a photo goes to whichever tier takes the turn; on device it costs
67 to 195 tokens, by its shape (`fm count-tokens --image`), which the window's headroom takes
(`AskContinuation.onDeviceTurnReserve`). A model that can't see fails the turn as
`.photosNotSupported`, and nothing hands that on.

`AskModelSeam` is the one owner of the process's model facts: which tiers can serve and why not,
building sessions, cooldowns and quota holds, the generation gate and the mirror (`AskModelStatus`) the
screen reads. `AppleModelSeam` implements it on Foundation Models, and tests use scripted sessions; the
engine never names `LanguageModelSession`.

**One seam per process.** A host that routes its own model calls bridges them to this protocol, or two
cooldowns and two quota holds run against one Private Cloud Compute, though both seams wait at one
[generation gate](#the-deadline-and-the-generation-gate); a second live `AppleModelSeam` is logged as a
fault. The router's sessions reach the engine wrapped in `AppleAskSession`, whose `noteFailure` hands
the router each raw failure for `AskTriage.retryAfter(from:)` to read a quota's or rate limit's reset. A
router answering one tier's request with the other's session says so in the box (`AskSessionBox.tier`),
and the engine runs the turn on the box's tier, generation gate, reasoning level and caption included,
triages the session's errors as that tier's and logs the swap: an on-device session answering for
Private Cloud Compute is gated and asked no reasoning level, and its errors cool nothing.

Only `AppleModelSeam` constructs the Private Cloud Compute model, and sends it nothing unless the host
declared the entitlement, the build doesn't prove it absent and the process isn't parked. It reads
availability in one place, reading it again once an answer is 60 s old, since "available" can stop being
true while the app runs; only "device not eligible", which is about the hardware, is final for the
process. It learns it is offline from `NWPathMonitor`, which reads as connected until it has reported.
Apple's models are `Observable`, so the seam watches both (`AskModelWatch`), Private Cloud Compute's only
where it may be reached, and refreshes the mirror when either says something new: a download that
ends takes "still downloading" off the screen by itself. It asks the tiers about the app's language (the main bundle's first preferred
localization), not the system's: an app that doesn't ship the system's language runs in another, and a
tier that couldn't write the system's would take Ask down. English skips Private Cloud Compute's locale
probe; one that throws or overruns its bound is cached as no answer for 60 s and the tier read as
speaking the language, though the language is named to the model only once a probe confirms it. The
on-device model's language answer holds until its availability changes, except a no given while it was
unavailable (its assets downloading, say), which is asked again. The locale probe and the context-window
read are each shared by overlapping callers, kept once answered and bounded at 3 s, so a stalled network
can't hold the turn.

A transport failure cools Private Cloud Compute for 60 s, as does a generation there that said nothing
through the half or more of the turn's deadline it was given ([the hand-down](#the-hand-down)), a rate
limit naming its reset cools it until then, and a spent quota holds it until the day's reset; no hold is
ever shortened or runs past a day, whatever date the tier gave. The holds and the availability cache run
on the monotonic clock, so changing the device's clock moves none of them, and the mirror is refreshed as
each hold lifts. Sessions are built off the
main actor, with on-device replies capped at 1,024 tokens and the grounded retry's plan at 256, and a
session on either tier with a tool to call, on a model that calls tools, is built from a profile that
holds a request to the tool calling the engine asks (`AskToolCallingProfile`, below).
`AskSession.usage()` is the newest response's usage, not the session's running total
([rollover](#continuation-tail-referent-recap-rollover)), and tool calls are counted off the transcript.

**The answer cap is reached by runaways, never by long prose.** In #105's and #145's runs, about 900
on-device turns in five languages, the longest finished reply was 311 tokens, and every reply that
reached the cap had lost its place in the reply: asked in Japanese, the model closed a string with
`」` instead of `"`, wrote the reply's `]}` and its end-of-turn token as text, and spent the rest of the
cap, about 20 s, on tokens the reader never saw. The engine now stops those where they show (step 7 of
[the life of a turn](#2-the-life-of-a-turn)), except one that stalls, which runs on to the cap because
the cap's last snapshot usually finishes the sentence the stall cut. A lower cap would bound
that one too (#151), but the measured
replies had the demo's short English titles, and a legitimate one can be far longer: counted with the
on-device tokenizer, three sentences naming two 60-character titles each, eight tiles of such titles and
two 80-character follow-ups come to about 880 tokens in kanji or Traditional Chinese, and the 24 tiles
an answer may show to about 1,640. A higher cap could overflow the window it is there to protect
([rollover](#continuation-tail-referent-recap-rollover)). So it stays at 1,024.

**Retrieval before the answer.** Under `.retrieval` and `.toolCall`, a request on a session that has
read nothing has to call a tool before it writes, on either tier (`AskGenerationRequest.requiresToolCall`):
a fresh session's first request, and a seeded one's whose thread carried no rows, as after a relaunch. Its
tools are required until its first call and allowed after it, Apple's `RecipeDynamicProfile` sample
("Expanding generation with tool calling", *Configure the tool calling mode*: "The following changes
the mode from `required` to `allowed` after the first tool call, which lets the model produce a final
response"), so its answer is grounded as it is written, and there is no first answer to throw away and
no planner. **Every other request runs in Apple's default mode, `.allowed`**: "By default, the model
decides whether to call a tool based on the prompt" (the same section). That includes a follow-up on a
session that holds the thread's rows, a kept conversation's or a seed's that carried them, which answers
from those rows when it calls nothing. The engine can't know such a follow-up has enough context
without reading its words (house rule 7), and run with its tools off, a follow-up that changes the
subject answers from the wrong rows, and the grounding check keeps it, since it names a row the thread
has read. One that calls nothing and names none of the thread's rows, on a conversation the app hasn't
retrieved for, is thrown away unseen and asked again, once, on the same session, with a call, so it
reads what it is about in its own words; a stopped one takes the path any stopped answer does. Every
on-device request under those policies makes at most three calls (`maximumToolCalls`,
`AskContinuation.onDeviceToolCallsPerRequest`), its tools off from the third, so the model answers from
what they found, and the routing log says when a request reached them. A domain whose every tool returns
all an answer needs can stop the reading sooner: under `AskDomain.answersAfterFirstCalls`, false by
default, an on-device request's tools go off once its first step has called any, that step's parallel
calls all run (`AskGenerationRequest.toolsAfterFirstCalls`). The on-device model
calls again after a read that answered it: over 24 questions of a host's fixture library (2026-12-13) it
made 2.0 calls a turn and was right on 21, against 1.2 and 22 from one step, the median turn 1.5 s
shorter. A request to change an item is looked up first: no wording of 15 had the model propose the change
in its first step. So a tool that read for a change says so (`AskToolContext.readsForChange()`, carried to
the request by the budget its call runs under), and the next step is `.required` with the proposing tools
alone, a `conversationOnly` group's. A card that goes up ends the request ([Proposals](#proposals)). Leaving those tools on after
every read got the cards asked for and others nobody had: 6 of 14 ordinary questions called `add_item`.
**The limit
binds where the calls run**: every tool of such a session is wrapped (`AskLimitedTool`), and a call past
the limit, one of a step's parallel calls included, never reaches the host's tool and returns a fixed line
saying the limit is reached (`AskContinuation.toolCallLimitLine`), since the mode changes only between
steps and one step can make any number of calls. A step whose tools are off is sent no tool
definitions, so the usage such a request ends on reads short by them (about 1,900 tokens for ten tools),
and the next request sends them again. The mode can change inside a request only on a session built from a
`LanguageModelSession.DynamicProfile`, which reads it before each step: `AppleAskSession` writes each
request's (`AskToolCalling`) into a session property before sending it, and the profile reads the
request's calls so far from a count kept under one lock (`AskToolCallBudget`), since a step's parallel
calls are reported at once and an increment of the property from each loses some. Asked per request instead,
`GenerationOptions(toolCallingMode: .required)` calls tools until the turn's deadline and never answers.
A session held to a call can still look the last answer's titles up one search at a time, which the limit
stops. Where a session can't follow it (a host's own, or one with no tool, or on a model that calls none) the
request streams as before, and a first answer that read nothing gets the grounded retry.

**One profile on both tiers.** `AppleModelSeam` builds Private Cloud Compute's sessions from the same
`AskToolCallingProfile`, its model the tier's, as Apple's Origami sample builds every mode from one
`DynamicProfile` and picks the model per profile (`OrchestratorProfile`: `.model(serverModel)` on Private
Cloud Compute, `.model(SystemLanguageModel())` on device), and as "Composing dynamic sessions with
instructions and profiles" sets `.model(pccModel)` per profile (`PresentationProfile`).
`RecipeDynamicProfile` names no tier. Before, Private Cloud Compute was asked nothing and called its
tools of its own accord, so a first answer that read nothing got only the grounded retry, and in
Kabynyt, under long instructions, it skipped the search in 3 runs of 3. Its requests are held to a first
call as the device's are, and to no limit: past that call they run in `.allowed`, as every Private Cloud
Compute request did before. The three was measured on the device's model, whose follow-ups looked
titles up one search at a time, in a window whose reserve counts two calls' results
([rollover](#continuation-tail-referent-recap-rollover)); on Private Cloud Compute, with 32,768 tokens,
the turn's deadline bounds the calls. Its window, its uncapped answer, its planner on its own model and
its `noteFailure` are as before.

**The reply's shape.** Every generation streams through `AskSession.stream(_:)` in the domain's
`replyShape`, the same on every turn of a session, since a follow-up isn't sent the schema again.
`AppleAskSession` streams `AskReply` for `.full` and `AskProseReply` for `.prose`, static `@Generable`
schemas sharing their `answer` and `followUps` guides. A session built outside AskKit may stream the
full reply for either shape: the engine reads only a prose turn's answer and follow-ups, so its answers
are the same, without the saving. By the on-device model's count
(`SystemLanguageModel.tokenCount(for:)`), `AskReply`'s schema is 337 tokens and `AskProseReply`'s
124, so a prose session's first request saves 213. Every guide is a short phrase ("Managing the context
window", *Use tool calling efficiently*: "Limit tool descriptions and @Guide annotations to short
phrases"), and the constraints carry the rules: `.anyOf` the question kinds, `.count` the two chips,
`.maximumCount` the tiles. **The schema rides a session's first request alone**, on both tiers, or a seed's first prompt:
"If you've already made a similar request or provided examples in your instructions, you can exclude
the schema in subsequent requests" ("Analyzing the runtime performance of your Foundation Models app",
*Reduce token consumption*). The grounded retry's re-ask sends it only where the first exchange was
rolled back and no new session was seeded with it. Sent with every on-device request instead, it would
cost each follow-up its tokens and the time to read them.

### Entitlements

A Private Cloud Compute request from a process without `com.apple.developer.private-cloud-compute` is
not an error but a fatal trap ("Missing entitlement"), and the model's availability proves nothing: an
unentitled process reads `.available`. So the host declares the entitlement: `AppleModelSeam` takes
`privateCloudCompute: .declared` or `.undeclared`, in its initializer and in `make`, with no default, so
a host that forgets fails to compile rather than quietly answering on device or trapping. Where the seam
won't send, the tier reads `.notEntitled` and the seam logs why, once.

`AskProcessEntitlements` reads what the running build carries, never the project's entitlements file:
exactly on macOS (its own `SecTask`) and in a simulator build (the `__TEXT,__entitlements` section), and
on a device from the embedded provisioning profile, which proves the key absent when it doesn't grant
it. App Store and TestFlight distribution strip the profile, leaving a shipped build only the
declaration. An exact read of absent outranks a declaration; where nothing can be read the declaration
decides, so a host declaring an entitlement its app doesn't hold traps on its first request. An
undeclared entitlement is never used, whatever the build carries.

### The development park

Private Cloud Compute's daily quota is per iCloud account, and every development run spends the
developer's own, so `AskDevelopmentPark` keeps development builds off the tier, checking in order for:
1. a test host (XCTest's environment keys);
2. a `swift test` runner (`swiftpm-testing-helper` or `xctest`, known by name);
3. a Debug build;
4. a simulator, in any configuration;
5. a development-signed binary (`get-task-allow`: a Profile run, or a Release build installed by hand).

A parked process sends Private Cloud Compute nothing: no session, prewarm, locale probe or context-size
read. The tier reads `.notEntitled`, which the settings card words as "isn't enabled in this build".
TestFlight and App Store builds are never parked. A run opts back in with `ASK_LIVE_PCC=1` in the
environment, the launch argument `-ASK_LIVE_PCC YES`, read from the argument domain alone
([Rejected designs](#6-rejected-designs) says why), or the host's own flag through
`AskDevelopmentPark.setAppOptIn(_:)`.

### The inference hold

A host can hold every model call in the process for a run that must not depend on a model, such as a
store-screenshot capture, by passing `AskInferenceHold.setHeld(_:)` a closure, asked on every read. While
it holds, `AppleModelSeam` reads the tiers from nothing (Private Cloud Compute `.notEntitled`, the
on-device model available and speaking the app's language: no availability, locale or quota read), builds
no session, so a question asked anyway, in a chat with a session already or not, fails as
`AskError.couldNotAnswer` and so does its Try Again until the host lets go, logs the hold once, and `withGeneration` and `AskGenerationGate.run` throw
`AskInferenceHold.HeldError` before the queue, without running their body. AskKit never decides it: the
host does, from a flag of its own.

### Private Cloud Compute's context gate

A request from a process outside an app's context, such as a command-line tool or a test runner, fails
every time within milliseconds with `LanguageModelError` −1 wrapping `ModelManagerError 1001`: not rate
limiting, and not cured by the entitlement. `AskTriage` knows it by domain and code, walking every error
underneath (the one and the several, four levels down and sixteen errors at most), and reads it as the
tier unreachable on Private Cloud Compute alone: on device it is an ordinary fault, since the gate
stands in front of the other tier. `.claude/references/pcc.md` explains how to measure Private Cloud
Compute despite it.

### The hand-down

A failed attempt hands the turn on, once, to the next servable tier, in one of two directions
(`askHandsOver(_:from:)`), and nothing is handed on twice.

**The hand-over: up from the device, for an overflow.** A turn the on-device model's window can't hold
(`.contextTooLarge`), even after the engine's own rollover onto a seeded session and its recap ([the
rollover](#continuation-tail-referent-recap-rollover)), goes to Private Cloud Compute, whose window is four
times larger: "If you determine your feature needs more reasoning capability or context size, then use
PCC" ("Adding server-side intelligence with Private Cloud Compute"). It takes the photo and the thread's
tail with it, and cools nothing. It is the one thing the device hands over: a refusal, an ungrounded
answer, a photo or a request the device's model can't take, or an answer it couldn't finish, are
verdicts on the question or the request, and no second model is asked to overrule one.
With Private Cloud Compute out of reach, held or out of quota, the overflow is the turn's error, as it
was. Under `AppleModelSeam` this is the only way a turn the device took reaches Private Cloud Compute,
and so the only fallback a device turn has.

**The hand-down: down from Private Cloud Compute, for an outage.** A failure is a tier outage
(`askIsTierOutage`) when it triages to `.privateCloudUnreachable` (a network failure, the service
unavailable, a rate limit, a timeout, being offline or the context gate) or `.quotaReached`. An outage
on Private Cloud Compute hands the turn down once, to the next servable tier, where the seam lists one
below it. `AppleModelSeam` lists the device first, so it asks Private Cloud Compute only for a turn the
device can't serve or has handed over, and there an outage is the turn's error; a host's seam that
lists Private Cloud Compute first gets the hand-down:
- **Only an unreachable tier cools, or one that said nothing.** A spent quota is no network fault and
  already holds the tier until its reset. A Private Cloud Compute generation asked with half the turn's
  deadline or more left that sent no snapshot and no tool call before the deadline abandoned it, as on a
  connection half open that never throws a timeout of its own, cools the tier, though the turn fails as
  the deadline does (`AskError.couldNotAnswer`), with no time left to hand down. Half the default 45 s
  is past the 20 s its first word was measured at, and one asked with less, after a host's hook or a
  rollover took the rest, cools nothing. A slow host tool that uses up the deadline was called and said
  so, through `withToolCall` or the relay, so it cools nothing (one that reports neither, which no tool
  should be, reads as silence), and nor does a grounded retry's re-ask, whose tier answered the turn's
  first ask moments before. The cooldown and the mirror's refresh run beside the turn, in one task so
  the cooldown lands first: both can wait on the tier that just went out, and a turn waiting on them
  would hold back the answer the hand-down is for. The tier caption names the fallback from the
  stream's `.tier` event, not the mirror.
- **The question starts a new conversation**, after a hand-over too. A session is bound to its model, so
  the question goes to the fallback with the thread's tail: a follow-up or "Another pick" handed on still
  has the last exchanges.

With nothing to hand down to, the outage is the turn's error, and Try Again retries it on Private Cloud
Compute, which takes the turn while cooling since nothing else can; but a spent quota is asked nothing
until its reset, and the turn fails at once as the quota (§2, step 5). **Nor with no time to answer:** a
turn that has drawn prose hands down, or over, only with at least 10 s of its deadline left
(`AskEngine.restartFloor`), since a fallback with less is likelier to draw nothing than something, and
the reader would lose the prose for an empty turn. Below that the outage, or the overflow, is the turn's
error, under the prose, and an outage still cools the tier. A turn that has drawn nothing hands on
however little is left. The
10 s is bounded by measurements (Private Cloud Compute's first word at 5 to 20 s, a whole on-device
answer at about 13 s), not one itself. A refusal, an overflowing context or an ungrounded answer is
never handed down: the other model would reach the same verdict, only later, and the device's window is
the smaller. Nor is a request the model
can't take (`.requestNotSupported`, or `.photosNotSupported` for its photo), which fails the same way on
that tier every turn: a hand-down would spend a request there before every answer and hide the mismatch
from the host. Nor is a failure of the host's own search (`AskDomain.search`), which fails the turn as
`.model(tag:)` and cools nothing: a host's network error isn't Private Cloud Compute's.

### Continuation: tail, referent, recap, rollover

**Tail and referent.** A kept conversation remembers its **tail**: the last three exchanges, each a
question, its answer and the titles of the rows it showed. An exchange enters it once a model answered
and the reader saw prose, which the thread keeps as the answer: finished, cut by the deadline, or stopped
after its first words, by the reader or from below, with the rows it had read. An answer the domain gave
without a model doesn't, nor a turn that failed or was stopped before it drew anything. The engine and
the store share the rule (`AskContinuation.entersTail(tier:prose:)`), so a follow-up after a Stop gets
the same recap whether or not the app relaunched. After each answer, `referent(from:)` names the rows it
was about, and the next follow-up's prompt names them, so "those" or "it" resolves against them. Titles
carry meaning between turns, so the referent widens the newest exchange's titles, as the store widens a
thread read back from disk: a count shows no tiles, and the rows its prose named are its only titles.
"Another pick" adds a steer naming the rows the last answer chose ("Choose a pick other than: …") and
runs at temperature 0.8 rather than 0.4.

**The record and the seed.** The engine owns the conversation, and a session is a rendering of it. A kept
conversation keeps a **record** of the same exchanges (`AskExchange`): each its prompt as sent, without
its photo lines, and its reply as the reader was shown it, every field of the reply shape written: the
prose, its kind (`other` where it chose none), whether it showed every match, its tiles' titles (none for
a yes-or-no) and its chips, a follow-ups request's included; a reply shown with no chips (stopped, cut by the
deadline, or read back from a chat saved before chips were kept) is seeded with none, and the final rule
run, seeded so, had 1 Japanese ask in 156 with fewer than two chips, against main's 22. A runaway's text
never enters, and no reply is answer-only: in #145's trial an answer-only response taught the next reply
to write only an answer and close it with `」}<ctrl46>}`. One that ended at a card has no reply, and keeps
the call that offered it ([Proposals](#proposals)). The newest exchange also carries the rows its
tools read, as its response's snapshots carried them (`AskSession.newestToolEntries()`), kept when the
SDK rolls a stopped exchange back. A kept conversation ends when it rolls over, when a turn on it fails,
is stopped, is abandoned by the deadline or is handed down or over, when a reply on it reaches its token cap or a
runaway on it is stopped ([step 7](#2-the-life-of-a-turn): the runaway is on the session, or rolled back
out of it with the turn the reader saw), and on relaunch. A new session is built and **seeded** before
its first request (`AskSession.seed(_:)`; [house rule 6](#5-the-house-rules)), by the warm ahead of the
next question or by that question, with the newest exchanges that fit
(`AskContinuation.seeding(_:budget:)`), and takes the thread's rows into its collector, so it goes on as
the session it replaces would have, from a follow-up's prompt. A thread read back from disk is seeded
with its questions, fenced and, on device, ended with the answer language as a live prompt is, and each
answer's prose, kind, chips and titles (no tiles for a count, a total or a yes-or-no, as in the record),
with no rows: its rows went with its process. So a restored exchange is seeded as the reader saw it: "The
model follows patterns established in earlier turns" ("Optimizing key-value caching in language model
sessions"). A recap in a fresh session's prompt only tells the model what the thread said; a seed gives it
the thread's own turns, so a question that refers back finds its referent where a kept session's would.

**The warm.** The next question's session is made ready while the reader reads (`AskEngine.prewarm()`,
house rule 6), by the predicate the question continues by: a kept conversation can go on when
`AskContinuation.shouldContinue` holds and it isn't due to roll over.
- **When.** As a thread's turn ends, whatever it ended in, while it is still the newest in its chat and
  generated on the device; as a chat is read back (`resume(from:)`), on the device; and as the draft
  begins, on either tier. A build on Private Cloud Compute spends a request of the daily quota, so only
  the draft builds there, and a draft that begins while another warm is being made takes that one over. An evaluation warms only as a draft would (`AskEval`): its questions come back
  to back.
- **A conversation that can go on**, on the device's model: its own session is prewarmed with its next
  follow-up's opening, the referent's line, and nothing is built beside it: "If you know a prefix for
  the future prompt, passing it to `prewarm(promptPrefix:)` allows the system to process the prompt
  eagerly and reduce latency for the future request" (`LanguageModelSession.prewarm(promptPrefix:)`).
- **One that can't** (a turn that needs a fresh session, a rollover, a Stop, a hand-down or a hand-over,
  a turn on the other tier, a chat read back) is replaced as Apple's sample replaces a session that can't go on ("Managing the context window",
  *Handle context window errors*: "extract key entries from the original transcript and use them to seed
  the new session", then `newSession.prewarm()`). A new session is built, seeded, given the thread's rows
  and prewarmed with the opening the question's prompt will have, the recap of what the seed left out
  included. `AskContinuation.followUpPromptOpening` builds both, so the prefix is that prompt's opening
  byte for byte whenever the turn has no photo, scope or steer of its own. "The session starts without a
  KV cache, so the model reprocesses the full transcript on the first call to `respond(to:options:)` or
  `prewarm(promptPrefix:)`", and Apple's sample prewarms a restored session to "Begin rebuilding the
  cache before the person's next prompt arrives --- at least one to two seconds in the future"
  ("Optimizing key-value caching in language model sessions", *Restore sessions from saved transcripts*).
  Built at the question instead, that work would sit between the question and its first token. A session
  that refuses the seed (a host's own, or one whose window
  can't fit the record's newest exchange) is let go: the refusal is the answer, and the question builds
  its own, opened with a recap.
- **A question never waits on one.** A warm runs no generation: it reads the tiers, builds, counts,
  seeds and prewarms. A thread's question stops the warm being made as it takes its turn, without
  waiting for it. The warm asks after every suspension whether it may go on (not stopped, and no turn in
  flight, whose record it would miss) and keeps nothing where it may not, so it never warms in the same
  tick as a request. It is kept once its session's own prewarm returns, so a question that comes while
  that runs stops it and builds its own.
- **Taken or dropped.** The question that starts a new session takes a warm on its tier under 300 s
  old, a seeded one without seeding it again. Whatever changes the record lets the warm go, or stops the
  one being made: a question, a conversation that goes on after all included, a chat read back and New
  Chat.

**The seed's budget.** On device the session's fixed cost (instructions, ten tools and the schema, about
2,847), the seed and one measured follow-up (850) end at the line a turn may start at, 5,163 (85% of the
window, 6,963, less the 1,800-token reserve), so a seed holds at most 1,466 tokens, and the seeded
session takes a second turn before it rolls over. Its worst turn (a follow-up prompt, a reply to the cap,
the app's rows and a re-ask to the cap) ends at 7,781, whatever the fixed cost, since the seed takes what
the cost leaves, before a recap of what the seed left out and the re-ask's domain lines, inside the
window; a re-ask that overflows anyway fails the turn, with Try Again. The newest exchange goes first,
with its rows where they fit and without them where only it fits, then each older one while it fits; what
doesn't is recapped ahead of the follow-up's prompt. On Private Cloud Compute the budget is half the
rollover line.

**Counted, or estimated, never a mix.** On device the engine asks the new session for its fixed cost
(`AskSession.fixedTokenCost(for:)`: its instructions, tools and the reply's schema) and each exchange
the plan may cost (`AskSession.tokenCount(of:)`), rendered as the seed writes it without the schema, all
inside the turn's deadline, and plans the seed from those counts against the counted fixed cost:
"Use `tokenCount(for:)` to understand how many tokens your prompt, instruction, or tool uses"
("Managing the context window", *Understand tokens and the context window*). `AppleAskSession` counts
where `AppleModelSeam` built it on device, with the model's tokenizer, which needs no session
(`SystemLanguageModel.tokenCount(for:)`), each fixed cost once a process. Where any count is missing (a
host's session, Private Cloud Compute's, whose model has no tokenizer AskKit can ask, any on watchOS
and tvOS, where the tokenizer is unavailable, or a count that failed or came past the deadline), the
whole seed is planned from characters, four ASCII characters or one other character a token
(`AskContinuation.estimatedTokens`), against the fixed cost measured on ten tools.

**The recap.** A session that can't be seeded (a host's own, whose `seed(_:)` is the default) opens with
a **recap** instead, and so do the exchanges a seed leaves out: "Already discussed:" with up to twelve
titles, newest first, including exchanges too old to quote, then the last exchanges, fenced as
`<previous_question>` and `<previous_answer>`:

| | Exchanges | Question | Answer |
|---|---|---|---|
| Private Cloud Compute | 3 | 200 characters | 1,200 characters |
| On device | 2 | 200 characters | 400 characters |

On New Chat the engine drops the conversation, the warm session and the tail, and stops a warm being
made; a question waiting for the
old chat's turn stands down, and a turn from the old chat writes nothing into the new one. A thread
restored from disk hands the engine its last three exchanges by the tail's rule, each answer's prose
without what the reply's structure left after it, which a chat an earlier build saved can still hold
([Persistence and history](#persistence-and-history)).

**Rollover.** A kept conversation rolls over at the domain's turn limit (8 on Private Cloud Compute and
3 on device by default), when the last response used 75% of the window, or, on device, when the last
response plus a 1,800-token reserve for the next turn would pass 85% of it. A session that reports no
window size or no usage rolls over on the turn limit alone. A request that outgrows the window anyway
throws `LanguageModelError.contextSizeExceeded`, and the engine handles it as Apple's sample does
("Managing the context window", *Handle context window errors*): a follow-up that overflows is asked
again at once, once, on a new session, seeded, and a seeded session's first request that overflows on
one opened with a recap; the stream reports `.restarted` on the same tier, its prose thrown away, unless
it had drawn prose with less than [the hand-down's](#the-hand-down) 10 s of the deadline left: then the
overflow is the turn's error, under the prose. A grounded retry's re-ask that overflows fails the turn,
with Try Again.

The on-device numbers are measured. Before any tool runs, a session's fixed cost is about 3,560 of its
8,192 tokens: instructions 612, ten tools 1,898, `AskReply`'s schema 698 (337 since its guides became short
phrases) and a first prompt about 350.
Three turns ended at 4,272, 5,061 and 5,908 tokens, with replies of 130 to 300 tokens, under the cap. A
turn starts at 5,163 tokens at most (85% of the window less the reserve), so one whose reply runs to the
1,024-token cap still ends inside the window: its prompt and tool results take about 1,420 of the
reserve, and 5,163 + 1,420 + 1,024 is 7,607. The reserve counts two tool calls, and an on-device request
may make three (`AskContinuation.onDeviceToolCallsPerRequest`): a third twelve-row listing can pass it,
and a follow-up that overflows rolls over as any does. A fresh session whose first reply and grounded
re-ask both run to the cap fits too, as a Japanese runaway's re-ask did (#145): the fixed cost about
3,560, a recap of up to about 400, the first reply 1,024, the re-ask's own prefix, lines and question
about 350, the app's rows about 1,200 and the re-ask 1,024 come to about 7,560, the re-ask sending no
schema, which the first request sent. A runaway is stopped where it shows (step 7), and its re-ask runs
on a new session seeded with the reply as kept, whose first prompt has the schema. And on a session
that holds its first request to a tool call ([retrieval before the answer](#tiers-and-the-seam)) there
is no first reply to throw away: that turn is the fixed cost, a recap, at most three calls' results and
one reply. The same turn takes under 6% of Private Cloud Compute's window.

**Why the newest response's usage.** The session's own counter is a running total, each request's input
being the whole transcript so far. Measured on device, four short turns read 70, 160, 270 and 400 input
tokens while the transcript counted 72, 92, 112 and 132: set against the window, the running total
rolled conversations over long before they filled.

### The deadline and the generation gate

`AskDeadline` races work against a wall clock and, when the deadline wins, abandons it rather than wait
for it to notice cancellation, as a task group would (`TaskGroup`, *Structured Concurrency*): the work under these budgets, a hung model call or a host's hook that
never returns, is exactly what can't notice. An abandoned Private Cloud Compute generation keeps
spending quota until it finishes on Apple's side, and its session is never continued.

`AskGenerationGate.shared` serializes on-device generation across the process, first in, first out,
because overlapping ones can race inside the framework and trip an internal trap, and gain nothing: "for
on-device models they'll end up running sequentially" (Apple's Foundation Models skill,
*LanguageModelSession*). Private Cloud Compute
passes straight through, a waiter whose task is cancelled leaves the queue, and a holder past 90 s is
presumed wedged and passed over. A holder lets the next generation in only once the generations it
started have returned too, within its 90 s (`AskGenerationHolder`): an `AppleAskSession` stream generates
in a task of its own, which a stopped or abandoned turn lets go of while `streamResponse` is still
unwinding.

**A turn lends its place to its tools.** Apple's Foundation Models skill gives a second session inside a
tool's body as a use of a tool, since the model that called it generates nothing until the tool returns.
The turn holds the gate all that time, so a tool that waited there would wait for the turn that is
waiting for it, until the turn ran out of time. Instead `AskLimitedTool` runs each call of an on-device
request under a loan of its turn's place (`AskGenerationLoan`). `AskGenerationGate.run` finds
the loan and lets the tool's generation go ahead, one at a time among the turn's tools. The loan ends
with the call, which returns only once the generations started under it have ended. Work a tool leaves
running past that waits at the gate, as does a tool of a Private Cloud Compute turn, which holds no
gate. Otherwise the gate isn't re-entrant.

**One gate per process.** A host that generates on device outside Ask goes through
`AskGenerationGate.run`, which always waits at `shared`, as every `AppleModelSeam` does. Neither the
gate's initializer nor `shared` is public, and no public API takes a gate, so a host can't make a
second: one of its own would serialize only what ran through it, letting a generation there run beside
one at `shared`. An `AppleModelSeam` generation presumed wedged is logged under the seam's
`logSubsystem` (category `gate`, at error level), and a host's own through `run` under the app's bundle
identifier.

### Triage

`AskTriage` turns each failure into an `AskError`, by the tier whose session raised it, or the tier
asked for where no session was built yet:

| Error | `AskError` |
|---|---|
| An `AskError`, bare or inside a tool's `ToolCallError` | itself |
| A cancellation, bare or inside a `ToolCallError` | `.stopped`, which the engine fails a turn with only for a tool's before the turn's first words: a bare one, or a tool's after them, ends the turn as a stop, keeping what it drew |
| The app's own data couldn't be read, which only the domain can say | `.couldNotReadData`, thrown by a tool, `search(_:context:)` or `deterministicAnswer(for:)`; shown in the domain's line (`couldNotReadDataLine`), and never handed down, since the other tier's tools read the same data |
| Private Cloud Compute's quota limit | `.quotaReached(resetDate:)` |
| On Private Cloud Compute: a network failure, the service unavailable, a rate limit, a timeout, a lost connection, or the context gate | `.privateCloudUnreachable` |
| A missing on-device model asset | `.modelUnavailable(.modelNotReady)` |
| An unsupported language | `.modelUnavailable(.languageNotSupported)` |
| A guardrail violation or a refusal | `.refused` |
| An exceeded context | `.contextTooLarge` |
| A missing `vision` capability, or prompt content the model can't process that carries a photo | `.photosNotSupported` |
| Any other missing capability, an unsupported generation guide, or other content the model can't process | `.requestNotSupported` |
| A timeout on device, concurrent requests, or a generation [the host holds](#the-inference-hold) | `.couldNotAnswer` |
| A rate limit on device | `.model(tag:)` |
| A grounded retry's plan that reached its token cap | `.model(tag:)`, tagged `planCap` |

Anything else becomes `.model(tag:)`, tagged with the error's case name, read by reflection, or else
its domain and code, never the SDK's message, which can quote the reader's data. A tool's failure is
tagged by what the tool threw, inside `ToolCallError(…)`, and no tag runs past 60 characters. A session
or an engine without photo support fails a question that carries a photo with `.photosNotSupported`
(not retryable, not a tier outage) rather than answer as though it had seen the photo, and so does a
model that says the photo is what it can't take. That is read from the error, not from whether the turn
had a photo: a model that can't reason, asked with a photo, isn't failing on the photo.
`.requestNotSupported` is a verdict on the request, which is the host's (its schema, its tools and the
options AskKit asks with) more than the reader's: it fails the same way every time, so it offers no Try
Again and no coaching, and the routing log keeps the raw error's tag, which names the case. `AskError`'s
lines live in AskCore's catalog: a failed turn stores its case beside its sentence, and the line is
rendered again from the case in the reader's current language, or from the stored sentence once the
case no longer decodes. A reason no tier could serve that this build has no case for decodes as
`AskUnavailability.unknown`, and reads as its line.

### Prompts and fences

AskKit fences what it composes in five tags, held in one list that `AskPrompt`'s sanitizer reads:
`user_request`, `rows`, `previous_question`, `previous_answer` and `tool_result`.
- **The question** is clamped to 500 characters of at most 16 Unicode scalars each (a character can
  stack any number of combining marks), redacted, neutered and fenced in `<user_request>`. Thread
  titles and a photo's label are clamped to 60 characters, flattened, redacted and neutered; the label
  is fenced in `<rows>`, as a recap's titles are. The answer a recap or the follow-ups request quotes is
  redacted, neutered and fenced in `<previous_answer>`.
- **Dropping and swapping**, the first thing `AskPrompt.sanitizeForFence(_:)` does: what a reader can't
  see goes as it goes from the question (tag characters, bidi controls, a run of joiners, every other
  format or default-ignorable character), and so does every C0 and C1 control but the tab and the line breaks, and a
  straight double quote becomes `″`, which the model can copy into its answer without ending the
  answer's string. Every path that sanitizes does all three before it redacts.
- **Redacting** (`AskPrompt.sanitizeForFence(_:)`) turns each of AskKit's fence tags, opening or closing,
  into `[redacted]` in any spelling that compatibility decomposition (NFKD) maps to the tag once marks
  are dropped: any case, whitespace or attributes; a combining mark or a format character beside a
  bracket or inside the name; punctuation after the name; the fullwidth, small and negated brackets
  (`＜ ＞`, `﹤ ﹥`, `≮ ≯`); and letter forms such as mathematical, circled, ligature and precomposed
  letters. Nothing else is redacted: other brackets stay, as does a tag spelled with a Latin-looking
  letter of another script (Cyrillic `о`) or a slash-like character (`⁄`, `∕`), which normalize to no
  ASCII.
- **Neutering** (`AskPrompt.neuteringTags(_:)`) swaps ASCII angle brackets for `‹ ›`, so no tag can be
  spelled with them.

**Tool output is untrusted.** It reaches the model as the tool returns it, so a tool puts every field
through `AskPrompt.clamp(_:_:)`, as the demo's `DemoSearch.render` does, and keeps the rest of
[ADOPTING.md's rules for tools](ADOPTING.md#the-rules-for-tools); `clamp`'s doc comment says what each
pass does. Tool output takes no fence of its own and none of AskKit's tag names: in the grounded
retry the engine fences the search's output in `<tool_result>` and redacts every AskKit tag inside, a
wrapper's included.

The domain's `promptLines(question:overview:)` and `refine` get the reader's question clamped, not
redacted, so a line quoting it is the host's to clamp. The rendered answer loses every link and image
URL the markdown parse produced: the model writes a link's label and its destination, so a link would
be a hidden tap target inside trusted app chrome. The links the prose then draws are AskKit's
(`AskProseLinks`): each covers a name of a row the turn read, found in the rendered text by
`AskAnswer.mentioned`'s rules, and its destination is a token, an index into the turn's links, that
the prose's own `openURL` action takes back to the row's id for `askItemOpener` and that opens nothing
anywhere else.

**The answer's language.** The engine opens every session's instructions with Apple's sentences for the
person's locale and the answer's language, then a blank line and the domain's own words
(`AskPrompt.instructions`, whose doc comment has each sentence and when it is left out). On device it
ends every prompt it streams with the language's sentence again, after the fenced question
(`AskContinuation.languageLine`): a fresh first ask, a kept or seeded follow-up, the grounded retry's
re-ask and the re-ask with a call of an answer from the thread, but not the planner's prompt or the
follow-ups request's, which have instructions of their own. The model reads the tools' English output
straight before it answers, and with the language said only at the top, some answers came in English.
Apple: "Try repeating key instructions at
the end of your input to emphasize the importance" ("Prompting an on-device foundation model", *Iterate
and improve instruction following*). At the end, the prompt's opening stays byte-stable for a prewarm's
prefix, and the record keeps the sentence with the prompt as sent.
[ADOPTING.md's The answer's language](ADOPTING.md#the-answers-language) says what a domain writes, and
when no language is named.

### Writing a domain's tools

A domain declares its tools in groups (`AskToolGroup`), each with the optional sentence that routes the
model to them, the tiers that offer them, and whether only a conversation does:

```swift
func toolGroups(_ context: AskToolContext<Book>) -> [AskToolGroup] {
    [
        // First, so on device it is always kept.
        AskToolGroup(tools: [SearchBooks(context: context)]),
        // Private Cloud Compute alone: its window holds a whole shelf's summary.
        AskToolGroup(tiers: [.privateCloud], tools: [SummarizeShelf(context: context)]),
        // A proposing tool: only in a conversation, with the one sentence its description can't say.
        AskToolGroup(
            "Call add_book only when the reader asks to add a book.",
            conversationOnly: true,
            tools: [AddBook(context: context)]
        ),
    ]
}
```

As it builds a session (`AskSessionMaker`), the engine keeps the groups for the session's tier,
leaves out the conversation-only ones outside a conversation, and on device keeps the first and each
later one that keeps the session at five tools or under, so a smaller group after one that didn't fit
may still be kept (house rule 3). It hands the seam the kept groups' tools, and the domain's
instructions ended with their sentences as one paragraph, from that one choice, so the tools and the
words can't disagree. It logs a domain mistake, a fault, for each group the limit leaves out and for a
first group past five, once an engine; for instructions or a `promptPrefix` that name a tool the
session lacks, once an engine; and for instructions past three paragraphs, once a process. Where it
counts an on-device session's fixed cost, as it seeds one, a cost past the 2,847 tokens AskKit's
budgets were measured with is a notice, once a process.

**Days and hours, read from words.** A tool whose argument is a day or an hour takes the words, and
`AskTimeWords` reads them. `AskTimeText` cuts them into words, numbers and marks. `AskTimeLexicon` holds the
phrases of the calendar's language and of English: AskKit's own lists (`AskTimeLanguages`), with the names of
the weekdays, months and halves of the day from the calendar and the number words from `NumberFormatter`.
`AskDayReader` finds the days and the parts of the day, `AskDateReader` the dates with a month, and
`AskHourReader` the hours and the lengths (`duration(in:now:)` is a length as one `Duration`, for an action's
need), each bound turned round by a "not" that is its own. The
longest phrase at a place wins, so a list also holds phrases that only contain a day's word and name none.
What Apple's own parsers leave open is in `AskTimeWords`'s doc comment. These word lists stand beside house
rule 7: they cover all 25 languages, and they read a value out of words the model has already picked for an
argument, never what kind of request it is.

**Why AskKit's own value.** Apple's way to bundle "its own instructions and tools" is a custom
`DynamicInstructions` ("Composing dynamic sessions with instructions and profiles"), but in the 27.2
SDK an `Instructions`, a conditional or a tuple of them gives no way to read its tools back, and the
engine needs each tool: to hold it to a request's calls (`AskLimitedTool`), to count it with
`tokenCount(for:)`, and to check the instructions against the session's names. So the engine composes
the groups into the session's instructions and tools itself. A domain that writes `makeTools(_:)` alone
gets one group of all its tools with no sentence (`toolGroups(_:)`'s default), which the engine keeps
whole as the first, logging past five as before.

Measured on Apple's on-device model, in the evals of the three apps built on AskKit. The lessons for a
tool's author, with what was measured for each, are
[ADOPTING.md's rules for tools](ADOPTING.md#the-rules-for-tools). What was measured on naming the
answer's language, and dropped, stays here:

- **The language: Apple's sentences, and nothing of AskKit's own**
  ([Prompts and fences](#prompts-and-fences)), the second said again at the end of each on-device
  prompt, before any tool runs, never inside a tool's output. Two more ways of naming it were measured,
  and dropped on 2026-11-08 for Apple's practice:
  - **A line at the end of every tool result**, "Write your answer in Japanese (日本語).", which 0.6.0
    added as `toolResultEnding(answerLanguage:)`. It raised answers in the asked language, in Klosyt
    from 7 of 23 to 18 of 24 in Japanese and in vultyr from 1 to 90 of 108 in Chinese. But read last, it
    read as the end of the turn's tool use: a question that takes a second search stopped after the
    first, and Kabynyt's change requests reached `edit_item` in 6 of 32 runs against 14, with 13 to 16
    of 32 answers saying the change was made, against 4 or 5 of 24. And it was an instruction inside
    tool output, which vultyr's instructions say is never obeyed: in Chinese, 10 of 23 turns on one
    result shape threw `LanguageModelError.refusal`, against none without it. Kabynyt and vultyr left
    it off.
  - **A guide sentence**, the reply's `answer` guide reading "The answer, in the language your
    instructions name: …". Without the line it gained nothing: Kabynyt's Japanese was 8 of 8 and its
    Korean 6 of 8 in both arms, and vultyr's Chinese answers were in Chinese 0 of 108 times against 1,
    with 20 of 212 follow-ups in Chinese against 44 of 216, and 2 refusals against none. With the line
    on, Klosyt's Japanese rose to 76 of 96 from 66, and its Korean (52 of 96 each) and English (119
    against 120 of 120) held.

### A search over Spotlight

`AskSpotlightDomain` is an `AskDomain` whose search is AskKit's: one tool, `search_items`
(`AskSpotlightTool`), over the items an app has filed in Spotlight. The host describes them once
(`AskSpotlightItems`), and [ADOPTING.md](ADOPTING.md#searching-what-is-already-in-spotlight) has a whole
domain. It lives in AskCore, since a host that doesn't use it pays nothing for it at launch: a Mac client
loaded the same libraries with it as without (700 with AskCore alone, 711 with AskUI), CoreSpotlight
among them both times.

**AskKit's own tool, over Apple's index.** Apple's `SpotlightSearchTool` ("Making your indexed content
available to Foundation Models") searches the same items, and is the place to start again when it changes.
On device it needs a `.focused(_:)` guide to fit the window, and that guide can't ask for what was added
this month, what came out before a year, or the oldest. Over the same 200 items, with 34 questions asked
3 times each on 2026-12-13, it answered 46 of 102 right, and the probe this search was made from 73. On
look-ups in English they were even. Asked once each through the engine that day, the search as it ships
showed the right items, or said the right thing, for 24 of the 34.

- **The search is `CSUserQuery`**, Apple's for text a person typed ("Building a search interface for your
  app"), so no word of the model's is read as query syntax. The kinds, the years and the dates are filters
  AskKit writes.
- **Words first, meaning second.** Meaning is asked only where no word matches, since beside matches by
  word it adds items nobody asked for, and a count counts them. It finds nothing, and throws nothing, until
  the system has its model ready. So the tool calls `CSUserQuery.prepare()` as the first session is built,
  and asks up to three times.
- **An argument exists only for what the host files.** The schema is built from the description, and each
  choice is required, with a value that means none: left optional, the model skipped them.
- **Late and failed are not empty.** Spotlight gets 5 seconds a look, because under load it can go minutes
  without answering. Then the model is told that the search didn't work, the log says why, and the
  overview says there is something to ask about.
- **An item filed a moment ago can be missing, and nothing says so.** Spotlight answers
  this query from what it has taken in so far. It made plainer ones wait for the new items, probably because
  they asked for no ranking: on a busy iPhone simulator with iOS 27.3, 35 of 35 had no answer in 10 seconds,
  and `searchd` logged "Stalling … because the task has data in the set queue". AskKit's answered at once,
  the first time with nothing and the next four with the item. Ranked stays: a reader mostly asks about
  things filed long before, and a search that waits would time out.
- **A date the host didn't name is left out** of what the model reads: a file's creation date is no release
  date.

### Persistence and history

A domain whose `persistence` is `.thread` (the default) keeps the thread in
`Application Support/<appDirectory>/ask-thread.json`, through `AskThreadStore`:
- **Cap.** At most 50 turns, the oldest dropped.
- **Writes.** They are atomic, made off the main actor after each turn, and excluded from backup; a file
  the system won't exclude fails the write. They use complete file protection except on a Mac (native,
  Mac Catalyst, or an iPhone or iPad app), where they keep the system's default class,
  `CompleteUntilFirstUserAuthentication`: on macOS 27.2 complete protection fails every write while the
  Mac is locked, sandboxed or not, and the Mac build has no moment to retry a refused write, as iOS has
  when protected data comes back, so every turn written then would be lost (`AskStoredFile`). No file
  past 64 MiB is written or read. Every write and delete says whether it took, and a caller whose write
  didn't keeps every other copy of what it was writing.
- **Decoding.** Every entry decodes field by field with defaults, and a load salvages what it can entry
  by entry; a row that no longer decodes costs its answer that row, never the turn, and the read logs
  how many went. A row that won't encode, such as one holding a NaN, is left out of its answer on disk
  in the same way, and the rest of the turn is written. The thread's next save, a chat opened and filed
  again, and a chat set aside put back with its filing write an answer without the rows that didn't
  decode, as the screen shows it; only a proposal's late outcome leaves a filing holding such a row as
  it is, and the card reads back with the outcome unknown.
- **A turn keeps its id.** Each is saved with the `UUID` it was asked with (`AskThreadEntry.id`), and a
  turn read back has it, so the turn is the same one in every copy of its chat, on screen again and at
  the next launch. Files written before turns were saved with their ids hold none, and an earlier build
  that saves a chat again drops them, since it writes only the keys it knows. A turn with none, or one
  that isn't a UUID, gets the id its question and its date give (`AskTurnID`), the same at every read
  and in every build: two copies with no ids agree, and a copy with none is matched with one that has
  them by the id that one's own question and date give (`AskThreadEntry.isSameTurn(as:)`). Several turns
  of one file under one id each get that id too, so no turn is taken for another. A turn with no date,
  as in files from before 0.1.0, has its words alone to go by; two chats can open with the same
  ones, so it never tells which chat it is in, and it gets an id of its own as it is put on screen.
- **Read once, and stamped.** Every turn is saved with the stamp of the reply reader that read it
  (`AskThreadEntry.replyReader`, `AskReplyReader.version`), and a stamped turn reads back as it was saved,
  whatever it holds: the engine read its prose and follow-ups as the model wrote them (step 7 and 9 of
  [the life of a turn](#2-the-life-of-a-turn)), and what was saved is what its reader was shown. The
  store, the screen and the recap trust it, and nothing cleans it again. A newer build's stamp reads the
  same way. A turn with no stamp, which a build before it saved, or one
  whose stamp this build can't read, is read once as it is decoded (`AskReplyReader.readBack(_:)`), then
  stamped, so the chat's next write keeps what that read left:
  - its follow-ups lose what the reply's structure left after a question, and are held to a chip's
    guard. Their Markdown isn't read again: every build since 0.1.0 saved them plain, and a chip whose
    escape, entity or code span that clean took apart would read as Markdown a second time
    (`AskReplyReader.savedChips(_:)`). Chips a build before 0.1.0 saved with their Markdown keep it;
  - a turn that didn't finish, a truncated answer or one that failed under the prose it had drawn, is
    cut as its last partial was drawn (`AskReplyReader.partial(_:)`), in the turn's text and its
    answer's alike;
  - a finished answer is cut as a finished reply is, though not tidied again (`AskReplyReader.finished(_:)`).
    Its prose may be a refine pass's, the domain's own words, and nothing on disk tells them from the
    model's, so that prose is cut too where it holds the reply's structure (#155);
  - an answer the cut leaves with no prose, the whole of it structure, reads back as a turn that failed
    before its first words, as the engine fails an empty reply: a stop where the reader stopped it,
    otherwise `AskError.couldNotAnswer`, either offering Try Again;
  - a domain's own answer, which has no tier, keeps its prose and follow-ups as given.

  Each cut runs until it changes nothing, so a turn read again is as the first read left it, and a turn
  this build saves reads back as saved even by a build that drops its stamp. A store built on an engine
  of a host's own shows and saves its answers as the engine gave them, and reads them back so.
- **Never written over.** The store writes back only the turns it was handed, so a thread read in part
  is first kept whole beside the thread as `ask-thread-original-<id>.json`, and a launch that reads all
  of it puts the rest back into its chat. If the original can't be kept, the thread is unreadable rather
  than cut down by the next save.
- **An unreadable file** is one that is not a thread, none of whose turns decode, or one past 64 MiB.
  It reads as unreadable, never as empty, which would look like a fresh install and let the next answer
  write a one-turn thread over it. It is set aside beside the thread as
  `ask-thread-unreadable-<id>.json`, never overwritten, and the screen says so. A launch that can read
  it files it with the earlier chats.
- **A file that couldn't be read at all**, as on a locked device, stays in place, and nothing is
  written over it until it reads. It is read again as protected data comes back and as the screen
  does, and its turns go above any asked meanwhile. Until then New Chat sets it aside, Delete All Chats
  deletes it, and the turns asked meanwhile go into a provisional filing: off the list while on screen,
  counted by no cap, taken for no chat's earlier filing, and gone once they are written as the thread.

New Chat files the finished turns into `AskThreadArchive`:
- one file per chat under `threads/`, plus an index;
- at most 50 chats, the oldest going first, never the chat just filed;
- the chat files are the record, and every read of the index adds any chat file it doesn't name;
- a filing it can't read whole is never replaced: the chat is filed beside it;
- a chat is known by its turns, so nothing beside the thread says which filing is its own: a filing is
  this chat's where the chat holds the turn it opened with, or the turn it ended on, whose ids the index
  lists (`AskThreadSummary.isSameChat(as:)`). An index an earlier build wrote lists no ids, and those two
  turns' dates tell;
- New Chat and an open file the chat on screen in one write, which takes a provisional filing's place; an
  open files it again, each filing replacing the last, while the reader marks it meanwhile (a verdict,
  a card's answer, an undo).

The History button lists these chats, opens one, and deletes one or all. A chat deleted while it opens
opens nothing, and the chat on screen stays as it was.

**A chat opened again opens as any chat does**, though its turns have the ids they had: at its end, with
its evidence rows closed, nothing drawn in and nothing announced. So what the screen keeps for a turn
while its chat is up, it keeps by the turn and by which showing of a chat that is (`AskShownTurn`,
`AskConversationStore.showing`), and never by the id alone.

**One chat in two places is joined.** A New Chat whose clear failed, or an open cut short, leaves the
chat in both the thread and a filing. A thread read at launch or again is joined with a filing of the
same chat, as is the chat on screen when that filing is opened: every turn either copy holds, in the
order asked, but a failed turn the other copy asked again, each turn both hold keeping what either
settled, such as a proposal's outcome or a verdict (a perform still out counts as further than a
failure, which may be the attempt before the reader confirmed again), and the id the thread or the
screen has it by. The join is written as the thread, and the filing goes once that write took and every
one of its turns decoded.

**The only copy is never what gets deleted.**
- New Chat clears the thread only once the chat is filed; a clear that fails then is owed, like Delete
  All Chats' deletes. If the archive refuses the chat (a locked device, a full disk), it is written as
  the thread and set aside for the next launch to file. Where it can't be set aside, the thread stays
  as the chat's last copy and nothing is written over it until it can be, so an unfiled chat also
  blocks opening an earlier one, and the turns asked meanwhile go into a provisional filing, as beside a
  thread that couldn't be read. A chat it can write nowhere waits in memory to be filed.
- Opening an earlier chat does nothing if filing the one on screen fails, and the list says the chat
  couldn't open, as it does for one that won't read or has gone. The opened chat comes off the
  archive's list only once it is written as the thread and every one of its turns decoded. A filing
  again that fails after one took leaves that one, and the chat on screen is in two places until it is
  filed next.
- A save the disk refuses is tried again as protected data comes back and as the screen does.
- Delete All Chats outranks that rule: what the reader deletes is deleted. What the disk won't delete
  is owed and tried again, and a New Chat deletes it too; a chat whose file won't go stays off the
  archive's list while the file is tried again. A thread or a set-aside file that never goes comes back
  on a later launch, the thread as the chat on screen and the file filed with the earlier chats.
  - **The retry deletes by name.** It removes only the set-aside files that were there when Delete All
    Chats ran, sparing one a later New Chat set aside (the reader's chat, waiting for a launch to file
    it). A folder that won't list owes every file that was in it, never none: the retry lists it again,
    sparing those set aside since.
  - **Nothing owed outlives the process.** A marker of what is owed would have to outlive the failure
    that blocked the write: in the same folder it fails under the same lock, permission or full disk,
    and anywhere else, such as the host's defaults, it would be storage of AskKit's own outside its
    folder, which AskKit doesn't keep. So a chat waiting in memory to be filed is lost to an app quit
    first. The archive's deletions are the exception: every index it writes names the chats whose
    deletion hasn't taken (`AskThreadIndex.deleted`), so where that write succeeds, a relaunch keeps
    them off the list too.

`.perLaunch` keeps the thread for the process only, and removes the feedback attachments the launch
before left. Chats saved while the domain was `.thread` stay on disk: only the host knows it has moved for
good, so it deletes them, with `AskConversationStore.deleteSavedChats()`.

**An undo value too heavy for its turn is a file of its own** (`AskUndoFiles`): one over
`AskProposal.maxPayloadBytes` goes in `ask-thread-undo/<id>.json` beside the thread, and the turn holds the
id. A chat's file is written again whole at every turn and tap and read whole at every launch, so a heavy
value in it would be paid for each time.
- **Written before the change is said to be made.** The file is on disk before the turn, or the card, says so.
  A quit between the two leaves a file no chat names, and a card read back with its outcome unknown, as a quit
  before the turn's save always has. Where the disk refuses the file, the value goes in the turn after all: the
  change is made by then, and the turn takes both to disk or neither.
- **A file belongs to the chats that name it, and nothing else says when it can go.** A chat leaves in many
  ways: deleted, the oldest past the cap, cut to its newest 50 turns, saved again by a version that leaves the
  record out. So no way has a removal of its own to forget. After each, after an undo and at a launch, the keeper
  lists the files and takes away those nothing names (`AskChatKeeper.tidyUndos(beside:)`), in the queue the
  chats are written in, so none is between two files as they are read.
- **Named in the bytes.** A chat this version can't decode, or one set aside, can be read by another, so the id
  is looked for in each file's text. A chat that can't be read at all, as on a locked device, may name any of
  them, so then none goes, and the next tidying settles it.
- **In use, it stays.** An undo that is out has its value in memory, and the host may refuse, which leaves the
  change to undo again. So the file outlasts the asking, and goes after it if the chat was deleted meanwhile.
- **Two stores over one thread** is the misuse the store warns of: a chat on one's screen can be on disk
  nowhere, so neither tidies while the other is alive.
- **Delete All Chats and `deleteSavedChats()`** remove every one, named or not.

**The files are the store's alone.** `AskThreadStore`, `AskThreadArchive` and `AskFeedbackAttachments` read
and write only for `AskConversationStore`, with `package` reads and writes: the rules above live in its keeper
(`AskChatKeeper`), and a host's own `clear()` could delete a chat's only copy. A host builds the three only to
hand them to the store, to keep the files in a folder of its own; it lists the chats through the store's
`history`, and the attachments are shared from the settings card's diagnostics row. A widget reading the chats
from an App Group folder decodes `threads/<id>.json` as `[AskThreadEntry<Row>]`, which is public and
`Codable`.

### Proposals

A tool may offer to act, not just read (`AskProposal`): the model proposes, the reader confirms, the app
performs. The tool calls `AskToolContext.offer(_:)`, which records the proposal with the collector
(`AskCollector.record(proposal:)`) and returns its receipt. A turn holds one proposal. A second one is
dropped, and its tool says to ask again for it. A call that makes the same card again, as the on-device
model can, gets the same receipt. A card that can't be made says nothing is offered, and the model answers.

**In a conversation the card is the whole answer**, on every tier, since a model asked for a sentence
beside it can say the change is made. The request ends at the step that puts the card up
(`AskGenerationRequest.endsAtCard`), once every call of that step has run: `AppleAskSession`'s profile
throws from `onToolOutput`, as Apple's "Composing dynamic sessions with instructions and profiles" has a
request stopped, and catches it. The engine makes the answer (`AskAnswer.isCard`): no words, kind, chips or
basis line, the rows the turn read, and as tiles the ones the card's title names, by the rule that finds
those an answer's words name. The deadline or a failure after the card is up leaves it up; the reader's
Stop takes it with the turn. A host's own session that can't end there is let go of at its first snapshot.
Apple's session takes the exchange back as it ends, so the next question starts a new one, seeded with the
record, which says what was offered and what became of it (`AskProposal.told(_:)`). The store tells the
engine as the reader answers the card (`AskAnswering.noteOutcome(_:of:)`). The engine keeps the outcome
beside the record and adds it as the record is read, so one that lands while the next question is being
answered isn't lost when that turn writes back the record it began with.

**The seed says it in the tool's output, in place of the receipt, and writes no reply**
(`AskExchange.telling(_:)`): "Proposed, not done" is untrue once the card is confirmed, and the model wrote
nothing. Said as a reply, the model took the sentence for its own and gave it to the reader ("A card offered
this: Daily Pick (Turn On). It was confirmed and is done."): 5 of 12 later answers on device took it up, and
none of 12 with it in the output (macOS 27.3, 2026-12-13). An exchange with no such output still says it as
its reply: one read back from disk, which keeps no calls, or one whose tool words its own receipt.

**AskKit's line stands over the card while it waits** (`AskProposalLine`): nothing changes until the reader
chooses its button, which the line names, or, for a hand-off, just by opening what it opens. Where the turn
asked for a second card it adds that another change takes another question, or that more are
[still to come](#several-changes-in-one-request). It goes once the reader has answered or asked something else, and it is never saved, so a chat opened again shows it over a card still
waiting. An answer with words of its own has none: one saved before the card was the whole answer, or one
the app gave itself.

The answer carries the proposal to its card in the host's words, never the model's: written from
the row it acts on or, with none (a reminder), showing what it will keep as it will keep it, the model's
reading of the request clamped inside the host's words. The button's label is the host's alone, and only
the reader's tap reaches `AskDomain.performWithUndo(_:)`, whose default calls `perform(_:)`. A `.handOff`
proposal never reaches either: confirming it opens something of the host's own
([below](#what-a-card-opens)). A standalone turn has no card to confirm on, so a domain leaves proposing
tools out of it.

`AskSettingTool`, `change_setting`, is AskKit's own proposing tool, for the host's on/off settings. The
host lists the ones Ask may change (`AskSetting`), and the tool's schema gives the model their ids as a
closed list, so no question reaches a setting the host left out. The card carries an `AskSettingRequest`,
which the host's `performWithUndo(_:)` applies to the same list and its `undo(_:of:)` puts back. A setting already as asked gets no card, nor
does one whose own check says why it can't change now.

A proposal is carried out at most once for each yes. The yes is saved with the turn
(`AskProposalOutcome.performing`), and `perform` is called only once that write lands. A yes the disk
refuses, or whose chat ends before it is saved (New Chat or Delete All Chats at that moment), isn't
carried out (an earlier chat opening files the chat on screen again until its filing holds the yes, so it
refuses none): the card says it couldn't be done, as for a failed perform, and on the
newest turn offers the action again. Under `.perLaunch` nothing is saved first, since no relaunch reads
the thread back. `perform` runs off the main actor and nothing waits for it, so New Chat and an earlier
chat opening go ahead while it runs, even if it never returns. Its outcome is written onto the turn
wherever that is when it returns: on screen, in its chat opened again (whose card shows it under way
until then), in an ended chat's filing, or in the copy New Chat kept of a chat the archive refused, set
aside beside the thread or held in its place. The turn has the same id in each of them. A card read
back with its yes still out and nothing in the process carrying it out, as after an app quit, takes no
tap and says that it can't tell, since its outcome is unknown and confirmed again it could be done twice.
So does one whose outcome this build can't decode, such as a case a later AskKit wrote.

**What a card did can be undone from it, on any turn, for as long as the chat is kept.** The host returns an
undo value with the line (`AskPerformed`), which is saved with the turn (`AskUndoRecord`), and AskKit hands
both back to `AskDomain.undo(_:of:)` when the reader asks. AskKit can't know what else has changed since, so
the host compares and may refuse with a line of its own: the change stands, the card says why under what it
did, and Undo is offered again. The value can weigh 8 MiB (`AskPerformed.maxUndoBytes`); a heavy one is in a
file ([Persistence and history](#persistence-and-history)). Where that file has gone, the card says that the
change can no longer be undone and offers it no more, and the host isn't asked; where it can't be read now, as on
a locked device, nothing was undone and Undo is offered again.

- **At most once for each time it is asked**, by a yes's rule. `.undoing` is saved before the host is asked;
  a write the disk refuses, or whose chat ends first, undoes nothing; and one read back with nothing carrying
  it out says it can't tell and takes no tap. A redo is a yes: `.performing` is saved, and
  `performWithUndo(_:)` called again.
- **One at a time in a chat** (`AskUndoQueue`). Undos and redos run in the order they were chosen, whichever
  turn each is for, since a later change can rest on an earlier one and AskKit can't tell which do. One that
  never returns holds up no other chat's.
  `AskConversationStore.undoChanges(_:undoManager:)` takes several turns' changes back, the newest first, and is
  what a card for "undo everything" runs ([An order](#an-order)).
- **For ten seconds, and no longer** (`AskUndoQueue.patience`). Past that the ones after it go ahead, and the
  host's own comparison is what then keeps an undo from landing on a change it doesn't know. The card of the
  one still out says that it is under way, and takes its answer however late it comes. A Redo of the same
  turn waits for its undo as long as that takes, does nothing if the host refused, and holds up no other card.
- **One that waits has been asked of nobody.** Its card reads as under way, from memory alone
  (`AskTurn.isUndoWaiting`): `.undoing` is saved, and the host asked, only once its turn comes. An app that
  quits first, or a chat that leaves the screen, leaves its change done, with its Undo.
- **The card and the system's undo stack say the same** (`AskUndoStack`). A change is an entry on the undo
  stack of the window its card was confirmed in, named for the card's button. The card's Undo goes through
  that stack, so it leaves a Redo as Command-Z does, and brings its entry to the top first, from under
  whatever was done since. An entry whose undo or redo came to nothing goes, and so do all a chat's entries
  when it leaves the screen or its store is let go. A chat read back starts with none, since an undo stack
  lasts for a window: its cards' own Undo still works.
  On the Mac the composer keeps the focus and undoes its own typing first, so what it held is forgotten as it
  is sent (`AskSentTyping`): Command-Z after a card's yes is the card's.
  A shake goes to the first responder, and a card's yes leaves iPhone's screen with none, so a view behind the
  screen is it while the window has something to undo and nobody else is (`AskUndoResponder`, below).
- **The model is told**, as of every other outcome: "It was confirmed and done, then undone".
- **An earlier AskKit reads the file.** A change keeps the outcome `.confirmed` it had, with the undo record
  in a key of its own that an earlier version leaves out: it shows the change as done, with no Undo. It reads
  `.undoing` and `.undone` as the unknown outcome above. A turn it saves again loses the record, and with it
  the Undo, and a value it had in a file is removed at the next launch of a version that knows of the folder.

#### What a card opens

Confirming a `.handOff` has the host open a sheet over the chat (an editor, the camera, a file picker, a
paywall) or a page (a list, statistics, a permanent action with a confirmation of its own), through the
`askDraftOpener` environment value: an `AskDraftOpenAction` over the host's `AskHandOffRouter`. With no opener
the card's action is disabled. (A hand-off is unrelated to the
[hand-down and the hand-over](#the-hand-down) between tiers.)

- **One door for both.** The router is handed an `AskHandOffReport` with the proposal, and returns whether
  what it opened will use it (`AskHandOffOpening`). The kind on disk stays `.handOff` for both: 0.12.0 drops
  the card of a kind it doesn't know. An `AskDraftRouter`, whose `open(_:)` returns nothing, is an
  `AskHandOffRouter` that never reports.
- **A page** is recorded as opened (`.handedOff`), and nothing more is known of it.
- **A sheet** says that it finished, with a line and an undo value as `performWithUndo(_:)` returns them, that
  it failed, or that it was cancelled. It can say more after its first word and never less: a save that failed
  can be tried again in the sheet, and what finished stays finished. The change is undone like any other, but
  has no Redo: the reader made it in the sheet, and `performWithUndo(_:)` is never asked for one.
- **Letting the report go is the last word.** SwiftUI lets go of a `sheet(item:)`'s item as the sheet closes,
  so a report kept in the item goes with it, a swipe down included. One that goes without a word is a sheet
  closed unfinished. It is also when the outcome is announced and the card takes VoiceOver's focus, rather
  than under the sheet.
- **It opens at once**, where a perform waits for the yes to be on disk: opening changes nothing. While it is
  open the turn holds `.performing`, so an app that quits with a sheet up, as the system can end one behind
  the camera, reads the card back as one it can't tell about. It offers to open it again, which a perform's
  can't: opening twice does nothing twice.
- **No card is left without a tap.** While something is open the card has a button that opens it again, on the
  newest turn, for a host that never says it closed. The card then waits for the last one opened: one before
  it can still say that it finished, which is true whichever it was, and nothing else. The first to finish is
  the card's answer. Nothing else waits for a sheet: not a question, nor another card's yes or Undo.
- **What it says reaches its turn wherever that is**, as a perform's outcome does: on screen, in its chat
  opened again, or in an ended chat's filing. A deleted chat stays deleted.
- **0.12.0 reads the file.** What finished reads as done, and what was opened as opened. A sheet that was
  closed (`.cancelled`), or is still open, reads as one it can't tell about, with no tap.

### Actions

`AskActions` holds what an app can do, apart from any chat, so that a button, an App Intent and a card run
one piece of code. [ACTIONS.md](ACTIONS.md) is for the host; this is why it is as it is.

**The types are the host's where it writes an action, and gone in the list.** `AskAction` keeps its input and
its undo value typed, and hands the list closures over a request and JSON (`AskAnyAction`). Every run goes that
way, a button's too, so a host's test of an action covers what a saved card does with it.

**A request is values by name, not the host's own type.** `AskNeed` writes and reads both ways, so what a
form, a shortcut or a model fills in by name is what a button's typed call makes, and one check holds them all
to the ranges and choices the host wrote. A request carries its action's id, and one with a missing, unknown
or misfitting value is refused whole. **That holds for a card saved before the needs changed**: a length dropped
since, or a range narrowed, makes its request one nobody has checked, so confirming it does nothing and says that
the app can no longer do that. A confirmed card isn't read again. It shows what was saved with it, and its Undo
rests on the action's id and the undo value alone, so a change made under the old needs is still taken back.

**One value can be asked about alone.** A need holds a check of its own (`AskNeed.refusing(_:)`), so "can this
one be muted at all?" is asked before the rest is chosen (`AskAction.refusal(knowing:)`), with nothing made up to
stand for it. The action's own `refusal:` is for what no one value decides, and is asked with nil until every
value is there. A run asks both.

**A length is kept as its seconds**, a number, so a request that held a number of seconds reads as one. It is
seconds and not `DateComponents`, since "a month" is no length until it is known from when: `AskTimeWords` turns
the reader's words into one, from now, with every day 24 hours long.

**A change can't be written without its undo**, since a card or Siri can make it on a word misheard. The
initializer asks for both, and `AskChange` has no case for a change that can't be taken back. What can't be is
an opening: the app's own page, with its own confirmation.

**The library opens nothing.** An action that opens a sheet or a page can't be run from the list, which says
so: what is on screen is a screen's to know, and an intent can run with none.

**The card adds nothing to it.** An action's request is the card's payload, and its undo value is the turn's,
as bytes, so both weigh what they would have. What the card says is the action's too, written from the request
where it gives `button:` and `consequence:`. A place other than a chat that keeps an undo value keeps the bytes
itself: `AskActions` writes no file, and an intent's undo is in memory
([An action for an App Intent](#an-action-for-an-app-intent)). `AskSettingRequest` keeps its own payload and its own list,
which saved chats and hosts have, and `AskSetting.action` puts a setting in a host's list of actions. The list
reads no payload but its own: a host says which action a setting's card, or one from before it had actions,
asks for (`perform(_:)` over a request), so an id two lists share never runs the wrong one.

**Several requests can be one change** (`AskActionUndoEntry`), for an intent over several things. Each is checked
before the first is run. There is no transaction across an app's store, so one the store refuses on the way
leaves what was done before it, on the undo stack. An undo goes through them last first, leaves one that
changed since, and takes the rest back.

**An undo needs a first responder** (`AskUndoResponder`). A shake goes to it. The three-finger swipe is a gesture
in a window UIKit keeps for text effects, which a scene doesn't have at first. In iOS 27.3's simulator, with
nobody ever first responder, the first three-finger touch came to the app as an action whose handler made that
window (`_UIProductivityGestureAction`, in a debugger), so the first swipe undid nothing and the second did. A
view that becomes first responder has UIKit make it ahead, and then the first swipe undoes. On an iPad the view
gives the place back at once, and a first swipe there has still now and then undone nothing, which isn't explained.
No page of Apple's says any of this, and it hasn't been seen on a device.

### The list of actions

A request in words needs the on-device model, which some devices don't have and which reads some languages better
than others. So the same list of actions is there to choose from (`AskActionsSheet`), and each has a form for what
it needs (`AskActionForm`). [ACTIONS.md](ACTIONS.md#the-list-to-choose-from) is for the host.

**The card is the one there is.** A form ends in `AskActionList.proposal(for:)`, as an order does, and its card is
put on the thread as a turn's whole answer (`AskEngine.offer(_:about:for:)`), with the card's title for the question
and no tier. So confirming it, undoing it, saving it with the chat and opening it again are the proposal's
([Proposals](#proposals)), and the next question's session is told of it as of any card. It takes its place in the
thread as a question does: it stops a turn in flight, and a card still waiting is retired by it.

**The app is asked again at every step**, since a form can stay open while what it is about changes under it. The
values are checked as they change, each by itself (`AskActionList.refusal(knowing:)`), so what is refused is said
under the control it is about. Going on lists the things again, so one deleted meanwhile is named rather than put on
a card, and then the action's own check has the last word. A form gone back from or closed midway puts nothing on the
thread, though the app was still answering, and a second tap on Continue does nothing.

**The sheet's content decides nothing.** SwiftUI can build it again while the sheet is up, as it does on iPad when a
form typed in with the keyboard minimized is gone on with, and `@State` in it starts over. So where the reader is and
the form they fill in are held by what presents the sheet (`AskActionsVisit`, in `AskActionsPresentation`), which
closes it by its binding once the card is there. Nobody has left until the sheet is closed, the screen under it goes
or they go back from the form: the content's `onDisappear` isn't the reader's.

**The sheet waits for what is coming up** (`AskPresentation`), as do the list of chats and AskUI's alerts and
dialogs. UIKit refuses to present over a view controller that is still presenting another, such as a popover of the
host's, and SwiftUI neither asks again nor turns the binding back, so setting it true once more changes nothing. So
AskUI turns it true once nothing is on its way in or out over the screen. Put up anything the reader asks for with
`askSheet(_:onDismiss:content:)`, or with the system's own modifier on `isPresented` and `askTakesItsTurn(_:)`.

**A form opens on what is there now** (`AskAction.startingFrom(_:)`, or a setting's `get`), and a value the reader
has chosen is never replaced by one read later. What is there can depend on two choices, a thing and which of its
fields. When either changes, Continue waits until it has been read again, so nothing read for the last goes on the
next one's card. What a text can be chosen from (`AskAction.offering(_:from:)`) is read with it, and a choice the
next thing hasn't got is let go of.

**An empty form is no order to clear.** What would change nothing can't be gone on with, a field left blank where
nothing was included, and an app that couldn't read what is there says nothing is. Where something is there that the
form can't show, such as a text longer than the action takes, the reader has to say what becomes of it. A field they
cleared is cleared for the thing they were on: choosing another lets go of that, and keeps what they wrote. Where the
app doesn't say what is there now, none of this is known, and an empty field is a value left out.

**A suggestion is a choice as it stands** (`AskAction.suggesting(_:)`), since it isn't what is in force. It is asked
for only where nothing is. A number to step to opens on none for the opposite reason: its lowest is a real rating or
price, and nobody chose it.

**The way in isn't the composer's.** A button in the question box would take width from the question and move with
the keyboard. The bar's button is in one place on the first screen and in a running chat, and the menu bar has it
too. The first screen adds a chip after the starters, the last since the rest are questions, on the screen that says
no model can serve as well. An answer that says something can't be done in the chat has the chip under it
(`AskAnswer.leadsToActions`), in place of a sentence telling the reader where to look, and what the model is told
doesn't change.

### An order

A chat can offer everything in an app's list of actions (`AskDomain.chatActions`), with no tool written for it.
Each request the model would get is read first: a question goes to the session as it always did, and an order
becomes a card, which the reader still confirms. [ACTIONS.md](ACTIONS.md#from-a-chat) is for the host.

**What kind of request it is comes first** (`AskKindForm`): a guided generation with no tools, on a fresh session on
the device whatever tier answers, through the generation gate like any other. It has one field to fill in, and nothing
of the app's actions in its prompt.

- **It is one of three kinds**: they want something done; they ask how it is done, or whether it can be; they ask
  anything else. A question of either kind is the session's from there, and a kind that isn't one of these is a question.
- **An app can add two**: they want it to go and look (`AskChatActions.goesAndLooks`), and they report something for it
  to write down (`AskChatActions.writesDown`). Neither is there unless the app says that one of its actions does that,
  since each is near to a question: "see if my copy is back" and "my copy is back" to "is my copy back?". The demo's
  library says the second, since much of it writes down what readers report.
- **It is a form of its own, and not the pick's first field**, which it was. Beside a list of everything the app can do,
  a request is taken for one of them, and every other question on how something is done was an order to do it. Apple's
  "Prompting an on-device foundation model" has it the same way: "break up the steps across multiple
  `LanguageModelSession` instances to focus on one part at a time with a new context window". It spares a question the
  reading of that list too, which was most of what it waited for.
- **Those two are told twice.** Each is an order only where the next form has it for one too: the pick, or the second
  reading where the pick failed. That form then has `kind` as its first field, question or order.
- **A question right after a card is told again without the card.** The form sees the card, so that "it" is something,
  and beside it "I want to write a review of it" was told for a question about the card's thing in each language
  measured. Without it that is an order, and of 36 questions after a card each was still one. So where the two differ
  the pick tells it once more, as it does those two. Only a question after a card about one of the app's things waits
  for it, and as long again as for the first: 1.1 s each at the median, on a device busy with other work. One on how
  something is done doesn't.
- **It fails to the session.** With the kind not told, nothing says that it is an order, so nothing more is read.
- **It isn't run where the app has just asked something.** "The first one?" can be an answer, a question or an order,
  and only the pick knows what was asked. `kind` is then its first field, as it is for those two. A question is one
  whatever action would follow it, since a card nobody asked for is worse than an answer, and the generation is stopped
  there (`AskSession.fill`).

**The pick then says which order** (`AskPicker`), in a generation like that one. It fills in three fields, in this
order: `action`, one id of a closed list; `thing`, what it is about in the reader's words; and `second`, another id
where they asked for two things. The list is the actions' ids with their guides, what the app says readers ask for and
none of them does (`AskUncoveredAction`), "none", "undo", "undo_all" and, where the app has just asked something,
"answer".

- **An action's line ends with its title**, in brackets after the English guide. That is the one place the model sees
  the words a reader of another language asks for it in.
- **A name can stand for several actions** (`AskAction.known(as:)`), where their ids differ only in the kind of thing
  or in a length: "mute a service" and "mute a part of one". The list then has one line for the name, with each
  action's guide and title in it, and which action is meant is code's to tell, below.
- **It sees what the thread was on**, for "mute it" and "the other one too": the last card's title, the titles the
  last answer was about, and what the app asked, each fenced as data (house rule 3), with the request after them. A
  second reading can go without the first two ([below](#two-readings-of-an-order)).
- **Its output is capped** at 120 tokens. Without a cap one ran on until it had filled the window.
- **It is never the turn's failure.** One that throws, is refused by the guardrails, hits its cap or takes over 6 s
  leaves the request to the session, and the log has the error's tag (`AskPickReport`, `AskLogSink.pick(_:)`). With a
  long list the [second reading](#two-readings-of-an-order) has its turn first, unless the time was up.
- **Neither is run** for a starter, which the app wrote and knows for a question, "Another pick", a photo, a one-shot
  turn or an answer the app gives without a model.
- **Nor for a reader whose language the app leaves out** (`AskChatActions.readsOrders`), since how well it
  reads differs by language and by the app's own actions. The language is the locale's that its instructions open with,
  and never the request's: the engine looks at what language a question is in nowhere else. The turn is then the one a
  domain with no actions has, but for a line in the log (`AskPickReport.Skip.language`), and for a request that is
  [a title](#an-order-by-its-title) where the chat reads those. "Undo that" in words goes with
  them, since they are what tells it from a question. The list to choose from is there all the same.
- **Its schema stays in the prompt**, though it repeats both lists of ids. With its fields told in the instructions
  and the schema left out (`includeSchemaInPrompt`), a pick came a twentieth of a second sooner and chose worse: 33 of
  47 requests right in German against 43, 40 against 44 in English.
- **No session is made ready for it.** One prewarmed ahead was slower to its first field than a new one, 0.98 s
  against 0.75 s. So it was again on a Mac busy with other work, for the kind's form, the list's and the next one's: a
  session prewarmed a second and a half ahead took 0.4 to 1.7 s longer than a new one, also where its instructions did
  come from the cache (`cachedTokenCount`). A new session has nothing there, though one before it had the same words.

**An order for one of many actions is read twice**, and where the readings differ the reader chooses
([below](#two-readings-of-an-order)).

**An order is checked beside what the app can't do** (`AskPickCheck`). A closed list draws a request to what is
nearest in it: "put the drill up for sale" to an action that notes where something was bought. So an order for one of
the app's actions is read once more, on the same prompt, with a list of that action and the ids of `uncovered` and
nothing else, and one id to fill in. What it says is the order: the action, or something that can't be done, which
the answer then says. A question, an undo and an answer to what the app asked aren't checked, and nor is anything in
an app that names nothing it can't do. A check that throws, is refused or takes over 6 s says nothing against the
order, which stands: the reader still confirms its card.

**What the chat answers itself goes to it** (`AskUncoveredAction.answeredInChat(_:guide:)`). "Show me everything by Le
Guin" is an order by its form, so the kind tells it for one, and the pick, which has to choose from the list, takes it
for what is nearest: a card to sort the library, a choice, or nothing the app can do. An app names it beside what it
can't do, and no form has a word more than one for that. A pick that says so is enough: the request is the session's
from there, as a question is. Where the pick has an action and the second reading or the check says so, or two readings
have two and the third says so, **what was named decides** (`AskOrderDesk.Candidate.isMeant(by:)`): an action it speaks
for is offered to say yes or no to, a no is answered by the session, and with none it is the session's at once. The check
can't tell the two: it has the action and the chat to choose from, and chose the action for nearly all of both. What code
knows of the action and of the name can:

- **It changes a thing that goes by the name**: "write a review of The Dispossessed". Not one that an app's wide lookup
  came back with, for "anything by Austen".
- **It opens a thing by a title of more than one word.** A title of one word is as often a kind of thing, "my records",
  and what the answer shows of those opens from its tiles. Which of its actions opens an item, and which a kind or a
  collection of them, is the app's to say (`AskAction.openingOneItem()`). Such a one counts where the name finds one item
  and that goes by it, in its title alone: a word of it, or how it sounds in another script. Not by who made it or
  what it looks like: by those, "everything by Le Guin" would be a question back wherever there is one book of hers. Of 30
  orders in English, German and Japanese to open one of the demo's things, 13 had a reading for the page and one for the
  chat. All 13 are offered, 5 of them by this alone, and none of 51 questions is.
- **It needs no thing, and what was named is in its own title**: "lay the library out as a list" for "Show the Library".
  It has nothing to be found, so the lookup used to let all of these by: "list the chisels I own" offered to open a page.
- **Never one that is asked about first**, as what deletes is, nor one that can't be done now.

**What it costs a question** is its own time, and on a follow-up some of the thread's cache too. The device keeps few
prefixes read, and a generation on another session, however short, had the kept session's next request read its
transcript again: its first token came 0.6 to 0.8 s later than without. So the first word came 0.65 s later on a first
question and 1.2 s later on a follow-up, and about 2 s later on both on a device busy with other work. That was with
the kind in the pick's form, which took a question twice as long as the form of its own does. A card takes that form
more, and the check where there is one.

**With no on-device model there is no pick**, though Private Cloud Compute can answer: a network round trip ahead
of every question would cost more than it gives, in time and in the reader's quota. The request goes to the session
with the domain's tools, so a domain whose tools only read offers nothing there, and says so in its own words.

**Code takes an order to its card** (`AskOrderDesk`), and never guesses:

1. **Which action, where several have the name** (`AskOrderDesk.tell`). First by the thing: each action's own lookup is
   handed the name, and the ones that find something by it stay, those whose title fits the name best where more
   than one does ("GitHub Actions" is the part's before it is GitHub's). Then by time: a length or hours that
   `AskTimeWords` reads in what they said, outside the thing's name, leave the actions that take one, and with none
   said those that can do without. More than one left is asked, with the things or the actions to choose between, and
   what they answer is read with the request. No word is read for what was asked (house rule 7): the model chose the
   name, and code reads what goes with it. Two actions that none of this can tell apart are a mistake of the list's
   (`AskActionList.mistakes`).

   An app can keep one of them for when nothing is named (`known(as:whenNothingIsNamed:)`). The pick seldom leaves the
   thing empty: it writes "all services" for "stop watching everything", as it writes "Ulysses" for a service nobody
   has. So where nothing is found, one more generation chooses among these actions alone, each with its guide. What it
   says is one of them only where that is the app's one for nothing named. Else the name is said not to be found.
   Where [two readings](#two-readings-of-an-order) differ it is asked before the choices are made up, or the action for
   a single thing would take the place of the one that was meant.
2. **The thing.** The need's own lookup is handed what the reader called it and all they said
   (`AskNeed.found(by:)`). One found goes on the card. Several are the reader's to choose between, less those the
   action would refuse. With none, the chat says it couldn't find it, and says so only of a name the reader wrote:
   for one the model came up with, it asks which they mean.
3. **The values.** One more generation (`AskValueForm`) fills in what the action still needs, on a form with that
   action's needs alone and every field optional, so the model has no other field to fill by mistake. A day, a
   time, hours or a length comes back as the reader's words, and `AskTimeWords` reads them. A day can come back with
   less of it than they wrote, "May 12" of "I bought it on May 12 2024", so it is looked for in the request too, and the
   date it is part of there is the one. The days are compared and not the words: in "the 2019 pressing, bought May 12"
   the year is no part of a date, and a date on another day says nothing of this one. A number the reader didn't write
   is one the model made up, and is asked for.

   No form is run where a day, a time, hours or a length is all that is left to know, and code reads one in the request,
   outside the thing's name, that can only be one: "leave Rumours out for two weeks". The form would copy those words
   for code to read. One that reads two ways, or an order that is the first of several, has its form.

   A text is held to what they said of it, and not only to their words. One with the thing's own name in it is the
   sentence and not the value, "Chloé has Dune right now" for who has Dune, unless the name was said twice ("call Dune
   Dune Messiah"). So is the whole request, for a text of one line. A note can have either. A line that names a kind of
   thing (`AskNeed.line(_:naming:upTo:)`) is asked for as the thing's own name is, "The person (borrower), as they named
   it", and came back as the sentence far less often.

   One of a list is written as readily where none was said. Where the request doesn't have its title, one short form more,
   of that list and "none", has to have it too. All of a list at once is what a form writes of none. One that can be left
   out is then off the card, and one the action needs is asked for. In 96 orders in English, German and Japanese, each of
   33 that named none had a card with a guess before, and 24 are asked which now. Of 43 that said it in other words than
   its title and had the right card, 4 are asked too, as are 5 that had a wrong one.
4. **A value is taken away only where they asked for that** (`AskNeed.optional(_:clearsWhenLeftOut:)`). To an app that
   says so, a card without the value takes it away, and a request that doesn't say it isn't one for that. So where none
   was read, a short form tells whether they want it changed or gone (`AskOrderDesk.keepOrLeaveOut`). Gone, it is left
   out of the card. Changed, it is asked for, or where they said something else of the thing, another value to take away
   included, it stays what it is now. Where nothing is there now and something else was said, no form is run. One that
   fails takes nothing away.
5. **What is missing or can't be told is asked**, with the choices under the question where there are a few. What
   was asked is kept in memory for the next request, which can answer it, [most often with no
   model](#an-answer-to-a-question), or be about something else. Only the actions
   a request was offered as are kept with the answer, so a chat opened again can still be told which.
6. **The action's check** runs as soon as it can say no (`AskActionList.refusal(knowing:)`), and its line is the answer.
7. **Which way a switch is turned is read twice.** The form with the values writes "on" or "off" as readily where it
   guessed, and a card for the wrong way looks like one for the right one. So an action with one switch has one short
   generation more, which reads nothing but the way, beside what the app says the setting does
   (`AskOrderDesk.isReadAsTheOther`). Where the two differ, the chat asks "On or off?" with both to tap. One that
   fails says nothing against the first, and what the reader answers is taken as they said it. Of 60 orders in English,
   German and Japanese for the demo's daily pick and seven switches made up beside it, few of which say "on" or "off",
   the form had 7 the wrong way. Four of those were asked about, and one it had right, for 0.4 s more each.
8. **A switch that is so already has no card** (`AskOrderDesk.already`): the answer says that it is on, or off, which
   also tells a reader who was misread. The way it is now never decides what a card says.
9. **The card** is the one the action makes anywhere else, and the turn's whole answer
   ([Proposals](#proposals)). Asked for two changes, it says that it is for the first, or the next one comes after it
   ([below](#several-changes-in-one-request)).

**What the chat can't do, it says**, with a few of the things it can. The nearest action is never offered.

**"Undo that" and "undo everything" are a card too** (`AskProposal.undoes`). It names the last change still standing,
or each of this chat's, by the titles of their own cards. The store hands the engine what can be undone with each
request (`undoableTurns`), since a card's undo is kept with the thread and the engine never sees one. A yes to the
card is a yes to an undo of each (`AskConversationStore.undoChanges(_:undoManager:)`): one after another with the
newest first, each saved before the app is asked, and each saying on its own card what came of it. The domain never
sees this card. It is a card and no undo at once, because the words can be misheard and the reader may not have in mind
which change was the last.

**The kept session hears none of it.** An order's turn goes into the record as a card a tool put up does, the
session is let go of, and the next question's is seeded with what was offered and what became of it.

**What it was measured to do**, on the on-device model and the demo's 18 actions: 186 requests in English, German and
Japanese, once each. The first column is from when the pick told the kind with its first field.

| | In the pick's form | A form of its own | And `writesDown` |
| --- | --- | --- | --- |
| An order, of 87: the right card | 56 | 57 | 60 |
| The right one to choose, or asked for what was left out | 28 | 20 | 22 |
| Taken for a question | 3 | 9 | 5 |
| A card for another action | 0 | 1 | 0 |
| A question on how something is done, of 30: left to the session | 15 | 22 | 23 |
| Any other question, of 48: left to the session | 47 | 47 | 47 |
| Something the app can't do, of 21: said so | 18 | 21 | 21 |

Six of the nine orders in the second column tell the library something to write down, "Go is back with me" and "I got
Abbey Road on 3 May 2025", which is what `writesDown` is for. What is still taken for a question is "I want to write a
review" in German and in Japanese, and two remarks in English. "Can I sort my library?" is still an order
to sort it in English and in Japanese. At the median, in English and German, a question waited 0.9 s with the kind in
the pick's form and 0.5 s with a form of its own, and a card was up in 2.2 s and 2.5 s.

The check took what the app can't do and was read as an order from 2 of 18 to none, and no order was lost to it. It was
refused by the guardrails for one action in every language, and those orders stood. "Undo everything" is often read as
"undo that" in German and in Japanese, which names one change on the card where they meant all. No other language has
been measured.

What the chat answers itself was measured with 20 requests said like orders, "Count my books" and "Show me everything by
Miles Davis", and 20 orders, in each of those languages, once each, without a name for it and with one:

| | Without | With |
| --- | --- | --- |
| For the chat, of 60: left to the session | 28 | 56 |
| A card, a choice, or something asked back | 21 | 3 |
| Told that it can't be done | 11 | 1 |
| An order, of 60: the right card, the right one to choose, or asked for the rest | 57 | 56 |
| Left to the session | 3 | 3 |
| A card for another action | 0 | 1 |

The second reading had three of the 60 orders for the chat, two of them "write a review of The Dispossessed", which the
book they name keeps as one to say yes to.

**Whether the app's lookup decides a tie or what was named does** was measured with 208 requests the rule wasn't written
from, in English, German, Japanese and French, once each, on the demo's list and a few actions more. An action that
needs no thing always passes the lookup, and that was nearly all of the difference:

| | The lookup | What was named |
| --- | --- | --- |
| For the chat and said like an order, of 48: left to the session | 24 | 35 |
| A choice with an action in it | 15 | 4 |
| A card, or told that it can't be done | 9 | 9 |
| An order, of 64: a card, or a choice | 56 | 56 |
| A remark or a question, of 80: left to the session | 62 | 62 |

On the 128 orders the rule was written from it cost three: "open my records" in English, and "sort everything by kind",
which the title "Show the Library" has no word of, in German and in Japanese.

A report that no reading has an action for is still told that it can't be done, with `writesDown` too. To leave it to the
session was tried, and the only one of the 208 it changed was an order, "Nora has the Smoothing Plane now" in German.

**What is taken for a value** was measured on forms for an action already chosen, in the same four languages. First 48
reports of who has a thing, where it is kept or where it was bought:

| | Any text | Not the sentence | And the kind named |
| --- | --- | --- | --- |
| The right name | 19 | 19 | 31 |
| Asked for | 12 | 28 | 15 |
| A wrong one on the card | 17 | 1 | 2 |

Then 84 about values that can be left out, as `.optional(_:)` and with `clearsWhenLeftOut`:

| | `.optional(_:)` | `clearsWhenLeftOut` |
| --- | --- | --- |
| To be changed, with no value said, of 20: asked for, and not a card that clears it | 0 | 17 |
| To be taken away, of 20: the card that does | 14 | 20 |
| The value said, of 16: on the card | 16 | 12 |

The four lost in the last row are asked for, since the form had the whole sentence. One of a list that was never said was
left out for 7 of 12 with the second form and for none without it, and one that was said stayed for all 16. That form
took 1.1 s at the median of 26, from 0.6 s to 4.3 s, on a Mac short of memory.

#### Two readings of an order

A list of many actions is misread more often than a short one, and the pick can't say when it guessed: it writes an id
as readily either way. So where the words can be for 16 actions or more, in two sections or more
(`AskChatActions.fewestToReadTwice`), an order is read a second time, another way (`AskPartPicker`). A question isn't:
it was told ahead of the first, so it costs what it does with a short list.

- **The second reading goes by the app's sections.** One short form chooses the part of the app
  (`AskActionSection`, by its `guide` or by the names of what is in it), and the next one of that part's few actions,
  with what the app can't do and the undos beside them. A second reading on the first's own form would repeat its
  mistakes. Actions in no section, or all in one, are read once.
- **Where both come to one action, it is the order**, and goes on as any does. The reading that knows more of what it
  is about, the thing one names and the other leaves out, is the one taken. Two that found different things don't agree.
- **Where they don't, the answer asks which was meant** (`AskOrderDesk.weigh`), with up to three actions to choose from,
  and a last one that it is none of these: the first reading's, the second's, and what the order is for if it is for
  neither, which one more form chooses from the actions that are left. Two that are about one thing of the app's have
  the order half right, and are enough: that form isn't run for them. Code compares what the model wrote and never the
  reader's words (house rule 7).
- **What is no choice isn't offered** (`AskOrderDesk.few(of:)`), and one that is left of two readings is the card:
  - Two actions of one title, for one thing, are one row, and the first of them that can be done is the one it is for.
    Two of one title for no thing are still two, each with its section.
  - An action that has no use for the thing it was read with, where the other is about that: a jacket, with the action
    that sets the quiet hours.
  - An action that refuses the thing now, where the other doesn't. That tells a thing from its opposite, the star from
    taking it off, but for a reader who wants what is so already: "take the star off" something with none. The one
    that can be done is then the opposite of what they said. So it is the card only where one more form, of the two
    alone, has the order for it. Where it doesn't, the answer says why the other can't be done and asks about this one.
  - Where all of it is refused there is nothing to choose, and the answer is why, in the action's own words. Of two
    actions the same form says which, and without it the first reading's is the one.
- **Each says what its card would**: the thing found for it, and a day, a time or a length where code reads one in the
  request. They are in the button's own words where those say every value, and after the title where they don't. The
  order keeps them, so the card has what its row said and no form is run for them.
- **The second has no card beside it where the order names nothing** (`AskOrderDesk.namesNothing(_:for:in:)`). The card
  is there for "mute it too". It also draws "no more suggestions" to its own thing, and to an action that takes one, and
  two readings beside it can be drawn alike. Where the one without it comes to the same action, the order is about the
  card's thing, as "and four stars" is. Where it doesn't, the reader chooses. It takes no form more.
- **The first reading is the one a short list has**, word for word.
- **Choosing one does nothing yet.** It is an order from there: a card, or a form for what it still needs
  (`AskAnswer.form`), with what they said filled in. A choice typed and not tapped is told by one short generation.
- **None of these goes to the session**, with the request as it was written, as if it had never been read for an order.
  AskUI asks the request once more, which the engine takes for that (`AskOrderQuestion.declined(by:)`), so Try Again and
  Ask Again have it to ask. The exchange that offered the actions leaves the record, and the same request isn't read
  again until something else is asked.
- **What the app can't do gets neither a card nor a choice.** The first reading can say so, and then there is no
  second. Where the second does, or fails, the check below has the last word.
- **One reading alone isn't sure.** A second that throws, is refused or takes longer than one form may (6 s for both of
  its steps) leaves the first's to say yes or no to, with no wait for another. And where the first has an order for
  nothing in the list, or couldn't be made, what the second has it for is offered the same way. The guardrails check the
  whole prompt (Apple's "Improving the safety of generative model output"), so they can refuse the long list and let the
  short ones by. It goes without the last card, which it would be drawn to with no first reading to hold against it.
- **A name that nothing has can be a sign of a misread order.** So where both come to one action and the app finds
  nothing by the name in the request, one more form says what it is for if not for that, without the last card too. That
  is offered, and then the same action with its thing left open. Where it says nothing better, the answer is that
  nothing is called that.
- **They run one after the other**, as every generation does ([the generation gate](#the-deadline-and-the-generation-gate)).
  All of an order's time is the model's: its forms follow each other within 0.02 s, and the app's lookups and checks
  take less. Asked for at once, the first reading and the first step of the second took 2.1 s in place of 2.9 on a
  busy Mac. The gate is there for what overlapping can do inside the framework, and that isn't worth those 0.8 s. A
  session made ready for the second while the first ran made the order no sooner.

On the demo's 18 actions, 12 of them, and 48 with some made up, orders in English and German, once each:

| Actions | Orders | One reading: right card | Another action's | Two: right card | Right one to choose | Another action's |
| --- | --- | --- | --- | --- | --- | --- |
| 12 | 24 | 21 | 2 | 19 | 4 | 0 |
| 18 | 36 | 29 | 3 | 23 | 9 | 0 |
| 48 | 36 | 25 | 4 | 12 | 17 | 0 |

No choice was without the right action, and four requests for what the demo can't do and six questions got neither a
card nor a choice. At the median an order took 2.5 s in place of 1.6, and a question no longer. Under 16 actions one
reading does: at 12, two wrong cards fewer, which the reader would have said no to, cost two right ones a tap and every
order that second. Nearly all that was missed was taken for a question, which two readings can't mend, or for nothing
the app does, where the second's is now offered. Told the parts by names alone, and not by a guide, they agreed on 20
orders of the 36 and not 23. This was with the kind in the pick's form.

What is no choice, and the values that take no form, were measured on 184 orders, once each, with the same words to
the model before and after: 84 for the demo's 18 actions in English, German and Japanese, and 100 in the same for a
list of about 60 with some made up, half of them for one of two opposites.

| | Before | After |
| --- | --- | --- |
| The right card | 114 | 119 |
| The right one to choose | 40 | 31 |
| Another action's card | 3 | 3 |

The other four are told why it can't be done, which is so: "take the star off Rumours", which has none. With how
things are now alone to go by, and no form of the two, that was a card to give it one. 30 questions got no card and no
choice, before or after. A third reading alone had the right action in one order, and there the two weren't about one
thing. 20 orders ran a form less, four for five, and took the model 7.0 s in place of 8.4 at the median, on a Mac
where another job had it all the while. One ran a form more, and the rest took what they did. Most choices that are
left are two actions that both make sense of the words: "Housekeeping was a present from my sister, write that down"
is a note or a detail.

After a card, on the demo's 18 actions, 30 orders that name nothing and 30 that point back to the card, ten of each in
English, German and Japanese, once each. One that names nothing was read as a question both ways:

| The card is beside | Names nothing: the card's thing not in it | In a row to choose | On the card or form | Points back: right card | Right one to choose |
| --- | --- | --- | --- | --- | --- |
| Both readings | 10 | 8 | 11 | 25 | 5 |
| The first alone | 15 | 4 | 10 | 26 | 4 |
| And what kind it is told first | 13 | 4 | 9 | 22 | 5 |
| And a question told again without it | 14 | 2 | 13 | 29 | 0 |

Told first, the kind had four of the first 30 for a question and three of the others, five of the seven "I want to
write a review" or that of it, in every language. Told again without the card, one of the 60 is a question: a note to
"ask the shop about the price". "I want to write a review", which names no book, is now a card for the card's. Of those
that point back, one was asked what the note should say. What is left on the card is nearly all orders for an action that
takes a thing ("Mark a book as lent"): both readings have the action right, and the first has the card's thing for it.
A short form that asks whether the order points back was tried in a dozen wordings. Each missed most of those or took
"I want to write a review of it" for one, so there is none.

#### An order by its title

"Pack Dune" is, to the word, what the card for it says. Where a chat turns it on (`AskChatActions.readsTitles`), a request
is held against the app's own titles before any tier is asked (`AskTitleReader`), and one that is a title is its card,
with no generation at all. [ACTIONS.md](ACTIONS.md#a-request-that-is-a-cards-title) has what is matched.

**It keeps house rule 7.** That rule is against a list of words, in English or in any number of languages, that decides
what a reader meant. Here there is none. The words are the host's own titles, looked up in the language the app runs in
and made with the thing, the value or the choice in them, so what is matched is in every language the app ships, and is
right wherever its card is. Nor is a part of a request ever weighed: it is the whole title or it is nothing, and then the
model reads all of it. AskKit adds no word of its own here, not even the "for" of "for 2 weeks", which counts only where
the app's own button or title has it there.

- **A wrong card is worse than a slow one**, so whatever is in doubt is the model's: two things or two actions that fit, a
  name that is part of a longer one the request has, a question mark at the end, a value that reads two ways, and one
  that an action can do without, unless it is a length.
- **Titles are made, and not taken apart** (`AskPlainTitle`). Each action's `summary` is asked for with each value that
  code can name, up to 64 for an action, and compared with the request, both folded alike: NFKC, case, accents, quotes,
  digits, the zeros before a number (`AskPlainNumbers`) and the last full stop. An accent stays in the scripts written without spaces, where it is another
  letter.
- **A value is where the host's text has a place for it** (`AskAction.titled(_:)` with two, and `titled(on:off:)` for a
  switch). Only the host's catalog says where a length goes: after the name, before the verb, with a "für" or a "na", or
  joined to a letter of its own as in Hebrew and Arabic. So the text is made with a mark in place of the value, the
  request has to be the same on both sides of it, and the reader of values gets what is between. That has to be the value
  to the last letter (`frame(of:for:in:isTyped:)`), with no "about", "not" or "every" beside it, and the only one of its
  kind that the action needs, so that it can't be another's. A choice is no such value: the text is made with each, so one
  that says nothing for the mark is a title for the choices it has words for.
- **The thing is the host's lookup's** (`AskNeed.found(by:)`), which gets the whole request, as it gets a message a model
  chose. The card's own title, or that of `titled(_:)`, has to hold the thing's title. Each kind of thing is looked for
  once, and for a second time only where nothing was found and an action with a `titled(_:)` that fits has a lookup of
  its own.
- **An action can have a few titles of a kind**, each call adding one, and no two actions about one kind of thing may have
  one in common: both would fit, so neither would get it. `AskActionList.mistakes` says so, as the app runs and in its tests,
  in the language it runs in.
- **It can't hold up a question.** The lookups are let go of after one second (`AskTitleReader.limit`), and a request
  with a question mark at its end runs none. The second is for a lookup that hangs, and a busy device can take one over
  what is soon done: so where a title has been found by then, or no lookup is under way, it has up to three
  (`AskTitleProgress`, `longestLimit`).
- **A long list of things is made ready once** (`AskTitleList`, which every match by title goes through). Comparing a
  request with each of a few thousand titles by the rules for a title is most of what a plain request waits for. So the
  list keeps the letters of each, and leaves to the rules only the titles whose letters are all in the request, one after
  another. It is told by its titles, since a lookup is a closure that hands over all of them each time, and a list with
  any other title is made anew. It holds no language: the letters are the same in each, and the rules for the reader's
  are read as they match.
- **What the host asks by itself has its answers in a new chat** (`AskConversationStore.followUps`). A chip a model wrote
  waits for a conversation, which "those" needs. Under an answer with no tier, in a chat that reads titles, each can be
  the title of a card, and nothing has to come before it.
- **From there it is any order**: `AskOrderDesk` checks it, refuses it, or asks for what is missing. What is asked for is
  asked only where the answer will be read.
- **It comes before the host's own answer** (`deterministicAnswer(for:)`). After it, a host that answers every question on a
  device with no model would have to tell a title first, to leave it alone. A title that leaves something to ask waits
  until after that answer, which can be the host's own way to ask.
- **It runs for a reader `readsOrders` leaves out, and with no on-device model.** Both are about how well a model reads,
  and here none reads. So a chat that only has its list still gives a card to whoever types one of its rows out.
- **For a reader `readsOrders` leaves out, a title is asked about only where code can read every answer**
  (`AskOrderStep.isAnsweredByCode`), and then before any tier is chosen. The chat's own model, given the title instead,
  would make a length up. One that needs a text by the end is the session's from the start, and so is one with a value
  that can be taken away, since code knows no "none". Where orders are read the question waits for the on-device model,
  which has any answer code can't read.
- **The log says so** (`AskPickReport.isByTitle`), since such an order says nothing of how well the model reads.

#### An answer to a question

"For how long?" is answered with "2 hours", and code reads that as well as a model does, sooner, and where no model can be
reached. So the next request after a question for a value goes to `AskAnswerReader` first, ahead of the titles and of the
host's own answer, and one that is such a value, whole, fills it (`AskOrderTaker.readAnswer()`). The order then goes on as
ever: to its card, its refusal or the next question.

**It keeps house rule 7.** What is wanted was told already, by the order that is being asked about, and code only chooses
among the values that one need can have. The words it knows are those a value comes with and never a request: the "for" of
"for 2 hours", the "on" of "on Saturday", and yes, no, on and off for a switch (`AskAnswerWords`, a table for each
language, beside the calendar's words in `AskTimeLanguages`).

- **All of the answer is the value, or none of it is read.** A length, a number, a day, a time or hours may have no other
  word with it than those few, no "about", no "or" and no "in 2 hours", and no question mark. It has to be one the need
  takes. A choice is told by its whole title, one there was no room for under the question included, and a thing by its
  whole title where exactly one has it.
- **A text is a model's to read**, since any words at all can be one, a new request among them.
- **What was asked comes first.** A choice with the title of another action is the choice while it is asked for, and the
  action at any other time. Anything else the reader says goes on to the titles, and then to the model.
- **The lookup for a thing is let go of after a second**, as one for a title is.

**A wrong value can't come after a question.** An answer that code can't read is the on-device form's to read, and where
that can't be had, the chat's own model gets it with the tools that can offer a card. A card of its for the action that
was asked about has to say what the answer does (`AskAnswerReader.allows(_:)`): the value asked for has to be said in it,
and what was known stays unless the answer names another. If not, the card is dropped, and the question is asked again, in
place of any prose the turn had drawn (`.restarted`, house rule 5). A card for another action is a new request's.

**And none is lost.** Where no tier can serve, or the one that answered can't be reached, the turn asks the question
again instead of failing, and it can then be answered with a value code reads. A refusal is still a refusal.

#### Several changes in one request

"Put Dune on hold and lend Emma" is two titles. Where a chat turns it on (`AskChatActions.readsSeveral`), the chat takes up
to three, one card after another ([ACTIONS.md](ACTIONS.md#several-changes-in-one-request)).

**All of it has to be titles** (`AskJoinedTitles`), as the section above has them, and no model is asked. A request taken
apart wrong would offer what nobody asked for, and one left whole is only read as it always was, so here as there a doubt
is the model's: one part that isn't a title, a question mark, the same order twice, or two ways to take it apart. It is
tried as one title first, so nothing that is a card by itself is ever two.

- **What joins them is Foundation's to say** (`ListFormatStyle`, `.and`), in each of its widths and in the language the chat
  runs in, **and a comma of any script**: Foundation sets "、" in Chinese and Japanese and none in Arabic and Thai, where
  people type "，", "،" and "," between two sentences. One between two digits is the number's, as in "1,5". It is asked with each word of the request as the next in a list, since in Spanish "y" is "e" before some names,
  and in Hebrew "and" is written onto a Hebrew word and has a hyphen before any other. A comma and the word may stand
  together in every language, since two sentences can have both. What is only a space there, as between the first two of
  three in Thai, joins nothing.
- **Japanese and Korean have a particle for it that Foundation's list has not**: と, and 와, 과 or 하고. Each is part of
  other words, and と after a verb is "if", so one joins only where it stands right after a name of the app's with two
  characters or more, and what comes next is a name in the same title or a whole title. In Korean 와 has to follow a vowel
  and 과 a consonant: 바나나과 is the banana family. 이랑 and や are the model's.
- **A joining word or a comma inside a name of the app's joins nothing**: "Lend War and Peace" is for one book, and "Lend
  War and Peace and Dune" for two. A request with a comma in Chinese or Japanese, or with a full-width one, is looked
  through with each kind, since a lookup tells one from the other and a name can have either. Arabic and Hebrew write "and" onto the next word, where a lookup that reads words doesn't
  see the name, so there the lookups read the request once more with it set apart.
- **Each part is a whole title, or a title with a few names in its place.** For those, each name is put in the place of all
  of them, and each has to come to the same action with the same values: in "Put Dune and Emma on hold for two weeks" the
  two weeks are for both. An action that takes several things has them on one card, and is no second change.
- **It is a part of looking for a title**, under the same limits, and a request with many commas isn't looked at.
- **Where no order is read, none may ask for what code can't read** (`AskOrderDesk.needsNoModel`), now or once the one
  before it is done, as "lend Emma" does after "Emma is back". All of the request is then the session's, and not a part of
  it.

The form that tells an order, the pick and the forms for values are the same to the letter with it on
(`AskSeveralChangesTests`).

**Each change is a turn of its own**, under the reader's words for it (`AskOrigin.furtherChange`), because a turn is what
has one card, one undo and one place on the thread. The first is the turn that was asked. The engine reads the first
change alone and says what comes after it (`AskTurnEvent.furtherChanges(_:)`). It keeps none of that, but beside a
question of its own that waits for an answer. The thread's last turn has it (`AskConversationStore`), and is saved with
it. Once that turn is over the store asks for the next (`AskEngine.ask(change:before:scope:undoable:)`), which is read as
any request is, its title first: what it names may be lent by then, or gone.

- **A turn is over** once its card has an answer, when it had none to give, or when it failed or was refused. A card that
  opens the app's sheet is over once the sheet is. A question of the chat's own, "How many stars?", holds the next back,
  and the answer to it takes them along.
- **Anything else the reader asks ends them**, as does a stop. The turn then says what was left out, and so it
  does for what was past the third. It is the reader's own words in the locale's quotes, with no count to agree with.
- **Nothing is done for having been asked for together.** There is no yes to all: a request taken apart wrong would do two
  wrong things in place of one.
- **A chat opened again doesn't go on.** A card that waited is as any saved card is, and those that hadn't come are said to
  have been left out.
- **VoiceOver hears it with the card**: the line over the card says which are to come, and is what is announced. What was
  left out is a line under the turn, in reading order after its card (`AskFurtherChangesNote`).

### An action for an App Intent

`UndoableIntent.run(_:of:onUndo:)` runs a host's action from its intent, and `askUndoesIntents(_:)` gives the
app's windows the undo. [ACTIONS.md](ACTIONS.md#from-an-app-intent) is for the host.

**The intent types are the host's.** Xcode reads an intent's title, parameters, summary and policy from its source
as each target is built. A package can hold intents (`AppIntentsPackage`), but not one whose words come from the
host's own action, which are known only as the app runs.

**The undo is on two stacks until one is used.** The system looks for an undo manager to give an intent
(`UndoableIntent`), and with no window it gives one that is nobody's, or none. `AskIntentUndo` knows the app's windows by their undo managers. A change whose
manager is none of them is put there all the same, since the system may use it, and waits for a window too. It is
one entry on both, so an undo from either takes it off the other: undone twice, it would say that it had been
changed since.

**It is in memory.** An undo value could be kept in a file, as a chat keeps a card's. But the stack it would come
back to is a window's, and every other change on that stack ends with the process.

**The question before is the action's own words.** What can't be done is refused first, since a yes to it would do
nothing. The words are on one line because Shortcuts drops a line break.

**The alert is UIKit's and AppKit's own** (`AskIntentAlert`). SwiftUI presents an alert from the view that has it,
here the window's root, and would take down the sheet that is over it. It waits for a presentation that is still
moving, as `AskPresentation` does: a shake's own question is one.

### An answer for an App Intent

`AskIntents` asks one question from an App Intent's `perform()` (`AskEngine.answerOnce(_:for:within:after:)`)
and draws the snippet under the answer (`AskAnswerSnippet`, `AskSnippetRow`). The intent is the host's:
[ADOPTING.md](ADOPTING.md#siri-and-shortcuts) has a whole one, and the demo's is `AskDemoIntent`.

**A library of its own, because it links App Intents.** With the import in AskCore, a Mac client that used
none of it loaded 17 more libraries at launch, and Xcode extracts intents from every target that links the
framework. What needs no App Intents, the turn and the progress it reports, is AskCore's
(`answerOnce(_:reporting:within:after:on:)`, which is `package`), and AskIntents gives it the intent's own.

**Progress moves for as long as the turn runs.** The system gives an intent 30 seconds in the background,
and longer only inside `performBackgroundTask` and while it reports progress (Apple's `LongRunningIntent`
page). A turn can be silent for longer than that, and nobody knows how long it will take, so `AskPace`
moves the progress once a second as well as at the turn's events. Each step covers part of what is left,
so it never reaches the end, which is the answer's to reach. On an iPhone simulator, a 45-second turn
whose progress stood still was stopped at 30 seconds, and the same turn answered once its progress moved.

**It always returns.** A process the system launched for this one question has read no model's status, so
that is read first, beside the host's own step. Neither is waited for past `AskDomain.turnDeadline`, and a
host's shorter limit counts them too. `AskDeadline` ends the wait at the limit without waiting for the turn.
A stop by the person or the system stays a `CancellationError`, with its reason logged. Anything else is an
`AskError`, and Siri and Shortcuts look its line up in their own language, which needn't be the app's
(`CustomLocalizedStringResourceConvertible`).

**The snippet shows the words and `AskAnswer.snippetRows`**: the tiles or, for an answer with none, the
rows its words name. The question's kind keeps a count and a total to their words ([house rule
7](#5-the-house-rules)), since rows under a number read as all there are. Apple's guidelines give a
snippet's view 400 points, and Shortcuts on an iPhone 18 Pro
shows 340 of them before it scrolls. The snippet keeps to what shows at once, with the words first and
whole, since they are nowhere else: as they or the type grow, rows make way, then an accessibility size
steps down, and only then is the last of the words cut.

### Evaluation and diagnostics

`AskEval` runs `AskScenario`s through a real engine and reports each `AskOutcome`. A scenario expects
shapes, never prose: question kinds, titles the answer should name, no tiles, a proposal, whether
something grounded it (`expectsGrounding`: true where a tool should answer, false where a `.notRequired`
domain should answer from the conversation alone). An outcome's `invented` lists the scenario's titles
that the prose names but the turn never read, its failure is one value or none (`AskOutcome.Failure`: an
`AskError`, another error's tag, or no answer), and its time is a `Duration`. Each scenario resets its
engine, so an evaluation builds its own engine (`AskEval(domain:seam:log:)`) rather than take the
thread's, whose reset would be New Chat, though it may share the thread's domain and seam.
`AskEngine.hasKeptConversation` is per engine, so an evaluation's resets never hide the thread's
follow-up chips. Scenarios run one after another, and `table(_:)` ends with
"N/M grounded, clean and as expected."

`AskEvaluations` asks the same of the on-device model from a host's tests, where Apple's Evaluations
framework runs the loop, computes the averages and saves the result ([EVALUATING.md](EVALUATING.md)).
AskKit adds what that framework lacks: a subject that puts one sample, a question or a chat, through a
fresh domain and engine (`AskEvaluation`), the checks of an answer's shape (`AskExpectation`), and a report
with a column for each label (`AskEvaluationReport`). What it and `AskEval` both check, the kind, the
tiles, the card, the grounding and the inventions, is judged in one place (`AskAnswerShape`), so a host
writes a question once, as an `AskScenario`, and `AskSample(_:)` asks it in a test. The engine is the one
the app uses, unchanged. It is handed a seam that passes every request on and notes it
(`AskRecordingSeam`), and a log that keeps its lines (`AskTurnRecorder`). So a requirement added to
`AskSession` with a default is passed on by hand in two places, `AskGatedSession` and
`AskRecordingSession`: the compiler asks for neither.

`AskEval` is compiled into every build, ungated, so a signed build can measure Private Cloud Compute
from the host's settings: `AskPrivateCloudCard` shows a diagnostics row that runs it when the host
passes `onRunEval` and diagnostics are on (`showsDiagnostics`; nil, the default, reads
`AskDiagnostics.isEnabled` as the card draws), in a Debug or TestFlight build or with the host's
`enabledByApp`. A TestFlight build is one whose app transaction StoreKit verified as signed in the
sandbox (`AskDiagnostics.isTestFlight`), on every platform, the Mac included: read once a process, off
the main actor, it is false until StoreKit answers, so the rows come in then. A Debug build never asks.
A build under App Review most likely reads as TestFlight too (`AskDiagnostics.isTestFlight` says why);
[ADOPTING.md](ADOPTING.md#optional-pieces)'s settings card row says how a host keeps the rows from a
reviewer.

The same switch turns on the feedback thumbs under answers. Either thumb on the latest turn of a kept
conversation saves the session's feedback attachment locally (`AskFeedbackAttachments`, the newest 10
kept), only while the switch is on, a host's own `rate(_:_:)` included. An answer whose session no longer
ends at it has none: a card's and a stopped runaway's, which the session rolled back, and one the deadline
cut (`AskConversation.holdsItsAnswer`). It leaves the device only by an
explicit share, and goes with its chat: at New Chat, Delete All Chats, an earlier chat opening in its
place, or a `.perLaunch` domain's next launch.

## 4. The screen

### The store

`AskConversationStore` is the screen's state: `@Observable`, `@MainActor`, and one per app; a second
alive over the same thread is logged as a fault. It turns engine events into `AskTurn`s, owns the draft,
and says when a chat is saved, ended or opened, which its keeper does.
- **The keeper.** `AskChatKeeper` keeps the chats on disk ([Persistence and
  history](#persistence-and-history)): it holds the three file types, the queue of writes, the list of
  earlier chats and what the disk refused. It is `@Observable` too, so a view that reads the store's
  `history` or `readFailed` hears of a change as if the store held it. It knows no engine and no turn: the
  store hands itself over with each call as an `AskChatScreen`, the ended turns as they are saved, so the
  keeper's tests need only a list of entries. It reads those turns as a write runs, not as it is queued,
  and a write waiting its turn holds the store, so one queued is made though the host has let the store
  go. What the engine has to hear stays with the store: a chat the keeper put on screen is returned, and
  the store hands the engine its tail.
- **What can happen at an `await`.** The store and the keeper are on the main actor, so the screen, the
  list and the keeper's flags change together between two awaits, and the reader can act only at one.
  Each await in the keeper is a file being read or written, or the queue ahead (and, for a verdict's
  attachment, the engine), and what the reader can do there (New Chat, Delete All Chats, a delete, another
  chat) decides what the keeper reads again after it. `AskChatInterleavingTests` holds a file still at one
  (`HeldFiles`) and acts.
- **Re-asking.** Try Again re-asks only the newest failed turn, leaving the draft alone, and isn't
  offered while a question waits to be asked, which is newer though it has no turn yet, or while the
  chat changes (the queue under Order, Stop's word to the engine included): asked again then, the
  question would wait with its turn already off the thread, and a second Stop could leave it in neither
  the thread nor the composer. So after a Stop, Try Again comes once the engine has heard it. A turn that
  failed before drawing anything gives its place to the re-ask; one that drew prose keeps it, with the
  re-ask below. Ask Again asks the question as a new turn over the thread as it stands. Another pick
  rerolls a pick: its origin, `.reroll`, is asked as `AskTurnMode.reroll`, as is a host's
  `ask(_:origin: .reroll)`, leaving the composer's draft, photo and scope where they are, as a chip
  does. Edit & Resend puts a question back in the composer.
- **Stopping.** A stopped turn keeps its prose as its answer. A stop the reader asked for before the
  first word says so ("You stopped this answer") and offers Try Again, since `AskError.stopped`'s line
  ("Couldn't answer that just now") would say the app failed; any other stop, such as a host's, shows
  that line. A question stopped while waiting to be asked has no turn, so it returns to the composer
  with its scope and photo, unless the reader has begun another there.
- **Order.** New Chat, Delete All Chats, an earlier chat opening and Stop's word to the engine go through
  one queue; a question asked meanwhile waits for the last of them, since asked at once it could land
  before the engine's `stop()` or `reset()`, or on the chat being replaced. One still waiting when an
  earlier chat opens is asked on that chat. New Chat empties the composer at the tap; an earlier chat
  opening empties it as the chat lands, after its reads, and only if nothing has written to the draft
  or the photo since the tap: a question Stop gave back meanwhile, or one typed or prefilled, is newer
  than the chat chosen, and stays.
- **The warm session.** The store warms the engine only once the reader's own question begins, on the
  draft's empty-to-non-empty edge: typed, or put back by Edit & Resend or by a Stop before it was asked.
  A prefill isn't that edge, since a link can come from anywhere, but the reader's first edit of it is.
  Opening the screen warms nothing, as a Private Cloud Compute warm spends a request of the reader's
  daily quota; it lets the store warm, once the tiers' state is read and however long the overview takes.
  The engine holds a prewarm to the domain's turn deadline and drops one for a chat that has
  said nothing that lands after the last screen has gone; one window closing doesn't release the warm
  another's questions will take, and a warm for a kept chat stays while it is kept. On the device the
  engine also warms on its own, as a turn ends and as a chat opens from history
  ([the warm](#continuation-tail-referent-recap-rollover)).
- **Shape.** It publishes the thread's shape apart from its contents, so a streaming answer re-renders
  one row, not the screen: measured, one turn went from 44 screen bodies to 5.

### The screen's parts

`AskScreen` arranges the thread, the first screens and the bars, and owns what only a view can: the
composer's focus, VoiceOver's, the scroll view's reader and the panes beside a fold. What it does with
three things that happen to it is worked out in types of their own, which take events and say what
follows, so each is tested without a screen:
- `AskComposerRaise`: when the composer is up and when it rests in a host's slot, from the field's focus,
  the keyboard, and no keyboard where one was due.
- `AskHostFocus`: whether the field takes a host's request for the composer, hands it to another window's
  screen, or lets it go.
- `AskTipSurfaces`: when a tip may show, and how long its surface has to hold first.

Done is in the bar on a `@State` of the screen's own and not on `AskComposerRaise`, so it leaves in an
update after the one that brings back a host's bar item (`AskScreen.showsDoneItem`).

A part of the screen that reads little of its state is a view or a modifier of its own, so a change runs
that part's body and neither the screen's nor the conversation's, which `AskFoldPanes` builds in its own:
the composer's bar (`AskComposerBar`), which alone hears a keystroke, the pill (`AskJumpPill`), the
banners, what a host's slot is told (`AskSlotReports`), what VoiceOver is told (`AskScreenAnnouncements`),
and the bars (`AskScreenBars`, `AskScreenToolbar`). The thread and the first screen stay in `AskScreen`:
each reads most of what the screen holds, and the thread's scrolls are asked for where its
`ScrollViewReader` is.

### Stage

`AskStage` is the one animation key a turn can reach. It changes only with the thread's shape: a turn
appears, the last turn gets its first words, a turn completes, the wait row comes or goes, or the screen
swaps between a first screen and the thread. Layout animates on it with one constant,
`AskStage.animation` (none under Reduce Motion), so everything one change of Stage moves, even the face in
a host's slot outside the screen's transaction, moves on one curve. That curve is the system keyboard's
spring, so a suggestion tapped with the keyboard up, which changes the Stage and puts the keyboard away,
is one move. Its `phase` picks the screen:

| Phase | Shows |
|---|---|
| `thread` | The thread has turns. |
| `ready` | Nothing asked yet, and something to ask about. |
| `nothingToAskAbout` | Nothing to ask about yet. |
| `cannotServe(reason)` | No tier can serve. This outranks an empty library. |

No first screen shows until the domain's overview and the model's state are both read (the mirror has
heard from its seam, or the engine's first refresh has returned), so while a probe runs a cold launch
never flashes "nothing to ask about" or offers starters on a device that can't serve. The store reads
both at once, beside its retry of what the disk refused; the overview, a host's hook, is read off the
main actor under the domain's `turnDeadline`. A device that can't serve shows so once the model's state
is read, since that outranks the library. An overview still out at the deadline is abandoned: the one
read before stands, and a first one opens the ready screen, as on a library nothing is known of.

**The keyboard moves the rest, on its own animation.** SwiftUI lays the screen out for the keyboard
inside the keyboard's animation, and `AskKeyboardReader` hears it come and go in that same pass, from the
safe area it changes (`SafeAreaRegions.keyboard`) and not from its notifications, which reach an observer
after the pass. So whatever the screen changes in answer is laid out there too, and UIKit carries it from
where it is to where it ends on the keyboard's spring: one start, one curve, and one turn back if the
reader changes their mind half-way. It carries four things:
- **Making room.** A first screen with two halves slides up whole until its end, the starters and the
  disclosure, stands over the composer. Nothing in the column but the mark moves against the rest of it. What
  no longer fits at the top, the words that only inform, fades; where the whole column fits, as on an iPad
  upright, it stays. Not in compact height or at the accessibility sizes, where the scroll view keeps the
  reader's place.
- **The mark, over the starters.** It goes up less than the column, to the middle of the room the words leave
  (`AskFirstScreenRoom`), and fades with them where that is too little for it, as with a photo waiting. The
  distance is worked out from sizes alone, since the scroll view settles on its offset a pass later.
- **The composer rising out of the slot**, from the face's place to the keyboard's top edge, and back.
- **The end of the thread**, for a reader who was left there (`AskScrollFollow.wasLeftAtItsEnd`): the last
  answer stays as far over the composer as it was, and goes back down with it. A scroll view shortened by the
  keyboard keeps its offset, so on an iPad on its side half the last answer was under the keys. A reader who had
  scrolled up, or whose opened rows run on below, stays where they are. It is the scroll view's own answer to
  its size changing (`AskKeyboardScrollTarget`), as the first screen's column is, and no glide.

Both of the column's own changes, the mark's move and the words' fade, are UIKit's too (`AskCarried`): each
is drawn in a hosting controller, whose view is changed in the pass that lays the screen out for the
keyboard. A SwiftUI offset and fade there ran two to three frames behind the column. The words fade on the
move's own progress, steeply enough to be under a third of their strength where the mark reaches them, about
a fifth of the way, and come back as it leaves them (`AskCarriedFade`). When the keyboard turns back, the
fade goes on from what is on screen, so a turn in the move's first tenth of a second can leave them stronger
than that under the mark for a moment. While VoiceOver is running they stay, and so does the mark's place
over them.

None of it changes on a stream.

### The first screens

`AskFirstScreen` has three variants:
- **Ready.** The lit mark, the headline, a sentence, the scope caveat, "Try asking" with the starters
  (up to three on iOS, eight on macOS and visionOS), and the disclosure of what leaves the device.
- **Nothing to ask about.** The unlit mark, the host's copy and, if the host passes one, its button
  (`AskNothingToAskAction`, its label and action in one value). Only when the overview is empty, and
  only if the host's brand has the copy (`AskBrand.nothingToAskCopy`); without it, an empty library
  shows the ready screen.
- **Can't serve.** The unlit mark, dimmed, the reason and the disclosure. The starters stay, with a
  live composer, only when the domain answers them without a model (`AskDomain.answersWithoutModel`);
  then no tier answers under the reason, so the disclosure is the brand's
  `disclosureSentenceWithoutModel` where it gives one, without Apple Intelligence's glyph
  (`AskFirstScreenDisclosure`).

On iOS, a first screen with starters to put beside its copy lays out side by side in compact height, or
in a regular-width window too short for the stack, never at the accessibility sizes. On a phone on its
side over a host's slot, the column drops its sentence and offers two starters
(`AskFirstScreenArrangement.trimsOverSlot`).

On visionOS every target, the starters' chips included, is at least 60 pt tall (`AskGrowth.touchTarget`)
and the column is always stacked. Its starters take the reading width while its copy keeps 460 pt
(`AskFirstScreen.columnWidth`). In a host's 900 × 700 window five starters take three rows in English and
two in German, and the column fits above the composer; at 460 pt the last starter sat behind the composer.
At the accessibility sizes the column scrolls, and ends at the composer's top. Side by side, as on iOS,
each half would be 320 pt, the starters still one to a row.

### The thread, the reveal and the waves

The thread is a lazy stack of turns. Each turn shows, in order:
1. a date line above the thread's first turn and wherever the day changed, and the recap's hairline;
2. the question;
3. the wait row, until the turn has words;
4. the prose;
5. the tiles, with the basis line under them;
6. the evidence line, with the feedback thumbs where diagnostics are on;
7. a note when the answer was cut short, or the failure with Try Again and coaching;
8. the host's disclosure and footer, and a proposal's card, under AskKit's line while it waits. Where the
   card is the whole answer (`AskAnswer.isCard`), the evidence line, the thumbs and the disclosure stand
   under it, as they do under the prose of any other;
9. on the last turn, the follow-ups, led by "Another pick" when the domain says the answer can be
   rerolled (`isRerollable`; no kind can be by default).

Tiles draw from `answer.tiles`, the rows the model chose, and only once it has chosen them. The rows the
tools read along the way (`AskTurn.rowsRead`) never become tiles on their own, showing only as counts:
the wait row's "N read" and the evidence line's "From N items".

**The evidence line's words are the domain's, and what it opens onto is AskKit's.**
`AskDomain.evidence(for:)` returns an `AskEvidencePresentation` for each answer:
- `.counted`, the default: "From N items", with the domain's `evidenceScope(from:)` when it names one,
  and no line for an answer with no rows behind it;
- `.line`, the domain's own resolved words ("From 3 status pages, read just now"), drawn even with no
  rows behind them;
- `.hidden`: no line.

Under `.counted`, an answer whose grounding is `AskGrounding.nothing`, which only a `.notRequired` domain
records, reads "Not from this app's data" in place of a count. One with no grounding recorded (a stopped
turn, an answer the domain gave without a model, a thread saved before answers recorded it) is still
counted: unknown is not a claim. Whatever its words, the line opens onto the rows behind the answer
where there are some and the host draws them (`evidenceDisclosure(_:)`), but the ungrounded line never
opens: an ungrounded follow-up carries the thread's rows as its matches, and they aren't what it stood
on.

**A finished turn draws again only when what it shows changes.** Each row compares the values it draws
from, but SwiftUI can't compare the host's builders, which are closures, so a value a builder captures
reaches the turns on screen only when the host names it too (`AskScreen.buildersDepend(on:)`).

**The reveal** draws prose in as it streams. `AskArrivals` splits the text into chunks by what each
snapshot added, and `AskRevealRenderer`, a `TextRenderer`, sweeps each up out of a blur with a caret,
glyph by glyph in the order of their characters, which is reading order: right to left in Hebrew and
Arabic. A name the answer is still writing in bold is bold from its first letter: the reply reader keeps
its opening mark (`AskReplyReader.partial(_:)`), and the parse closes it at the end of its line
(`AskMarkdown.closingBold(in:isWriting:)`). Drawn as `**Dove` until its closing mark came, or in plain
type, it would wrap its line again and fade in twice. An answer stopped inside a name is saved with the
mark, so it reads back as it was drawn. The sweep takes 5 ms a character, 80 ms to 0.5 s a chunk: the on-device model was measured
streaming 162 characters over 819 ms, so ink never trails text a slower tier would show later anyway. A
chunk settles after 0.33 s, up to 0.75 s for a long one, and chunks older than 0.8 s merge: unmerged, a
1,584-character answer in 317 snapshots ended at 285 chunks. The reveal only paints, never holding text
back; under Reduce Motion it is a flat fade.

**Which way a paragraph reads.** SwiftUI lays a `Text` out by `Text.WritingDirectionStrategy.contentBased`,
which for an answer's prose comes down to its first letter with a direction, so an Arabic or Hebrew
paragraph that opens on a Latin name read left to right. Foundation's `AttributedString.WritingDirection`
asks for the direction of the text's primary language, and the answer is asked for in the app's
language, so in an app whose language reads right to left, each paragraph holding a letter of that
language is marked right to left (`AskWritingDirection`, in the prose, the question over it, a card, a chat's
title, the follow-ups, the basis line, the list of actions and an App Intent's snippet); the rest are left to
SwiftUI. Outside the prose and the snippet, `AskDirectedText` draws them.
NaturalLanguage can't name the primary language of such a paragraph: it calls vultyr's Arabic and
Hebrew ones English at a probability of 1.00. The mark is an attribute, never a bidi character, since
chunks, links, VoiceOver and Copy Answer count characters. The caret goes after the glyph the reading
ends on, as its run reads, which in an Arabic paragraph ending inside the English it quotes is mid-line,
where the next word lands.

**Names that open their rows.** Where the prose names a row the turn read, the first place it names
each one is a link that opens the row through `askItemOpener` as its tile does; with no opener the
prose has none. How a link looks is the host's choice (`AskScreen.proseLinkLook(_:)`,
`AskProseLinks.look`). By default (`.automatic`) it is in the screen's accent, underlined under Button
Shapes, Differentiate Without Color and Increase Contrast. That is the platform's look, but a link is
text and is held to text's 4.5:1: an accent that falls short, as the system blue does on white, gives
way to `.prose`'s look in that appearance (`AskContrast.readsAsText`). On visionOS it is in the
system's primary color, always underlined: a window there is glass, on
which Apple's guidance uses color sparingly, in bold text and large areas, and keeps text the system's
white, and the underline marks the link without color. That is the system's white, not the prose's
color: a host that sets a foreground style above the screen gets its links in white there. Under
`.prose` a link is in the prose's own color, always underlined, on every platform, for a host whose
accent is close to its prose's color or faint against a ground of its own (vultyr's terminal themes
drew the accent at 1.00:1 against the prose). A run of an `AttributedString` can only be given a `Color`, and
`Color.primary` is the system's, so the link gets no color of its own, a `Text` draws it in its tint,
and the prose's tint is the first level of its foreground style, set on the text inside the host's
style (`AskProseLinkInk`): set outside it, the tint maps to the system's color. Which words name which row is
`AskAnswer.mentioned`'s reading, run over the rendered text, after the Markdown's marks and the
taken-over bold's are gone (`AskAnswer.mentionSpans(in:among:whileWriting:)`): the longer title wins,
a title cut short counts, a short title only as a word, and a title two rows share links to the one
the tiles chose, or to neither. While the turn streams, a name links against the rows read so far, and
only once the text has run past it far enough that no title read could still grow around it; once the
answer lands, against its `matches`, and a restored turn links again from them. A link is a change of
color over the laid-out text, never of layout (house rule 4), and nothing linked is unlinked (house
rule 5): the turn keeps each link while the words under it stand. The scan is the mention scan the
engine runs, about a millisecond a snapshot for a 1,500-character answer against 40 rows, measured on
an M4 Pro Mac in a release build. Once the answer is complete, each link is an action on the prose and
an entry in VoiceOver's links rotor (not yet heard under VoiceOver, which no simulator runs); XCUITest
sees each as a link inside the prose's text. A tap opens a link with the prose selectable, and a long
press selects its words with the system's menu. While a link's words are the selection, a tap on them
goes to the selection and opens nothing, as does a tap on a selection handle; a tap on plain prose
clears the selection, and a tap on the empty thread or a drag of it doesn't. Seen on an iPhone
simulator.

**Waves.** Once the answer lands, what it brings besides words arrives in waves: the tiles, then the
lines and cards beneath them, then the follow-ups when the stream ends. Each piece comes up out of the
same blur 50 ms after the one before, without moving a frame, the last starting within 600 ms
(`askArrival`). Only the answer that just ended, within 2 s of ending, arrives so; a restored thread, an
older turn and a row the lazy stack rebuilt draw at rest. A picture that lands after its view is drawn,
such as a photo still decoding, crosses its placeholder the same way (`AskPictureArrival`).

### The follow, the foot and the pill

`AskScrollFollow` decides every scroll:
- **The foot.** A new question lands at the thread's foot, and the thread follows its foot as the answer
  grows, but only while the reader is at the foot (within 80 pt of the last turn's end, a latch only the
  reader scrolling up clears) and only for the thread's own growth: a card the reader opens in a settled
  answer grows in place, and the thread stays put.
- **The pill.** "Jump to Latest" appears when the newest text is out of view: past the follow boundary
  while an answer streams or new text is below, and after 400 pt of scrolling away on a settled thread.
- **Resizes.** A resize (a turned phone, a dragged window, iPhone Duo moving between its displays) is
  never the reader's doing, so a reader at the foot when one starts is there when it ends. A turned
  phone can report an offset that reads as a drag; taken for one, it left a reader 645 pt above the
  foot. A resize that keeps the reader at the foot lasts until a sample shows the thread at rest
  there, and for at least half a second after the width last changed. A busy device keeps the order
  of a turn's layout passes but not their pace, so it is that event, not the clock, that ends the
  resize. The half-second covers a step back up from rest at the foot, which no sample can tell from
  the reader's scroll. A hand on the thread, or the thread's own jump, ends the resize sooner, and a
  request the thread has already answered by the time the screen gets to it is left alone.
- **What came of a card.** The outcome line of a card the reader answered is brought into view as it comes, no
  further than it takes: at the accessibility sizes it can be lines long, under what already filled the
  screen. Only in the window the card was answered in, and not once the reader has moved the thread since
  (`AskScrollFollow.outcomeArrived(of:)`).
- **An answered card.** A card answered with the thread at rest at its end takes its line's place, 26 pt
  up, and the thread scrolls to its new end in the same frame, so the card stays where it was. The scroll
  view does that itself only some of the time (`AskScrollFollow.cardAnswered(of:)`).
- **The tab bar opening.** A tap on a minimized tab bar opens it, and in a host with the slot the bars take
  56 pt more of the thread's foot, in one frame. The scroll view stays where it was, so the last lines ended
  under the face. A reader at rest with the last turn's end in view goes up with the bar; up the thread, or
  with a hand or a scroll already moving it, the tap moves nothing (`AskScrollFollow.restsAtItsEnd(at:)`).
  The bars are read apart from the keyboard (`AskKeyboardReader`), which takes the thread's end up on its own
  animation ([above](#the-screens-parts)).
- **Coming back.** The thread coming back into view, from a pushed item or another tab, is no new
  question: a reader is where they left it, and only one the follow was taking down a streaming answer
  is taken to its end.
- **The motion.** A new question's scroll, the follow, the pill's jump and the rise with a tab bar are one glide
  (`AskThreadGlide`): Apple's `Spring`, critically damped, stepped with
  `update(value:velocity:target:deltaTime:)` and `ScrollPosition.scrollTo(y:)` a frame at a time, toward
  wherever the thread's end is by then. So tiles and follow-ups landing 50 ms apart are one motion, and a
  hand on the thread ends it. The scroll view may take the thread to its end by itself as the content grows
  (`ScrollContentOffsetAdjustmentBehavior.automatic`), and the glide goes on from where it finds the thread:
  a step from where it had been took the reader back up 222 pt. It is over once two frames running find the
  end in one place, since the growth it was asked for with may reach the scroll view's own report a frame
  late. Under Reduce Motion there is no travel. A chat read back or opened has none either: it starts at its
  end (`defaultScrollAnchor(_:for:)`, `.initialOffset`) and the scroll view keeps it there as its rows go from
  estimated heights to their own (`.sizeChanges`, only until it has opened: `AskScrollFollow.holdsItsEnd`). The
  follow reads no geometry meanwhile: the heights, the bars' insets and the scrolls between them are more than
  the two updates SwiftUI takes in a frame, and it logged a fault at every launch on a saved chat. A resize's
  scroll is instant, the resize being the motion.
- **The scroll view stays out of the Stage's animation**, which its rows keep. In an animated update a
  scroll view animates its own offset as its content changes size, over whatever it is asked: a follow-up
  tapped took its bank away as its question arrived, and the thread dropped 190 pt in one frame.
- **The first words move nothing.** They keep the wait row's two-line room until the answer is whole
  (`AskWaitRowSpace`), so the turn gets no shorter as they land, and the wait row is gone in 0.1 s.
- **The keyboard.** A drag puts it away as it begins, except on visionOS, and sending a question drops it.
  On iOS the composer's goes as a tap puts it away (`AskKeyboard`), with the composer riding it down:
  `scrollDismissesKeyboard(.immediately)`, which still serves a host's own field, resigned the composer only
  once the keyboard had gone, and the composer dropped behind it.

### The composer and the keyboard

`AskComposer` sits in the screen's bottom bar (`safeAreaBar(edge: .bottom)`, or `safeAreaInset` in a host
with a slot, where the bar left the thread's end under the face), or on visionOS, which has
no edge effect to hide what passes under a bar, below the thread (`AskScreen.withComposer(_:)`): a glass
capsule tinted with the host's accent, one to four lines tall with the draft. An empty field shows
nothing and is one line tall, so the first letter typed moves nothing: only what the reader types is
drawn there, on the composer and on its face in a host's slot. The host's hint (`AskBrand.help`) is the
field's VoiceOver hint, read after its name, "Your question"; Voice Control and Full Keyboard Access
know the field by that name, and by the draft's opening words once it has some (`AskSpokenName`). As
the capsule grows its corners keep their one-line radius, centred on the circles at the bottom of the row, so the
circles stay as far inside the edge at four lines as at one: a four-line capsule with ends 57 pt round
ran them out over its rim.

**A photo alone sends.** With a photo waiting, the arrow, a hardware Return, ⌘Return and the face in a
host's slot all send it with the field empty. In the thread the photo is the question, with no bubble
under it, and the list of chats calls a chat that began so "Photo". Read back from disk it has no pixels
and no words, so it offers no Try Again, Ask Again, Edit & Resend or Another pick.

**Keys.** The software keyboard's Return inserts a newline, and the arrow sends. A hardware Return sends
and Shift-Return inserts a newline; with nothing to send or a turn in flight a Return types nothing, and
a held one's repeats are handled as its press, so it sends once. While an input method is composing, as
for Japanese, Chinese or Korean, a hardware Return goes to it to confirm the conversion and sends
nothing, whatever the draft, the turn or Shift: the draft holds the marked text too (measured on the iOS
27.2 simulator), so a Return that sent would send the reading unconverted. SwiftUI shows no field's
marked text, so the composer asks UIKit and AppKit as the Return comes in (`AskMarkedText`): on iOS and
visionOS, the first responder in the screen's window (`AskScreenWindow`); on the Mac, the active input
context's client. Not yet watched with an input method on a device, nor on visionOS at all.
⌘Return sends, ⌘. stops and ⇧⌘N is New Chat; ⌘Return is the circle's keyboard shortcut, which that check
doesn't see. On the Mac and iPad, `AskCommands` in the host's `.commands` puts New Chat, Earlier Chats
(`AskListCommand`), Send and Stop in the File
menu, acting on the focused window's composer, and Actions (`AskListCommand`, ⇧⌘K) for a domain with a list of
them, then Copy Question, Copy Answer, Edit & Resend and Ask Again, the
items of a question's menu (`AskQuestionBubble`), acting on the newest turn of the focused window's
thread, which its screen hands up (`AskNewestTurnCommand`). Those four and Earlier Chats have no
shortcuts: ⌘C is the system's Copy.

**The circle** at the field's trailing end changes with the state:

| State | Shows | VoiceOver says |
|---|---|---|
| A turn in flight | stop | Cancel |
| The field focused and empty | a chevron that puts the keyboard away | Dismiss keyboard |
| The field unfocused and empty | an arrow that focuses the field | Write a question |
| Something to send | an arrow | Send |

It is filled with the host's accent only while it sends or stops, as Messages' send is prominent only
with something to send: with the field empty its glyph stands bare on the capsule, drawn as the accessory
button's is, at the same size and in the same hit region (`AskSendCircle`). Filled, the send or the stop is
the composer's one primary action, the one Liquid Glass marks with tint. It is a flat fill of the accent,
not tinted glass (`.glassProminent`), since the capsule is already glass and glass can't sample glass.
The face in a host's slot draws it the same way.

**The accessory button.** One button may sit before the field, a photo or a scan
(`AskComposerAccessory`), never two: two on a phone leave room for a word and a half.

**The spectrum.** A host may hand the screen a run of colors (`AskSpectrum`, such as `.aurora`) that one
thing wears in place of the accent: the reveal's caret, in a gradient of it corner to corner over a soft
glow of itself. The composer's glass and its send circle, the question bubbles, the wait row's shimmer
and every tint keep the accent. With no spectrum nothing changes; under Increase Contrast the caret takes
the accent. The composer draws no colored outline, and its circle no gradient: the Glass Rod was the
one, the spectrum's send circle the other, and both went ([Rejected designs](#6-rejected-designs)).

**The slot.** On iOS, wherever the tab bar runs along the bottom, a host can rest the composer's face in
the tab view's bottom accessory, the slot (`askComposerSlot`). The Ask screen hears inside its tab where
the bar runs (`tabBarPlacement`), not from the width: iPhone Duo's inner display and a Pro Max on its
side are regular width with the bar along the bottom, and under an iPad's top tab bar the composer stays
in the screen's own bar.
- The slot can't take typing, so it holds the face: the draft on one line, the accessory button and the
  send. A tap on the face raises the screen's own composer over the keyboard; with no keyboard on screen
  the composer takes the face's place, the slot emptied for it, and nothing moves.
- The face is in the slot from the Ask tab's first frame, and switching tabs never animates it. An item
  pushed over the thread takes it out, a push the screen reports itself, so a host never tracks its own.
  It goes in the push's own update and comes back with the item where the push was swiped back before its
  page settled; once the page has, it comes back with the screen. A page the screen isn't told of
  (`askItemIsPushed`) takes it only as the screen goes out of sight, about half a second later.
  The space the slot takes from the thread stays until the face is back (`AskSlotSpaceKeeper`): without it,
  the first layout on the way back found no slot, and a reader at the thread's end came back 56 pt from it.
  So did one who opened the composer with no keyboard on screen and closed it: it goes down a layout before
  the face is back.
  A keyboard put away stays away, back on the tab or back from a pushed item.
- **A window has a slot of its own.** One store stands behind a screen in each of an app's windows, so
  each window's slot holds what its face draws and when it shows, written by the screen under it, never
  on the store (`AskComposerSlot`'s environment entries list them). A window's face draws its own
  screen's accent, opens that screen's picker, raises its composer and hides only under it, and a tap on
  it asks that screen through the slot, never through the store. In a newly opened window the face draws
  the app's accent, with no accessory button, until the screen appears, then follows the screen's accent
  and accessory button as they change. What the button does it takes from every pass of the screen, as the
  composer's own does, so a host's closure is never an old one.

**A host's request for the composer.** `prefill(_:scope:send:)` without sending, and `focusComposer()`,
put the reader in the composer of the one window they are in; every window shows the store's draft.
- The store holds the request as a token (`composerFocusRequest`) that each window's screen hears, and
  the first whose window appears active (`appearsActive`) claims it (`claimComposerFocus(_:)`, which
  succeeds once). Taken in every window, it would leave each one the reader isn't in with a focused field
  and a Done whose tap brings the keyboard back.
- The window the reader taps comes to the front after the tap's action has run: in two demo windows side
  by side (iPad mini simulator, iOS 27.2), Surprise me tapped in the back one prefilled 94 ms after the
  touch began, while the front one still appeared active and took the request; they traded active
  appearance 470 ms after the prefill, one losing it 22 ms before the other gained it. So a screen whose
  window stops appearing active within 1 s of its take, its field still focused, hands the request on
  (`AskHostFocusHandOver`) for the screen now in front to claim. On the Mac, `appearsActive` is the key
  window, which a click makes key before its action runs, so a hand-on there is rare. With no window in
  front, the request waits for one.
- New Chat and Delete All Chats focus the composer only in the window that asked (`threadEndOrigin`). A
  host's own `startOver()` or `deleteAllThreads()` focuses it in every window, as `AskCommands(store:)`
  does.

**Done.** On iOS, a Done button (the `keyboard.chevron.compact.down` symbol, labelled "Done") leads the
navigation bar while the field is focused, so a reader can put the keyboard away mid-draft. Tapping the
thread does the same, except on the Mac. Each puts away the composer's keyboard and no other: a field of
the host's own, beside the screen or in the thread's content such as an answer's footer, keeps the
keyboard a tap gave it (`AskKeyboard`).

### The toolbar

- **The tier caption** names the tier answering or next to answer: the navigation subtitle, iPhone Duo's
  bar strip included, or leading the bar on visionOS and where a top tab bar hides the title. "Private
  Cloud Compute" is a name and isn't translated; "On device" is. Its line is always reserved, so a
  caption appearing mid-turn moves nothing. Leading an iPad's bar, it stops growing at the largest size
  short of the accessibility sizes, as the bar's own items do, and a long press shows it larger (the
  Large Content Viewer).
- **New Chat** is pinned trailing, a high-priority primary action on the Mac. **History** sits beside it
  for a domain that keeps its thread, except beside iPhone Duo's fold, where the chats are on screen.
  **Done** is the last of the screen's items to overflow; in iPhone Duo's bar strip, which the keyboard
  shortens, History goes while the reader types (`AskHistoryItem`).
- **Actions** opens the list of what the chat can do ([The list of actions](#the-list-of-actions)), for a domain
  that has one. On iPhone and iPad it is on the leading side, where Done takes its place while the reader types: a
  title keeps its center with two items on one side and one on the other, and an iPhone's bar with three on one
  side and two opposite drops the title and its caption.
- **The navigation bar** minimizes on iOS only as the reader scrolls down: never while Done shows or a
  page is pushed over the thread, AskKit's (`askItemDestination`) or the host's own
  (`askItemIsPushed`), nor for a scroll the screen makes itself, whose offset can't say
  whose scroll moved it (`AskNavigationBarMinimization`). A bar the reader's scroll down minimized stays
  so through the screen's own scroll; nothing in SDK 27 says whether the bar is minimized, so the screen
  goes by which way the reader last scrolled, as the system does (`AskScrollFollow.barLooksMinimized`).
  The safe area stays the open bar's, as Apple's `toolbarMinimizationSafeAreaAdjustment(_:for:)` has it
  "when content should remain in place", so the bar comes and goes over a thread that doesn't move. Where
  the safe area follows the bar, a bar that opens under a pushed page moves the thread down by its height,
  and the reader comes back to another place.
- **The quota banner** over the thread says when Private Cloud Compute has spent its daily quota and when
  it resets, in the settings card's words: a reset later today as its time, one on a later day as its day
  and time, one already past not at all. "Show Options" opens Apple's route to a higher limit, where
  there is one. It shows only once a question in the chat has failed on the quota
  (`AskConversationStore.showsQuotaBanner`): Private Cloud Compute was asked and refused it, or was held
  as spent and asked nothing (§2, step 5), a turn the device handed over included. A quota spent while
  the device answers shows nothing, since the reader lost nothing to it ([house rule
  1](#5-the-house-rules)). Once up, it stays through the device's answers after it, and goes when the
  mirror says the quota is back (it doesn't return when the quota is spent again until a question fails
  on it again, `AskModelStatus.quotaResets`), or when New Chat, Delete All or opening an earlier chat
  takes the failed question off the screen. An overflow that a spent quota kept from being handed over
  fails as `.contextTooLarge` and shows none, since Private Cloud Compute was asked nothing. At the accessibility sizes the banners over the thread, this one and the unreadable
  chat's, take at most half the screen's height and scroll in it (`AskScreenBanners`).
- **`AskPrivateCloudCard`**, a settings card made from the store alone, says where answers come from and
  why, with no toggle. Derived from the mirror, never probed itself, it says nothing about the tier until
  the mirror has heard from its seam: an unpublished mirror reads as a tier serving. Its line on where
  answers come from agrees with its status line (`AskAnswerSource`): the engine's rule where the tier can
  serve, the on-device model where this build, device or language keeps the tier out, and why nothing
  answers where nothing can.

### Tips

Three tips point at what the screen keeps behind a long press, a shortcut menu or a swipe
(`AskTips.swift`): the menu on a question, whose Copy Answer copies a whole answer in one tap; "Don't Suggest This"
on a starter; and deleting one chat. AskKit never calls `Tips.configure`, so a host that configures
TipKit gets them beside its own, and one that doesn't sees none. One shows at a time, the first that
applies (`AskTips.group`), and only while its surface is on screen with nothing over it:
`AskTipSurfaces` works that out in the window the reader is in and writes it to `AskTipGates`, a gate
opening only once it has held for half a second. The starter's waits as well for the reader's second visit to Ask
(`AskVisits`): a visit begins as a screen appears with none up, so another tab and back is one and so
is the next launch, while a screen built again, one back from under a pushed item and a second window's
are the visit going on. Each goes once the reader has done what it says, or closed it. All three
are popovers, so no tip moves a frame (house rule 4), on a side named the same way on every platform
(`AskTipSide`). The doc comments of `AskTips.swift`, `AskTipSurfaces.swift`, `AskFirstScreen`,
`AskQuestionBubble`, `AskThreadHistoryList` and `AskChatsPane` say why each rule, gate and placement is
what it is.

### Accessibility

- **Every terminal state is announced** at high priority (`AskAnnouncement`), once however many windows
  show the store: an answer, one the deadline or its token cap cut short, one the reader stopped ("You stopped this
  answer", the line it shows), a failure, and an answer to a question whose photo no model saw
  ("Answer ready. It read your words only."). An answer that is its card alone is heard as the line over
  the card, which says that nothing changes until the reader chooses. That and a failure, whose lines may
  take VoiceOver's focus from the wait row, wait a beat, about a second, and are announced only if no
  line has claimed them (`AskUnclaimedEnding`).
- **What changes away from the reader's focus is said once too**: the banners as they arrive, at low
  priority, and, at high, a photo that comes to wait in the composer and a question or answer copied.
- **VoiceOver's focus follows what the reader did.** The control tapped often goes with the tap, and the
  element that should take the focus is often not yet in the accessibility tree, where a focus set goes
  nowhere. So the screen leaves a request (`AskVoiceOverTarget`, `AskWaitRowFocus`) for that element to
  take once there; a question asked drops one still waiting.
  - New Chat and Delete All Chats send it to the first screen's headline in the window that asked, a
    host's `startOver()` or `deleteAllThreads()` to every window's: to the reason where Ask can't serve,
    and to the field where there is nothing to ask about.
  - Jump to Latest sends it to what the newest turn has to read (`AskWaitRowHandoff.landing`): the wait
    row, the prose, the line over its card or the card's outcome, or the failure line. Never the
    question, which a long answer leaves over the top of the screen.
  - "Don't Suggest This" sends it to the chip beside the one it took (`AskChipFocus`) or, after the last,
    to the newest turn or the first screen's headline. Taking the waiting photo out sends it to the field.
  - A turn begun from a control that goes as it starts (a starter, a chip, Another pick, Try Again)
    sends it to the new turn's wait row (for Try Again under the prose a failed turn kept, the wait row
    of the question asked below it); a typed question leaves it with the reader.
  - A wait row that has it as it goes hands it to what replaces it (`AskWaitRowHandoff`): the prose at
    its first word or, for a turn that ended without one, the line over its card or the failure line. A hand-down, a hand-over or a rollover that
    takes away the prose VoiceOver was on gives it to the returning wait row, which hands it on at the
    new attempt's first word.
  - Opening an earlier chat moves no focus: beside the fold the reader stays on the row they tapped, now
    the open chat, and from the sheet, which closes once the chat is on screen, the focus goes back to
    the History button. Either way VoiceOver hears "Opening “…”" with the chat's title as the row is
    tapped. A chat that doesn't open leaves the sheet up, or the pane's mark where it was, under an
    alert, which VoiceOver reads: "Couldn't open “…”".
  - Edit & Resend sends it to the field, as does a tap on the face in a host's slot, held until the
    composer comes up over the face, which is then hidden from VoiceOver.
  - After the reader's yes, not now or Undo, the card moves it to its outcome line once that line is in the
    tree, and VoiceOver reads the outcome there; if the focus isn't on the line a beat after the outcome
    came, the screen announces it. A hand-off moves and announces nothing as it opens, since what opened
    takes the focus, and what came of it does both once that has gone. The request is the store's (`proposalOutcomeFocus`), not the card's, so a question asked
    while the app works drops it, and a card the thread rebuilt meanwhile still takes it. The screen
    speaks `proposalAnnouncement` for nothing else but an undo or a redo the system's own command asked for,
    which has no button to take the focus from, and scrolls that window's thread to the card; the store
    publishes it for a host whose own control confirms, declines or undoes a proposal.
- **Identifiers.** Every control has an `ask.*` identifier (`AskAccessibility`), so one UI-test recipe
  drives every host, the history sheet's search field excepted: `searchable` takes none.
- **A bare button says for itself what a system control says on its own** (`AskBareButton.swift`), each
  where its platform asks for it.
  - It lights under the reader's gaze on visionOS or an iPad's pointer, in the shape the reader sees, not
    its frame (`askHoverEffect(in:)`): the composer's circles and the face's, the chips' outlines, the
    pill, the pending photo's Remove, the thumbs, the evidence line, the default tiles' corners, and the
    chats pane's rows and trash. Nothing lights while disabled, nor on the Mac, which has no hover
    effect. It is the button's only light: the one visionOS's plain style brings is taken away.
  - On the Mac every glyph alone shows a help tag, in the words VoiceOver reads for it (`askHelp(_:)`):
    the send circle, the accessory button, the pending photo's Remove, the thumbs and the chats pane's
    trash. Only there: `.help` is also the accessibility hint, so on iOS and visionOS VoiceOver would
    read each label twice. The evidence line takes none: its words say what it does, and a help would
    replace its hint.
  - Under Button Shapes (`accessibilityShowBorders`), a glyph alone wears a 1 pt ring in its own style,
    so it is still read against the ground its 3:1 was chosen on: the accessory button and the face's,
    the send circle and the face's while the field is empty, the thumbs and the pane's trash. Words alone
    are underlined: the evidence line and the face's line (`AskBareButtonShape`). A button already
    showing a shape, such as the send circle while it is filled, the chips' capsules or the pill's glass,
    wears nothing more. The ring and the underline come and go by opacity and `underline(_:)`'s flag,
    never a conditional modifier, so the setting changing keeps the button the same element under
    VoiceOver's focus.
- **Dynamic Type.** The mark scales with it, and a control's frame grows by what its glyph grows, not in
  proportion to the text (`AskGrowth`): in proportion, the composer's two circles left a 402 pt phone's
  field about 70 pt at the largest.
- **Contrast.** Text is held to 4.5:1 and a glyph to 3:1, WCAG 2's ratios, against its ground: on glass
  an estimated ground, where the words stay hierarchical and the glass gives way where `.primary` falls
  short too (`AskGlassForeground`, `AskComposer.tint(for:isLight:)`); on a fill of the host's accent,
  white or black, whichever clears the bar (`AskOnAccent`, `AskOnAccentLabel`, `AskOnFill`); on a
  prominent button in a Mac window that isn't active, which the system draws gray, `.primary`; on an
  opaque ground, a link in the accent only where the accent clears it (`AskProseLinks.look`), and
  deemphasized text in a stronger gray than `.secondary` in light mode
  (`askDeemphasizedText`, and `AskSnippetRow`'s detail in the same gray, `AskQuietGray`), stronger again on
  the open chat's wash. In dark mode it is `.secondary`, the second level of a host that sets text colors of
  its own, and half of the only one of a host that sets one, which no view can tell apart. No view can
  tell a colored ground of the host's either, where that gray can fall short, so the host gives the color
  (`AskScreen.quietTextColor(_:)`). On visionOS text is `.primary` on either, since its glass is as light as the room
  behind it, and the host's color isn't read there. A menu is an
  `askContextMenu`, whose symbols are one color: under a host's levels UIKit drew them in light mode's.
  Each ratio, the accents it was measured on and the reason for each choice are in the doc comments of
  `AskContrast.swift`, `AskSpectrum.swift` and `AskComposer.swift`, those of a button that isn't the
  accent's included (`askQuietButtonTint`); how the demo's UI suite runs Apple's audit on the real
  pixels, and what it lets through, is in `AskScreenSmokeTests.swift`.
- **Copying.** The question's Copy Question and Copy Answer, from its menu or the menu bar, stay on the
  device, since either can quote the reader's data: `.localOnly` on iOS and visionOS, expiring after
  120 s, and `prepareForNewContents(with: .currentHostOnly)` on the Mac, with no expiry. An answer's
  prose is selectable: on iOS a long press selects a word and raises the system's Copy, Look Up and
  Translate, for it or a range the reader drags out (`AskAnswerProse`). Text selected and copied with
  the system's Copy goes wherever any copy goes.

### Platforms and sizes

Lay out by size class and measured size, never by idiom or orientation: iPhone Duo is `.phone` on both
displays, and its inner display ignores orientation. Every build is against an SDK of at least 27.3,
AskKit's floor, so the Duo draws the screen edge to edge and, on its side, puts the bars in the bar
strip at the side of the display.

**iPhone Duo's fold** is read with `reservedRegions(kind: .division, options: .includeInactive)`, which
finds it flat as well as bent. Flat is an inactive region and bent an active one, never a size: the
simulator reports 40 pt lying flat where Apple's guide has none (`AskFold.arranged`). The screen arranges
itself around it (`AskFoldArrangement`; its doc comments and the types they name carry each case and its
measurements):
- **Held like a book**, the fold runs top to bottom. The reader's chats take the leading pane
  (`AskChatsPane`), the conversation the trailing one, each as wide as its side, so the conversation
  lays out at compact width, as closed; the toolbar drops History, and the composer stays in the
  conversation's pane, not a host's slot. The open chat's wash of the accent is about 1.2:1, so its
  title is heavier too, carries a check under Differentiate Without Color and under Bold Text, and is
  heard as selected. Every row is one button, the open chat's disabled, and stays the same element
  while it lists the same chat, so the row the reader taps is the row that opens. Before the reader has
  a chat, a first screen with two halves takes both panes, what only informs leading and what to ask
  trailing (`AskFirstScreenArrangement.takesBothPanes`). The system reports the fold a frame late at
  launch, so where one is coming the screen stands in two even panes
  (`AskFoldArrangement.awaitingFold(width:)`), waiting on no clock. The panes keep to the width offered
  (`AskFoldPanes`): a stack grown to hold a conversation wider than its side would be centered and
  rebuild the screen without end.
- **With no room for two panes**, beside a host's sidebar or for a domain that keeps no chats, the
  conversation keeps to the trailing side of a bend, and flat takes the whole width.
- **Upright**, the fold runs across, and only the first screens move (`AskFoldSplit`): one with two
  halves parts at the fold, what only informs above and what to ask below, and one with none keeps
  clear of a bend. The keyboard slides the column up with its halves parted as they were. No arrangement
  applies at the accessibility sizes.
- **The conversation is one view in every arrangement.** Only the leading pane comes and goes, so
  opening or closing the device keeps the thread's scroll position and the composer's focus.

visionOS has no Liquid Glass API, not even the `Glass` type, so AskUI speaks `AskGlass` and answers with
`.glassBackgroundEffect()` there, set to `.implicit`. Every Ask surface sits in a window, already glass,
so it takes a fill, and glass of its own only out of a window, in a volume. Never put glass on glass,
nor imitate it with a `Material`: real glass follows the reader's transparency setting, and a
hand-rolled blur doesn't.

## 5. The house rules

Code comments cite these by number ("house rule 4"), so the numbers are fixed.

1. **The on-device model answers every turn it can, and Private Cloud Compute only the turns that need
   it. The reader gets no switch.** The tier is chosen once a turn, from one read of every tier's state:
   the device whenever it can serve, a question with a photo included, and Private Cloud Compute when
   it can't. A turn the device's window can't hold, after its own rollover, is handed over to Private
   Cloud Compute once. A Private Cloud Compute outage (unreachable, offline, rate-limited, timed out, over
   quota, or stopped by its context gate) hands the turn down once where a tier below can serve; with
   nowhere to hand it, it is the turn's error, which Try Again retries, though a spent quota is asked
   nothing until its reset. Refusals, ungrounded answers and requests or photos the model can't take
   are never handed on, and the caption names the tier answering.

   *Why:* Apple's "Adding server-side intelligence with Private Cloud Compute": "Start with the
   on-device model … If you determine your feature needs more reasoning capability or context size, then
   use PCC." The device has no limit; Private Cloud Compute has a limit per day, which belongs to the
   iCloud account and which readers were reaching. The device reads photos too
   ("Analyzing images with multimodal prompting": "Perform image analysis with the on-device model
   first"), so a photo needs nothing more. A reader shouldn't see an error while the other model could
   answer, and a turn the device can't hold is one the larger window can. A toggle would be a second,
   contradictory answer to what the engine decides every turn.
2. **By default, an answer with no retrieval behind it is never shown.** Grounded is judged one way: the
   model called a tool, the app searched for it, or, on a follow-up, the turn read rows or its prose
   names a row the thread has read. What becomes of a turn that isn't is the domain's grounding policy,
   one for its life (`AskDomain.grounding`):
   - **`.retrieval`**, the default: prose shows only once the turn is grounded. An ungrounded answer on a
     fresh or seeded session gets the grounded retry; an ungrounded follow-up on a kept conversation fails, with
     coaching.
   - **`.toolCall`**: the same without the retry, so an ungrounded answer on a fresh session fails at
     once, with coaching.
   - **`.notRequired`**: prose draws from the first token, and every answer is kept, recording in
     `AskAnswer.grounding` what grounded it, or that nothing did (`AskGrounding.nothing`).

   On every tier where the profile applies (`AskToolCallingProfile`: a session with a tool to call, on a
   model that calls tools), under `.retrieval` and `.toolCall`, a request on a session that has read
   nothing has to call a tool before it writes, so its answer is grounded as it is written, and a
   follow-up on a session that holds the thread's rows is held to no call, its model deciding whether
   to call, and is asked again with a call when it calls nothing and its prose names none of them; the
   grounded retry and the coaching are what a session that can't be held to a call gets
   ([retrieval before the answer](#tiers-and-the-seam)). The profile is Apple's `RecipeDynamicProfile`
   ("Expanding generation with tool calling"), which names no tier, built on each tier's model as
   Origami's `OrchestratorProfile` builds every mode from one profile. A guardrail verdict is final
   under every policy: a refusal shows as one, never retried.

   *Why:* an answer about the reader's own things that didn't read them is invented, and reads exactly
   like a real one: hence `.retrieval`, the default, for a domain over the reader's data, and `.toolCall`
   for one whose tools answer every question worth answering, with no search to plan. Either would fail
   every answer given from the conversation alone, "thanks" included, in a domain whose answers needn't
   rest on the reader's data, such as an assistant whose tools convert or act. `.notRequired` keeps
   those, guarded by attribution: under an answer nothing grounded, AskKit says "Not from this app's
   data" where the evidence line would count what it read. Through `AskDomain.evidence(for:)` a domain
   rewords that line (`AskEvidencePresentation.line`) or, where it attributes its answers another way,
   leaves it out (`.hidden`). The policy is the domain's, never the question's: chosen from the
   question's words, it would be a host's word list deciding what is kept after generation (rule 7), and
   what grounds a turn is the session's tools, fixed for its life (rule 6).
3. **Instructions are the host's and as few as the task needs, and so are a session's tools. Everything
   the reader or a tool wrote is data.** A domain's instructions are as minimal as possible,
   on both tiers: measured on Private Cloud Compute, three sentences grounded 3 of 3 runs and
   about 1,100 words 0 of 3. Three paragraphs is the ceiling, not the target: instructions past it, the
   tool groups' paragraph included, are a domain mistake the engine logs once a process. AskKit opens
   them only with Apple's sentences for the person's locale and the answer's language, which don't
   count, and ends them with the sentences of the tool groups the session keeps, as one paragraph: each
   optional, one short imperative sentence for what its tools' descriptions can't say. On device a
   session holds at most five tools: a domain declares its tools in groups (`AskDomain.toolGroups(_:)`,
   [Writing a domain's tools](#writing-a-domains-tools)), and the engine keeps the first and each later
   one that fits, in the order declared, a group's sentence going with its tools; a group left out is a
   domain mistake. Mappings, such as which word means which category, live in `@Guide`s and tool
   descriptions, which the model reads as it uses them, and those are short phrases. The reader's words
   are clamped, redacted, neutered and fenced. The engine fences, redacts and neuters the rows the
   grounded retry searches; a host's tools clamp and neuter theirs, field by field through
   `AskPrompt.clamp`, in no fence of their own. The answer is stripped of links before it is rendered
   ([Prompts and fences](#prompts-and-fences)). The prose's only links are AskKit's: where it names a
   row the turn read, a token of AskKit's own that opens that row through the host's opener, so
   nothing the model wrote becomes a destination. The pick and an order's form ([An order](#an-order))
   are AskKit's words with the host's ids and guides, on sessions of their own with no tools. So the
   chat can offer forty actions without one of them being a tool definition in its prompt.

   *Why:* long instructions drown the one that matters, such as to search first, and text the host didn't
   write must never be able to speak as the host. Apple's "Managing the context window": "Provide only
   the information the model needs for the specific task. Avoid lengthy background information,
   policies, or unnecessary context. Reduce prompts to no more than three paragraphs in length", "Limit
   tool descriptions and `@Guide` annotations to short phrases", and "Provide no more than three to five
   tools per request", since every tool's definition rides every request: ten took 1,898 of the
   on-device window's 8,192 tokens. Its `Instructions` page: "Write shorter instructions to save tokens.
   Provide only the information necessary to perform the task. Use concise and imperative language …
   Aim for one to three paragraphs instead of including a significant amount of background
   information, policy, or extra content." A sentence and the tools it names come and go together, as
   in Apple's own bundles (rule 6): a sentence naming a tool the session lacks has the model call a
   tool the runtime doesn't have, and the engine logs a domain's instructions or `promptPrefix` that
   name one.
4. **Nothing animates on tokens or tool payloads.** Layout's only animation keys are `AskStage`, the
   keyboard's coming and going, and the photo waiting over the composer, for which the first screen's column
   moves up, all on one animation (`AskStage.animation`, the keyboard's own spring), though a reader's tap
   may animate its own change, as New Chat takes the thread away in one piece. Glass that comes and goes
   (the jump pill, the two banners) animates on its own show flag, on `AskStage.animation` in its own glass
   group, moving no other frame. The reveal paints ink over text already laid out and never holds text back.
   What an answer brings besides words arrives once, without moving a frame: tiles only through
   `AskTileGrid`, a late picture only through `AskPictureArrival`, the rest through `askArrival`. The wait
   row shows the turn's real tool events, never an invented delay; a tool event animates only a new phrase
   there, a 0.2 s cross-fade in a row that reserves both its lines from its first frame.

   *Why:* a stream produces about thirty snapshots a second, and a layout animation keyed to any of them
   re-runs the whole thread as often while the reader is trying to read it.
5. **Nothing shown is taken back.** A failure renders beneath whatever prose the turn had drawn, a
   stopped turn keeps its text as its answer, and the deadline truncates an answer rather than wiping it.
   Tiles appear only once chosen, never as tiles of everything read, and a turn from an ended chat writes
   nothing into the next. *The one exception:* a hand-down, a hand-over or a rollover asks the question again from the
   start and clears the prose already drawn, grounded or not (`AskTurnEvent.restarted`): kept, it would
   be swapped out under the reader's eyes at the new attempt's first words, and a Stop before them would
   keep half an answer from a thrown-away attempt. The exception takes prose back only with time left for
   those first words (`AskEngine.restartFloor`); with less, the failure renders beneath the prose
   instead. The grounded retry reports `.restarted` too but takes nothing back: it runs only under
   `.retrieval`, which never draws ungrounded prose. A card's buttons, and AskKit's line over them, go once
   the reader has answered: they say what can still be done, not what was said. An undone card says so in
   place of what it did, since that is no longer so, and an undo that came to nothing says why under it.

   *Why:* text that changes or vanishes while someone reads it teaches them to trust nothing on screen.
6. **A session's tool set is fixed for its life, and a warm session only ever starts a new session.
   The engine may seed a session before its first request, and never edits one that has answered.** So
   anything that changes per turn reaches the tools through a stable object, as the wait row's listener
   is swapped inside `AskActivityRelay`. The reply shape is the domain's for its life
   (`AskDomain.replyShape`), so it never changes under a session either. A prewarmed session is taken
   only by a question that starts a new session on the same tier, and none is built beside a kept
   conversation that can go on, whose own session is warmed with its next follow-up's opening instead;
   one that can't is replaced by a seeded warm, built when the turn that needs it ends, when a thread is
   restored, or as the draft begins. A seed (`AskSession.seed(_:)`) writes the thread's record into a
   session just built; a session that has answered goes on from its own transcript, or is replaced by a
   seeded one. **The tool set is chosen per session, by tier and conversation, never per turn:** the
   engine takes the domain's tool groups for the session's tier, less the conversation-only ones outside
   a conversation, held on device to Apple's five (rule 3), as it builds the session, with the
   instructions that name them. An order is therefore read ahead of the session and not by giving it other
   tools: the pick and the form each have a session with no tools, built for one request and dropped.

   *Why:* the session caches its prefix (instructions, tool definitions, the reply schema,
   `promptPrefix`), and changing any of it throws the cache away. Apple's "Optimizing key-value caching
   in language model sessions": "define your instructions and tools up front, and don't change them over
   the lifetime of the session", since "Adding or removing tools midsession changes the token sequence
   at the beginning of the transcript, which invalidates the cached values for all of the entries after
   that point", and a switch of profile "typically changes the entire prefix … treat it as a deliberate
   reset". So the set is chosen where a session starts anyway, on a new tier or for a turn apart from
   the thread, as Apple's Origami sample bundles a sentence with its tools (its coach's instructions
   say to "call the movePhotoToStep tool" beside that tool) and offers origami's bundle only for an
   origami project, from the app's state, never from the reader's words. A replacement's cache is its seed, which
   a session built at the question prefills between the question and its first token: "The session
   starts without a KV cache, so the model reprocesses the full transcript on the first call to
   `respond(to:options:)` or `prewarm(promptPrefix:)`" ("Optimizing key-value caching in language model
   sessions", *Restore sessions from saved transcripts*). Built, seeded and prewarmed as the turn
   that needs it ends, while the reader reads, it is cached before a question Apple puts "at least one
   to two seconds in the future"; and a kept session is warmed rather than a second built beside it,
   which would be thrown away. A transcript edited under a session
   that has answered loses that cache from the edit on, and races the SDK's own rollback of a stopped
   exchange: a transcript set before the rollback was rolled back with it in one trial of three (#145),
   so the put-back that did so waited for it, 10 ms at a time. A seed costs no cache, there being none
   yet.
7. **Every user-facing string ships in all 25 languages, and the model's question kind decides.** Each
   carries English and all 24 translations before it is pushed, except `AskPrivateCloudCard`'s
   diagnostics rows, developer copy shown only where diagnostics are on, in English `Text(verbatim:)`:
   "Ask eval" is a term of art, and translating it would be false precision. The `questionKind` the model
   returned decides whether an answer shows tiles; a host's English keyword lists may steer the prompt
   before generation, but decide nothing after it. The model tells an order from a question too, and chooses
   its action. Code only checks what the model wrote against what the reader did. A request that is the
   app's own title for a card, all of it, needs no telling: that is the host's text in the reader's
   language, and no list of words ([An order by its title](#an-order-by-its-title)).

   *Why:* a rule written as an English word list silently stops working in the other 24 languages.
8. **Reduce Motion has an answer in every animation, VoiceOver hears every terminal state, and Dynamic
   Type scales the marks.**

   *Why:* a reader who can't watch the reveal, can't see the screen or reads at a large size is owed the
   same answer, the same ending and the same controls.

## 6. Rejected designs

Each is the obvious thing to try, ruled out for the reason given.

- **The send circle in the spectrum's gradient**, to 0.8.1: with a spectrum set, the circle was a
  gradient of it whatever it did, so every app passing `.aurora` had a blue-to-violet circle by its
  theme's accent. It stood out too much: the one control a reader comes back to was the loudest thing on
  the screen, under every theme. The circle wears the accent, and only while it sends or stops ([the
  circle](#the-composer-and-the-keyboard)).

- **Pinning the newest question to the top of the screen, with space held open below it for the answer.**
  Sized from the turn's measured height, the space hung on a measurement one layout pass late, so the
  question was clamped back down; held on the turn's own row, it changed the layout above the question
  mid-animation on a device, moving the thread twice for one question. It is anchored at its foot
  instead.
- **`.defaultScrollAnchor(.bottom, for: .sizeChanges)` as the follow, or for a tab bar opening.** It was first
  turned down because, instrumented, it never moved the thread: an answer grew the content from 713 to
  1,039 pt, and the offset didn't change. On an iPhone 18 Pro simulator with iOS 27.3 it does move it, and too
  much. The role covers "when the scroll view's content or container size changes", so it takes a reader at
  the end up with the tab bar, which is wanted, and also 189 pt up with the keyboard, and 395 pt down the
  rows they open in the last answer, which are to open in place. It cuts into the glide too: the third
  question asked came to rest 140 pt short of its end. SwiftUI has no role for the container alone. The follow
  and the tab bar's rise are each a glide of the screen's own, and the keyboard's is a scroll target
  (`AskKeyboardScrollTarget`). A chat that is opening has the anchor, until it has opened.
- **An animated `scrollTo` as the follow**, to 0.9.2, under `withAnimation` with an ease-out of 0.25 s. It
  doesn't survive its content changing size on the way, which is what an answer does: its tiles grew the
  thread 273 pt, its follow-ups 116 pt more 50 ms later, and the thread stood still, still `.animating`,
  until a check 500 ms after the growth put it at its foot in one frame, 389 pt. The check, and setting
  aside the steps a re-aimed animation took back up the thread, were patches on that. Neither
  `ScrollPosition`'s pages nor `ScrollViewProxy`'s say what an animated scroll does as its content grows.
- **Measuring the first screen's column to choose its scroll anchors.** The scroll geometry
  (`containerSize` minus `contentInsets`) swung from 618 to 414 to 466 pt, settling on the content's own
  height, since the scroll view sizes to its content. A `GeometryReader` around the scroll view gave a
  steady 670 pt, keyboard up or down, but defeated the scroll view's keyboard avoidance, making a clipped
  disclosure unreachable. Left alone, the scroll view insets itself correctly, two `defaultScrollAnchor`s
  say where a column opens and where one that fits stands, and `AskKeyboardScrollTarget` where it goes
  with the keyboard.
- **Closing the first screen's column up for the keyboard**, to 0.9.2: the sentence and the caveat went and
  the gaps closed from 16 to 10 pt, so the mark and the headline stayed in sight on a tall phone. It was five
  clocks: the keyboard's for the scroll view, SwiftUI's for the column inside it, and one each for the copy
  going, the composer's rise and the swap to the thread. The suggestions reached half-way about 130 ms after
  the composer did. On the keyboard's own spring, SwiftUI's layout inside the scroll view still started two
  to three frames late.
- **`scrollDismissesKeyboard(.interactively)`.** Twice it left the keyboard stopped half-way down, focus
  still on and nothing able to raise it, in a state that survived relaunching the app and rebooting the
  simulator and cleared only by erasing the simulator; one of the two was New Chat building the first
  screen already scrolled to its end under a raised keyboard. The cause wasn't established. New Chat builds
  that screen again now, and with the keyboard put away as a tap does it has come down clean every time.
- **A `.hard` top scroll edge effect on the iOS thread.** Apple's guidance names a style only where the
  automatic one doesn't suit, and SDK 27's automatic style is made for a thread passing under a
  navigation bar. Side by side on SDK 27, `.hard` ghosts a little less at rest as an accent-colored
  question passes behind the bar, and is no more opaque in motion; the bar's brightness is its glass
  sampling the content under it, which no style changes. The question bubble was glass then, and the
  bar's glass can't sample glass. It is a fill of the accent now (`AskQuestionBubble`), since glass
  belongs to the navigation layer and a question is content.
- **`.submitLabel(.send)` on the composer.** On a vertical-axis field the software keyboard's Return
  never fires `onSubmit`, so a key labelled "send" inserts a newline.
- **A text view of AskKit's own for the composer's field (`UIViewRepresentable`, `NSViewRepresentable`),
  to see an input method's marked text.** It would see it, but give up what SwiftUI's `TextField` gives
  the composer: the focus binding, which SwiftUI clears as the field resigns (`AskKeyboard`), and
  VoiceOver's (`@AccessibilityFocusState`); the growth from one line to four; the words' hierarchical
  style on glass (`AskGlassForeground`); the field's VoiceOver and Voice Control labels and its
  `ask.field` identifier. And it would be two text views, UIKit's and AppKit's. Instead, the composer
  asks UIKit and AppKit for the marked text as a Return comes in (`AskMarkedText`).
- **A placeholder in the composer's field**, the host's hint drawn while the field is empty. It is
  words the reader didn't type, in the place their own go, and an empty field asks for a question by
  being empty, while the first screen's headline and sentence say what Ask is about. VoiceOver still
  hears the hint, as the field's (`AskBrand.help`).
- **The keyboard toolbar (`placement: .keyboard`) for Done.** On SDK 27 it is a floating capsule in the
  composer's band, on top of the send button.
- **A turning conic gradient for the spectrum's glow**, a ring of its colors blurred behind the composer.
  It read as a loading wheel. Moving by angle, on a capsule about seven times as wide as tall it raced
  round the ends and crawled along the sides. And blur was its only softness, so on white it smudged.
- **Edge Light, a glow in the composer's rim lit only while a turn was in flight**: a crisp line of the
  colors with a close bloom and a wide one, behind the glass, running round from the send circle at the
  send and drawing back into the rim at the end. On white its first cut was too faint to read as a
  border.
- **The Glass Rod, a clear glass tube of the spectrum's colors round the composer's rim**, in 0.1.0. One
  Metal shader cast each point across the rim into a tube about 6 pt across, with a prism fringe, a
  highlight and a soft glow past it, the colors placed by length round the rim; it stood still at rest,
  to mark the field as the place to type, and drifted while a turn was in flight. A colored outline round
  the field was too distracting; the composer was better without it. It went, taking AskUI's only Metal
  shader and the Metal Toolchain every build needed for it. The composer is plain glass in the accent's
  tint, and the spectrum is on the caret alone.
- **A view builder for the accessory button.** It would add a sixth type parameter to an `AskScreen` that
  already spells five, across the modifiers that set its views, and every host without an accessory
  button would pay for it in its declarations. The button is always a bare glyph on the composer's glass,
  so `AskComposerAccessory` takes the glyph, the words and the action as a value.
- **A closure in the openers** (`AskItemOpenAction { id in … }`). A closure never compares equal, so
  each one written to `askItemOpener` redrew every bank of tiles in the thread, and a struct wrapping one
  compares no better. The action holds an object, equal while it is the same one: the host's
  `AskItemRouter` or `AskHandOffRouter`, or AskKit's, which `askItemDestination` and
  `askItemOpener(for:perform:)` keep for the modifier's life and hand the host's newest closure.
- **A pacing buffer for the reveal**, releasing characters at a steady rate to smooth a bursty stream. It
  delays the tail of every burst, so the reader waits for text that has already arrived. The reveal draws
  text where and when it arrives instead; within a chunk the ink crosses the words at 5 ms a character
  (`AskArrivals.staggerPerCharacter`), the on-device model's measured writing rate.
- **An `AttributedStringKey` to stamp the reveal's chunks.** It fails silently: every run reaches the
  renderer unstamped, the finished answer looks perfect and the drawing-in is gone, and a self-keyed
  attribute fails the same way. `Text.customAttribute` on each piece carries a stamp into `Text.Layout`,
  the pieces joined by string interpolation, a `"%@%@"` key set not to translate (joined by the
  deprecated `+`, they keep their stamps too). Measured on SDK 27;
  `AskRevealRenderTests.theStampReachesTheLayout` catches a regression.
- **A per-domain reply schema (`DynamicGenerationSchema`).** It would give each host its own question
  kinds, at the cost of typed `PartiallyGenerated` streaming. `AskReply`'s vocabulary is static instead:
  eleven kinds drawn from real hosts, which each domain narrows. A domain whose answers never show tiles
  chooses a second, equally static schema, `AskProseReply` (`AskDomain.replyShape`): two shapes fixed
  when AskKit compiles, each streamed typed.
- **`LocalizedStringResource?` as the return type of `AskDomain.phrase(for:)`.** It would hand the lookup
  to AskKit, and break every conformance, for a hazard one doc line closes: a domain in a Swift package
  resolves with `bundle: #bundle`, since a bare `String(localized:)` there searches the host app's main
  bundle and silently returns the key in every language but English. `basis(for:)`, `perform(_:)` and
  `evidence(for:)`'s `.line` return resolved lines for the same reason.
- **The session's running token total for rollover.** See
  [Continuation](#continuation-tail-referent-recap-rollover).
- **One tool that offers any of the app's actions**, its argument an id from the list. A session's tools are an offer
  the model weighs against answering, beside the tools it reads with. With 40 actions the right card came up for 55 to
  80% of orders by language, against 74 to 100% with the pick. A tool that takes the order in the reader's words and
  then runs the pick came to 60 to 87%: the model still has to call it. And the tools put a card under 44 of 600
  plain questions, where the pick put one under 2.
- **A flag in the pick for "they asked for more than one thing".** The model raised it for one lone order in six in
  German and Japanese. Asked for the second action by its id, or none, it is right about nearly all of them.
- **A second reading of what the first took for a question about an action.** The pick often names an action beside
  `question`, at no cost, and an order it misses can be one of those. On the demo's list with a few actions more, in
  the same three languages, it named one for 22 of 48 plain questions, and each would have waited 0.6 s longer. Of the
  10 orders that were read as questions it would have found one at most: for 5 the pick named no action, and the
  second reading took 4 of the others for questions too. And it would have offered the action to 3 of 18 who only asked
  whether or how something can be done.
- **`GenerationOptions(toolCallingMode: .required)` on a first request.** The model must call a tool at
  every step of such a request, so it never answers: it calls the search again and again until the turn's
  deadline. Only a session built
  from a profile can switch the mode inside a request, after its first call (`AskToolCallingProfile`).
- **Retrieving the rows before the model asks, and putting them in its first prompt** (search-first).
  "Managing the context window", *Use tool calling efficiently*: "Skip tool calling when you don't need
  the model to make decisions. If the model always needs specific information, retrieve it directly and
  include it in your prompt rather than relying on tool calling." Here the model makes the decision,
  what to search for, and on device it copies rows it meets with no answer of its own before them
  (#114), which is why the grounded retry's re-ask, which carries the app's rows, has the stopped answer
  put back before it. A first request held to a tool call (`AskToolCallingProfile`) meets its rows as
  that call's output. The grounded retry stays as the fallback for a session that can't be held to a call, and it is the section's other half: "When
  you need the model to generate tool arguments, consider asking the model to generate those in one
  session, execute the tool in your code, then have the model process the tool's output in a new
  session."
- **Persisting the session's transcript across a relaunch**, to resume from it (`Transcript` is
  `Codable`; `LanguageModelSession.init(model:tools:transcript:)`: "Creates a session that resumes from
  an existing transcript"). The transcript holds the tools' outputs, so a relaunched thread would answer
  a next-morning "is it still on loan?" from yesterday's rows: grounded by the letter of house rule 2,
  and wrong in fact. Nor would it be faster: "Optimizing key-value caching in language model sessions",
  *Restore sessions from saved transcripts*: "The session starts without a KV cache, so the model
  reprocesses the full transcript on the first call to `respond(to:options:)` or
  `prewarm(promptPrefix:)`." AskKit keeps the rows with the process and persists the reply's fields
  instead: a restored thread seeds its tail with no rows (`AskEngine.resume(from:)`), so its first
  follow-up calls a tool and reads today's.
- **`UserDefaults.standard.bool(forKey:)` for the park's launch argument.** It also reads a value an
  earlier run persisted, so a flag left in a simulator's defaults would unpark every later run on it.
  `AskDevelopmentPark` reads the argument domain alone.

## 7. Glossary

Each term has one meaning in AskKit's docs and comments; a comment using it otherwise is a bug.

- **action**: one thing an app can do (`AskAction`), written once with its check, its line and its undo, and
  run by a button, an App Intent or a card. What a card offers is a **proposal**, whether or not an action
  made it.
- **order**: a request to do something, not to be told something. In a domain with actions, code takes it to a card
  ([An order](#an-order)).
- **kind**, of a request: an order, one for the app to go and look, a report for it to write down, or a question, on
  how to do something or on anything else. A form of its own tells it ahead of everything (`AskKindForm`). Not a question's kind
  (`AskQuestionKind`), which the session writes with its answer.
- **pick**: the generation that says which of the app's actions an order is for, ahead of the session
  (`AskPicker`). Its **check** is a second, shorter one that looks at the order again beside what the app can't do
  (`AskPickCheck`), and its **second reading** goes by the app's sections, where the list is long
  (`AskPartPicker`). Not "Another pick", which asks a question again, nor the question kind `pick`.
- **choices**: the actions an order is offered as where its two readings differ (`AskAnswer.choices`,
  `AskActionChoices`).
- **further changes**: what one request asks for besides its first change (`AskFurtherChanges`): those that come one turn
  at a time, and those left out.
- **bank**: chips laid out together (`AskChipRow`), the first screen's starters on glass in their own
  container and the thread's follow-ups and coaching on fills, or the tiles under an answer
  (`AskTileGrid`). Each tile is the host's view; the bank is AskKit's.
- **bar strip**: iPhone Duo's column along a side of the display, where the system lays out the tab bar
  and the navigation bar's items (`AskBarStripReader`). The keyboard shortens it, and it reports
  `.bottomBar` as the tab bar's placement.
- **bare button**: a button that draws its label and nothing behind it: a glyph on glass, a line of
  caption text, or a chip whose capsule lies outside the button. It says for itself what a system
  control says on its own (`AskBareButton.swift`, [Accessibility](#accessibility)).
- **chunk**: a stretch of an answer's prose that arrived in one snapshot (`AskRevealChunk`), drawn in as
  a unit.
- **coaching**: the two starters offered under a refused or ungrounded failure, as a way forward.
- **cover**, **covered**: an item pushed over the Ask screen covers it, taking the face out of
  the slot (`AskComposerSlotCover`); switching tabs doesn't.
- **domain**: the host's `AskDomain`: the tools a session offers the model, its instructions and copy,
  and which answers are kept. One over the reader's own rows names its `Row`; one without takes the
  stand-in, `AskNoRow`.
- **evidence line**: the line under an answer saying what it stood on (`AskEvidenceLine`): AskKit's
  count of rows read, the domain's own words, or "Not from this app's data" where nothing grounded it
  (`AskDomain.evidence(for:)`).
- **face**: the composer's one-line stand-in in the slot: the draft, the accessory button and the send. A
  tap raises the screen's own composer.
- **first screen**: what the screen shows before the thread has a turn (`AskFirstScreen`), in three
  variants: ready, nothing to ask about, and can't serve.
- **follow**: the thread scrolling to keep its foot in view as the last turn grows (`AskScrollFollow`),
  only while the reader is at the foot and the growth is the thread's own.
- **foot**: the end of the last turn, not of the content: a 12 pt spacer sits below it. A reader within
  80 pt of it is at the foot.
- **grounded**: a turn whose model called a tool, whose app searched for it, or, on a follow-up, that
  read rows or whose prose names a row the thread has read. One test under every grounding policy.
- **grounded retry**: the app searching for a model whose answer on a fresh or seeded session read nothing, then
  asking again with the rows fenced as data (§2, step 8). Only under `.retrieval`, and on device only
  where a session can't be held to a tool call before it answers (**tool calling**).
- **grounding policy**: which answers the engine keeps, by what grounded them (`AskGroundingPolicy`):
  `.retrieval`, `.toolCall` or `.notRequired`, one per domain for its life (house rule 2).
- **hand-down**: a turn moved once from Private Cloud Compute to the on-device model after an outage,
  starting a new conversation that carries the tail ([The hand-down](#the-hand-down)).
- **hand-over**: a turn moved once from the on-device model to Private Cloud Compute because the
  device's window couldn't hold it, starting a new conversation that carries the tail ([The
  hand-down](#the-hand-down)).
- **ink**: what the reveal paints: glyphs already laid out, brought up from a blur (`AskRevealRenderer`).
- **making room**: a first screen sliding up whole with the keyboard, so what to ask stands over the
  composer, and the words that only inform fading where they no longer fit, with the mark in their place.
- **mark**: the host's glyph (`mark(_:)`, or `AskDefaultMark`), lit in the wait row and on the ready
  first screen, unlit on the other two.
- **mirror**: `AskModelStatus`, the main-actor copy of the seam's state that the screen reads: the next
  tier, why nothing can serve, and the quota. Until the seam publishes to it (`hasHeardFromSeam`) it
  knows nothing, yet reads as a tier serving.
- **nothing-to-ask action**: the nothing-to-ask screen's one button, its label and what it does
  (`AskNothingToAskAction`), which the host hands the screen. With none, that screen has no button.
- **origin**: where a question came from (`AskOrigin`, in AskUI): typed, a starter, a follow-up,
  prefilled, or Another pick (`.reroll`). It is the turn's, for the screen to draw and Try Again to
  re-ask by; the engine runs the turn by its **turn mode**.
- **park**: `AskDevelopmentPark`, which keeps development builds off Private Cloud Compute and the
  developer's quota. Not the **hold**, `AskInferenceHold`, which a host sets to keep the process off
  every model.
- **pane**: one side of the fold when the screen splits there (`AskFoldPanes`): the leading pane, which
  is the chats pane once the reader has a chat, or the conversation pane, trailing.
- **pill**: the "Jump to Latest" button (`AskJumpToLatestPill`).
- **proposal**: an action a tool or an order offers (`AskProposal`), which the app carries out, or hands to its own
  editor, only once the reader confirms its card, which in a conversation is the whole answer.
- **undo record**: what a card keeps of a change it made so it can be undone (`AskUndoRecord`): the host's
  undo value or the id of the file it is in, how often it was asked for, and why the last undo or redo came to
  nothing.
- **question kind**: what kind of question the model says it answered (`AskQuestionKind`), one of
  eleven words such as `count` and `pick`, which decides whether the answer shows tiles (house rule 7).
  A domain names its kinds by their static members (`questionKinds`); a chat file keeps each as its
  bare word.
- **reader**: the person using the host app, so "user" never has to mean the developer.
- **recap**: the fenced summary a session that can't be seeded starts with, or a seeded one's prompt
  holds for the exchanges its seed left out: the titles discussed and the last exchanges
  (`AskContinuation.recap`), marked in the thread by "Earlier in this chat is summarized".
- **record**: the thread's last three exchanges as the engine keeps them (`AskExchange`): each its prompt
  as sent, its reply as the reader was shown it, every field written, and, for the newest, the rows its
  tools read. The tail is the record as a recap tells it.
- **referent**: the titles of the rows an answer was about (`AskDomain.referent(from:)`). The next
  follow-up's "those" or "it" resolves against them.
- **reply reader**: `AskReplyReader`, the one code that reads a model's raw reply text, each snapshot
  and the reply a stream ended on, once, in `AskEngine`; everything after it trusts what it kept. A
  saved turn carries its stamp (`AskThreadEntry.replyReader`), and one without, from a build before
  it, is read once as the thread is read.
- **reply shape**: which of two static schemas a domain's turns ask the model to write
  (`AskReplyShape`): `.full`, `AskReply`, or `.prose`, `AskProseReply`, its answer and follow-ups alone,
  whose answers show no tiles. One per domain for its life.
- **residue**: what the reply's structure leaves in a field once the model loses its place in the
  reply: a closing mark, a brace or bracket, the next key, a control token or a code fence written as
  text (`AskReplyResidue`).
- **rests**, **raised**: the composer's two states under a host's slot: at rest, hidden while the face
  stands in (`askComposerRests`), and raised over the keyboard, or held up where none came.
- **reveal**: the drawing-in of an answer's prose as it streams, chunk by chunk (`AskRevealRenderer`,
  `AskArrivals`).
- **rollover**: a kept conversation replaced by a new session, seeded with what of the record fits, at
  its turn limit or a full window.
- **runaway**: an on-device generation that has lost its place in the reply: it closes a field with `」`
  or `,` where the reply closes it with `"`, then writes the reply's structure on as text until the answer
  cap, unless the engine stops it where it shows (`AskRunaway`).
- **seed**: the record written into a session the engine has just built, before its first request
  (`AskSession.seed(_:)`), so it goes on from the thread where the session it replaces couldn't.
- **seam**: `AskModelSeam`, the one owner of the process's model facts. `AppleModelSeam` implements it on
  Foundation Models.
- **setting**: one of the host's own on/off settings that Ask may offer to change (`AskSetting`), never
  the system's. Not the **settings card**, `AskPrivateCloudCard`, which a host shows in its settings.
- **settle**: a turn settles when it ends, with an answer, a failure or a stop; a chunk, once drawn
  (`AskArrivals.settle(forLength:)`).
- **spectrum**: a host's run of colors (`AskSpectrum`) that the caret wears in place of the accent.
- **Stage**: `AskStage`, the one animation key a turn can reach.
- **steer**: a prompt line that nudges the model without being the question: the domain's per-turn
  lines, a scope line, or "Another pick"'s list of what not to choose again (`AskTurnMode.reroll`).
- **tail**: the thread's last three exchanges, each an `AskThreadTail`: a question, its answer and the
  titles of the rows it showed. It outlives its session, and a relaunch.
- **tier**: which model serves a turn (`AskTier`): `.onDevice` wherever it can serve, or
  `.privateCloud`, chosen as the turn starts (house rule 1).
- **tool calling**: what a request asks of its model's tools (`AskGenerationRequest.requiresToolCall` and
  `maximumToolCalls`): on either tier, under `.retrieval` and `.toolCall`, required until the first call
  of a request on a session that has read nothing, then allowed, Apple's default, as on every other
  request, and on device off from a request's third call, no call past it running. Held only by a
  session built from `AskToolCallingProfile`.
- **turn mode**: how the engine runs a turn (`AskTurnMode`): `.conversation`, on the thread's kept
  conversation; `.reroll`, the same with Another pick's steer at temperature 0.8; or `.standalone`, a
  one-shot that neither reads nor replaces the kept conversation, such as a Siri intent's
  (`answerOnce(_:)`). The store asks a turn whose **origin** is `.reroll` as `.reroll`, every other as
  `.conversation`.
- **warm**: a session made ready ahead of the question that takes it (`AskEngine.prewarm()`): the kept
  session, prewarmed with its next follow-up's opening, or a new one, seeded with the record where the
  thread has one, as a turn ends, a chat is read back or the draft begins (house rule 6).

### Words kept to one meaning

- **slot**: only the tab bar's bottom accessory that holds the face (`askComposerSlot`).
- **accessory button**: only the one button before the composer's field (`AskComposerAccessory`).
- **wave**: only a group of an answer's pieces that come up in reading order from one start, 50 ms apart
  (`askArrival`): the tiles, the lines and cards beneath them, or the follow-ups.
- **fold**: only iPhone Duo's hinge. The bars **minimize**, the SDK's word.
- **overflow menu**: the toolbar's menu for items that don't fit.
- **bottom edge**: the bottom of the viewport.
- **merge**: in prose, only what settled chunks do in the reveal. Two copies of one chat made one are
  **joined** ([Persistence and history](#persistence-and-history)). Identifiers keep the word
  (`AskThreadArchive.merge`, `AskThreadEntry.merging`, `AskCollector.mergePayload`).
- **gate**: always named: the generation gate (`AskGenerationGate`), Private Cloud Compute's context
  gate, the push gate (`scripts/git-hooks/pre-push`), or a platform gate (an `#if` condition).
