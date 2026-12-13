# App Intents

For changing `AskIntents` and trying an intent on a simulator. What the library does is in
[docs/ARCHITECTURE.md](../../docs/ARCHITECTURE.md#an-answer-for-an-app-intent); why each part is as it is,
in the doc comments of `AskIntentAnswer.swift`, `AskPacedAnswer.swift` and `AskAnswerSnippet.swift`.

## Trying one

- **Run it from Shortcuts.** Install the demo, open Shortcuts, add the action "Ask the Demo" to a new
  shortcut and press play. The action is there within seconds of the install. The answer needs Apple
  Intelligence on the Mac.
- **Siri in the simulator can't.** It knew neither an App Shortcut's phrase nor a shortcut by its name, so
  what Siri says aloud, and what it shows, takes a device.
- **`AppIntentsTesting` refuses the demo**: "Unable to run internal tests on a Customer build" (Code 803),
  from a UI test of the unsigned app.
- **The system's side is in the log** of the process `BackgroundShortcutRunner`: "Progress update observed
  (54.9%), requesting timeout extension" at each report, or "timed out after 30.00 seconds".

## What was seen

On 2026-12-13, on the iPhone 18 Pro simulator with iOS 27.3, from Shortcuts. The turns of 45 seconds were
throwaway intents' over a domain that waits:

- **Progress set once, then nothing**: cancelled after 29.99 seconds, for `IntentCancellationReason.timeout`.
  Shortcuts said the action "could not run because it was cancelled".
- **An intent that isn't a `LongRunningIntent`, with a limit of its own at 30 seconds**: cancelled after
  30.05, before its own limit could say anything. Shortcuts said "an unknown error occurred".
- **`answerOnce(_:for:)`**: answered after 45.5 seconds. With `within: .seconds(5)` it gave up after 5.03,
  and Shortcuts showed `AskError.couldNotAnswer`'s line.
- **Stop in Shortcuts** is `.userCancelled`.
- **A dialog of one text** is drawn above the card. Of two, only `supporting` is, and nothing when it is
  empty.
- **340 points of a 400-point view** show at once, with a dialog or without. The rest scrolls.
- **A `Link` in the snippet** to the app's own scheme opens the app and closes the card. A `Button(intent:)`
  ran too, though Apple's pages give buttons to a `SnippetIntent`'s views alone.
- **An error's words**, with the app in French and the iPhone in English: an `errorDescription` came out in
  French, and `AskError`'s resource in English.
