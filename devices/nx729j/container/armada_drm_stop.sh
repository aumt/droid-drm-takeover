#!/bin/bash
# Armada (Droidspaces) DRM takeover stop — run as root inside the Armada container.
set -u
LOG=/opt/nx-drm/logs
mkdir -p "$LOG"
exec >>"$LOG/stop.log" 2>&1
echo "=== $(date '+%F %T') armada-drm stop ==="

pkill -TERM -f '/opt/nx-drm/nx-keyd.py' 2>/dev/null || true
pkill -TERM -f '/opt/nx-drm/nx-power-menu.sh' 2>/dev/null || true
sleep 0.3
pkill -KILL -f '/opt/nx-drm/nx-keyd.py' 2>/dev/null || true
pkill -KILL -f '/opt/nx-drm/nx-power-menu.sh' 2>/dev/null || true
rm -f /run/nx-keyd.pid
pkill -TERM -u armada -f 'plasmashell|kded6|kactivitymanagerd|kwin_wayland|Xwayland|startplasma|armada-plasma-session' 2>/dev/null || true
sleep 0.5
pkill -KILL -u armada -f 'plasmashell|kded6|kactivitymanagerd|kwin_wayland|Xwayland|startplasma|armada-plasma-session' 2>/dev/null || true
pkill -TERM -f '/opt/nx-drm/kwinwrap_nx' 2>/dev/null || true
sleep 1
pkill -KILL -f '/opt/nx-drm/kwinwrap_nx' 2>/dev/null || true
pkill -f '/opt/nx-drm/nx_mock_logind.py' 2>/dev/null || true
[ -f /run/nx-sysbus.pid ] && kill "$(cat /run/nx-sysbus.pid)" 2>/dev/null || true
[ -f /run/user/1000/bus.pid ] && kill "$(cat /run/user/1000/bus.pid)" 2>/dev/null || true
sleep 0.5
rm -f /run/nx-sysbus.sock /run/user/1000/bus /run/user/1000/bus.pid \
      /run/user/1000/wayland-0 /run/user/1000/wayland-0.lock \
      /tmp/.X11-unix/X* 2>/dev/null
/opt/nx-drm/nx-audio-stop.sh || true
/opt/nx-drm/nxkms /dev/dri/card0 disable 2>&1 | tail -10
echo "=== stop done ==="
