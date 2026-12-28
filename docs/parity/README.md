# Reference parity

The goal: Not Boring Screenshot does what the reference does, and feels as good
doing it, on the stack this repo already uses (Swift with AppKit and SwiftUI,
a Rust core, a Cloudflare Worker for self-hosted uploads).

| File | What it answers |
| --- | --- |
| [requirements.md](requirements.md) | What must exist, what we have, what is missing |
| [ui-spec.md](ui-spec.md) | What each screen looks like, theirs against ours |
| [animation-spec.md](animation-spec.md) | What we still need to be told or shown about motion and feel |
| [test-plan.md](test-plan.md) | How each feature is proved to work |
| [roadmap.md](roadmap.md) | The order of work, in phases |
| [../localization.md](../localization.md) | How text is kept apart from logic |

## Reference

Version **4.8.11**, the one installed for this work (surveyed
2026-12-28). The vendor's current release is 5.0.x, which adds a video editor
("Studio Mode") and redesigns settings. What only 5.0 has is marked "5.0" and
planned last, because it cannot be checked against the installed app.

Public sources: the reference's feature list, changelog and URL scheme pages.

## How far each statement was checked

| Mark | Meaning |
| --- | --- |
| **Seen** | Observed in the installed 4.8.11 |
| **Docs** | Only the vendor's pages say so |
| **Code** | Found (or searched for and not found) in this repo's source |

"Have" means the feature is in our source. The app builds and its automated
tests have run (results in [roadmap.md](roadmap.md)), but the features have
**not** been tried by hand yet.

## Not seen yet

These need clicks inside the reference, which could not be done (computer
control did not list the app): the menu bar menu, the capture and All-In-One
overlays, the hover buttons on the Quick Access card, context menus, the
recording controls, the video editor, the Recording tab's Video and GIF
pages, its click and keystroke "Options…" sheets, drop-down contents, and the
lower part of the Shortcuts list. Screen recordings of these (see
[animation-spec.md](animation-spec.md)) close both gaps at once.

## What we copy and what we do not

We match behaviour, layout ideas and timing. We do **not** copy the reference's
name, icons, wallpapers, sounds, artwork or marketing text, and we do not
commit screenshots of their app to this repo.
