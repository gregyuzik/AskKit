<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://github.com/gregyuzik/AskKit/raw/main/docs/images/icon-dark.png">
    <img src="docs/images/icon.png" width="128" height="128" alt="AskKit's icon: three glass speech bubbles receding on a pastel field, shading from cyan through violet to coral">
  </picture>
</p>

<h1 align="center">AskKit</h1>

<p align="center">
  <strong>An Ask screen for SwiftUI apps, on Apple's Foundation Models.</strong><br>
  Readers ask about your app's data in their own words, and get short answers grounded in what your tools return.
</p>

<p align="center">
  <a href="https://github.com/gregyuzik/AskKit/actions/workflows/ci.yml"><img src="https://github.com/gregyuzik/AskKit/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="Package.swift"><img src="https://img.shields.io/badge/Swift-6.4.2-F05138?logo=swift&amp;logoColor=white" alt="Swift 6.4.2"></a>
  <a href="Package.swift"><img src="https://img.shields.io/badge/platforms-iOS%2027.2%20%7C%20macOS%2027.2%20%7C%20visionOS%2027.2%20%7C%20tvOS%2027.2%20%7C%20watchOS%2027.2-blue" alt="Platforms: iOS 27.2, macOS 27.2, visionOS 27.2, tvOS 27.2, watchOS 27.2"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="License: MIT"></a>
</p>

<p align="center">
  <a href="#adopt">Adopt</a> ·
  <a href="docs/ADOPTING.md">Adopting guide</a> ·
  <a href="docs/ARCHITECTURE.md">Architecture</a> ·
  <a href="#try-the-demo">Demo</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://github.com/gregyuzik/AskKit/raw/main/docs/images/iphone-first-dark.png">
    <img src="docs/images/iphone-first.png" width="30%" alt="The first screen on iPhone: the Ask mark, &quot;Ask about your things&quot;, a sentence on what there is to ask about, three starter questions and the composer">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://github.com/gregyuzik/AskKit/raw/main/docs/images/iphone-answer-dark.png">
    <img src="docs/images/iphone-answer.png" width="30%" alt="An answer on iPhone: &quot;What records do I own?&quot;, answered in one sentence naming eight records, each name a link, with a tile for each, the evidence line &quot;From 8 items&quot; and follow-up questions">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://github.com/gregyuzik/AskKit/raw/main/docs/images/iphone-card-dark.png">
    <img src="docs/images/iphone-card.png" width="30%" alt="A proposal on iPhone: &quot;Remind me to water the plants at 6 PM&quot;, answered with a card offering Add Reminder and Not now">
  </picture>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://github.com/gregyuzik/AskKit/raw/main/docs/images/mac-dark.png">
    <img src="docs/images/mac.png" width="45%" alt="A conversation in a Mac window: &quot;What records do I own?&quot; answered with a tile for each of eight records, then &quot;Which one is the oldest?&quot; answered &quot;Kind of Blue is the oldest record you own, released in 1959&quot;, each name in the answers a link, with its tile, Another pick and two follow-up questions">
  </picture>
  <img src="docs/images/vision.png" width="52%" alt="The Ask screen in an Apple Vision Pro window: &quot;What clothes do I own?&quot; answered in one sentence naming seven clothes, each name an underlined link, with a tile for each, and two follow-up questions">
</p>

## What it is

AskKit is a harness and a screen over Apple's Foundation Models. Your app supplies one `AskDomain`: the
tools that read its data, a sentence or two of instructions, and its copy. AskKit supplies the rest: the
engine (`AskCore`), which picks the model, keeps the thread and holds each answer to your data, and the
SwiftUI screen (`AskUI`). It uses the framework as Apple documents it, and adds only what the framework
leaves to the app.

- **Answers that stand on your data.** By default an answer is shown only once a tool read something. A
  session that has read nothing calls your tool before it writes. Where a model still answers from
  nothing, the app runs your search and asks again.
