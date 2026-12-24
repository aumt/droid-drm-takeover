#!/usr/bin/python3
"""NX729J DRM hardware key handler for Armada (Plasma/KWin DRM session).

Reads raw evdev nodes exported into the container:
  event3 (pmic_pwrkey)     -> KEY_POWER
  event0 (gpio-keys)       -> KEY_VOLUMEUP
  event4 (pmic_resin)      -> KEY_VOLUMEDOWN
  event10 (headset jack)   -> KEY_VOLUMEUP / KEY_VOLUMEDOWN (optional)

Actions (all inside the container, no Android system_server needed):
  Volume up/down       : wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%+ / 5%- (limit 1.5)
  Power short press    : toggle panel backlight (screen off / on)
  Power long press     : show power menu (kdialog) with exit DRM / reboot / shutdown
  Power + Volume Down  : full-screen screenshot via spectacle
"""
import os
import sys
import time
import select
import struct
import signal
import threading
import subprocess

EVENT_FMT = struct.Struct("llHHi")  # struct input_event on 64-bit: 24 bytes
EV_KEY = 1
KEY_VOLUMEDOWN = 114
KEY_VOLUMEUP = 115
KEY_POWER = 116

BL = os.environ.get("NX_BL", "/sys/class/backlight/panel0-backlight/brightness")
BLMAX = os.environ.get("NX_BLMAX", "/sys/class/backlight/panel0-backlight/max_brightness")
WPCTL = os.environ.get("NX_WPCTL", "/usr/sbin/wpctl")
SPECTACLE = os.environ.get("NX_SPECTACLE", "/usr/sbin/spectacle")
NOTIFY = os.environ.get("NX_NOTIFY", "/usr/sbin/notify-send")
MENU = os.environ.get("NX_POWER_MENU", "/opt/nx-drm/nx-power-menu.sh")
SHOTDIR = os.environ.get("NX_SHOTDIR", "/var/home/armada/Pictures/Screenshots")
LOGDIR = os.environ.get("NX_LOGDIR", "/tmp/nx-keyd")

POWER_LONG_SEC = 0.9
STEP_PCT = 2
VOL_LIMIT = "1.5"


def log(*args):
    print(time.strftime("%Y-%m-%d %H:%M:%S"), *args, flush=True)


def read_int(path, default=0):
    try:
        with open(path, "r") as f:
            return int(f.read().strip())
    except Exception:
        return default


def write_brightness(v):
    try:
        with open(BL, "w") as f:
            f.write(str(int(v)))
        return True
    except Exception as e:
        log("brightness write failed:", e)
        return False


def discover_event(exact=None, contains=None, fallback=""):
    """Find /dev/input/eventN by the sysfs device name (numbers change on reboot)."""
    try:
        import glob
        for syspath in sorted(glob.glob("/sys/class/input/event*")):
            try:
                with open(os.path.join(syspath, "device", "name"), "r") as f:
                    name = f.read().strip()
            except Exception:
                continue
            if (exact is not None and name == exact) or (contains is not None and contains in name):
                ev = os.path.basename(syspath)
                path = "/dev/input/" + ev
                if os.path.exists(path):
                    return path
    except Exception:
        pass
    return fallback


