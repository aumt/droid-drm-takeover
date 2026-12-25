#!/bin/bash
# While Game Mode is running, create /dev nodes for hotplugged input and hidraw
# devices. Droidspaces does not populate new USB device nodes in the container
# /dev, so libinput/gamescope needs us to mknod them and re-emit udev add events.
set -u
RUN=/run/nx-gamemode.run
mkdir -p /dev/input
# Wait for the supervisor to create the run marker (avoids startup race).
while [ ! -f "$RUN" ]; do sleep 0.2; done
while [ -f "$RUN" ]; do
    for e in /sys/class/input/event*; do
        [ -e "$e" ] || continue
        ev="${e##*/}"
        num="${ev#event}"
        minor=$((64 + num))
        if [ ! -c "/dev/input/$ev" ]; then
            if mknod "/dev/input/$ev" c 13 "$minor" 2>/dev/null; then
                chmod 666 "/dev/input/$ev" 2>/dev/null || true
                udevadm trigger --action=add "$e" 2>/dev/null || true
            fi
        fi
    done
    for h in /sys/class/hidraw/hidraw*; do
        [ -e "$h" ] || continue
        hn="${h##*/}"
        if [ ! -c "/dev/$hn" ]; then
            dev=$(cat "$h/dev" 2>/dev/null || true)
            major="${dev%:*}"
            minor="${dev#*:}"
            if [ -n "$major" ] && [ "$major" != "$dev" ]; then
                if mknod "/dev/$hn" c "$major" "$minor" 2>/dev/null; then
                    chmod 666 "/dev/$hn" 2>/dev/null || true
                    udevadm trigger --action=add "$h" 2>/dev/null || true
                fi
            fi
        fi
    done
    sleep 1
done
