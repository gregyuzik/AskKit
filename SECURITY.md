# Security

## Reporting a vulnerability

Report it privately, with **Report a vulnerability** on the repository's Security tab (GitHub's private
vulnerability reporting), not in an issue. A report that shows the problem in the demo app or a test is
the quickest to act on.

## Supported versions

AskKit is at 0.x, and fixes land in the newest minor version only.

| Version | Supported |
| --- | --- |
| 0.13 | Yes |
| 0.12 | No |
| 0.11 | No |
| 0.10 | No |
| 0.9 | No |
| 0.8 | No |
| 0.7 | No |
| 0.6 | No |
| 0.5 | No |
| 0.4 | No |
| 0.3 | No |
| 0.2 | No |
| 0.1 | No |

## In scope

- **Text the host didn't write, speaking as the host.** AskKit fences what it composes (the reader's
  question, the recap of earlier turns, the rows its grounded retry reads), drops from them what draws
  nothing and every control but the tab and the line breaks, turns their straight double quotes into ″,
  redacts its own fence tags inside them in any spelling that compatibility decomposition (NFKD) maps
  to the tag once marks are dropped, and strips links and images from the rendered answer. A question,
  title or row that escapes its fence in such a spelling is a vulnerability, as is an answer that
  renders a link. `docs/ARCHITECTURE.md` lists the fences under "Prompts and fences"; its house
  rule 3 says why.
- **Words sent that the reader didn't see.** An Ask link's question and a follow-up chip lose what draws
  nothing (tag characters, bidi controls and every other format or default-ignorable character) before
  the reader sees them, and a run of three blanks or more in either becomes one space, so what is sent
  is what was shown. Text that reaches the model from either without showing
  in the composer or on the chip is a vulnerability.
- **What AskKit keeps on disk.** The thread, the earlier chats and the feedback attachments live in the
  app's Application Support folder, written atomically and excluded from backup; a write whose
  exclusion is refused counts as failed. They take complete file protection on iPhone, iPad, Apple
  Vision Pro, Apple TV and Apple Watch. On a Mac, whether the app runs natively, under Mac Catalyst or
  as an iPhone or iPad app, they keep the system's default class, CompleteUntilFirstUserAuthentication,
  readable from the first unlock until restart: on macOS 27.2, complete protection fails every write
  while the Mac is locked, sandboxed or not, so every turn written then would be lost. No file is read
  or written past 64 MiB. Anything that weakens this is in scope.

## Out of scope

- **What the model says.** An answer can be wrong, and Apple's guardrails decide what the model refuses.
  Report a wrong answer as a bug in an issue, unless text the host didn't write steered it.
- **What a host's own tools return.** A tool clamps each field with `AskPrompt.clamp` and returns its
  lines bare; a field it leaves unclamped is the host's to fix. A gap in `clamp` or the fence sanitizer
  is in scope.
- **Spellings outside the sanitizer's reading,** such as a tag in another script's letters that only
  look Latin and normalize to no ASCII.
- **Apple's frameworks and Private Cloud Compute.** Report those to Apple.
