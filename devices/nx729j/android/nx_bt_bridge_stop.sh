#!/system/bin/sh
DIR=${0%/*}
[ "$DIR" = "$0" ] && DIR=.
STATE=/data/local/tmp
mkdir -p "$STATE" 2>/dev/null || true
# Stop the Android-side HIDL Bluetooth HAL bridge (closing pty unregisters hci0).
PIDF=$STATE/nx_bt_bridge.pid
if [ -f "$PIDF" ]; then
  P=$(cat "$PIDF" 2>/dev/null)
  if [ -n "$P" ] && [ "$(cat /proc/$P/comm 2>/dev/null)" = "nx-bt-bridge" ]; then
    kill -TERM "$P" 2>/dev/null
  fi
fi
for p in $(pgrep -x nx-bt-bridge 2>/dev/null); do
  kill -TERM "$p" 2>/dev/null
done
sleep 0.5
for p in $(pgrep -x nx-bt-bridge 2>/dev/null); do
  kill -KILL "$p" 2>/dev/null
done
rm -f "$PIDF"
exit 0
