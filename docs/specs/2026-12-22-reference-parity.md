# Reference parity: settings and shortcuts

Date: 2026-12-22. Source: 18 screenshots of the reference Mac app's Settings window, supplied by the owner, who asked for functional and layout parity with it. This file is the checklist; more reference material is expected and will be added here. Later additions: one photo of the All-In-One screen (see "All-In-One").

## What parity means here

- **Matched:** the set of settings, how they are grouped into tabs, their order, the controls used, the behaviours behind them, and the default shortcuts. The reference window is built from standard macOS controls, so using the same native controls gives the same look.
- **Ours:** the app name, icon, toolbar and illustration artwork (SF Symbols or our own drawings), colours, and the wording of explanatory sentences. Short functional labels such as "Start at login" are generic and may be the same.
- **Left out:** anything tied to the reference vendor's own business: its licence manager, device unlinking, cross-promotion of its other products, and usage statistics. This project has no telemetry. Its cloud account is left out too, but a cloud of our own is not (owner's direction, 2026-12-27): see "Cloud".

"Seen" is the value visible in the owner's screenshots; it is their configuration, not necessarily the factory default. "When" is the plan that delivers the feature the setting needs: **now** means the feature already exists in the Plan 1 build and only the setting is missing.

## Window

A preferences window with a toolbar of ten tabs, icon above label, in this order: General, Wallpaper, Shortcuts, Quick Access, Recording, Screenshots, Annotate, Cloud, Advanced, About. The window resizes to fit each tab. A tab appears once at least one of its settings works.

## General

| Setting | Control and seen value | When |
|---|---|---|
| Startup: Start at login | checkbox, off | done |
| Sounds: Play sounds | checkbox, off | now |
| Shutter sound | popup, "Default"; disabled when sounds are off | now |
| Menu bar: Show icon | checkbox, on | now |
| Export location | folder popup, Desktop | done (rename from "save folder") |
| Desktop icons: Hide while capturing | checkbox, on | Plan 4 |
| After capture | table: one row per action, a checkbox column for Screenshot and one for Recording | see rows |
| · Show Quick Access Overlay | screenshot on, recording on | done / Plan 5 |
| · Copy file to clipboard | off, off | done / Plan 5 |
| · Save | off, off | done / Plan 5 |
| · Upload to Cloud & copy link | off, off | Plan 3 / Plan 5 |
| · Open Annotate tool | screenshot only, off | Plan 2 |
| · Pin to the screen | screenshot only, off | now |
| · Open Video Editor | recording only, off | done: opens the Trim window |

## Wallpaper

| Setting | Control and seen value | When |
|---|---|---|
| Wallpaper shown while desktop icons are hidden | radio: Desktop wallpaper (seen) / Custom wallpaper (file popup) / Plain colour (colour well) | Plan 4 |
| Don't change the wallpaper when switching spaces | checkbox under Desktop wallpaper, off | Plan 4 |
| Window screenshots | two picture choices: With wallpaper (seen) / Transparent | now |
| · Hold Shift while capturing | gives a transparent background for that capture | now |
| Padding | slider, Min … Default … Max, seen at Default | now |
| Shadow: Capture window shadow | checkbox, on | done |
| · Hold Option while capturing | disables the shadow for that capture | now |

## Shortcuts

A grouped list; each row is an action and a shortcut recorder. A Restore Defaults button sits below the list.

