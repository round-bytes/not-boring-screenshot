# UI reference

What the reference 4.8.11 shows, in dark appearance, and what ours must do about
it. Sizes are in points. Only screens marked **Seen** were observed.

## Settings window (Seen)

670 wide; the height follows the tab. A toolbar of ten tabs, icon above label,
the chosen one on a raised rounded plate in the accent colour: General,
Wallpaper, Shortcuts, Quick Access, Recording, Screenshots, Annotate, Cloud,
Advanced, About. Inside, labels are right-aligned in a left column with a colon,
controls left-aligned in a right column, short grey help text under a control,
hairlines between groups.

| Tab | Rows, top to bottom | Ours |
| --- | --- | --- |
| General | Start at login; Play sounds, shutter sound; menu bar icon; export location; hide desktop icons; after-capture table with Screenshot and Recording columns (Quick Access, copy, save, upload, annotate, pin, video editor) | Matches |
| Wallpaper | Cover: desktop wallpaper (keep across spaces), custom picture, plain colour. Window screenshots: two picture choices, With wallpaper and Transparent; padding slider Min/Default/Max; capture shadow | Matches |
| Shortcuts | Grouped list with emoji headings (General, Screenshots, …), a recorder per row; buttons Use System Default Shortcuts, Restore Defaults | Matches; the x that clears a shortcut shows under the pointer |
| Quick Access | Position; move to active screen; size slider (5 stops); auto-close, action, interval; close after dragging; close after uploading; Save button behaviour | Matches |
| Recording › General | Controls; time in menu bar; 1x; Do Not Disturb; show cursor; highlight clicks + Options; show keystrokes + Options; remember selection; dim screen; countdown | Matches; ours adds Edit the pointer after recording |
| Screenshots | Format; 1x; sRGB; 1 px border; **Background preset**; self-timer interval; cursor; freeze screen; crosshair mode; magnifier | Matches |
| Annotate | Inverse arrow; smooth drawing; remember background tool; object shadows; auto-expand canvas; colour names; always on top; Dock icon | Matches |
| Cloud | Signed out: illustration, title, text, Create an Account and Sign In, Learn more | Different by design: Sign in with Google |
| Advanced | File name (edit, ask each time, @2x); copy to clipboard; pinned (corners, shadow, border); keep history; All-In-One remember; OCR (language, line breaks, links); API switch; reset warning dialogs | Matches, without the reset: ours has no warnings to bring back |

**Measured and compared, 2026-12-29** (points):

- **Labels** end at 264 (General), 274 (Quick Access), 248 (Screenshots), 237
  (Annotate), 242 (Advanced and Recording › General), 244 (Video), 227 (GIF);
  controls begin 19 after. Rows are 33 apart, help text is 11 and grey, and a
  line from edge to edge parts the groups.
- **After-capture table:** 340 wide, square corners, columns Screenshot,
  Recording, Action, a dash where there is nothing to choose.
- **Shortcuts:** a bordered list 570 high. A group's heading is 52 high and
  stays on top while its rows go by; rows are 39 high in two shades; a recorder
  is a plate of 154 × 27, bright with a shortcut, dim without.
- **Recording:** General, Video and GIF on the upper edge of one box.
- **Click options:** size (3 stops), one of nine colours, outline or filled,
  animation, and a box to click for a try.
- **Keystroke options:** size (7 stops), six positions, dark or light, blur, all
  keys or only command keys, and Preview, which shows them on the real screen.
- **Computer Audio Settings:** record it or not, separate tracks or one.
- **File name:** a field with chips, a preview, thirteen elements to drag or
  click in, Remove illegal characters, Use UTC time zone. Ours has a
  fourteenth, the kind of capture.
- **Padding slider:** seven stops, the default on the third.

Different on purpose: no advert on Screenshots; the microphone is chosen in the record bar only; the video camera
glyph is ours, since the system reserves its own; defaults stay ours. Not
compared: About, and what the pop-ups on the Video page list.

