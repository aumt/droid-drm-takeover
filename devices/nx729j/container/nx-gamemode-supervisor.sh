#!/bin/bash
# Supervise gamescope-session-plus steam. Restarting Steam from the Game Mode UI
# shuts down the client and exits gamescope-session-plus, which normally relies on
# a session manager to relaunch it. Keep a small supervisor so the display comes
# back instead of leaving a black screen.
set -u
LOG=/opt/nx-drm/logs
RUN=/run/nx-gamemode.run
ENVF=/run/nx-gamemode.env
mkdir -p "$LOG"
touch "$RUN"
echo $$ > /run/nx-armada-gamemode.pid
while [ -f "$RUN" ]; do
  if [ ! -f "$ENVF" ]; then
    sleep 1
    continue
  fi
  GMENV=""
  IFS= read -r GMENV < "$ENVF" || true
  echo "=== $(date '+%F %T') gamemode session start ===" >> "$LOG/gamemode_supervisor.log"
  /opt/nx-drm/nx-steam-webhelper-fix.sh >> "$LOG/gamemode_start.log" 2>&1 || true
  runuser -u armada -- env -i $GMENV /usr/share/gamescope-session-plus/gamescope-session-plus steam >> "$LOG/gamemode.log" 2>&1 < /dev/null
  rc=$?
  echo "=== $(date '+%F %T') gamemode session exited rc=$rc ===" >> "$LOG/gamemode_supervisor.log"
  [ -f "$RUN" ] || break
  sleep 2
done
rm -f /run/nx-armada-gamemode.pid /run/nx-gamemode.env
