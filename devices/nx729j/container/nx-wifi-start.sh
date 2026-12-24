#!/bin/bash
# Take over wlan0 with NetworkManager while Android WiFi is disabled.
# Adds a temporary policy rule so unmarked traffic (container) can use the
# main routing table; Android netd otherwise terminates at unreachable.
set -u
LOG=/opt/nx-drm/logs
mkdir -p "$LOG"
exec >>"$LOG/wifi.log" 2>&1
echo "=== $(date '+%F %T') nx-wifi-start ==="
export LC_ALL=C LANG=C

# Policy rule: main table lookup for unmarked traffic, before Android's unreachable rule.
ip rule show | grep -q '31000:.*lookup main' || ip rule add pref 31000 lookup main

# Stop any previous NM instance
pkill -TERM -x NetworkManager 2>/dev/null || true
pkill -TERM -x wpa_supplicant 2>/dev/null || true
sleep 0.5
pkill -KILL -x NetworkManager 2>/dev/null || true
pkill -KILL -x wpa_supplicant 2>/dev/null || true
rm -f /run/NetworkManager/*.pid 2>/dev/null || true
rfkill unblock wifi 2>/dev/null || true

nohup setsid /usr/sbin/NetworkManager --no-daemon > /tmp/nm.log 2>&1 < /dev/null &

for i in $(seq 1 40); do
  gw=$(ip route show default dev wlan0 2>/dev/null | awk '/default/ {print $3; exit}')
  if [ -n "$gw" ] && ping -c1 -W1 "$gw" >/dev/null 2>&1; then
    echo "wifi connected gw=$gw ip=$(ip -br addr show wlan0 | tr -s ' ')"
    ip route show default dev wlan0 | head -2
    exit 0
  fi
  sleep 0.5
done

echo "ERROR: wifi takeover failed"
nmcli -t device status 2>&1 | head -10
tail -30 /tmp/nm.log 2>/dev/null || true
exit 1
