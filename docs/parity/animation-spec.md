# Animation and feel

Still pictures cannot show motion. This file lists what has to be recorded or
described so that it can be copied faithfully.

Today our app moves everything the same way: **0.4 s, ease-out**, nothing at
all under Reduce Motion (`apps/macos/Sources/App/Motion.swift`). The reference
very likely differs from one interaction to another, so expect these answers to
turn that single value into a few named ones.

## How to record a clip

The useful thing is a video; words are only needed for what a video cannot
show (sound, haptics, "it feels sticky").

1. Press ⇧⌘5 (the macOS recorder, not the reference, so the reference's own panels
   stay visible). Record the screen at full size.
2. Do the action **three times**: slowly, normally, and interrupted half-way
   (move away, press Esc, or start another one).
3. Show the pointer. Use a plain window behind, with nothing private on screen.
4. Name the file after the ID below, for example `M03-card-hover.mov`, and put
   it in a folder outside this repository.

## Fill in per clip

Only the first two lines are required.

```
ID:            M__
Clip:          file name
Trigger:       click / hover / shortcut / drag / automatic after __ s
What moves:    position / size / opacity / blur / colour
Feel:          snappy / soft / springy (overshoots) / linear
Interrupted:   reverses / jumps to the end / finishes first
Sound:         none / which
Must match:    exactly / roughly / ours is fine
Notes:
```

## Clips needed

Priority 1 is felt on every capture.

| ID | Pri | Record this | Watch for |
| --- | --- | --- | --- |
| M01 | 1 | Area capture: shortcut, drag, release | How the dim and crosshair appear; any flash; how the size label follows |
| M02 | 1 | The card arriving after a capture, then a second and third | Where it comes from; how older cards make room |
| M03 | 1 | Pointer onto a card and off again | Blur or dim; order in which buttons appear |
| M04 | 1 | Copy, Save and Close on a card; auto-close | How it leaves; any "done" mark |
| M05 | 1 | Dragging a card into a folder, and letting go nowhere | What travels with the pointer; snap back |
| M06 | 1 | Swiping a card in each direction | Threshold; rubber band |
| M07 | 2 | All-In-One: open, resize by a handle, switch mode, confirm | Handle and panel movement, snapping |
| M08 | 2 | Capture Window: moving over windows | Highlight transition |
| M09 | 2 | Self-timer and recording countdown | Numeral change, sound |
| M10 | 2 | Open history, filter, scroll, restore | How the strip enters and leaves |
| M11 | 2 | Pin: create, hover, resize, scroll for opacity, lock, close | Whether it flies from the card |
| M12 | 2 | Editor: open, choose tools, open a popover, open Background | Panel slide; does the canvas resize with it |
| M13 | 2 | Editor: draw, select, move and resize each tool once | Handles, snapping, smoothing |
| M14 | 3 | Scrolling capture, manual and automatic | How the preview grows |
| M15 | 3 | OCR and QR result notice | Position, how long it stays |
| M16 | 3 | Recording: chooser, controls, pause, stop | Panel transitions, menu bar icon |
| M17 | 3 | Click highlight and keystroke overlay, each option | Ring timing, key stacking |
| M18 | 3 | Hiding and showing desktop icons | Fade or instant |
| M19 | 3 | Settings: switching tabs | Window height change |

## Screenshots that would help too

The menu bar menu, every drop-down opened, the Recording tab's Video and GIF
pages, both "Options…" sheets, right-click menus of a card, a pin and a history
item. These need no motion, only one picture each.
