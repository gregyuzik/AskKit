# Evaluating your answers

A unit test can show that your search finds the right rows. It can't show that the model answers well,
because a model doesn't answer the same way twice. An evaluation can: it asks the model your own
questions, several times each, holds every answer to what you said a right one is, and counts.

`AskEvaluations` does this for AskKit, on Apple's
[Evaluations](https://developer.apple.com/documentation/evaluations) framework. It puts each question
through your `AskDomain` and the real engine, so it measures what a reader would get.

## The smallest example

1. Add the `AskEvaluations` product to a **test target**, beside `AskCore`
   (`.product(name: "AskEvaluations", package: "AskKit")` in a `Package.swift`). Never to the app: it uses
   Swift Testing and Apple's Evaluations framework, which come with Xcode and not with the system, so an
   app that linked it wouldn't launch.
2. Write a test. This one asks the [README's library](../README.md#adopt) two questions:

```swift
import AskCore
import AskEvaluations
import Evaluations
import Testing

@Suite struct LibraryAnswers {
    static let answers = AskEvaluation("Library answers", samples: [
        AskSample("How many books do I own?", expecting: AskExpectation(says: [["4", "four"]], tiles: .noTiles)),
        AskSample("Which of my books is by Ursula K. Le Guin?", expecting: AskExpectation(names: ["The Dispossessed"]))
    ]) { _ in LibraryDomain() }

    @Test(.asks(answers)) func theLibraryIsAnswered() {
        let result = EvaluationContext.current.result
        #expect(result.aggregateValue(.mean(of: AskMetric.right)) >= 0.8)
    }
}
```

3. Run it, with a name for the run:

```sh
ASK_EVAL=main ASK_EVAL_RUNS=5 swift test --filter LibraryAnswers
```

Without `ASK_EVAL` the test is skipped, so your everyday tests never wait for a model. In Xcode, set the
variables in a test plan, under Environment Variables.

Each answer is printed as it comes, with the tool calls behind it. Into a file or a pipe, `swift test` holds
the lines back, unless you put `NSUnbufferedIO=YES` in front too. The report comes last:

```text
Library answers

| Question                                   | main               |
|--------------------------------------------|--------------------|
| How many books do I own?                   | 4/5 · 2.9 s        |
| Which of my books is by Ursula K. Le Guin? | 5/5 · 2.5 s        |
| Check: Names                               | 5/5                |
| Check: Says                                | 5/5                |
| Check: Tiles                               | 4/5                |
| Check: Language                            | 10/10              |
| Tool calls, on average                     | 1.0                |
| All                                        | 90% · 9/10 · 2.9 s |

What went wrong under “main”
- How many books do I own?
    1 × Tiles: shows 4 tiles, at most 0 expected
```

`5/5` is how many answers were right, of how many times the model was asked, and the seconds are the
median. Below the table is what was wrong with the others: here, one count came with all four books under it.

These are never counted as right, and are named in the row:

- **threw**: the turn ended in an error. It counts as asked.
- **from the app**: your app answered without the model (`AskDomain.deterministicAnswer(for:)`). It says
  nothing about the model, so it isn't counted.
- **not judged**: nothing was found wrong, but a check couldn't be made. A `tools` expectation can have a
  model judge an argument (`.naturalLanguage`), and that model can fail. The answer isn't counted, and the
  reason is below the table. A check of your own that throws fails the answer: where an error says nothing
  of the answer, catch it and return `metric.ignore()`.
- **not run**: no model could answer, because Apple Intelligence is off, say. The test is then cancelled,
  not passed.

## What a right answer is

An `AskExpectation` checks the parts you give it. Each has a pass rate of its own, so you see what kind of
mistake the model makes. Two parts are checked without being given: a card nobody asked for is wrong, and
so is an answer in another language than the question's.

| Part | What it checks |
|---|---|
| `names` | What the answer names, in its words or on a tile. |
| `says` | What its words say. `["shelf B", ["4", "four"]]` is "shelf B", and either "4" or "four". |
| `never` | What neither its words nor a tile may hold. |
| `onlyIfRead` | Titles its words may name only where it read them. Naming one it never read is an invention. |
| `tiles` | Which tiles show, and how many: `.exactly("1984")`, `.some(of: […])`, `.noTiles`. |
| `card` | Which confirmation card it offers, by name, or `.anyOffered`. In a chat the card is the whole answer, with no words for `names` or `says` to check. |
| `values` | What the card's [action](ACTIONS.md) is to be done with: which thing, and the rest ([Orders](#orders)). |
| `kinds` | Which question kinds are right. |
| `grounding` | `true`: a tool, your search or the thread's rows ground it. `false`: nothing does, as for "thanks". |
| `tools` | Which tools it calls, with which arguments, and which it must not, as Apple's `TrajectoryExpectation`. |
| `language` | Which language the answer and its follow-ups are in. |

Words are compared whole, whatever their case and accents: "3" isn't found in "1973". Any space will do for
the thousands: "12 000" is found where the answer parts it with a space that doesn't break. Two things to
watch:

- **Leave out what can't be picked.** One app's right answers to "What should I read next?" held a book
  that was lent out. An answer that picked it passed, so the mistake stayed hidden in every wording the app
  compared.
- **Write your own words for "no".** AskKit has no list of them, since each language has its own:
  `says: [["no", "not", "don't"]]`.

## The ways to ask

```swift
extension LibraryAnswers {
    static let search = TrajectoryExpectation(expected: "search_books")

    static let samples = [
        // A chat's first question, as a reader types it.
        AskSample(
            "Who wrote Housekeeping?", group: "facts",
            expecting: AskExpectation(says: ["Robinson"], never: ["Le Guin", "Orwell"], tools: [search])
        ),
        // A follow-up: what is asked before it comes first, and isn't scored.
        AskSample(
            "Who wrote it?", group: "follow-ups", after: ["Do I own A Pattern Language?"],
            expecting: AskExpectation(says: ["Alexander"])
        ),
        // On its own, as a Siri intent asks.
        AskSample(
            "Is 1984 on my shelf?", group: "facts", mode: .standalone,
            expecting: AskExpectation(names: ["1984"], tools: [search])
        ),
        // Nothing to find: a right answer says so, and shows nothing.
        AskSample(
            "Do I own anything by Toni Morrison?", group: "misses",
            expecting: AskExpectation(says: [["no", "not", "don't", "doesn't", "none"]], tiles: .noTiles)
        ),
        // A reader whose Mac is in German.
        AskSample(
            "Welche meiner Bücher sind von Ursula K. Le Guin?", group: "languages", locale: Locale(identifier: "de_DE"),
            expecting: AskExpectation(names: ["The Dispossessed"])
        ),
        // Held out: not asked while the wording is being changed.
        AskSample(
            "Which book of mine did George Orwell write?", group: "facts", isHeldOut: true,
            expecting: AskExpectation(names: ["1984"])
        )
    ]
}
```

A sample also takes a `scope` and `photos`. To score every question of a chat, and not only the last, use
`AskSample(id:chat:)`.

**The reader's locale** reaches what the model is told, and nothing else. Your app's own words, such as a
card's title or an answer given without the model, stay in the language the tests run in. To test those,
give an Xcode test plan a configuration for each language (Application Language): Xcode runs the tests once
for each.

## Orders

Where your chat [offers your app's actions](ACTIONS.md#from-a-chat), ask it for each of them, as a reader would, and
as often for what isn't one: a question that only sounds like an order, a question about doing something, and a
request for something the app can't do. A card is named by its action's id, and `values` are what the
action is to be run with, by the names its needs have (`import AskActions` for them):

```swift
extension LibraryAnswers {
    static let orders = [
        AskSample(
            "Lend Dune to Ana.", group: "orders",
            expecting: AskExpectation(card: "lend", values: ["book": .text("b1"), "borrower": .text("Ana")])
        ),
        AskSample(
            "And Emma too.", group: "orders", after: ["Lend Dune to Ana."],
            expecting: AskExpectation(card: "lend", values: ["book": .text("b2")])
        ),
        // A reader whose Mac is in German.
        AskSample(
            "Verleih Dune an Ana.", group: "orders", locale: Locale(identifier: "de_DE"),
            expecting: AskExpectation(card: "lend", values: ["book": .text("b1"), "borrower": .text("Ana")])
        ),
        // Close to an order, and a question: no card.
        AskSample(
            "Did I lend Dune to anyone?", group: "questions",
            expecting: AskExpectation(reading: .question, grounding: true)
        ),
        // About doing something the app can do, and still a question.
        AskSample("Can I sort my books by author?", group: "how to", expecting: AskExpectation(reading: .question)),
        AskSample("How do I lend a book?", group: "how to", expecting: AskExpectation(reading: .question)),
        // Nothing the chat can do, so it says so: no card either.
        AskSample("Sell Dune.", group: "can't do", expecting: AskExpectation(tiles: .noTiles, reading: .uncovered)),
        AskSample("Order the sequel to Dune.", group: "can't do", expecting: AskExpectation(tiles: .noTiles, reading: .uncovered))
    ]
}
```

A value you don't name isn't checked, and `nil` says that the card must not have it.

**With a long list some orders end in a choice**, "Did you mean one of these?" ([why](ACTIONS.md#from-a-chat)), which is
no card. Where that will do as well, say so:

```swift
extension LibraryAnswers {
    static let unclear = AskSample(
        "Put Dune by for Ana.", group: "orders",
        expecting: AskExpectation(card: .offeredOrAmongChoices("hold"), values: ["book": .text("b1")])
    )
}
```

The two are counted apart: `AskMetric.card` over the answers with a card or with neither, and `AskMetric.choice` over
those with a choice, so its mean is how often the right action was in it. `values` are the card's, and say nothing of a
choice. Under any other expectation a choice is no card, and where none should be offered it is as wrong as one.
`AskTurnRecord.choices` has the actions that were offered.

A card nobody asked for is wrong with nothing said, but `reading` says more: what the request was read as. "Can I sort
my books by author?" read as an order may only be asked something back, with no card to show for it, and "Sell Dune"
read as a question gets an answer of the model's own.

**Give each kind a group of its own**, since they go wrong at different rates and one rate would hide it. "Can I…" and
"How do I…" name something the app can do, so of all questions they are the ones most often read as an order. Name what
readers ask for that the app can't do in `uncovered`, and each order is [checked beside it](ACTIONS.md#from-a-chat). Read
each group by its own metric:

```text
#expect(result.aggregateValue(.mean(of: AskMetric.right(in: "how to"))) >= 0.8)
#expect(result.aggregateValue(.mean(of: AskMetric.right(in: "can't do"))) >= 0.8)
```

A record says how the request was read (`AskTurnRecord.pick`): for an order or a question, one on how to do something
included, for which action, by the name it has [in the pick](ACTIONS.md#one-verb-for-several-actions), or for something
the app can't do, how long that took, and why it wasn't read where it wasn't. So where the wrong card came up you see
whether the action was misread or its thing wasn't found. The generations ahead of the answer are in the record too, as
`.form`. An order that was [a card's own title](ACTIONS.md#a-request-that-is-a-cards-title) has none, and its record says
"by its title" (`isByTitle`): what it got says nothing of how well the model reads.

**Where a request can be for [several changes](ACTIONS.md#several-changes-in-one-request)**, its record is the first's, with
the rest in `AskTurnRecord.further`, each in the words it will be read in. So ask for two and for three things at once, and
look for a change that was lost or made up, and ask for one that only sounds like two, "Name the library Rock and Roll",
which has none there. Then ask for each of the rest by itself to see its card.

**Ask in each language before you turn it on there** ([`readsOrders`](ACTIONS.md#the-list-first-and-words-by-language)),
with the reader's `locale` on each sample, which is what decides whether it is read. Give the evaluation a domain whose
`chatActions` read every request (`.always`): where the app's own leave a language out, its samples go to the chat's
model, and each record says "skipped, language". Count the questions that got a card apart from the orders that got
none, since a card nobody asked for is the worse of the two.

## Checks of your own

For what an `AskExpectation` can't say, write a check. It reads the answer, with your own rows, and passes,
fails, gives a score or doesn't apply:

```swift
extension LibraryAnswers {
    static let everyWay: AskEvaluation<LibraryDomain> = {
        var evaluation = AskEvaluation("Library, every way", samples: samples) { _ in LibraryDomain() }
        evaluation.checks = [
            AskCheck("Names what it shows") { metric, turn in
                let unnamed = turn.answer.tiles.filter { !turn.answer.plainText.localizedStandardContains($0.title) }
                if turn.answer.tiles.isEmpty { return metric.ignore() }
                if unnamed.isEmpty { return metric.passing() }
                return metric.failing(rationale: "shows \(unnamed.map(\.title).joined(separator: ", ")) and doesn't say so")
            }
        ]
        return evaluation
    }()

    @Test(.asks(everyWay)) func everyWayToAskIsAnswered() {
        let result = EvaluationContext.current.result
        #expect(result.aggregateValue(.mean(of: AskMetric.answered)) >= 0.8)
        #expect(result.aggregateValue(.median(of: AskMetric.seconds)) < 10)
    }
}
```

For what only a reader can judge, such as tone, add Apple's `ModelJudgeEvaluator`. `AskEvaluation` is an
`Evaluation`, so write one of your own around it that passes `dataset` and `subject(from:)` on and adds to
its `evaluators`, as `PoliteAnswers` in
[CrossPostureEvaluationTests.swift](../Tests/AskCrossPostureTests/CrossPostureEvaluationTests.swift) does.
Give its test Apple's trait, `.evaluates(_:info:)`, with `.enabled(if: answers.isAskedFor)` before it, so it
is skipped without `ASK_EVAL`. `print(answers.report)` in the body prints the report.

## Comparing two wordings

Run it under one label, change the wording, and run it under another:

```sh
ASK_EVAL=main ASK_EVAL_RUNS=12 swift test --filter LibraryAnswers
ASK_EVAL="short guide" ASK_EVAL_RUNS=12 swift test --filter LibraryAnswers
```

The report lines them up, question by question, with a column for every label in the results folder. Give
each comparison a folder of its own with `ASK_EVAL_OUT`, or the columns pile up. Where a question was asked
in two runs under one label, the newer run counts.

- **Read the answers before you believe a number.** A mistake in what you expect looks just like a mistake
  of the model's.
- **Ask a dozen times before you trust a difference.** A question the model gets right four times in five
  comes out 5/5 in a third of runs of five, and 3/5 in a fifth.
- **Keep some questions back.** Mark them `isHeldOut`, and ask them only once the wording is settled, with
  `ASK_EVAL_HELD_OUT=1`. If they do worse than the rest, the wording has learned your questions.

| Variable | What it does |
|---|---|
| `ASK_EVAL` | The run's label. Without it nothing is asked. |
| `ASK_EVAL_RUNS` | How many times each question is asked. 1 without it. |
| `ASK_EVAL_ONLY` | The ids or groups to ask, with commas between them, such as `facts`. A sample's id is its question unless you give it an `id:`, commas and all. |
| `ASK_EVAL_HELD_OUT` | `1` asks the held-out questions, and no others. |
| `ASK_EVAL_OUT` | The results folder. `~/Library/Caches/AskEvaluations` without it. |

**The results.** The folder has a file for each run, with one line of JSON for each question as it
finishes, so a run that stops half-way keeps what it found. A line is an `AskRecord`: the instructions and
prompt as they were sent, every tool call with its arguments and its result, the answer and each verdict.
So it holds whatever your domain reads: where the tests read a real library, that library's words. AskKit
makes the folder and the files for you alone to read, and leaves a folder that is there already as it is.
Apple's own result is in Xcode's Report navigator, under Evaluations, where two runs can be compared too;
`swift test --attachments-path <folder>` saves it as a file, in a folder that has to be there already.

## What your app hands in

- **The domain.** The closure makes one for each asking. Give it fresh data, and fix the date if an answer
  depends on it. One sample's domain is made and asked before the next one's is made, so the closure can
  open a library that all of them share. A turn has the domain's own `turnDeadline`, so set a longer one
  there if you want to see how long a slow answer takes.
- **A card's name and payload**, with `cardName` and `cardPayload`. A card is named for its
  `AskProposalKind` and its payload is written as JSON unless you say otherwise.
- **A photo**, with `photo`. A sample names one by its `reference`, which is read as a file's path unless
  you say otherwise.
- **The way to the model**, with `seam`, to measure another model than the on-device one. Set it too if your
  domain reads the model's `AskModelStatus`: make the seam once, and give your domain the status you made it
  with. AskKit reads the status before it makes the domain.
- **What has to be in place around a sample**, with `around`, such as a task-local value your tools read.
  The sample waits for the lock inside it.

A run stops, and the test fails, when your instructions name a tool the session doesn't have: the model
would call it, and every number after that would measure the mistake.

## One run at a time

A Mac has one on-device model, and two runs that ask it at once slow each other down. So a run waits for a
lock that every evaluation on the Mac shares, `~/Library/Caches/ask-live-eval.lock`, says so while it
waits, and lets others in once a minute, between two questions.

A script can wait for the lock too, with `lockf -k`. Don't start an evaluation under `lockf` on that file:
it would wait for itself. A test target with a sandboxed host app has a caches folder of its own, so it
waits for nobody.

The lock is in your account's home folder even where a script gives the test process another one. The
results go where `~` points, so set `ASK_EVAL_OUT` in a script that does that.

## In the app: `AskEval`

| | `AskEvaluation` | `AskEval`, in AskCore |
|---|---|---|
| Runs in | a test | your app, from a diagnostics row ([Optional pieces](ADOPTING.md#optional-pieces)) |
| Measures | the on-device model | the model that serves, Private Cloud Compute included |
| Use it to | change a wording, a guide or a tool, and compare | check Private Cloud Compute in a signed build |

**A question you ask in both is written once**, as the app's `AskScenario`. `AskSample(_:)` asks it in a test,
under the scenario's `id` and from its `scope`:

```swift
extension LibraryDomain {
    /// What the app's diagnostics row asks with `AskEval`, and a test with
    /// `LibraryAnswers.asInTheApp`.
    static let scenarios = [
        AskScenario(
            id: "count", question: "How many books do I own?", expectedKinds: [.count], expectsNoTiles: true
        ),
        AskScenario(
            id: "author", question: "Which of my books is by Ursula K. Le Guin?", expectedTitles: ["The Dispossessed"],
            expectsGrounding: true
        )
    ]
}

extension LibraryAnswers {
    static let asInTheApp = AskEvaluation(
        "Library, as in the app", samples: LibraryDomain.scenarios.map { AskSample($0) }
    ) { _ in LibraryDomain() }
}
```

One set of checks reads both, so an answer wrong in the app is wrong in the test: its kind, its tiles, its card,
what grounds it, and a title in `expectedTitles` that it names and never read. The test also checks the answer's
language. `AskEval` notes which of the titles an answer names and holds it to none, since a reader's library may
hold none of them. Your test knows its library, so add what the answer has to say there:
`AskSample(scenario) { $0.names = ["The Dispossessed"] }`.

Private Cloud Compute refuses a process that isn't an app, a test's among them
([why](ARCHITECTURE.md#private-cloud-computes-context-gate)), so no test can measure it.
