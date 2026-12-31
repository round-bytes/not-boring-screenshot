# Phases

Each phase ends with a working app, passing tests and one reviewable pull
request (large phases: one per group of requirements).

| Phase | Delivers | Requirements | Done when |
| --- | --- | --- | --- |
| 0 Baseline | Toolchain, build, all tests, core flows F1-F11 on today's app | every "Have" | Results recorded; failures become bugs or a status change |
| 1 Translation foundation | All text in a String Catalog | [localization](../localization.md) | No literal UI text in Swift; a test enforces it; English looks unchanged |
| 2 Capture and small gaps | QR, Option for no shadow, Background preset on capture, WebP, 5:4, the "Check" items, defaults decision | CAP-10..12, 15, 16, OCR-04, ANN-03, APP-05 | Tests and manual flows pass |
| 3 Editor | Curved arrow, text styles, smooth blur, smart highlighter, colour picking, project files | ANN-04..11 | Golden images for every new style |
| 4 Card, history, pins and feel | History strip with filters, swipes, card menu, motion matched to clips | QAO-04, 06, 07, HIS-02..05 | Parity check against clips M01-M13 |
| 5 Recording | Do Not Disturb, click and keystroke options, camera shape, meter, window overlays | REC-04..10 | F8, F9 and clips M16, M17 |
| 6 Automation and release | URL scheme API, update checks, notarized build | APP-04, APP-06 | A notarized build updates itself |
| 7 Video editor (5.0) | Smart zoom, cursor, backgrounds, aspect export, motion blur | VID-02..05 | Separate design first |
| 8 Cloud extras (dropped) | Expiry and password for links | CLD-02 | - |

## Why this order

Text moves first: every later phase adds strings, and moving them afterwards
would mean touching each screen twice. Motion (phase 4) waits for the clips.
The video editor is the largest piece, and its 5.0 parts cannot be compared with
the installed 4.8.11, so it is last.

## Needed from the team

| Needed | For phase |
| --- | --- |
| Clips and pictures from [animation-spec.md](animation-spec.md) | 4, 5 |
| Decision on differing defaults | 2 |
| Apple Developer ID and a place to publish updates | 6 |
| Whether 5.0 features are wanted, and a way to see 5.0 | 7 |
| Which languages come first (nothing is translated until then) | after 1 |

## Progress (2026-12-28)

**Phase 0.** The toolchain is installed (Rust 1.101.0 through `brew install
rustup`; `scripts/build-core-macos.sh` finds it by itself). The app builds.
`scripts/test.sh core`: 458 passed, 9 ignored. `scripts/test.sh app` before any
change: 1247 tests, 37 skipped, 2 failing:

- `PinControlsTests.testControlsFollowThePinsSize`
- `PinControlsTests.testALockedPinCannotBeMovedResizedOrClosedByKeys`

Both were half-point rounding differences on the Mac used, fixed on 2026-12-29: a
pin now always lies on whole points. Still open: core flows F1-F11 by hand.

