#!/usr/bin/env python3
"""Writes ui/strings.json from the Mac app's text and strings-desktop.json.

The two apps say the same things, so the text has one home:
apps/macos/Resources/Localizable.xcstrings. What names a Mac key or part of
macOS is reworded here; a text that needs more than that has its own wording
in strings-desktop.json, which wins. Placeholders become {name}.

  scripts/strings.py          write ui/strings.json
  scripts/strings.py --check  fail when it is out of date
"""
import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
SOURCE = HERE.parent / "macos/Resources/Localizable.xcstrings"
OWN = HERE / "strings-desktop.json"
OUT = HERE / "ui/strings.json"

# In order: the longer wording first.
WORDS = [
    ("⌥ (option)", "Alt"), ("⇧ Shift", "Shift"), ("Command ⌘", "Ctrl"), ("⌘↩", "Ctrl+Enter"),
    ("⌘", "Ctrl+"), ("⌥", "Alt"), ("⇧", "Shift+"), ("Option-click", "Alt-click"), ("Hold Option", "Hold Alt"),
    ("menu bar icon", "tray icon"), ("Menu bar", "System tray"), ("menu bar", "system tray"),
    ("on your Mac", "on your computer"), ("to your Mac", "to your computer"), ("your Mac", "your computer"),
    ("this Mac", "this computer"), ("the Mac", "the computer"), ("Show in Finder", "Show in Folder"),
    ("macOS", "the system"), ("Retina", "HiDPI"), ("Quick Look", "Preview"),
]


def placeholders(text: str) -> str:
    text = re.sub(r"%(?:\d+\$)?\((\w+)\)(?:@|l*d)", r"{\1}", text)
    text = re.sub(r"%l*d|%@", "{count}", text)
    return text.replace("%%", "%")


def reworded(text: str) -> str:
    for old, new in WORDS:
        text = text.replace(old, new)
    return text


def entry(localization: dict):
    if "stringUnit" in localization:
        return reworded(placeholders(localization["stringUnit"]["value"]))
    plural = localization["variations"]["plural"]
    return {case: entry(value) for case, value in plural.items()}


def build() -> str:
    source = json.loads(SOURCE.read_text(encoding="utf-8"))["strings"]
    texts = {key: entry(value["localizations"]["en"]) for key, value in source.items()}
    texts.update(json.loads(OWN.read_text(encoding="utf-8")))
    return json.dumps(dict(sorted(texts.items())), ensure_ascii=False, indent=1) + "\n"


if __name__ == "__main__":
    text = build()
    if "--check" in sys.argv:
        if not OUT.exists() or OUT.read_text(encoding="utf-8") != text:
            sys.exit("ui/strings.json is out of date: run scripts/strings.py")
    else:
        OUT.write_text(text, encoding="utf-8")
        print(f"{len(json.loads(text))} texts")
