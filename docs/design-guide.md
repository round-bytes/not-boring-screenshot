# Design guide

How Openshot looks and moves. Every value here is the one the app
uses today; the file that holds it is named in each section. Change the value
in that file first, then here. Sizes are in points.

The Windows and Linux apps use the same values with their own system's font and
symbols, or Inter on Linux. Apple's own may only be used on its systems. In the full
apps they are in `apps/desktop/linux/src/style.css`, in
`apps/desktop/windows/src/ui/style.rs` and its pages, and the symbols in
`apps/desktop/shared/icons.txt`.

## The idea

- **Quiet.** The picture is the subject. Our controls float over it, dark or
  see-through, and leave when they are not needed.
- **Native.** System font, system symbols, system materials.
- **One of each.** One accent colour, one motion, one corner radius for
  floating pieces.

## Logo

- Google Drive's logo (the Cloud settings) is Google's own file from its
  [branding page](https://developers.google.com/drive/api/v3/branding). It may be
  resized and nothing else. Google Drive is a trademark of Google LLC.

- App icon: a page with a folded corner on an azure square.
  Source: `design/icon/AppIcon.icon`.
- Menu bar icon: the same page as a one-colour template, so macOS tints it.
  Source: `design/icon/MenuBarIcon.svg`.
- Do not recolour, stretch, tilt or add a shadow to either.
- The name is always written "Openshot".

## Colour

Source: `Sources/App/Brand.swift`. Dims are in the views that draw them.

- **Azure** `#1E88FF`: the accent. Selected tools and the main action.
- **Cyan** `#5AD7FF`: only as the gradient partner of azure.
- **White**: text and icons on a dimmed card.
- **Black, 50%**: the screen around the area of All-In-One and of a recording.
  25% around an area being scrolled, which is still worked in.
  A plain area capture never dims the screen.
- **Grey 61%, at 26%**: over the area being dragged out.
- **Grey 49%**: what a card's picture turns to under the pointer, blurred and
  with about half its colour, so its buttons can be read. The card's thin edge
  is the same grey at 44%.
- **White, 72%**: the buttons on a card. On a pin they are a solid
  light grey, 90% white.
- **Black, 60%**: a card that shows a status, such as "Link copied".
- **Field wells**: black at 28% in dark mode, 7% in light mode.
- **Disabled**: the same control at 40% opacity, never another colour.
- Everything else uses macOS system colours, so light mode, dark mode and
  Increase Contrast keep working.

## Typography

Source: `Sources/App/Typography.swift`. One family: the system font (SF Pro).
Numbers that change use fixed-width digits, so they do not jump.

- **34 regular, digits**: countdown
- **45 medium, rounded**: keystrokes shown in a recording
- **26 bold**: welcome titles
- **15 regular, grey**: welcome text
- **14 regular or medium**: capture and record panels
- **13 medium**: words in the editor's bars
- **14 medium, digits**: recording time
- **12 medium**: buttons on a card
- **12 regular**: secondary toolbar text, upload status
- **13 medium, digits**: size readout on a pin
- **13 medium**: buttons that float over the screen by themselves
- **12 semibold**: Drag Me; None in the Background panel
- **11 medium**: names under the capture modes; Show less
- **11 semibold, grey**: section titles in the Background panel
- **11 semibold**: badges and status on a card

## Icons

Source: `Sources/App/Icon.swift`. SF Symbols, or drawn there. A new icon gets a name in
that file, so one meaning always has one symbol.

- Menu bar menu 15.4 medium, about 16 across, centred in a square of 24
- Toolbar 13 bold (rectangle and ellipse 11 heavy, as those symbols run large), card corner 11 bold, notice 18 bold
- Capture mode 14 semibold; a recording's controls 16 semibold with a ring, 13
  bold without
- Menu bar 15 semibold, small arrows 9 bold
- List row 16 medium, grid cell 15 medium, empty pane 32 semibold
- When no symbol fits, draw it on an 18 × 18 grid with a line of 1.8 (bold),
  1.5 (semibold) or 1.35 (medium)

## Spacing

Sources: `Sources/Editor/Chrome/Pills.swift` and
`Sources/QuickAccess/OverlayLayout.swift`. Use one of these before adding a
new number.

- **4**: inside the capture panel, around its buttons
- **6**: between controls in a bar; 12 between groups of them
- **8**: from a capture panel to the edge of the screen
- **10**: between the record bar's panels, between cards, between Copy and Save on a card
- **12**: from a bar's edge, between floating panels
- **15**: between the history's filter chips
- **31**: from a recorded area to its controls
- **37**: from the area to All-In-One's panels
- **24**: around the picture in the editor
- **40**: from a card or the history strip to the side of the screen; 100 to its foot, or 40 to a
  Dock that shows

## Corners

Source: `Sources/App/CornerRadius.swift`; the last two are in `Pills.swift`.

- **20**: the history strip; 12 on its pictures, 8 on its buttons
- **18**: floating pieces (cards, pins). Never more than a quarter of
  the shorter side
- **14**: panels over the screen (All-In-One, record bar, recording controls)
- **10**: a mode's button
- **8**: background swatches
- **7**: menus and None in the Background panel
- **6**: trim strip
- **5**: number fields
- Pills and round buttons: fully round

## Component sizes

- **Editor**: bars 52 high; pills 26 high, flat, not glass; icon buttons
  36 wide; option pills 40; tools 36 wide in a strip 24 high, narrower when the
  window is; Drag Me 31 high; colour dots 15
- **Background panel**: 250 wide, 15.5 from its edges; swatches 35, 11 apart;
  colour dots 16; chosen ring 3 wide, 1 outside; slider track 4 with a 16 × 12
  knob; alignment frames 18 × 14
- **Settings window**: 670 wide; rows 33 apart, controls 19 after the labels;
  shortcut list 570 high, its rows 39, its recorder plates 154 × 27
- **Menu bar menu**: rows 30 high with a glyph, 24 without
- **Capture panel**: 54 high; mode buttons 62 × 46; number fields 44 × 22;
  whole-screen square 18
- **Record panel**: five cells of 51 (255 wide); rows 41 high
- **Recording controls**: 46 high; stop and time in one cell, then cells of 43,
  then a 21 wide grip
- **Area handles**: 4 thick, round ends, centred on the edge; bars 18 long
- **Quick-access card**: 210 × 150, filled by the picture; Copy and Save 27
  high, 11 beside the word; corner buttons 22, placed 6 from the corner; a
  recording's footer 25 high; soft shadow, 20 wide and 14 down
- **Upload on a card**: line 3 thick, 14 from the edge; progress ring radius 17,
  line 4
- **Preview beside a card**: up to 70% of the screen
- **Capture History**: strip 240 high, 7 under the menu bar; pictures 185 × 130,
  one every 255; chips 22 high; Restore 84 × 25; the chosen picture's ring 4
  thick, 1 away
- **Pin**: round buttons 22, 10 from its edges (5 on a small one); size readout
  49 × 18; drag handle 52 × 22, corners 6
- **Trim bar**: 68 high with a 44 strip
- **Magnifier**: a square of 133, corners 9, 20 from the pointer, 7 times as large
- **Countdown**: a red pill, 111 × 64, 58 from the top of the screen
- **Scrolling capture**: solid pills 32 high, 20 apart and 19 from the area;
  the picture so far up to 300 wide, 10 from the area, corners 6
- **Notices**: text up to 320 wide, 14 inside
- **Welcome window**: 500 × 530; footer 77; buttons 33 high

### Corners of a card

The place of a button never changes its meaning.

- Top left: close
- Top right: pin on a picture, preview on a recording
- Bottom left: annotate on a picture, trim on a video
- Bottom right: upload

## Surfaces

- macOS 26 and later: Liquid Glass. Before that: the system HUD material.
- Floating pieces never take the keyboard away from the app in use, unless the
  user has to type in them.

## Motion

Source: `Sources/App/Motion.swift`.

- An animation takes **0.4 s** and eases out: fast first, then it settles.
- Cards have paces of their own (`Motion.Pace`):
  - buttons under the pointer: 0.2 s
  - a new card: 0.26 s over the last 60 points, a little past its place and back
  - other cards making room: 0.3 s, a little past and back
  - a card that closes: 0.43 s off the side of the screen, behind the others
  - the outline of the newest of several cards: gone by itself after 5.4 s
- With Reduce Motion on, changes happen at once.
- A view never sets its own duration.

## Words

Source: `Resources/Localizable.xcstrings`; see [localization.md](localization.md).

- Short and plain: "Copy", "Save", "Link copied".
- A button says what it does. Menu items use Title Case.
- "…" only when another step follows.
- An error says what happened and what to do next.
- Text never lives in the code.

## Before adding something new

- Does it use a colour, size and radius from this page?
- Does it work in light mode, dark mode and with Reduce Motion?
- Does it have a tooltip and a name for VoiceOver?
- Is its text in the strings file?