## Annotation editor (Seen)

About 990 × 745, a top bar, the canvas, a bottom bar.

- **Top, left:** window buttons; three separate pills: Crop, Add Screenshot,
  Background.
- **Top, middle:** one capsule holding the twelve tools with hairlines between
  them: select, rectangle, filled rectangle, ellipse, line, arrow, text,
  redact, spotlight, counter, pencil, highlighter. The chosen tool is an
  accent capsule.
- **Top, right:** colour pill, style pill (each with a chevron), a filled
  accent **Save as…** button.
- **Bottom:** zoom percentage (left); **Drag Me** pill with grips (centre);
  Share, Pin, Copy, Upload as round pills (right).

Ours follows this layout. Phase 3 added a colour picker (preset and My Colors
columns, saturation square, hue and opacity bars, hex and RGB fields, an
eyedropper) behind the rainbow button of the colour popover.

Compared side by side with 4.8.11 on 2026-12-29, tool by tool:

- **Options:** colour and width for rectangle, ellipse, line; colour for the
  filled rectangle; also a style for the arrow, a numbering for the counter, a
  lock for pencil and highlighter; colour, size, style for text; style and
  strength for redact and spotlight.
- **Widths** (points): 1, 3, 7 (default), 10, 15, 25. The highlighter is twice
  as wide, multiplied at 0.3, its flat ends rounded by a quarter of its width.
- **Counter:** a disc 1.4 times its label's size, no ring. Labels of 11, 14,
  20, 24, 31, 45, one for each width.
- **Arrows,** for a width of w: Standard, head 2.8w + 12 across and as long,
  shaft w + 5 at the head and 0.3w + 2 at the tail, all corners round; Fancy,
  head 2.75w + 18 across, sharp; Curved and Double, a line of 0.7w + 1 with
  open heads whose barbs go w + 4 back and out.
- **Text sizes:** 10, 13, 16, 20, 24, 30 (default), 36, 48, 72, 96, 144, 216, 288.
- **Any drawing tool** picks up a drawing it starts on, and the pills become
  that drawing's.

**Done** stands beside Save as… in both, in the reference when a picture is
opened from its card. Different on purpose: Redaction and Spotlight pick up
only their own kind; Black Out shows no strength. Still to compare: the
drawing colours' presets and the light look.

**Bars** (points, dark): 52 high. Pills 26 high, flat, white at 0.2, 6 apart,
36 wide with one glyph and 40 with a glyph and an arrow. Tools in a strip 24
high, white at 0.1, 36 each. Words 13 medium. Drag Me 31 high with a faint
outline and three short level lines at each end.

**Background panel** (measured 2026-12-29): 250 wide, beside the canvas.

- **Top to bottom:** Presets and a plus; None; Gradients in rows of five, Show
  less keeps two rows; Wallpapers; Blurred; Plain color, two rows of nine; a
  line; Padding; Inset with Auto-balance; Shadow with Corners; Alignment with
  Ratio.
- **Opening it changes nothing:** None stays ringed until a choice is made.
- **Ranges:** padding 0 to 300, inset 0 to 100, corners 0 to 120.
- **First values:** padding 80, shadow 28%, corners 16, no inset.
- **Alignment:** a side the picture is aligned to has no padding and its
  corners there are square.
- **Shadow:** two layers, one wide and low, one close.

Different: the gradients are our own artwork; a slider moved with no
background gives clear space and rings the clear dot, where the reference
keeps None ringed; the crop backdrop stays near black, where the reference
takes the picture's edge colour; the window does not grow for the panel.

## Capture history (Measured from stills)

A translucent strip across the top of the screen, over everything: 240 high, 40
from the screen's sides, 7 under the menu bar, corners 20. Points throughout.

