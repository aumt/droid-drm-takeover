#!/system/bin/sh
# Start the Android-side HIDL Bluetooth HAL -> kernel hci0 bridge.
BIN=/data/local/tmp/nx-bt-bridge
LOG=/data/local/tmp/nx_bt_bridge.log
PIDF=/data/local/tmp/nx_bt_bridge.pid
[ -x "$BIN" ] || { echo "missing $BIN"; exit 1; }
sh /data/local/tmp/nx_bt_bridge_stop.sh >/dev/null 2>&1
sleep 0.3
: > "$LOG"
nohup setsid "$BIN" > "$LOG" 2>&1 < /dev/null &
i=0
while [ $i -lt 40 ]; do
  if grep -q 'BRIDGE READY' "$LOG" 2>/dev/null; then
    P=$(pgrep -x nx-bt-bridge | head -1)
    [ -n "$P" ] && echo "$P" > "$PIDF"
    echo "nx-bt-bridge ready pid=${P:-?}"
    exit 0
  fi
  sleep 0.2
  i=$((i+1))
done
echo "nx-bt-bridge failed; log:"
cat "$LOG" 2>/dev/null
exit 1
