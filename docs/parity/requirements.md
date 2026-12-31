# Requirements

Status: **Have** (in our source), **Partial**, **Missing**, **Check** (not yet
confirmed either way), **Out** (proposed as out of scope). "Ref" is how the
reference behaviour is known (see [README.md](README.md)). "P" is the phase in
[roadmap.md](roadmap.md) that delivers or verifies it.

## Capture

| ID | Requirement | Ref | Status | P |
| --- | --- | --- | --- | --- |
| CAP-01 | Capture area, window, fullscreen, previous area | Seen, Docs | Have | 0 |
| CAP-02 | All-In-One: resize, type a size, lock a ratio, remember selection | Seen, Docs | Have | 0 |
| CAP-03 | Self-timer with a chosen interval | Seen | Have | 0 |
| CAP-04 | Scrolling capture, vertical and horizontal, with auto-scroll; a button floating over the page shows once, and a window over it (a video call) not at all | Docs | Have | 0 |
| CAP-05 | Freeze screen, crosshair, magnifier | Seen | Have | 0 |
| CAP-06 | Arrow keys move the pointer while selecting an area | Docs (5.0.3) | Have | 0 |
| CAP-07 | Capture Area & Copy / Save / Upload / Annotate / Pin shortcuts | Seen, Docs | Have | 0 |
| CAP-08 | Control held copies to the clipboard | Docs | Have | 0 |
| CAP-09 | Shift held gives a window capture a transparent background | Seen | Have | 0 |
| CAP-10 | Option held takes a window capture without its shadow | Seen | Have | 2 |
| CAP-11 | A chosen Background preset is applied to every screenshot; Shift skips it once | Seen | Have | 2 |
| CAP-12 | Formats: PNG, JPEG, HEIC, **WebP** | Docs (4.8) | Have (WebP is lossy, quality 90; a capture longer than 16,383 pixels is saved as PNG) | 2 |
| CAP-13 | Scale to 1x, convert to sRGB, 1 px border, show cursor | Seen | Have | 0 |
| CAP-14 | Hide desktop icons, with wallpaper, picture or colour cover | Seen | Have | 0 |
| CAP-15 | Desktop widgets are hidden with the icons | Docs (4.7) | Have; still to check by hand with a widget on the desktop | 2 |
| CAP-16 | The notch is cropped off full-screen app captures | Docs (4.6) | Have; still to check by hand with a full-screen app under the notch | 2 |

## Text recognition

| ID | Requirement | Ref | Status | P |
| --- | --- | --- | --- | --- |
| OCR-01 | Copy the text of an area, on device, with or without line breaks | Seen | Have | 0 |
| OCR-02 | Language choice and automatic detection | Seen | Have | 0 |
| OCR-03 | Detect links | Seen | Have | 0 |
| OCR-04 | Read QR codes | Docs | Have | 2 |

## Annotation editor

| ID | Requirement | Ref | Status | P |
| --- | --- | --- | --- | --- |
| ANN-01 | Tools: select, rectangle, filled rectangle, ellipse, line, arrow, text, redact, spotlight, counter, pencil, highlighter | Seen | Have (same 12) | 0 |
| ANN-02 | Crop (ratios, edge snapping), resize, rotate, flip | Seen, Docs | Have | 0 |
| ANN-03 | Crop ratios include 5:4 | Docs (4.8.1) | Have | 2 |
| ANN-04 | Four arrow styles: Standard, Fancy, Curved, Double | Seen | Have, drawn to the measured shapes | 3 |
| ANN-05 | Seven text styles; long text can be left-aligned paragraphs | Docs | Have: seven styles; long text wraps to a left-aligned paragraph. Rounded and Monospaced use the macOS fonts | 3 |
| ANN-06 | Blur has a secure and a smooth variant | Docs | Have: Blur (secure) and Blur (smooth); smooth is not for secrets | 3 |
| ANN-07 | Highlighter snaps to the height of the text under it; Command turns that off | Docs (4.7) | Have; still to check by hand on real text | 3 |
| ANN-08 | Pick a colour from the screen; keep favourite colours | Docs | Have; the eyedropper still to check by hand | 3 |
| ANN-09 | Save an editable project file and open it again | Docs | Have: `.openshotproject` from Save As; Open and a double-click bring it back | 3 |
| ANN-10 | Add more screenshots to the canvas, also by dropping them on it | Seen, Docs | Have; a drag from Finder still to check by hand | 3 |
| ANN-11 | Copy, paste, duplicate objects; Shift locks the move axis | Docs | Have, with Option-drag to duplicate | 3 |
| ANN-15 | The option pills of every tool, with sample menus | Seen | Have | 3 |
| ANN-16 | A drawing tool picks up the drawing it starts on; a lock on pencil and highlighter draws over it instead | Seen | Have | 3 |
| ANN-17 | Highlighter draws by hand at six widths | Seen | Have | 3 |
| ANN-18 | Counter: starting number and six sizes | Seen | Have | 3 |
| ANN-12 | Zoom, Drag Me, Share, Pin, Copy, Upload, Save As, Print | Seen | Have | 0 |
| ANN-13 | Background tool: 20 backgrounds, own image, padding, alignment, ratio, auto-balance, presets | Docs | Have | 0 |
| ANN-14 | Settings: inverse arrow, smoothing, shadows, auto-expand, colour names, on top, Dock icon | Seen | Have | 0 |