- Chips (All, Screenshots, Videos, GIFs) 22 high and 15 apart, centred, their
  middle 26 from the top; the chosen one in the accent colour with white text.
- "…" at the right: three dots, 4 wide and 7 apart. Its menu: Keep History
  (Never, 1 day, 3 days, 1 week, 1 month, the current one ticked), then Clear
  History…
- Pictures 185 × 130, corners 12, one every 255, newest first, scrolling
  sideways. A capture fills its picture from its middle. A recording has a
  dark band 25 high at the foot with a camera and its length.
- The age is under each. The chosen one has an accent ring, 4 thick and 1 away,
  and "↩ Restore" (84 × 25, filled) in place of the age.
- Right-click: Open Annotation Tool… ⌘E, Pin to the Screen, Quick Look (Space);
  Copy ⌘C, Restore ↩; Delete ⌫. A recording has no first two.

Ours matches. On purpose: the icon of the app a capture was taken in stays on
its corner; Save and Show in Finder stay in the right-click menu; Never asks
before it clears; our Quick Look is our own large view under the strip.
Not compared: how the strip enters and leaves (ours fades in), and light mode.

## Area capture (Measured)

The screen is not dimmed. The area being dragged out gets a light grey veil and
a thin white line; the position, then the size, is beside the pointer. Cards
step aside while an area is chosen. Matches ours.

## All-In-One (Measured from stills)

The screen dims by half around the area. White handles with round ends sit on
its edges. Two panels, 54 high with 14 pt corners, stand 37 below it and 12
apart: the modes (456 wide, white glyphs over dimmer names, lines around OCR,
no mode lit) and the size (two dark fields, a small outlined square that fills
the screen, then the shape button, dimmer). The shape menu has Freeform, a
line, then 1 : 1 (Square), 5 : 4 (10 : 8), 4 : 3, 7 : 5, 3 : 2 (6 : 4),
16 : 10 and more below. Matches ours. Ours lights a mode only once Tab is used.

Not checked: how the panels come and go, their colour over a light screen,
what the shape menu has after 16 : 10.

## Screen recording (Measured from stills)

The bar is two panels, 255 × 82, 10 apart: a grid (options, size, shape; then
microphone, computer audio, camera, clicks, keystrokes) over Record GIF and
Record Video. While recording, the controls are one row 46 high: a red stop
ring with the time, pause, restart, delete, and a darker end to drag it by.
Beside an area with no room below or above they stand 31 to its right.
Matches ours.

Not checked: the options, microphone, computer audio and clicks glyphs, which
still differ; how the panels come and go; the countdown; the gap when the
controls are below the area.

## Quick Access card (Measured)

210 × 150, 40 from the left and 100 from the foot of the screen (Dock hidden),
10 between cards. The capture fills the card, centred, with a fine border and a
wide soft shadow. Under the pointer the picture blurs to a middle grey and the
buttons show. The newest of several cards has an accent outline that goes by
itself. Copy turns into a check mark, then the card leaves. A recording has a
footer with its length and file size. Matches ours; the sizes and paces are in
the [design guide](../design-guide.md).

Not checked: how far cards are from a Dock that shows. Not ours: the tip card
that explains hiding cards with a swipe.

## Pinned screenshot (Measured from stills)

The image at its own size, corners 18. One that is not an area capture opens
centred across the screen, a little above its middle.

- On hover: close and lock, 22 round and 10 from the corners; the size, 49 × 18,
  between them; a drag handle, 52 × 22 with corners 6, 10 from the foot. A pin
  too small for two buttons has only Close, 5 from its corner.
- Scrolling resizes about the centre: up makes it 1.2 times smaller a step,
  down larger. ⌘0 is 100%.
