# Manual test checklist (Windows and Linux)

Results are from 2026-12-31 on a virtual Debian 12 desktop (Xfce, X11, 1440×900,
light, dark and with two pixels to a point). The Linux app ran there as it is, the
Windows app in Wine 12. Wine is not Windows: what it could not show is listed below.
`apps/desktop/linux/packaging/virtual-desktop.sh` starts the desktop.

A command can be given on the command line, such as
`openshot capture-area`.

## The list

| | Check | Linux | Windows, in Wine |
| --- | --- | --- | --- |
| 1 | First start: the welcome guide opens | Passed | Passed |
| 2 | Capture an area: the size shows by the pointer, and a card appears at the bottom left | Passed | Passed |
| 3 | Crosshair and magnifier, once switched on | Passed | Passed |
| 4 | Capture Window: the window under the pointer is tinted blue with its title | Passed | The tint only |
| 5 | Capture Fullscreen and Self-Timer: the red countdown is not in the picture | Passed | Passed |
| 6 | All-In-One: move and resize the frame, draw a new one, choose a mode | Passed | Passed |
| 7 | Capture Text: the notice shows it, and it is on the clipboard | Passed | Not possible |
| 8 | Scrolling Capture by hand of numbered lines: each is there once | Passed | Passed |
| 9 | Record Video, stop: a movie, with the controls above the dimmed screen | Passed | Passed |
| 10 | Trim: the window opens from the card, also from the upper of two | Passed | Opened |
| 11 | Card: its buttons, menu and preview | Passed | Passed |
| 12 | Editor: tools, typing, crop, the background panel, Save as | Passed | Passed |
| 13 | Pin: move and close | Passed | Passed |
| 14 | Capture History | Passed | Passed |
| 15 | Settings: each tab, the file-name question, recording a shortcut | Passed | Passed |
| 16 | The tray menu | Passed | Passed |
| 17 | The package or installer: install, update over a running app, remove. Settings stay | Installed, updated | Passed |
| 18 | Quit, or be closed by the installer, with a window open | Not tried | Passed |
| 19 | An `openshot://` link starts the app | Passed | Passed, with the link registered for all users |

After a crop the editor keeps showing the whole capture, dimmed outside the crop, as
the Mac app does. Only the crop is copied and saved.

## Not run yet

- **On a real Windows PC: everything.** Above all what Wine cannot show: the
  picture of a single window, text recognition, dragging a file out, links
  registered for one user, hiding desktop icons, menu icons and emoji. And whether
  Capture History opens in front of the cards: in Wine it sometimes did not.
- Signing in with Google and uploading, on both.
- Two displays, and two displays of different scale.
- A Wayland session, on GNOME and on KDE.
- The packages for 64-bit Intel and AMD PCs, and the `.rpm` ones. The `.deb` for ARM
  was installed and used; the others were only made and looked into.
