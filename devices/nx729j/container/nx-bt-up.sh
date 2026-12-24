#!/bin/bash
# Bring up the HCI provided by the Android-side nx-bt-bridge in the Armada container.
LOG=/opt/nx-drm/logs/bt-up.log
mkdir -p /opt/nx-drm/logs
exec >> "$LOG" 2>&1
echo "=== $(date '+%F %T') nx-bt-up ==="

i=0
while [ $i -lt 100 ]; do
  [ -e /sys/class/bluetooth/hci0 ] && break
  sleep 0.2
  i=$((i + 1))
done
if [ ! -e /sys/class/bluetooth/hci0 ]; then
  echo "no hci0 after wait"
  rfkill list 2>&1 || true
  exit 1
fi
echo "hci0 present: $(readlink -f /sys/class/bluetooth/hci0 2>/dev/null)"

if ! pgrep -x bluetoothd >/dev/null 2>&1; then
  /usr/libexec/bluetooth/bluetoothd -E >> /opt/nx-drm/logs/bluetoothd.log 2>&1 &
  sleep 1
fi

for i in $(seq 1 20); do
  timeout 4 bluetoothctl power on >/dev/null 2>&1 || true
  if timeout 4 bluetoothctl show 2>/dev/null | grep -q 'Powered: yes'; then
    break
  fi
  sleep 0.5
done

echo "--- show ---"
timeout 5 bluetoothctl show 2>&1 | head -14
echo "--- list ---"
timeout 4 bluetoothctl list 2>&1
echo "--- rfkill ---"
rfkill list 2>&1 || true
