#!/system/bin/sh
DIR=${0%/*}
[ "$DIR" = "$0" ] && DIR=.
STATE=/data/local/tmp
mkdir -p "$STATE" 2>/dev/null || true
# Restore Android display stack after DRM takeover.
# 1) Stop Android audio bridge and container audio/NM takeover.
# 2) Start composer + SurfaceFlinger and wait until SF binder services are ready.
# 3) Do NOT SIGCONT the old system_server: it was frozen while SurfaceFlinger was
#    dead and holds stale DRM/SurfaceFlinger binder connections, which causes
#    DEAD_OBJECT crashes (and sometimes RescueParty reboot) on resume.
#    Instead, cleanly restart zygote so a fresh system_server binds to the new SF.
# 4) Wait for the new system_server to finish booting, then re-enable Android WiFi.
LOG=$STATE/nx_enter_drm.log
DS=/system/bin/droidspaces
[ -x "$DS" ] || DS=/data/local/Droidspaces/bin/droidspaces
[ -x "$DS" ] || DS=/vendor/bin/droidspaces
STUCKDIR=$STATE/nx_restore_stuck
# Stop the Bluetooth HAL bridge first (closing pty unregisters hci0 and lets
# Android's own Bluetooth stack reclaim the HIDL HAL after zygote restart).
sh "$DIR/nx_bt_bridge_stop.sh" >> "$LOG" 2>&1 || true
sh "$DIR/nx_aa_bridge_stop.sh" >> "$LOG" 2>&1
"$DS" -n Armada run -- /opt/nx-drm/nx-audio-stop.sh >> "$LOG" 2>&1
"$DS" -n Armada run -- /opt/nx-drm/nx-wifi-stop.sh >> "$LOG" 2>&1

OLDSS=$(cat $STATE/nx_armada_sysserver.pid 2>/dev/null)
[ -n "$OLDSS" ] || OLDSS=$(pidof system_server 2>/dev/null | awk '{print $1}')
echo qoderdbg > /sys/power/wake_unlock
setprop ctl.start system_suspend
setprop ctl.start vendor.qti.hardware.display.composer
sleep 1
setprop ctl.start surfaceflinger
i=0
while [ $i -lt 80 ]; do
  sf=$(getprop init.svc.surfaceflinger)
  cp=$(getprop init.svc.vendor.qti.hardware.display.composer)
  s1=$(service check SurfaceFlinger 2>/dev/null)
  s2=$(service check SurfaceFlingerAIDL 2>/dev/null)
  if [ "$sf" = running ] && [ "$cp" = running ]; then
    case "$s1" in *found*)
      case "$s2" in *found*) break ;; esac
    ;; esac
  fi
  sleep 0.5
  i=$((i + 1))
done
sleep 2
rm -f $STATE/nx_armada_sysserver.pid
# Stop netd first. netd.rc has "onrestart restart zygote" and
# "onrestart restart zygote_secondary"; if netd is still running when zygote
# restarts, zygote's onrestart "restart netd" reaps netd and triggers that
# cascade, which has occasionally left zygote_secondary's init child stuck
# forever before exec (waiting on the cgroup notification channel). Stopping
# netd explicitly means zygote's onrestart starts netd from stopped state
# (no netd onrestart actions), leaving zygote_secondary untouched.
echo "stopping netd before zygote restart" >> "$LOG"
setprop ctl.stop netd
i=0
while [ $i -lt 30 ]; do
  if [ "$(getprop init.svc.netd)" != "running" ] && ! pidof netd >/dev/null 2>&1; then
    break
  fi
  sleep 0.1
  i=$((i + 1))
done
echo "netd after stop: svc=$(getprop init.svc.netd) pid=$(pidof netd)" >> "$LOG"
sleep 0.2
# Clean framework restart; this also tears down the old frozen system_server.
setprop ctl.restart zygote

dump_stuck() {
  P=$1
  mkdir -p "$STUCKDIR"
  {
    echo "time=$(date) pid=$P comm=$(cat /proc/$P/comm 2>/dev/null) exe=$(readlink /proc/$P/exe 2>/dev/null)"
    echo "syscall=$(cat /proc/$P/syscall 2>/dev/null)"
    echo "wchan=$(cat /proc/$P/wchan 2>/dev/null)"
    echo "status:"
    cat /proc/$P/status 2>/dev/null
    echo "stack:"
    cat /proc/$P/stack 2>/dev/null
    echo "fds:"
    ls -l /proc/$P/fd 2>/dev/null
    echo "bt:"
    debuggerd -b $P 2>&1
    echo "ss:"
    ss -x -a -p 2>/dev/null | grep -E "pid=$P,|pid=1,|zygote_secondary|2366|pipe" | head -80
  } > "$STUCKDIR/stuck_${P}.txt" 2>&1
  ln -sf "stuck_${P}.txt" "$STUCKDIR/latest.txt"
}

# Wait for a NEW system_server to finish booting (mSystemBooted=true) and a healthy secondary zygote.
i=0
BOOTED=0
STUCK_REPORTED=0
while [ $i -lt 300 ]; do
  newss=$(pidof system_server 2>/dev/null | awk '{print $1}')
  Z2=$(getprop init.svc_debug_pid.zygote_secondary)
  Z2EXE=$(readlink /proc/$Z2/exe 2>/dev/null)
  if [ "$STUCK_REPORTED" = 0 ] && [ -n "$Z2" ] && [ -n "$Z2EXE" ] && [ "$Z2EXE" != "/system/bin/app_process32" ]; then
    sleep 1
    Z2B=$(getprop init.svc_debug_pid.zygote_secondary)
    Z2EXEB=$(readlink /proc/$Z2B/exe 2>/dev/null)
    if [ "$Z2B" = "$Z2" ] && [ "$Z2EXEB" != "/system/bin/app_process32" ]; then
      echo "RESTORE: secondary zygote stuck pid=$Z2 exe=$Z2EXE comm=$(cat /proc/$Z2/comm 2>/dev/null)" >> "$LOG"
      dump_stuck "$Z2"
      STUCK_REPORTED=1
    fi
  fi
  if [ -n "$newss" ] && [ "$newss" != "$OLDSS" ] && [ "$Z2EXE" = "/system/bin/app_process32" ]; then
    if timeout 2 dumpsys window 2>/dev/null | grep -q 'mSystemBooted=true'; then
      sleep 2
      newss2=$(pidof system_server 2>/dev/null | awk '{print $1}')
      if [ "$newss2" = "$newss" ]; then
        BOOTED=1
        break
      fi
    fi
  fi
  sleep 0.5
  i=$((i + 1))
done
echo "system_server booted=$BOOTED old=$OLDSS new=$(pidof system_server 2>/dev/null) zyg2=$(getprop init.svc_debug_pid.zygote_secondary) zyg2exe=$(readlink /proc/$(getprop init.svc_debug_pid.zygote_secondary)/exe 2>/dev/null)" >> "$LOG"

# Safety net: if the framework did not come back, reboot Android rather than
# leaving the device in a system_server crash loop.
if [ "$BOOTED" != 1 ]; then
  echo "RESTORE: framework did not boot; rebooting Android for recovery" >> "$LOG"
  sleep 1
  setprop sys.powerctl reboot
  exit 0
fi

# Restore UI settings once the new framework is ready.
if [ "$BOOTED" = 1 ]; then
  timeout 5 settings put global watchdog_timeout 60000 2>/dev/null
  timeout 5 settings put system screen_off_timeout 60000 2>/dev/null
  timeout 3 input keyevent KEYCODE_WAKEUP 2>/dev/null
  sleep 1
  timeout 3 wm dismiss-keyguard 2>/dev/null
fi

# Re-enable Android WiFi if the container takeover had disabled it.
if [ -f $STATE/nx_wifi_takeover.active ]; then
  rm -f $STATE/nx_wifi_takeover.active
  i=0
  while [ $i -lt 120 ]; do
    timeout 2 cmd wifi status >/dev/null 2>&1 && break
    sleep 0.5
    i=$((i + 1))
  done
  svc wifi enable >> "$LOG" 2>&1
  i=0
  while [ $i -lt 60 ]; do
    ipa=$(ip -br addr show wlan0 2>/dev/null)
    case "$ipa" in
      *UP*192.168.*) break ;;
    esac
    sleep 0.5
    i=$((i + 1))
  done
fi

echo "sf=$(getprop init.svc.surfaceflinger) composer=$(getprop init.svc.vendor.qti.hardware.display.composer) suspend=$(getprop init.svc.system_suspend) system_server=$(pidof system_server)"
echo "wifi=$(ip -br addr show wlan0 2>/dev/null)"
echo "wake_lock=$(cat /sys/power/wake_lock)"
