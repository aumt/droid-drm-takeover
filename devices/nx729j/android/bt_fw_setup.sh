#!/system/bin/sh
# Prepare WCN7850 BT firmware on a path readable by the kernel firmware loader.
# Run as root on Android host after the Armada container is started.
set -e
D=/mnt/Droidspaces/btfw/qca
mkdir -p "$D"
cp -f /vendor/bt_firmware/image/hmt* "$D"/
chmod 644 "$D"/hmt*
chcon -R u:object_r:vendor_firmware_file:s0 /mnt/Droidspaces/btfw
P=$(cat /sys/module/firmware_class/parameters/path 2>/dev/null)
case "$P" in
  *"/mnt/Droidspaces/btfw"*) ;;
  *)
    if [ -n "$P" ]; then P="$P,/mnt/Droidspaces/btfw"; else P="/mnt/Droidspaces/btfw"; fi
    echo "$P" > /sys/module/firmware_class/parameters/path
    ;;
esac
echo "fw_path=$(cat /sys/module/firmware_class/parameters/path)"
