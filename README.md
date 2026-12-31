# Openshot

An open-source screenshot app for macOS, Windows and Linux: capture or record
an area, a window or a display, then copy, save, drag out, annotate, pin or upload
it. A capture
stays on your machine unless you upload it, and an upload goes only to your
own Google Drive. The project runs no server of its own and collects no
telemetry.

The Mac app is native (AppKit and SwiftUI) on a Rust core. The Windows and Linux
apps are native too, on the same core. [docs/architecture.md](docs/architecture.md)
has the decision. There are two versions of them for now: the full apps in
`apps/desktop` ([docs/native-desktop.md](docs/native-desktop.md)) and a foundation
in `apps/windows` and `apps/linux` ([docs/native-apps.md](docs/native-apps.md)).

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
  your Mac by the system's recogniser, with or without its line breaks. A QR
  code in the area gives its content instead.
- **Screen recording** of an area, a window or a display as an `.mp4` movie
  at up to 60 frames a second. Pause, restart or discard it from a small panel
  or with shortcuts; the menu bar icon stops it. The panel and the dimming
  round the area are never in the movie, and a recording is kept when the Mac
  sleeps, a display goes away or the app quits. What the Mac plays and a
  microphone can be recorded with it, each on a track of its own, with a level
  meter. Rings round the clicks, the shortcuts you press and a picture from your
  camera can be put into the movie, and notifications left out of it. Cut its
  beginning and end, or its sound, right from its thumbnail, and give it a
  background, another shape or a zoom on each click.
- **GIFs** of an area, a window or a display, made on your Mac at the frame
  rate, quality and width you choose. The thumbnail shows how far one is and
  can call it off, and the app can be used meanwhile.
- **Desktop icons** and widgets are left out of captures and recordings, and
  the icons can be covered on screen with your wallpaper, a picture or a
  colour.
- **Freeze screen** keeps open menus and hover effects in the picture while
  you select, and a **magnifier** shows the pixels under the crosshair.
- **Quick-access thumbnails** after each capture: copy, save, Save As, drag
  out into any app, annotate, pin, restore recently closed, optional
  auto-close. ⌘C, ⌘S, ⌘W and ⌘E work on a clicked thumbnail. Swipe one
  away with two fingers; its menu flips it, scales it to 1x or moves it to
  the Trash.
- **Capture History** keeps recent captures on your Mac for a day, three days,
  a week or a month, or not at all, in a strip across the top of the screen:
  filter by kind, restore, copy, save, annotate or pin one, or clear them all. It holds a capture as last edited, never an older version.
- **Formats**: PNG, JPEG, HEIC or WebP.
- **File names** follow a pattern of your own, with the date, the time and a
  counter, or are asked for after each capture.
- **Annotation editor**: arrow (curved too), line, rectangle, filled
  rectangle, ellipse, pencil, highlighter that snaps to text, seven text
  styles, counter and spotlight; secure or smooth blur, pixelate or black-out
  redaction; a colour picker with your own colours; crop, rotate, flip and
  resize; undo and redo, zoom and pan. Secure Blur, Pixelate and Black Out
  replace the pixels under them, so they cannot be undone by anyone who
  receives the image; Smooth Blur is for looks, not for secrets. Save As can
  keep a screenshot as an editable project, which holds the original pixels.
- **Backgrounds**: put a capture on a gradient, a colour, a blurred copy of
  itself or your own image, with padding, rounded corners, a shadow and a
  fixed shape, and add or drop more screenshots on the same canvas. A saved preset
  can be applied to every screenshot as it is taken.
- **Uploads**: send a screenshot, a recording or a GIF up from its thumbnail,
  a screenshot from the editor, or let screenshots, recordings and GIFs go up
  as they are made, and the link is on the clipboard. Uploads go to your own
  Google Drive: press Sign in with Google in Settings › Cloud. A build needs a
  Google client ID for that, see
  [docs/google-drive-setup.md](docs/google-drive-setup.md).
- **Pinned captures**: float any capture or image file above all windows;
  move, nudge, resize, fade, drag out into another app, or lock in place
  click-through.
- **Commands by link**: once allowed in Settings › Advanced, scripts and
  launchers can start captures with `openshot://capture-area` and
  the like.
- **Settings** for the save folder, after-capture actions, thumbnail side and
  auto-close, shortcuts, window shadow and the pointer in fullscreen
  captures, plus a welcome guide that sets up the permission, the capture
  keys, opening at login, hiding desktop icons and where uploads go.

The Windows and Linux apps are younger and do less, above all in recordings:
[docs/native-desktop.md](docs/native-desktop.md) says what they leave out and how
to build them.

## Building

Requirements for the Mac app: Xcode 26 or later (the app runs on macOS 14 or later), Rust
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

- No update checks and no notarized builds yet: both need a release channel
  and a Developer ID certificate. `scripts/release.sh` is ready for the second.
- The Windows and Linux apps can only capture a display so far.
- A window moved to another display while it is recorded is not followed there.

## Roadmap

Update checks, matching the reference further
([docs/parity](docs/parity/roadmap.md)), then a native Windows app and a native
Linux app.

## Licence

MIT. See [LICENSE](LICENSE). Third-party software and the bundled Inter font
are listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md), also shown in
Settings › About › Acknowledgments.
