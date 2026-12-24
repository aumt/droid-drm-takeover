#!/bin/bash
# Armada (Droidspaces) DRM takeover start — run as root inside the Armada container.
# Prereq: Android surfaceflinger + vendor display composer already stopped from host adb.
set -u
LOG=/opt/nx-drm/logs
mkdir -p "$LOG"
exec >>"$LOG/start.log" 2>&1
echo "=== $(date '+%F %T') armada-drm start ==="

# Keep the container's systemd-udevd from renaming host wlan0/p2p0 to wlp1s0
# (container shares the host netns; a rename breaks Android WiFi).
mkdir -p /etc/udev/rules.d
[ -e /etc/udev/rules.d/80-net-setup-link.rules ] || ln -sf /dev/null /etc/udev/rules.d/80-net-setup-link.rules
udevadm control --reload 2>/dev/null || true

# 1) stop SDDM / any previous session and mask SDDM in this Droidspaces rootfs
systemctl stop sddm.service 2>/dev/null || true
systemctl mask sddm.service >/dev/null 2>&1 || true
pkill -9 -f '/usr/bin/sddm|sddm-helper' 2>/dev/null || true

pkill -TERM -u armada -f 'kwin_wayland|plasmashell|kded6|kactivitymanagerd|Xwayland|startplasma|armada-plasma-session' 2>/dev/null || true
sleep 0.5
pkill -KILL -u armada -f 'kwin_wayland|plasmashell|kded6|kactivitymanagerd|Xwayland|startplasma|armada-plasma-session' 2>/dev/null || true
pkill -9 -f '/opt/nx-drm/kwinwrap_nx' 2>/dev/null || true
pkill -TERM -f '/opt/nx-drm/nx-keyd.py' 2>/dev/null || true
pkill -f '/opt/nx-drm/nx-power-menu.sh' 2>/dev/null || true
pkill -f '/opt/nx-drm/nx_mock_logind.py' 2>/dev/null || true
[ -f /run/nx-sysbus.pid ] && kill "$(cat /run/nx-sysbus.pid)" 2>/dev/null || true
[ -f /run/user/1000/bus.pid ] && kill "$(cat /run/user/1000/bus.pid)" 2>/dev/null || true
sleep 0.5
rm -f /run/nx-sysbus.sock /run/user/1000/bus /run/user/1000/bus.pid \
      /run/user/1000/wayland-0 /run/user/1000/wayland-0.lock \
      /tmp/.X11-unix/X* 2>/dev/null

# 2) device nodes + synthetic udev records for KWin/libinput
mkdir -p /dev/dri /dev/input /run/udev/data /tmp/.X11-unix
[ -c /dev/dri/card0 ] || mknod /dev/dri/card0 c 226 0 2>/dev/null || true
[ -c /dev/dri/renderD128 ] || mknod /dev/dri/renderD128 c 226 128 2>/dev/null || true
chmod 1777 /tmp/.X11-unix 2>/dev/null || true
chmod 666 /dev/dri/card0 /dev/dri/renderD128 /dev/kgsl-3d0 2>/dev/null || true
# Input event numbers change across Android reboots; discover them from /sys.
/opt/nx-drm/nx-input-setup.sh
[ -f /run/nx-input.env ] && . /run/nx-input.env
mkdir -p /dev/dma_heap
[ -c /dev/dma_heap/system ] || mknod /dev/dma_heap/system c 249 1 2>/dev/null || true
[ -c /dev/dma_heap/qcom,system ] || mknod /dev/dma_heap/qcom,system c 249 0 2>/dev/null || true
chmod 666 /dev/dma_heap/system /dev/dma_heap/qcom,system 2>/dev/null || true
printf 'Q:100\nE:DEVPATH=/devices/platform/soc/ae00000.qcom,mdss_mdp/drm/card0\nE:MAJOR=226\nE:MINOR=0\nE:SUBSYSTEM=drm\nE:DEVTYPE=drm_minor\nE:DEVNAME=dri/card0\nE:DRIVER=vmwgfx\nH:uaccess\nH:seat\n' > /run/udev/data/c226:0
printf 'Q:101\nE:DEVPATH=/devices/platform/soc/ae00000.qcom,mdss_mdp/drm/renderD128\nE:MAJOR=226\nE:MINOR=128\nE:SUBSYSTEM=drm\nE:DEVTYPE=drm_minor\nE:DEVNAME=dri/renderD128\nE:DRIVER=vmwgfx\nH:uaccess\nH:seat\n' > /run/udev/data/c226:128
TOUCH_EVENT="${NX_TOUCH_EVENT:-event8}"
TOUCH_NUM="${TOUCH_EVENT#event}"
TOUCH_MINOR=$((64 + TOUCH_NUM))
printf 'Q:100\nE:DEVPATH=/devices/virtual/input/input%s\nE:MAJOR=13\nE:MINOR=%s\nE:SUBSYSTEM=input\nE:DEVNAME=input/%s\nE:ID_INPUT=1\nE:ID_INPUT_TOUCH=1\nE:ID_INPUT_TOUCHSCREEN=1\nE:LIBINPUT_DEVICE_GROUP=11/6/15d9:goodix_ts\nH:uaccess\nH:seat\n' \
  "$TOUCH_NUM" "$TOUCH_MINOR" "$TOUCH_EVENT" > "/run/udev/data/c13:$TOUCH_MINOR"
