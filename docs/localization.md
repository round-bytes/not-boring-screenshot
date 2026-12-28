# Keeping text apart from logic

## Where it stands

The app is English only, and ready to be translated. All text a person reads in
the Swift app is in one String Catalog, and `Tests/LocalizationTests.swift` fails
when new text is written straight into the code.

## Design

- **One place for words:** `apps/macos/Resources/Localizable.xcstrings`,
  English as the source language.
- **Code uses names, not sentences.** Keys are added by hand and Xcode generates
  a Swift symbol for each, so a mistyped or deleted key does not compile:
  `String(localized: .menuCaptureArea)`. SwiftUI and AppKit use the same form.
  The build settings are in `project.yml`
  ([Apple's guide](https://developer.apple.com/documentation/xcode/using-generated-localizable-symbols-in-your-code.md)).
- **Comments** in the catalog say where a string shows, for the translator.

## Adding a string

1. Add the key to the catalog, named `area.what` (`settings.general.sounds`).
   A word used in several places goes under `common`.
2. Use it: `menu.captureArea` is `.menuCaptureArea`, and a value with
   `%(name)@` is `.theKey(name: …)`.
3. Keep key names free of digits followed by letters: `scaleTo1x` becomes
   `ScaleTo1X`.

The test also lists the literals nobody translates (brands, units, folder names,
file-name patterns, logs). Add to that list only for those.

## Rules

- Never build a sentence from pieces. One key per sentence, with placeholders.
- A sentence that shows a count uses the catalog's plural variants. A sentence
  that changes with a count but does not show it ("stops it" / "stops them") has
  one key for one and one for many: Xcode rejects a plural without its number.
- Dates, numbers and sizes go through `formatted()`. Units such as `px` and
  `pt` are written as they are.
- **Stored values are never translated.** Enum raw values, `UserDefaults`
  keys, file formats, shortcut names, URL commands and logs stay in English.
  A `title` returns localized text; `rawValue` is what is saved.
- File names from the user's pattern do not change with the language.
- The Rust core returns error **codes and data**; Swift chooses the words.
  Free-text detail from a server or the system may be shown after them.
- New tests compare against the catalog symbol, not an English literal. Many
  older tests still compare English; they pass only while tests run in English.
- Layouts allow about 40% longer text. See "Longer text" for where they do not.

## Longer text

Checked on 2026-12-28 by rendering the snapshot screens with every string
doubled (`-NSDoubleLocalizedStrings YES`), which is much harsher than a real
language. Most screens wrap. These cut off or overlap, and are to be fixed with
the first translation, when the real lengths are known:

- Quick Access card: the Copy and Save pills have a fixed width.
- Settings › Advanced: the labels under the history slider overlap.
- Settings › Shortcuts: the "Record Shortcut" field is cut off.
- Settings pop-ups with long choices are cut off (Quick Access, Advanced).
- Onboarding, shortcut step: the titles of the two choice cards are cut off.
- Editor at its narrowest width: a long "Done" pushes Save As over the tools.

Doubling also shows two things that are not bugs in our strings: a sentence
with two placeholders reads wrongly in its first copy, and the Self-Timer
pop-up is empty.

## Known limit

Generated symbols are reported not to fall back to English for a language that
is only partly translated
([forum report](https://developer.apple.com/forums/thread/815229)). So a
language ships only when complete. The test for that is written with the first
translation.

## Not covered yet

The web page a shared link opens (`cloud/src/view.ts`) is English and is not
part of the app's catalog.
