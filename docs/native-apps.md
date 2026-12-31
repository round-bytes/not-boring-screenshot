# Building the Windows and Linux apps

How the two apps are put together, how to add a feature, and what to build next.
The decision behind it is in [architecture.md](architecture.md).

This page is about the foundation in `apps/windows` and `apps/linux`. Most features
in the table below exist already in the full apps, `apps/desktop`: see
[native-desktop.md](native-desktop.md).

One feature works from end to end in both: capture the display, get a card, then
copy, save or close it. **Every other feature follows the same path.**

## The loop

```
shortcut, menu or command line
        │  Command
        ▼
   the app captures pixels            native, apps/windows and apps/linux
        │  Shot
        ▼
   Shell decides what happens         shared, core/crates/nbs-shell
        │  list of Effects
        ▼
   the app performs each effect       native
        │  a click on a card: CardAction
        └──────► back to Shell
```

- The **app** knows how to do things on its system. It never decides.
- The **shell** decides. It never opens a window or calls the system, so all of
  it is tested without a screen.
- The **core** (`nbs-core`, `nbs-cloud`) draws, stitches, encodes and uploads.

## Where things are

| What | Shared shell | Linux (Rust, GTK 4) | Windows (C#, WinUI 3) |
| --- | --- | --- | --- |
| Start, one copy running, command line | `command.rs` | `main.rs` | `Program.cs` |
| The loop: `run`, `ask`, `perform` | `shell.rs` | `app.rs` | `App.xaml.cs` |
| Taking pictures | `shot.rs` | `capture.rs` | `Capture.cs` |
| The card | `layout.rs` (places) | `card.rs`, `style.css` | `CardWindow.xaml` |
| Windows on top | | `place.rs` | `Native.cs` |
| Global shortcuts | `Shell::shortcuts` | not yet | `Shortcuts.cs` |
| Settings, file names, history | `settings.rs`, `names.rs`, `store.rs` | | |
| Texts from the shell | `texts.rs` | | |

C# reaches the shell through `apps/windows/bridge`, which only repeats its types.
Linux calls it directly.

## Adding a feature

Example: Capture Area.

1. **Read how it behaves** in [the v1 design](specs/2026-12-22-macos-v1-design.md),
   and look at the Mac app's folder for it.
2. **Shell.** Add `CaptureArea` to `Command` and to `Command::ALL`. If something
   new can happen afterwards, add an `Effect` and decide it in `shell.rs`. Write
   the test first.
3. **Follow the compiler.** `bridge/src/lib.rs` and Linux's `app.rs` stop compiling
   until they handle the new case. C# compiles without it and
   stops when it runs: add the case to the `switch` in `App.xaml.cs`.
4. **Native part**, one new file in each app: here the selection overlay. It
   returns an area or nothing, and decides nothing.
5. **Check**: extend `check.sh` and `check.ps1` with one line that would fail
   without the feature. Look at the pictures CI keeps.

A feature is done when it works in both apps, or the table below says why not.

## Rules

- No web views.
- The same decision in both apps belongs in the shell. Move it there when you
  notice the second copy.
- Slow work goes through `ask` / `Ask`, never on the UI's thread.
- Sizes, colours and motion come from the [design guide](design-guide.md). What
  both apps need goes in `layout.rs`.
- On Windows only `Native.cs` imports DLLs. On Linux only `place.rs` and
  `capture.rs` talk to X11.
- A menu item or a command appears once it works.
- One feature for each pull request, with CI green.

## What to build, in order

"Old code" is the Tauri version. Its Rust often moves over with few changes, its
web pages do not: `git show 87a55bd:apps/desktop/src-tauri/src/<file>`.

| # | Feature | Windows | Linux | Old code | Mac |
| --- | --- | --- | --- | --- | --- |
| 1 | Try both apps on real computers | Displays at 100% and 150% | GNOME, KDE and COSMIC on Wayland | | |
| 2 | Tray menu, made from `Command::ALL` | `Shell_NotifyIcon` | StatusNotifierItem (`ksni`) | `tray.rs` | `App` |
| 3 | Shortcuts on Linux | done | X11 key grabs; GlobalShortcuts portal | | |
| 4 | Capture Area | One Win32 window for each display | One full-screen window for each display | `flow.rs`, `screen.rs` | `Selection` |
| 5 | Capture Window | `EnumWindows`, Windows.Graphics.Capture | X11 window list; portal picker | `screen.rs` | `Capture` |
| 6 | The rest of the card: drag out, pin, delete | `DataPackage` | `gtk::DragSource` | `card.rs`, `pin.rs` | `QuickAccess`, `Pin` |
| 7 | Settings window and first run | WinUI `NavigationView` | GTK `Stack` with a sidebar | `settings_window.rs` | `Settings` |
| 8 | Editor | Wrap `EditorSession` in the bridge, as `nbs-ffi/src/editor.rs` does for Swift | Call `EditorSession` directly | `editor.rs` | `Editor` |
| 9 | Drive upload | Credential Manager | Secret Service | `drive.rs` | `Cloud` |
| 10 | Capture Text, Scrolling Capture, recording | Windows.Media.Ocr, Media Foundation | Tesseract, PipeWire with GStreamer | `text.rs`, `scrolling.rs`, `recording.rs`, `movie.rs` | `OCR`, `Scrolling`, `Recording` |
| 11 | Installers | MSIX or an installer, signed | `.deb`, then Flatpak | | |

Do 1 first: it may change how cards float on Linux, before more windows depend
on it.

## Known limits of the foundation

- **Linux cards** use X11, and XWayland on a Wayland desktop. Only plain X11 has
  been tried. KDE and COSMIC could use layer shell instead; GNOME cannot.
- **Linux on Wayland** captures all displays as one picture, because the portal
  gives it that way.
- **Windows cards** had square corners on CI's Windows Server. Even where Windows
  rounds a window itself, it does so by less than the design guide's 18.
- **Buttons and shortcuts** are not pressed by any check yet, only the command
  line is used. Try Copy, Save, Close and Alt+Shift+3 by hand.
- **Notices** use the system's notifications. The Mac app has a panel of its own.
- **Texts** are in English only, and the few button labels are in the apps.
- **Cards** appear and close without the design guide's motion.

## Building and checking

CI builds and tries both apps for every pull request, and keeps a picture of each
desktop with the run (`linux-desktop`, `windows-desktop`).

```sh
# The shared shell, on any computer
cd core && cargo test -p nbs-shell

# Linux, from any computer with Docker
docker build -t nbs-linux - < apps/linux/Dockerfile
docker run --rm -v "$PWD:/repo" -v nbs-linux-target:/target nbs-linux ./check.sh

# Linux, on Linux (needs Rust and libgtk-4-dev)
cd apps/linux && cargo run -- capture-display
```

```powershell
# Windows (needs Rust, the .NET 10 SDK and Visual Studio's C++ build tools)
apps/windows/build.ps1
apps/windows/check.ps1
```
