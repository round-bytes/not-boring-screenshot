# The full Windows and Linux apps

The apps in `apps/desktop`. `apps/windows` and `apps/linux` hold another version, see
[architecture.md](architecture.md#two-versions-of-the-windows-and-linux-apps).

Both are native, like the Mac app, and do the same things on Windows 10 and 11
and on Linux. The Rust core draws, crops, stitches, redacts and uploads for all
three systems, so a capture edited here looks the same as on a Mac.

| System | Windows are made with | Why |
| --- | --- | --- |
| macOS | AppKit and SwiftUI | As before |
| Windows 10 and 11 | Win32, Direct2D and DirectWrite | Part of Windows itself: nothing else to install, and see-through floating windows |
| Linux | GTK 4 and libadwaita | The desktop's own controls |

WinUI 3 was looked at for Windows. It cannot draw see-through floating windows,
which the cards, the overlay and the pins are, it needs a runtime of its own on
each PC, and its Rust interface is a preview.

## Where things are

- `core`: drawing, stitching, GIFs, Google Drive. Used by all three apps.
- `apps/desktop/shared`: what the Windows and Linux apps do apart from drawing windows:
  captures, history, settings, recordings, uploads, texts. It asks for windows,
  menus and dialogs through the `Shell` trait and has no toolkit in it. `views`
  holds the parts of the windows that are arithmetic: snapping, zooming, panes.
- `apps/desktop/linux/src`: `shell.rs` is GTK's `Shell`, `pages` the windows, `ui` the
  small parts they are made of, and `style.css` the look.
- `apps/desktop/windows/src`: `shell.rs` is Windows' `Shell` and `pages` the windows. In
  `ui`, a page is a tree of nodes (`node.rs`) that is laid out (`layout.rs`) and
  drawn (`paint.rs`) by the window (`window.rs`). Menus, text fields and file
  dialogs are Windows' own.
- `apps/desktop/shared/strings-desktop.json`: text only these apps have.
  `scripts/strings.py` joins it with the Mac app's catalogue into `strings.json`.
  No text is written in the code.
- `apps/desktop/shared/scripts`: `menu-icons.py` draws the tray menu's icons and
  `notices.py` writes `THIRD-PARTY-NOTICES.md`.

## Building

```sh
cd apps/desktop/linux && cargo run       # on Linux
cd apps/desktop/windows && cargo run     # on Windows
cd apps/desktop/shared && cargo test     # the tests of what both share
```

Installers go to `dist/`:

```sh
apps/desktop/windows/packaging/package.sh           # on a Mac or Linux
apps/desktop/linux/packaging/package.sh             # this machine's kind
apps/desktop/linux/packaging/package.sh x86_64      # for a 64-bit PC, from ARM
```

The Windows one needs `brew install mingw-w64 makensis` and
`rustup target add x86_64-pc-windows-gnu`. Linux packages are made in the
machine that `apps/desktop/linux/packaging/Dockerfile` describes, with this repo mounted
at `/repo`; `virtual-desktop.sh` beside it starts a desktop there to try the app.

Signing in with Google needs a client ID: from the environment
(`NBS_GOOGLE_CLIENT_ID` and `NBS_GOOGLE_CLIENT_SECRET`), or from the Mac app's
git-ignored `Local.xcconfig`. See [google-drive-setup.md](google-drive-setup.md).

## Not in this version

- Recordings have no sound, no camera and no pressed keys in them.
- A recording can be trimmed, resized and compressed. It cannot get a
  background, zooms or another pointer.
- Files are PNG, JPEG or WebP, not HEIC, and there are no editable project files.
- The name of a capture is not asked for after each one.
- Installers are not signed, so Windows warns before the first start.
- On Windows a screen reader does not read the parts the app draws itself, and
  scroll bars show the place but cannot be dragged.

## What differs by system

- The Linux packages need Debian 12, Ubuntu 23.04, Fedora 37, or a system as new
  as those.
- On Linux, Space previews a card after a click on it. On a Mac the pointer over
  it is enough.
- Text recognition is Windows' own. On Linux it is Tesseract
  (`tesseract-ocr`), which the package recommends.
- Hiding desktop icons is for Windows only.
- GNOME shows tray icons only with its AppIndicator extension, which Ubuntu has.
- Wayland keeps shortcuts and screen pictures to itself. The app runs through
  XWayland there. For shortcuts, bind a key in the system's settings to a command
  such as `openshot capture-area`.

What was tried, and where, is in [manual-test-desktop.md](manual-test-desktop.md).
