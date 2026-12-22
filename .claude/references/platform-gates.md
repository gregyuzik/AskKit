# Platform gates

The rule is AGENTS.md's "Five platforms" bullet. Which file carries which gate is in the files, so ask
them rather than a list: `grep -l '^#if canImport(FoundationModels)' Sources/AskCore/*.swift` lists
AskCore's gated files, and `grep -L '^#if' Sources/AskCore/*.swift` its ungated ones. What a grep
won't tell you:

## AskCore

- **Settle a symbol by the watchOS SDK's `FoundationModels.swiftinterface`**, not by guess. The watch
  has the framework but no on-device model, so `SystemLanguageModel` is unavailable there, and the SDK
  marks `LanguageModelSession.ToolCallError` and `GenerationError` unavailable too.
- **Some gated files read like plain values**: `AskSession`/`AskSessionBox` and `AskGatedSession` name
  Foundation Models types, and `AskDomain` names `Tool` and `Generable`.
- **`AppleAskSession` has a file of its own**: everything it names is available on watchOS, so a host's
  router can wrap its sessions in it there. `AppleModelSeam`'s whole file takes the stricter gate,
  `&& !os(watchOS)`.
- **Inside `AskTriage`**, the `SystemLanguageModel.Error` branch and both reads of a `ToolCallError`
  (what a tool threw, in `askError(from:tier:)` and `untrimmedTag(for:)`) sit in `#if !os(watchOS)`s of
  their own.
- **`AskProcessEntitlements` is a third shape.** No Foundation Models gate, but `#if os(macOS)` for
  `import Security` and the `SecTask` reads, and `#if targetEnvironment(simulator)` for `import MachO`
  and the section read. Don't "tidy" it into either of the other two.

## AskEvaluations

Every file, and its tests', takes `#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)`:
Apple's Evaluations framework has no tvOS version. On the watch the module builds and has no model to ask:
`AskOnDeviceSeam` hands back `AskNoModelSeam`, and the check that reads tool calls is compiled out, since
Apple's `ToolCallEvaluator` is unavailable there.

## AskUI

View files take `#if os(iOS) || os(macOS) || os(visionOS)`. The exceptions, which
`grep -L '^#if os(iOS) || os(macOS) || os(visionOS)' $(git ls-files 'Sources/AskUI/*.swift')` lists:

- `AskArrivals`, the reveal's arithmetic, is ungated and imports Foundation and AskCore: its parse and
  bold marks are `AskMarkdown`'s, an ungated `package` piece of AskCore.
- `AskHostFocus` is ungated and imports Foundation alone.
- `AskWindowHeight`, `AskScreenWindowEnvironment` and `AskKeyboardReader` are `#if os(iOS)`.
- `AskCommands` and `AskNewestTurnCommand` are `#if os(macOS)`.