- **Search included, for what is in Spotlight.** If your app files its items there, describe them once
  and AskKit brings the tool that finds them, by words and by meaning.
- **Both models, chosen for you.** The on-device model answers by default, photos included, and
  Private Cloud Compute only when a turn needs it: when the device can't serve, or a turn outgrows the
  device's window, which hands it over once. Its daily quota goes only to those turns, and the reader
  never has to choose.
- **Answers that open your rows.** Tiles show the rows an answer names, and the names in its prose are
  links to the same rows. One modifier pushes your page for either.
- **Actions the reader confirms.** A tool can propose an action, such as adding a reminder, that runs
  only once the reader taps yes. AskKit ships one for your app's own on/off settings.
- **Siri and Shortcuts.** `AskIntents` answers one question from an App Intent of yours, on a card with
  up to three of your rows.
- **The whole screen.** Streaming answers, a wait row that shows what the tools are doing, follow-ups,
  chat history, photos, a Mac menu and a settings card. The next question's session is made ready while
  the reader reads.
- **Every platform that shows it.** iPhone (iPhone Duo included), iPad, Mac and Apple Vision Pro, laid
  out by size class and measured size.
- **Every reader.** 25 languages, VoiceOver, Dynamic Type and Reduce Motion.
- **Answers you can measure.** `AskEvaluations` asks the model your own questions from your tests, on
  Apple's Evaluations framework, scores each answer, and compares one wording with another.
- **Private.** No dependencies, no analytics and no network requests of its own.

## Requirements

