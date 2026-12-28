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
| Wallpaper | Cover: desktop wallpaper (keep across spaces), custom picture, plain colour. Window screenshots: two picture choices, With wallpaper and Transparent; padding slider Min/Default/Max; capture shadow | Add Option-to-drop-shadow and its help text |
| Shortcuts | Grouped list with emoji headings (General, Screenshots, …), a recorder per row; buttons Use System Default Shortcuts, Restore Defaults | Matches the groups seen |
| Quick Access | Position; move to active screen; size slider (5 stops); auto-close, action, interval; close after dragging; close after uploading; Save button behaviour | Matches |
| Recording › General | Controls; time in menu bar; 1x; Do Not Disturb; show cursor; highlight clicks + Options; show keystrokes + Options; remember selection; dim screen; countdown | Add Do Not Disturb |
| Screenshots | Format; 1x; sRGB; 1 px border; **Background preset**; self-timer interval; cursor; freeze screen; crosshair mode; magnifier | Add Background preset |
| Annotate | Inverse arrow; smooth drawing; remember background tool; object shadows; auto-expand canvas; colour names; always on top; Dock icon | Matches |
| Cloud | Signed out: illustration, title, text, Create an Account and Sign In, Learn more | Different by design: Drive or self-hosted |
| Advanced | File name (edit, ask each time, @2x); copy to clipboard; pinned (corners, shadow, border); keep history; All-In-One remember; OCR (language, line breaks, links); API switch; reset warning dialogs | Add API switch (with the API) |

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
eyedropper) behind the rainbow button of the colour popover. Still to compare
side by side: spacing, glyph
weight, the option popovers and the Background panel (not yet seen).

## Capture history (Seen)

A translucent strip with rounded corners across the top of the screen, about
300 high, over everything. Centred filter chips (All, Screenshots, Videos,
GIFs), the chosen one filled; a "…" menu at the right. One row of cards,
newest first, scrolling sideways. Each card: thumbnail, the source app's icon
overlapping its lower right corner, age below ("11 seconds ago"). The selected
card has an accent border and a "↩ Restore" button in place of the age.

Ours is now such a strip (phase 4). It takes the keyboard without activating
the app, and goes away on Esc or a click outside. How the reference's strip enters
and leaves is clip M10; ours fades in.

## Quick Access card (Seen at rest)

Bottom left, about 210 × 150: the capture alone on a rounded card with a fine
border and shadow. No buttons until the pointer is over it. Hover state: not
seen.

## Pinned screenshot (Seen)

The image at its own size. On hover a small light handle with grips and a file
glyph appears at the bottom centre, for dragging the file out. Matches ours.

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

Menu order in the reference's last picture, to compare with our status menu:
All-In-One, Capture Area, Capture Fullscreen, Capture Window, Scrolling
Capture, Self-Timer, Capture Text.

## Still to see

Menu bar menu, area and window selection overlays, All-In-One panel,
self-timer countdown, scrolling capture panel, OCR result notice, card hover
and menu, pin menu, recording chooser and controls, video editor, all sheets
and drop-downs. See [animation-spec.md](animation-spec.md) for what to record.

## Video style

A Style button in the Trim window's bottom bar opens a popover. What it sets is
shown on the player at once and written only by Done or Save As; the plain
style writes the recording as it was, without re-encoding it for looks.

- Background (none or one of five), shape (original, 16:9, 1:1, 9:16),
  spacing, rounded corners, shadow.
- Zoom on clicks, with how far; motion blur, with how strong; click rings.

Clicks come from a `<movie>.clicks.json` file written beside the recording
while it was made, so zoom and rings are there for new recordings only.
