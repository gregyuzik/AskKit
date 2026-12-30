# Platform gates

The rule is AGENTS.md's "Five platforms" bullet. Which file carries which gate is in the files, so ask
them rather than a list: `grep -l '^#if canImport(FoundationModels)' Sources/AskCore/*.swift` lists
AskCore's gated files, and `grep -L '^#if' Sources/AskCore/*.swift` its ungated ones. What a grep
won't tell you:

## AskActions

No gate: it imports Foundation and os alone, and builds the same on all five.

## AskCore

- **Settle a symbol by the watchOS SDK's `FoundationModels.swiftinterface`**, not by guess. The watch
  has the framework but no on-device model: `SystemLanguageModel` and
  `LanguageModelSession.GenerationError` are unavailable there, while the session's `ToolCallError` is
  available and takes no gate.
- **Some gated files read like plain values**: `AskSession`/`AskSessionBox` and `AskGatedSession` name
  Foundation Models types, and `AskDomain` names `Tool` and `Generable`.
- **`AppleAskSession` has a file of its own**, which builds for the watch, so a host's router can wrap
  its sessions in it there. `AppleModelSeam`'s whole file takes the stricter gate, `&& !os(watchOS)`.
- **`AskProcessEntitlements` is a third shape.** No Foundation Models gate, but `#if os(macOS)` for
  `import Security` and the `SecTask` reads, and `#if targetEnvironment(simulator)` for `import MachO`
  and the section read. Don't "tidy" it into either of the other two.
- **The Spotlight files are a fourth.** They name the platforms that have the search rather than the ones
  that don't, `(os(iOS) || os(macOS) || os(visionOS))` beside their `canImport`: `CSUserQuery` is
  unavailable on tvOS and watchOS, and the watch has no Core Spotlight at all.

## AskIntents

`AskIntentAnswer` takes AskCore's `#if canImport(FoundationModels) && !os(tvOS)`, so a watch app's intent
can ask too. `AskAnswerSnippet` is a view, and takes AskUI's gate.

## AskEvaluations

Every file, and its tests', takes `#if canImport(Evaluations) && canImport(FoundationModels) && !os(tvOS)`:
Apple's Evaluations framework has no tvOS version. On the watch the module builds and has no model to ask:
`AskOnDeviceSeam` hands back `AskNoModelSeam`, and the check that reads tool calls is compiled out, since
Apple's `ToolCallEvaluator` needs a model of the caller's there.

## AskUI

View files take `#if os(iOS) || os(macOS) || os(visionOS)`.
`grep -L '^#if os(iOS) || os(macOS) || os(visionOS)' $(git ls-files 'Sources/AskUI/*.swift')` lists the
exceptions: five are for iOS or the Mac alone, and `AskArrivals` and `AskHostFocus` are ungated, since they
import no UI framework.