**Phase 1.** Done. Text is in the catalog and a test enforces it
([localization](../localization.md)). The 355 snapshot pictures are identical
before and after the move, so English did not change. `scripts/test.sh app`
afterwards fails only the two tests above. A doubled-text render found a few
layouts that would clip; they are listed in
[localization](../localization.md#longer-text) and wait for the first
translation.

**Phase 2.** Built: the Background preset on capture, WebP, 5:4, QR codes,
desktop widgets left out with the icons, and the notch strip cut off full-screen
apps. Option for no shadow was already there; "Reset All Warning Dialogs" is
out, as none of our dialogs can be silenced. `scripts/test.sh core`: 462
passed, 9 ignored. `scripts/test.sh app` fails only the two Pin tests above.
Still open: the manual steps in [manual test](../manual-test.md) 11h and 11e
(widgets and the notch need a real screen), and the decision on the defaults
that differ.

**Phase 3.** Built: the curved arrow, seven text styles with paragraphs, Secure
and Smooth Blur, Option-drag to duplicate, the highlighter snapping to text, a
colour picker with My Colors, pictures dropped onto the canvas, and editable
`.openshotproject` files. New styles have golden images. `scripts/test.sh core`: 488
passed. `scripts/test.sh app` fails only the two Pin tests above. Still open:
the manual steps 62a-62h in [manual test](../manual-test.md) (a real screen),
and the reference's text rotation handle, which no requirement asks for.

**Phase 4.** Built: Capture History as a strip with filters, app icons and
ages; the card menu's Save All, Flip Horizontally, Scale Retina to 1x and Move
to Trash; two-finger swipes on a card. `scripts/test.sh app`: 1305 tests, 37
skipped, failing only the two Pin tests above. Not done: motion matched to
the reference, which needs clips M01-M13 ([animation spec](animation-spec.md)), so
this phase is not finished. Still open: the manual steps in
[manual test](../manual-test.md) 11f and 7.13a-7.13b on a real screen.

**Phase 5.** Built: click style (filled, animated), keystroke size and theme,
square and wide camera, microphone meter with a silent-microphone notice,
Presenter Overlay, window recordings with clicks, keys and camera, and leaving
notifications out. macOS gives apps no way to switch Do Not Disturb on, so
REC-04 stays partial.

**Phase 6.** Built: the `openshot://` commands (off until switched
on in Settings › Advanced) and `scripts/release.sh`. Not built: update checks,
which need somewhere to publish. The release script has never run, as there is
no Developer ID here.

**Phase 7.** Built: Style in the Trim window: background, shape, spacing,
corners, shadow, zoom on clicks, motion blur and click rings. No separate
design was written first; [ui-spec](ui-spec.md#video-style) describes what was
built. Not built: a smooth or resized pointer. It was designed from the 5.0
notes: 4.8.11 only trims and converts a recording.

**Phase 8.** Dropped on 2026-12-30: expiry and password needed a server of our
own, and uploads go only to Google Drive now.

**Tests after phase 8.** Core 489 passed; app 1325 (38 skipped),
failing only the two Pin tests above. No phase from 4 on has had its manual
steps run on a real screen.

**Closer to the reference (2026-12-28).** From its settings and pages: Do Not
Disturb through two shortcuts, zoom that follows the pointer, a pointer that can
be smoothed and resized, and the editor's quality, size, volume and mono.
App tests: 1337 run, 39 skipped, failing
only the two Pin tests. One recording with the new pointer setting was made on a
real screen and opened in the editor. The reference itself could not be driven, so
none of this is compared side by side.

**Built from the reference's settings (2026-12-28).** Read from the labels in the
installed 4.8.11: keystrokes at the top, a blur switch and a preview for them;
the crosshair while Command is held; Use System Default Shortcuts; UTC time in
file names; sound on a single track; its video and GIF sizes and frame rates.
Its menu's order and icons, from a picture of it. Its program names only H.264,
so there is no encoder choice to build. Undo and Redo from the keyboard and the
Edit menu did nothing in the editor before our work too; fixed.

**Editor compared side by side (2026-12-29).** Options, widths, sizes, arrow
shapes, menus, the lock and picking drawings up now follow the reference; the
numbers are in the [UI spec](ui-spec.md). Scrolling capture no longer repeats a
button that floats over the page. Known limits there: a piece of the page's
scroll bar can show, and a page of near-identical blocks can stop partway. The
picture now stays centred when the editor's window is resized. App tests: 1353
run, 39 skipped, failing only the two Pin tests.

**History and pins compared side by side (2026-12-29).** The strip's sizes, chips,
pictures and menus, and a pin's controls, scrolling, keys, opacity and menu now
follow the reference; see the [UI spec](ui-spec.md). The two Pin tests pass.

**Settings compared side by side (2026-12-29).** Every tab but About, and the four
sheets, now follow the reference's layout; see the [UI spec](ui-spec.md). New:
file names from the app, the window's title, month and day names, AM/PM and
random characters; Remove illegal characters; Add Screenshot From File (⌘I) in
the editor; click colours by name, a place to try a click, and a keystroke
preview on the real screen. App tests: 1344 run, 39 skipped, none failing.

**Menus compared side by side (2026-12-29).** The menu bar menu has the
reference's row height and glyph size, and our own glyphs for Capture Previous
Area, Open and Pin; headings in menus are as large as the items. Photographs of
our menus come from `MenuPhotoTests` (set `NBS_MENU_PHOTO_DIR`; each menu shows
on the screen for half a second). App tests: 1349 run, 43 skipped, none failing.

**Countdown and scrolling capture compared side by side (2026-12-29).** The
countdown is a red pill at the top of the screen, with the screen dimmed but for
the area. Scrolling capture has solid buttons by themselves and a much larger
picture so far. Our screens are now photographed on the real display for the
comparison. The
magnifier is now a rounded square with two bars, after the picture on the
reference's website.

**Card preview, done.** A recording's card has a preview button at the top right
and Trim at the bottom left, and Space previews the card under the pointer.

**Last comparisons, done.** Open from Clipboard in the menu bar menu, the save
question on closing the editor, larger keystrokes, and GIF up to 60.

**Recording editor, done.** A typed size, up to 200% volume, and the estimated
file size.

**The small things, done (2026-12-29).** The scrolling capture's help guide, quick
tips over the card, copying a link as an upload starts, upload quality, recently
uploaded media in the menu, and leaving the after-capture actions out for the
shortcuts that name their own.

**Zooms and the pointer, done.** Zooms are placed by hand on a lane under the
strip. The pointer is drawn in the shape it had. Editing it later stays a choice
made before recording: drawing it into 20 s of a Retina display took 14 s.

**Tried on the real screen.** `LiveTests` (set `NBS_LIVE_DIR`) records one window
of another app with rings, keys and a stand-in camera, fits the highlighter to
real text, sends a trackpad swipe to a card, drops a file on the canvas and cuts
the strip beside the camera housing.

**Windows and Linux (2026-12-31).** Both are native, and the Tauri version of
2026-12-30 was removed. There are two versions of each for now, see
[architecture.md](../architecture.md#two-versions-of-the-windows-and-linux-apps):

- A foundation on `nbs-shell`, with one feature from end to end and checks in CI.
  What comes next is in [native-apps.md](../native-apps.md).
- The [full apps](../native-desktop.md) in `apps/desktop`, after the Mac app's
  windows. Most flows were run on a virtual Linux desktop, the Windows app there in
  Wine; the [results are listed](../manual-test-desktop.md). The Windows app still
  has to be tried on a Windows PC.

**Pending.** Checking for updates (needs a place to publish) and a notarized build
(needs an Apple Developer ID).

**Left out on purpose.** Team features, Reset All Warning Dialogs, the question about
usage statistics, and comparing the light look.

**Not tried yet.** Presenter Overlay (needs a person in front of the camera) and
hiding desktop widgets on a desktop that has some.
