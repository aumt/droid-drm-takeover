#!/system/bin/sh
DIR=${0%/*}
[ "$DIR" = "$0" ] && DIR=.
STATE=/data/local/tmp
mkdir -p "$STATE" 2>/dev/null || true
# Start the localhost listener used by the container's "Back to Android" shortcut.
sh "$DIR/nx_and_back_listener_start.sh"

# Audio volume: Nubia stores a separate speaker media volume key
# (volume_music_speaker, 0..150 where 150 = 0 dB). If it is low (e.g. 3 => ~-58 dB)
# DRM audio is nearly inaudible. Set it to max before freezing system_server, and
# before starting aa-bridge so the stream is created with 0 dB stream volume.
timeout 5 cmd media_session volume --stream 3 --set 150 >/dev/null 2>&1 || true

# Audio: Android-side AAudio bridge (container PCM -> speaker) before freezing system_server.
sh "$DIR/nx_aa_bridge_start.sh" || true

# WiFi: hand wlan0 to NetworkManager inside Armada (falls back to Android WiFi on failure).
sh "$DIR/nx_wifi_takeover.sh" || true

input keyevent KEYCODE_WAKEUP
sleep 1
input keyevent KEYCODE_MENU
sleep 1
settings put global watchdog_timeout 86400000
settings put system screen_off_timeout 2147483647
echo qoderdbg > /sys/power/wake_lock
setprop ctl.stop system_suspend
SYSPID=$(pidof system_server)
echo "$SYSPID" > $STATE/nx_armada_sysserver.pid
kill -STOP "$SYSPID"
sleep 0.3
setprop ctl.stop surfaceflinger
setprop ctl.stop vendor.qti.hardware.display.composer
sleep 1
# Bluetooth: release Android's Bluetooth app client and expose the vendor HIDL
# HAL as kernel hci0 via the Android-host nx-bt-bridge (see nx_bt_bridge_start.sh).
pkill -9 -f '^com\.android\.bluetooth' 2>/dev/null || true
sh "$DIR/nx_bt_bridge_start.sh" || true
echo "system_server=$SYSPID state=$(awk '{print $3}' /proc/$SYSPID/stat 2>/dev/null)"
echo "sf=$(getprop init.svc.surfaceflinger) composer=$(getprop init.svc.vendor.qti.hardware.display.composer) suspend=$(getprop init.svc.system_suspend)"
echo "wake_lock=$(cat /sys/power/wake_lock)"
