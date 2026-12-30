# The Windows and Linux app

The Mac app's features and look on Windows 10 and 11 and on Linux, with
[Tauri](https://tauri.app). The Rust core draws, crops, stitches, redacts and
uploads for all three systems, so a capture edited here looks the same as on a
Mac. The pages in `ui` draw the windows.

## Where things are

- `src-tauri/src`: capturing, files, windows, the tray and the system's own
  parts. `lib.rs` lists the commands the pages call.
- `ui`: one page for each window, with its script in `js` and its look in
  `css`. There is no build step and no package manager.
- `strings-desktop.json`: text only these apps have. `scripts/strings.py` joins
  it with the Mac app's catalogue into `ui/strings.json`. No text is written in
  the code.
- `scripts/menu-icons.py` draws the tray menu's icons from `ui/js/icons.js`.
- `scripts/notices.py` writes `THIRD-PARTY-NOTICES.md`.

## Building

```sh
cd apps/desktop/src-tauri
cargo test --lib          # the tests
cargo tauri dev           # the app, on Windows or Linux
```

Installers go to `dist/`:

```sh
apps/desktop/scripts/package.sh windows
apps/desktop/scripts/package.sh linux          # this machine's kind
apps/desktop/scripts/package.sh linux x86_64   # for a 64-bit PC, from ARM
```

Windows installers can be made on a Mac: `brew install mingw-w64 makensis`,
`rustup target add x86_64-pc-windows-gnu` and
`cargo install tauri-cli --version 2.13.1 --locked`. Linux packages are made in
the machine that `scripts/linux.Dockerfile` describes, with this repo mounted at
`/repo`.

Signing in with Google needs a client ID: from the environment
(`NBS_GOOGLE_CLIENT_ID` and `NBS_GOOGLE_CLIENT_SECRET`), or from the Mac app's
git-ignored `Local.xcconfig`. See
[docs/google-drive-setup.md](../../docs/google-drive-setup.md).

## Not in this version

- Recordings have no sound, no camera and no pressed keys in them.
- A recording can be trimmed, resized and compressed. It cannot get a
  background, zooms or another pointer.
- Files are PNG, JPEG or WebP, not HEIC, and there are no editable project files.
- The name of a capture is not asked for after each one.
- Installers are not signed, so Windows warns before the first start.

## What differs by system

- The Linux packages need Debian 12, Ubuntu 22.04, or a system as new as those.
- On Linux, Space previews a card after a click on it. On a Mac the pointer over it
  is enough.
- Text recognition is Windows' own. On Linux it is Tesseract
  (`tesseract-ocr`), which the package recommends.
- Hiding desktop icons is for Windows only.
- The tray menu has icons on Windows. Linux trays show its text only.
- GNOME shows tray icons only with its AppIndicator extension, which Ubuntu has.
- Wayland keeps shortcuts and screen pictures to itself. The app runs through
  XWayland there. For shortcuts, bind a key in the system's settings to a command
  such as `not-boring-screenshot capture-area`.

## Tried so far

The checks are in [docs/manual-test-desktop.md](../../docs/manual-test-desktop.md).
They ran on a virtual Linux desktop (Debian 12, Xfce, X11). **The Windows app has
been compiled but never started**: that needs a Windows PC. Wayland and the Intel Linux
packages have not been tried either.
