#!/usr/bin/env python3
"""Draws the tray menu's icons into src-tauri/icons/menu. Needs rsvg-convert.

A menu may be light or dark, so they are a grey that is seen on both."""

import pathlib
import re
import subprocess

HERE = pathlib.Path(__file__).resolve().parent.parent
DRAWN = dict(re.findall(r"^  (\w+): '(.*)',$", (HERE / "ui/js/icons.js").read_text(), re.M))
CLOCK = '<path d="M4.500 5v4h4M4.800 9A8.300 8.300 0 1 1 3.700 12M12 7.500V12l3 2"/>'
SLASH = '<path d="M4 4l16 16"/>'
OWN = {
    "allInOne": '<circle cx="12" cy="12" r="9"/><path d="M10.300 9.600L12.500 8v8"/>',
    "capturePreviousArea": DRAWN["area"] + '<path d="M12 9v3l2 1.500"/>',
    "annotateFromClipboard": '<rect x="5" y="5" width="14" height="16" rx="2"/><path d="M9 3h6v4H9zM8.500 12h7M8.500 16h5"/>',
    "openCaptureHistory": CLOCK,
    "toggleHidden": '<path d="M2 12s3.600-6.500 10-6.500S22 12 22 12s-3.600 6.500-10 6.500S2 12 2 12z"/>' + SLASH,
    "closeAllOverlays": '<rect x="4" y="4" width="16" height="16" rx="2.500"/><path d="M9 9l6 6M15 9l-6 6"/>',
    "closeAllPins": DRAWN["pin"].replace(' fill="currentColor"', "") + SLASH,
    "captureArea": DRAWN["area"], "captureFullscreen": DRAWN["fullscreen"], "captureWindow": DRAWN["window"],
    "scrollingCapture": DRAWN["scrolling"], "selfTimer": DRAWN["timer"], "captureText": DRAWN["ocr"],
    "recordScreen": DRAWN["camera"], "stopRecording": DRAWN["stop"], "annotateOpenFile": DRAWN["file"],
    "pinImageFromFile": DRAWN["pin"], "overlays": DRAWN["quickAccess"], "restoreLastCapture": DRAWN["restore"],
    "unlockPins": DRAWN["unlocked"],
}

folder = HERE / "src-tauri/icons/menu"
folder.mkdir(exist_ok=True)
for name, shape in OWN.items():
    svg = f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" color="#8e8e93" fill="none" stroke="currentColor"
        stroke-width="2" stroke-linecap="round" stroke-linejoin="round">{shape}</svg>"""
    subprocess.run(["rsvg-convert", "-w", "32", "-h", "32", "-o", folder / f"{name}.png"], input=svg.encode(), check=True)