chmod -R a+rX /run/udev

# 3) private system bus + mock logind
dbus-daemon --config-file=/opt/nx-drm/nx-sysbus.conf --fork --print-pid > /run/nx-sysbus.pid
chmod 777 /run/nx-sysbus.sock
sleep 0.3
nohup python3 /opt/nx-drm/nx_mock_logind.py unix:path=/run/nx-sysbus.sock > "$LOG/mock.log" 2>&1 < /dev/null &
sleep 0.8

# 4) runtime + session bus as armada
mkdir -p /run/user/1000
chown 1000:1000 /run/user/1000
chmod 700 /run/user/1000
setsid runuser -u armada -- env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/var/home/armada USER=armada LOGNAME=armada \
  XDG_RUNTIME_DIR=/run/user/1000 dbus-daemon --session --address=unix:path=/run/user/1000/bus --fork --print-pid \
  > /run/user/1000/bus.pid 2> "$LOG/sessbus.log" < /dev/null
for i in $(seq 1 30); do [ -S /run/user/1000/bus ] && break; sleep 0.2; done
chmod 666 /run/user/1000/bus 2>/dev/null || true

# 4b) container audio: PipeWire/Pulse null sink -> Android aa-bridge
/opt/nx-drm/nx-audio-start.sh || true

# Write KDE configs before KWin starts (KWin caches global shortcuts at startup).
CFGENV="PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/var/home/armada USER=armada LOGNAME=armada XDG_RUNTIME_DIR=/run/user/1000"
# nx-keyd owns the hardware Volume Up/Down keys (2% step + chord suppression for
# Power+VolumeDown screenshots). Disable Plasma's kmix volume global shortcuts so
# Plasma does not also adjust volume / show its OSD when the chord is pressed.
runuser -u armada -- env -i $CFGENV /usr/bin/kwriteconfig6 --file plasmaparc --group General --key VolumeStep 2 >/dev/null 2>&1 || true
runuser -u armada -- env -i $CFGENV /usr/bin/kwriteconfig6 --file plasmaparc --group General --key RaiseMaximumVolume true >/dev/null 2>&1 || true
for k in decrease_volume increase_volume decrease_volume_small increase_volume_small; do
  runuser -u armada -- env -i $CFGENV /usr/bin/kwriteconfig6 --file kglobalshortcutsrc --group kmix --key "$k" none,none,disabled >/dev/null 2>&1 || true
done

# 5) KWin DRM + Xwayland via kwinwrap_nx
rm -f "$LOG/kwinwrap.log" "$LOG/kwin.log" "$LOG/kactivity.log" "$LOG/kded.log" "$LOG/plasma.log"
env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/var/home/armada USER=armada LOGNAME=armada \
  XDG_RUNTIME_DIR=/run/user/1000 \
  KWINWRAP_HIJACK=1 KWINWRAP_NATIVE=1 KWINWRAP_FILTER=1 \
  KWINWRAP_UID=1000 KWINWRAP_GID=1000 KWINWRAP_USER=armada \
  KWINWRAP_GROUPS="$(id -G armada | tr ' ' ',')" \
  nohup /opt/nx-drm/kwinwrap_nx --out "$LOG/kwinwrap.log" -- \
    env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/var/home/armada USER=armada LOGNAME=armada \
      XDG_RUNTIME_DIR=/run/user/1000 \
      DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
      DBUS_SYSTEM_BUS_ADDRESS=unix:path=/run/nx-sysbus.sock \
      XDG_SESSION_ID=c1 XDG_MENU_PREFIX=plasma- \
      XDG_CURRENT_DESKTOP=KDE XDG_SESSION_DESKTOP=KDE \
      KDE_FULL_SESSION=true KDE_SESSION_VERSION=6 XDG_SESSION_TYPE=wayland DESKTOP_SESSION=plasma \
      LANG=zh_CN.UTF-8 LC_ALL=zh_CN.UTF-8 LANGUAGE=zh_CN:zh QT_QPA_PLATFORM=wayland \
      MESA_LOADER_DRIVER_OVERRIDE=kgsl GALLIUM_DRIVER=kgsl FD_FORCE_KGSL=1 \
      KWIN_DRM_DEVICES=/dev/dri/card0 \
      /usr/sbin/kwin_wayland --drm --xwayland --socket wayland-0 > "$LOG/kwin.log" 2>&1 < /dev/null &
