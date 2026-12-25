#!/bin/bash
# Stop Armada Steam Game Mode (gamescope) — run as root inside container.
set -u
LOG=/opt/nx-drm/logs
mkdir -p "$LOG"
exec >>"$LOG/gamemode_stop.log" 2>&1
echo "=== $(date '+%F %T') armada-gamemode stop ==="

rm -f /run/nx-gamemode.run
pkill -TERM -f '/opt/nx-drm/nx-input-watch.sh' 2>/dev/null || true
pkill -TERM -f '/opt/nx-drm/nx-gamemode-supervisor.sh' 2>/dev/null || true
[ -f /run/nx-armada-gamemode.pid ] && kill -TERM "$(cat /run/nx-armada-gamemode.pid)" 2>/dev/null || true
pkill -TERM -u armada -f 'gamescope-session-plus|gamescope|steamwebhelper|steam_notif_daemon|mangoapp|steamrtarm64/steam|SteamLaunch' 2>/dev/null || true
sleep 2
pkill -KILL -u armada -f 'gamescope-session-plus|gamescope|steamwebhelper|steam_notif_daemon|mangoapp|steamrtarm64/steam|SteamLaunch' 2>/dev/null || true
[ -f /run/nx-armada-gamemode.pid ] && kill -9 "$(cat /run/nx-armada-gamemode.pid)" 2>/dev/null || true
[ -f /run/user/1000/bus.pid ] && kill "$(cat /run/user/1000/bus.pid)" 2>/dev/null || true
sleep 0.5
rm -f /run/user/1000/bus /run/user/1000/bus.pid /run/user/1000/wayland-0 /run/user/1000/wayland-0.lock \
      /run/nx-gamemode.env /run/nx-armada-gamemode.pid \
      /tmp/chimeraos-short-session-tracker /tmp/.X11-unix/X* 2>/dev/null
/opt/nx-drm/nx-audio-stop.sh || true
/opt/nx-drm/nxkms /dev/dri/card0 disable 2>&1 | tail -10
echo "=== stop done ==="
