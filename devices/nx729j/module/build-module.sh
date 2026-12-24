#!/usr/bin/env bash
# Build the KernelSU/ReSukiSU nx_enter_drm module zip.
# Usage: build-module.sh <out.zip> <bin-dir>
#   <bin-dir> must contain executable aarch64 Android binaries:
#     aa-bridge  nx-bt-bridge
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DEV="$(cd "$HERE/.." && pwd)"
OUT="${1:-}"
BIN_DIR="${2:-}"
if [[ -z "$OUT" || -z "$BIN_DIR" ]]; then
  echo "usage: $0 <out.zip> <bin-dir>" >&2
  exit 2
fi
for f in aa-bridge nx-bt-bridge; do
  [[ -x "$BIN_DIR/$f" ]] || { echo "missing executable $BIN_DIR/$f" >&2; exit 1; }
done
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp "$HERE/nx_enter_drm/module.prop" "$HERE/nx_enter_drm/action.sh" \
   "$HERE/nx_enter_drm/enter_drm.sh" "$HERE/nx_enter_drm/worker.sh" \
   "$HERE/nx_enter_drm/start.png" "$STAGE/"
mkdir -p "$STAGE/android"
cp "$DEV"/android/*.sh "$STAGE/android/"
cp "$BIN_DIR/aa-bridge" "$BIN_DIR/nx-bt-bridge" "$STAGE/android/"
chmod 755 "$STAGE"/*.sh "$STAGE"/android/*.sh "$STAGE"/android/aa-bridge "$STAGE"/android/nx-bt-bridge
python3 - "$STAGE" "$OUT" <<'PY'
import os, sys, zipfile
stage, out = sys.argv[1], sys.argv[2]
if os.path.exists(out):
    os.unlink(out)
with zipfile.ZipFile(out, "w", compression=zipfile.ZIP_DEFLATED) as z:
    for root, dirs, files in os.walk(stage):
        dirs.sort(); files.sort()
        for name in files:
            p = os.path.join(root, name)
            rel = os.path.relpath(p, stage)
            info = zipfile.ZipInfo.from_file(p, rel)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = (os.stat(p).st_mode & 0xFFFF) << 16
            with open(p, "rb") as f:
                z.writestr(info, f.read())
PY
echo "built $OUT"
