#!/system/bin/sh
# Start the root-side localhost listener used by the "回到安卓" desktop shortcut.
PIDF=/data/local/tmp/nx_and_back_listener.pid
if [ -f "$PIDF" ]; then
  OLD=$(cat "$PIDF" 2>/dev/null)
  if [ -n "$OLD" ] && kill -0 "$OLD" 2>/dev/null; then
    exit 0
  fi
fi
# Kill a stale listener bound to the same port, if any.
pkill -f 'nc -s 127.0.0.1 -p 47890' 2>/dev/null
sleep 0.2
nohup /system/bin/nc -s 127.0.0.1 -p 47890 -L /system/bin/sh /data/local/tmp/nx_and_back_handler.sh \
  > /data/local/tmp/nx_and_back_listener.log 2>&1 < /dev/null &
echo $! > "$PIDF"
sleep 0.5
