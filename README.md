<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://github.com/gregyuzik/AskKit/raw/main/docs/images/icon-dark.png">
    <img src="docs/images/icon.png" width="128" height="128" alt="AskKit's icon: three glass speech bubbles receding on a pastel field, shading from cyan through violet to coral">
  </picture>
</p>

<h1 align="center">AskKit</h1>

<p align="center">
  <strong>Let people ask your app a question, and answer it from their own data.</strong><br>
  A complete Ask screen for SwiftUI apps, on Apple's Foundation Models.
</p>

<p align="center">
  <a href="https://github.com/gregyuzik/AskKit/actions/workflows/ci.yml"><img src="https://github.com/gregyuzik/AskKit/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/gregyuzik/AskKit/releases/latest"><img src="https://img.shields.io/github/v/release/gregyuzik/AskKit?label=release&amp;color=5856D6" alt="The latest release"></a>
  <a href="Package.swift"><img src="https://img.shields.io/badge/Swift-6.4.2-F05138?logo=swift&amp;logoColor=white" alt="Swift 6.4.2"></a>
  <a href="#requirements"><img src="https://img.shields.io/badge/platforms-iOS%20%7C%20macOS%20%7C%20visionOS%2027.3-blue" alt="Platforms: iOS, macOS and visionOS 27.3"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="License: MIT"></a>
</p>

<p align="center">
  <a href="#what-you-get">What you get</a> ·
  <a href="#adopt">Adopt</a> ·
  <a href="#try-the-demo">Demo</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#documentation">Documentation</a> ·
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
    <img src="docs/images/iphone-card.png" width="30%" alt="A proposal on iPhone: &quot;Remind me to water the plants at 6 PM&quot;, answered with a card offering Add Reminder and Not Now">
  </picture>
</p>

Someone asks your app "Which of my records is the oldest?" A tool of yours looks through their records,
the model on their device writes the answer, and the record appears under it, ready to open. You write the
tool, and AskKit does the rest.

| You write | AskKit takes care of |
|---|---|
| **A search tool** over your app's data, or none if your items are in Spotlight | Having the model read the data before it answers. By default, an answer with no data behind it is never shown. |
| **A sentence or two** of instructions | Choosing the model, keeping a long chat going when the model's window fills up, and turning refusals, limits and outages into clear messages. |
| **Your app's name and words** | The whole screen: answers that stream in, follow-up questions, chat history, photos and settings, in 25 languages. |
| **A page for an item**, if you have one | Opening it from an answer's tiles, and from the names in its text. |

AskKit uses the framework as Apple documents it and adds only what the framework leaves to an app. It has
no dependencies.

## What you get

**For the people who use your app**

- **Answers they can check.** Tiles show the items an answer names, the names in its text are links to
  the same items, and a line under it says how many items it read.
- **Actions only they can approve.** "Lend Dune to Ana" is a card with your app's own action on it, and so
  is what a tool proposes. Nothing happens until they tap yes, and Undo takes it back.
- **Siri and Shortcuts.** An App Intent of yours can ask one question and show the answer on a card, with
  up to three of the items.
- **A screen that fits the device.** iPhone, iPhone Duo's fold included, iPad, Mac and Apple Vision Pro.
- **Access for everyone.** VoiceOver, Dynamic Type and Reduce Motion throughout.

**For you**

- **The right model for each question.** The on-device model answers whatever it can, photos included.
  Private Cloud Compute, if your app has the entitlement, takes only what the device can't, so its daily
  quota goes further.
