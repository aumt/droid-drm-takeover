#!/bin/bash
# "Return to Game Mode" desktop shortcut: ask the Android host root listener to
# stop the Plasma/KWin DRM session and start the Steam gamescope Game Mode.
exec /opt/nx-drm/nx-back-to-android.sh gamemode
