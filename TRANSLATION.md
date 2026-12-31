# Translating AskKit

AskKit owns the Ask screen's copy, so a string wrong here is wrong in every host, and no host's catalog
check scans a package: the maintainers' push gate grades these catalogs, with the String Catalog checker
all their apps share, and `scripts/check-strings.py` checks AskKit's source against them. This file sits
at the root because Xcode 27's agent-driven translation reads it there.

**Apple's style guides win.** Where a rule or row here disagrees with the locale's translation style
guide in Xcode 27, follow the guide and correct the row.

## The catalogs

| Catalog | Holds |
|---|---|
| `Sources/AskActions/Resources/Localizable.xcstrings` | What an action or its undo says where the host gave no line: that it didn't work, that the app no longer has it, and why an undo put nothing back. Each is about whatever was changed, so it names no kind of thing. |
| `Sources/AskCore/Resources/Localizable.xcstrings` | The error copy: what the reader is told when a turn can't finish. What a chat with actions says or asks before it can offer a card: that it couldn't find the thing, which one is meant, for how long. And the card that turns one of the host's settings on or off: its detail line, its button, its line once done, and why an undo left it as it is. |
| `Sources/AskUI/Resources/Localizable.xcstrings` | The screen: the wait row, the evidence line, the chips, the composer, the settings card. |

Each carries `en` and these 24, each with every translatable key before a push:
`ar cs da de es es-MX fr he id it ja ko nb nl pl pt-BR ru sv th tr uk vi zh-Hans zh-Hant`. The one
exemption is `"shouldTranslate": false` on the key. Copy that names the app (the title, the help text,
the first-screen sentences, any error line naming it) is the host's: it stays in the host's catalog and
reaches AskUI through `AskBrand`.

**`bundle: #bundle` on every lookup**, `String(localized: "…", bundle: #bundle)` and
`Text("…", bundle: #bundle)`, format-only keys too (`Text("\(a)\(b)")` looks up `"%@%@"`). `#bundle` is
the target's `Bundle.module`, under `swift build` and Xcode alike. Without it a lookup searches the
host's main bundle and returns the key: silently, and only outside English, where the key is the text.
A host's `AskDomain.phrase(for:)` resolves its own strings, so its adapter in a package needs `#bundle`
too, and the check never reads it.

## What the checks enforce

The shared checker grades the catalogs in the maintainers' push gate, which CI doesn't run.
`scripts/check-strings.py` grades the count keys' forms, the Mac's forms and the source in
`scripts/ci.sh checks`, and the keys the compiler wrote in `scripts/ci.sh test`, in CI and the push gate
alike. Each runs its own self-test first, then fails on any of these.

**A unit that isn't `"state": "translated"` with a value.** `needs_review`, the extractor's default, is
evidence that nobody translated the string, and an empty value renders as nothing. A locale a catalog
carries beyond English and the 24 above is reported too.

**A missing plural category**, wherever the plural sits: at the top of a localization, under a device
variation or inside a substitution.

| Locale | Required categories |
|---|---|
| ar | `zero` `one` `two` `few` `many` `other`: `zero` is 0, `two` exactly 2, `few` 3 to 10, `many` 11 to 99 |
| he | `one` `two` `other`: a count of exactly 2 reads wrong without the dual |
| cs pl ru uk | `one` `few` `many` `other` |
| id ja ko th vi zh-Hans zh-Hant | `other` |
| everything else | `one` `other` |

A superset passes: Spanish, French, Italian and Portuguese add `many` on some keys.
`scripts/check-strings.py` also fails a count key in a locale that gives every count the same form,
unless that locale needs only `other`. A key is a count key when its source passes an integer (`%lld`,
`%d`, `%u` and the rest) or inflects (`^[…](inflect: true)`), or any localization varies it by plural.
A key whose integer isn't a count, such as a percentage, goes in that script's `NOT_COUNTS` with the
reason.

**An argument whose specifier changed.** Foundation resolves a format against the call's arguments, not
the words around them, so argument N must carry the specifier the source gives argument N. Swap an
integer's and an object's specifiers, numbered or not, and the integer reaches `%@` as an object
pointer: the process crashes, in that locale only. One `%@` where the source has `%lld` does the same.
Nor may a translation read an argument the source doesn't pass: a `%@` added to a key that takes none,
such as `Answer ready`, fails too.

```
source:   From ^[%lld item](inflect: true) in your %@      (Int, String)
correct:  %2$@ içindeki %1$lld öğeden
wrong:    %@ içindeki %lld öğeden          reads the Int as an object
wrong:    %1$@ içindeki %2$lld öğeden      numbered, still swapped
```

