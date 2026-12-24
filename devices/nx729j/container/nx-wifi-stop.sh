#!/bin/bash
# Stop NetworkManager takeover and remove our temporary routing rule/routes.
set -u
LOG=/opt/nx-drm/logs
mkdir -p "$LOG"
exec >>"$LOG/wifi.log" 2>&1
echo "=== $(date '+%F %T') nx-wifi-stop ==="
export LC_ALL=C LANG=C

pkill -TERM -x NetworkManager 2>/dev/null || true
pkill -TERM -x wpa_supplicant 2>/dev/null || true
sleep 0.5
pkill -KILL -x NetworkManager 2>/dev/null || true
pkill -KILL -x wpa_supplicant 2>/dev/null || true
rm -f /run/NetworkManager/*.pid 2>/dev/null || true

# Remove any IPv4 default route NM installed on wlan0 in main table.
for i in 1 2 3 4; do
  ip route del default dev wlan0 2>/dev/null || break
done
ip rule del pref 31000 lookup main 2>/dev/null || true

echo "route after stop: $(ip route show default dev wlan0 2>/dev/null | tr '\n' ' ')"
echo "=== nx-wifi-stop done ==="
exit 0
