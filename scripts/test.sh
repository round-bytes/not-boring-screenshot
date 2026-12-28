#!/bin/bash
# Usage:
#   scripts/test.sh core             cargo test --workspace in core/
#   scripts/test.sh app [TestClass]  XCTest, optionally a single test class
set -euo pipefail
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:/opt/homebrew/bin:$PATH"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

case "${1:-}" in
  core)
    cd core
    cargo test --workspace
    ;;
  app)
    if [[ ! -d apps/macos/NotBoringScreenshot.xcodeproj || ! -f apps/macos/Generated/nbs_ffi.swift ]]; then
      scripts/bootstrap.sh
    else
      # XcodeGen lists source files when it runs; regenerate so new files are
      # picked up. The cache makes this a no-op when nothing changed.
      (cd apps/macos && xcodegen generate --spec project.yml --use-cache --quiet)
    fi
    only=()
    if [[ -n "${2:-}" ]]; then
      only=(-only-testing:"NotBoringScreenshotTests/$2")
    fi
    LOG="$(mktemp)"
    trap 'rm -f "$LOG"' EXIT
    status=0
    # A test that waits for ever fails after its allowance instead of
    # holding up the whole run.
    xcodebuild test \
      -project apps/macos/NotBoringScreenshot.xcodeproj \
      -scheme NotBoringScreenshot \
      -destination 'platform=macOS' \
      -derivedDataPath apps/macos/.derived \
      -test-timeouts-enabled YES \
      -default-test-execution-time-allowance 120 \
      ${only[@]+"${only[@]}"} >"$LOG" 2>&1 || status=$?
    grep -E "error:|Test Case .*(passed|failed)|Executed [0-9]+ test|\*\* TEST" "$LOG" || true
    if [[ $status -ne 0 ]]; then
      echo "--- last lines of xcodebuild output ---"
      tail -25 "$LOG"
    fi
    exit $status
    ;;
  *)
    echo "usage: $0 core | app [TestClass]" >&2
    exit 2
    ;;
esac
