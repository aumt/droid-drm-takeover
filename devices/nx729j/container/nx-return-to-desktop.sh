#!/bin/bash
# "Switch to Desktop" from Game Mode: ask the Android host root listener to stop
# Game Mode and start the Armada Plasma/KWin DRM desktop session.
exec /opt/nx-drm/nx-back-to-android.sh desktop
