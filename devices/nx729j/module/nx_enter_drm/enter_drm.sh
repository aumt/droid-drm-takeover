#!/system/bin/sh
# Prepare and background the switch from Android to the Armada Plasma DRM session.
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=.
HELPER_DIR="$MODDIR/android"
STATE=/data/local/tmp
mkdir -p "$STATE" 2>/dev/null || true
LOG=$STATE/nx_enter_drm.log
log() {
    echo "$*"
    echo "$(date '+%F %T') $*" >> "$LOG"
}

if [ "$(id -u)" != "0" ]; then
    log "需要 root 权限"
    exit 1
fi
if [ "$(getprop sys.boot_completed)" != "1" ]; then
    log "Android 尚未开机完成，稍后再试"
    exit 1
fi

# Already in DRM?
PIDF=$STATE/nx_armada_sysserver.pid
if [ -f "$PIDF" ]; then
    SP=$(cat "$PIDF" 2>/dev/null)
    if [ -n "$SP" ] && [ "$(awk '{print $3}' /proc/$SP/stat 2>/dev/null)" = "T" ]; then
        log "已经在 DRM 桌面中"
        exit 0
    fi
fi
if [ "$(getprop init.svc.surfaceflinger)" != "running" ]; then
    log "SurfaceFlinger 当前不是运行状态，可能正在切换；已取消"
    exit 0
fi

chmod 755 "$HELPER_DIR"/*.sh "$HELPER_DIR/aa-bridge" "$HELPER_DIR/nx-bt-bridge" 2>/dev/null || true
for f in "$HELPER_DIR/nx_armada_drm_prep.sh" "$HELPER_DIR/nx_and_back_listener_start.sh" "$HELPER_DIR/nx_armada_drm_restore.sh" "$HELPER_DIR/aa-bridge" "$HELPER_DIR/nx-bt-bridge"; do
    if [ ! -f "$f" ]; then
        log "缺少模块内辅助文件：$f"
        exit 1
    fi
done

LOCK=$STATE/nx_enter_drm.lock
if ! mkdir "$LOCK" 2>/dev/null; then
    OLDPID=$(cat "$LOCK/pid" 2>/dev/null)
    if [ -n "$OLDPID" ] && kill -0 "$OLDPID" 2>/dev/null; then
        log "已有进入 DRM 的任务正在进行"
        exit 0
    fi
    rm -rf "$LOCK"
    if ! mkdir "$LOCK" 2>/dev/null; then
        log "无法创建锁目录"
        exit 1
    fi
fi

DS=/system/bin/droidspaces
[ -x "$DS" ] || DS=/data/local/Droidspaces/bin/droidspaces
[ -x "$DS" ] || DS=/vendor/bin/droidspaces
if [ ! -x "$DS" ]; then
    rm -rf "$LOCK"
    log "找不到 droidspaces"
    exit 1
fi

if ! "$DS" show 2>/dev/null | grep -q 'Armada'; then
    log "启动 Armada 容器..."
    "$DS" -n Armada start >> "$LOG" 2>&1
    if [ $? -ne 0 ]; then
        rm -rf "$LOCK"
        log "启动 Armada 容器失败"
        exit 1
    fi
    i=0
    while [ $i -lt 60 ]; do
        if timeout 4 "$DS" -n Armada run -- /bin/true >/dev/null 2>&1; then
            break
        fi
        sleep 1
        i=$((i + 1))
    done
    if [ $i -ge 60 ]; then
        rm -rf "$LOCK"
        log "等待 Armada 容器就绪超时"
        exit 1
    fi
    log "Armada 容器已就绪"
fi

log "正在进入 DRM 桌面..."
nohup sh "$MODDIR/worker.sh" >/dev/null 2>&1 < /dev/null &
WPID=$!
echo "$WPID" > "$LOCK/pid"
sleep 0.2
log "已启动切换任务 (PID $WPID)"
exit 0
