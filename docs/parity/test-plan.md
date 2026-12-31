# Test plan

## Levels

| Level | Where | Run with | Covers |
| --- | --- | --- | --- |
| Core unit and golden-image | `core/crates/*` | `scripts/test.sh core` | Document model, rendering, stitching, GIF, cloud clients |
| App unit and snapshot | `apps/macos/Tests` | `scripts/test.sh app [Class]` | State, settings, layout, flows with fakes |
| Windows and Linux shell | `core/crates/nbs-shell` | `cargo test -p nbs-shell` in `core/` | Commands, effects, settings, names, history |
| Windows and Linux apps | `apps/windows/check.ps1`, `apps/linux/check.sh` | CI, or by hand | The real app: captures and cards |
| Windows and Linux app | `apps/desktop/shared`, `apps/desktop/linux`, `apps/desktop/windows` | `cargo test` in each | Settings, names, the capture store, movies, GIFs, text, snapping, zooming, layout |
| By hand, Windows and Linux | [../manual-test-desktop.md](../manual-test-desktop.md) | a person or a virtual desktop | The same flows on those systems |
| By hand | [../manual-test.md](../manual-test.md) | a person or computer control | Permissions, real screens, shortcuts, motion |

## Rules for each requirement

1. Write the failing test first where the behaviour can be tested without a
   screen (all logic, most layout and state).
2. Add a numbered flow to `docs/manual-test.md` for what only a real screen
   shows.
3. The pull request names the requirement IDs it closes.
4. A requirement is **done** when: tests pass, the manual flow passes on a
   built app, new text is in the String Catalog, Reduce Motion and VoiceOver
   labels are checked, and requirements.md is updated.

## Photographs of our screens

The snapshot tests draw our screens without a display, where glass, switches and
window buttons look wrong. For a comparison, photograph the real windows: set
`TEST_RUNNER_NBS_SCREEN_PHOTOS=1` and `TEST_RUNNER_NBS_SNAPSHOT_DIR=<folder>` and
run the snapshot classes. The windows show on the screen for a moment; only our
own windows are in the pictures. See `Tests/ScreenPhoto.swift`.

## Parity check

For each screen or flow, do the same steps in the reference and in our app, on the
same content, and record: same / different but accepted / different. For motion,
compare our screen recording with the clip from
[animation-spec.md](animation-spec.md) frame by frame.

## Core flows

Run these after every phase; they are what a user does all day.

| Flow | Steps | Expected |
| --- | --- | --- |
| F1 Capture and paste | Area shortcut, drag, Copy on the card, paste | Exact pixels, card gone |
| F2 Capture and save | Fullscreen shortcut, Save | One file, named by the pattern |
| F3 Annotate | Capture, Annotate, one arrow, one redaction, one text, Save As | File shows all three; redacted pixels unrecoverable |
| F4 Pin | Capture, Pin, move, change opacity, lock, unlock, close | Each works; the card is unaffected |
| F5 Recover | Close a card, restore it; then restore from history | Same image back |
| F6 Scroll | Scrolling capture of a long page | One picture, no seam, repeated header or window that floats over the page; scrolling back adds nothing |
| F7 Text | Capture Text on a paragraph and on a link | Clipboard holds it |
| F8 Record | Record an area with sound, pause, resume, stop, trim | Plays, sound in step |
| F9 GIF | Record a GIF, save | Animates, within the chosen width |
| F10 Upload | Upload a capture | Link on the clipboard opens it |
| F11 First run | Fresh preferences and no permission | Welcome guide reaches its last screen, then a first capture works |

## Edge cases every capture feature is tried against

Two displays of different scale, one arranged left of or above the other; a
full-screen app; another Space; a display unplugged mid-capture; Screen
Recording permission taken away; a missing save folder; a very small and a very
large selection; a longer translation (pseudo-language) in place of English.