echo $! > /run/nx-drm-kwin.pid

for i in $(seq 1 75); do [ -S /run/user/1000/wayland-0 ] && break; sleep 0.2; done
XDISP=""
for i in $(seq 1 75); do
  for s in /tmp/.X11-unix/X*; do
    if [ -S "$s" ]; then XDISP=":${s##*X}"; break 2; fi
  done
  sleep 0.2
done
echo "XDISP=$XDISP"

if [ ! -S /run/user/1000/wayland-0 ]; then
  echo "KWin failed to create wayland-0; kwin.log:"
  tail -30 "$LOG/kwin.log" 2>/dev/null
  exit 1
fi

# 6) Plasma session components as armada on the same session bus
PLENV="PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/var/home/armada USER=armada LOGNAME=armada XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus WAYLAND_DISPLAY=wayland-0 DISPLAY=$XDISP XDG_CURRENT_DESKTOP=KDE XDG_SESSION_DESKTOP=KDE KDE_FULL_SESSION=true KDE_SESSION_VERSION=6 XDG_SESSION_TYPE=wayland DESKTOP_SESSION=plasma LANG=zh_CN.UTF-8 LC_ALL=zh_CN.UTF-8 LANGUAGE=zh_CN:zh QT_QPA_PLATFORM=wayland XDG_MENU_PREFIX=plasma- MESA_LOADER_DRIVER_OVERRIDE=kgsl GALLIUM_DRIVER=kgsl FD_FORCE_KGSL=1"

nohup setsid runuser -u armada -- env -i $PLENV /usr/libexec/kactivitymanagerd > "$LOG/kactivity.log" 2>&1 < /dev/null &
sleep 1
nohup setsid runuser -u armada -- env -i $PLENV /usr/bin/kded6 > "$LOG/kded.log" 2>&1 < /dev/null &
sleep 1
nohup setsid runuser -u armada -- env -i $PLENV /usr/bin/plasmashell --no-respawn > "$LOG/plasma.log" 2>&1 < /dev/null &
sleep 3
# Ensure the native Plasma battery applet is on the panel (reads UPower via the
# container's real system bus; no PowerDevil/floating overlay needed).
runuser -u armada -- env -i $PLENV /opt/nx-drm/nx-ensure-battery-applet.sh >> "$LOG/battery-applet.log" 2>&1 || true

echo 1000 > /sys/class/backlight/panel0-backlight/brightness 2>/dev/null || true

# 7) hardware key daemon (volume 2% step, power short/long, power+vol-down screenshot)
rm -f "$LOG/keys.log"
nohup setsid runuser -u armada -- env -i $PLENV /usr/bin/python3 /opt/nx-drm/nx-keyd.py > "$LOG/keys.log" 2>&1 < /dev/null &
echo $! > /run/nx-keyd.pid
sleep 0.5

# 7b) bring up hci0 provided by the Android-host nx-bt-bridge (wait/power on)
nohup setsid /opt/nx-drm/nx-bt-up.sh > /dev/null 2>&1 < /dev/null &

echo "=== status ==="
ps -eo pid,user,args | grep -E 'kwin_wayland|kwinwrap_nx|plasmashell|kded6|kactivity|Xwayland|sddm' | grep -v grep
echo "=== kwin log ==="; tail -20 "$LOG/kwin.log" 2>/dev/null
echo "=== plasma log ==="; tail -10 "$LOG/plasma.log" 2>/dev/null
/opt/nx-drm/nxprobe /dev/dri/card0 2>&1 | grep -E 'connector 65|crtc 176|plane 87:' | head -4
echo "=== done ==="