| Group | Action | Seen | When |
|---|---|---|---|
| General | All-In-One | ⇧⌘5 | Plan 4 |
| | Toggle Desktop Icons | none | Plan 4 |
| | Open Capture History | none | Plan 4 |
| | Restore Last Capture | none | now |
| Screenshots | Capture Area | ⇧⌘4 | done |
| | Capture Previous Area | none | in progress |
| | Capture Fullscreen | ⇧⌘3 | done |
| | Capture Window | none | done |
| | Self-Timer | none | Plan 4 |
| | Capture Area & Copy to Clipboard | none | now |
| | Capture Area & Save | none | now |
| | Capture Area & Upload to Cloud | none | Plan 3 |
| | Capture Area & Annotate | none | Plan 2 |
| | Capture Area & Pin to the Screen | none | now |
| Screen Recording | Record Screen / Stop Recording | none | Plan 5 |
| | Select Window | Space | Plan 5 |
| | Start Video Recording | Return | Plan 5 |
| | Start GIF Recording | ⌥Return | Plan 5 |
| | Pause/Resume Recording | none | Plan 5 |
| | Restart Recording | none | Plan 5 |
| | Toggle Camera Fullscreen | none | Plan 5 |
| Scrolling Capture | Scrolling Capture | none | Plan 6 |
| | Start/Stop Capturing | Return | Plan 6 |
| OCR | Capture Text | none | Plan 4 |
| | Capture Text With Line Breaks | none | Plan 4 |
| | Capture Text Without Line Breaks | none | Plan 4 |
| Quick Access Overlay | Hide/Show Overlays | none | now |
| | Save All Overlays | none | now |
| | Close All Overlays | none | done (menu only) |
| Pin | Choose and Pin an Image | none | in progress |
| | Toggle Pins Visibility | none | done (menu only) |
| | Close All Pins | none | done (menu only) |
| | Pin Last Screenshot | none | now |
| Annotate | Open File | none | Plan 2 |
| | Open From Clipboard | none | Plan 2 |
| | Annotate Last Screenshot | none | Plan 2 |
| | Copy Object to Clipboard | ⌘C | Plan 2 |
| | Duplicate Object | ⌘D | Plan 2 |
| | Save | ⌘S | Plan 2 |
| | Save as | ⇧⌘S | Plan 2 |
| | Copy Screenshot to Clipboard | ⇧⌘C | Plan 2 |
| | Upload to Cloud | ⌘U | Plan 3 |
| | Print | ⌘P | Plan 2 |
| | Pin to the Screen | none | Plan 2 |
| | Add New Screenshot | ⇧⌘I | Plan 7 |
| Annotate tools | Increase Tool Size | = | Plan 2 |
| | Decrease Tool Size | - | Plan 2 |
| | Background Tool | B | Plan 7 |
| | Move Tool | V | Plan 2 |
| | Crop & Resize Tool | K | Plan 2 (crop), resize in Plan 7 |
| | Draw Tool | D | Plan 2 |
| | Highlighter Tool | M | Plan 2 |
| | Line Tool | L | Plan 2 |
| | Text Tool | T | Plan 2 |
| | Arrow Tool | A | Plan 2 |
| | Counter Tool | C | Plan 2 |
| | Ellipse Tool | E | Plan 2 |
| | Redaction Tool | P | Plan 2 (one tool; pixelate, blur and black-out are its styles) |
| | Spotlight Tool | H | Plan 7 |
| | Rectangle Tool | R | Plan 2 |
| | Filled Rectangle Tool | F | Plan 2 |

The editor tool keys above replace the ones in Plan 2 (which used O, P, H, N, B, M and C differently). The system shortcuts ⇧⌘3, ⇧⌘4 and ⇧⌘5 can only be used after the user turns off macOS's own screenshot shortcuts; the first-run window explains how.

## Quick Access

| Setting | Control and seen value | When |
|---|---|---|
| Position on screen | popup, Left | done |
| Multi-display: Move to active screen | checkbox, on; the active screen is the one the pointer is on | now |
| Overlay size | slider, five steps, seen at the middle | now |
| Auto-close: Enable | checkbox, off | done (as one popup; split to match) |
| · Action | popup, "Save and Close" | now |
| · Interval | popup, 30 seconds | done |
| Drag & drop: Close after dragging | checkbox, on; hold Option to keep the item | now |
| Cloud upload: Close after uploading | checkbox, on | Plan 3 |
| Save button behavior | popup, Save to "Export location"; Option-click asks for a destination | now |

## Recording

Three segments: General, Video, GIF. All Plan 5.

| Segment | Setting | Control and seen value |
|---|---|---|
| General | Controls: Show controls while recording | checkbox, on |
| | Menu bar: Display recording time | checkbox, off |
| | Retina: Scale Retina videos to 1x | checkbox, off |
| | Notifications: "Do Not Disturb" while recording | checkbox, off |
| | Cursor: Show cursor | checkbox, on |
| | Cursor: Highlight clicks, with Options… | checkbox, off |
| | Keyboard: Show keystrokes, with Options… | checkbox, off |
| | Recording area: Remember last selection | checkbox, off |
| | Recording area: Dim screen while recording | checkbox, on |
| | Recording area: Show countdown | checkbox, off |
| Video | Max resolution | popup, Original |
| | Video FPS | popup, 60 |
| | Audio: Computer Audio Settings… | button |
| | Record audio in mono | checkbox, off |
| | Open Video Editor after recording | checkbox, off; done, the same setting as in After capture |
| GIF | GIF FPS | field and slider, 15 |
| | GIF quality | slider Low … High |
| | Optimize GIFs | checkbox, on |
| | GIF size | popup, "800 x auto" |

**Record bar (rebuilt 2026-12-27).** Source: the vendor's own published
picture of the panel shown before a recording starts; the owner said ours was
"still not like reference". Seen in it: two panels stacked, one width. The
upper one is a grid of two rows: a sliders button, the width and height fields
with an × between them and an expand button after them, a crop-shaped button;
below, five equal cells with one glyph each: microphone, a display with a
speaker, camera, a pointer with click rays, a ⌘ key. The lower one is a list of
two rows: a GIF badge, "Record GIF" and ⌥↩ at the right; a camera, "Record
Video" and ↩ at the right. Hairlines between the cells and the rows. A third
panel, "Record in Studio Mode", is the vendor's video studio and is left out:
we have no such feature.

