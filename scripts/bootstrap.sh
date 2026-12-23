#!/bin/bash
# One-time setup after a fresh checkout: builds the Rust core, generates the
# Swift bindings, then generates the Xcode project. The core is built first
# because XcodeGen lists source files when it runs and the generated Swift
# bindings must already exist.
set -euo pipefail
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:/opt/homebrew/bin:$PATH"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

"$ROOT/scripts/build-core-macos.sh"

if [[ ! -f "$ROOT/apps/macos/Config/Local.xcconfig" ]]; then
  echo "note: apps/macos/Config/Local.xcconfig is missing; the app will be signed ad-hoc." >&2
  echo "      Copy Local.xcconfig.example and set your team ID (see README)." >&2
fi

cd "$ROOT/apps/macos"
xcodegen generate --spec project.yml