- 2, 5 and 0 set the opacity to 20%, 50% and 100%. Only the picture fades.
- ⌘L locks. A locked pin shows Close and a closed padlock on hover.
- Right-click: Close ⌘W, Close All (with several pins); Open Annotation Tool… ⌘E,
  Copy to Clipboard ⌘C, Upload to Cloud ⌘U, Extract text, Save As… ⌘S; Lock ⌘L;
  Zoom 50%, 100%, 200%; Opacity 20%, 50%, 100%; Shadow, Rounded Corners and
  Border, for this pin alone.

Ours matches. On purpose: the size is white on dark, as the reference's cannot
be read over a light picture; ⌘+ and ⌘− resize too; a pin stays under the menu
bar and between 10% and 400%. Upload shows once a cloud is set up.
Not compared: scrolling with a trackpad, which is gradual in ours.

## Welcome guide (Seen)

One window, 500 × 530 pt, close and minimise over the content, zoom off, no
visible title, no step dots, no Back. A large centred picture, a bold 26 pt
title, a grey 15 pt sentence or two, a divider, then 33 pt pill buttons
(primary in the accent colour), centred with 20 pt between two.

| Screen | Content | Buttons |
|---|---|---|
| Welcome | App icon | Primary |
| Set as default screenshot tool? (shortcuts not yet its own) | A ⌘ key; asks for the shortcuts and launching at login at once | No thanks, Yes |
| Turn off the system shortcuts (after Yes) | Four numbered steps with icons: System Settings (a link), Keyboard, Screenshots, turn all off | Do it later, Done |
| Launch at login (shortcuts already its own) | App icon | No, Yes |
| Hide desktop icons | Before and after picture, a large switch | Next |
| Cloud | Cloud picture, a "Learn more" link, sign in or create an account | Do it later |
| Tweak your workflow | Gear | Got it |
| Share usage statistics | Chart | No, Yes |
| Ready | Small check above the title, picture of the menu bar with the menu open | Primary |

No permission screen appeared on the reference Mac, which had it already;
whether a fresh install shows one is not known. Ours keeps one, in the same
shell, because capture does not work without it. Ours takes ⇧⌘3/4/5 only
once macOS has let go of them, and keeps watching for that after "do it
later". Ours leaves out the statistics question.

**Menus, compared 2026-12-29** (points). The menu bar menu: a row with a glyph
is 30 high, one without 24; glyphs are about 16 across, centred in a square of
24. Grey headings (Zoom, Opacity, Keep History) are as large as the items. Open
from Clipboard, ⌘V, is between Open… and Pin to the Screen… only while a picture
is copied. A divider follows Capture History…. Ours
adds Overlays and Welcome Guide, and has no Check for Updates yet. The shape
menu is compared down to 3 : 2; the picture of the reference ends there.

Menu order in the reference's last picture:
All-In-One, Capture Area, Capture Fullscreen, Capture Window, Scrolling
Capture, Self-Timer, Capture Text.

**Countdown, compared 2026-12-29** (points). The screen is dimmed by half, the
area is clear and has no line round it. A red pill, 111 × 64, is in the middle
of the top of the screen, 58 below its edge: a faint clock, 26 across, and the
seconds in 34 regular. Ours uses the same pill before a recording.

**Scrolling capture, compared 2026-12-29** (points). Every button is a solid
pill by itself, 32 high, 19 below the area, its words 13 medium.

- Choosing: the usual dimming and handles, and a light Start Capture under the
  middle of the area. No size fields and no Cancel; Esc leaves.
- Capturing: the same dimming, a dark Cancel with a grey cross and a light
  Done, 20 apart. No line round the area.
- The picture so far: 10 to the right of the area, at most 300 wide, corners
  of 6. Its foot is level with the area's; it grows up to the top of the screen
  and then gets narrower.
- Ours adds Auto-Scroll beside Start Capture, and a line of words under the
  buttons, only when something needs saying (lost track, nothing more to
  scroll).
- A round "?", 20 across, opens a guide of four pages. It also comes by itself
  before the first scrolling capture.