- **Toolchain:** Xcode 27.2 or later on an Apple silicon Mac, and Swift 6.4.2.
- **Deployment target:** 27.2 on every platform.
- **On the reader's device:** Apple Intelligence. Where no model can serve, the first screen says why.
- **Optional:** the [Private Cloud Compute entitlement](https://developer.apple.com/documentation/BundleResources/Entitlements/com.apple.developer.private-cloud-compute),
  which Apple grants to eligible developers on request. Without it, every question is answered on the
  device.

| Platform | The Ask screen | Builds |
|---|:---:|:---:|
| iOS and iPadOS, iPhone Duo included | ✓ | ✓ |
| macOS | ✓ | ✓ |
| visionOS | ✓ | ✓ |
| tvOS and watchOS | | ✓ |

The libraries build for tvOS and watchOS too, so a package your app shares with them can depend on
AskKit ([Platforms](docs/ADOPTING.md#platforms)).

## Install

In Xcode, choose File > Add Package Dependencies and enter this repository's URL. Or, in a `Package.swift`:

```swift
platforms: [.iOS("27.2"), .macOS("27.2"), .visionOS("27.2")],
dependencies: [.package(url: "https://github.com/gregyuzik/AskKit", from: "0.10.0")],
// and in the target that shows the screen:
dependencies: [.product(name: "AskCore", package: "AskKit"), .product(name: "AskUI", package: "AskKit")]
```

`AskUI` doesn't re-export `AskCore`, so a file that uses both imports both. AskKit is at 0.x, where a
minor version may break the API: [CHANGELOG.md](CHANGELOG.md) says what changed. For Enhanced Security,
versions and switching over AskKit's enums, see [docs/ADOPTING.md](docs/ADOPTING.md#install). Two more
products are optional: `AskIntents`, for an App Intent that asks
([Siri and Shortcuts](docs/ADOPTING.md#siri-and-shortcuts)), and `AskEvaluations`, for your test target
([docs/EVALUATING.md](docs/EVALUATING.md)).

## Adopt

Two steps get an app answering. The code is
[`ReadmeDomain.swift`](Tests/AskCrossPostureTests/ReadmeDomain.swift), which the package's tests
compile and run.

If your app's items are in Spotlight already, AskKit has the search, and step 1 is
[about 15 lines](docs/ADOPTING.md#searching-what-is-already-in-spotlight).

### 1. Implement `AskDomain`

The domain names its row, gives the model its tools and instructions, and runs the same search when
the model won't:

```swift
/// Everything about Ask that is this app's rather than AskKit's.
nonisolated struct LibraryDomain: AskDomain {
    typealias Row = Book
    typealias SearchArguments = BookQuery

    let brand = AskBrand(
        title: "Ask My Library",
        appDirectory: "MyLibrary",
        logSubsystem: "com.example.mylibrary",
        help: "Ask about your books",
        firstScreenHeadline: "Ask about your books",
        firstScreenSentence: "Find, count and compare what is on your shelves.",
        nothingToAskCopy: "Add a book to start asking.",
        disclosureSentence: "Questions are answered on this device.",
        scopeCaveat: "Ask reads only your library. It can't search the web, and it can be wrong."
    )

    func overview() async -> AskOverview {
        let count = Book.shelf.count
        return AskOverview(scopes: [AskOverview.Scope(id: "books", name: "books", count: count)], total: count)
    }

    func makeTools(_ context: AskToolContext<Book>) -> [any Tool] {
        [SearchBooks(context: context)]
    }

    func instructions(tier: AskTier, isConversation: Bool, answerLanguage: String?) -> String {
        // In English, naming no language: AskKit adds Apple's sentences for the locale and the language.
        "Answer questions about the books one person owns. Call search_books first, and name only titles it returns."
    }

    func search(_ arguments: BookQuery, context: AskToolContext<Book>) async throws -> String {
        try await SearchBooks(context: context).call(arguments: arguments)
    }

    // Optional. Without it the first screen has its copy and the composer, and no chips.
    func starters(overview: AskOverview, window: Int) -> [AskStarter] {
        [AskStarter(text: "How many books do I own?"), AskStarter(text: "Which of my books is by Ursula K. Le Guin?")]
    }
}
```

<details>
<summary>The row, the search's arguments and the tool</summary>

```swift
import AskCore
import Foundation
import FoundationModels

/// One book on the reader's shelf. Every type here is `nonisolated`, because
/// AskKit uses them off the main actor.
nonisolated struct Book: AskRow {
    let id: String
    let title: String
    let author: String

    var displayTitle: String { title }

    /// Stands in for the app's own store.
    static let shelf = [
        Book(id: "b1", title: "The Dispossessed", author: "Ursula K. Le Guin"),
        Book(id: "b2", title: "Housekeeping", author: "Marilynne Robinson"),
        Book(id: "b3", title: "A Pattern Language", author: "Christopher Alexander"),
        Book(id: "b4", title: "1984", author: "George Orwell")
    ]
}

/// The search's arguments: the model fills them in, or the app for the grounded retry. A list, so a
/// question about several books searches once, not once for each.
@Generable
nonisolated struct BookQuery: Sendable {
    @Guide(description: "Titles or authors from the question, one short, literal entry for each book to find.", .maximumCount(8))
    var queries: [String]
}

/// The one lookup: the model's tool, and the grounded retry's search.
nonisolated struct SearchBooks: Tool {
    let name = "search_books"
    let description = "Search the reader's books by a title or an author. Call this before answering anything about what they own."

    let context: AskToolContext<Book>

    // `@concurrent`, or the lookup runs on its caller's actor.
    @concurrent func call(arguments: BookQuery) async throws -> String {
        // Notes the call, finishes it however the lookup ends, then reports what it read.
        await context.withToolCall(.searching(scope: nil)) { collector in
            // A one-letter word, such as "a" or "I", names nothing to look for.
            let asked = arguments.queries.map { Self.words($0).filter { $0.count > 1 } }.filter { !$0.isEmpty }
            // A book needs every word of one entry, so a question's "the" or "le" can't narrow it to one title.
            // The trade: "books by Le Guin" reads the whole shelf, which still names the author.
            let matches = Book.shelf.filter { book in asked.contains { $0.isSubset(of: Self.words("\(book.title) \(book.author)")) } }
            // Nothing matched, as for "How many books do I own?": the whole shelf, to count or look through.
            let found = matches.isEmpty ? Book.shelf : matches
            let shown = Array(found.prefix(context.rowLimit))
            // An answer's tiles resolve only against recorded rows.
            await collector.record(rows: shown)
            let reply = Self.render(shown, of: found.count, matched: !matches.isEmpty)
            return (reply, report: .reading(shown: shown.count, total: found.count, scope: nil))
        }
    }

    // Whole words of letters or digits, ignoring case and accents: "garcia marquez" finds
    // "García Márquez", "1984" is a word, and "le" isn't found inside "Alexander".
    private static func words(_ text: String) -> Set<String> {
        let words = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return Set(words.map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) })
    }

    // Every field clamped, so none can spell a tag to the model, and no fence of its own.
    private static func render(_ shown: [Book], of total: Int, matched: Bool) -> String {
        guard !shown.isEmpty else { return "The shelf is empty." }
        var lines = matched ? [] : ["No book matched, so this is the whole shelf."]
        lines += shown.map { "\(AskPrompt.clamp($0.title, AskPrompt.shortClamp)) | \(AskPrompt.clamp($0.author, AskPrompt.shortClamp))" }
        if total > shown.count { lines.append("(+\(total - shown.count) more not shown)") }
        return lines.joined(separator: "\n")
    }
}
```

</details>

A tool keeps three rules:

- **It reports every call.** It runs its work in `context.withToolCall`, and records every row it shows
  with `record(rows:)`: an answer's tiles resolve only against recorded rows.
- **It returns bare text.** Every field goes through `AskPrompt.clamp`, and the lines carry no fence:
  AskKit fences what it composes.
- **Its search is written once.** `search(_:context:)` runs the tool's own code, so the grounded retry
  reads what the tool would have.

### 2. Make the engine, and show the screen

```swift
import AskCore
import AskUI
import SwiftUI

/// The one Ask, owned by the app and not by a view, so the thread outlives every view.
@MainActor
final class LibraryAsk {
    let store: AskConversationStore<LibraryDomain>

    init() {
        let domain = LibraryDomain()
        // `.declared` only if the entitlements file holds Private Cloud Compute's.
        let seam = AppleModelSeam.make(privateCloudCompute: .undeclared)
        let engine = AskEngine(domain: domain, seam: seam)
        store = AskConversationStore(engine: engine)
    }
}

/// The screen in a navigation stack, titled with the brand's title.
struct AskTab: View {
    let ask: LibraryAsk

    var body: some View {
        NavigationStack {
            AskScreen(store: ask.store)
                .navigationTitle(ask.store.brand.title)
        }
    }
}
```

Hold the store at app scope, for example as `@State private var ask = LibraryAsk()` in your `App`, so
the thread outlives every view. The screen puts New Chat, History and the model's caption in the
toolbar, so it needs a navigation stack.

### Then add what you need

Pages for the rows an answer names: [Opening an item](docs/ADOPTING.md#opening-an-item). An App Intent
that asks: [Siri and Shortcuts](docs/ADOPTING.md#siri-and-shortcuts). Actions the model proposes, photos,
the composer in the tab bar, the Mac menu, the settings card and tips:
[Optional pieces](docs/ADOPTING.md#optional-pieces) covers each, and
[The domain](docs/ADOPTING.md#the-domain) every member of `AskDomain`.

<details>
<summary>A domain without rows</summary>

A domain whose tools work something out or act, rather than read your data, leaves out the row, the
search and the overview. It keeps answers no tool grounded with `.notRequired`, and asks for `.prose`
replies, which have no tiles. This is
[`ReadmeAssistantDomain.swift`](Tests/AskCrossPostureTests/ReadmeAssistantDomain.swift):

```swift
import AskCore
import Foundation
import FoundationModels

/// The converter's arguments, which the model fills in.
@Generable
nonisolated struct Conversion: Sendable {
    @Guide(description: "The amount to convert.")
    var amount: Double
    @Guide(description: "The unit it is in: km, m, mi or ft.")
    var from: String
    @Guide(description: "The unit to convert it to: km, m, mi or ft.")
    var to: String
}

/// A tool that reads none of the app's data: it works the answer out and returns it as text.
nonisolated struct ConvertDistance: Tool {
    let name = "convert_distance"
    let description = "Convert a distance from one unit to another."

    let context: AskToolContext<AskNoRow>

    private static let units: [String: UnitLength] = [
        "km": .kilometers, "m": .meters, "mi": .miles, "ft": .feet
    ]

    @concurrent func call(arguments: Conversion) async throws -> String {
        // Noted as a call, so the turn counts as grounded by it. It records no rows.
        await context.withToolCall { _ in
            guard let from = Self.units[arguments.from.lowercased()],
                  let to = Self.units[arguments.to.lowercased()] else {
                // The model's own words, clamped like any field before they go back to it.
                let asked = "\(AskPrompt.clamp(arguments.from, AskPrompt.shortClamp)) to \(AskPrompt.clamp(arguments.to, AskPrompt.shortClamp))"
                return ("No conversion from \(asked).", report: nil)
            }
            let result = Measurement(value: arguments.amount, unit: from).converted(to: to).value
            return (String(format: "%g %@ = %g %@", arguments.amount, from.symbol, result, to.symbol), report: nil)
        }
    }
}

/// An assistant with no rows of its own: three members, the policy that keeps an answer no tool grounded, and a reply with no tiles.
nonisolated struct AssistantDomain: AskDomain {
    let brand = AskBrand(
        title: "Ask the Assistant",
        appDirectory: "MyAssistant",
        logSubsystem: "com.example.myassistant",
        help: "Ask anything",
        firstScreenHeadline: "Ask anything",
        firstScreenSentence: "Convert a distance, or ask a question.",
        disclosureSentence: "Questions are answered on this device.",
        scopeCaveat: "Answers come from the model and its tools, and they can be wrong."
    )

    // Optional. The default, `.retrieval`, would fail every answer no tool grounded, "thanks" included.
    var grounding: AskGroundingPolicy { .notRequired }

    // Optional. The default, `.full`, also has the model name a question kind and choose tiles, which this domain never shows.
    var replyShape: AskReplyShape { .prose }

    func makeTools(_ context: AskToolContext<AskNoRow>) -> [any Tool] {
        [ConvertDistance(context: context)]
    }

    func instructions(tier: AskTier, isConversation: Bool, answerLanguage: String?) -> String {
        // In English, naming no language: AskKit adds Apple's sentences for the locale and the language.
        "Call convert_distance for any distance conversion."
    }
}
```

</details>

<details>
<summary>Adopt with a coding assistant</summary>

Give Claude Code, Xcode's coding intelligence or Cursor this prompt in your app's project, then review
what it writes against the steps above.

```text
Add AskKit (https://github.com/gregyuzik/AskKit) to this app, so a reader can ask about the app's
data in their own words.

1. Add the Swift package https://github.com/gregyuzik/AskKit from "0.10.0" to the app target, and
   link its AskCore and AskUI products. AskUI doesn't re-export AskCore, so a file that uses both
   imports both.
2. Before writing code, read README.md, docs/ADOPTING.md and docs/ARCHITECTURE.md in that
   repository, and use only the API they and AskKit's doc comments name. Then study this app's data
   model: its types, where they are stored and how the app queries them.
3. Follow the README's Adopt steps. Implement one AskDomain over the app's data: Row (an AskRow),
   SearchArguments (@Generable), brand (an AskBrand), overview(), toolGroups(_:) or makeTools(_:),
   instructions(tier:isConversation:answerLanguage:), search(_:context:) and
   starters(overview:window:). Each tool runs its work in context.withToolCall, records every row it
   shows with record(rows:), clamps every field with AskPrompt.clamp and returns its lines unfenced.
   Choose grounding: .retrieval, .toolCall or .notRequired. If the app already files its items in
   Spotlight, implement an AskSpotlightDomain instead, as docs/ADOPTING.md's "Searching what is
   already in Spotlight" shows. If the tools read none of the app's rows, follow the README's "A
   domain without rows" instead.
4. Make one seam with AppleModelSeam.make(privateCloudCompute: .undeclared), passing .declared only
   if the app's entitlements file grants com.apple.developer.private-cloud-compute, and one
   AskEngine(domain:seam:).
5. Own one AskConversationStore(engine:) at app scope, outside any view.
6. Show AskScreen(store:) in a NavigationStack with .navigationTitle(store.brand.title), where the
   app wants Ask, such as a tab of its own. If the app has a page for a row, open it with
   .askItemDestination(for:) on the screen, as docs/ADOPTING.md's "Opening an item" shows.
7. Put the brand's copy, the starters and every other string the reader sees in the app's String
   Catalog, resolved with String(localized:).
8. Set the deployment target to 27.2 or later on every platform. In a target with main-actor default
   isolation, mark the types AskKit uses off the main actor nonisolated and each tool's call
   @concurrent. Ask shows on iOS, macOS and visionOS: in a target that also builds for tvOS or
   watchOS, gate Ask's code as docs/ADOPTING.md's "Platforms" describes.
9. Build and run. A development build answers on the device until you opt in to Private Cloud
   Compute: https://github.com/gregyuzik/AskKit#development-builds-and-private-cloud-compute
```

</details>

## Development builds and Private Cloud Compute

A development build answers on the device. Private Cloud Compute's daily quota belongs to the iCloud
account, so AskKit keeps Debug builds, simulators, test runs and development-signed binaries off it,
and never holds back a TestFlight or App Store build. To measure the tier in development, launch a
build signed with the entitlement with `ASK_LIVE_PCC=1` in its environment.
[docs/ADOPTING.md](docs/ADOPTING.md#private-cloud-compute) has the rest: the entitlement check, the
quota, and holding every model call for a screenshot run.

## Privacy

On the device, nothing leaves it. On Private Cloud Compute, a turn sends your instructions and tools,
the prompt (the reader's question, the thread's last exchanges and your lines), what your tools
return, and a photo when the question has one, under Apple's terms. AskKit sends nothing anywhere else,
and its privacy manifest declares no tracking and no collected data. The thread is kept in your app's
Application Support folder, excluded from backup:
[what is stored, and where](docs/ADOPTING.md#what-is-stored-and-where).

## Try the demo

Open `Demo/AskKitDemo.xcodeproj` and run `AskKitDemo_iOS` on an iPhone 18 Pro simulator, or
`AskKitDemo_macOS` or `AskKitDemo_visionOS`. Neither the simulator nor the Mac needs signing. It hosts
two domains:

- **Your Things**, a library of thirty books, records, tools and clothes behind one search tool.
- **Assistant**, with no rows of its own: it converts units and proposes reminders.

It also has an App Intent, Ask the Demo in the Shortcuts app, which asks the library one question.

A real answer needs Apple Intelligence, and `-askScriptedAnswer` answers without a model. The demo has
no Private Cloud Compute entitlement, so it answers on the device. Its launch arguments, its project
and how the images above are made: [docs/DEMO-PROJECT.md](docs/DEMO-PROJECT.md).

## How it works

```mermaid
flowchart TD
    question["Question"] --> tier["Tier:<br/>on device first"]
    tier --> session["Session: kept,<br/>seeded or fresh"]
    session --> model["Model streams,<br/>calls the domain's tools"]
    model --> verdict{"Grounded?"}
    verdict -->|"yes"| answer["Answer: prose, tiles and<br/>follow-ups, or a card"]
    verdict -->|"no, on a new session<br/>under .retrieval"| retry["Grounded retry:<br/>the app searches"]
    retry --> answer
    verdict -->|"no, under .notRequired:<br/>kept, and says so"| answer
    verdict -->|"no, otherwise"| failure["Failure,<br/>triaged"]
    model -->|"Private Cloud<br/>Compute goes out"| handdown["Hand-down, once,<br/>to on-device"]
    handdown --> session
    tier -->|"no model<br/>can serve"| failure
    model -->|"refused, or<br/>out of time"| failure
    answer --> thread["Shown, then saved<br/>when the turn ends"]
    failure --> thread
    classDef default fill:#5856D6,stroke:#5856D6,color:#FFFFFF
```

AskUI's store starts a turn and draws it, and AskCore's engine runs everything between: one turn at a
time, under one deadline. The next session is built and warmed while the reader reads the last answer,
and a session that has read nothing calls a tool before it writes, on either tier, so the grounded
retry runs only where a model still answers from nothing. When a tool proposes an action, its card is the
whole answer. [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) describes each step, the screen, the designs
that were rejected and a glossary.

### The house rules

Eight rules govern the engine and the screen. [ARCHITECTURE.md](docs/ARCHITECTURE.md#5-the-house-rules)
gives the reason for each.

1. The on-device model answers every turn it can, and Private Cloud Compute only the turns that need it.
   The reader gets no switch.
2. By default, an answer with no retrieval behind it is never shown.
3. Instructions are yours and short, and whatever the reader or a tool wrote is data, fenced and
   clamped.
4. Nothing animates on tokens or tool payloads.
5. Nothing shown is taken back.
6. A session's tool set is fixed for its life, and a warm session only starts a new session. The engine
   may seed a session before its first request, and never edits one that has answered.
7. Every string ships in all 25 languages, and the model's question kind, never an English word list,
   decides whether an answer shows tiles.
8. Reduce Motion has an answer in every animation, VoiceOver hears every terminal state, and Dynamic
   Type scales the marks.

## Documentation

| Document | What it covers |
|---|---|
| [docs/ADOPTING.md](docs/ADOPTING.md) | Every member of `AskDomain`, the rules for tools, searching Spotlight, opening an item, the optional pieces, Siri and Shortcuts, Private Cloud Compute, what is stored and localization |
| [docs/EVALUATING.md](docs/EVALUATING.md) | Asking the model your own questions from your tests, scoring the answers and comparing two wordings |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | The life of a turn, the engine, the screen, the house rules, the rejected designs and a glossary |
| [docs/DEMO-PROJECT.md](docs/DEMO-PROJECT.md) | The demo's launch arguments and project, and how the README's images are made |
| [docs/DESIGN-RESEARCH.md](docs/DESIGN-RESEARCH.md) | What the screen's design draws on |
| [CHANGELOG.md](CHANGELOG.md) | What changed in each version |
| [CONTRIBUTING.md](CONTRIBUTING.md) | The toolchain, the checks, the pull-request rules and releases |
| [SECURITY.md](SECURITY.md) | The supported versions, and how to report a vulnerability privately |

## Contributing

[CONTRIBUTING.md](CONTRIBUTING.md) has the toolchain, the checks and the pull-request rules. No test
asks a real model unless you tell it to: the engine and the store run against scripted sessions. Report
a vulnerability privately, as [SECURITY.md](SECURITY.md) says. Everyone taking part follows the
[code of conduct](CODE_OF_CONDUCT.md).

## Built with AskKit

- [Klosyt](https://apps.apple.com/app/id6758277603), a wardrobe
- [Kabynyt](https://apps.apple.com/app/id6771412493), a collection
- [vultyr](https://apps.apple.com/app/id6761264004), a service-status monitor

## License

MIT: see [LICENSE](LICENSE).
