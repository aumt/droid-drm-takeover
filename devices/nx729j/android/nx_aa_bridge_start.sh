#!/system/bin/sh
# Start the Android-side AAudio bridge (PCM sink for the Armada container).
LOG=/data/local/tmp/aa_bridge.log
EN=/data/local/tmp/nx_aa_bridge.enable
PIDF=/data/local/tmp/nx_aa_bridge_supervisor.pid
[ -x /data/local/tmp/aa-bridge ] || { echo "missing /data/local/tmp/aa-bridge"; exit 1; }
# clean previous
sh /data/local/tmp/nx_aa_bridge_stop.sh >/dev/null 2>&1
sleep 0.3
: > "$LOG"
touch "$EN"
nohup setsid sh /data/local/tmp/nx_aa_bridge_supervisor.sh >> "$LOG" 2>&1 < /dev/null &
i=0
while [ $i -lt 25 ]; do
  grep -q '^STREAM ' "$LOG" 2>/dev/null && break
  sleep 0.2
  i=$((i+1))
done
if grep -q '^STREAM ' "$LOG" 2>/dev/null; then
  # Belt-and-suspenders: explicitly select the loudspeaker TFA profile/amps.
  /system/bin/tinymix "TFA Profile" speaker >/dev/null 2>&1 || true
  /system/bin/tinymix "TFA_CHIP_SELECTOR" 0 >/dev/null 2>&1 || true
  echo "aa-bridge ready: $(grep '^STREAM ' "$LOG" | head -1)"
  exit 0
fi
echo "aa-bridge not ready; log:"
cat "$LOG" 2>/dev/null
exit 1