## Quick Access card

| ID | Requirement | Ref | Status | P |
| --- | --- | --- | --- | --- |
| QAO-01 | Card after each capture with copy, save, annotate, pin, upload, close | Seen, Docs | Have | 0 |
| QAO-02 | Side, size, follow the active screen, auto-close and its action | Seen | Have | 0 |
| QAO-03 | Drag out; closes after dragging | Seen | Have | 0 |
| QAO-04 | Option held keeps the card after a drag | Seen | Have | 4 |
| QAO-05 | Restore recently closed; hide, save all, close all | Docs | Have | 0 |
| QAO-06 | Swipe gestures | Docs | Have: toward the edge closes, down hides; still to try by hand and compare with clip M06 | 4 |
| QAO-07 | Card menu also has Move to Trash, Scale Retina to 1x, Flip Horizontally, Save All | Docs (4.0, 4.3) | Have | 4 |

## Capture history

| ID | Requirement | Ref | Status | P |
| --- | --- | --- | --- | --- |
| HIS-01 | Keep never, 1 day, 3 days, 1 week or 1 month, also from the strip; restore, delete, clear, annotate, pin | Seen, Docs | Have | 0 |
| HIS-02 | A strip across the top of the screen, not a window | Seen | Have; still to try by hand | 4 |
| HIS-03 | Filters: All, Screenshots, Videos, GIFs | Seen | Have | 4 |
| HIS-04 | Each card shows the source app's icon and the age | Seen | Have (icon of the app in front at capture) | 4 |
| HIS-05 | Return restores the selected card; double-click annotates | Seen, Docs | Have | 4 |
| HIS-06 | Space looks closer at the selected card; ⌘E annotates, ⌘C copies | Seen | Have | 4 |

## Pinned screenshots

| ID | Requirement | Ref | Status | P |
| --- | --- | --- | --- | --- |
| PIN-01 | Float above all windows; move, nudge, resize, opacity, lock | Docs | Have | 0 |
| PIN-02 | Rounded corners, shadow and border can each be turned off | Seen | Have | 0 |
| PIN-03 | Drag handle on hover, middle-click closes, hide or close all | Seen, Docs | Have | 0 |
| PIN-04 | Scrolling resizes; ⌘0 is 100%; 2, 5 and 0 set the opacity of the picture alone | Seen | Have | 4 |
| PIN-05 | Right-click menu: every action, zoom, opacity, and the look of that pin alone | Seen | Have | 4 |
| PIN-06 | A locked pin offers Close and Unlock on hover | Seen | Have | 4 |

## Screen recording

| ID | Requirement | Ref | Status | P |
| --- | --- | --- | --- | --- |
| REC-01 | Area, window, display to MP4 or GIF; FPS, resolution, GIF options | Docs | Have | 0 |
| REC-02 | Computer audio, microphone, mono | Docs | Have | 0 |
| REC-03 | Controls, time in menu bar, countdown, dimming, remember selection, cursor, 1x | Seen | Have | 0 |
| REC-04 | Do Not Disturb while recording | Seen | Have, through two shortcuts the user makes once (macOS gives apps no call for it); it turns Do Not Disturb off afterwards even if it was on before | 5 |
| REC-05 | Click highlight: nine colours, three sizes, outline or filled, animation on or off, a place to try it | Seen | Have | 5 |
| REC-06 | Keystrokes: position, seven sizes, dark or light, blur, all keys or command keys, a preview on the screen | Seen | Have | 5 |
| REC-07 | Camera: position, size, shape, fullscreen | Docs | Have | 5 |
| REC-08 | Audio level meter and muted-microphone notice | Docs (4.6) | Have | 5 |
| REC-09 | Presenter Overlay | Docs (4.6.2) | Have (not yet tried on a real screen) | 5 |
| REC-10 | A recorded window also shows clicks, keystrokes, camera | Docs | Have (not yet tried on a real screen; a window moved to another display is not followed) | 5 |

