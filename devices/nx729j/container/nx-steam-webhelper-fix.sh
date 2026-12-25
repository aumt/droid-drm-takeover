#!/bin/bash
# Keep Steam CEF on the GPU-accelerated Mesa Kopper path on NX729J.
# Steam's stock steamwebhelper.sh forces LIBGL_KOPPER_DISABLE=true and pins the
# helper to CPU 2-6 (taskset 0x7c, which excludes the SM8550 prime core 7).
set -u
F=/var/home/armada/.local/share/Steam/steamrtarm64/steamwebhelper.sh
[ -f "$F" ] || exit 0
python3 - "$F" <<'PY'
import os, pathlib, shutil, sys
p = pathlib.Path(sys.argv[1])
backup = p.with_name('steamwebhelper.sh.orig-nx729j')
st = p.stat()
t = p.read_text(encoding='utf-8')
changed = False
if 'export LIBGL_KOPPER_DISABLE=true' in t:
    t = t.replace('export LIBGL_KOPPER_DISABLE=true',
                  '# NX729J: keep Mesa Kopper enabled (do not force LIBGL_KOPPER_DISABLE)', 1)
    changed = True
if 'exec taskset 0x7c $(pwd)/steamwebhelper "$@"' in t:
    t = t.replace('exec taskset 0x7c $(pwd)/steamwebhelper "$@"',
                  '# NX729J: allow all CPU cores (original mask 0x7c excludes prime core 7)\nexec $(pwd)/steamwebhelper "$@"', 1)
    changed = True
if changed:
    if not backup.exists():
        shutil.copy2(p, backup)
    p.write_text(t, encoding='utf-8')
    os.chown(p, st.st_uid, st.st_gid)
    os.chmod(p, st.st_mode & 0o7777)
    print('patched', p)
PY
