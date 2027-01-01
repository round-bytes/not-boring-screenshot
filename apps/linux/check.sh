#!/bin/bash
# Builds the app and tries it on a virtual X11 desktop. CI runs this too.
# It needs Xvfb, openbox, dbus-daemon and ImageMagick.
set -euo pipefail
cd "$(dirname "$0")"
cargo build --locked
APP="$(realpath "${CARGO_TARGET_DIR:-target}")/debug/openshot"
# A home of its own: nothing of the person who runs this is read or changed.
HOME="$(mktemp -d)"; export HOME XDG_DATA_HOME="$HOME/data" XDG_CONFIG_HOME="$HOME/config"
export DISPLAY=:77 XDG_SESSION_TYPE=x11 GSK_RENDERER=cairo
unset WAYLAND_DISPLAY
OUT="${CHECK_OUT:-$HOME}"; mkdir -p "$OUT"
fail() { echo "$1" >&2; import -window root "$OUT/desktop.png" || true; exit 1; }
DATA="$XDG_DATA_HOME/com.roundbytes.openshot"
CONFIG="$XDG_CONFIG_HOME/com.roundbytes.openshot"
# Open to everyone at first: the app has to close them. The first start's
# welcome would cover the desktop.
mkdir -p "$DATA" "$CONFIG"; chmod 755 "$DATA" "$CONFIG"
echo '{"hasCompletedOnboarding": true}' >"$CONFIG/settings.json"

Xvfb :77 -screen 0 1280x800x24 >/dev/null 2>&1 & trap 'kill $(jobs -p) 2>/dev/null || true' EXIT
sleep 1; openbox >/dev/null 2>&1 & sleep 1
convert -size 640x800 xc:'#3a6ea5' xc:'#e08e45' +append "$OUT/wallpaper.png"
# It ends with 1 even when it worked; the colours are checked below.
display -window root "$OUT/wallpaper.png" || true
export "$(dbus-daemon --session --fork --print-address | sed 's/^/DBUS_SESSION_BUS_ADDRESS=/')"

"$APP" >"$OUT/app.log" 2>&1 & RUNNING=$!
sleep 3
shots() { find "$DATA/history" -name capture.png 2>/dev/null | sort; }
for count in 1 2; do
  "$APP" capture-fullscreen
  for _ in {1..20}; do [[ "$(shots | wc -l)" -ge $count ]] && break; sleep 0.5; done
  # The card comes after the file.
  sleep 2
done
kill -0 $RUNNING 2>/dev/null || fail "the app ended: $(cat "$OUT/app.log")"
import -window root "$OUT/desktop.png"
[[ "$(shots | wc -l)" == 2 ]] || fail "expected 2 captures, found $(shots | wc -l): $(cat "$OUT/app.log")"

first="$(shots | head -1)"; cp "$first" "$OUT/capture.png"
[[ "$(convert "$first" -format '%wx%h' info:)" == 1280x800 ]] || fail "the capture is not as large as the screen"
# is <picture> <x,y> <colour>
is() {
  local found; found="$(convert "$1" -format "%[hex:p{$2}]" info:)"
  [[ "${found:0:6}" == "$3" ]] || fail "$1 at $2: expected $3, found $found"
}
is "$first" 100,100 3A6EA5; is "$first" 1180,100 E08E45
[[ "$(convert "$(shots | tail -1)" -unique-colors -format %w info:)" == 2 ]] || fail "something of ours is in the second capture"
# Cards are 210 x 150, 40 in from the left and from the foot, and 10 apart. The
# right half of each shows the right half of the desktop.
for y in 525 685; do is "$OUT/desktop.png" "200,$y" E08E45; is "$OUT/desktop.png" "90,$y" 3A6EA5; is "$OUT/desktop.png" "320,$y" 3A6EA5; done
is "$OUT/desktop.png" 200,380 3A6EA5
if timeout 10 "$APP" no-such-command 2>/dev/null; then fail "an unknown command passed"; fi
for folder in "$DATA" "$CONFIG"; do
  [[ "$(stat -c %a "$folder")" == 700 ]] || fail "other users can open $folder"
done
# KDE looks for this in the entry that names the running program.
if [[ ! -e /usr/share/applications/openshot.desktop ]]; then
  entry="$XDG_DATA_HOME/applications/openshot-links.desktop"
  grep -qF "Exec=\"$APP\"" "$entry" && grep -q '^X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1$' "$entry" || fail "KDE would not let the app capture"
fi
echo "Linux check passed"
