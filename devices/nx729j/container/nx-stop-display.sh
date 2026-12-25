#!/bin/bash
# Stop whichever Armada display session is running (Game Mode or Plasma/KWin DRM).
set -u
LOG=/opt/nx-drm/logs
mkdir -p "$LOG"
exec >> "$LOG/stop_display.log" 2>&1
echo "=== $(date '+%F %T') nx-stop-display ==="

if [ -f /run/nx-gamemode.run ] || pgrep -f '/opt/nx-drm/nx-gamemode-supervisor.sh' >/dev/null 2>&1 || \
   pgrep -u armada -x gamescope >/dev/null 2>&1; then
  echo "detected gamescope session"
  /opt/nx-drm/armada_gamemode_stop.sh
else
  echo "detected Plasma/KWin session (or nothing running)"
  /opt/nx-drm/armada_drm_stop.sh
fi
echo "=== done ==="
