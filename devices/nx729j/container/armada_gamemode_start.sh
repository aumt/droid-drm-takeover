#!/bin/bash
# Armada (Droidspaces) Steam Game Mode via gamescope DRM — run as root inside container.
# Prereq: Android SF/composer already stopped; this script stops the KWin/Plasma DRM session first.
set -u
LOG=/opt/nx-drm/logs
mkdir -p "$LOG"
exec >>"$LOG/gamemode_start.log" 2>&1
echo "=== $(date '+%F %T') armada-gamemode start ==="

# Keep the container's systemd-udevd from renaming host wlan0/p2p0 to wlp1s0.
mkdir -p /etc/udev/rules.d
[ -e /etc/udev/rules.d/80-net-setup-link.rules ] || ln -sf /dev/null /etc/udev/rules.d/80-net-setup-link.rules
udevadm control --reload 2>/dev/null || true

# 1) stop KDE DRM session if present
if pgrep -f '/opt/nx-drm/kwinwrap_nx' >/dev/null 2>&1 || pgrep -u armada -f 'kwin_wayland' >/dev/null 2>&1; then
  /opt/nx-drm/armada_drm_stop.sh
fi

# 2) clean previous gamemode leftovers
rm -f /run/nx-gamemode.run
pkill -TERM -f '/opt/nx-drm/nx-gamemode-supervisor.sh' 2>/dev/null || true
sleep 0.3
pkill -KILL -f '/opt/nx-drm/nx-gamemode-supervisor.sh' 2>/dev/null || true
pkill -TERM -u armada -f 'gamescope-session-plus|gamescope|steamwebhelper|steam_notif_daemon|mangoapp|steamrtarm64/steam|SteamLaunch' 2>/dev/null || true
sleep 1
pkill -KILL -u armada -f 'gamescope-session-plus|gamescope|steamwebhelper|steam_notif_daemon|mangoapp|steamrtarm64/steam|SteamLaunch' 2>/dev/null || true
[ -f /run/user/1000/bus.pid ] && kill "$(cat /run/user/1000/bus.pid)" 2>/dev/null || true
sleep 0.5
rm -rf /run/user/1000/wayland-* /run/user/1000/bus /run/user/1000/bus.pid \
       /run/user/1000/gamescope* /run/user/1000/gamescope-stats \
       /tmp/chimeraos-short-session-tracker /tmp/.X11-unix/X* 2>/dev/null

# 3) devices / udev records / permissions
# goodix_ts is a virtual input device with no i2c/spi parent, so gamescope's
# touch->connector association would return NULL and skip orientation-aware touch
# mapping. Mark it NX_TOUCH_INTERNAL=1; libnxdrm_shim.so (LD_PRELOAD) reports
# subsystem "i2c" for this device, so gamescope associates it with DSI-1 and
# follows its own current orientation dynamically.
mkdir -p /dev/dri /dev/input /run/udev/data /tmp/.X11-unix /run/user/1000
[ -c /dev/dri/card0 ] || mknod /dev/dri/card0 c 226 0 2>/dev/null || true
[ -c /dev/dri/renderD128 ] || mknod /dev/dri/renderD128 c 226 128 2>/dev/null || true
chmod 1777 /tmp/.X11-unix 2>/dev/null || true
chown 1000:1000 /run/user/1000
chmod 700 /run/user/1000
chmod 666 /dev/dri/card0 /dev/dri/renderD128 /dev/kgsl-3d0 /dev/dma_heap/system \
          /dev/dma_heap/qcom,system /dev/uinput /dev/uhid 2>/dev/null || true
/opt/nx-drm/nx-input-setup.sh
[ -f /run/nx-input.env ] && . /run/nx-input.env
printf 'Q:100\nE:DEVPATH=/devices/platform/soc/ae00000.qcom,mdss_mdp/drm/card0\nE:MAJOR=226\nE:MINOR=0\nE:SUBSYSTEM=drm\nE:DEVTYPE=drm_minor\nE:DEVNAME=dri/card0\nE:DRIVER=vmwgfx\nH:uaccess\nH:seat\n' > /run/udev/data/c226:0
printf 'Q:101\nE:DEVPATH=/devices/platform/soc/ae00000.qcom,mdss_mdp/drm/renderD128\nE:MAJOR=226\nE:MINOR=128\nE:SUBSYSTEM=drm\nE:DEVTYPE=drm_minor\nE:DEVNAME=dri/renderD128\nE:DRIVER=vmwgfx\nH:uaccess\nH:seat\n' > /run/udev/data/c226:128
TOUCH_EVENT="${NX_TOUCH_EVENT:-event8}"
TOUCH_NUM="${TOUCH_EVENT#event}"
TOUCH_MINOR=$((64 + TOUCH_NUM))
printf 'Q:100\nE:DEVPATH=/devices/virtual/input/input%s\nE:MAJOR=13\nE:MINOR=%s\nE:SUBSYSTEM=input\nE:DEVNAME=input/%s\nE:ID_INPUT=1\nE:ID_INPUT_TOUCH=1\nE:ID_INPUT_TOUCHSCREEN=1\nE:LIBINPUT_DEVICE_GROUP=11/6/15d9:goodix_ts\nE:NX_TOUCH_INTERNAL=1\nH:uaccess\nH:seat\n' \
  "$TOUCH_NUM" "$TOUCH_MINOR" "$TOUCH_EVENT" > "/run/udev/data/c13:$TOUCH_MINOR"