**Magnifier and crosshair, compared 2026-12-29** (points), with the picture on the
reference's own website: the installed 4.8.11 did not draw the mode, not even
after a restart. Look again in a newer version.

- A rounded square of 133, corners of 9, a dark see-through edge of 2. It shows
  19 points of the screen 7 times as large, 20 right of and below the pointer.
- One bar across and one down, 7 wide, black at 41%, leave the pointer's own
  point clear. The numbers stay beside the pointer.
- Crosshair lines: 1 wide, black at 40%, with a faint white line on each side.
- Whether the magnifier stays during the drag in the reference is not known;
  ours does.

**Keystrokes, compared 2026-12-29** (points), with the preview at the middle
size: a dark blurred plate of 162 × 71, corners of about 18, white rounded
medium letters of 45. Seven sizes, 18 to 72. On a screen 956 high it is 86 above
the bottom; ours keeps 9% of the area's height, also from the sides, which was
not measured. The preview stays until the options close.

**Closing the editor, compared 2026-12-29.** With changes that no picture holds
yet, a sheet in the middle asks: Save, Don’t Save, Cancel. Save writes the file
as ⌘S does; Don’t Save drops the changes; nothing changed, nothing asked. Copy,
Pin, Done and a drag write the picture too, so nothing is asked after them.

**Recording editor, seen 2026-12-29** (4.8.11, a window of 750 × 728): the
movie, a trim strip in yellow with Trim and Cancel, then two boxes. Left:
quality on a slider, dimensions from a list or typed. Right: sound unchanged,
mono, off, or 0 to 200% loud. Below: Cancel, the estimated file size, Convert.
Ours has the strip in the window and the rest behind Style.

- Width and height are linked in both: typing one sets the other at once, the
  list says Custom, and the recording's own size is the most there is. Ours
  rounds to even sides, which H.264 needs.
- Volume goes to 200% in both. Ours comes to rest at 100%.
- The estimated size follows every change. Ours is worked out from how large the
  recording itself is: three screen recordings came out within about a fifth of
  it at medium and full size; at low and smaller sizes a busy one can come out at
  less than half of what it says. It stands
  after the length in the title bar, and beside Reset.

**GIF frame rate:** 5 to 60 in the settings of both. A GIF cannot hold more than
50 pictures a second, so ours writes 50 at most.

## Still to see

OCR result notice,
how the history strip opens and closes, and the light look.
See [animation-spec.md](animation-spec.md) for what to record.

## Video style

Under the movie, from the top:

- Play and the strip. What is kept has a yellow frame with a handle at each end.
- Two groups side by side, 176 high. Left: Video quality, a slider with seven
  stops from Lowest to Highest (the recording as it is, and where it starts);
  Dimensions, a list with the size in pixels; Width and Height, where one follows
  the other. Right: Audio, one of Don't change, Convert to mono, Mute and Change
  volume, with a slider from 0 to 200% for the last.
- Cancel, the estimated file size, and on the right Style, Save As… and Done.
  While the movie is written the size makes way for the progress, and Cancel
  stops it.

A Style button in that last row opens a popover. What it sets is
shown on the player at once and written only by Done or Save As; the plain
style writes the recording as it was, without re-encoding it for looks.

- Background (none or one of five), shape (original, 16:9, 1:1, 9:16),
  spacing, rounded corners, shadow.
- Zoom on clicks, with how far; motion blur, with how strong; click rings.
- Add Zoom puts one where the recording stands. While there are any, a lane 18
  high lies 6 under the strip: a click on an empty place adds one, a drag moves
  it or its ends, a click opens it (its amount, and the pointer or one spot to
  zoom in on), Delete removes it. One is at least 1 s long, 3 s when added.

Clicks come from a `<movie>.clicks.json` file written beside the recording
while it was made, so zoom on clicks and rings are there for new
recordings only. A zoom placed by hand works on any recording. The file also
holds what the pointer looked like, and when.
