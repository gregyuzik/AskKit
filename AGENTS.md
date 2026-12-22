# AskKit

- **A harness and UI over Apple's FoundationModels** (decided 2026-12-06). Where the framework documents
  a feature, use it as Apple's page shows; AskKit's own code covers only what the framework lacks, and
  its comment names the Apple page that leaves the gap. Where a measured gain over Apple's default is
  minimal, keep the default. AskKit adds no workaround for a model's mistakes: the models update often,
  and the workaround outlives the mistake.

`AskCore` is the engine, `AskUI` the Ask screen and `AskIntents` one answer for an App Intent; a host
supplies its own `AskDomain`, and its tests ask that domain questions with `AskEvaluations`
(`docs/EVALUATING.md`). How it works, the house rules and the glossary: `docs/ARCHITECTURE.md`.
What a change has to pass: `CONTRIBUTING.md`. Deeper notes: `.claude/references/`.

- **Five platforms**, each at a deployment target of 27.3, so an API of 27.3 or earlier takes no
  `#available`. Compile for all five, though Ask shows only on iOS, macOS and visionOS. A host's
  shared package links AskCore on tvOS and watchOS too, so a wrong platform gate breaks the host; the
  push gate builds all five. Foundation Models files take `#if canImport(FoundationModels) && !os(tvOS)`,
  plus `&& !os(watchOS)` around `SystemLanguageModel`, `LanguageModelSession.ToolCallError` and
  `GenerationError` (`platform-gates.md`).
- **`nonisolated` public API.** Spell every public value type, protocol and extension in AskCore and
  AskEvaluations `nonisolated`. Otherwise `InferIsolatedConformances` gives it a main-actor conformance
  that a host without AskKit's posture can't use. A host's "call to main actor-isolated … in a
  synchronous nonisolated context" is an AskKit bug. Only `AskCrossPostureTests` catches it (no
  `swiftSettings`, on purpose), and only for API it calls, so add new public API there
  (`concurrency.md`).
- **Public enums.** A new one is `@nonexhaustive`, with a doc paragraph saying it is open, unless its
  cases are fixed by what it is (CONTRIBUTING.md's Pull requests; docs/ADOPTING.md lists both kinds).
- **`@concurrent`.** The package defaults to the main actor, so tool bodies and file I/O need
  `@concurrent`, or they run on it.
- **Private Cloud Compute's context gate.** A process outside an app's context, such as a command-line
  tool or a test runner, gets an instant `LanguageModelError` −1 (`ModelManagerError 1001`): the context
  gate, not rate limiting and not the entitlement. `swift test` and development builds are parked off
  the tier anyway. Measure it from a signed build launched with `ASK_LIVE_PCC=1` (`pcc.md`).
- **Errors and warnings.** Never interpolate a Foundation Models error (`\(error)`) into user-facing
  text; log `AskTriage.tag(for:)`, never the error. The push gate fails on any warning in AskKit's own
  files, catalogs, plists and assets as well as Swift.
- **Imports and `unsafe`.** Under `InternalImportsByDefault` an `import` is internal: a module a
  public or `@inlinable` signature names takes `public import`, one only a `package` signature names
  `package import`, and either one left where nothing needs it is a warning, on each platform that
  compiles the file. Strict memory safety makes an unmarked unsafe construct a warning too: mark it
  `unsafe` with a line on why it is sound, or use a safe API (`AnyTransition(.opacity)`, not
  `AnyTransition.opacity`, which SwiftUI declares `nonisolated(unsafe)`).
- **Soft deprecations** (`deprecated: 100000`) never warn, so the push gate can't see them.
  `scripts/soft-deprecation-check.sh` lists every one AskKit calls; its header says how to run it and
  read the report.
- **Strings.** Package strings need `bundle: #bundle`, or lookups fall through to the host's bundle.
  Every user-facing string ships in 25 languages. `scripts/check-strings.py`, in `ci.sh checks`, checks
  the lookups and the count keys; the maintainers' push gate grades the catalogs, byte for byte, with a
  checker CI can't reach. Edit a catalog as TRANSLATION.md's "Editing a catalog" says, `normalize` last.
- **Tool output.** A tool clamps each field with `AskPrompt.clamp` and returns its lines bare: no fence
  of its own and none of AskKit's fence tag names (`AskPrompt.fenceTags`). AskKit fences what it
  composes, and redacts a tag it finds there.
- **The docs' samples.** The Swift blocks in README.md's Adopt section, docs/ADOPTING.md's on Spotlight
  and docs/EVALUATING.md are lines of the files in `Tests/AskCrossPostureTests`, word for word
  (CONTRIBUTING.md's Code), and `ci.sh checks` fails when they part: change them together.
  `Tests/AskReadmeApproachableTests` holds symlinks to those files: edit the files, never the links.
- **The demo.** Edit `Demo/AskKitDemo.xcodeproj` in Xcode, with `xcrun xcodeproj` or in
  `Demo/Signing.xcconfig`; how, and why its settings are what they are: `docs/DEMO-PROJECT.md`.
- **Two gates, one set of steps.** CI and the push gate both run `scripts/ci.sh`'s steps, which
  CONTRIBUTING.md lists with what each catches. main requires `CI passed`, no new high CodeQL alert and
  `buildbot/gate`, the maintainers' full gate, which a maintainer runs. Actions are GitHub's own only,
  pinned to a commit.
  - **No gate runs a simulator** (decided 2026-12-14: it took too long, so the gates run the unit tests
    on the Mac, and a simulator is for testing a fix). Whoever changes an `os(iOS)` leg or the screen
    runs the tests that cover the change on a simulator of their own, named by UDID in `ASKKIT_SIM`:
    `scripts/ci.sh test-ios`, or `scripts/ui-smoke.sh <test>` (the whole UI suite is 12 to 26 minutes).
    The PR body says what ran. Never `-parallel-testing-worker-count`: it clones the simulator.
  - A break of the API you mean goes in `.github/api-breakage-allowlist.txt` in the same PR, with its
    CHANGELOG entry. `ci.sh api` prints nothing for a public declaration made `package` or a change of
    isolation alone: give each its entry by hand.
  - No test races a deadline on the wall clock. A bound that has only to expire may expire there;
    a deadline that has to fall at a point in the turn passes on a `TestClock`: build the engine
    on one, wait for a hold or a sign that the engine has read what the deadline keeps (a turn's
    first `.partial`, a tool's `.activity`, the prompt reaching the session), and move the clock
    past it (`record(_:advancing:by:at:)`, `Fakes.swift`).
- **Releases.** `scripts/release.sh VERSION` only (CONTRIBUTING.md's Releases): it signs the tag
  and pushes it before `gh release create --verify-tag`. A `v*` tag and its release can't change
  once out.
- **The house rules.** Read ARCHITECTURE.md's eight house rules before changing engine or screen
  behaviour. Comments cite them by number.
- **iPhone Duo.** Lay out by size class and measured size, never by idiom or orientation. The fold
  code's gotchas, how to test on a Duo simulator and what's still open: `iphone-duo.md`.
- **App Intents.** How to try `AskIntents` on a simulator, what the system was seen to do with it there,
  and what takes a device: `app-intents.md`.
- **Tips.** Why each tip is as it is: the doc comments of `AskTips.swift`, `AskScreen.swift`'s tip gates
  and the views ARCHITECTURE.md's Tips names. The walk behind them and what it left as it is: `tips.md`.
