#!/bin/bash
# Long-press power menu for the Armada DRM session (runs as armada).
LOG=/tmp/nx-power-menu.log
echo "=== $(date '+%F %T') power menu ===" >> "$LOG"

out=$(mktemp /tmp/nx-power-menu.XXXXXX)
/usr/bin/python3 /opt/nx-drm/nx-power-menu.py > "$out" 2>>"$LOG" &
KPID=$!

cleanup() {
  kill -TERM "$KPID" 2>/dev/null || true
  rm -f "$out"
}
trap 'cleanup; exit 0' TERM INT
trap cleanup EXIT

wait "$KPID"
rc=$?
choice=$(tr -d '\r\n ' < "$out" 2>/dev/null)
echo "python-menu rc=$rc choice=$choice" >> "$LOG"

case "$choice" in
  exit)
    /opt/nx-drm/nx-back-to-android.sh back
    ;;
  logout)
    /opt/nx-drm/nx-back-to-android.sh logout
    ;;
  reboot)
    /opt/nx-drm/nx-back-to-android.sh reboot
    ;;
  shutdown)
    /opt/nx-drm/nx-back-to-android.sh shutdown
    ;;
  *)
    echo "cancelled" >> "$LOG"
    ;;
esac
