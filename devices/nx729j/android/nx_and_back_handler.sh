#!/system/bin/sh
DIR=${0%/*}
[ "$DIR" = "$0" ] && DIR=.
STATE=/data/local/tmp
mkdir -p "$STATE" 2>/dev/null || true
# Triggered by a local TCP connection from the Armada container.
# First line is the command: back (default) | reboot | shutdown | logout | gamemode | desktop
LOG=$STATE/nx_and_back.log
CMD=$(head -n 1 2>/dev/null | tr -d '\r\n \t')
CMD=${CMD:-back}

# Important: detach stdin from the TCP socket (cmd/settings fail with
# "Failed transaction" when stdin is a socket).
exec < /dev/null >> "$LOG" 2>&1
echo "=== $(date) request cmd=$CMD ==="

# Serialize session-switch commands: the listener forks per connection and a
# double click on a shortcut used to launch two concurrent armada_gamemode_start
# runs, which made Steam exit with "already running" and fall back to desktop.
LOCK=$STATE/nx_and_back.lock
if ! mkdir "$LOCK" 2>/dev/null; then
  OLDPID=$(cat "$LOCK/pid" 2>/dev/null)
  if [ -n "$OLDPID" ] && kill -0 "$OLDPID" 2>/dev/null; then
    echo "busy (pid $OLDPID), ignoring cmd=$CMD"
    exit 0
  fi
  rm -rf "$LOCK"
  if ! mkdir "$LOCK" 2>/dev/null; then
    echo "cannot acquire lock, ignoring cmd=$CMD"
    exit 0
  fi
fi
echo $$ > "$LOCK/pid"
trap 'rm -rf "$LOCK"' 0

DS=/system/bin/droidspaces
[ -x "$DS" ] || DS=/data/local/Droidspaces/bin/droidspaces
[ -x "$DS" ] || DS=/vendor/bin/droidspaces
case "$CMD" in
  reboot)
    echo "power: reboot"
    timeout 8 "$DS" -n Armada run -- /opt/nx-drm/nx-stop-display.sh >> "$LOG" 2>&1 || true
    sleep 0.5
    setprop sys.powerctl reboot
    ;;
  shutdown)
    echo "power: shutdown"
    timeout 8 "$DS" -n Armada run -- /opt/nx-drm/nx-stop-display.sh >> "$LOG" 2>&1 || true
    sleep 0.5
    setprop sys.powerctl shutdown
    ;;
  logout)
    echo "logout: restarting Armada DRM session (Android stays frozen)"
    timeout 120 "$DS" -n Armada run -- sh -c \
      '/opt/nx-drm/armada_drm_stop.sh; sleep 1; /opt/nx-drm/armada_drm_start.sh' >> "$LOG" 2>&1
    echo "logout: session restarted rc=$?"
    ;;
  gamemode)
    echo "gamemode: switching Armada DRM session to Steam Game Mode"
    timeout 180 "$DS" -n Armada run -- /opt/nx-drm/armada_gamemode_start.sh >> "$LOG" 2>&1
    echo "gamemode: switch rc=$?"
    ;;
  desktop)
    echo "desktop: switching Armada DRM session to Plasma desktop"
    timeout 180 "$DS" -n Armada run -- sh -c \
      '/opt/nx-drm/nx-stop-display.sh; sleep 1; /opt/nx-drm/armada_drm_start.sh' >> "$LOG" 2>&1
    echo "desktop: switch rc=$?"
    ;;
  *)
    if [ "$CMD" != "back" ]; then
      echo "unknown cmd '$CMD', treating as back"
    fi
    # Stop Game Mode or Plasma/KWin DRM session inside the container.
    "$DS" -n Armada run -- /opt/nx-drm/nx-stop-display.sh
    sleep 1
    # Release the CRTC / return to Android userspace.
    sh "$DIR/nx_armada_drm_restore.sh"
    ;;
esac
echo "=== $(date) done ==="
