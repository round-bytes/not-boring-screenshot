#!/bin/sh
# Starts a small desktop on display :1 of the test machine, with a window to
# capture. PANEL=1 adds a panel with a tray; DPI=192 gives a screen of two pixels to a point.
set -e
ulimit -c 0
export DISPLAY=:1
pkill Xvfb 2>/dev/null || true
sleep 0.5
rm -f /tmp/.X1-lock
SIZE=${SIZE:-1440x900}
Xvfb :1 -screen 0 "${SIZE}x24" -dpi "${DPI:-96}" >/tmp/x.log 2>&1 &
sleep 1
eval "$(dbus-launch --sh-syntax)"
echo "export DISPLAY=:1 DBUS_SESSION_BUS_ADDRESS='$DBUS_SESSION_BUS_ADDRESS' XDG_SESSION_TYPE=x11 XDG_CURRENT_DESKTOP=XFCE" > /tmp/desktop.env
printf 'test' | gnome-keyring-daemon --unlock --components=secrets >/dev/null 2>&1 || true
python3 - <<'P'
from PIL import Image
w, h = 1440, 900
im = Image.new("RGB", (w, h))
im.putdata([(40 + x * 60 // w, 70 + y * 60 // h, 120 + (x + y) * 90 // (w + h)) for y in range(h) for x in range(w)])
im.save("/tmp/wall.png")
P
xfconf-query -c xfwm4 -p /general/use_compositing -n -t bool -s true
xfconf-query -c xfce4-desktop -p /backdrop/screen0/monitorscreen/workspace0/last-image -n -t string -s /tmp/wall.png
xfconf-query -c xfce4-desktop -p /backdrop/screen0/monitorscreen/workspace0/image-style -n -t int -s 5
xfwm4 --compositor=on >/tmp/wm.log 2>&1 &
xfdesktop >/tmp/xfdesktop.log 2>&1 &
[ -z "$PANEL" ] || xfce4-panel >/tmp/panel.log 2>&1 &
sleep 2
xterm -fa 'DejaVu Sans Mono' -fs 14 -geometry 70x20+320+160 -bg white -fg black -T 'Quarterly notes' -e sh -c 'i=1; while [ $i -le 60 ]; do echo "Line $i of the quarterly notes on the desktop"; i=$((i+1)); done; sleep 100000' &
sleep 1
