#!/usr/bin/env python3
"""Writes THIRD-PARTY-NOTICES.md: what the Windows and Linux apps ship.
Run it when a dependency changes."""

import pathlib
import subprocess

HERE = pathlib.Path(__file__).resolve().parent.parent
APPS = {"windows": ("x86_64-pc-windows-gnu", "Windows"), "linux": ("x86_64-unknown-linux-gnu", "Linux")}
HEAD = """# Third-party notices

Openshot is MIT licensed (see `LICENSE`). The Windows and Linux
apps also contain the software and font listed below, each under its own
licence. The full licence texts are in each project's source distribution.

This file is written by `core/crates/openshot-shared/scripts/notices.py`. Build tools and
procedural macros, which do not end up in the apps, are left out.

## Font

Inter (Regular, Medium, SemiBold and Bold), OFL-1.1, https://github.com/rsms/inter

Copyright (c) 2016 The Inter Project Authors. Licensed under the SIL Open
Font License, Version 1.1.

## Libraries that are not Rust

- OpenH264, BSD-2-Clause, https://github.com/cisco/openh264, compiled into the
  app from its source. Copyright (c) 2013, Cisco Systems.
- GTK 4 and libadwaita (Linux only), LGPL-2.1-or-later. The app uses the ones
  of the system and does not contain them.

## Rust crates

| Crate | Version | Licence | In |
|---|---|---|---|
"""

found = {}
for folder, (target, name) in APPS.items():
    command = ["cargo", "tree", "--manifest-path", str(HERE.parents[2] / "apps" / folder / "Cargo.toml"), "--target", target, "-e", "normal,no-proc-macro", "--prefix", "none", "--no-dedupe", "-f", "{p}|{l}"]
    for line in set(subprocess.run(command, capture_output=True, text=True, check=True).stdout.splitlines()):
        package, licence = line.split("|", 1)
        if "(/" in package or not licence:
            continue
        crate, version = package.split()[:2]
        found.setdefault((crate, version.lstrip("v"), licence.replace("/", " OR ")), []).append(name)
rows = [f"| {c} | {v} | {l} | {'both' if len(names) == 2 else names[0]} |" for (c, v, l), names in sorted(found.items())]
(HERE / "THIRD-PARTY-NOTICES.md").write_text(HEAD + "\n".join(rows) + "\n")
print(len(rows), "crates;", sorted({l for _, _, l in found}))
