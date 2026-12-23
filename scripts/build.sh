#!/bin/bash
# Builds the app (Debug) and prints the path to the .app bundle.
set -euo pipefail
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:/opt/homebrew/bin:$PATH"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [[ ! -d apps/macos/NotBoringScreenshot.xcodeproj || ! -f apps/macos/Generated/nbs_ffi.swift ]]; then
  scripts/bootstrap.sh
else
  # XcodeGen lists source files when it runs; regenerate so new files are
  # picked up. The cache makes this a no-op when nothing changed.
  (cd apps/macos && xcodegen generate --spec project.yml --use-cache --quiet)
fi

LOG="$(mktemp)"
trap 'rm -f "$LOG"' EXIT
if ! xcodebuild build \
    -project apps/macos/NotBoringScreenshot.xcodeproj \
    -scheme NotBoringScreenshot \
    -configuration Debug \
    -destination 'platform=macOS' \
    -derivedDataPath apps/macos/.derived >"$LOG" 2>&1; then
  grep -E "error:|warning: .*Swift|BUILD FAILED" "$LOG" | head -50 || true
  tail -20 "$LOG"
  exit 1
fi
grep -E "^\*\* BUILD" "$LOG" || true
echo "$ROOT/apps/macos/.derived/Build/Products/Debug/NotBoringScreenshot.app"
