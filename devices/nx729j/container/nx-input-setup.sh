#!/bin/bash
# Discover NX729J input event devices via container /sys and create the matching
# /dev/input/eventN nodes. Event numbers are not stable across Android reboots
# (e.g. pmic_pwrkey can be event3 or event4), so never hardcode them.
set -u
mkdir -p /dev/input /run/udev/data

find_event() {
    local name="$1" e n
    for e in /sys/class/input/event*; do
        [ -r "$e/device/name" ] || continue
        n=$(cat "$e/device/name" 2>/dev/null || true)
        if [ "$n" = "$name" ]; then
            basename "$e"
            return 0
        fi
    done
    return 1
}

find_event_contains() {
    local pat="$1" e n
    for e in /sys/class/input/event*; do
        [ -r "$e/device/name" ] || continue
        n=$(cat "$e/device/name" 2>/dev/null || true)
        case "$n" in
            *"$pat"*) basename "$e"; return 0 ;;
        esac
    done
    return 1
}

make_node() {
    local ev="$1"
    [ -n "$ev" ] || return 0
    local num="${ev#event}"
    local minor=$((64 + num))
    if [ ! -c "/dev/input/$ev" ]; then
        mknod "/dev/input/$ev" c 13 "$minor" 2>/dev/null || true
    fi
    chmod 666 "/dev/input/$ev" 2>/dev/null || true
}

TOUCH_EVENT=$(find_event goodix_ts || true)
POWER_EVENT=$(find_event pmic_pwrkey || true)
VOLUP_EVENT=$(find_event gpio-keys || true)
VOLDOWN_EVENT=$(find_event pmic_resin || true)
JACK_EVENT=$(find_event_contains "Button Jack" || true)

make_node "$TOUCH_EVENT"
make_node "$POWER_EVENT"
make_node "$VOLUP_EVENT"
make_node "$VOLDOWN_EVENT"
make_node "$JACK_EVENT"

# Also create every other input event node visible in container /sys. Droidspaces
# does not auto-populate hotplugged USB device nodes in the container /dev, so
# gamepads/keyboards need these nodes before libinput/Steam can open them.
for e in /sys/class/input/event*; do
    [ -e "$e" ] || continue
    make_node "${e##*/}"
done

# Create hidraw nodes (some controllers need them for Steam Input / hidraw).
for h in /sys/class/hidraw/hidraw*; do
    [ -e "$h" ] || continue
    hn="${h##*/}"
    if [ ! -c "/dev/$hn" ]; then
        dev=$(cat "$h/dev" 2>/dev/null || true)
        major="${dev%:*}"
        minor="${dev#*:}"
        if [ -n "$major" ] && [ "$major" != "$dev" ]; then
            mknod "/dev/$hn" c "$major" "$minor" 2>/dev/null || true
        fi
    fi
    chmod 666 "/dev/$hn" 2>/dev/null || true
done

cat > /run/nx-input.env <<EOF
NX_TOUCH_EVENT=${TOUCH_EVENT:-event8}
NX_KEYD_POWER_DEV=/dev/input/${POWER_EVENT:-event4}
NX_KEYD_VOLUP_DEV=/dev/input/${VOLUP_EVENT:-event1}
NX_KEYD_VOLDOWN_DEV=/dev/input/${VOLDOWN_EVENT:-event5}
NX_KEYD_JACK_DEV=/dev/input/${JACK_EVENT:-event10}
EOF
chmod 644 /run/nx-input.env
echo "input setup: touch=${TOUCH_EVENT:-?} power=${POWER_EVENT:-?} volup=${VOLUP_EVENT:-?} voldown=${VOLDOWN_EVENT:-?} jack=${JACK_EVENT:-?}"