## Video editing

| ID | Requirement | Ref | Status | P |
| --- | --- | --- | --- | --- |
| VID-01 | Trim a recording, keep or drop its sound | Docs | Have | 0 |
| VID-02 | Smart zooms that follow the cursor | Docs (5.0) | Have: zooms in on clicks and follows the pointer; zooms can be added, moved, stretched and removed on a lane under the strip, each with its own amount and spot | 7 |
| VID-03 | Smooth cursor, cursor size and click effects after recording | Docs (5.0) | Partial: smoothing, size and click rings, drawn in the shape it had; it must be chosen before recording, since drawing it in takes about two thirds of the recording's length | 7 |
| VID-04 | Background, spacing and shadow; landscape, square, vertical export | Docs (5.0) | Have | 7 |
| VID-05 | Motion blur with adjustable strength | Docs (5.0) | Have | 7 |
| VID-06 | Editor changes quality, size and volume, and converts to mono | Seen, Docs (4.x) | Have: also a typed size, up to 200% volume, and the estimated file size | 7 |

## App, settings and automation

| ID | Requirement | Ref | Status | P |
| --- | --- | --- | --- | --- |
| APP-01 | The ten settings tabs | Seen | Have | 0 |
| APP-02 | Start at login, sounds, menu bar icon, export location, after-capture table | Seen | Have | 0 |
| APP-03 | File name pattern (date, time, AM/PM, month and day names, window title, app name, random characters, counter), remove illegal characters, UTC, ask for name, @2x suffix, clipboard contents | Seen | Have | 0 |
| APP-04 | URL scheme API (our own scheme) with a switch to turn it off | Seen, Docs | Have (no upload command, on purpose; off until switched on) | 6 |
| APP-05 | "Reset All Warning Dialogs" | Seen | Out: no dialog of ours can be silenced, so there is nothing to reset | 2 |
| APP-06 | Update checks and notarized builds | Docs | Partial: `scripts/release.sh` signs and notarizes (never run, needs a Developer ID); no update checks (needs a place to publish) | 6 |
| APP-07 | Welcome guide: welcome, default screenshot tool (shortcuts and login) with the System Settings steps, launch at login, hide desktop icons, cloud, workflow note, ready with a menu picture | Seen | Have (no usage-statistics question: there is no analytics) | 1 |

## Cloud

| ID | Requirement | Ref | Status | P |
| --- | --- | --- | --- | --- |
| CLD-01 | Upload screenshot, recording or GIF and copy the link | Seen, Docs | Have (Google Drive; sign-in, upload and link checked by hand on 2026-12-30) | 0 |
| CLD-04 | Choose the Google Drive folder uploads go into: Openshot, or one the user names | Asked for on 2026-12-31 | Have | 0 |
| CLD-02 | Link expiry and password | Docs | Out: Google Drive links have neither; our own server was removed on 2026-12-30 | - |
| CLD-03 | Comments, transcripts, tags, search, teams, SSO | Docs | Out: a hosted business service | - |

Also proposed **Out**: Raycast and PixelSnap integrations, Setapp, licensing.

## Defaults that differ

The reference's values on the surveyed install (a new one, so probably its
defaults) against ours. Decide each in phase 2; changing a default affects
people who already use our app.

| Setting | Reference | Ours |
| --- | --- | --- |
| Play sounds | on | off |
| Keep history | 3 days | 1 week |
| Show magnifier (greyed while crosshair is off) | ticked | unticked |
| Capture keys | ⇧⌘3 / 4 / 5 | ⌥⇧3 / 4 / 5, ⇧⌘ offered in the welcome guide |

## Qualities every change must have

- **Text** lives in the String Catalog, never in logic ([../localization.md](../localization.md)).
- **Privacy:** nothing leaves the Mac unless the user uploads it; no telemetry.
- **Accessibility:** controls have labels, and Reduce Motion is honoured.
- **Motion** comes from `App/Motion.swift`, never from a view's own numbers.
- **Compatibility:** macOS 14 and later; newer system APIs are gated.
- **Settings** already stored by users keep their meaning.
- **Tests** ship with the change ([test-plan.md](test-plan.md)).
