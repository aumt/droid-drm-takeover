#!/system/bin/sh
DIR=${0%/*}
[ "$DIR" = "$0" ] && DIR=.
STATE=/data/local/tmp
mkdir -p "$STATE" 2>/dev/null || true
# Keep aa-bridge alive while enabled (DRM session active). Runs as root.
EN=$STATE/nx_aa_bridge.enable
PIDF=$STATE/nx_aa_bridge_supervisor.pid
echo $$ > "$PIDF"
while [ -f "$EN" ]; do
  PORT=44777 "$DIR/aa-bridge"
  sleep 0.5
done
rm -f "$PIDF"