*Decided by us where the picture is silent.* Both panels are 280 points wide,
every row 44 points high, the five cells 56 points each; the gap between the
panels, the corner radius and the glass are those of every capture panel. A
toggle shows its glyph alone: accent colour when on, secondary when off, the
same glyph in both (the picture has no strike-through); its tooltip names it
and its state. The sliders button opens a menu with what has no cell: Record a
Window (with its key), Show Cursor, Dim Screen While Recording, Show Countdown,
a Microphone submenu and a Camera submenu (devices, and the camera's size), and
Recording Settings…. A secondary click on the Microphone or the Camera cell
opens its submenu at once. The size fields, the expand button and the crop
button are the All-In-One size panel's, moved into the grid: recording shows no
separate size panel. The shortcuts at the right of the rows are read from the
shortcut store and are empty when a shortcut was cleared. The panels sit in
the middle of the selection when it is at least 24 points larger than them on
every side; else below it, above it, right of it, left of it, in that order,
and always whole on the display. The panel shown *while* recording (stop,
pause, restart, discard, time) is not part of this and stays as it is.

**Decided by us.** The camera is round, mirrored, 120, 180 or 260 points, starts at the
bottom right, and shows from the countdown on. Keystrokes show shortcuts only
(⌘, ⌃ or ⌥ held) for 1.5 seconds; every key is an option for the settings tab.
A ring is 44 points, yellow, and shows for the button going down. Refused by
macOS, a part turns itself off and says so once.

A GIF is recorded as a movie first and made from it afterwards by our own
encoder: ImageIO's writer keeps every frame in memory (about 1.3 GB for 300
frames). It is 15 frames a second, 800 pixels wide, optimized, without sound.
Until it is made the movie stands in Capture History, so a crash loses
nothing; Cancel deletes both. The thumbnail shows a ring and only Cancel and
Close. ⌥Return and ⌥click on a window record a GIF. Longer than a minute, a
notice suggests a video. If it cannot be made, the video is kept.

The Recording tab (plan 5 Task 7): "Computer Audio Settings…" is replaced by
the switch Record computer audio and a Microphone popup (None, System Default,
each microphone by name), read only when the Video part is shown. "Do Not
Disturb" is left out: no public way to set it. Scale to 1x is for videos only,
a GIF has a width of its own. The FPS field takes 5 to 30. Options… are two
small sheets that apply at once, with Reset and Done. A permission is asked
for once in the whole app, wherever the part is turned on; refused in
Settings, a line under the switch says so. After capture has a Recording
column for the overlay, copy and save. A GIF is saved and copied when it is
made, never its movie. Overlay off: a GIF is made without a card, so it can
only be cancelled by deleting it from the history. A recording that nothing
else keeps (all off, only copied, or saving failed, and the history on Never)
gets its card all the same. Recordings are not asked a name.

Trimming (plan 5 Task 8): a window of our own with the movie, a strip of its
pictures with a handle at each end, play and mute, and Save As… and Done as in
the annotation editor. Not AVKit's trimming: it has its own Trim and Cancel
buttons and waits for them. Done puts the kept part in the recording's place
everywhere (card, history, clipboard, a later Save); Save As… writes it
elsewhere and leaves the recording whole. The pictures are encoded anew unless
the start is on a key frame (every 2 seconds): copied, the ones before the
start would still be in the file, and they may be what was cut out on purpose.
That takes about as long as the part plays for a whole Retina display at 60
pictures a second (9 seconds in 7 with a made-up movie that hardly moves; not
measured with a real one), less for anything smaller; the time at the top
counts up and Esc stops it. A recording in the history has to be
restored before it can be trimmed. A GIF is not trimmed, and one that could
not be made and stayed a video does not open the window by itself. A card
whose capture is open in either editor does not auto-close; its time starts
again when the window closes.

**Pending.** A recorded window lacks the clicks, the keys and the camera: its
stream takes the one window alone. Putting them in means recording the display
round the window, or drawing them into the frames ourselves. The camera is not
seen before the recording is chosen. No blur or cut-out behind the person.

## Screenshots

| Setting | Control and seen value | When |
|---|---|---|
| File format | popup, PNG | now |
| Retina: Scale Retina screenshots to 1x | checkbox, off | now |
| Color management: Convert to sRGB profile | checkbox, off | now |
| Frame: Add 1px border to all screenshots | checkbox, off | now |
| Background | popup of background presets, None; hold Shift to skip | later (background tool) |
| Self-Timer interval | popup, 5 Seconds | Plan 4 |
| Cursor: Show on screenshots | checkbox, off; fullscreen and self-timer only | done |
| Freeze screen when taking a screenshot | checkbox, off | Plan 4 |
| Crosshair mode | popup, Disabled | now |
| · Show magnifier | checkbox, needs the crosshair | Plan 4 |

