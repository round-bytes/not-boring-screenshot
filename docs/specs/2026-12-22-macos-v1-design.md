# Not Boring Screenshot: macOS v1 design

> Working notes from building the Mac app, kept as the detailed record of how each
> feature behaves. [architecture.md](../architecture.md) wins where they differ.
> The server in section 6.7b is not in the repo at present.

Date: 2026-12-22. Status: written from the conversation with the owner; the calls marked **(call)** were made by the author and can be overturned.

## 1. Intent

An open-source screenshot app that feels as good as the best paid Mac tools, with no service for the project to run. Captures stay on the user's machine; sharing uploads to the user's own Google Drive. The app is native on each OS on top of one shared Rust core, so the parts that should behave identically everywhere are written once.

This document covers version 1: the macOS app and the parts of the core it needs. Windows and Linux follow later on the same core.

## 2. Goals, non-goals, anti-goals

**Goals for v1**

1. Capture an area, a window, or a full display from a global shortcut or the menu bar.
2. A quick-access overlay: a floating thumbnail after each capture, with copy, save, annotate, pin, upload, drag-out and close.
3. An annotation editor: arrow, line, rectangle, ellipse, pencil, highlighter, text, counter, blur, pixelate, crop; undo and redo.
4. Pin a capture to the screen as a floating always-on-top image.
5. Upload to the user's Google Drive and copy a share link.
6. A first-run permission screen, a settings window, and an original app icon.

**Non-goals for v1** (planned later, in roughly this order): all-in-one mode, self-timer, OCR, hide desktop icons, capture history and update checks (Plan 4), screen recording and GIF (Plan 5), scrolling capture (Plan 6), video editor, background/beautify tool, freeze-screen and magnifier, editable project files on disk, file name templates, sRGB conversion, spotlight tool, emoji in text, swipe gestures on the overlay, URL scheme API, auto-update, notarized release builds, Windows, Linux.

**Anti-goals** (would make this a failure even if it works)

