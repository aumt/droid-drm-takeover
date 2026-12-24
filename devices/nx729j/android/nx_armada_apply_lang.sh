#!/bin/sh
set -e
# locale
cat > /etc/locale.conf <<'EOF'
LANG=zh_CN.UTF-8
EOF
# system environment defaults
grep -q '^LANG=' /etc/environment || echo 'LANG=zh_CN.UTF-8' >> /etc/environment
grep -q '^LANGUAGE=' /etc/environment || echo 'LANGUAGE=zh_CN:zh' >> /etc/environment
# KDE locale config
install -d -m 0700 -o armada -g armada /var/home/armada/.config
cat > /var/home/armada/.config/plasma-localerc <<'EOF'
[Formats]
LANG=zh_CN.UTF-8

[Translations]
LANGUAGE=zh_CN
EOF
chown armada:armada /var/home/armada/.config/plasma-localerc
chmod 644 /var/home/armada/.config/plasma-localerc
# Plasma keyboard config
cat > /var/home/armada/.config/plasmakeyboardrc <<'EOF'
[General]
enabledLocales=zh_CN
EOF
chown armada:armada /var/home/armada/.config/plasmakeyboardrc
chmod 644 /var/home/armada/.config/plasmakeyboardrc
# KWin virtual keyboard + display config
ARMENV="PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/var/home/armada USER=armada LOGNAME=armada XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus WAYLAND_DISPLAY=wayland-0"
runuser -u armada -- env -i $ARMENV kwriteconfig6 --file kwinrc --group Wayland --key InputMethod /usr/share/applications/org.kde.plasma.keyboard.desktop
runuser -u armada -- env -i $ARMENV kwriteconfig6 --file kwinrc --group Wayland --key VirtualKeyboardEnabled true
echo "=== kscreen-doctor apply ==="
runuser -u armada -- env -i $ARMENV kscreen-doctor output.DSI-1.rotation.right output.DSI-1.scale.1.5 2>&1 || true
echo "=== kscreen-doctor status ==="
runuser -u armada -- env -i $ARMENV kscreen-doctor -o 2>&1 | grep -E 'Output:|Geometry|Scale|Rotation' | head -10
echo "=== kwinoutputconfig relevant ==="
grep -E 'connectorName|scale|transform' /var/home/armada/.config/kwinoutputconfig.json | head -10
echo "=== kwinrc ==="
cat /var/home/armada/.config/kwinrc
echo "=== locale files ==="
cat /etc/locale.conf; cat /var/home/armada/.config/plasma-localerc
echo APPLY_DONE
