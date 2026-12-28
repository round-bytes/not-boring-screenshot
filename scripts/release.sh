#!/bin/bash
# Builds a signed, notarized release and prints the path to its zip.
#
# Needs an Apple Developer ID. Set:
#   NBS_SIGN_IDENTITY   "Developer ID Application: Name (TEAMID)"
#   NBS_TEAM_ID         the ten-character team ID
#   NBS_NOTARY_PROFILE  a keychain profile made once with
#                       `xcrun notarytool store-credentials <name>`
# No password or key is read by this script or kept in the repository.
set -euo pipefail
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:/opt/homebrew/bin:$PATH"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

for name in NBS_SIGN_IDENTITY NBS_TEAM_ID NBS_NOTARY_PROFILE; do
  if [[ -z "${!name:-}" ]]; then
    echo "release: set $name (see the top of $0)" >&2
    exit 2
  fi
done

scripts/bootstrap.sh
OUT="apps/macos/.derived/release"
rm -rf "$OUT"
mkdir -p "$OUT"

xcodebuild build \
  -project apps/macos/NotBoringScreenshot.xcodeproj \
  -scheme NotBoringScreenshot \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath apps/macos/.derived \
  CONFIGURATION_BUILD_DIR="$ROOT/$OUT" \
  CODE_SIGN_IDENTITY="$NBS_SIGN_IDENTITY" \
  DEVELOPMENT_TEAM="$NBS_TEAM_ID" \
  OTHER_CODE_SIGN_FLAGS=--timestamp \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO

APP="$OUT/NotBoringScreenshot.app"
codesign --verify --deep --strict "$APP"
ZIP="$OUT/NotBoringScreenshot.zip"
ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$NBS_NOTARY_PROFILE" --wait
xcrun stapler staple "$APP"
# Again, so that the zip holds the stapled app.
rm "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
echo "$ROOT/$ZIP"