## Annotate

| Setting | Control and seen value | When |
|---|---|---|
| Arrow tool: Inverse arrow direction | checkbox, off; Option inverts while drawing | Plan 2 |
| Pencil tool: Smooth drawing | checkbox, on | Plan 2 |
| Background tool: Remember if tool was opened | checkbox, off | Plan 7 |
| Shadow: Draw shadow on objects | checkbox, on | Plan 2 |
| Canvas: Automatically expand | checkbox, off | Plan 7 |
| Accessibility: Show color names | checkbox, off | Plan 2 |
| Window: Always on top | checkbox, off | Plan 2 |
| Window: Show Dock icon | checkbox, on | Plan 2 |

## Cloud

The reference shows a sign-in screen for its own cloud. The owner asked on
2026-12-27 for Google Drive to be finished and for a cloud of our own beside
it, "so user can choose drive or cloud". Ours:

- **One destination at a time**, chosen at the top of the Cloud tab: Google
  Drive or Not Boring Cloud. Upload everywhere (card, editor, ⌘U, the
  shortcut, After capture for screenshots and recordings) goes to the chosen
  one, and ends the same way: the link on the clipboard and "Link copied" on
  the card.
- **Google Drive**: the user's own Drive, scope `drive.file`, as in the design
  document 6.7. Connected: the account, "Anyone with the link can view", and
  Disconnect. The client ID and secret sit behind an "Advanced" disclosure.
- **Not Boring Cloud**: a small server of our own that anyone can host
  (`cloud/` in the repository: a Cloudflare Worker with R2 and D1). The tab
  takes its address and an access token; Connect checks them. A link opens a
  page of ours showing the picture or playing the video, with a download
  button. *Decided by us:* one token per server and no accounts yet; no
  password, expiry, comments, teams or library page yet (see Pending).
