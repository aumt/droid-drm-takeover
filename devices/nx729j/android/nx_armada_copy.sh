#!/system/bin/sh
# usage: nx_armada_copy.sh <android_file> <container_path> [mode]
SRC="$1"; DST="$2"; MODE="${3:-644}"
DS=/system/bin/droidspaces
[ -x "$DS" ] || DS=/data/local/Droidspaces/bin/droidspaces
[ -x "$DS" ] || DS=/vendor/bin/droidspaces
"$DS" -n Armada --stdin run -- sh -c "cat > '$DST' && chmod '$MODE' '$DST'" < "$SRC"
echo "rc=$?"
