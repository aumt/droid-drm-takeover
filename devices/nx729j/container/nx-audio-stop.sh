#!/bin/bash
# Stop the container-side PipeWire/feeder audio stack.
set -u
pkill -TERM -f 'nx-audio-feeder\.sh' 2>/dev/null || true
pkill -TERM -x parec 2>/dev/null || true
pkill -TERM -x pw-cat 2>/dev/null || true
pkill -TERM -x socat 2>/dev/null || true
pkill -TERM -f '/usr/sbin/pipewire' 2>/dev/null || true
pkill -TERM -f '/usr/sbin/wireplumber' 2>/dev/null || true
sleep 0.5
pkill -KILL -f 'nx-audio-feeder\.sh' 2>/dev/null || true
pkill -KILL -x parec 2>/dev/null || true
pkill -KILL -x pw-cat 2>/dev/null || true
pkill -KILL -x socat 2>/dev/null || true
pkill -KILL -f '/usr/sbin/pipewire' 2>/dev/null || true
pkill -KILL -f '/usr/sbin/wireplumber' 2>/dev/null || true
rm -f /run/user/1000/pulse/native /run/user/1000/pulse/pid \
      /run/user/1000/pipewire-0 /run/user/1000/pipewire-0.lock 2>/dev/null || true
exit 0