- **On the card** (from the vendor's clip of an upload): the card dims,
  "Uploading…" in the middle, a thin bar along the bottom with a round cancel
  button at its right end; then a check mark above "Link copied". *Ours:*
  "Link copied (private)" when Drive refused public sharing, and the reason
  in a few words when it failed.
- **Nothing connected**: Upload opens Settings on the Cloud tab and the card
  says so. Upload controls are always shown now; they no longer wait for a
  backend to exist.

**Pending**

- Hosting an instance of Not Boring Cloud for everyone, with accounts. The
  owner decides who runs it and who pays for it.
- A library page, tags, search, password and expiry for links, comments.
- Sorting, tagging and searching captures with a model (the owner's later
  plan). Each upload already has one record on the server to hang it on.
  On Google Drive it can be done too (checked against the Drive API pages on
  2026-12-27): a file takes up to 128 KB of `contentHints.indexableText` that
  `fullText contains` then searches, a `description` that is searched the same
  way, and up to 30 private `appProperties` of 124 bytes each (key and value)
  that `appProperties has {…}` finds; `drive.file` works with every files call.
  So: read the capture with on-device text recognition and a model, write the
  text and a summary into `indexableText` and `description`, the tags into
  `appProperties`, and search with `files.list`. Not stated on those pages:
  whether Drive reads the text in pictures by itself, and exactly which files
  `files.list` returns under `drive.file` (expected: the ones the app made).
  Meaning-based search ("the screenshot about X") needs an index of our own
  beside it, on the Mac or on our server.

## Advanced

| Setting | Control and seen value | When |
|---|---|---|
| File name: Edit | button opening a name template editor | Plan 4 |
| Ask for name after every capture | checkbox, off | Plan 4 |
| Add "@2x" suffix to Retina screenshots | checkbox, on | now |
| Copy to clipboard | popup, "File & Image (default)" | now |
| Pinned screenshots | three checkboxes: Rounded corners, Shadow, Border, all on | now |
| Keep history | slider: Never, 1 day, 3 days (seen), 1 week, 1 month | Plan 4 |
| All-In-One: Remember last selection | checkbox, on | Plan 4 |
| Text recognition: Language | popup, Automatically Detect Language | Plan 4 |
| · Keep line breaks | checkbox, off | Plan 4 |
| · Detect links | checkbox, on | Plan 4 |
| API: Allow applications to control the app | checkbox, off; a URL scheme | later |
| Dialogs: Reset All Warning Dialogs | button | now |

## About

The icon, the name, the version and build, a "Check for Updates" button and "Automatically check for updates" (both need a release channel and a Developer ID certificate), the licence line, and links: Acknowledgments (third-party notices), What's New (release notes), the repository, and Report an Issue. No licence manager, no device linking, no usage statistics.

## All-In-One

Source: one photo of the reference with All-In-One open (⇧⌘5). Everything here is Plan 4 unless marked.

**What is on screen**

- The whole screen is dimmed except the selection, which shows the live desktop at full brightness.
- The selection is already there when the mode opens: it is the last one used ("Remember last selection" in Advanced). It has no outline; it is marked by eight white handles: an L-shaped bracket at each corner and a short bar at the middle of each edge.
- The pointer stays the normal arrow. The selection can be moved by dragging inside it and resized by its handles before anything is captured. This differs from the plain Capture Area shortcut, which captures on mouse-up.
- Two floating panels sit side by side just below the selection, centred on it. Both are dark translucent rounded rectangles with a hairline border; ours use the system glass material like the other overlays.

**Left panel: modes.** Buttons with a symbol above a label, in this order, with thin separators where shown:

| Button | Does | Needs |
|---|---|---|
| Area | captures the selection; shown highlighted as the current mode | Plan 4 |
| Fullscreen | captures the screen | Plan 4 |
| Window | switches to window picking | Plan 4 |
| Scrolling | starts a scrolling capture of the selection | Plan 6 |
| Timer | self-timer capture | Plan 4 |
| *(separator)* | | |
| OCR | recognises text in the selection and copies it | Plan 4 |
| *(separator)* | | |
| Recording | starts recording the selection | Plan 5 |

A button appears once its feature works, the same rule as the menu and the settings tabs, so the panel ships in Plan 4 with five buttons and gains Recording and Scrolling later.

**Right panel: size.**

- Two number fields, width × height, showing the selection size in points (749 × 432 in the photo). Typing a value resizes the selection.
- A button after the fields. Its function is not visible; see our call below.
- A separator, then a crop-shaped button with a chevron: a popup. Its contents are not visible; see our call below.

**Decided by us where the photo is silent**

The owner asked for unknowns to be settled without further questions, or left pending. These are our calls, not observed behaviour; each can change if later reference material shows otherwise.

- **Taking the shot.** Clicking a mode button performs that mode on the current selection. Return performs the highlighted mode (Area unless changed). ⌘C copies the selection straight to the clipboard without a thumbnail (the reference's release notes mention a ⌘C shortcut here). Esc leaves without capturing.
- **Mode keys.** While the panels are up, a single key performs a mode: A Area, F Fullscreen, W Window, T Timer, O OCR, and later S Scrolling and R Recording. The release notes mention such shortcuts without naming the keys, so the letters are ours.
- **Button after the size fields.** Expands the selection to the whole screen under the pointer; pressing it again restores the previous selection.
- **Crop-shaped popup.** Aspect-ratio lock for the selection: Freeform (default), 1:1, 4:3, 5:4, 3:2, 16:9, 9:16. While a ratio is chosen, resizing keeps it.
- **Panel placement.** Below the selection, centred on it; above it when there is no room below; inside its bottom edge when there is no room either side. Always kept fully on screen.

**Pending, not built until reference material shows them**

- Saved sizes or custom presets in the popup.
- Freeze Screen in All-In-One (the release notes mention the pairing; freeze screen itself is Plan 4).
- Anything else the popup or a right-click on the panels may hold.

**What this changes for us**

- `SelectionModel` needs an adjustable state (move, resize by eight handles, set size by number) alongside the existing drag-and-release.
- The last selection is stored per display; Capture Previous Area already stores one and the two should share it.
- All-In-One is the hub for Timer, OCR, Scrolling and Recording, so it is built first in Plan 4 and the later plans add their button to it.

## Scrolling Capture

No screenshot of this mode was supplied. What the reference does comes from its feature list and release notes; everything about how it looks is our call.

**Observed (feature list and release notes)**

- Captures content longer than the screen by stitching while it scrolls, vertically and horizontally, in any app.
- An Auto-Scroll option scrolls for the user.
- A warning appears when the capture gets too long.
- The pointer never appears in the result.
- The "Add 1px border" setting applies to the result once, not to each piece.
- Shortcuts: "Scrolling Capture" (none) and "Start/Stop Capturing" (Return).
- Scrolling captures can be split across pages when printed, and can be started through the URL scheme.

**Decided by us**

- **Starting.** The menu item, the shortcut or the All-In-One "Scrolling" button (key S) opens the selection in its adjustable state with a small panel: Start Capture, an Auto-Scroll switch, Cancel, and one line of guidance. Start/Stop Capturing (Return) starts; Esc cancels.
- **While capturing.** The selection keeps its outline and the rest of the screen stays lightly dimmed. Every one of our windows lets clicks and scrolling through to the app beneath, except the panel. The panel shows Done, Cancel, the length so far in pixels, and a hint that changes: scroll slowly; scroll back a little when the track is lost; the longest length was reached. A live preview of the stitched image sits beside the selection.
- **Keys while capturing.** The app beneath has the keyboard, so Return (Start/Stop Capturing) and Esc are held as system-wide keys for the length of the capture only and released on every way out.
- **On screen while capturing (settled while building it, 2026-12-24).** The outline is an accent line 2 pt wide drawn by the dim window itself, 1 pt outside the area, so it is never part of a frame. The live preview is 160 pt wide (120 pt high when sideways) and appears only once there is more than the area itself; it goes to the right, else the left, else inside at the top trailing corner (sideways: below, above, under the panel, inside at the top) and never changes sides while it grows. Corners are the app-wide floating radius. The panel keeps one width, that of its longest line.
- **Hints.** "Lost track" and "can't line this part up" show only after they lasted 0.3 s; a single frame that could not be placed is not worth a message. The stuck line is "Can't line this part up. Pause any video, or press Done."
- **Keys, in detail.** They are held from the moment the selection overlay is gone (Esc also works while the capture is starting) until Done or Cancel, not until the picture is made. A Return still held down from starting does not finish. When another key was set for Start/Stop, Return does nothing. The Control copy shortcuts are left alone: pressing one during a capture is ignored, which is better than letting it reach the system's own shortcut. Keys are looked up in the current keyboard layout.
- **Starting area.** Always the default centred area, not the last one; Space does not pick a window here.
- **Direction.** The first movement decides the axis (vertical or horizontal) and the direction of growth. Scrolling back is harmless: nothing is added, and growth resumes when new content appears. A movement on the other axis is not stitched.
- **Fixed parts.** A header, footer or scroll bar that stays put while the content moves appears once in the result.
- **When the match is uncertain** (a blank or repeating area, a jump with no overlap, a playing video) the frame is skipped, never guessed, and the hint says what to do. What is already stitched is kept.
- **Finishing.** Done (or Return) hands one image to the same steps as an area capture: border and colour profile once, then After capture, the thumbnail, history and the sound. Done before any scrolling gives a plain capture of the area. Cancel keeps nothing.
- **If the capture is interrupted** (display unplugged, sleep, the stream stops) what is stitched so far is finished and kept, with one notice saying why.
- **Longest capture.** 16,384 pixels along the scrolling direction, the same limit as the editor's canvas, so a capture is never cropped later. At the limit the capture stops growing and says so; Done keeps it. Memory in use is bounded by that length times the selection's width.
- **Auto-Scroll.** Off by default, remembered. It sends scroll events for the user, which macOS allows only with the Accessibility permission; that is asked for when the switch is first turned on, with one sentence of our own, and refusing leaves manual scrolling working. It scrolls only while the pointer is over the selection, waits for each step to be stitched before the next, and turns itself off at the end of the content; the capture then waits for Done.
- **Auto-Scroll, in detail (settled while building it, 2026-12-25).** The first step waits for the first picture plus 0.3 s. A step is a quarter of the area, at most 120 pt; the next one goes out when the stitcher answered, never sooner than 0.06 s, and 0.35 s without a picture counts as "nothing moved". Three such steps over at least a second are the end; when nothing ever grew it first tries sideways once. At the first picture that cannot be placed it turns round in half the step, goes back at most one area, then on; the longer step returns only after eight good ones. At the shortest step (16 pt) with nothing gained since the last turn it gives up and the user scrolls. A stuck hint and the full length stop it too. The pointer over any window of ours that takes a scroll (the panel, a pin, a thumbnail) counts as outside. When macOS asks, the choice of the area closes so the question can be seen; the user starts again. The switch is checked at every start: a permission that was taken away turns it off with a notice. Held keys are not passed on with the steps.
- **Recording.** A scrolling capture and a recording do not run together: starting one while the other runs is refused.
- **How it runs (Task 3).** The whole scrolling capture runs as one capture of the coordinator, so other captures are ignored until it is over. It cannot start: the usual permission guide or alert, not a notice. Done before the first picture waits up to a second for it, else "Nothing was captured." Stopping the capture in the system's own menu is Done. The picture that waits when Done is pressed is still placed. Quitting drops a scrolling capture. The result has no place on the screen (a pin opens in the middle). Colours are asked for in Display P3 on a wide display, else sRGB, and the result is tagged with that.
- **Long captures elsewhere (settled while building it, 2026-12-25).** A card, and a tile of the history, shows a very long capture from its start at 96 points across (never above its real size), but only when showing all of it would leave its short side under 20 points: ordinary tall and wide captures stay whole. The editor opens on the start, as wide as the window (as high, for a wide one) and at most 100%, when all of it would be under a quarter of 100% and this at least doubles it; ⌘0 still shows all of it. A pin is made smaller only when it is larger than the whole display, then fits the visible part. 16,384 pixels pass through every consumer (PNG, JPEG, HEIC, the card, the history, the editor and its export, a pin), so the limit stays.
- **In the app (2026-12-25).** The menu item comes after All-In-One; the shortcuts are a group of their own between Screen Recording and OCR. A scrolling capture during a recording, and Record Screen during a scrolling capture, only beep; from All-In-One the overlay closes with the beep. Another Scrolling Capture during one is ignored. From All-In-One the selection is remembered, and with Control the result is copied only. Trouble is told in a notice titled "Scrolling Capture".

**Pending**

- Captures longer than 16,384 pixels: the editor's canvas and the stage would have to draw in tiles first.
- Splitting a long capture across printed pages.
- Starting through the URL scheme (with the URL scheme itself).
- Scrolling inside a window chosen by clicking it, without drawing an area.

## Annotate window

Source: eight screenshots of the reference's editor, each with a different tool chosen. Plan 7a builds the bars, the tools, their options, crop mode and Spotlight; Plan 7b builds the Background panel, Add screenshot, canvas expansion, rotate, flip and image size. The glyph positions and the controls each tool shows are the reference's; the drawing of every glyph, the gradients and all wording are ours.

**Window**

- One unified title bar and toolbar, light grey in the light appearance. Traffic lights at the left.
- The canvas is plain white (light appearance) with the image centred at its zoom level and a thin drop shadow around it. A small capture stays small at 100% in a window that keeps a comfortable minimum size; the window does not shrink to the image.
- A bottom bar the full width of the window, the same grey as the toolbar.

**Toolbar, left to right**

1. Three separate glass buttons: Crop, Add screenshot (a picture with a plus badge), Background (a picture in a frame). Background is a toggle for a side panel, not a tool: it stays lit while another tool is chosen.
2. The tool strip: one pill-shaped container holding twelve tools separated by hairline dividers. The chosen tool is a blue capsule with a white glyph. Order:

| # | Tool | Glyph | Key |
|---|---|---|---|
| 1 | Move | solid pointer arrow | V |
| 2 | Rectangle | square outline, heavy stroke | R |
| 3 | Filled Rectangle | solid rounded square | F |
| 4 | Ellipse | circle outline, heavy stroke | E |
| 5 | Line | diagonal stroke | L |
| 6 | Arrow | diagonal arrow pointing down-left | A |
| 7 | Text | capital A | T |
| 8 | Redaction | small checker pattern | P |
| 9 | Spotlight | a rectangle inside a shaded rectangle | H |
| 10 | Counter | solid disc with the digit 1 | C |
| 11 | Draw | pencil | D |
| 12 | Highlighter | a marker smear behind a capital A | M |

3. The options of the chosen tool, each its own pill to the right of the strip (table below).
4. At the right edge: "Save as…" (plain pill) and "Done" (blue pill).

**Options per tool**

| Tool | Seen in the reference |
|---|---|
| Text | colour (dot + chevron), size popup reading "13 pt", style popup (an italic serif A + chevron) |
| Arrow | colour, stroke width popup (a thick diagonal stroke + chevron), arrow style popup (an arrow + chevron) |
| Draw | colour, stroke width popup, a padlock button |
| Counter | colour, size popup (thick stroke + chevron), numbering popup reading "123.." |
| Spotlight | shape popup (a rounded rectangle + chevron), a strength slider with one tick under it marking the default |

**What the tools draw**

- Line and arrow: thick strokes with round ends. The arrow's shaft tapers from thin at the tail to wide at a large solid triangular head.
- Counter: a solid disc in the tool colour with a bold white number; each click places the next number.
- Spotlight: everything outside the chosen shape is dimmed; inside stays at full brightness. The shape seen is a rounded rectangle.
- A selected object has a blue outline and four round blue handles with a white rim at its corners.

**Bottom bar**

- Left: zoom popup reading "100%".
- Centre: a "Drag Me" pill with three short grip lines on each side; dragging it drags the finished image out.
- Right: four glass buttons: Share, Pin, Copy, Upload. Upload stays hidden while there is no cloud.

**Crop mode** (the Crop button lit)

- The toolbar is replaced by: aspect popup reading "Freeform"; a width field and a height field with a swap button (↔) between them; a colour popup (black dot + chevron); a divider; Rotate and Flip buttons; a divider; the label "Image size:" and a popup reading the size in pixels ("890 × 572 px"); at the right "Cancel" and a blue "Crop".
- The canvas turns near-black. Only the original image is shown, without the background, under a white crop frame with a rule-of-thirds grid, an L-shaped bracket at each corner and a short bar at the middle of each edge.
- The bottom bar becomes: zoom popup; a "Snap to edges" checkbox (on) with the hint "Hold Command ⌘ to disable snapping."; at the right "Revert to Original".

**Background panel** (the Background button lit): a side panel on the left of the canvas, about a quarter of the window, scrolling when short. Top to bottom:

| Section | Contents |
|---|---|
| Presets | a popup reading "Presets…" and a plus button beside it |
| None | one full-width button that removes the background |
| Gradients | header with a "Show less" toggle; a five-column grid of rounded-square swatches, twenty in all; the chosen one has a blue ring |
| Wallpapers | the current desktop picture as a swatch, then a dashed tile with a plus to add an image |
| Blurred | three swatches made from the capture itself, from lighter to darker |
| Plain color | two rows of nine dots. Row one: black, white, red, orange, yellow, green, blue, purple, transparent (checker). Row two: dark grey, light grey, lighter tints of the same six hues, then a colour picker (rainbow dot) |
| Padding | full-width slider |
| Inset | half-width slider, with an "Auto-balance" checkbox beside it |
| Shadow, Corners | two half-width sliders side by side |
| Alignment | a three-by-three grid of position buttons; centre is chosen |
| Ratio | popup reading "Auto" |

With a background on, the capture sits on it with padding, rounded corners and a soft shadow, and the canvas shows the whole composition.

**Decided by us where the screenshots are silent**

- **Options for the tools not pictured.** Rectangle, Ellipse and Line: colour and stroke width. Filled Rectangle: colour. Highlighter: colour and stroke width. Redaction: style popup (Pixelate, Blur, Black out) and a strength slider that only ever makes the redaction stronger than the default. Move: none.
- **Text style popup.** Plain, with outline, on a filled label. Bold and italic are left out: the core bundles one text face.
- **Arrow style popup.** Tapered (default), straight, double-headed. Curved is left out: it needs a control handle the reference does not show.
- **Numbering popup.** 1 2 3, A B C, a b c, I II III; plus "Restart at 1".
- **Spotlight shape popup.** Rounded rectangle (default), rectangle, ellipse.
- **Crop fields.** In Freeform they are empty and typing a width and height sets the crop size in pixels; with "Custom ratio" chosen in the popup they hold the ratio. The swap button exchanges them. Popup entries: Freeform, Original, 1:1, 4:3, 3:2, 16:9, 9:16, Custom ratio.
- **Crop colour popup.** The fill for canvas added when the crop frame is dragged beyond the image (this is how the canvas is expanded by hand).
- **Rotate and Flip.** Rotate turns the image a quarter turn anticlockwise; Flip mirrors it left to right; Option-click flips top to bottom.
- **Image size popup.** Scale presets (100%, 75%, 50%, 25%) and "Custom…" with width and height fields that keep the ratio.
- **Inset.** Adds a margin inside the capture's card, filled with the capture's own edge colour. **Auto-balance** evens the margins around the content so it sits centred.
- **Ratio popup.** Auto (the composition follows the capture), 1:1, 4:3, 3:2, 16:9, 9:16.
- **Presets.** The plus button saves the current background settings under a name; the popup applies or deletes saved ones.
- **Gradients.** Twenty of our own, drawn by the Rust core so every platform matches.

**Pending**

- The padlock in the Draw options: its function is not visible.
- Whether tool options hide while the Background panel is open (one screenshot shows Ellipse chosen with no options).

**Iconography and type (owner's direction)**

- Icons are minimal and bold: outline shapes with a heavy even stroke and rounded joins, solid only where the reference's glyph is solid. One table in the app maps each role to its glyph; nothing else names a symbol directly.
- Toolbar text is one point larger than the system's small control size. Sizes live in one typography table.

**Quick Access cards (owner's direction)**

- Every card is the same size whatever the capture's size or shape. The capture is fitted inside whole, never stretched and never enlarged past its real size; the rest of the card is a soft blurred copy of the capture.
- A capture taken with Control held goes to the clipboard only: no card, no file. This holds whether Control is part of the chord (⌃⇧⌘4, as on macOS) or pressed during the selection.

## Notices (asked for on 2026-12-29)

**Decided by us**

- One notice at a time, near the top of the screen: `Notice.success` (green tick, 2.5 s, 5 s with a button), `.failure` (red sign, 8 s) and `.refused` (grey sign, 2.5 s, with the beep).
- It is shown only for what nothing else on screen tells. A capture with a card, a pin or an open editor gets none; Save and Close on auto-close is quiet, as it was set up beforehand.
- Failures that had an alert (a capture that could not be saved, opened or moved) keep it: a lost capture should not fade away.
- No setting turns notices off. **Pending** until someone asks.
