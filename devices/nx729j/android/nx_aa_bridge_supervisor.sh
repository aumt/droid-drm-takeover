#!/system/bin/sh
# Keep aa-bridge alive while enabled (DRM session active). Runs as root.
EN=/data/local/tmp/nx_aa_bridge.enable
PIDF=/data/local/tmp/nx_aa_bridge_supervisor.pid
echo $$ > "$PIDF"
while [ -f "$EN" ]; do
  PORT=44777 /data/local/tmp/aa-bridge
  sleep 0.5
done
rm -f "$PIDF"
