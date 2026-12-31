# Manual test checklist (macOS)

Run this after `scripts/bootstrap.sh && scripts/build.sh`, on a build signed
with your Apple Development identity (see the README). Steps marked
**[2 displays]** need a second display; steps marked **[mixed scale]** need
one Retina and one non-Retina display. Skip those you cannot run and note it.

Launch the app with `open apps/macos/.derived/Build/Products/Debug/Openshot.app`.
Shortcut presses are logged; to watch them, run
`log stream --predicate 'subsystem == "com.roundbytes.notboringscreenshot"'`.

## 1. App shell

1. The menu bar shows the app's glyph (a rounded pane outline with its
   bottom-right corner curled and filled), legible in light and dark menu
   bars; there is no Dock icon. In Finder, the app shows the glass pane icon
   with the white peeling corner on a blue ground (and a navy pane in dark
   mode on macOS 26).
2. The menu is a standard menu with a glyph beside each feature, in order:
   All-In-One (⌥⇧5), Capture Area (⌥⇧4), Capture Previous Area (disabled until
   an area has been captured), Capture Fullscreen (⌥⇧3), Capture Window,
   Scrolling Capture, Self-Timer, Capture Text (OCR) and Record Screen (each
   with its shortcut if set); Hide Desktop Icons (a checkmark while it is on);
   Open…, Pin to the Screen…; Capture History…, Overlays ▸ (Restore Recently
   Closed, Close All Overlays, Hide/Show Pinned, Unlock All Pinned, Close All
   Pinned); About Openshot… (opens Settings on the About tab),
   Welcome Guide… (section 2); Settings… (⌘,); Quit (⌘Q).
   There is no separate version line; the
   version is on the About tab. Check the icons in light and dark mode.
3. Settings… opens the settings window and a Dock icon appears; closing the
   window removes the Dock icon.
4. Settings › Shortcuts: record a new shortcut for Capture Area. The menu item
   shows the new shortcut and pressing it starts an area capture. Restore ⌥⇧4.
5. Settings › General › Start at login: turn it on, check System Settings ›
   General › Login Items lists the app, turn it off again.
5a. The settings window shows these tabs, in order: General, Wallpaper,
    Shortcuts, Quick Access, Recording, Screenshots, Annotate, Cloud,
    Advanced and About. Every tab is 600 points wide with its labels in one
    right-aligned column ending in colons; switching tabs resizes the
    window to the pane, and popups in a pane are all the same width.
6. Settings › About shows the app icon, the name, "Version 0.1.0 (1)", the
   core version and the MIT licence, and Welcome Guide… and Open
   Permissions… buttons; GitHub and Report an Issue open the
   repository and its issues page in the browser; Acknowledgments… opens a
   sheet listing the Inter font, KeyboardShortcuts and the Rust crates, and
   Done closes it. There is no Check for Updates button.

## 2. Welcome guide

The guide is one window of one size (500 × 530 points) with the window
buttons over the content, no visible title, no step dots and no Back. Each
screen has its way on in the bar at the bottom.

**From the menu (an existing user; do this first).** The guide does not
open by itself for someone who finished the earlier first run.

1. Quit and relaunch the app: no guide appears.
2. Menu bar icon › Welcome Guide… (just above Settings…): the
   window opens centred on Welcome: the app icon, the name, one sentence and
   Let’s go!
3. Let’s go! → Set as default screenshot tool? (the permission screen is
   left out because the permission was granted before this launch). It shows
   a ⌘ key, the question and No, thanks / Yes!.
4. Yes! turns on the login item (check System Settings › General › Login
   Items) and, while macOS still holds ⇧⌘3, ⇧⌘4 or ⇧⌘5, shows four numbered
   steps with I’ll do it later and Done. The System Settings link opens the
   Keyboard Shortcuts sheet.
5. In that sheet choose Screenshots and untick the entries. Within about a
   second Settings › Shortcuts shows ⇧⌘3, ⇧⌘4 and ⇧⌘5. A key you had recorded yourself is not
   replaced.
6. Repeat with the macOS entries ticked again and the app’s keys back at
   ⌥⇧3, ⌥⇧4 and ⌥⇧5: answer Yes!, click I’ll do it later, then untick the
   entries. The app takes the keys within a few seconds, also after closing
   the guide, or at its next launch if it was quit.
7. No, thanks takes no key and does not touch the login item. If the app had
   taken ⇧⌘ keys, it gives them back.
8. For someone whose keys are already ⇧⌘3, ⇧⌘4 and ⇧⌘5, the question is
   replaced by Open at login: Yes! turns the login item on, No turns it off.
   If macOS refuses, the reason shows on the screen and the next press moves
   on.
9. Hide desktop icons: the switch shows Settings › General › Hide while
   capturing. Change it, check Settings, then Next.
10. Share with a link: Learn more… opens the repository in the browser.
    Connect Google Drive opens Settings › Cloud; nothing is signed in or uploaded by itself. Back in
    the guide, I’ll do it later moves on.
11. Make it yours → Got it! → You’re all set!: a picture of the menu bar with
    the menu open shows the first items and the keys you have now. Start
    capturing closes the window; relaunching shows no guide.
12. Reopen the guide, go past Welcome and close the window. Quit and
    relaunch: no guide appears (a guide reopened after the first run keeps no
    progress). On a fresh install (step 14), closing the guide midway does
    keep its step, and the next launch opens it there. Settings › About ›
    Welcome Guide… opens the guide at Welcome too. Check every screen in
    light and dark appearance. Press Esc on any screen: the window closes as
    with its close button.

**A fresh install.** This needs the app's settings removed. It does not
touch System Settings or other apps.

13. Quit the app and run
    `defaults delete com.roundbytes.notboringscreenshot` (the app's own
    domain only). Optional, for the full permission path: also
    `tccutil reset ScreenCapture com.roundbytes.notboringscreenshot`.
14. Launch: the guide opens at Welcome by itself.
15. With the permission reset: on Allow Screen Recording, Continue is
    disabled and the dot is orange. Grant… shows the macOS prompt; Grant…
    again opens System Settings at Screen & System Audio Recording. Turn the
    app on: within about a second the dot turns green and the main button
    becomes Relaunch to Continue. Click it: the app restarts and the guide
    opens at Set as default screenshot tool?, not at Welcome.
16. No, thanks: the last screen shows ⌥⇧4 for Capture Area.
17. Skip for now (on the permission screen, before granting) closes the
    guide; the next launch shows it again.

**Revoked later.**

18. With the guide finished, turn the app's Screen Recording switch off in
    System Settings. Press ⌥⇧3, ⌥⇧4 and ⌥⇧5 in turn (or the keys you
    chose). Each opens the guide at the permission screen; no overlay is left
    on screen and nothing is captured. Settings › About › Open Permissions…
    does the same. Turn the switch back on. If the guide shows Relaunch to
    Continue, click it: the app restarts and the guide opens once more at
    the screen after it; close it and relaunch, and it does not come back. If
    macOS itself offers Quit & Reopen instead, the app restarts without the
    guide (the first run was finished).

## 3. Fullscreen capture

1. Press ⌥⇧3. A thumbnail appears at the bottom left of the display under the
   pointer.
2. Drag the thumbnail to the Desktop: the file is named
   `Screenshot yyyy-MM-dd at HH.mm.ss.png` and shows the whole display at full
   resolution, without the pointer and without any of this app's windows.
3. In Finder › Get Info (or `mdls -name kMDItemResolutionWidthDPI <file>`), a
   Retina capture reports 144 dpi; a non-Retina one 72 dpi.
4. Settings › Screenshots › Show cursor on screenshots: on. Capture again;
   the pointer is in the image. Turn it off.
5. **[2 displays]** Move the pointer to the other display and press ⌥⇧3: that
   display is captured and the thumbnail appears on it.

## 4. Area capture

1. Press ⌥⇧4. The overlay appears at once on every display: the screen
   keeps its colours (no dim), and there is a small cross pointer with the pointer's position (x above y, in points
   from the screen's top-left corner) beside it. No full-length lines.
2. Drag a rectangle. It turns light grey, and its size in points is beside the
   pointer. Cards that were showing are gone until you finish. Release:
   the overlay disappears and a thumbnail appears.
3. Open the file: it contains exactly the selected pixels, at full resolution.
4. Press ⌥⇧4, then Esc: the overlay closes, nothing is captured. Repeat with a
   right-click. Repeat with another app's window active and its text field
   focused, and once started from the menu bar icon: Esc cancels every time,
   and Esc works normally in other apps again afterwards.
5. Press ⌥⇧4 and click without dragging (or drag less than 3 points): the
   capture is cancelled.
6. Press ⌥⇧4 and drag past the edge of the display: the selection stops at the
   edge of the display where the drag started.
7. **[2 displays]** Arrange the second display to the left of and above the
   primary (System Settings › Displays › Arrange). Capture an area on it and
   check the file shows exactly what was under the selection.
8. **[mixed scale]** Capture an area on each display; each file has that
   display's native resolution (2× pixels on Retina, 1× otherwise) and shows
   the right content.
