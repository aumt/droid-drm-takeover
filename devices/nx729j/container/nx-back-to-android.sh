#!/bin/bash
# "回到安卓" — request the Android host root listener to stop the Armada DRM
# session and restore SurfaceFlinger / composer / system_server.
# Optional argument: back (default) | reboot | shutdown | logout | gamemode | desktop
CMD="${1:-back}"
LOG="/tmp/nx-back-to-android-$(id -u).log"
mkdir -p /tmp
{
  echo "=== $(date '+%F %T') request command=$CMD ==="
  python3 - "$CMD" <<'PY'
import socket, sys
cmd = (sys.argv[1] if len(sys.argv) > 1 else "back").strip() or "back"
try:
    s = socket.create_connection(("127.0.0.1", 47890), timeout=3)
    s.sendall((cmd + "\n").encode())
    s.close()
    print("request sent to 127.0.0.1:47890: %s" % cmd)
except Exception as e:
    print("ERROR: cannot reach Android host listener: %s" % e)
    sys.exit(1)
PY
} >> "$LOG" 2>&1

rc=$?
if [ $rc -ne 0 ]; then
  msg="无法连接到 Android 宿主服务（127.0.0.1:47890），请确认 nx_and_back_listener 正在运行。"
  if command -v kdialog >/dev/null 2>&1; then
    kdialog --title "Android 宿主" --error "$msg" >/dev/null 2>&1 &
  elif command -v notify-send >/dev/null 2>&1; then
    notify-send -u critical "Android 宿主" "$msg" >/dev/null 2>&1 &
  fi
  exit 1
fi
exit 0
