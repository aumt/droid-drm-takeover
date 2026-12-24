#!/system/bin/sh
DIR=${0%/*}
[ "$DIR" = "$0" ] && DIR=.
STATE=/data/local/tmp
mkdir -p "$STATE" 2>/dev/null || true
# Import Android saved WPA-PSK networks, disable Android WiFi, and hand wlan0
# over to NetworkManager inside the Armada container.
LOG=$STATE/nx_wifi_takeover.log
ACTIVE=$STATE/nx_wifi_takeover.active
DS=/system/bin/droidspaces
echo "=== $(date '+%F %T') nx_wifi_takeover begin ===" >> "$LOG"
rm -f "$ACTIVE"

WAS=$(settings get global wifi_on 2>/dev/null)
if [ "$WAS" != "1" ]; then
  echo "Android WiFi is not enabled (wifi_on=$WAS); skip takeover" >> "$LOG"
  exit 1
fi

# Refresh NetworkManager profiles from Android's saved networks (no secrets printed).
CFG=/data/misc/apexdata/com.android.wifi/WifiConfigStore.xml
if [ -f "$CFG" ]; then
  "$DS" -n Armada --stdin run -- python3 /opt/nx-drm/import_wifi_nm.py < "$CFG" >> "$LOG" 2>&1
else
  echo "WifiConfigStore.xml missing" >> "$LOG"
fi

# Disable Android WiFi (needs system_server still running).
svc wifi disable >> "$LOG" 2>&1
i=0
while [ $i -lt 20 ]; do
  ipa=$(ip -br addr show wlan0 2>/dev/null)
  case "$ipa" in
    *"192.168."*) sleep 0.5; i=$((i+1)) ;;
    *) break ;;
  esac
done
echo "$(date '+%F %T') wlan0 after disable: $(ip -br addr show wlan0 2>/dev/null)" >> "$LOG"

# Start NM takeover inside container and wait until default route + gateway ping work.
if timeout 30 "$DS" -n Armada run -- /opt/nx-drm/nx-wifi-start.sh >> "$LOG" 2>&1; then
  touch "$ACTIVE"
  echo "$(date '+%F %T') takeover OK: $(ip -br addr show wlan0 2>/dev/null)" >> "$LOG"
  exit 0
fi

echo "$(date '+%F %T') takeover FAILED; restoring Android WiFi" >> "$LOG"
"$DS" -n Armada run -- /opt/nx-drm/nx-wifi-stop.sh >> "$LOG" 2>&1
svc wifi enable >> "$LOG" 2>&1
i=0
while [ $i -lt 30 ]; do
  ipa=$(ip -br addr show wlan0 2>/dev/null)
  case "$ipa" in
    *"192.168."*) ping -c1 -W1 192.168.5.1 >/dev/null 2>&1 && break ;;
  esac
  sleep 0.5
  i=$((i+1))
done
echo "$(date '+%F %T') fallback Android WiFi: $(ip -br addr show wlan0 2>/dev/null)" >> "$LOG"
exit 1
