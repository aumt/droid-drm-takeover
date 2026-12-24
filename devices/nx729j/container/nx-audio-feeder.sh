#!/bin/bash
# Runs as armada inside the Armada container.
# Capture the PipeWire null-sink monitor as raw s16/48k/stereo and stream it
# to the Android-side AAudio bridge (aa-bridge listens on 127.0.0.1:44777).
# Mirrors Izziox/droid-drm-takeover's aa-feeder.sh: pw-cat --raw + TCP with
# TCP_NODELAY (socat nodelay) and modest PipeWire latency.
set -u
while :; do
  ID=$(LC_ALL=C wpctl status 2>/dev/null | sed -n '/Sinks:/,/Sources:/p' \
       | grep -a Droid_Speaker | grep -ao '[0-9]\+' | head -1)
  if [ -n "${ID:-}" ]; then
    pw-cat -r --raw --latency=20ms --target="$ID" --format=s16 --rate=48000 --channels=2 - 2>/dev/null \
      | socat -u - TCP:127.0.0.1:44777,nodelay 2>/dev/null
  fi
  sleep 1
done