class KeyDaemon:
    def __init__(self):
        self.devs = []
        self.fds = []
        for name, env, exact, contains, fallback in (
            ("power", "NX_KEYD_POWER_DEV", "pmic_pwrkey", None, "/dev/input/event4"),
            ("volup", "NX_KEYD_VOLUP_DEV", "gpio-keys", None, "/dev/input/event1"),
            ("voldown", "NX_KEYD_VOLDOWN_DEV", "pmic_resin", None, "/dev/input/event5"),
            ("jack", "NX_KEYD_JACK_DEV", None, "Button Jack", "/dev/input/event10"),
        ):
            path = os.environ.get(env) or discover_event(exact=exact, contains=contains, fallback=fallback)
            try:
                fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
                self.devs.append((fd, name, path))
                self.fds.append(fd)
                log("opened", name, path)
            except Exception as e:
                log("skip", name, path, e)

        self.max_b = max(1, read_int(BLMAX, 2047))
        cur = read_int(BL, 0)
        self.screen_lit = cur > 0
        self.saved_b = cur if cur > 0 else min(1000, self.max_b)
        log("initial brightness=%d max=%d screen_on=%s" % (cur, self.max_b, self.screen_lit))

        self.power_down = False
        self.power_t = 0.0
        self.power_consumed = False
        self.power_long = False
        self.power_woke = False

        self.vol_down_down = False
        self.vol_down_t = 0.0
        self.vol_down_chord = False
        self.vol_up_down = False

        self.menu_proc = None

    # ---------- actions ----------
    def screen_off(self):
        cur = read_int(BL, 0)
        if cur > 0:
            self.saved_b = max(1, min(cur, self.max_b))
        if write_brightness(0):
            self.screen_lit = False
            log("screen OFF saved_brightness=%d" % self.saved_b)

    def screen_on(self):
        v = self.saved_b if self.saved_b > 0 else min(1000, self.max_b)
        v = max(1, min(v, self.max_b))
        if write_brightness(v):
            self.screen_lit = True
            log("screen ON brightness=%d" % v)

    def get_volume(self):
        try:
            r = subprocess.run(
                [WPCTL, "get-volume", "@DEFAULT_AUDIO_SINK@"],
                capture_output=True, text=True, timeout=2,
            )
            return (r.stdout or r.stderr).strip()
        except Exception as e:
            return "err:%s" % e

    def adjust_volume(self, delta):
        if os.environ.get("NX_KEYD_NO_VOLUME"):
            log("volume step skipped (NX_KEYD_NO_VOLUME) delta=%d" % delta)
            return
        step = "%d%%%s" % (STEP_PCT, "+" if delta > 0 else "-")
        candidates = [
            [WPCTL, "set-volume", "-l", VOL_LIMIT, "@DEFAULT_AUDIO_SINK@", step],
            [WPCTL, "-l", VOL_LIMIT, "set-volume", "@DEFAULT_AUDIO_SINK@", step],
            [WPCTL, "set-volume", "@DEFAULT_AUDIO_SINK@", step],
        ]
        rc = -1
        err = ""
        for cmd in candidates:
            try:
                r = subprocess.run(cmd, capture_output=True, text=True, timeout=3)
                rc = r.returncode
                err = (r.stderr or r.stdout or "").strip()
                if rc == 0:
                    log("volume %s (%s) -> %s" % (step, " ".join(cmd[1:]), self.get_volume()))
                    return
            except Exception as e:
                err = str(e)
        log("volume %s FAILED rc=%s err=%s" % (step, rc, err))

    def take_screenshot(self):
        try:
            os.makedirs(SHOTDIR, exist_ok=True)
            ts = time.strftime("%Y%m%d-%H%M%S")
            path = os.path.join(SHOTDIR, "Screenshot_%s.png" % ts)
            n = 1
            while os.path.exists(path):
                path = os.path.join(SHOTDIR, "Screenshot_%s-%d.png" % (ts, n))
                n += 1
            log("screenshot -> %s" % path)
            err_path = "/tmp/nx-keyd-screenshot.err"
            try:
                errf = open(err_path, "ab")
            except Exception:
                errf = subprocess.DEVNULL
            p = subprocess.Popen(
                [SPECTACLE, "-b", "-f", "-n", "-o", path],
                stdout=subprocess.DEVNULL, stderr=errf, stdin=subprocess.DEVNULL,
                close_fds=True,
            )

            def waiter():
                try:
                    rc = p.wait(timeout=15)
                except Exception:
                    rc = -999
                log("screenshot done rc=%s path=%s exists=%s" % (rc, path, os.path.exists(path)))
                try:
                    subprocess.run(
                        [NOTIFY, "-a", "NX 截图", "-i", "camera-photo", "-t", "1500",
                         "已截屏", os.path.basename(path)],
                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=3,
                    )
                except Exception:
                    pass

            threading.Thread(target=waiter, daemon=True).start()
        except Exception as e:
            log("screenshot failed:", e)

    def open_power_menu(self):
        if self.menu_proc is not None and self.menu_proc.poll() is None:
            log("power menu already open")
            return
        log("opening power menu")
        try:
            self.menu_proc = subprocess.Popen(
                [MENU], stdin=subprocess.DEVNULL, close_fds=True
            )
        except Exception as e:
            log("power menu launch failed:", e)

    # ---------- input handling ----------
    def on_key(self, name, code, value):
        now = time.monotonic()
        if code == KEY_POWER:
            if value == 1:
                if self.power_down:
                    return
                self.power_down = True
                self.power_t = now
                self.power_consumed = False
                self.power_long = False
                self.power_woke = False
                if not self.screen_lit:
                    self.screen_on()
                    self.power_woke = True
                    return
                # Chord: Volume Down held, then Power pressed -> screenshot.
                if self.vol_down_down and not self.vol_down_chord:
                    log("chord: power+volumedown -> screenshot")
                    self.take_screenshot()
                    self.power_consumed = True
                    self.vol_down_chord = True
            elif value == 0:
                if not self.power_down:
                    return
                self.power_down = False
                if not self.power_consumed and not self.power_long and not self.power_woke:
                    if self.screen_lit:
                        self.screen_off()
                self.power_woke = False
        elif code == KEY_VOLUMEDOWN:
            if value == 1:
                if self.vol_down_down:
                    return
                self.vol_down_down = True
                self.vol_down_t = now
                self.vol_down_chord = False
                if self.power_down and not self.power_consumed and not self.power_long:
                    log("chord: power+volumedown -> screenshot")
                    self.take_screenshot()
                    self.power_consumed = True
                    self.vol_down_chord = True
            elif value == 0:
                if not self.vol_down_down:
                    return
                self.vol_down_down = False
                if not self.vol_down_chord:
                    self.adjust_volume(-1)
                self.vol_down_chord = False
        elif code == KEY_VOLUMEUP:
            if value == 1:
                if self.vol_up_down:
                    return
                self.vol_up_down = True
                self.adjust_volume(+1)
            elif value == 0:
                self.vol_up_down = False

    def run(self):
        if not self.fds:
            log("no input devices available; exiting")
            return 1
        log("key daemon running (power long=%.2fs, vol step=%d%%, limit=%s)" %
            (POWER_LONG_SEC, STEP_PCT, VOL_LIMIT))
        while True:
            timeout = 0.1
            if self.power_down and not self.power_consumed and not self.power_long:
                rem = POWER_LONG_SEC - (time.monotonic() - self.power_t)
                if rem <= 0:
                    self.power_long = True
                    self.power_consumed = True
                    log("power long press -> menu")
                    self.open_power_menu()
                    timeout = 0.05
                else:
                    timeout = min(timeout, rem)
            try:
                r, _, _ = select.select(self.fds, [], [], timeout)
            except InterruptedError:
                continue
            for fd in r:
                try:
                    data = os.read(fd, EVENT_FMT.size * 64)
                except BlockingIOError:
                    continue
                except OSError as e:
                    log("read error fd=%d: %s" % (fd, e))
                    continue
                if not data:
                    continue
                name = next((n for f, n, p in self.devs if f == fd), str(fd))
                for off in range(0, len(data) - EVENT_FMT.size + 1, EVENT_FMT.size):
                    sec, usec, typ, code, val = EVENT_FMT.unpack_from(data, off)
                    if typ != EV_KEY:
                        continue
                    if code not in (KEY_POWER, KEY_VOLUMEUP, KEY_VOLUMEDOWN):
                        continue
                    try:
                        self.on_key(name, code, val)
                    except Exception as e:
                        log("on_key error:", e)
        return 0

    def cleanup(self):
        if self.menu_proc is not None and self.menu_proc.poll() is None:
            try:
                self.menu_proc.terminate()
            except Exception:
                pass
        for fd, _, _ in self.devs:
            try:
                os.close(fd)
            except Exception:
                pass


def main():
    d = KeyDaemon()

    def _stop(signum, frame):
        log("signal", signum, "exiting")
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)
    try:
        rc = d.run()
    except SystemExit:
        rc = 0
    finally:
        d.cleanup()
        log("key daemon stopped")
    return rc


if __name__ == "__main__":
    sys.exit(main())
