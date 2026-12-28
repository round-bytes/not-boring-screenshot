# Not Boring Screenshot

An open-source screenshot app for macOS: capture or record an area, a window
or a display, then copy, save, drag out, annotate, pin or upload it. A capture
stays on your machine unless you upload it, and an upload goes only to your
own Google Drive or to a server you host yourself. The app is native (AppKit
and SwiftUI) on top of a shared Rust core that later Windows and Linux apps
will use too. The project runs no server of its own and collects no
telemetry.

## Features

- **Capture** an area, a window (with or without its shadow) or the display
  under the pointer, from global shortcuts (⌥⇧4 for an area and ⌥⇧3 for the
  display by default, all rebindable) or the menu bar. Capture Previous Area
  repeats the last area. Hold Control while capturing to copy straight to the
  clipboard.
- **All-In-One** (⌥⇧5): a selection you can move, resize, type a size for or
  lock to a shape before choosing what to capture.
- **Scrolling Capture** of a page, a list or a wide table that is longer than
  the screen: scroll it yourself, in any app, or let Auto-Scroll do it, and it
  becomes one picture, up to 16,384 pixels long. A header that stays put is in
  it once, and the picture grows beside the area while it scrolls.
- **Self-Timer**: select an area, then 3, 5 or 10 seconds to set it up.
- **Capture Text** (OCR) puts the text of an area on the clipboard, read on
  your Mac by the system's recogniser, with or without its line breaks.
- **Screen recording** of an area, a window or a display as an `.mp4` movie
  at up to 60 frames a second. Pause, restart or discard it from a small panel
  or with shortcuts; the menu bar icon stops it. The panel and the dimming
  round the area are never in the movie, and a recording is kept when the Mac
  sleeps, a display goes away or the app quits. What the Mac plays and a
  microphone can be recorded with it, each on a track of its own. Rings round
  the clicks, the shortcuts you press and a round picture from your camera can
  be put into the movie. Cut its beginning and end, or its sound, right from
  its thumbnail.
- **GIFs** of an area, a window or a display, made on your Mac at the frame
  rate, quality and width you choose. The thumbnail shows how far one is and
  can call it off, and the app can be used meanwhile.
- **Desktop icons** are left out of captures and recordings, and can be
  covered on screen with your wallpaper, a picture or a colour.
- **Freeze screen** keeps open menus and hover effects in the picture while
  you select, and a **magnifier** shows the pixels under the crosshair.
- **Quick-access thumbnails** after each capture: copy, save, Save As, drag
  out into any app, annotate, pin, restore recently closed, optional
  auto-close. ⌘C, ⌘S, ⌘W and ⌘E work on a clicked thumbnail.
- **Capture History** keeps recent captures on your Mac for a day, three days,
  a week or a month, or not at all: restore, copy, save, annotate or pin one,
  or clear them all. It holds a capture as last edited, never an older version.
- **File names** follow a pattern of your own, with the date, the time and a
  counter, or are asked for after each capture.
- **Annotation editor**: arrow, line, rectangle, filled rectangle, ellipse,
  pencil, highlighter, text, counter and spotlight; blur, pixelate or
  black-out redaction; crop, rotate, flip and resize; undo and redo, zoom
  and pan. A redaction replaces the pixels under it, so it cannot be undone
  by anyone who receives the image.
- **Backgrounds**: put a capture on a gradient, a colour, a blurred copy of
  itself or your own image, with padding, rounded corners, a shadow and a
  fixed shape, and add more screenshots to the same canvas.
- **Uploads**: send a screenshot, a recording or a GIF up from its thumbnail,
  a screenshot from the editor, or let screenshots, recordings and GIFs go up
  as they are made, and the link is on the clipboard. Uploads go to your own
  Google Drive or to Not Boring Cloud, a small server you host yourself;
  choose one in Settings › Cloud. See
  [docs/google-drive-setup.md](docs/google-drive-setup.md) and
  [cloud/README.md](cloud/README.md).
- **Pinned captures**: float any capture or image file above all windows;
  move, nudge, resize, fade, drag out into another app, or lock in place
  click-through.
- **Settings** for the save folder, after-capture actions, thumbnail side and
  auto-close, shortcuts, window shadow and the pointer in fullscreen
  captures, plus a welcome guide that sets up the permission and the
  capture keys and walks through a first capture.

## Building

Requirements: Xcode 26 or later (the app runs on macOS 14 or later), Rust
(via rustup) and
[XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
scripts/bootstrap.sh      # builds the Rust core and generates the Xcode project
scripts/build.sh          # Debug build; prints the path to the .app
scripts/test.sh core      # Rust tests
scripts/test.sh app       # Swift tests
```

The editor's timing test on a 6K image is slow in debug builds and runs only
when asked: `NBS_SLOW_TESTS=1 cargo test -p nbs-core --test blur_drag` (in
`core/`).

### Permissions

Capturing needs the Screen Recording permission, which macOS asks you to
confirm again from time to time. Four more are asked for only when you turn on
what needs them, and everything else works without them: for a recording,
Microphone, Camera, and Input Monitoring for showing the keys you press; for
a scrolling capture, Accessibility for Auto-Scroll. No other permission is
needed: the global shortcuts work without any.

### Signing

macOS forgets the Screen Recording permission of an ad-hoc signed app every
time it is rebuilt, so debug builds should be signed with an Apple Development
identity. Copy `apps/macos/Config/Local.xcconfig.example` to
`apps/macos/Config/Local.xcconfig` (gitignored) and set your team ID; the
example file explains where to find it. Without it the app still builds, signed
ad-hoc. Release builds are not notarized yet.

### Testing by hand

Capturing needs a screen and the permission grant, so it is checked by hand:
see [docs/manual-test.md](docs/manual-test.md).

## Known gaps

- **A recorded window has no clicks, keystrokes or camera** in its picture:
  they show when an area or a whole display is recorded.
- No update checks and no notarized builds: both need a release channel and
  a Developer ID certificate.

## Roadmap

Update checks, a video editor, editable project files, and the Windows and
Linux apps on the same core.

## Licence

MIT. See [LICENSE](LICENSE). Third-party software and the bundled Inter font
are listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md), also shown in
Settings › About › Acknowledgments.