chmod -R a+rX /run/udev

# 4) user session bus
setsid runuser -u armada -- env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/var/home/armada USER=armada LOGNAME=armada \
  XDG_RUNTIME_DIR=/run/user/1000 dbus-daemon --session --address=unix:path=/run/user/1000/bus --fork --print-pid \
  > /run/user/1000/bus.pid 2> "$LOG/gm_sessbus.log" < /dev/null
for i in $(seq 1 30); do [ -S /run/user/1000/bus ] && break; sleep 0.2; done
chmod 666 /run/user/1000/bus 2>/dev/null || true

# 4b) container audio: PipeWire/Pulse null sink -> Android aa-bridge
/opt/nx-drm/nx-audio-start.sh || true

# 5) launch gamescope-session-plus steam as armada
rm -f "$LOG/gamemode.log"
# Follow the rotation configured in Plasma/KWin for DSI-1 (kwinoutputconfig.json).
# Default to "right" (the original NX729J landscape orientation) when no config exists.
GM_ORIENTATION="$(NX_GM_ORIENTATION="${NX_GM_ORIENTATION:-}" python3 - <<'PY'
import json, os
p = "/var/home/armada/.config/kwinoutputconfig.json"
out = "right"
try:
    data = json.load(open(p, encoding="utf-8"))
    transform = None
    for group in data:
        for o in group.get("data", []):
            if o.get("connectorName") == "DSI-1":
                transform = o.get("transform")
    out = {
        "Rotated270": "right",
        "Rotated90": "left",
        "Rotated180": "upsidedown",
        "Normal": "normal",
    }.get(transform, "right")
except Exception:
    pass
print(os.environ.get("NX_GM_ORIENTATION") or out)
PY
)" || GM_ORIENTATION=right
echo "desktop DSI-1 rotation -> gamescope ORIENTATION=$GM_ORIENTATION"
GMENV="PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/var/home/armada USER=armada LOGNAME=armada \
XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
LANG=zh_CN.UTF-8 LC_ALL=zh_CN.UTF-8 LANGUAGE=zh_CN:zh \
XDG_CURRENT_DESKTOP=gamescope XDG_SESSION_DESKTOP=gamescope DESKTOP_SESSION=gamescope XDG_SESSION_TYPE=wayland \
GAMESCOPE_BIN=/opt/nx-drm/gamescope_wrap LIBSEAT_BACKEND=noop \
BACKEND=drm OUTPUT_CONNECTOR=DSI-1 ORIENTATION=$GM_ORIENTATION FORCE_COMPOSITION_ROTATION=1 \
FD_DEV_FEATURES=enable_tp_ubwc_flag_hint=1"
/opt/nx-drm/nx-steam-webhelper-fix.sh >> "$LOG/gamemode_start.log" 2>&1 || true
printf '%s\n' "$GMENV" > /run/nx-gamemode.env
chmod 600 /run/nx-gamemode.env
rm -f "$LOG/gamemode_supervisor.log"
nohup setsid /opt/nx-drm/nx-gamemode-supervisor.sh >/dev/null 2>&1 < /dev/null &
rm -f "$LOG/input-watch.log"
nohup setsid /opt/nx-drm/nx-input-watch.sh > "$LOG/input-watch.log" 2>&1 < /dev/null &

for i in $(seq 1 60); do pgrep -u armada -x gamescope >/dev/null 2>&1 && break; sleep 0.5; done
sleep 12
echo 1000 > /sys/class/backlight/panel0-backlight/brightness 2>/dev/null || true
# Bring up hci0 from the Android-host Bluetooth bridge (if present).
nohup setsid /opt/nx-drm/nx-bt-up.sh > /dev/null 2>&1 < /dev/null &
echo "=== status ==="
ps -eo pid,user,args | grep -E 'gamescope|steam|Steam|mangoapp|gamescope-session' | grep -v grep | head -20
echo "=== gamemode.log ==="
tail -60 "$LOG/gamemode.log" 2>/dev/null
echo "=== drm ==="
/opt/nx-drm/nxprobe /dev/dri/card0 2>&1 | grep -E 'connector 65|crtc 176|plane 87:' | head -4
echo "=== done ==="
