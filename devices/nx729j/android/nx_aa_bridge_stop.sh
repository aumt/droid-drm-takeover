#!/system/bin/sh
EN=/data/local/tmp/nx_aa_bridge.enable
PIDF=/data/local/tmp/nx_aa_bridge_supervisor.pid
rm -f "$EN"
if [ -f "$PIDF" ]; then
  P=$(cat "$PIDF" 2>/dev/null)
  if [ -n "$P" ] && tr '\0' ' ' < "/proc/$P/cmdline" 2>/dev/null | grep -q 'nx_aa_bridge_supervisor'; then
    kill -9 "$P" 2>/dev/null
  fi
fi
pkill -9 -x aa-bridge 2>/dev/null
rm -f "$PIDF"
exit 0
