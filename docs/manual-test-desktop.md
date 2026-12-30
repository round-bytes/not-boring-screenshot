# Manual test checklist (Windows and Linux)

Results are from 2026-12-30 on a virtual Debian 12 desktop (Xfce, X11, 1440×900,
and once at 2560×1600 with two pixels to a point). Windows: none of these has been
run yet. `scripts/linux-desktop.sh` starts the virtual desktop.

A command can be given on the command line, such as
`not-boring-screenshot capture-area`.

## Passed on Linux

1. First start: the welcome guide opens, in the light and the dark look.
2. Alt+Shift+4, drag an area: the size shows by the pointer, and a card with the
   capture appears at the bottom left.
3. Capture Window: the window under the pointer is tinted blue with its title.
   The picture has the title bar and lies on the wallpaper.
4. Capture Fullscreen and Self-Timer: the red countdown is not in the picture.
5. All-In-One: move and resize the frame, draw a new one outside it, choose a mode.
6. Capture Text on two lines: the notice shows them, and they are on the clipboard.
7. Scrolling Capture by hand, 78 numbered lines: each is there once.
8. Auto-Scroll, 300 numbered lines: each line from the frame's top on is there once.
9. Record Video, scroll, stop: an H.264 movie. The controls are above the dimmed
   screen and not in the movie.
10. Record GIF: the area's size, and it plays.
11. Trim to the first half: the movie has half its pictures.
12. Card: Copy, Save, pin, close, right-click menu, double click opens the editor,
    and dragging it out gives the other app a file with the capture's name. After a
    click on the card, Space shows the capture large.
13. Editor: each tool, undo and redo, crop with Enter, Ctrl+C copies the cropped
    picture, the background panel with the desktop's wallpaper, the question on
    closing with changes.
14. Pin: zoom with the wheel, the menu, Lock lets clicks through.
15. Capture History: filters and Restore.
16. Settings: each tab against the Mac's. The tray menu.

## Not run yet

17. Signing in with Google and uploading.
18. Two displays, and two displays of different scale.
19. A Wayland session, on GNOME and on KDE.
20. The packages for 64-bit Intel and AMD PCs. The ones for ARM were installed and
    used; these were only checked for the libraries they need.
21. Everything above on Windows 10 and 11, with hiding desktop icons, Windows' text
    recognition, the installer and the uninstaller.
