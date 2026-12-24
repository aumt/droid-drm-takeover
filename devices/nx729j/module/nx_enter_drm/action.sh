#!/system/bin/sh
# KernelSU/ReSukiSU module action: enter the Armada Plasma DRM session.
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=.
exec sh "$MODDIR/enter_drm.sh"
