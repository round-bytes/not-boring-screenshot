#!/bin/bash
# Lints, builds and tries the app on a virtual X11 desktop. CI runs this too.
#   docker build -t nbs-linux - < apps/linux/Dockerfile
#   docker run --rm -v "$PWD:/repo" -v nbs-linux-target:/target nbs-linux ./check.sh
set -euo pipefail
cd "$(dirname "$0")"
cargo clippy --locked --all-targets -- -D warnings
cargo build --locked
APP="${CARGO_TARGET_DIR:-target}/debug/not-boring-screenshot"
HOME="$(mktemp -d)"; export HOME XDG_DATA_HOME="$HOME/data" DISPLAY=:77 GSK_RENDERER=cairo
OUT="${CHECK_OUT:-$HOME}"; mkdir -p "$OUT"
unset WAYLAND_DISPLAY
Xvfb :77 -screen 0 1280x800x24 >/dev/null 2>&1 & trap 'kill $(jobs -p) 2>/dev/null' EXIT
sleep 1; openbox >/dev/null 2>&1 & sleep 1
# Two colours, so a card's picture of the desktop differs from what is under it.
convert -size 640x800 xc:'#3a6ea5' xc:'#e08e45' +append "$OUT/wallpaper.png"
# It ends with 1 even when it worked; the colours are checked below.
display -window root "$OUT/wallpaper.png" || true
export "$(dbus-daemon --session --fork --print-address | sed 's/^/DBUS_SESSION_BUS_ADDRESS=/')"
"$APP" & sleep 2
"$APP" capture-display; sleep 2
"$APP" capture-display; sleep 2
import -window root "$OUT/desktop.png"
shots=("$XDG_DATA_HOME"/not-boring-screenshot/history/*/capture.png)
[[ ${#shots[@]} == 2 ]] || { echo "expected 2 captures, found ${#shots[@]}"; exit 1; }
[[ "$(convert "${shots[1]}" -unique-colors -format %w info:)" == 2 ]] || { echo "something of ours is in the second capture"; exit 1; }
# Cards are 210 x 150, 40 in from the left, 100 up from the foot and 10 apart.
# The right half of each shows the right half of the desktop.
is() {
  local found; found="$(convert "$OUT/desktop.png" -format "%[hex:p{$1}]" info:)"
  [[ "${found:0:6}" == "$2" ]] || { echo "at $1: expected $2, found $found"; exit 1; }
}
for y in 465 625; do is "240,$y" E08E45; is "50,$y" 3A6EA5; is "255,$y" 3A6EA5; done
for y in 385 545 705; do is "200,$y" 3A6EA5; done
if "$APP" no-such-command 2>/dev/null; then echo "an unknown command passed"; exit 1; fi
echo "Linux check passed"
