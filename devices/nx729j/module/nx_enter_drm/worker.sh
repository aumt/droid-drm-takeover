#!/system/bin/sh
# Background worker: prepare container devices, freeze Android display stack,
# then start Plasma DRM in Armada.
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=.
HELPER_DIR="$MODDIR/android"
STATE=/data/local/tmp
mkdir -p "$STATE" 2>/dev/null || true
LOG=$STATE/nx_enter_drm.log
LOCK=$STATE/nx_enter_drm.lock
DS=/system/bin/droidspaces
[ -x "$DS" ] || DS=/data/local/Droidspaces/bin/droidspaces
[ -x "$DS" ] || DS=/vendor/bin/droidspaces
exec >> "$LOG" 2>&1
echo "=== $(date) nx_enter_drm worker begin ==="

# Ensure required device nodes exist inside the container even on a fresh
# Droidspaces container (DRM card0/renderD128, touchscreen event8).
timeout 10 "$DS" -n Armada run -- sh -c '
mkdir -p /dev/dri /dev/input
[ -c /dev/dri/card0 ] || mknod /dev/dri/card0 c 226 0
[ -c /dev/dri/renderD128 ] || mknod /dev/dri/renderD128 c 226 128
[ -c /dev/input/event8 ] || mknod /dev/input/event8 c 13 72
chmod 666 /dev/dri/card0 /dev/dri/renderD128 /dev/input/event8 2>/dev/null
ls -l /dev/dri/card0 /dev/input/event8
'

# Optional: prepare kernel-readable BT firmware path if the helper is shipped.
if [ -x "$HELPER_DIR/bt_fw_setup.sh" ]; then
    "$HELPER_DIR/bt_fw_setup.sh"
fi

# Starts the "Back to Android" listener, freezes system_server, stops SF/composer.
sh "$HELPER_DIR/nx_armada_drm_prep.sh"

# Start Plasma/KWin DRM session inside the Armada container.
timeout 90 "$DS" -n Armada run -- /opt/nx-drm/armada_drm_start.sh
RC=$?
echo "nx_enter_drm worker start rc=$RC $(date)"

if [ "$RC" -ne 0 ]; then
    echo "进入 DRM 失败，恢复 Android 显示"
    sh "$HELPER_DIR/nx_armada_drm_restore.sh"
fi

rm -rf "$LOCK"
echo "=== $(date) nx_enter_drm worker done ==="