- A counterfeit. The owner wants functional and layout parity with the reference app (see `2026-12-22-reference-parity.md`): the same features, settings, grouping, controls, behaviours and shortcuts. The identity stays our own: the name, icon, artwork, wallpapers, sounds and the wording of explanatory text. No asset from another product enters the repo.
- A web view anywhere in the UI.
- Lag between pressing the shortcut and seeing the selection overlay.
- Any server the app cannot work without, or any telemetry. (Changed 2026-12-27 at the owner's request: an optional cloud of our own that anyone can host is allowed, see 6.7b. Capturing, editing and Google Drive never depend on it.)
- Editing behaviour or rendered output that differs between OSes. That logic lives in the core. The one accepted exception is the typeface of text in scripts the bundled font does not cover (section 5).

## 3. Approaches considered

| Approach | Trade-off | Outcome |
|---|---|---|
| Rust core with a web-view shell (Tauri-style) | One UI codebase; looks the same everywhere, not native anywhere; overlay latency risk | Rejected by the owner: best result matters more than less UI code |
| Three fully separate native apps | Native feel; annotation engine, editing behaviour and Drive code written three times and drifting | Rejected: no benefit over the next row |
| **Native UI per OS on a shared Rust core** | Native feel; UI layer still written per OS; one FFI boundary to maintain | **Chosen by the owner**, macOS first |

## 4. Constraints

- macOS deployment target **14.0**. Development machine: macOS 26.7, Xcode 27.2, Swift 6.4, Rust 1.100, XcodeGen installed.
- Still capture uses ScreenCaptureKit only (`SCScreenshotManager.captureImage(contentFilter:configuration:)`, macOS 14+). The Core Graphics capture functions are obsolete from the macOS 15 SDK and must not be used.
- The Screen Recording permission is required and macOS re-asks for it periodically; there is no exemption available to a screenshot tool. Accessibility is **not** required in v1.
- Debug builds must be signed with an Apple Development identity, never ad-hoc, or macOS forgets the Screen Recording grant on every rebuild. The team ID lives in a gitignored `Local.xcconfig`.
- The app is not sandboxed **(call)**; hardened runtime is on.
- The owner's standing rule: commits and pull requests carry no AI attribution of any kind.
- Nothing is pushed to the remote and no release is published as part of this work.

## 5. Architecture

```
apps/macos  (Swift: AppKit for panels, overlay and canvas; SwiftUI for settings and onboarding)
   capture · hotkeys · permissions · windows · menus · pasteboard · file encode/decode · Keychain
        │  UniFFI-generated Swift bindings, static library
core/crates/nbs-ffi   thin exported surface, no logic
core/crates/nbs-core  annotation document · editing state machine · renderer · Google Drive client
```

**What belongs in the core:** anything a Windows or Linux build would otherwise have to re-implement and keep identical: the annotation document, tool and selection behaviour, hit-testing, undo, pixel rendering, and the Drive protocol.

**What stays native:** everything that touches an OS API or defines native feel: capture, windows and panels, menus, shortcuts, permissions, drag and drop, clipboard, image file decoding and encoding (ImageIO keeps the display colour profile and writes 144 dpi metadata for Retina captures), secret storage, opening the browser.

**Stack (verified 2026-12-22)**

| Need | Choice | Note |
|---|---|---|
| Bindings | UniFFI 0.33, proc-macros, library mode | Images cross as `&[u8]` in and `&mut [u8]` out (Rust fills a Swift-owned buffer); both are argument-only and not available in async functions |
| FFI calling style | **Blocking functions only (call)** | Swift calls them off the main thread. The core owns one tokio runtime and blocks on it. Avoids UniFFI's partial async and Swift 6 support |
| Swift language mode | 5 **(call)** | Same reason |
| Vector rendering | `tiny-skia` 0.12 | CPU, premultiplied RGBA8, same output across OSes |
| Text | `cosmic-text` 0.19 with a bundled Inter font (OFL-1.1) | Inter draws everything it has glyphs for, so Latin text is identical on every OS. Characters Inter lacks (Chinese, Japanese, Korean, Arabic, Thai, Hebrew and others) fall back to the OS's own fonts **(call)**: they render correctly but in each OS's typeface. Bundling fonts for every script would add tens of megabytes. Swift registers the same Inter bytes for the in-place text field |
| HTTP, OAuth | `reqwest` 0.13 (rustls), `oauth2` 5 | |
| Hotkeys | `KeyboardShortcuts` 3.1 (MIT) | No permission needed |
| Project generation | XcodeGen (`project.yml`); the `.xcodeproj` is generated and gitignored | The core builds as a static library in a pre-build script |
| Icon | A hand-written Icon Composer `AppIcon.icon` bundle (JSON plus SVG layers) | Added to the project directly, not inside an asset catalog |

Licence: **MIT (call)**. Bundle identifier `com.roundbytes.notboringscreenshot` **(call)**. Display name "Not Boring Screenshot", the repository's name, as a working name **(call)**.

### Repository layout

```
core/
  Cargo.toml                    workspace
  crates/nbs-core/              pure logic, no FFI types
  crates/nbs-ffi/               UniFFI exports, staticlib
  crates/uniffi-bindgen/        bindgen binary
  assets/fonts/                 Inter + OFL.txt
apps/macos/
  project.yml
  Config/Base.xcconfig          includes the optional, gitignored Local.xcconfig
  Sources/                      one folder per feature
  Tests/
  Generated/                    gitignored: Swift bindings, header, modulemap, libnbs_ffi.a
  Resources/AppIcon.icon
scripts/                        build-core-macos.sh, test.sh
docs/
```

## 6. Behaviour

Behaviours below follow what users of the best Mac screenshot tools already expect. Where a detail is not stated, the builder picks the conventional macOS behaviour.

### 6.1 App shell

- Menu bar agent (`LSUIElement`), no Dock icon. The Dock icon appears while the editor or settings window is open **(call)**.
- Menu **(layout requested by the owner)**: every item has an icon (SF Symbols). In order: Capture Area, Capture Previous Area, Capture Fullscreen, Capture Window; Open…, Pin to the Screen…; an Overlays submenu (Restore Recently Closed, Close All Overlays, Hide/Show Pinned, Unlock All Pinned, Close All Pinned); About, Settings…, Quit. Each capture item shows its shortcut. The features in section 11 take their place in this menu as they are built (All-In-One first in the list, then Scrolling Capture, Self-Timer, Capture Text and Record Screen after Capture Window, Hide Desktop Icons in its own group, Capture History… after Pin to the Screen…, Check for Updates… beside About). A menu item never appears before its feature works.
- Default shortcuts **(call)**: ⌥⇧3 fullscreen, ⌥⇧4 area, ⌥⇧5 window, chosen so they do not collide with the system's ⇧⌘3/4/5. If the hotkey library or the OS restricts shortcuts that use only Option and Shift, the defaults are ⌃⇧3, ⌃⇧4 and ⌃⇧5 instead. All are rebindable in Settings.

### 6.2 First run and permissions

Revised 2026-12-22 after the owner's first test: the single explanatory window left them not knowing why ⇧⌘4 still belonged to macOS. First run is now a guided sequence, one step on screen at a time, in one window (560 pt wide, standard controls, step dots at the bottom, Back and Continue). It resumes at the right step after a relaunch.

1. **Welcome.** The app icon, the name, one sentence on what it does, a "Get Started" button.
2. **Permission.** Screen Recording, the one required permission: what it is for in one sentence, a Grant button (`CGRequestScreenCaptureAccess` first; afterwards a deep link to System Settings, since macOS prompts only once), a live status (`CGPreflightScreenCaptureAccess`, polled while the window is open). When granted, the button becomes "Relaunch to Continue", because macOS applies the permission on restart; after the relaunch the guide opens at step 3. Continue is disabled until granted. "Skip for now" is offered as a quiet link and ends the guide; any capture attempted without the permission reopens this step.
3. **Shortcuts.** Two choices shown as cards:
   - *Replace the macOS shortcuts* (⇧⌘3 fullscreen, ⇧⌘4 area). The step then shows a three-line checklist: open Keyboard settings (a button that opens the pane), click "Keyboard Shortcuts…", untick the entries under Screenshots. The app watches the system's shortcut table and ticks each line of a live status as the system shortcuts go off. Once both keys are free, the app assigns ⇧⌘3 and ⇧⌘4 to itself, says so, and enables Continue. The app never changes system settings itself.
   - *Keep macOS's, use ours alongside* (⌥⇧3 fullscreen, ⌥⇧4 area, ⌥⇧5 window). Nothing to do; Continue is enabled.
4. **Try it.** "Press ⇧⌘4 (or the chosen key) and drag across anything." The window steps aside to a corner and waits. When the first capture arrives it confirms it and shows a short legend of what the thumbnail can do: drag it into another app, Copy, Save, Annotate, Pin, each with its symbol. "Skip" is available.
5. **Finish.** Where the app lives (the menu bar icon, shown), a "Start at login" checkbox, the export location popup, and Done.

- The guide is reachable later from the status menu ("Welcome Guide…") and from Settings › About. Reopened, it starts at step 1 with every step freely navigable.
- Closing the window at any step ends the guide without losing what was done; the permission step is still reopened by a capture attempt that needs it.
- Wording and drawings are our own; symbols are SF Symbols.

### Icons and type

Requested by the owner: minimal, bold icons and toolbar text one point larger.

- Every glyph comes from `Icon`, which draws outline symbols at bold weight for toolbars and cards and semibold beside menu and tab titles. No view sets a symbol's weight or size itself.
- Type sizes come from `Typography`. Toolbar and bottom-bar text is 14 points (the system's 13 plus one); secondary text there is 12.
- Toolbar glyphs are 13 points, one under the text beside them. The editor's pills are 28 points tall; a button holding one glyph is 36 wide, and so is each tool in the strip **(sized to the reference after the owner found the top icons too big)**.
- **Motion (rule set by the owner).** Every animation takes 400 ms with an ease-out curve. Both come from `Motion`; no view sets a duration or curve of its own, and a test fails if one does. With Reduce Motion on, changes happen at once.

### 6.3 Capture

- **Area.** The overlay appears at once on every display, before any other work such as listing windows: one borderless non-activating panel per screen above all windows and full-screen apps, a light dim, a crosshair, and a size label that follows the selection (in points). Drag to select; releasing captures immediately. Esc or right-click cancels. Space toggles to window mode and back. The screen is live under the overlay, not frozen, so nothing waits on a capture before the overlay shows **(call)**. The selection is clamped to the display the drag started on. A drag smaller than 3×3 points is treated as a cancel.
- **Window.** The window under the pointer is highlighted (frames from `SCShareableContent`, ordered front to back, our own capture chrome excluded). Click captures that window alone on a transparent background with its shadow; the shadow is a setting, on by default.
- **Fullscreen.** Captures the display under the pointer. Showing the pointer in the image is a setting, off by default.
- **Previous area.** Repeats the last area capture's rectangle on the same display with no overlay. Unavailable until an area has been captured, or when that display is gone.
- **Hold Control (requested by the owner).** If Control is down at the moment a capture is taken, it is copied to the clipboard and no thumbnail is shown, whatever the after-capture settings say. Control counts in two ways. Added to the capture's own shortcut (⌃⇧⌘4 for ⇧⌘4, as on macOS) the capture is copy-only from the start; the app registers that chord for every capture shortcut that has no Control of its own. Held during the selection, it is read from the mouse-up or click that ends the selection, not polled afterwards, so letting go of the mouse and the key together still counts.
- All captures are taken at the display's native pixel scale with a content filter that leaves out this app's capture chrome: the selection overlay and the thumbnail cards. The app's real windows (the editor, Settings, the guide, pinned images) appear in captures like any other app's, and can be picked in window mode **(found by the owner: a capture of the editor came out empty)**.
- Each capture becomes a PNG in a session folder under the user's Caches directory, with the display colour profile embedded and 144 dpi metadata when the scale is 2. Session files older than 24 hours are removed at launch **(call)**.
- After capture **(call: these defaults)**: show the quick-access overlay (on), copy to clipboard (off), save to the save folder (off). All three are settings.
- Saved file name: `Screenshot yyyy-MM-dd at HH.mm.ss.png`, with a numeric suffix on collision. Default save folder: Desktop.

### 6.4 Quick-access overlay

- A thumbnail stack at the bottom-left of the display the capture came from (left or right is a setting). **Order requested by the owner:** the newest thumbnail is on top and the oldest at the bottom. At most five are on screen. When a sixth arrives it is added on top, and the bottom one slides out to the side and closes; Restore Recently Closed can bring it back.
- **Card size (requested by the owner).** Every thumbnail is a card of one fixed size, 240 × 150 points with corners rounded at 18 points, whatever the capture's size or shape. The capture is fitted inside whole and centred, never stretched and never drawn larger than its real size; the rest of the card is a blurred, slightly dimmed copy of the capture.
- Hovering reveals the actions: Copy and Save in the centre; close, pin, annotate and upload in the corners. The card dims and the buttons are solid light shapes with dark content. Their colours are fixed: they do not follow the capture underneath or the light or dark appearance **(requested by the owner)**. Copy and Save are capsules 60 × 26 points with 12-point labels; the corner buttons are 22-point circles with 11-point glyphs, 10 points in from the card's edges **(a little smaller at the owner's request, 2026-12-23)**.
- After a click on a thumbnail: ⌘C copy, ⌘S save, ⌘W close, ⌘U upload, ⌘E annotate. Hovering alone does not take the keyboard, so typing in the frontmost app is never interrupted **(call)**.
- Dragging the thumbnail drags the image file into other apps. A completed drag closes the thumbnail.
- Copy and Save close the thumbnail when they finish. Upload keeps it open and shows progress, then a "link copied" state.
- Right-click menu: Copy, Save, Save As…, Annotate, Pin, Upload, Show in Finder (when saved), Delete, Close, Close All.
- Auto-close is a setting: off (default), 30 seconds, 1, 5 or 10 minutes. It never fires while the pointer is over the thumbnail or an upload is running.
- Restore Recently Closed brings back the last closed capture; the five most recent are kept for the session.
- The overlay never steals focus from the frontmost app and is visible on all Spaces and over full-screen apps.

### 6.5 Pinned captures

- A borderless floating panel showing the image at its natural point size, with a thin border, rounded corners and a shadow. **One corner radius (owner's direction):** every floating piece takes the same radius from one constant, `CornerRadius.floating` (18 points): a pin, a card, the All-In-One panels and the self-timer's countdown. Only a pin too small to carry it gets less (a quarter of its shorter side), and a button inside a panel follows the panel's corner (the radius less the panel's inset). A new floating piece uses this constant, never a number of its own. An area capture is pinned where it was captured; anything else is centred on the current display.
- **Pinning keeps the card (owner's direction, 2026-12-23).** Pinning a capture leaves its quick-access card where it is, and closing the pin (Esc, its close button, the menu) never closes a card. One pin per capture: pinning it again brings its pin to the front.
- **Hover controls (owner's direction, from the reference).** While the pointer is on an unlocked pin it shows, fading in and out by the motion rule: a round close button at the top left, a size readout ("100%") at the top centre, a round lock button at the top right, and a drag handle (grip, page, grip) at the bottom centre. The round buttons are the card's corner buttons (same size, inset and fixed colours). Controls that do not fit are left out: the readout below 132 points wide, the handle below 72 points high, everything below 72 × 42; the menu and the keys work at any size. *Decided by us:* the readout shows the pin's size and a click returns it to 100%; the handle drags the file into another app (dragging the pin itself moves it), using the same readably named, self-cleaning copy as a card.
- Unlocked: drag to move. Arrow keys nudge by 1 point, 10 with Shift. Scrolling over it changes opacity between 20% and 100%. ⌘+ and ⌘− resize in 10% steps, keeping the aspect ratio. Middle-click or Esc closes. Esc closes a pin that has the keyboard: one that was clicked, or one pinned from a card that had been clicked (that pin takes the keyboard from the card, so Esc closes the pin and not the card). A pin never takes the keyboard from another app, the editor or Settings. A card closes on Esc only after a click on it: one that is merely handed key status when a pin closes stays.
- Right-click menu: Copy, Save, Annotate, Lock, Close.
- **Lock.** A locked pin cannot be moved, resized or closed by the mouse or the keys; clicks pass through it to what is beneath; it shows no controls; and it looks the same whether the pointer is over it or not (owner's direction, 2026-12-23: it used to fade out under the pointer, which read as a fault). **Unlocking (owner's direction, 2026-12-23):** while the pointer is over a locked pin, a closed-padlock button shows where the lock button was (centred on a pin too small for controls); a click on it unlocks the pin. It is the only part of a locked pin that takes a click, it lives in a small panel of its own above the pin, and it never appears in a capture. Unlock All Pinned in the menu bar menu still works, where Hide/Show and Close All also are. Because a locked pin ignores the mouse, the pointer position is looked up about 30 times a second, only while a locked pin is on screen.
- **Tooltips.** Every glyph-only button in the app has a tooltip, and the text buttons on a card have one naming their shortcut. Cards and pins allow tooltips while the app is not active, which for a menu bar app is nearly always.
- Pin to the Screen… in the menu pins any PNG or JPEG file. The file is copied first; the original is never touched.

### 6.6 Annotation editor

- A resizable window: tools and style controls along the top, the canvas in the middle on a checkerboard for transparent areas, a bottom bar with a drag handle for dragging the flattened result out, the image size, and Copy, Save, Save As…, Upload, Pin and Done.
- Tools and their keys: select V, arrow A, line L, rectangle R, ellipse O, pencil P, highlighter H, text T, counter N, blur B, pixelate M, crop C.
- Style: nine preset colours plus the system colour picker, three stroke widths, a fill toggle for rectangle and ellipse, two text styles (plain, and boxed on a rounded colour block with automatic contrast).
- Select, move, resize by handles, delete. ⌘D duplicates. Shift constrains: squares and circles, 45° steps for lines and arrows, axis lock while moving.
- Counters number themselves from 1 in creation order and renumber when one is deleted.
- Pixelate uses block averaging plus per-block random jitter from a seed stored with the annotation, so the result cannot be reversed and re-renders identically. Blur is a strong Gaussian.
- The highlighter darkens rather than covers, so text under it stays readable.
- Crop is non-destructive: a rectangle on the document, applied at export.
- Text is edited in place in a native text field using the bundled font, and rendered by the core once committed. Explicit line breaks only.
- Zoom: pinch, ⌘+, ⌘−, ⌘0 to fit, ⌘1 for 100%. Pan: scroll, or hold Space and drag.
- ⌘Z and ⇧⌘Z undo and redo. Undo never changes the zoom.
- Done returns to the quick-access overlay with the thumbnail updated. The annotations stay editable for the session: reopening the same capture restores them.
- Open Image… opens any PNG or JPEG in the editor.

**Rendering split.** The base image is shown by a GPU-scaled layer in the canvas. The core renders one transparent overlay for the visible viewport at display resolution, into a buffer Swift owns, each time something changes. Effects that depend on what is beneath them (blur, pixelate, highlighter) are computed from the pixels composited so far, the base plus every annotation below, never from the raw base, so nothing placed above a blur or pixelate can reveal what it hides. Blur and pixelate replace the pixels under them outright, and the canvas masks the base layer there. They are drawn into that overlay as finished pixels, cached per annotation together with whatever lies beneath. Selection handles are drawn by the core too. Export is a separate full-resolution render of base plus annotations plus crop, returned as RGBA and encoded by Swift with the original colour profile. Geometry is in image pixels with a top-left origin; stroke widths and font sizes are in points and multiplied by the document's scale.

### 6.7 Google Drive

- Sign-in is OAuth 2.0 for desktop apps: a loopback redirect on `127.0.0.1` with a random port, PKCE, the system browser. Scope: `https://www.googleapis.com/auth/drive.file` only, so the app can see only files it created.
- **Client credentials are the user's own (call).** Settings takes a Google OAuth client ID and secret, and `docs/google-drive-setup.md` walks through creating one (Desktop app type, consent screen set to "In production" so tokens do not expire weekly). A build may also bake in a default client ID from the environment at build time; none is committed. Reason: a shared client needs an owner, and Google's brand verification needs a homepage and privacy policy, which this project does not have.
- Tokens are stored through a small secret-store interface the native side implements: Keychain on macOS **(call)**. The core never writes secrets to disk itself.
- Upload: files go into a "Not Boring Screenshot" folder in the user's Drive, created on first use and recreated if it has been deleted. Upload is resumable, with progress reported to the UI and cancellable.
- After upload the file is shared as "anyone with the link can view" (a setting, on by default) and the link `https://drive.google.com/file/d/<id>/view` is copied to the clipboard. The link opens Drive's viewer page; a direct image URL is not possible with Drive.
- If the account forbids public sharing, the upload still succeeds, the private link is copied, and the user is told the link is private.
- Disconnect revokes the token and removes it from the Keychain.

### 6.7b Destinations and Not Boring Cloud (added 2026-12-27)

- **Destinations.** Upload has one seam, `UploadDestination`, with two implementations: Google Drive (6.7) and Not Boring Cloud. The chosen one is a setting. Both report progress, can be cancelled, and return a link and whether it is public. Screenshots (PNG, JPEG, HEIC), recordings (MP4) and GIFs are all uploaded with their real type.
- **Where the code lives.** A Rust crate of its own, `core/crates/nbs-cloud`, so the renderer's crate keeps no network code: blocking `reqwest` with rustls, no async in our own code, PKCE and the loopback listener written by hand (no `oauth2` crate). Every URL it uses can be replaced in tests; tests never reach the network.
- **Not Boring Cloud, the server** (`cloud/`, TypeScript, a Cloudflare Worker with an R2 bucket and a D1 database). One access token (`NBS_TOKEN`, a secret) for every call under `/api/v1`, compared in constant time.
  - `GET /api/v1/me` → `{"name", "max_size", "part_size"}`.
  - `POST /api/v1/uploads` `{"name", "mime_type", "size"}` → 201 `{"id", "link", "part_size"}`. `id` is 10 random characters of `0-9A-Za-z`. Accepted types only: `image/png`, `image/jpeg`, `image/heic`, `image/gif`, `video/mp4`, `video/quicktime` (415 `unsupported_type` otherwise, so the server never hosts a page somebody else wrote). Larger than `MAX_SIZE` (default 5 GiB): 413 `too_large`.
  - `PUT /api/v1/uploads/{id}/parts/{n}` with the bytes; `n` counts from 1; every part but the last is exactly `part_size` (8 MiB) → `{"n", "etag"}`. Sending a part again replaces it.
  - `GET /api/v1/uploads/{id}` → `{"id", "status": "pending" | "complete", "parts": [n…]}`, for resuming.
  - `POST /api/v1/uploads/{id}/complete` → `{"id", "link"}`; 400 `incomplete` unless the parts add up to the declared size; asking twice answers the same.
  - `DELETE /api/v1/uploads/{id}` → 204, whether it was pending, complete or unknown.
  - Errors are `{"error": "<code>"}` with the matching status; 401 `unauthorized` without the token.
  - Public: `GET /{id}` is the view page (the picture, or the video with controls, the name, date, size, a Download button, Open Graph tags, `noindex`, light and dark, no script and nothing loaded from elsewhere); `GET /{id}/raw` is the file, with `Range` support, `nosniff`, a `Content-Security-Policy` of `default-src 'none'`, `Cache-Control: no-cache` with an `ETag` (so a deleted upload is gone from every cache at its next request; 304 for a matching `If-None-Match`), and `?download=1` for an attachment. Only complete uploads are served. `GET /robots.txt` disallows everything.
  - A daily scheduled run removes uploads still pending after 24 hours.
  - No account ID, database ID, token or domain is committed; `cloud/README.md` says how to create them and deploy. Deploying is the owner's step.
- **The app's side.** The server's address is a setting (https only, except `http://localhost` and `http://127.0.0.1` for trying it out); the token is in the Keychain. The link copied is the view page.

### 6.8 Settings

Tabs: General (launch at login, save folder, after-capture actions, overlay side, auto-close), Shortcuts, Capture (window shadow, pointer in fullscreen), Cloud (client ID and secret, connect and disconnect, account email, public-link toggle), About (version, licence, repository link, permissions).

### 6.9 Look and brand

- Native materials and controls throughout: translucent dark panels for the overlay and the size label, SF Symbols for icons, the system's own window chrome for the editor and settings. Building against the current SDK gives the current macOS look without custom drawing.
- Accent colour **(call)**: azure `#1E88FF`, with cyan `#5AD7FF` as the gradient partner. Defined once in a brand file. It is our own blue, deliberately not another product's hex value.
- Icon **(approved by the owner)**: an Icon Composer glass icon. A frosted glass pane, inset on a cyan-to-indigo ground, with its bottom-right corner curling up. The peel idea is shared with other screenshot tools; the composition is our own: an inset glass pane instead of a full-bleed solid sheet, the opposite corner, no coloured dots, a different palette. The files are in `design/icon/`.
- The menu bar glyph is the same pane as a monochrome template outline with the curl filled and no background, also in `design/icon/`.

## 7. Errors and edge cases the builder must handle

- Permission missing or revoked mid-session: every capture path surfaces the permission window.
- Mixed-DPI and multiple displays: selection, capture rectangle and pinned position are correct on a non-primary display and on a display with a different scale. Point-to-pixel conversion is one tested function.
- Display configuration changes while the overlay is up: cancel the capture.
- A capture that fails returns an error the user sees; it never leaves the overlay on screen.
- Very large images (a 6K display at 2x): the editor stays responsive because the overlay render is viewport-sized, and export runs off the main thread.
- Drive: no network, expired or revoked refresh token (prompt to reconnect), upload folder deleted, quota exceeded, public sharing forbidden, user closes the browser without finishing sign-in (times out after 5 minutes and frees the port), cancel during upload.
- Save folder missing or not writable: fall back to a Save As panel.

## 8. Testing

- Core: unit tests for the document, state machine and hit-testing; golden-image tests for the renderer compared with a per-channel tolerance of 2; the Drive client against a local mock HTTP server, with every Google base URL injectable.
- App: XCTest for pure logic: geometry conversion, overlay stacking layout, file naming, settings, the capture pipeline behind a protocol with a fake.
- A manual checklist in `docs/manual-test.md` covers what needs a real screen and the permission grant: the three capture modes on one and two displays, the overlay actions, pin, the editor, and a real Drive upload.
- Renderer tests use Latin text and the bundled font only, with system font fallback switched off, so they give the same result on any machine.

**What "done" means for the builder (call).** The automated tests pass, the app builds and is signed with the Apple Development identity already on the development machine, it launches and stays running, and the manual checklist is written. The builder does not wait for a person. The owner runs the checklist afterwards, because three steps need a human: granting Screen Recording in System Settings, creating a Google OAuth client, and signing in to a Google account. macOS 14.0 is a compile-time floor (availability checks must pass); the app is exercised only on the development machine's macOS 26.

## 9. Left to the builder

Internal type and file names beyond the layout above, view composition, animation timing, exact metrics and spacing, the nine preset colour values, menu bar glyph drawing, how the editor toolbar groups its controls, and the mock server used in Drive tests.

## 10. Open decisions for the owner

None block the build. These were made on the owner's behalf and are cheap to change before a public release: the MIT licence, the working name and bundle identifier, the accent colour, the default shortcuts, and whether the project should later register and ship a shared Google client ID.

## 11. After v1: the rest of the menu

The owner wants the menu bar menu to end up with the full set of capture features. They are built in this order, each as its own plan, after Plans 1 to 3:

| Plan | Features | Size |
|---|---|---|
| 4 | All-In-One mode, Self-Timer, Capture Text (OCR), Hide Desktop Icons, Capture History, Check for Updates | Medium: each is native and self-contained |
| 5 | Record Screen: video and GIF, with microphone and system audio | Large: a new capture pipeline, new permissions |
| 6 | Scrolling Capture | Large: image stitching in the core |

Check for Updates needs a place to publish releases and builds that are signed for distribution and notarized, which needs a paid Apple Developer ID certificate. Until that exists it stays out of the menu.
