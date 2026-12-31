# Architecture

**Every app is native to its system, on one shared Rust core.** No window, panel
or page of any app is a web view, so no Tauri, Electron or similar.

Decided 2026-12-22, confirmed 2026-12-31. A pull request that goes against this
page should change this page first, and say why.

## Why

| Approach | What it costs | Outcome |
| --- | --- | --- |
| Rust core with web pages for the UI (Tauri) | Looks the same everywhere and native nowhere; the selection overlay may open late | Rejected |
| Three separate native apps | The editor, the renderer and uploads written three times, drifting apart | Rejected |
| **Native UI for each system on a shared Rust core** | The UI is written once per system | **Chosen** |

A screenshot tool is judged by how fast the overlay appears and by how well it
fits the desktop. That is worth more to us than having less UI code.

A Tauri version for Windows and Linux was tried in December 2026 and dropped. It
is in the git history at `87a55bd`, useful for looking up how a flow worked.

## What goes where

| Shared, in `core/` | Native, in `apps/<system>/` |
| --- | --- |
| The annotation document, tools, selection, undo | Capturing and recording the screen |
| Drawing: annotations, backgrounds, blur, redaction | Windows, panels, menus, the tray or menu bar |
| Stitching a scrolling capture | Global shortcuts and permissions |
| GIF and WebP encoding | Clipboard, drag and drop, files |
| Uploading to Google Drive | Text recognition, video encoding, secret storage |

The Windows and Linux apps share one more layer, `core/crates/nbs-shell`: settings,
file names, the history and what follows a capture. The Mac app has its own in Swift.

The test for new code: if two systems must give the same result, it belongs in
the core. If it calls the system or decides how the app feels, it is native.

The look comes from the [design guide](design-guide.md): same sizes, colours and
motion, drawn with each system's own controls, fonts and symbols.

## The apps

| System | UI | Calls the core through | State |
| --- | --- | --- | --- |
| macOS 14+ | AppKit and SwiftUI | UniFFI (Swift) | Built |
| Windows 10 and 11 | WinUI 3 in C#, with plain Win32 windows for the overlay | UniFFI (C#), see below | Foundation |
| Linux | GTK 4 in Rust | Directly, as a Rust crate | Foundation |

How to continue the last two: [native-apps.md](native-apps.md).

### Windows

- **Bindings.** The newest `uniffi-bindgen-cs` (0.12.1) is made for UniFFI 0.32
  and the Mac's bindings use 0.33, which has another format. So the app has a small
  bridge crate of its own on 0.32, `apps/windows/bridge`.
- **Overlay.** It must cover displays of different scales and appear at once,
  which is why it is a plain Win32 window.

CI builds it and starts it. It still has to be tried on a real Windows PC.

### Linux

One app and one codebase for every distribution. What differs between Linux
systems is the desktop, not the distribution.

**Packages**, each built once per processor type (x86_64 and ARM):

| Package | Covers |
| --- | --- |
| `.deb`, built on Ubuntu 24.04 (GTK 4.14) | Ubuntu 24.04, Pop!_OS 24.04, Linux Mint 22, Debian 13, and newer |
| Flatpak, which brings its own GTK | Fedora, Arch, openSUSE, and older systems such as Ubuntu 22.04 and Debian 12 |

**Desktops**, as of December 2026:

| On Wayland | Screen capture | Global shortcuts | Floating cards and pins on top |
| --- | --- | --- | --- |
| GNOME (Ubuntu, Debian, Fedora) | Portal | Portal, from GNOME 48 | No supported way yet |
| KDE Plasma | Portal | Portal | Layer shell |
| COSMIC (Pop!_OS 24.04) | Portal | None yet | Layer shell |

- **Portal** means `xdg-desktop-portal`, the system's own way to let an app
  capture. It may ask the user for permission.
- **Where shortcuts are missing**, the user binds a key in the system's settings to
  a command, such as `openshot capture-area`.
- **Cards and pins on GNOME** are the main risk. XWayland can keep a window on top,
  but GTK has deprecated its X11 support. Try this on a real desktop before
  anything else.
- **On X11** none of these limits apply.

## Two versions of the Windows and Linux apps

Two people made them native on the same day. Both versions are kept, and each has
its own folder, until the team chooses one or joins them.

| | Foundation | Full apps |
| --- | --- | --- |
| Folders | `apps/windows`, `apps/linux` | `apps/desktop/windows`, `apps/desktop/linux`, `apps/desktop/shared` |
| Windows is made with | WinUI 3 in C#, with a bridge to the core | Win32 and Direct2D in Rust |
| Linux is made with | GTK 4.14 | GTK 4.8 and libadwaita |
| Shared decisions | `core/crates/nbs-shell` | `apps/desktop/shared` |
| Does | Captures the display, card, copy, save | Nearly all the Mac app does |
| Tried | By CI on Windows Server and Ubuntu | By hand on a virtual Linux desktop, and in Wine |
| Missing | Everything after the first feature | CI, a try on a real Windows PC |
| More | [native-apps.md](native-apps.md) | [native-desktop.md](native-desktop.md) |

`names.rs`, `settings.rs`, `shot.rs` and `store.rs` are in both `nbs-shell` and
`apps/desktop/shared`. They come from the same files, so join them first.

## Details

How each feature behaves on the Mac, which is what the other apps follow:
[the v1 design](specs/2026-12-22-macos-v1-design.md) and
[settings, shortcuts and windows](specs/2026-12-22-reference-parity.md).
