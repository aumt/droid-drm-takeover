#!/bin/bash
# Start container-side audio stack: PipeWire + pipewire-pulse + WirePlumber,
# a null sink "droid_out" (Droid_Speaker), and a feeder to Android aa-bridge.
set -u
LOG=/opt/nx-drm/logs
mkdir -p "$LOG"
exec >>"$LOG/audio-start.log" 2>&1
echo "=== $(date '+%F %T') nx-audio-start ==="

mkdir -p /run/user/1000
chown 1000:1000 /run/user/1000
chmod 700 /run/user/1000

# Stop leftovers from a previous session
/opt/nx-drm/nx-audio-stop.sh >/dev/null 2>&1 || true

ARMENV="PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/var/home/armada USER=armada LOGNAME=armada XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus"

nohup setsid runuser -u armada -- env -i $ARMENV /usr/sbin/pipewire \
  > "$LOG/pipewire.log" 2>&1 < /dev/null &
sleep 1
nohup setsid runuser -u armada -- env -i $ARMENV /usr/sbin/wireplumber \
  > "$LOG/wireplumber.log" 2>&1 < /dev/null &
sleep 1
nohup setsid runuser -u armada -- env -i $ARMENV /usr/sbin/pipewire-pulse \
  > "$LOG/pipewire-pulse.log" 2>&1 < /dev/null &

for i in $(seq 1 50); do
  [ -S /run/user/1000/pulse/native ] && break
  sleep 0.2
done
if [ ! -S /run/user/1000/pulse/native ]; then
  echo "ERROR: pulse socket missing"
  exit 1
fi

runuser -u armada -- env -i $ARMENV pactl load-module module-null-sink \
  sink_name=droid_out sink_properties=device.description=Droid_Speaker \
  media.class=Audio/Sink 2>&1 || true
runuser -u armada -- env -i $ARMENV pactl set-default-sink droid_out 2>&1 || true
# WirePlumber may have restored an extreme saved volume (e.g. 337% / clipping).
runuser -u armada -- env -i $ARMENV pactl set-sink-volume droid_out 100% 2>&1 || true
runuser -u armada -- env -i $ARMENV pactl set-sink-mute droid_out 0 2>&1 || true

nohup setsid runuser -u armada -- env -i $ARMENV /opt/nx-drm/nx-audio-feeder.sh \
  > "$LOG/audio-feeder.log" 2>&1 < /dev/null &
sleep 0.3

echo "--- sinks ---"
runuser -u armada -- env -i $ARMENV pactl list short sinks 2>&1
echo "=== nx-audio-start done ==="