It bites hardest where a plural category drops the numeral: Hebrew's dual, `מתוך שני פריטים ב%2$@`,
has no `%lld`, so without the `2$` its `%@` would be argument 1.

**A substitution reference read as a specifier.** Opening a plural key in Xcode rewrites the value
around one, `%1$@%#@items@`, moving the count into a `substitutions` entry with its own `argNum` and
`formatSpecifier` (`"items": { "argNum": 2, "formatSpecifier": "lld", … }`). The check reads
`%#@items@` through that entry, so it still catches a swapped number or type, and reports a reference
the localization doesn't declare.

**The `[tt]` flag on the wrong placeholder.** `%[tt]@` (numbered `%2$[tt]@`) goes on a `%@` holding a
name or a technical term, in the four locales whose guides ask for it. In Thai it goes where the name
sits against Thai text, and Foundation spaces a Latin value. In ja, zh-Hans and zh-Hant Foundation puts
quotation marks around a value in the locale's own script and leaves a Latin one bare, so it never goes
inside marks the string already has. The check reads it as a `%@` and refuses `[tt]` on a number or
before the position.

**A line that calls a Mac "this device".** A key whose English says "this device" carries a `mac` device
variation beside `other` in every locale, English included, which says `this Mac` as the system's own
strings do in the locale.

**The source, read from the other side.** A literal looked up with `bundle: #bundle` must be in its own
target's catalog. A localized literal with no bundle fails, as does a scan that finds no `#bundle`
literal at all, which would leave the check blind. A literal counts as a lookup in `Text`,
`String(localized:)` and the other calls `scripts/check-strings.py`'s `LOOKUP` names (the SwiftUI views
and modifiers that take a `LocalizedStringKey`, wrapped in `LocalizedStringKey("…")` or not), as
`.searchable`'s `prompt:` and as an element of `.accessibilityInputLabels`' array.

**A key the compiler writes otherwise.** An `Int` in the source is `%lld` in its key and a `String` is
`%@`, and a catalog with the other one is never found, so the reader gets the English. The source doesn't
say which a value is, so `scripts/ci.sh test` checks the keys the compiler extracted from the build it
tested, each against its own target's catalog.

**A key nobody looks up.** One that no string literal in its catalog's target spells fails. One marked
`"shouldTranslate": false` may be there for Xcode's export (below), and doesn't.

## What the checks can't see

**The bundle of a key made away from its lookup.** A `LocalizedStringKey` held in a variable and passed
in later, or a literal in a call `LOOKUP` doesn't name, isn't read as a lookup, so nobody checks that it
names `#bundle`.

**An argument's type, on another platform.** The tests' build is a Mac's. A key that only iOS or visionOS
compiles passes with either `%@` or `%lld`, whatever the value is.

**A key whose words are used for something else.** A string literal that spells it keeps it from counting
as unused, though that literal looks nothing up.

**The right-to-left mark.** A Hebrew or Arabic value that opens with a Latin name, as many open with
`Apple Intelligence` or `Private Cloud Compute`, starts with U+200F: a paragraph takes the direction of
its first strong character, so without the mark the whole line may lay out left to right. An Arabic
value ending in a Latin name or a placeholder, a full stop or ellipsis aside, ends with it too.

**A host's `%@` noun follows a fixed noun, never a possessive.** In the source's `in your %@` the host
fills in its own scope noun, in its own words, language, number and gender, so a translation can't
agree with it (`ton` or `ta`, `deinem` or `deiner`). Name the kind of thing and quote the host's word
after it, in the locale guide's quotes: `sección “%@”` (es, es-MX), `sektionen “%@”` (da),
`Bereich „%@“` (de), `section « %@ »` (fr) and `sektionen ”%@”` (sv). nb, it and tr have no possessive
to drop.

**No-break spaces (U+00A0)** inside `Apple Intelligence` and `Private Cloud Compute` in cs, de, es,
es-MX, fr, ko, nl, pl, ru, tr and uk, whose guides ask for them; fr joins two words at most
(`Private Cloud Compute`), and ja keeps the source's plain space. Also before de's ellipsis
(`wird gelesen …`) and, in cs, after a one-letter word (`a i k o s u v z`).

**A line that names the Settings app carries a `mac` device variation** beside `other` too, `System
Settings` as the system's own strings give it in the locale. The check can't tell that app from the
host's own settings, which AskCore's settings card means by `Settings`. AskCore's
`AskEnglishCatalogTests` checks the English of the line that names the app.

**Not for translation.** `Text(verbatim:)` for anything that isn't words: a value, a name the reader
typed, glue. "Private Cloud Compute", a name, and `%@%@`, the reveal renderer's format-only key, are
`"shouldTranslate": false`. If `-exportLocalizations` runs, it adds an empty key and a bare `%@`: mark
them the same way, since it recreates them if deleted.

