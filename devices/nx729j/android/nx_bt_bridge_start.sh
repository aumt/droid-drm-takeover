#!/system/bin/sh
DIR=${0%/*}
[ "$DIR" = "$0" ] && DIR=.
STATE=/data/local/tmp
mkdir -p "$STATE" 2>/dev/null || true
# Start the Android-side HIDL Bluetooth HAL -> kernel hci0 bridge.
SRC="$DIR/nx-bt-bridge"
[ -f "$SRC" ] || { echo "missing $SRC"; exit 1; }
# Android only gives the linker "unrestricted" namespace (needed to dlopen
# /vendor/lib64/libbt-hidlclient.so) to executables under /data/local/tmp.
# Keep the canonical binary in the module and stage a runtime copy on demand.
RUNTIME_DIR=/data/local/tmp/nx_enter_drm_runtime
mkdir -p "$RUNTIME_DIR" || { echo "cannot create $RUNTIME_DIR"; exit 1; }
cp -f "$SRC" "$RUNTIME_DIR/nx-bt-bridge" || { echo "cannot stage bridge binary"; exit 1; }
chmod 755 "$RUNTIME_DIR/nx-bt-bridge"
BIN="$RUNTIME_DIR/nx-bt-bridge"
LOG=$STATE/nx_bt_bridge.log
PIDF=$STATE/nx_bt_bridge.pid
[ -x "$BIN" ] || { echo "missing $BIN"; exit 1; }
sh "$DIR/nx_bt_bridge_stop.sh" >/dev/null 2>&1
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
