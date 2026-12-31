# AskKit

- **A harness and UI over Apple's FoundationModels.** Where the framework documents a feature, use it as
  Apple's page shows; AskKit's own code covers only what the framework lacks, and its comment names the
  Apple page that leaves the gap.

`AskActions` is what an app can do, with no chat in it (`docs/ACTIONS.md`): it depends on nothing here,
and `AskCore` on it. `AskCore` is the engine, `AskUI` the Ask screen and `AskIntents` one answer for an
App Intent; a host supplies its own `AskDomain`, and its tests ask that domain questions with
`AskEvaluations` (`docs/EVALUATING.md`) and try its actions with `AskActionsTesting`. How it works, the
house rules and the glossary: `docs/ARCHITECTURE.md`. What a change has to pass: `CONTRIBUTING.md`. Deeper
notes: `.claude/references/`.

- **The house rules.** Read ARCHITECTURE.md's eight house rules before changing engine or screen
  behaviour. Comments cite them by number.
- **Five platforms**, each at a deployment target of 27.3, so an API of 27.3 or earlier takes no
  `#available`. Compile for all five, though Ask shows only on iOS, macOS and visionOS: a host's shared
  package links AskCore on tvOS and watchOS too. Foundation Models files take
  `#if canImport(FoundationModels) && !os(tvOS)`, plus `&& !os(watchOS)` around `SystemLanguageModel`
  and `GenerationError`, which the watch's SDK marks unavailable (`platform-gates.md`).
- **`nonisolated` public API.** Spell every public value type, protocol and extension in AskActions,
  AskActionsTesting, AskCore and AskEvaluations `nonisolated`. The package defaults to the main actor, and
  with `InferIsolatedConformances` a type left on it has main-actor conformances, which a host can't use off
  it. Only `AskCrossPostureTests` can catch it (no `swiftSettings`, on purpose), and only for API it
  calls, so add new public API there (`concurrency.md`).
- **`@concurrent`.** For the same reason a tool body or file I/O needs `@concurrent`, or it runs on the
  main actor.
- **Public enums.** A new one is `@nonexhaustive`, with a doc paragraph saying it is open, unless its
  cases are fixed by what it is (CONTRIBUTING.md's Pull requests; docs/ADOPTING.md lists both kinds).
- **Private Cloud Compute.** Test runners and development builds are parked off the tier
  (`AskDevelopmentPark`). Measure it from a signed build launched with `ASK_LIVE_PCC=1` (`pcc.md`).
- **Errors.** Never interpolate a Foundation Models error (`\(error)`) into text the reader sees or a
  log: `AskTriage.tag(for:)`.
- **Warnings.** The push gate fails on any warning in AskKit's own files, catalogs, plists and assets as
  well as Swift. `Package.swift` turns on `InternalImportsByDefault` and strict memory safety, whose
  warnings count: a `public import` no public signature needs, an unsafe construct not marked `unsafe`.
- **Soft deprecations** (`deprecated: 100000`) don't warn. `scripts/soft-deprecation-check.sh` lists
  every one AskKit calls; its header says how to run it and read the report.
- **Strings.** Every user-facing string ships in 25 languages and is looked up with `bundle: #bundle`,
  since the default is the host's own bundle. Edit a catalog as TRANSLATION.md's "Editing a catalog"
  says.
- **The docs' samples.** The Swift blocks in README.md's Adopt section, docs/ADOPTING.md's on Spotlight,
  docs/EVALUATING.md and docs/ACTIONS.md are lines of the files in `Tests/AskCrossPostureTests`: change
  them together.
  `Tests/AskReadmeApproachableTests` holds symlinks to those files: edit the files, never the links.
- **The demo's project**, how to change it and why its settings are what they are:
  `docs/DEMO-PROJECT.md`.
- **Two gates, one set of steps.** CI and the push gate both run `scripts/ci.sh`'s steps, which
  CONTRIBUTING.md lists with what each catches. main requires `CI passed`, no new high CodeQL alert and
  `buildbot/gate`, the maintainers' full gate, which a maintainer runs. Actions are GitHub's own only,
  pinned to a commit.
- **No gate runs a simulator.** Whoever changes an `os(iOS)` leg or the screen runs the tests that cover
  the change, on a simulator named by UDID in `ASKKIT_SIM`: `scripts/ci.sh test-ios`, or
  `scripts/ui-smoke.sh <test>`. The PR body says what ran.
- **Deadlines in tests.** One that has to fall at a point in the turn passes on a `TestClock`, never on
  the wall clock: build the engine on one, wait for a sign that the engine has read what the deadline
  keeps (a turn's first `.partial`, a tool's `.activity`), and move the clock past it
  (`record(_:advancing:by:at:)`, `Fakes.swift`). One that mustn't fall is on a clock nothing
  moves (`makeEngine`'s default, `AskClock.standing`): a test's waits on the main actor take as long as
  the run, which outlasts 45 s under load.
- **Releases.** `scripts/release.sh VERSION` only (CONTRIBUTING.md's Releases): it signs the tag
  and pushes it before `gh release create --verify-tag`. A `v*` tag and its release can't change
  once out.
- **iPhone Duo.** Lay out by size class and measured size, never by idiom or orientation. Testing on a
  Duo simulator: `iphone-duo.md`.
- **App Intents.** To try `AskIntents`, install the demo and run its action, "Ask the Demo"
  (`AskDemoIntent.swift`), from the Shortcuts app.