**English capitals.** An item in a menu, a button with words on it and a heading in the list of chats take
title style ("Copy Answer", "Not Now"). The chips and the line over them, the lines, the hints and what
only VoiceOver says take sentence style. Where a key was first written the other way, the catalog's `en`
value carries the capitals, and the key and its translations stay as they are.

**The typographic apostrophe**, `’` (U+2019), in English and the Latin-script locales (`Sur l’appareil`,
`Ayarlar’dan`), and in Hebrew the *geresh* `׳` (U+05F3), not a quotation mark (`צ׳אט חדש`). The keys
keep the ASCII `'` that code and translations hang on, so an `en` value differs from its key there.
`AskEnglishCatalogTests`, in both test targets, fails an English line with a typewriter apostrophe.

**One register per locale, the one Apple's own copy uses**, in every string:

| Locale | Addressing the reader |
|---|---|
| fr, ru, tr | formal: `vous`; `Вы`, capitalized; `siz` (`deneyin`, `sorunuz`) |
| cs | formal `vy`: `Zkuste`, `vaše` |
| uk | formal `ви`: `Спробуйте`; "your" left out where the sentence reads without it (`у розділі %@`), a status line an action noun (`Міркування…`) |
| pl | second-person singular imperative (`Spróbuj`, `Zapytaj`), with `Twoje` capitalized; a progress line in the first person (`Czytam: %@…`) |
| id | `Anda`, left out where the sentence reads without it (`Ajukan pertanyaan lagi`); `obrolan` for chat, `app` for the app |
| th | `คุณ`, left out where the sentence reads without it; no `ค่ะ` or `ครับ` |
| ar | Modern Standard Arabic: `يمكنك` and `يرجى` for an instruction, a verbal noun for a button (`إضافة`, `كتابة`). Each name takes its gender in Apple's own Arabic: Apple Intelligence masculine (`ما زال`, `متوقف`), Private Cloud Compute feminine (`متاحة`), as `ذكاء Apple` and `الحوسبة السحابية الخاصة` are |
| da, de, nb, sv | `du` |
| es | `tú`, `tu`; the present perfect (`No se ha podido`), `Añadir`, `Ajustes`, `Prueba a` |
| es-MX | `tú`, `tu`, as Spain, with Mexico's words and tense: the preterite where Spain has the present perfect (`No se pudo`, kept over the es-419 guide's compound past), `Configuración`, `Agregar`, `Listo`, `Intenta` |
| it | `tu` |
| nl, pt-BR | `je`, `você` |
| vi | `bạn` |
| zh-Hans, zh-Hant | `你` |
| ja | です/ます, with "you" and "your" left out |
| ko | 합쇼체 for statements and ~세요 for instructions, never 당신 |
| he | gender-neutral: `ניתן ל־` or `יש ל־` for an instruction, a gerund for a button (`שליחה`, `ניסיון נוסף`), and no `שלך` where the definite article says it |

No native reader has checked the ar, cs, id, pl, th, uk and es-MX rows or Arabic's name genders; one
who does corrects the row and its strings. Outside Hebrew, a button's bare imperative (`Sil`,
`Kopyala`) is a command rather than address, as is a first-person status line (`Czytam…`).

**Right to left.** Check every horizontal layout in the demo in the right-to-left locales, Hebrew
(`-AppleLanguages (he)`) and Arabic (`-AppleLanguages (ar)`); `rotationEffect` isn't mirrored, even
where the layout is.

**Length.** Vietnamese and German run about 1.5 times English. A string in a fixed frame needs
`lineLimit` and `minimumScaleFactor`; one that is the only signal on screen, like the summarized marker,
wraps at full size with `fixedSize(horizontal: false, vertical: true)`, since German, Polish and
Vietnamese need three lines. A bare `fixedSize()` suits only a one-line label, like the tier caption.

## Editing a catalog

Edit in Xcode, by hand or by script, never by regenerating the file wholesale, which buries the real
change. The catalogs are the bytes Xcode writes: `" : "` after a key, two-space indents, every map's keys
in Xcode's own order, non-ASCII kept and no final newline. That order is a dictionary's, not the code
points', so no option of `json.dump` writes it, and the maintainers' push gate checks the files byte for
byte. A script saves with `ensure_ascii=False`, and then the maintainers' `xcstrings.py normalize`, or an
edit saved in Xcode, puts the rest in its place. After any edit:

```
python3 scripts/check-strings.py
```

`scripts/ci.sh checks` runs it, in CI and in the push gate, which runs it on every push, docs-only
included.