9. **Display change:** press ⌥⇧4, then connect or disconnect a display (or
   change a display's resolution) while the overlay is up: the overlay closes
   without capturing.
10. **Capture Previous Area:** before any area capture (fresh defaults:
    `defaults delete com.roundbytes.notboringscreenshot previousArea`), the
    menu item is disabled. Capture an area, then choose Capture Previous Area:
    the same area is captured again at once, with no overlay. Assign it a
    shortcut in Settings › Shortcuts and use that. **[2 displays]** Capture an
    area on the second display, disconnect it: the item is disabled.
11. Over a full-screen app (for example a full-screen Safari window), press
    ⌥⇧4: the overlay appears above it.

## 5. Window capture

1. Choose Capture Window from the menu bar menu (or press ⌥⇧5 and then W;
   Capture Window has no key of its own until you record one). Move the
   pointer over windows: the window under the pointer is tinted blue with a
   blue border. Click: the window is captured alone, on a
   transparent background, with its shadow.
2. Settings › Wallpaper › Capture window shadow: off. Capture again: no shadow.
   Turn it back on.
3. Press ⌥⇧4, then Space: the overlay switches to window mode. Space again
   returns to area mode.
4. This app's own windows (Settings, the editor, a pinned image) are highlighted
   and can be captured like any other window. The thumbnail cards never are.
   An area capture over the open editor shows the editor, not what is behind it.

## 6. After-capture settings

1. Settings › General › After capture, Screenshot: turn off "Show Quick Access Overlay",
   turn on "Copy file to clipboard". Capture: no thumbnail, and pasting into Preview (File › New
   from Clipboard) shows the capture.
2. Turn on "Save" and choose a folder in Export location (Other…). Capture: a file with the
   generated name appears there. Right-click the thumbnail: Show in Finder is listed
   and selects that file. Capture twice within one second: the second
   file gets a " 2" suffix.
3. **Save folder gone:** choose a folder, then delete it in
   Finder. Capture with "Save" on: a Save panel appears instead of
   losing the capture. Cancel it: nothing is written and no error is shown.
4. **Hold Control to copy:** press ⌥⇧4 and hold Control while releasing the
   drag: no thumbnail appears and the capture is on the clipboard (paste into
   Preview). Repeat for a window (Control held while clicking) and for
   fullscreen (Control held when choosing Capture Fullscreen from the menu).
   Without Control, the after-capture settings apply as before.
   **Control in the chord, as on macOS:** press the area shortcut with
   Control added (⌃⌥⇧4, or ⌃⇧⌘4 if the app holds ⇧⌘4), let go of every key,
   then drag. No thumbnail appears and the image is on the clipboard. The
   same with the fullscreen and window shortcuts. (If macOS's own
   "Copy picture of … to the clipboard" entries are still ticked for ⌃⇧⌘3 and
   ⌃⇧⌘4, macOS answers those chords itself; the result is the same.)
   **Letting go together:** hold Control, drag, and release the mouse and
   Control at the same moment: still no thumbnail.
   **A shortcut that uses Control:** in Settings › Shortcuts set Capture Area
   to ⌃⇧4 and Capture Fullscreen to ⌃⇧3. Press ⌃⇧4 and drag while still
   holding Control from the shortcut: a normal thumbnail appears (not
   copy-only). Press ⌃⇧4, let go of all keys, then press Control again and
   hold it while releasing the drag: copy-only. Press ⌃⇧3: a normal
   thumbnail. This checks that the selection overlay receives Control key
   changes, which the automated tests cannot. Restore the defaults afterwards.
5. **Recording column:** Save and Copy file to clipboard on for Recording and
   off for Screenshot. Record a video: it is in the save folder at once, ⌘V in
   a folder or a chat app gives the movie, and its thumbnail shows. Take a
   screenshot: nothing is saved or copied. Record a GIF: it is saved and
   copied when its ring is full, not before, and never the movie.
6. Show Quick Access Overlay off for Recording: no thumbnail, and the
   recording is where the other boxes put it, or in Capture History. With
   every box off and Settings › Advanced › Keep history on Never, the
   thumbnail shows all the same, because nothing else would keep it.
7. Open Video Editor on, which only Recording has: a video opens in the Trim
   window (12f) when its recording ends, beside its thumbnail. A GIF does not.
8. Restore the defaults: overlay on, copy off, save off for both, Open Video
   Editor off, save folder Desktop.

## 7. Quick-access overlay

1. Take five captures: they stack upward from the bottom left, the oldest
   at the bottom corner and the newest on top. Take a sixth: it appears on
   top and the bottom (oldest) thumbnail slides out to the left, fades and
   closes; the rest slide down. Restore Recently Closed brings it back on
   top (retiring the then-oldest the same way). Close a middle thumbnail:
   those above slide down and nothing else reappears. With Position set to
   Bottom right, the retired thumbnail slides out to the right.
2. Hover a thumbnail: Copy and Save appear in the centre, close (top left),
   pin (top right), annotate (bottom left) and upload (bottom right) in the
   corners. A recording's thumbnail has Preview (top right),
   Trim (a video's, bottom left) and upload (bottom right); its length badge
   at the bottom left makes way for Trim. Typing in another app while hovering still goes to that app.
3. Copy: the thumbnail closes and the image is on the clipboard.
4. Save: the thumbnail closes and the file is in the save folder.
5. Click a thumbnail, then press ⌘C, ⌘S and ⌘W on fresh thumbnails: each acts
   on the clicked thumbnail. The frontmost app stays frontmost. ⌘U uploads
   the clicked screenshot, video or finished GIF (section 14).
   Click a thumbnail, then press Esc: the thumbnail closes and typing goes
   to the previously frontmost app again. Restore Recently Closed brings it
   back.
6. Drag a thumbnail into Finder, Mail or Slack: the file arrives with its
   readable name and the thumbnail closes. Start a drag and drop it back
   where it started (no drop target): the thumbnail stays.
7. Right-click a screenshot's thumbnail: the menu shows Copy, Save, Save
   As…, Save All with two thumbnails or more, Annotate, Pin, Upload, then Show
   in Finder for a saved capture, then Flip Horizontally and, on a Retina
   capture, Scale Retina to 1x, then Delete, Move to Trash for a saved
   capture, Close, Close All. A video's menu has Trim… in place of Annotate
   and Pin, then Upload; a finished GIF's has Upload alone of the four
   (12e.4 gives the menu while a GIF is being made). While a capture
   uploads, its menu has Cancel Upload in place of Upload, and choosing it
   stops the upload. Save As… shows a Save panel. Delete
   removes the thumbnail, and Restore Recently Closed does not bring it back.
8. Close three thumbnails, then use Restore Recently Closed three times: they
   come back, most recently closed first.
9. Close All Overlays (menu bar) closes every thumbnail.
10. Settings › Quick Access › Position on screen: Bottom right. New thumbnails stack on the
    right. Switch back.
11. Settings › Quick Access › Auto-close: After 30 seconds. Capture and
    leave the thumbnail alone: it closes after 30 seconds. Capture again and
    keep the pointer on it for over 30 seconds: it stays, and closes about 30
    seconds after the pointer leaves. Set it back to Never.
12. Thumbnails appear over a full-screen app and on every Space.
13. **[2 displays]** A capture from the second display shows its thumbnail on
    that display.
13a. Flip Horizontally and Scale Retina to 1x change the thumbnail, what is
    dragged out, its pin and its history card. Both wait while its editor is
    open. Move to Trash: the saved file is in the Trash, the thumbnail is
    gone.
13b. Two-finger swipe on a thumbnail toward its edge of the screen: it
    follows and closes past about a finger's width; Restore Recently Closed
    brings it back. A short swipe springs back. Swipe down: every thumbnail
    hides; Menu bar › Overlays shows them again. Try once with "Natural
    scrolling" off. A mouse wheel does nothing.
14. Annotate opens the editor (section 8a). Upload is offered on a
    screenshot's, a video's and a finished GIF's thumbnail and in its menu,
    and in the editor's bottom bar and File menu; section 14 tests what it
    does. A thumbnail whose GIF is still being made offers none (no button,
    no ⌘U, no menu item), and the menu bar menu has no Upload.

## 8. Pinned captures

1. Take an area capture and click the pin button on its card: the image floats
   exactly where it was captured, at its natural size, with a thin border, a
   shadow and corners rounded exactly like the card's. **The card stays at the bottom left.** Click the
   card's pin button again: no second pin appears.
2. Pin a fullscreen or window capture: it is centred across its display, a
   small one a little above the middle.
3. Move the pointer onto the pin: a close button (top left), "100%" (top
   centre, on a faint light capsule over a dark picture and a dark one over a
   light picture), a lock button (top right) and a drag handle (bottom centre) fade
   in; they fade out when the pointer leaves. Rest the pointer on each: a
   tooltip appears, also while another app is in front. Rest it on each
   button of a card too: each has a tooltip.
4. Drag the pin to move it. Click it, then use the arrow keys (1 point) and
   Shift+arrow keys (10 points).
5. Scroll over it: up makes it smaller, down larger, around its centre, with a
   mouse wheel in steps and with a trackpad gradually. Click it and press 2, 5
   and 0: the picture fades to 20%, 50% and back; its buttons stay solid.
6. Click it, then ⌘+ and ⌘−: it grows and shrinks around its centre in 10%
   steps and the readout follows. Click the readout, or ⌘0: back to 100%.
7. Drag the handle at the bottom into Finder or a chat window: the file is
   dropped there with a readable name and the pin does not move.
8. Click the lock button: the controls go away, the pin stays visible under
   the pointer, and a closed padlock sits where the lock button was, with Close
   at the left. Move the pointer off the pin: both go. Move back onto it: the picture stays
   exactly as it was and they show again, the padlock with the tooltip "Unlock".
   Everywhere but on those two, clicks reach the window beneath; the pin
   cannot be dragged and the arrow keys and Esc do nothing. Click the padlock:
   the pin is unlocked, with its controls. Lock it again and use Menu bar ›
   Overlays › Unlock All Pinned: the same. Right-click › Lock does the same as
   the button. Take a screenshot with the padlock showing: it is not in the
   image.
9. Hide/Show Pinned hides and shows all pins; Close All Pinned closes them.
10. With two cards showing, pin one, click the pin, then press Esc: only the
    pin closes and both cards are still at the bottom left. Press Esc a second
    time: the cards stay. Click a card's body first, then its pin button, then
    Esc: again only the pin closes, and a second Esc leaves the cards alone.
    (Without a click on the pin or the card, Esc goes to the app in front, as
    it should.) The close button on the pin and a middle-click also close
    only the pin. Pin from the editor's Pin button: ⌘Z and the arrow keys
    still work in the editor.
11. Make a very small area capture (about 50 × 35) and pin it: only Close
    appears on hover; right-click still offers everything.
    Right-click a pin with another beside it: Close All is there, and Shadow,
    Rounded Corners and Border change that pin alone. Try each zoom and
    opacity, Extract text (the text is on the clipboard), Save As…, ⌘E and ⌘L.

12. **Pin to the Screen…:** choose a PNG, then a JPEG (a Retina screenshot
   saved at 144 dpi shows at its point size). Each is pinned centred on the
   display under the pointer. One larger than the display opens as large as
   fits. The original file is untouched; a copy lives in the capture cache.
   Cancel the panel: nothing happens.

## 8a. Annotation editor

Do this section twice: once on a Retina capture and once on a capture from a
non-Retina display (or an imported 72 dpi PNG). Selection handles are round,
blue with a white rim, 10 points on screen in both. Check the bars in light
and dark appearance.

**Window**

1. Annotate a thumbnail: a window opens with no title and two bars of our
   own, each 52 points high, and the image centred between them at fit zoom
   (never above 100%). A Dock icon shows while it is open and hides after it
   closes (Settings › Annotate › Show Dock icon off: no Dock icon). The
   window cannot be made smaller than 640×480.
2. A transparent PNG (Open…, below) shows a checkerboard behind clear areas.
3. Window size: annotate a tiny area capture (about 60×40), then a full
   screen one: both windows are the same size (about 1100×720, less on a
   small screen), centred on the screen under the pointer; the tiny one sits
   at 100% in the middle, the large one fitted. Move and resize an editor,
   close it, annotate again: it opens where you left it. With an editor
   open, annotate another capture: the new window is 24 points down and
   right of the first. Move an editor to a second display, close it, unplug
   that display, annotate: the window opens at the default size on the
   remaining screen.
4. Dragging an empty part of either bar moves the window; double-clicking
   it zooms the window (or minimises it, as System Settings › Desktop & Dock
   says). In full screen the bar starts 12 points from the left edge.

**Top bar**

5. From the left: the traffic lights, centred in the bar's height; the Crop,
   Add Screenshot and Background buttons (36-point capsules with one glyph
   each; hovering shows "Crop (K)", "Add Screenshot (⇧⌘I)" and "Background
   (B)"); the tool strip; the chosen tool's option pills;
   then "Save As…" and the blue "Done" at the right edge. Pills are 26
   points high flat capsules (the tool strip 24), all on one centre line with the traffic lights;
   glyphs are bold.
6. The strip, in this order: Move, Rectangle, Filled Rectangle, Ellipse,
   Line, Arrow, Text, Redaction, Spotlight, Counter, Draw, Highlighter. Each
   segment is 36 points wide and the chosen one is lit. Hovering a segment
   shows its name and key, for example "Arrow (A)". Keys (the defaults in
   Settings › Shortcuts): Move V, Rectangle R, Filled Rectangle F, Ellipse
   E, Line L, Arrow A, Text T, Redaction P, Spotlight H, Counter C, Draw D,
   Highlighter M, Crop K. Change Arrow's key in Settings › Shortcuts with an
   editor open: the tooltip shows the new key at once, and the new key picks
   Arrow.
6a. Motion: point at a segment, a pill or the Crop button: a faint fill fades
   in, and out when the pointer leaves; pressing darkens it. Choosing a tool
   fades the lit capsule out of the old segment and into the new one; the
   Crop button lighting up or going out fades the same way. Every fade takes
   0.4 s and slows at the end. With System Settings › Accessibility ›
   Display › Reduce motion on, the changes are immediate.
7. Option pills for each tool:
   - Move: none, until an annotation is selected; then that annotation's
     tool's pills.
   - Rectangle, Ellipse, Line: colour and stroke width.
   - Filled Rectangle: colour.
   - Draw and Highlighter: colour, stroke width and a lock (closed at first).
   - Arrow: colour, stroke width and arrow style: Standard (the default,
     round corners, thin at the tail), Fancy (sharp, barbs swept back),
     Curved and Double (an even line with open heads; both bend at the
     middle handle).
   - Text: colour, font size and text style (Standard, Rounded, Outlined,
     Mono, Box, Mono Box, Rounded Box).
   - Counter: colour, stroke width (the badge grows with it) and numbering:
     "1, 2, 3, 4 …", "A, B, C, D …", "I, II, III, IV …", "a, b, c, d …";
     Starting number, with a field and a stepper (type 5, Return: the next
     counter reads 5, the one after it 6); Size, 11 to 45 pt, each the size
     of one stroke width.
   - Redaction: an icon that opens Pixelate, Blur (secure), Blur (smooth) and
     Black Out, and a strength slider (none for Black Out); the slider only
     makes the effect stronger.
   - Spotlight: shape (Rectangle, Rounded Rectangle, Ellipse) and a dimming
     slider with one tick under it at the default.
   The menus show samples with the current one bright and the others dim;
   stroke widths and spotlight shapes have no words, only a tooltip.
   The colour pill opens a column of ten colours with the current one ringed
   and a rainbow button for the colour picker; with Settings › Annotate ›
   Show color names on, the pill reads the colour's name. Stroke widths are
   1, 3, 7, 10, 15 and 25 points; font sizes 10 to 288.
7a. Picking up: with Rectangle chosen, click an arrow. It is selected, the
   Rectangle tool stays lit, and the pills are the arrow's. Drag it: it moves.
   Click an empty place, then draw: a rectangle, in the Rectangle tool's own
   colour and width. Redaction picks up only redactions, Spotlight only
   spotlights. Draw and Highlighter do it only with the lock open; closed,
   they draw over everything.
7b. Highlighter: a stroke by hand is twice the stroke width, pale, with flat
   ends; what is under it stays readable. Started on a line of text it snaps
   to the line; hold Command for a stroke by hand.
8. Narrow the window to 640: the option pills go first, then "Save as…"
   becomes a glyph and the strip segments narrow to 28 points, and the
   Crop, Add Screenshot and Background buttons close up; the strip and
   "Done" never clip, with or without the Background panel open.
9. "Save as…" asks where; "Done" (or ⌘Return) closes the editor and the
   thumbnail shows the annotations. Both wait while text is being typed.
9b. Draw something and close the window: it asks. Cancel: all as before. Save:
   the file is in the export folder. Draw again, close, Don’t Save, annotate
   again: the last drawing is gone. Close without a change: no question.
9c. Copy a picture and open the menu bar menu: Open from Clipboard is there and
   opens it. Copy some text: the item is gone.

**Bottom bar**

10. At the left the zoom pill ("100%" and a chevron): its menu has Zoom to
    Fit, 50%, 100%, 200%, 400%, Zoom In and Zoom Out, with a tick on the
    current size. In the middle "Drag Me": drag it into Finder, Mail or
    Slack and the annotated file drops with a readable name. At the right
    Share, Pin, Copy and Upload, each a 36-point glyph capsule. Hovering Pin
    shows "Pin to the Screen", Copy "Copy (⇧⌘C)", Upload "Upload (⌘U)"; a key
    given to Pin in Settings › Shortcuts shows too. Share opens the system sharing menu under the button.
11. Undo and redo are in the Edit menu with ⌘Z and ⇧⌘Z; Save (⌘S), Save As
    (⇧⌘S), Upload (⌘U) and Print (⌘P) are in the File menu.

**Drawing**

12. Rectangle, Filled Rectangle, Ellipse, Line, Arrow, Draw: drag to draw; a
    click without a drag adds nothing. Each has a soft shadow (Settings ›
    Annotate › Shadow on objects). Shift: squares and circles, lines and
    arrows in 45° steps. Rectangle is always an outline, Filled Rectangle
    always filled. Option while drawing an arrow turns it round (and
    Settings › Annotate › Inverse arrow direction swaps the default).
13. Highlighter: text under it stays readable (it darkens, it does not
    cover).
14. Counter: each click adds the next label from 1 (or A, a, I). Delete
    number 2: the later ones renumber. Restart Numbering, then click: a new
    run starts at 1.
15. Redaction: Pixelate shows blocks, Blur is a strong blur, Black Out is
    solid black, even over a transparent PNG. Draw a highlighter, then a
    pixelate over part of it and a blur over part of that: nothing of the
    original shows through any of them, at any zoom, including after Done
    and in the saved file. Select a redaction: the pill shows its style;
    pick another and it converts in place, never showing what is beneath,
    and one ⌘Z turns it back. Raise the strength: blocks grow, the blur
    widens.
16. Spotlight: drag a region; everything outside it dims and the region
    stays clear. Draw a second spotlight overlapping the first with another
    strength: one dim layer, never darker where they overlap. Change the
    shape and the dimming with a spotlight selected: it follows (one undo
    step). Drag a spotlight past the image's edge: only the part on the
    image stays clear, nothing breaks.
17. = and - step the width (or the font size for text) of the tool, and of
    the selected annotation too; they stop at either end.

**Options remembered**

18. Choose Arrow, make it blue and 8 points, Double-Headed. Choose
    Rectangle, make it green and 2 points. Choose Arrow again: blue, 8,
    Double-Headed. Choose Rectangle: green, 2. Choose Line for the first
    time: it starts green and 2 (the last options used).
19. Draw an arrow (it stays selected), then press R: the arrow is let go,
    and keeps its own colour.
20. Select an arrow with Move and make it pink; choose Arrow: it draws pink.
21. Quit the app and launch it again, then annotate: the colour, width, font
    size, arrow style and counter numbering last used come back. Text style,
    fill and redaction strength start from their defaults.

**Crop**

22. Press K (or the Crop button): the Crop button lights, the strip, pills,
    "Save As…" and "Done" give way to an Aspect Ratio popup ("Freeform"),
    a width field, a swap button, a height field, the canvas fill colour
    pill, Rotate Left and Flip, "Image size:" with a pill reading the
    exported size (for example "890 × 572 px"), "Cancel" and a blue
    "Crop". Add Screenshot and Background are hidden while cropping, and
    so is the Background panel (it comes back when crop mode ends). The
    bottom bar shows the zoom pill, "Snap to edges" with "Hold
    Command ⌘ to disable snapping.", and "Revert to Original" at the right
    (dimmed until a crop is applied). The canvas behind the image turns
    near-black, the frame covers the whole image with corner brackets, edge
    bars and a rule-of-thirds grid, and everything outside the frame dims.
23. Drag inside the whole-image frame: a new frame. Drag a corner (anywhere
    along its bracket) or an edge to resize, drag inside a smaller frame to
    move it. A new frame or a resized one may reach past the image, up to
    the image's own size again on every side; a moved frame stays over the
    image. The width and height fields follow in pixels.
24. Snapping: drag an edge near the image's edge, its centre line or an
    annotation's edge: it pulls in within about 6 points. Hold ⌘ while
    dragging: no pull. Untick "Snap to edges": no pull either.
25. Aspect: pick 16:9: the frame takes that shape, centred, and keeps it
    while resizing. Original keeps the image's own shape. "Custom Ratio…"
    turns the fields into the ratio's two terms (the popup reads "Custom").
    Swap exchanges the fields (or turns the ratio round). Shift while
    resizing a freeform corner keeps its current shape.
26. Type in the width field: 300, Return: the frame is 300 wide, the
    keyboard goes back to the canvas, and a second Return crops. Type 0,
    -4, abc, 1.5 or nothing: the field shows the frame's size again and the
    frame does not change. A width the image holds stays inside it; type
    99999: the frame reaches past the image to three times its width. Esc
    in a field, or on the canvas, cancels crop mode without closing the
    window; ⌘Return does not close the window while cropping.
27. Crop: crop mode ends; outside the crop stays dimmed (at half) and
    Copy, Done and Save give only the cropped part. Press K again: the frame
    comes back on the current crop to adjust. "Revert to Original" removes
    the crop; ⌘Z brings it back. Undo after a crop restores the previous
    one.

**Text**

28. Text tool, click: a text field opens in place in the annotation font and
    colour. Type two lines (Return makes a line break). ⌘Return, Esc or a
    click outside commits; the core's rendering replaces the field without a
    visible jump. An empty field adds nothing. While typing, letters (for
    example A or R) type; they never switch tools.
29. Double-click the text with Move to edit it again; a single click only
    selects it. Clearing all its text removes it. One undo removes the whole
    edit, never a character.
30. Filled Label: the text sits on a rounded block of the colour; white text
    on dark colours, black on light ones. Outlined: a contrasting outline
    around the letters.
31. Input method: switch to Japanese (or Pinyin) input, type a word and
    choose a candidate with Return: the composition finishes and the text
    stays open. Esc while composing cancels the composition only.

**Editing**

32. Move picks the front-most annotation; drag to move (Shift locks to an
    axis), drag a handle or an edge to resize (Shift keeps the aspect ratio;
    lines and arrows have two end handles). An outlined rectangle, ellipse
    or spotlight also moves by its middle once selected. Arrow keys nudge 1
    point, Shift+arrows 10. Delete removes it; ⌘D duplicates it, offset and
    selected. Esc clears the selection.
33. Selecting an annotation shows its pills with its colour, width, style
    and fill; changing them restyles it (one undo step).
34. ⌘Z and ⇧⌘Z undo and redo; the zoom never changes on undo or redo.

**Zoom and pan**

35. Pinch zooms around the pointer; ⌘+ (and ⌘=), ⌘−, ⌘0 fit, ⌘1 100%; the
    zoom pill follows. Scroll pans; hold Space and drag to pan. Panning
    always leaves part of the image in view. Annotations, handles and the
    text field follow exactly.

**Export**

36. Copy: paste into Preview (⌘N from clipboard): the annotated, cropped
    image. ⌘S writes it to the save folder; Save As… asks where. Pin pins
    the annotated image.
37. Done closes the editor; the thumbnail now shows the annotations. Annotate
    it again: the annotations come back, still editable (not baked in), and
    the crop can be widened again.
38. **Stale file (security):** with Save after capture on (or after Save),
    annotate a capture, draw a pixelate over something, then Copy. Paste into
    a Finder window: the pasted file is the redacted one. Save again: the
    earlier saved file is replaced by the redacted version, not left beside
    it.
39. Open the colour profile in Preview › Tools › Show Inspector for a Display
    P3 capture: the saved file is still Display P3 and at 144 dpi for Retina.

**Open and lifetime**

40. Menu bar › Open… (and ⌘O while the editor is in front): choose a PNG and
    a JPEG; each opens in the editor. Done gives it a thumbnail.
41. Close a thumbnail and use Restore Recently Closed, then Annotate: the
    earlier annotations are still there. Delete a capture from its thumbnail
    menu, and close five newer ones so an old one falls off the recently
    closed list: their editor sessions are let go (Activity Monitor memory
    drops for a large capture). A pinned capture keeps its session.

**Large images**

42. A 6K capture (6016×3384 at 2x): zooming, panning and drawing stay smooth.
    Drawing, moving or resizing a large blur follows the pointer without
    stutter (the drag shows a reduced-resolution preview of the blur); on
    release it settles to the exact blur after a short pause (about 0.2 s
    for a full-screen blur on 6K).
    Done, Copy and Save keep the window responsive (the canvas pauses while
    writing) and finish within a couple of seconds.

**Crop outward, rotate, flip, image size**

43. Crop outward with a fill: press K, drag the frame's right edge past the
    image and Crop. The new area is the canvas fill (black at first); in
    crop mode pick another colour in the fill pill: the band takes it. Copy,
    Save and Done give the image with the band, at the size the Image size
    pill read. A crop inside the image still gives only the cropped part,
    exactly as before.
44. Rotate: press Rotate Left: the image and every annotation turn a
    quarter to the left; text stays upright and readable. Four presses
    bring it back. Flip mirrors it left to right; Option-click Flip mirrors
    it top to bottom. "Revert to Original" lights after a rotate or a flip
    and undoes all of it; ⌘Z undoes one step. The saved file is turned
    too.
45. Image size: the pill's menu has 100%, 75%, 50%, 25% and "Custom…", the
    current one ticked. Pick 50%: the pill reads half the size and the
    saved file is that size. "Custom…" opens a small sheet with width and
    height in pixels, the ratio locked: typing one changes the other; a
    size above 100% or below 5%, 0, letters or nothing keeps Set Size
    dimmed. Cancel changes nothing.

**Background panel**

46. Press B (or the Background button): the button lights and a panel 250
    points wide opens on the left of the canvas, in the bars' material,
    with a hairline on its right edge; the canvas narrows and a picture
    at Fit fits again. The picture does not change and None has the ring.
    Click a gradient: the first time it comes with padding, rounded corners
    and a shadow; later, with the settings used last. The
    tools stay usable while it is open. Press B again: it closes.
47. From the top: the Presets popup and a plus; "None"; Gradients (five to
    a row, "Show less" folds them to two rows and becomes "Show more");
    Wallpapers (the desktop picture of this screen, your added images,
    then a dashed plus tile); Blurred (Light, Mid and Dark, made from the
    capture); Plain color (two rows of nine dots: the checker dot makes the
    background transparent, the rainbow dot opens the colour panel);
    Padding; Inset with Auto-balance; Shadow and Corners side by side;
    Alignment (a 3 × 3 grid) and beside it Ratio (Auto, 1:1, 4:3, 3:2, 16:9, 9:16). The
    chosen swatch has a ring just outside it. Nothing is clipped at the
    panel's width; it scrolls when the window is short. Check light and
    dark.
48. Click each kind of fill: the picture follows at once; each click is
    one undo step. Drag a slider: the picture follows during the drag and
    one ⌘Z undoes the whole drag. Changing colour in the colour panel is
    one undo step until the panel closes.
49. Wallpapers: click the plus tile and choose a PNG and a JPEG: each
    appears as a swatch and fills the background. A text file renamed .png
    is refused. Right-click an added image: Remove. Quit and relaunch: the
    added images are still there.
50. Padding widens the background round the picture; Inset adds a card of
    the picture's edge colour round it (Auto-balance evens the space round
    the content); Shadow and Corners change the picture's shadow and
    rounding; Alignment moves the picture to that side,
    with no space there and square corners on that edge; Ratio gives the
    whole image that shape.
51. Presets: set a background, press the plus, name it "Blue": it is in the
    Presets popup. Set another, choose "Blue": it comes back. Delete Preset
    › Blue removes it. Quit and relaunch: presets and the background used
    last are kept.
52. "None" removes the background; the panel stays open, None has the
    ring and the sliders read zero. Click any fill: the background comes
    back with the settings it had. With None, drag Padding: clear space
    appears round the picture; one ⌘Z takes it away.
53. **Security:** pixelate a password, crop part of the capture away, then
    pick each Blurred swatch and each fill: nothing of the pixelated text or
    of the cropped-out part shows anywhere in the background, in the
    editor, in Copy and in the saved file.
54. Copy, Save and Done give the picture with its background. A capture
    with no background still saves exactly as before.

**Automatic expansion**

55. Settings › Annotate › Canvas: Automatically expand on. Draw an arrow
    that ends past the right edge and release: the canvas grows to hold it,
    the new area in the canvas fill. Move a rectangle past the bottom
    edge: the canvas grows there on release. Arrow-key nudges, paste and
    duplicate do not grow it. Off: annotations past the edge are cut off at
    the edge, as before.
56. **Security:** with it on, crop the capture inside on the right, then
    draw an arrow past the right edge: the canvas does not grow on that
    side and none of the cropped-out capture comes back.

**Add screenshot**

57. Take three captures. In the third one's editor, click Add Screenshot
    (or ⇧⌘I): a menu lists the other two, newest first, each with a small
    thumbnail and its time (and date when not today), then "From File…".
    The capture being edited is not listed; at most eight are.
58. Choose one: it appears to the right of the picture, 24 points away,
    top-aligned, at its own size; the canvas grows to hold it whether or
    not Automatically expand is on, and the gap is the canvas fill. It is
    selected and the Move tool is chosen.
    Pixelate and crop one of the other captures in its own editor, with
    and without pressing Done, then add it: it comes in redacted and
    cropped, as it looks in its editor.
59. Drag it to move it; drag a corner or an edge: it keeps its shape. ⌘D
    duplicates it, Delete removes it, ⌘Z brings it back. A shape drawn
    after it lies over it. A pixelate drawn over it hides its pixels in
    the editor and in the saved file. Rotate and Flip turn it with the
    rest. It has the object shadow when that setting is on.
60. "From File…" adds a PNG or JPEG the same way. A file over 8192 pixels
    on a side says it can't be added; a text file says it could not be read
    as an image. A thirteenth added image says a screenshot can hold at
    most 12.
61. **Security:** crop the capture inside on the right, then add a
    screenshot: the gap between the crop edge and the added image is the
    canvas fill, never the cropped-out capture, in the editor, in Copy and
    in the saved file. Turn, flip and undo: still the fill. Press K: the
    gap is the fill in crop mode too; Crop without moving anything changes
    nothing, and a tighter crop keeps the gap filled. Only "Revert to
    Original" brings the cropped-out part back.
62. While cropping, the Add Screenshot button is hidden and ⇧⌘I does
    nothing.

**Arrows, text, redaction, highlighter, colours, drop and projects**

62a. Draw a Curved arrow: it starts straight with a handle in its middle.
     Drag the handle: the arrow bends through it. Drag either end: the bend
     follows. Choose Straight, then Curved again: a new handle in the middle.
62b. Try each of the seven text styles. Type a sentence longer than the room
     to the right edge: it wraps and aligns left, and looks the same after
     ⌘Return, after Copy and after editing it again.
62c. Secure Blur and Smooth Blur over text: Secure Blur leaves nothing
     readable at any strength. ⌘D on a Secure Blur gives another pattern.
     Option-drag any object from inside it: a copy moves, the first stays.
62d. Highlighter: drag along a line of real text: the mark takes the line's
     height. Drag down two lines: both are marked. Hold Command: the mark is
     the dragged rectangle.
62e. Colour popover › rainbow button: drag in the square and both bars, type
     a hex value, pick a colour from another window with the eyedropper. "Add
     to My Colors" keeps it (ten at most); right-click removes it. It is
     still there after a relaunch.
62f. Drag a PNG from Finder, and an image from a browser, onto the canvas:
     it lands where dropped, and hanging over an edge grows the canvas that
     way. A text file is not accepted. Undo removes it.
62g. Save As: choose Format › Editable Project: the name ends .nbsproject and
     the note about the original screenshot shows. Save. Change something and
     press ⌘S: the project is written again, no image.
62h. Quit. Double-click the project in Finder: the app opens it with every
     object still editable. Open… (⌘O) does the same.

## 8b. Native look (macOS 26 Liquid Glass; HUD material on 14 and 15)

1. Thumbnail hover controls are system glass buttons (circles in the corners,
   capsules for Copy and Save); the size label while dragging an area is a
   glass capsule; a pin sits in a glass frame. Check each in light and dark
   mode, with System Settings › Accessibility › Display › Reduce
   transparency on, and with Increase contrast on: all follow the setting.
   **Cards:** capture a wide area, a tall thin one and a very small one. All
   three thumbnails are the same size (210 × 150, rounded corners). Each capture
   fills its card, centred and never stretched; what does not fit is cut off. Dragging a thumbnail shows the capture at its
   own shape.
   **Hover:** the picture blurs to grey; Copy and Save are light capsules with
   dark 12-point labels, the corner buttons light circles 6 points in from
   the edges. Copy shows a check mark before the card slides away. The buttons look the same over a light capture, a dark capture,
   and in light and dark appearance.
   **Preview:** rest the pointer on a card and press Space, without clicking:
   a large preview opens beside it. A video plays once and stops on its last
   picture, a GIF keeps moving. Space again, or moving the pointer off the
   card, closes it. With the pointer elsewhere, Space types a space as usual.
   On a recording the eye at the top right does the same.
   **Edit:** the pencil opens the editor with the capture showing, never a
   blank canvas.
   **Icons and type:** glyphs on thumbnails and in the editor's toolbar are
   bold outlines; menu glyphs are one step lighter. The editor's bottom-bar
   buttons read at 14 points.
2. The editor keeps the system traffic lights in a tall title bar; its top
   and bottom bars are our own, with Liquid Glass pills on macOS 26 and
   drawn translucent pills on 14 and 15. The main menu has the usual app, File, Edit, View and Window menus while
   it is in front.

## 9. Housekeeping

1. Capture files live in `~/Library/Caches/com.roundbytes.notboringscreenshot/Captures`.
   Files there older than 24 hours are removed at the next launch. Drag-out
   copies live in its `Drag` subfolder: a dropped copy is removed about a
   minute after the drop, a cancelled drag's copy at once.
2. `codesign -dv --verbose=2 <app>` shows `Authority=Apple Development: …`
   and no `Signature=adhoc`.

## 10. Settings

Each line is one control that needs eyes; the automated tests cover the
behaviour behind it.

**The window**

1. The toolbar shows General, Wallpaper, Shortcuts, Quick Access, Recording,
   Screenshots, Annotate, Cloud, Advanced and About, icon above label.
   General, Wallpaper, Quick Access, Recording, Screenshots, Annotate, Cloud
   and Advanced have the label column on the left, right-aligned, with
   their controls beside it; Shortcuts is a grouped list of rows with equal
   recorders; About's content sits in the controls column. Check each in
   light and in dark appearance.
2. Click through the tabs: the window resizes to fit each one, staying on
   screen, and nothing is clipped.

**General**

1. Play sounds on, Shutter sound Default: each capture plays macOS's own
   screenshot sound once, as the picture is taken (also for a Control
   copy-only capture). Choose each other sound in the popup: it plays once
   as it is chosen. Play sounds off: the popup is greyed out and captures
   are silent.
2. Menu bar: untick Show icon. The icon leaves the menu bar at once and an
   alert explains that the app keeps running. Close Settings. Press ⌥⇧4: the
   capture still works. Open the app from Finder (or Spotlight): Settings
   appears. Tick Show icon: the icon is back.
2a. Desktop icons: Hide while capturing is not ticked at first; see 11e.
3. After capture: tick Pin to the screen with Show Quick Access Overlay on:
   a capture is pinned and no thumbnail appears. Untick Pin, tick Open
   Annotate tool: the thumbnail appears and the editor opens. Tick Save and
   Copy file to clipboard too: the file is in the export location and on
   the clipboard. The "Upload to Cloud & copy link" row has a Screenshot box
   and a Recording box (section 14 tests them). Restore the defaults (only
   Show Quick Access Overlay).

**Quick Access**

1. Overlay size: with two cards open, drag the slider to Small, then Large.
   Both cards change size at once and stay the same size as each other; the
   capture inside stays whole and centred. Back to the middle step.
2. Multi-display (needs two displays): tick Move to active screen. Put the
   pointer on the second display and capture an area on the first: the card
   appears on the second display. Untick it: the next card appears on the
   display the capture came from.
3. Auto-close: tick Enable, Action Save and Close, Interval 10 seconds. Take
   a capture and leave the card alone: after 10 seconds it closes and the
   file is in the export location. Hover a card for the whole interval: it
   stays while the pointer is over it. It stays too while its capture is open
   in the editor or the Trim window, and for the interval after that closes.
   Action Close: the card closes and no
   file is written. Untick Enable: the popups grey out and cards stay.
4. Drag & drop: drag a card into a Finder window. The card closes. Drag
   another while holding Option as you drop: the card stays. Untick Close
   after dragging: cards always stay.
5. Save button, Save to “Export location”: click Save on a card; the file is
   written without a dialog. Option-click Save: a save dialog opens. Switch
   to Ask every time: click opens the dialog, Option-click saves straight to
   the export location. Make the export location a folder you then delete:
   Save and Close by auto-close shows an error and keeps the card.

**Screenshots**

1. File format JPEG: Save a capture from its card. The file in the export
   location ends in `.jpg` and opens in Preview. Capture a window with a
   shadow and save it as JPEG: the corners around the shadow are white, not
   black. HEIC: the saved window keeps its transparent corners (Preview's
   Inspector shows an alpha channel). Drag a card into Finder: the dropped
   file has the chosen extension. Back to PNG.
2. Retina (on a Retina display): tick Scale Retina screenshots to 1x and
   capture an area. Get Info on the saved file: its pixel size equals the
   area's size in points, and the name has no "@2x". The card, a pin and
   the editor show it at the same size on screen as a 2x capture. Untick
   it: the next capture is 2x and its name ends "@2x.png".
3. Color management: tick Convert to sRGB profile; in Preview's Inspector
   the saved file's profile is sRGB IEC61966-2.1. Untick: it is the
   display's profile (Color LCD or Display P3).
4. Frame: tick Add 1px border; zoom in on a saved capture: a faint dark
   one-pixel line runs round the edge. Untick: no line.
5. Crosshair mode Enabled: press ⌥⇧4. Thin lines cross the whole display
   through the pointer and follow it; the pointer's coordinates are still
   beside the cursor. Start dragging: the lines go. Disabled: no lines, only
   the cursor. Esc cancels in both.

**Advanced**

1. File name: untick Add "@2x" suffix: a Retina capture saves as
   `Screenshot … .png` without "@2x". Tick it again. For Edit… and Ask for
   name after every capture see 11g.
2. Copy to clipboard: Image only, click Copy on a card, paste into Finder:
   nothing is pasted; paste into Notes: the picture. File only: Finder
   pastes the file; Preview's New from Clipboard has nothing. File & Image:
   both work. With File format JPEG and File & Image, paste into Finder:
   the pasted file ends in `.jpg`.
3. Pinned screenshots: pin a capture, then untick Rounded corners, Shadow
   and Border one at a time: the open pin becomes square, loses its shadow,
   and loses its edge (on macOS 26 the glass edge too) as each is unticked.
   Tick them again: the pin gets them back at once.
4. Keep history: see 11f.

**Wallpaper**

0. Hidden desktop icons is the first row: three radio buttons, of which one
   is chosen at a time; see 11e.
1. Window screenshots With wallpaper (the default): with desktop icons and a
   few windows around, choose Capture Window from the menu and click a
   window. The capture shows the
   window, with its shadow, centred on the real desktop picture that sits
   behind it, with no desktop icons and no other windows in it. Capture a
   window pushed against a screen edge: the backdrop is still the desktop
   picture, taken from inside that display.
2. Padding: drag the slider to Min, then Max, capturing the same window each
   time: the space round the window grows from narrow to wide. Choose
   Transparent: the Padding row disappears.
3. Transparent: the capture is the window alone on transparent corners
   (open it in Preview on a dark background to see). Back to With
   wallpaper.
4. Hold Shift as you click a window: that capture is transparent; the next
   one is on the wallpaper again. Hold Option as you click: that capture has
   no shadow. Hold Control too: it is copied only, with Shift and Option
   still applied (paste into Preview to check).
5. With a dynamic or photo-shuffle desktop picture the backdrop still
   matches what is on screen. (If the wallpaper ever cannot be read, the
   capture comes out transparent and no error appears.)

**Shortcuts**

1. The tab lists General, Screenshots, Screen Recording, Scrolling Capture,
   OCR, Quick Access Overlay, Pin, Annotate and Annotate tools, in that
   order, and scrolls inside the window. Every recorder, global or editor,
   is the same white field of the same width. No row offers an action the
   app does not have. Screenshots lists Capture Area & Upload to Cloud, and
   Annotate lists Upload to Cloud with ⌘U.
2. Give Capture Area & Save a shortcut (for example ⌥⌘1). Press it: the
   selection appears; select an area: the file is saved and no card
   appears. Do the same for Capture Area & Copy to Clipboard (copied, no
   card), & Annotate (the editor opens), & Pin to the Screen (pinned), &
   Upload to Cloud (with a cloud connected: no card, and a notice says "Link
   copied").
   Holding Control at the end of any of these copies only.
3. Give Pin Last Screenshot, Annotate Last Screenshot, Open From
   Clipboard, Hide/Show Overlays and Save All Overlays a shortcut each.
   After a capture, each does what it says: Hide/Show hides every card and
   shows them again; Save All saves every card's capture. With no capture
   yet since the app started, the two "last screenshot" ones beep. Copy an image in Preview, then press Open From
   Clipboard: the editor opens on it; with text on the clipboard it beeps.
4. In an editor, press K: the crop tool; E: ellipse. Hover the Ellipse
   button: its tooltip says "(E)". In Settings, click the Ellipse Tool
   field: it says "Press Shortcut"; press O. The tooltip now says "(O)", O
   picks the ellipse and E does nothing. Click the field and press Esc:
   nothing changes. Click it and press Delete, or click its clear button:
   the shortcut is cleared.
5. Click the Crop Tool field and press T: Crop has T and Text Tool's T is
   cleared. Click a field and press ⌘Q, ⌘W, ⌘, or ⌘Z: it beeps and keeps
   listening. Space, Return or an arrow on their own also beep. Tab or a
   click in another app stops listening.
6. Open the Shortcuts tab and press ⌘W at once: the window closes (no field
   was listening). Click a field and press ⌥⇧4 (Capture Area's key): the
   field takes it as the editor shortcut and no selection appears.
7. Rebind Save to ⌥⌘S: File ▸ Save shows ⌥⌘S and ⌥⌘S saves; ⌘S does
   nothing in the editor. Rebind Save to a single letter: the menu shows no
   key, and the letter saves from the canvas.
8. In a text annotation, type "kevin": every letter goes into the text and
   no tool changes. ⌘S still saves.
9. Select an arrow and press ⌘C, click the canvas, press ⌘V: a second arrow
   appears beside it. With nothing selected, ⌘C copies the whole
   screenshot (paste into Preview). ⇧⌘C copies the screenshot even with an
   arrow selected. ⌘P opens the print panel with the annotated image.
10. = and - make the next arrow thicker and thinner.
10a. Annotate tools lists Background Tool (B) after Decrease Tool Size, and
    Annotate lists Add New Screenshot (⇧⌘I) after Pin. In an editor, B
    opens and closes the Background panel and ⇧⌘I shows the Add Screenshot
    menu; give either another key and the button's tooltip follows.
11. Restore Defaults…: confirm. Every global and editor shortcut is back to
    how the app came (⌥⇧4 for Capture Area, ⌥⇧3 for Capture Fullscreen,
    ⌥⇧5 for All-In-One, none for Capture Window, K for Crop, E for
    Ellipse), even if the welcome guide had moved Capture Area onto ⇧⌘4.
12. In Settings, click Capture Area's field and press ⌃⌥⇧4 (its own key
    with Control): the field takes it; nothing is captured. Put ⌥⇧4 back.
    Close Settings, press ⌃⌥⇧4 and drag an area: it is copied only. Open
    the menu bar menu, close it, press ⌃⌥⇧4 again: still copied only.

**Annotate**

1. The rows are Arrow tool, Pencil tool, Background tool ("Remember if
   tool was opened"), Shadow, Canvas ("Automatically expand"),
   Accessibility and Window, in that order.
2. Inverse arrow direction on: drag an arrow left to right; its head is at
   the left, where the drag started. Hold Option while drawing the next:
   its head is at the end. Off again: back to the head at the end.
3. Smooth drawing off: a quick zigzag with Draw has sharp corners; on, a
   smooth curve. An editor that is open changes at once.
4. Draw shadow on objects off: arrows, shapes, text and counters have no
   soft shadow, in the editor and in the saved or copied file alike.
5. Show color names on: the current colour's name (Red, Blue…, or a code
   such as #123456 for one from the colour well) shows beside the swatches.
6. Always on top on: an open editor stays above other apps' windows when
   you click them. Off: it goes behind as usual.
7. Show Dock icon off, then close Settings (Settings itself always shows
   the icon). Open an editor from a thumbnail: no Dock icon, yet the editor
   comes to the front and takes typing (draw a text). Open Settings, turn
   it on and close Settings: the icon stays while the editor is open and
   goes when it closes.
8. Background tool: Remember if tool was opened on: open the Background
   panel, close the editor, annotate another capture: the panel is open.
   Close it, close the editor, annotate again: it stays closed. Off: the
   panel always starts closed.
9. Canvas: Automatically expand is off at first; see 8a step 55.

**Recording**

1. General, Video and GIF at the top each show their own rows, and the window
   takes their height. The microphone's dot is not in the menu bar on any of
   them.
2. General: turn each switch over and record an area. Show controls: the panel
   with Stop is there or not. Display recording time: beside the stop symbol.
   Dim screen, Show countdown and Remember last selection: as they say. Show
   cursor: the pointer is in the movie or not.
3. Scale Retina videos to 1x: a movie of the same area is half as wide and
   half as high. A GIF is as before.
4. Highlight clicks on, then Options…: click in the box: a ring shows there,
   in the size, colour and style chosen. OK, then record a few clicks: the
   rings look like it. With the switch off, Options… is dim.
5. Show keystrokes on, then Options…: Preview shows ⇧⌘F on the real screen until
   the options close, in the chosen place, size and look, and follows a change. Choose Show all keys and
   Bottom-Left, record and type: every key shows, at the bottom left. Show only
   command keys: typed text stays out.
6. Show keystrokes here and the microphone in the record bar, with their
   permission never asked for: each question comes when you turn that one on,
   not before. Do not allow: the
   switch stays off, a line says why, and Open Settings opens the right page.
   Nothing is asked again, here or in the record bar.
7. Video: 1080p and 24 frames, then record the whole display: the movie is
   1080 pixels high (Finder, Get Info) and looks less smooth than at 60.
8. Microphone, in the record bar: choose one by name and record: it is that one. Plug a USB
   microphone in with the list closed: it is in the list. Unplug it while it
   is chosen: the list says System Default. None: the cell is
   off.
9. GIF: drag FPS and the number beside it follows; type 99 and press Return:
   60. Make GIFs of the same thing at Low and High, and at 480 and Original:
   they differ in size and looks as they say. Optimize GIFs off: a larger file
   that looks the same.

## 11. Capture modes

### 11a. All-In-One

All-In-One has the ⌥⇧5 key now (or ⇧⌘5 after "Replace macOS shortcuts");
Capture Window has none of its own until you record one.

1. Coming from an earlier version with Capture Window on ⌥⇧5: after the
   update ⌥⇧5 opens All-In-One and Capture Window's field is empty. With
   another key recorded for Capture Window, that key still captures windows.
2. Press ⌥⇧5. The screen dims except the selection (the last area taken on
   this display, else the middle 60%). Eight white handles with round
   ends on its edges, no outline. The two panels sit below it, centred. No
   mode is lit; Tab lights the next one, which Return then performs.
3. Drag inside to move it, drag each handle to resize it, drag outside to
   draw a new one. A click inside never reaches the window underneath. The
   pointer is an arrow inside and over the panels, a resize pointer over the
   handles and the cross outside.
4. Arrow keys move it by a point, with Shift by ten; with Option they
   resize it.
5. Type a width and press Return: the selection takes it, and A or Return
   works again at once. Type 99999: it becomes the screen's width.
6. The button with two arrows fills the screen, with the panels inside the
   bottom edge; again brings the selection back.
7. The crop button's menu opens above the dimmed screen, not behind it.
   Choose 16 : 9: resizing keeps the shape. Esc with the menu open closes only
   the menu; Esc again leaves.
8. A or Return captures the selection, F its display, W switches to picking
   a window (Space goes back), ⌘C copies with no thumbnail. Holding Control
   with a key or a click copies only.
9. The panels, the handles and the dimming are never in the captured image,
   with the selection filling the screen too.
10. Repeat 2 and 7 in light and in dark. The panels are glass and their text
    is easy to read over a white and over a black window. The width and
    height sit in wells darker than the panel, with small corners, a small ×
    between them. 8888 fits in a field.
11. With two displays: it opens on the one with the pointer, each display
    has its own last selection, and a new selection can be drawn on the
    other one, with the panels following. Unplugging a display while it is
    open closes it.
12. Type in another app before and after: keys reach that app again as soon
    as All-In-One closes, Esc included.
13. Settings › Advanced › All-In-One: Remember last selection off: it always
    opens on the middle of the screen.
14. The panel has Area, Fullscreen, Window, Scrolling, Timer, OCR and
    Recording, in that order, with every name whole. S or Scrolling starts a
    scrolling capture of the selection (section 13) without a flash of the
    undimmed screen in between.

### 11b. Self-Timer

1. Menu bar menu › Self-Timer: draw an area. Space does nothing here. On
   mouse-up the screen stays dimmed except the area, and a red pill in the
   middle of the top of the screen counts 5, 4, 3, 2, 1. Then the capture is
   taken; neither the pill nor the dimming is in it.
2. While it counts, the app under the area can be clicked and typed in.
   Open one of its menus just before the end: the menu is in the capture.
3. Esc, from any app, or a click on the pill cancels: no thumbnail, no
   sound. Esc then works in other apps again.
4. In All-In-One, T or Timer counts down on the current selection.
5. Settings › Screenshots: Self-Timer interval 3 and 10 seconds are kept to.
   Show cursor on screenshots on: the pointer is in a timed capture.
6. While it counts, the other capture shortcuts do nothing.
7. With two displays, unplug the one being counted on: it cancels.

### 11c. Freeze screen and magnifier

1. Settings › Screenshots: Freeze screen on. Open a menu in another app and
   press the Capture Area shortcut: the menu stays in the picture while you
   select, and it is in the capture. The same with a hover effect, and with
   a playing video, which stands still until the overlay closes.
2. The screen freezes without a visible delay or flash. If it does not
   freeze at all, the picture took too long and the capture is live: note
   the Mac and its displays.
3. With Freeze on, capture a window (Space during an area selection, and
   Capture Window): it is as it was when the screen froze, without a shadow.
   All-In-One freezes too, its Fullscreen included (without the pointer);
   Capture Fullscreen, Previous Area and every timed capture do not.
4. Thumbnails and the capture panels are never in a frozen capture; pinned
   and editor windows are, as in a live one.
5. Crosshair mode on, Show magnifier on: a rounded square with enlarged
   pixels follows the pointer, before and during a drag; the numbers stay
   beside the pointer. The clear spot where its two bars meet is the point
   under the pointer. Crosshair mode off: Show magnifier is dimmed and there
   is no magnifier.
6. Move to each edge and corner: the magnifier stays on the screen, and beyond
   the edge it shows plain grey. It never covers the size of the selection.
7. With two displays, one of them not Retina: the magnifier and the frozen
   picture are right on both.
8. The magnifier is never in a capture, and it is not shown when picking a
   window or in All-In-One.

### 11d. Capture Text

1. Menu bar menu › Capture Text: draw an area over a paragraph in another
   app. There is no thumbnail; a glass notice near the top of the screen says
   "Text copied" with the beginning of it, and fades after 2.5 seconds or on
   a click. Paste: the text is right, on one line.
2. The same over a picture with nothing written in it: "No text found", and
   the clipboard still has what was there before.
3. Settings › Advanced › Text recognition: Keep line breaks on: the lines
   stay lines, and an empty line separates paragraphs. In Settings ›
   Shortcuts › OCR, record keys for "With Line Breaks" and "Without Line
   Breaks": each does as it says whatever the setting.
4. Read a paragraph in a second language with "Detect Automatically", then
   with that language chosen. Note any language that only works when chosen.
5. Over a single web address: the notice has an Open button, which opens it
   in the browser. Over two addresses, or an address in a sentence, it does
   not. Detect links off: it never does.
6. All-In-One: O or the OCR button reads the selection.
7. The notice is glass, readable over a white and over a black window, in
   light and in dark, and is never in a capture. It takes neither the
   keyboard nor the front app's focus.
8. While a large area is being read, another capture can be started.

### 11e. Desktop icons

1. With icons on the desktop, take a fullscreen capture, then an area over
   some icons, then one with Self-Timer and one with All-In-One: the icons
   are in none of them, nor are desktop widgets; the wallpaper and any open
   Finder window are, and so is a notification banner. Nothing on the screen
   changes while capturing.
2. Settings › General › Desktop icons: Hide while capturing off: the icons
   are in the capture. This is how a new install starts; tick it for the steps above and below.
3. With Freeze screen on and icons hidden, the frozen picture shows the
   desktop without its icons while you select, as the capture will.
4. Menu bar menu › Hide Desktop Icons: the icons go on every display and in
   every space, and the desktop looks otherwise the same, menu bar included.
   The menu item has a checkmark. Windows are not covered. Choose it again:
   the icons are back. Quit while it is on: they are back too, and stay when
   the app opens again.
5. Settings › Wallpaper › Hidden desktop icons, with the icons hidden: Plain
   color with a colour from the well, and Custom wallpaper with a picture
   file, show at once. The picture fills the display without being stretched.
6. Desktop wallpaper with a different wallpaper in another space: switching
   to it changes the cover. With "Don't change the wallpaper when switching
   spaces" it stays.
7. Mission Control and a full-screen app: the cover behaves as the desktop
   does and never lies over an app.
8. **[2 displays]** Plug a display in and out while the icons are hidden:
   the new one is covered, and nothing is left behind.

### 11f. Capture History

1. Take captures in two different apps, then Menu bar menu › Capture
   History…: a strip fades in across the top of the screen under the
   pointer, over everything, newest first, each card with its app's icon and
   its age. The newest is chosen and offers Restore. The strip stays until
   Esc or a click outside it.
2. ← → move the selection; the row scrolls with a trackpad and with a mouse
   wheel. Return and Restore bring the card back, a double-click annotates,
   ⌫ deletes, ⌘C copies, ⌘E annotates, and each item of the right-click menu works. Show
   in Finder is only offered for a capture whose saved file still exists.
   Space shows the chosen capture large under the strip, a recording playing;
   ← → change what it shows; Space or Esc puts it away.
3. The chips All, Screenshots, Videos and GIFs each list their kind. The
   strip is readable in light and in dark. It is not in a capture taken
   while it is open.
4. Annotate a capture, black out part of it and copy or save. In the history
   the picture shows the black-out, and Restore gives the edited capture.
5. Close a thumbnail: its capture stays in the history. Delete a thumbnail:
   it leaves the history too. A capture made with Control held, one made
   with Capture Text and an image opened from a file are not in it.
6. Quit and reopen the app: the history is as it was.
7. Settings › Advanced › Keep history: drag the knob across to Never without
   letting go and back again: nothing is deleted. Let go on Never: the
   strip says the history is off and offers Open Settings, and
   `~/Library/Application Support/com.roundbytes.notboringscreenshot/History`
   holds no pictures. Back to 1 week: new captures are kept again.
8. "…" › Clear History… asks first. Cancel keeps everything; Clear History
   empties the strip and the folder, and files saved elsewhere are still
   there. "…" › Keep History ticks the current choice; another one takes effect
   at once, and Never asks first, as it deletes what is there.

### 11g. File names

1. Settings › Advanced › File name › Edit: a sheet shows the pattern with its
   elements as chips, and a preview that follows what is typed. Click into the
   middle and press an element: it goes in at the caret. Drag another one in.
   ⌫ removes a chip whole; ⌘C and ⌘V keep it. Restore Defaults brings the
   standard pattern back; Cancel, or Esc, changes nothing.
2. Make the pattern Client/ Auto-increment, Day, then save two captures from
   their cards: the files are `Client1 …` and `Client2 …`, counting every
   capture taken in between, and dragging a card into Finder gives the same
   name. Untick Remove illegal characters: `Client-3 …`.
   Then App name and Window title: capture a window, and the file has both; an
   area capture has those of the window in front. AM/PM beside Hour turns the
   hour to 12. Put the standard pattern back.
3. Tick Ask for name after every capture and take one: the thumbnail comes at
   once, and a glass panel beside it has the name selected. Type straight
   away, without clicking: the letters go into the panel. ⌘A, ⌘C and ⌘V work
   in it. Return: the panel goes, the keyboard is back in the app that had it
   (type to check), and Save uses the new name. Esc keeps the suggested one.
4. With Save on under After capture as well: the file appears once the name
   is given, under that name, and only one file does.
5. Leave a name unfinished and take another capture: the panel is not in the
   picture, the first capture has what was typed, and the panel asks about
   the second. Leave one unfinished and quit: it is saved with what was typed.
6. With Overlay side Right, and **[2 displays]** with the pointer on the other
   display: the panel is beside its card and wholly on that display.

### 11h. Formats, preset, QR codes, notch

1. File format WebP: save a capture from its card, and drag another into
   Finder. Both end in `.webp`, open in Preview and look like the screen; a
   window capture keeps its transparent corners. Back to PNG.
2. In the editor's Background panel, save a preset. Settings › Screenshots ›
   Background preset: choose it. Capture an area, a window and the screen:
   each thumbnail is on the background, and a window is not on the wallpaper
   too. Hold Shift as you release an area or click a window: that one is
   plain. Delete the preset in the editor: the popup shows None and captures
   are plain.
3. Capture Text over a QR code with words beside it: the clipboard has the
   code's content only; a link offers to open.
4. Editor › Crop: 5:4 is in the ratio menu and holds while dragging.
5. On a Mac with a camera housing, put an app in full screen and capture the
   screen: no black strip at the top. Out of full screen, the menu bar is in
   the capture.

## 12. Screen recording

Recording needs no permission beyond Screen Recording. Microphone, Camera
and Input Monitoring are each asked for once, and only when the microphone,
the camera or the keystrokes are turned on.

### 12a. An area, a window, a display

1. Menu bar menu › Record Screen: the screen dims except an area in its
   middle, and the record bar is in the middle of the area: two glass panels
   of one width, one above the other, with a small gap between them. The
   upper one is a grid of two rows. Above: Options, the area's width × height
   in darker wells with the whole-screen button after them, and the shape,
   whose crop glyph is in the accent colour while a shape is kept. Below: Microphone,
   Computer Audio, Camera, Clicks and Keystrokes, one glyph a cell, grey when
   off and in the accent colour when on; each tooltip says which it is and
   whether it is on. The lower panel has Record GIF and Record Video, each
   row a button with its key at the right (⌥↩ and ↩). Thin lines part the
   cells and rows, and the pointer fills a cell with the panel's own round
   corners where it has them. Move and resize the area, type a size, lock a
   shape: all as in All-In-One (11a). Esc leaves.
   Make the area smaller than the bar with some room round it: the bar goes
   below it, above it when there is no room below, then right of it, then
   left. Drag the area into each corner of the screen and to each edge: the
   bar is always whole on the screen and moves with the area.
   Options opens a menu: Record a Window with its key (Space), Show Cursor,
   Dim Screen While Recording and Show Countdown with a check on those that
   are on (the same switches as in Settings › Recording), Microphone and
   Camera with their devices, and Recording Settings…, which leaves the
   selection and opens Settings on Recording. The menu is over the panels and
   Esc closes the menu alone.
2. Put the area over a playing video and press Return. The rest of the
   screen stays a little dimmed and can still be clicked and typed in. Below
   the area is a small glass panel: Stop with the time in red, Pause,
   Restart, Discard and a darker end. Drag that end: the panel follows the
   pointer, stays there, and never leaves the screen. The app's icon in the menu bar is a stop symbol. After ten seconds
   click it: the panel and the dimming go, and a thumbnail appears with the
   recording's length on it.
3. Double-click the thumbnail. The movie is ten seconds long, plays without
   stutter or jumps, and shows the pointer. Beside the original its colours
   are the same. The controls, the dimming and the other thumbnails are not
   in it; a pin and an open Settings window inside the area are.
4. Pause, wait five seconds, Resume, stop. The time stands still meanwhile,
   and the movie goes from the one moment straight to the other.
5. Restart: the time begins at 0:00 again and the movie has only what came
   after. Discard: no thumbnail, and nothing in Capture History. Restart and
   Stop right after each other, a few times: nothing goes on recording.
6. The thumbnail has Trim (12f) and Upload (section 14) but no Annotate and
   no Pin. Copy, then ⌘V in Finder and in a chat app: the movie file. Save: "Recording" and the date in the save
   folder. Drag it into Finder: the same name. In Capture History it has its
   length on it; Restore, Copy, Save and Delete work.
7. Record Screen, then Space or Options › Record a Window, and click a window: it is recorded at
   once, without what lies over it. Move it, make it larger, drag it to
   another display: the movie stays on the window, and the clear part of the
   dimming and the controls are round it again a moment after it stops.
   Minimise it and bring it back: they wait where it was.
   Close it: the recording ends and is kept, and a notice says why.
8. The button with two arrows, then Return: the whole display is recorded
   and nothing is dimmed. An area as tall as the screen but not as wide has
   the controls beside it. For the whole display they are inside its bottom edge, or on the
   other display when there is one, and are not in the movie.
9. All-In-One, R or Recording: the same choice, on the selection as it was.
10. Settings › Shortcuts › Screen Recording: record keys for Record Screen,
    Pause/Resume and Restart. Each works while another app is in front, and
    Record Screen stops too. Give Start Video Recording another key: it
    starts the recording, Return no longer does, and the Record Video row
    shows it at its right and in its tooltip. Give Select Window another key:
    Options › Record a Window shows it. Remove Start GIF Recording's key: the
    Record GIF row shows none. Restore the defaults.
11. While recording, take a screenshot of the same area: it is taken as
    usual, and its thumbnail is not in the movie.
12. While recording, click the stop symbol with Control held or with the
    right button: the menu opens, with Stop Recording in it.
13. Settings › General › Show icon off, then record from the shortcut: the
    stop symbol is in the menu bar while it records, and goes afterwards.
14. With icons on the desktop and Hide while capturing on, record the whole
    display: the icons and desktop widgets are not in the movie; the wallpaper
    and an open Finder window are. Off: the icons and widgets are in it.
15. All of the above in light and in dark: the controls are easy to read over
    a white and over a black window.

### 12b. Nothing is lost

1. Quit the app while it records: it quits a moment later. The movie is in
   the save folder, and in Capture History when the app is opened again.
2. Put the Mac to sleep while it records, and wake it: the recording has
   ended, its thumbnail is there, and a notice says why.
3. **[2 displays]** Unplug the display being recorded: the same.
4. Record ten minutes of something moving. In Activity Monitor the app's
   memory is about the same after one minute and after ten, and picture and
   time still agree at the end of the movie.
5. On the largest display there is, record it whole for a minute with a video
   playing. Note the Mac, the display and whether the movie stutters.

### 12c. Sound

Play the movies in QuickTime Player, which plays both tracks at once. Many
browsers and chat apps play only the first: the microphone, if there is one.

1. Both off, their glyphs grey: the movie is silent. Quit and open
   the app again: each is as it was left.
2. Computer Audio on, its symbol in the accent colour; no permission is asked
   for. Record a video that plays with sound: the sound is clear and in step
   with the lips from beginning to end. Take a screenshot meanwhile with Play
   sounds on: the shutter sound is not in the movie.
3. Record one window with Computer Audio while another app plays music: only
   the sound of the window's own app is in the movie.
4. Microphone, the first time: the dimming and the panels go, and macOS asks
   for the microphone with a sentence that says what it is for. Nothing covers
   the question. Allow: the selection is back as it was and the symbol has
   the accent colour. This question comes once, and never before the click.
5. Clap in view of a camera or click something that sounds, speaking as you
   go: the voice is clear and in step with the picture, from the first word.
   Pause, talk, Resume: what was said in the pause is not in the movie, and
   the rest is still in step.
6. Both on, for ten minutes: both are heard, and both are still in step at the
   end.
7. System Settings › Privacy & Security › Microphone: turn the app off and
   open it again. Record Screen: the microphone is off, and a notice says that
   macOS does not allow it. Turn it on: the same notice, and it stays off.
   Return still records. Open Settings leaves the selection and opens the
   Microphone list.
8. Click Microphone with the right button, or with Control held, or choose
   Options › Microphone: the menu lists System Default and each microphone,
   with a check on the one in use. The right click does not turn it on or
   off. The menu is over the panels, and Esc closes the
   menu alone. Choosing one turns the microphone on and that one is recorded:
   tap on each to hear which it is.
9. Record with a USB microphone and unplug it: a notice says so, the recording
   goes on, and the movie has the voice up to that moment and the picture to
   the end. Unplugged before recording, the system's own choice is used.
10. Record with Bluetooth headphones as the microphone: the voice is at the
    right speed and pitch and in step. Note how long the start takes.
11. An audio interface with several inputs: the first two are recorded.

### 12d. Cursor, clicks, keystrokes and camera

Each is as it was left when the app is opened again. All of them go into the
movie, unlike the controls and the dimming.

1. Options › Show Cursor off: the pointer is not in the movie. On: it is.
2. Clicks on; no permission is asked for. Record an area: each click in it,
   with any button, has a yellow ring that widens and fades, on the screen and
   in the movie, in the right place also at the area's edges. The click does
   what it always does. A click outside the area, or on the controls, has none.
3. With Reduce Motion on (System Settings › Accessibility), the ring stands
   still for a moment instead.
4. Keystrokes, the first time: the selection goes, and macOS asks for Input
   Monitoring. Nothing covers the question, and a notice says what to do.
   Allow the app in System Settings, quitting and opening it again if macOS
   says so. Record Screen, Keystrokes: it is on. The question never comes
   again, and never before the click.
5. Record and press ⇧⌘4, ⌘C, ⌃→ and ⌥⌫: each shows at the bottom of the area
   for a moment. Type a word and a password, also with letters typed with
   Option (⌥L, ⌥⇧4): nothing shows. Hold ⌘C down: it stays while the key is
   down.
6. The first key pressed right after the recording began is in the movie, and
   so is the first click.
7. Camera, the first time: macOS asks for the camera, uncovered, with a
   sentence that says what it is for. Allow: the selection is back and Camera
   is on.
8. Record: a round picture is at the bottom right of the area, as in a mirror,
   and is there from the first moment of the movie. Drag it about: it stays in
   the area. With Show countdown on it is there during the countdown.
9. Settings › Shortcuts › Toggle Camera Fullscreen: record a key. While
   recording it fills the area with the camera, and puts it back where it was.
10. Camera with the right button or with Control held, or Options › Camera:
    System Default, each camera, and the three sizes, with a check on those
    in use. Choosing a camera turns it on.
11. Restart: the rings, the keys and the camera are still there, the camera
    where it was dragged to. Stop: they go, and the camera's light goes off.
    The same after Esc in the countdown and after Discard.
12. Unplug a USB camera while it records: a notice says so and the recording
    goes on without it. Use the camera in another app at the same time: both
    have it, or a notice says why this one does not.
13. Turn the app off under Camera, and under Input Monitoring, in Privacy &
    Security and open it again. Record Screen: the switch is off and a notice
    says that macOS does not allow it. Return still records. Open Settings
    opens the right list.
14. Turn all of them on and record a window: the rings, the keys and the
    camera are in the movie, round the window. Move and resize the window while
    it records: they stay with it.
15. Record a whole display with the camera on, and rearrange the displays or
    change the resolution meanwhile: the camera and the rings stay in it.
16. All of it in light and in dark, over a white and over a black window.

### 12e. GIFs

1. Record Screen, an area with something moving in it, Record GIF (or ⌥Return).
   It records as a video does, with the same controls. Stop: the thumbnail
   comes at once, dimmed, with GIF on it and a ring that fills. When the ring
   is full the thumbnail is as bright as any other.
2. Drag the finished one into a browser window and into a chat app: it moves,
   loops for ever, runs at the speed of what was recorded, and is 800 pixels
   wide (Settings › Recording › GIF), or as wide as the area when that is less. The colours are close to
   the original; a photo in it has fine grain, not bands.
3. With Microphone and Computer Audio on: the GIF is made without them, and
   both are still on for the next video. Cursor, Clicks, Keystrokes and Camera
   are in the GIF as in a video.
4. While the ring fills, point at the thumbnail: only the X and Cancel are
   there. A double-click, a drag, ⌘C, ⌘S and ⌘U do nothing. The menu has
   Cancel GIF, Close and Close All. Meanwhile take a screenshot and annotate it:
   nothing waits for the GIF.
5. Cancel: the thumbnail goes, and Capture History has neither a GIF nor a
   video of it.
6. Close it with the X while the ring fills, then Restore Recently Closed: it
   is back, still being made or finished. In Capture History it is a GIF too.
7. With Auto-close on, the thumbnail stays until the GIF is finished and
   closes after the usual time from then on.
8. Record two GIFs right after each other: the second one's ring stays empty
   until the first is finished, and both are made.
9. Record Screen, Space, then click a window with Option held: a GIF of that
   window. Without Option: a video. The tooltip of Options › Record a Window
   says so.
10. Record a GIF of two minutes: a notice says that a video is smaller, and
    the GIF is made all the same. In Activity Monitor the app's memory stays
    under a few hundred megabytes, and the Mac can be used as usual.
11. Quit while the ring fills: the app quits when the GIF is finished, and it
    is in the save folder. With a very long one it quits after 20 seconds, and
    the video is in the save folder instead.
12. Settings › Shortcuts › Start GIF Recording: record another key. It starts
    the GIF, ⌥Return no longer does, and the Record GIF row shows it at its
    right and in its tooltip.
13. The ring, the dimming and Cancel in light and in dark, over a white and
    over a black picture, and on a very wide or very tall one.

### 12f. Trimming

1. Record half a minute with sound and with something that moves. Point at the
   thumbnail: scissors at the bottom left. Click them, or press ⌘E after a click
   on the thumbnail, or choose Trim… in its menu: a window with the movie and,
   under it, a strip of its pictures from beginning to end. A GIF's thumbnail
   has none of the three.
2. Space, the play button or a click on the movie plays it, with sound, and a
   line runs along the strip. Click in the strip, or drag: the movie shows the
   picture there. ← and → go a picture back and on.
3. Drag the left handle, then the right one: the movie shows the picture the
   recording will begin or end with, the rest of the strip gets darker, and
   the time at the top says what is left. Play: only that part, then it stops
   at its end, and playing again starts at its beginning.
4. Done: the time at the top counts up, the window closes, and the thumbnail
   has the new length and, with a new beginning, a new picture. Double-click
   it: exactly the part that was chosen, picture and sound in step, first and
   last picture right. Copy, Save, a drag and Capture History give the same.
5. Save a recording, then trim it and save again: the file in the save folder
   is replaced, not joined by a second one.
6. Audio, Mute: the movie is silent at once, and after Done the file has no
   sound. All of Audio is dimmed for a recording without sound.
7. Save As… (also ⇧⌘S): asks where, writes the chosen part there, and leaves
   the window open and the recording whole. Over a file that exists: it is
   replaced.
8. Trim a long recording of the whole screen: the time counts up steadily and
   the Mac can be used meanwhile. Cancel or Esc: nothing has changed and the
   handles are where they were. Quit during it: the app quits when it is done,
   and the trimmed recording is in Capture History.
9. Esc, ⌘W or the red button, without Done: the recording is as it was.
10. Delete the recording from its thumbnail while the window is open: the
    window closes. Trim… twice: one window, brought to the front. Two
    recordings: two windows, not on top of each other.
11. Narrow the window, widen it, make it full screen: the strip fills it with
    pictures of the right shape, and the handles stay at their times.
12. With VoiceOver: the start and the end are sliders that say their time and
    can be moved.
13. All of it in light and in dark.

### 12g. More recording options

1. Settings › Recording › General, the Options of clicks: Filled and Animated
   change the ring as named. Of keystrokes: three sizes, and dark, light or
   automatic.
2. Camera menu › Shape: circle, square and wide, each kept in the area.
3. Record with a microphone: the meter in the controls moves with your voice.
   With the microphone muted, a notice says after a few seconds that nothing is
   heard.
4. “Do Not Disturb” while recording, without the two shortcuts: a notice says
   how to make them, and a notification is on the screen and not in the movie.
   With them (“Openshot Focus On” and “Openshot Focus Off”, each one Set
   Focus action): Do Not Disturb is on in Control Center while it records and
   off after Stop or Discard.
5. With a camera that offers Presenter Overlay, turn it on from the menu bar
   while a display is recorded: it is in the movie.

### 12h. Style of a recording

1. Record with a few clicks far apart. Trim…, Style: each background and shape
   shows on the movie at once. Done: the file plays as shown, with sound.
2. Zoom on clicks: the movie moves in on each click and out after it, without
   jumps, and never shows past an edge. Motion blur softens only the movement.
3. Click rings are where the clicks were, also after trimming the beginning.
4. Save As… writes the styled movie and leaves the recording as it was. Style
   set back to plain: Done changes nothing but the cut.

5. Settings › Recording › Edit the pointer after recording, and Open Video
   Editor in the after-capture table. Record while moving and clicking: the movie shows an arrow where the
   pointer was. In the editor, pointer size, smoothing and Show pointer change
   it; Done writes what was shown. Zoom on clicks follows the pointer.
5b. Under the strip: type a width; the height follows, Dimensions says Custom
   and the estimated file size changes. Type more than the recording
   has: its own size comes back. Choose 720p: the fields follow. Change
   volume at 200%: it plays louder, and so does the file.
6. Video quality, Dimensions, and Audio with mono or a volume, then Done: the
   file is smaller, lower, quieter, or has one channel, as chosen.
7. Cancel at the bottom left closes the window and changes nothing; while
   something is written it stops that, and the window stays.

## 13. Scrolling capture

Look at these first, they are the ones only a real screen can show:

- The controls, the outline, the dimming, the picture so far, the thumbnails
  and the pointer are never in the result, with the area under them too.
- Return ends the capture while another app is in front, and neither Return
  nor Esc is typed into that app. Both work there again as soon as the
  capture is over, however it ended.
- After a scrolling capture, ⌃⌥⇧4 still copies an area only.
- Auto-Scroll moves a page down, not up, with Natural scrolling on and off
  (13d, step 3).

### 13a. A page

1. Menu bar menu › Scrolling Capture: the screen dims except an area in its
   middle. Under it are Start Capture and Auto-Scroll (off), each a pill by
   itself. Move and resize the area as in All-In-One (11a). Space does
   nothing. Esc leaves.
2. Put the area over a long web page and press Return. The page can be
   scrolled and clicked at once. The rest of the screen stays dimmed. Under the
   area are only Cancel and Done; a line of words shows under them only when
   something needs saying.
3. Scroll down slowly, with the trackpad and with a mouse wheel. The picture
   so far appears beside the area, its foot level with the area's, and grows
   up to the top of the screen, always showing the newest part. It stays on
   its side. Press Return at the end: a thumbnail with the top
   of the page, and the shutter sound.
4. Double-click the thumbnail. Every line is there once, none cut or doubled,
   and the colours are those of the page. Do 2 to 4 with a page of text, one of
   pictures, a long list in a native app and a chat.
   Again with quick flicks of two fingers on the trackpad: the same picture. Do
   it over a list of files, a table and a block of code, whose rows are built
   alike.
5. A page with a header that stays put, and one with a bar at the bottom as
   well: each is in the result once, the header at the top, the bar at the end.
6. Scroll up again half way, then down: nothing is added twice, and it goes on
   from where it was. Once more, all the way back to the top, and end there: no
   pale rows of the top lie over the end of the picture.
7. Jump far down (click in the scroll bar): "Lost track. Scroll back a little."
   Scroll back to any part it has, not only the last: it goes on from there.
   Over a playing
   video, or an empty stretch, it says that it cannot line things up, and what
   it has is kept.
   With a small window that floats over the page (a video call, a notice): it is
   not in the picture, on the way down and on the way back up. The picture so far
   shows from the start and keeps up with the page.
8. A wide table or a timeline, scrolled sideways: the picture so far is under
   or over the area, and the result is one wide picture. In a page that is
   wide as well as long, the first movement decides which way it grows.
9. A page long enough to reach the end of what the app keeps (16,384 pixels):
   it says so, and Done keeps it.
10. On a Retina display and on one that is not; with the display's colour
    profile a wide one and sRGB: sharp, and the right colours.

### 13b. Starting and ending

1. Done without scrolling: a plain capture of the area. Cancel and Esc: no
   thumbnail, no sound, nothing in Capture History.
2. All-In-One, S or Scrolling: the same, on the selection as it was, and
   All-In-One opens on it the next time. With Control held it copies only.
3. **[2 displays]** Unplug the display while it goes on: what there is gets its
   thumbnail, and a notice says why. The same when the Mac sleeps.
4. While recording the screen, Scrolling Capture beeps and nothing shows.
   During a scrolling capture, Record Screen beeps, and the other capture
   shortcuts do nothing.
5. Settings › Shortcuts › Scrolling Capture: record a key for Scrolling Capture
   and press it in another app. Give Start/Stop Capturing another key, for
   example F6: it starts and ends the capture, Return does neither, and the
   buttons' tooltips name it. Restore the defaults.
6. With icons on the desktop and Hide while capturing on, capture an area of
   the desktop: the icons are not in it.
7. The area against each edge of the screen, and the whole screen: the panel
   and the picture so far always have a place, and can be read. In light and
   in dark, over a white and over a black window.

### 13c. Long captures elsewhere

1. The thumbnail shows the start of a very long capture at a width at which it
   can be made out; a wide one from its left. Capture History shows its middle.
2. Annotate it: the editor opens on its beginning, as wide as the window or at
   100%. Scroll to the end, draw there, ⌘0 for all of it, zoom in again. Done,
   then Save: the whole length, with the drawing.
3. Pin it: it opens as large as the screen allows, not larger. After a click
   on it, ⌘+ goes to 10%, then 20%, and ⌘− goes back to where it opened. A
   click on the readout shows it at its real size.
4. Copy, Save as PNG, JPEG and HEIC, and drag it into Finder: the same length
   each time. With File format WebP it is saved as PNG when it is longer than
   16,383 pixels.

### 13d. Auto-Scroll

Until step 2 has been done, System Settings › Privacy & Security ›
Accessibility must not list the app.

1. Click Auto-Scroll. A sentence of ours says why macOS will ask. Not Now: the
   switch stays off, macOS asks nothing, and the area is still there to be
   captured by hand. Click it again and choose Continue: the choice of the area
   closes, so that nothing covers the question of macOS, and a notice says to
   allow the app and to turn Auto-Scroll on again. Deny it: a capture scrolled
   by hand works as before.
2. Click it again: no question a second time, but a notice with Open Settings,
   which opens the Accessibility list. Allow the app there and click
   Auto-Scroll once more: it is on, without starting the app again if macOS
   lets it. It is still on after the app was quit and opened.
3. Put the area over a long web page, press Return, and leave the pointer in
   the area. After a moment the page scrolls down by itself, evenly, and the
   panel says "Scrolling for you. Press Done to stop here." At the end of the
   page it says "Nothing more to scroll. Press Done." and waits. The result
   has every line once. Do it with Natural scrolling on and off, with a page
   of text, a native list and a chat.
4. While it scrolls, move the pointer out of the area, and onto the panel when
   the area is under it: it waits and says so, and nothing else on the screen
   is scrolled. The same over a pinned picture and a thumbnail that lie on the
   area: the picture is not faded. Back in the area it goes on. With the
   pointer in the area from the start, the panel never says to move it there.
5. Scroll along with it, and against it: nothing is in the result twice. Hold
   ⌘, ⌃ and ⇧ in turn: the page does not zoom and does not go sideways.
6. A page that loads more at its end: it goes on when more comes within about
   a second. A page that glides or jumps when it is scrolled: it goes back a
   little and on in shorter steps, and when that does not help it says "Lost
   track. Scroll back a little." and leaves the scrolling to you.
7. A wide table or a timeline that only scrolls sideways: after a moment
   without anything moving it tries sideways, and goes on that way.
8. Done, Return, Esc and Cancel in the middle of it: the page stops at once.
9. From All-In-One: Scrolling uses Auto-Scroll when it was left on.
10. Take the permission away in System Settings while it is on, then start a
    scrolling capture: a notice says that Auto-Scroll is off, and the capture
    can be scrolled by hand.

## 14. Cloud

Google Drive needs a client ID and secret in the build, or of your own: see
[google-drive-setup.md](google-drive-setup.md).

How an upload shows, wherever it starts:

- **With its thumbnail on screen**, the thumbnail goes dim over a blurred copy
  of itself and says "Uploading…" at the press, with a thin bar and a small,
  dim × (Cancel Upload) at its end; no other button on it takes a click
  while it uploads, and its menu has Cancel Upload in place of Upload. It
  ends in "Link copied" under a check mark ("Link copied (private)" for a
  private link), or in a sentence saying what went wrong, and after a few
  seconds the thumbnail looks as before. VoiceOver says
  "Uploading…" and then the outcome.
- **With no thumbnail on screen** (none was shown, it was closed while it
  uploaded, or Hide Overlays is on), a notice says "Link copied" (with "The
  link is private." under it for a private link) or "Upload failed" over the
  sentence.

In both cases the link alone is on the clipboard.

Quit while an upload goes up: a question says "An upload is still running"
("2 uploads are still running" for two) with Quit and Cancel. Cancel: the
app stays and the upload goes on. Quit: the upload is called off, no link
is put on the clipboard, and the app quits. With nothing uploading, Quit
asks nothing.

### 14a. The tab

1. The first time the tab is shown after the app starts, it looks for
   an earlier sign-in: the part shows its sentence and a small spinner
   meanwhile (often too briefly to see; Google Drive without a client ID
   shows a dimmed Connect at once), never a Connect that turns into
   Disconnect. After that, each time the tab is shown it asks again without
   a spinner, and what it shows changes only when the answer differs.
   Connect, close the window and open Settings again from the menu bar: it
   is still connected, with no spinner and no Connect first.
2. With nothing connected, upload from a thumbnail (⌘U): it says
   "Uploading…", then "Connect a cloud in Settings", and Settings opens on
   the Cloud tab.
3. Use the tab with the keyboard alone: Tab goes from top to bottom, Return
   presses Connect (or Save while Advanced is open with a change), Esc
   cancels a sign-in. VoiceOver reads every control and the status
   sentence, and says the outcome of a sign-in when it comes.
4. Type a client secret, then choose another tab, or close the
   window: back on Cloud, the field is empty.

### 14b. Google Drive

0. A build with `NBS_GOOGLE_CLIENT_ID` and `NBS_GOOGLE_CLIENT_SECRET` set
   shows only "Sign in with Google": no Advanced, no client ID or secret.
   The steps below that speak of Advanced need a build without them.
1. Without a client ID, Sign in with Google is dimmed, the tab says "Add a client ID
   under Advanced first." with a Set-up guide link beside it that opens
   google-drive-setup.md in the browser, and Advanced is open already: on a
   new install, and whenever the client ID is taken away. Paste only the
   ID, Save: the button stays dimmed and the tab says "Add the client secret
   under Advanced too."
   Paste the secret, Save: the secret field empties and says "Saved", and
   the button can be pressed. (A build with `NBS_GOOGLE_CLIENT_SECRET` set says
   "Supplied by this build" in the empty field instead.)
2. Sign in with Google: the browser opens Google's sign-in and the tab says "Waiting for
   the browser…" with Cancel. Cancel: it goes back to Sign in with
   Google with no message. Press it again and allow access: Settings comes back in front of
   the browser, with "Anyone with the link can view" and Disconnect under the
   Google Drive logo, and no e-mail address. Close Settings while the browser waits, then allow
   access: Settings does not open again.
   Choose another tab while the browser waits, then allow access: Settings
   comes back on the Cloud tab, showing how the sign-in ended. Connect and
   leave the browser for five minutes: the tab says "The sign-in took too
   long. Try again.", and Settings stays where it is, behind what is in
   front.
   With the right client ID and a wrong secret under Advanced, Connect and
   allow access: "Google did not accept the client ID or secret. Check
   them under Advanced.", marked as a failure, and Advanced opens.
   With a client ID Google does not know (change one letter under
   Advanced, Save), Connect: Google is expected to stop on an error page of
   its own, and the tab keeps saying "Waiting for the browser…". Cancel,
   put the right client ID back, Save and Connect: it signs in.
3. Upload a screenshot from a thumbnail and one from the editor, a video
   and a finished GIF from their thumbnails (the upload button, ⌘U or the
   menu): each ends in "Link copied", and the link opens the capture in a
   private browser window. An "Openshot" folder in your Drive
   holds them.
   In Settings › Cloud, choose Drive folder › New Folder…, name it and upload a
   screenshot and a video: Drive shows that folder with both in it. Choose
   Openshot again: the next upload goes there. New Folder… and Cancel changes
   nothing.
4. Turn "Anyone with the link can view" off and upload: "Link copied
   (private)", and the link asks a private window to sign in.
5. Start an upload of a large screenshot (a full-screen capture of a big
   display, on a slow network if need be) and press the × on its thumbnail:
   it is called off, nothing is put on the clipboard, and no half file is
   left in the folder. Start another and choose Cancel Upload in its
   thumbnail's menu: the same. Start another and close its thumbnail while
   it goes up: a notice tells how it ended.
   Open a video's Trim window, then upload the video: Done is dimmed, and
   its tooltip says "The recording is being uploaded."; Save As works. The
   thumbnail's menu has Trim… dimmed, and ⌘E opens nothing. Once the link
   is copied, Done and Trim… work again. Trim a long video and press Done:
   while "Trimming…" counts up, the thumbnail's Upload button and ⌘U only
   beep, and its menu has Upload dimmed ("The trimmed recording is being
   saved."). Once it is saved, Upload sends the trimmed video.
6. Tick "Upload to Cloud & copy link" in the Recording column of Settings ›
   General › After capture, then record a video and a GIF: each goes up when
   it is made (the GIF once its ring is full) and opens from its link.
7. Settings › Quick Access › Close after uploading: a thumbnail closes a few
   seconds after "Link copied". Untick it: it stays, and its auto-close
   time applies.
8. Turn Wi-Fi off and upload: "No connection. Try again." Turn it on and
   try again: it goes up.
9. Delete the "Openshot" folder in Drive (and empty the trash),
   then upload: a new folder is made and the upload goes into it.
10. Change the client ID under Advanced while connected and Save: the tab is
    disconnected first, then shows Connect for the new client.
11. Disconnect: the tab shows Connect, and the app no longer appears under
    your Google account's third-party connections.

## 14d. Reference settings and menu

1. The menu bar menu: an icon before each feature, none before About, Welcome
   Guide, Settings and Quit; the order is the reference's.
2. Editor: draw, ⌘Z takes it back, ⇧⌘Z brings it back. While typing in a text
   box, ⌘Z takes back the typing.
3. Settings › Screenshots › Crosshair mode › When ⌘ is held: in an area
   selection the lines show only while ⌘ is down.
4. Settings › Advanced › File name › Edit, Use UTC time zone: the example and
   the next capture's name have UTC time.
5. Settings › Shortcuts › Use System Default Shortcuts, with macOS's screenshot
   keys on: it says which to turn off and takes ⇧⌘3, 4 and 5 once they are
   free. Quit the reference first: it uses the same keys.
6. Settings › Recording › keystroke Options: each position and Blur background
   show in the preview, and in a recording.
7. Settings › Recording › Video › Record on a single track, with computer audio
   and a microphone: the movie has one sound track.

## 15. Commands by link

1. With Settings › Advanced › Allow control through URL links off,
   `open "openshot://capture-area"` shows a notice and captures
   nothing.
2. On: `capture-area`, `capture-fullscreen`, `all-in-one`, `record-screen`,
   `open-history` and `open-settings?tab=advanced` do as named.
   `capture-area?x=100&y=100&width=300&height=200&action=copy` copies that area,
   measured from the lower left, without a selection.
3. A command or a value that does not exist shows a notice or does nothing;
   none uploads anything.

## Zooms, tips and the scrolling guide

1. Open a recording in Trim, Style, Add Zoom. A blue part shows under the strip
   and its settings open. Drag the frame on the small picture; play: the view
   goes there and back.
2. Drag the part, then its ends. It stops at its neighbours. Delete removes it;
   with the last one gone the lane goes too.
3. Settings, Recording: turn on Edit the pointer after recording. Record while
   going over a link and a text field. The pointer in the movie is a hand and a
   text beam there.
4. Choose Scrolling Capture and click the "?". The guide's last page starts one.
5. Take some captures. Every third one has a tip over the card, each tip once.
6. With an upload destination set up, upload a card. It is under Recently Uploaded
   in the menu bar menu.
7. With widgets on the desktop and Hide desktop icons on, take a full-screen
   capture: neither icons nor widgets are in it.
8. Record with the camera on in Presenter Overlay (the green item in the menu bar):
   our own camera picture goes away meanwhile.