- **Actions written once.** `AskActions` describes what your app can do, runs it and undoes it, for a
  button, an App Intent and a chat's card alike. Give the chat the list, and it can offer
  [all of it](docs/ACTIONS.md#from-a-chat). It works [without the rest of AskKit](docs/ACTIONS.md).
- **Search without writing one.** If your app files its items in Spotlight, describe them once, and
  AskKit finds them by words and by meaning.
- **Answers you can measure.** `AskEvaluations` asks the model your own questions from your tests, scores
  each answer, and compares one wording with another.
- **A screen that looks like your app.** Your accent color, your own tiles and mark, the composer in your
  tab bar, and commands in the menu bar on the Mac and iPad.
- **Private.** AskKit has no analytics and makes no network requests of its own.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://github.com/gregyuzik/AskKit/raw/main/docs/images/mac-dark.png">
    <img src="docs/images/mac.png" width="45%" alt="A conversation in a Mac window: &quot;What records do I own?&quot; answered with a tile for each of eight records, then &quot;Which one is the newest?&quot; answered &quot;The newest record is Spirit of Eden&quot;, each name in the answers a link, with its tile, Another pick and two follow-up questions">
  </picture>
  <img src="docs/images/vision.png" width="52%" alt="The Ask screen in an Apple Vision Pro window: &quot;What clothes do I own?&quot; answered in one sentence naming seven clothes, each name an underlined link, with a tile for each, and two follow-up questions">
</p>

## Requirements

- **To build:** Xcode 27.3 or later on an Apple silicon Mac, with a deployment target of 27.3.
- **To answer:** a device with Apple Intelligence turned on. Where no model can answer, the first screen
  says why.
- **Optional:** the [Private Cloud Compute entitlement](https://developer.apple.com/documentation/BundleResources/Entitlements/com.apple.developer.private-cloud-compute),
  which Apple grants to eligible developers on request. Without it, every question is answered on the
  device.

The Ask screen is for iOS, iPadOS, macOS and visionOS. The libraries build for tvOS and watchOS too, so a
package your app shares with them can depend on AskKit ([Platforms](docs/ADOPTING.md#platforms)).

## Install

In Xcode, choose File > Add Package Dependencies and enter `https://github.com/gregyuzik/AskKit`. Or, in a
`Package.swift`:

```swift
platforms: [.iOS("27.3"), .macOS("27.3"), .visionOS("27.3")],
dependencies: [.package(url: "https://github.com/gregyuzik/AskKit", from: "0.12.0")],
// and in the target that shows the screen:
dependencies: [
    .product(name: "AskCore", package: "AskKit"),
    .product(name: "AskUI", package: "AskKit")
]
```

| Product | What it is | Add it to |
|---|---|---|
| `AskCore` | The engine, and the `AskDomain` you implement | Your app |
| `AskUI` | The Ask screen | Your app |
| `AskActions` | What your app can do, written once, with its undo | Your app, [with or without Ask](docs/ACTIONS.md) |
| `AskIntents` | One answer for Siri and Shortcuts, or one of your actions with its undo | Your app, if it has [an App Intent that asks](docs/ADOPTING.md#siri-and-shortcuts) or [one that does something](docs/ACTIONS.md#from-an-app-intent) |
| `AskEvaluations` | Your questions, asked and scored | [Your test target](docs/EVALUATING.md), never the app |
| `AskActionsTesting` | Every action, run and undone | [Your test target](docs/ACTIONS.md#testing), never the app |

> [!NOTE]
> AskKit is at 0.x, where a minor version can break the API or raise the deployment target. The
> [changelog](CHANGELOG.md) says what changed, and `.upToNextMinor(from:)` keeps you on one minor version.
> An app that still deploys to 27.2 needs `.upToNextMinor(from: "0.10.1")`.

## Adopt

Two steps get an app answering. The code below is
[`ReadmeDomain.swift`](Tests/AskCrossPostureTests/ReadmeDomain.swift), which AskKit's tests compile and
run, so you can copy it as it is.

> [!TIP]
> Are your app's items in Spotlight already? Then AskKit has the search, and step 1 is
> [about 15 lines](docs/ADOPTING.md#searching-what-is-already-in-spotlight).

### 1. Describe your data

An `AskDomain` is everything about Ask that belongs to your app: its words, its tools and its
instructions. This one is for an app that keeps a shelf of books:

```swift
/// Everything about Ask that is this app's rather than AskKit's.
nonisolated struct LibraryDomain: AskDomain {
    typealias Row = Book
    typealias SearchArguments = BookQuery

    let brand = AskBrand(
        title: "Ask My Library",
        appDirectory: "MyLibrary",
        logSubsystem: "com.example.mylibrary",
        help: "Gets answers about your books",
        firstScreenHeadline: "Ask about your books",
        firstScreenSentence: "Find, count and compare what is on your shelves.",
        nothingToAskCopy: "Add a book to start asking.",
        disclosureSentence: "Questions are answered on this device.",
        scopeCaveat: "Ask reads only your library, not the web, and it can be wrong."
    )

    func overview() async -> AskOverview {
        let books = AskOverview.Scope(id: "books", name: "books", count: Book.shelf.count)
        return AskOverview(scopes: [books], total: Book.shelf.count)
    }

    func makeTools(_ context: AskToolContext<Book>) -> [any Tool] {
        [SearchBooks(context: context)]
    }

    func instructions(tier: AskTier, isConversation: Bool, answerLanguage: String?) -> String {
        // In English, naming no language: AskKit adds Apple's sentences for the locale
        // and the language.
        """
        Answer questions about the books one person owns. \
        Call search_books first, and name only titles it returns.
        """
    }

    func search(_ arguments: BookQuery, context: AskToolContext<Book>) async throws -> String {
        try await SearchBooks(context: context).call(arguments: arguments)
    }

    // Optional. Without it the first screen has its copy and the composer, and no chips.
    func starters(overview: AskOverview, window: Int) -> [AskStarter] {
        [
            AskStarter(text: "How many books do I own?"),
            AskStarter(text: "Which of my books is by Ursula K. Le Guin?")
        ]
    }
}
```

The search tool is the part that reads your data. Open this for the book, the search's arguments and the
tool:

<details>
<summary><strong>The search tool</strong></summary>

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

/// The search's arguments: the model fills them in, or the app for the grounded retry.
/// A list, so a question about several books searches once, not once for each.
@Generable
nonisolated struct BookQuery: Sendable {
    @Guide(
        description: "Titles or authors from the question, one short, literal entry for each book to find.",
        .maximumCount(8)
    )
    var queries: [String]
}

/// The one lookup: the model's tool, and the grounded retry's search.
nonisolated struct SearchBooks: Tool {
    let name = "search_books"
    let description = """
        Search the reader's books by a title or an author. \
        Call this before answering anything about what they own.
        """

    let context: AskToolContext<Book>

    // `@concurrent`, or the lookup runs on its caller's actor.
    @concurrent func call(arguments: BookQuery) async throws -> String {
        // Notes the call, finishes it however the lookup ends, then reports what it read.
        await context.withToolCall(.searching(scope: nil)) { collector in
            // A one-letter word, such as "a" or "I", names nothing to look for.
            let asked = arguments.queries
                .map { Self.words($0).filter { $0.count > 1 } }
                .filter { !$0.isEmpty }
            // A book needs every word of one entry, so a question's "the" can't narrow it to one title.
            // The trade: "books by Le Guin" reads the whole shelf, which still names the author.
            let matches = Book.shelf.filter { book in
                let words = Self.words("\(book.title) \(book.author)")
                return asked.contains { $0.isSubset(of: words) }
            }
            // Nothing matched, as for "How many books do I own?": the whole shelf, to count.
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
        return Set(words.map {
            $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        })
    }

    // Every field clamped, so none can spell a tag to the model, and no fence of its own.
    private static func render(_ shown: [Book], of total: Int, matched: Bool) -> String {
        guard !shown.isEmpty else { return "The shelf is empty." }
        var lines = matched ? [] : ["No book matched, so this is the whole shelf."]
        lines += shown.map { book in
            [book.title, book.author]
                .map { AskPrompt.clamp($0, AskPrompt.shortClamp) }
                .joined(separator: " | ")
        }
        if total > shown.count { lines.append("(+\(total - shown.count) more not shown)") }
        return lines.joined(separator: "\n")
    }
}
```

</details>

Every tool you write keeps four rules:

- **Report every call.** Do the work inside `context.withToolCall`, and pass every row you show to
  `record(rows:)`. An answer's tiles can only show recorded rows.
- **Return plain lines.** Pass every field through `AskPrompt.clamp`, and add no tags of your own: AskKit
  marks what is data for the model.
- **Say when a read failed.** If your data can't be read, throw `AskError.couldNotReadData`. A tool that
  returns "nothing found" instead has the model tell people that they own nothing.
- **Write the search once.** `search(_:context:)` runs the tool's own code. AskKit calls it when a model
  answers without searching.

### 2. Show the screen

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

Keep `LibraryAsk` in your `App`, for example as `@State private var ask = LibraryAsk()`, so the chat
outlives every view. The screen needs a navigation stack, since New Chat, History and the model's name go
in its toolbar.

Run it on a device with Apple Intelligence, or on your Mac, and ask one of the starters.

### 3. Add what you need

| To | Read |
|---|---|
| Open an item from an answer | [Opening an item](docs/ADOPTING.md#opening-an-item) |
| Answer from Siri and Shortcuts | [Siri and Shortcuts](docs/ADOPTING.md#siri-and-shortcuts) |
| Let the model propose an action, or change a setting | [Actions and settings](docs/ADOPTING.md#actions-and-settings) |
| Take photos, put the composer in the tab bar, or add the menu bar's commands, the settings card or tips | [Optional pieces](docs/ADOPTING.md#optional-pieces) |
| Use Private Cloud Compute | [Private Cloud Compute](docs/ADOPTING.md#private-cloud-compute) |
| Translate your part | [Localization](docs/ADOPTING.md#localization) |
| Check that the answers are right | [Evaluating your answers](docs/EVALUATING.md) |

<details>
<summary><strong>A domain without rows</strong>, for an assistant whose tools act or work something out</summary>

It leaves out the row, the search and the overview. It keeps answers no tool stood behind with
`.notRequired`, and asks for `.prose` replies, which have no tiles. This is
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
                let asked = [arguments.from, arguments.to]
                    .map { AskPrompt.clamp($0, AskPrompt.shortClamp) }
                    .joined(separator: " to ")
                return ("No conversion from \(asked).", report: nil)
            }
            let amount = arguments.amount
            let result = Measurement(value: amount, unit: from).converted(to: to).value
            let reply = String(format: "%.10g %@ = %.10g %@", amount, from.symbol, result, to.symbol)
            return (reply, report: nil)
        }
    }
}

/// An assistant with no rows of its own: three members, the policy that keeps an answer
/// no tool grounded, and a reply with no tiles.
nonisolated struct AssistantDomain: AskDomain {
    let brand = AskBrand(
        title: "Ask the Assistant",
        appDirectory: "MyAssistant",
        logSubsystem: "com.example.myassistant",
        help: "Gets answers and converts distances",
        firstScreenHeadline: "Ask anything",
        firstScreenSentence: "Convert a distance, or ask a question.",
        disclosureSentence: "Questions are answered on this device.",
        scopeCaveat: "Answers come from the model and its tools, and they can be wrong."
    )

    // Optional. The default, `.retrieval`, would fail every answer no tool grounded,
    // "thanks" included.
    var grounding: AskGroundingPolicy { .notRequired }

    // Optional. The default, `.full`, also has the model name a question kind and choose
    // tiles, which this domain never shows.
    var replyShape: AskReplyShape { .prose }

    func makeTools(_ context: AskToolContext<AskNoRow>) -> [any Tool] {
        [ConvertDistance(context: context)]
    }

    func instructions(tier: AskTier, isConversation: Bool, answerLanguage: String?) -> String {
        // In English, naming no language: AskKit adds Apple's sentences for the locale
        // and the language.
        "Call convert_distance for any distance conversion."
    }
}
```

</details>

<details>
<summary><strong>Adopt with a coding assistant</strong></summary>

Give this prompt to Claude Code, Xcode's coding intelligence or Cursor in your app's project, then review
what it writes against the steps above.

```text
Add AskKit (https://github.com/gregyuzik/AskKit) to this app, so people can ask about the
app's data in their own words.

1. Before writing code, read README.md and docs/ADOPTING.md in that repository, and use
   only the API they and AskKit's doc comments name. Then study this app's data model: its
   types, where they are stored and how the app queries them.
2. Add the Swift package https://github.com/gregyuzik/AskKit from "0.12.0" to the app
   target, and link AskCore and AskUI. A file that uses both imports both. Set the
   deployment target to 27.3 or later on every platform.
3. Choose the domain:
   - The app already files its items in Spotlight: implement an AskSpotlightDomain, as
     docs/ADOPTING.md's "Searching what is already in Spotlight" shows.
   - The app has data of its own: implement an AskDomain, as the README's step 1 shows.
   - The tools read none of the app's data: follow the README's "A domain without rows".
4. Keep the rules for tools: do the work in context.withToolCall, record every row shown
   with record(rows:), clamp every field with AskPrompt.clamp and return plain lines with
   no tags. Where the app's data can't be read, throw AskError.couldNotReadData. Write
   instructions of a sentence or two.
5. Make one seam with AppleModelSeam.make(privateCloudCompute: .undeclared), one
   AskEngine(domain:seam:) and one AskConversationStore(engine:), owned by the app and not
   by a view. Pass .declared only if the app's entitlements file grants
   com.apple.developer.private-cloud-compute.
6. Show AskScreen(store:) in a NavigationStack with .navigationTitle(store.brand.title),
   such as in a tab of its own. If the app has a page for an item, open it with
   .askItemDestination(for:), as docs/ADOPTING.md's "Opening an item" shows.
7. Put the brand's words, the starters and every other string people see in the app's
   String Catalog, and resolve them with String(localized:).
8. In a target with main-actor default isolation, mark the types AskKit uses off the main
   actor nonisolated, and each tool's call @concurrent. In a target that also builds for
   tvOS or watchOS, gate Ask's code as docs/ADOPTING.md's "Platforms" describes.
9. Build and run. A development build answers on the device until you opt in to Private
   Cloud Compute:
   https://github.com/gregyuzik/AskKit#development-builds-and-private-cloud-compute
```

</details>

## Privacy

- **On the device, nothing leaves it.**
- **On Private Cloud Compute**, a question is sent with your instructions, your tools and what they return,
  any lines your domain adds, the chat's last exchanges and a photo if there is one, under Apple's terms.
- **AskKit sends nothing anywhere else.** Its privacy manifest declares no tracking and no collected data.
- **Chats stay in your app's Application Support folder**, out of backups
  ([what is stored, and where](docs/ADOPTING.md#what-is-stored-and-where)).

### Development builds and Private Cloud Compute

Private Cloud Compute's daily quota belongs to the iCloud account, so in development it would be yours.
AskKit keeps Debug builds, simulators, test runs and development-signed builds on the device, and never
holds back a TestFlight or App Store build. To try Private Cloud Compute in development, sign the build
with the entitlement and launch it with `ASK_LIVE_PCC=1` in its environment
([Private Cloud Compute](docs/ADOPTING.md#private-cloud-compute)).

## Try the demo

Open `Demo/AskKitDemo.xcodeproj` and run `AskKitDemo_macOS`, or `AskKitDemo_iOS` or `AskKitDemo_visionOS`
on a simulator. None of them needs signing. The demo has two sides:

- **Your Things**, a library of thirty books, records, tools and clothes behind one search tool, and fifteen
  things to do with them: "mark The Peregrine as lent", "give Kind of Blue five stars".
- **Assistant**, with no data of its own. It converts units and proposes reminders.

It also adds an action to the Shortcuts app, Ask the Demo, which asks the library one question.

Answers need Apple Intelligence. To see the screen without it, launch with `-askScriptedAnswer`, and the
app answers on its own. The other launch arguments are in [docs/DEMO-PROJECT.md](docs/DEMO-PROJECT.md).

## How it works

```mermaid
flowchart TD
    question["A question"] --> device["On-device model"]
    question -->|"only when the<br/>device can't"| cloud["Private Cloud Compute"]
    device --> tool["The model calls your tool,<br/>which reads your data"]
    cloud --> tool
    tool --> answer["The answer,<br/>with tiles and<br/>follow-ups"]
    tool -->|"or, for<br/>an action"| card["A card to approve"]
    classDef default fill:#5856D6,stroke:#5856D6,color:#FFFFFF
```

- **The device comes first.** Private Cloud Compute takes a question only when the device can't answer, or
  when the chat has outgrown the on-device model's window.
- **Reading comes before writing.** By default, a chat that has read nothing yet has to call one of your tools
  before it writes. If a model still answers without one, your app runs the search and the model is asked
  again.
- **One question at a time, under one deadline.** Whatever goes wrong ends in a message in the reader's
  language, never in the framework's error text.
- **The next answer starts early.** The model is made ready for the next question while the last answer is
  being read.

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) follows a question step by step, and has the
[eight house rules](docs/ARCHITECTURE.md#5-the-house-rules) behind the design and the ideas that were tried
and dropped.

## Documentation

| Page | What it covers |
|---|---|
| [Adopting AskKit](docs/ADOPTING.md) | Every option, and what AskKit expects of your app |
| [Writing what your app can do once](docs/ACTIONS.md) | `AskActions`: actions for a button, an App Intent and a chat, with undo and a test of them all |
| [Evaluating your answers](docs/EVALUATING.md) | Asking the model your own questions from your tests, and scoring the answers |
| [Architecture](docs/ARCHITECTURE.md) | How it works, why, and a glossary |
| [The demo](docs/DEMO-PROJECT.md) | Running it, and its launch arguments |
| [Changelog](CHANGELOG.md) | What changed in each version |

## Contributing

Questions and ideas are welcome in [Discussions](https://github.com/gregyuzik/AskKit/discussions), and bugs
in [Issues](https://github.com/gregyuzik/AskKit/issues). [CONTRIBUTING.md](CONTRIBUTING.md) says what a
change has to pass, and [TRANSLATION.md](TRANSLATION.md) how to improve a language. Report a security
problem privately, as [SECURITY.md](SECURITY.md) describes.

AskKit is available under the [MIT license](LICENSE).
