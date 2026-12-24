// nx-bt-bridge.cpp — NX729J vendored HIDL Bluetooth HAL -> kernel hci0 bridge
//
// Runs on the Android host (root) during DRM takeover. Uses the vendor's own
// libbt-hidlclient.so (HIDL 1.0 IBluetoothHci client) and relays raw H4 packets
// between its tool socketpair and a pty with N_HCI/HCIUARTSETPROTO(H4), which
// registers hci0 in the shared kernel for the Armada container's BlueZ.
//
// The HAL still owns all power/regulator/firmware/glink work. This process
// never opens /dev/ttyHS0 or /dev/bt_cp_ctrl and never touches BtTpi.

#include <cerrno>
#include <chrono>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include <dlfcn.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/system_properties.h>
#include <termios.h>
#include <unistd.h>


#ifndef TIOCSETD
#define TIOCSETD 0x541b
#endif
#ifndef N_HCI
#define N_HCI 15
#endif
#ifndef N_TTY
#define N_TTY 0
#endif
#ifndef TIOCGPTN
#define TIOCGPTN 0x80045430
#endif
#ifndef TIOCSPTLCK
#define TIOCSPTLCK 0x40045431
#endif
#ifndef HCIUARTSETPROTO
#define HCIUARTSETPROTO 0x400455C8
#endif
#ifndef HCIUARTGETDEVICE
#define HCIUARTGETDEVICE 0x800455CA
#endif
#define HCI_UART_H4 0

static volatile sig_atomic_t g_run = 1;
static int g_mfd = -1;
static int g_sfd = -1;
static int g_hal_fd = -1;
static int g_fuse = 1;
static int g_debug = 0;

static unsigned long long g_to_kernel = 0;
static unsigned long long g_to_hal = 0;
static unsigned long long g_bad_frames = 0;
static unsigned long long g_dropped_frames = 0;

static void logmsg(const char* fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    fprintf(stderr, "[nx-bt] ");
    vfprintf(stderr, fmt, ap);
    va_end(ap);
    fprintf(stderr, "\n");
    fflush(stderr);
}

static void on_signal(int) { g_run = 0; }

// Non-trivial wrapper forces the AAPCS64 indirect-return (x8) convention used
// by android::sp<ProcessState> ProcessState::self().
struct HwbinderSP {
    void* ptr;
    ~HwbinderSP() {}
};

static bool start_hwbinder_threadpool() {
    void* hb = dlopen("/system/lib64/libhidlbase.so", RTLD_NOW | RTLD_GLOBAL);
    if (!hb) {
        logmsg("dlopen libhidlbase failed: %s", dlerror());
        return false;
    }
    typedef HwbinderSP (*self_t)(void);
    typedef void (*start_t)(void*);
    self_t ps_self = (self_t)dlsym(hb, "_ZN7android8hardware12ProcessState4selfEv");
    start_t ps_start = (start_t)dlsym(hb, "_ZN7android8hardware12ProcessState15startThreadPoolEv");
    if (!ps_self || !ps_start) {
        logmsg("dlsym ProcessState failed: %s", dlerror());
        return false;
    }
    HwbinderSP sp = ps_self();
    if (!sp.ptr) {
        logmsg("ProcessState::self() returned null");
        return false;
    }
    ps_start(sp.ptr);
    logmsg("hwbinder threadpool started (ps=%p)", sp.ptr);
    return true;
}

static bool attach_hci_pty() {
    int mfd = open("/dev/ptmx", O_RDWR | O_NOCTTY);
    if (mfd < 0) {
        logmsg("open /dev/ptmx failed: %s", strerror(errno));
        return false;
    }
    int n = -1;
    if (ioctl(mfd, TIOCGPTN, &n) < 0) {
        logmsg("TIOCGPTN failed: %s", strerror(errno));
        close(mfd);
        return false;
    }
    char sp[64];
    snprintf(sp, sizeof(sp), "/dev/pts/%d", n);
    int unlock = 0;
    ioctl(mfd, TIOCSPTLCK, &unlock);
    int sfd = open(sp, O_RDWR | O_NOCTTY);
    if (sfd < 0) {
        logmsg("open %s failed: %s", sp, strerror(errno));
        close(mfd);
        return false;
    }
    int fl = fcntl(mfd, F_GETFL, 0);
    if (fl >= 0) fcntl(mfd, F_SETFL, fl | O_NONBLOCK);

    int disc = N_HCI;
    if (ioctl(sfd, TIOCSETD, &disc) < 0) {
        logmsg("TIOCSETD N_HCI failed: %s", strerror(errno));
        close(sfd);
        close(mfd);
        return false;
    }
    int proto = HCI_UART_H4;
    if (ioctl(sfd, HCIUARTSETPROTO, proto) < 0) {
        logmsg("HCIUARTSETPROTO #1 failed: %s", strerror(errno));
    }
    // Legacy hci_uart needs a second setproto call on some vendor kernels.
    ioctl(sfd, HCIUARTSETPROTO, proto);
    int idx = -1;
    ioctl(sfd, HCIUARTGETDEVICE, &idx);
    g_mfd = mfd;
    g_sfd = sfd;
    logmsg("HCI pty attached: %s idx=%d", sp, idx);
    return true;
}

static bool write_full_fd(int fd, const uint8_t* buf, size_t len) {
    size_t off = 0;
    while (off < len) {
        ssize_t r = write(fd, buf + off, len - off);
        if (r > 0) {
            off += (size_t)r;
            continue;
        }
        if (r < 0 && errno == EINTR) continue;
        if (r < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
            struct pollfd pf = {fd, POLLOUT, 0};
            int pr = poll(&pf, 1, 500);
            if (pr > 0) continue;
            if (pr == 0) continue;
            logmsg("poll hal_fd write failed: %s", strerror(errno));
            return false;
        }
        logmsg("write hal_fd failed: %s", strerror(errno));
        return false;
    }
    return true;
}

// Whole-frame write into pty master (nonblocking): never leave a partial H4
// frame behind. May drop only if nothing has been written yet.
static bool write_pty_frame(const uint8_t* buf, size_t len) {
    size_t off = 0;
    auto t0 = std::chrono::steady_clock::now();
    while (off < len) {
        ssize_t r = write(g_mfd, buf + off, len - off);
        if (r > 0) {
            off += (size_t)r;
            continue;
        }
        if (r < 0 && errno == EINTR) continue;
        if (r < 0 && errno != EAGAIN && errno != EWOULDBLOCK) {
            logmsg("write pty failed: %s", strerror(errno));
            return false;
        }
        long long ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                           std::chrono::steady_clock::now() - t0).count();
        if (off == 0 && ms >= 1000) {
            ++g_dropped_frames;
            logmsg("dropping frame (%zu bytes) before any write (pty busy %lldms)", len, ms);
            return false;
        }
        if (off > 0 && ms > 30000) {
            ++g_dropped_frames;
            logmsg("ERROR: stuck mid-frame off=%zu/%zu for %lldms; pty desync likely", off, len, ms);
            return false;
        }
        struct pollfd pf = {g_mfd, POLLOUT, 0};
        poll(&pf, 1, 100);
    }
    return true;
}

static bool h4_need_more(const uint8_t* b, size_t n, size_t* total) {
    *total = 0;
    if (n == 0) return true;
    switch (b[0]) {
        case 0x01:
            if (n < 4) return true;
            *total = 4 + b[3];
            return false;
        case 0x02:
            if (n < 5) return true;
            *total = 5 + (size_t)(b[3] | (b[4] << 8));
            return false;
        case 0x03:
            if (n < 4) return true;
            *total = 4 + b[3];
            return false;
        case 0x04:
            if (n < 3) return true;
            *total = 3 + b[2];
            return false;
        case 0x05:
            if (n < 5) return true;
            *total = 5 + (size_t)(b[3] | (b[4] << 8));
            return false;
        default:
            *total = 0;
            return false;  // bad type
    }
}

struct H4Buffer {
    std::vector<uint8_t> buf;

    template <typename Fn>
    void feed(const uint8_t* d, size_t n, Fn on_frame) {
        buf.insert(buf.end(), d, d + n);
        size_t pos = 0;
        while (pos < buf.size()) {
            size_t total = 0;
            bool more = h4_need_more(buf.data() + pos, buf.size() - pos, &total);
            if (more) break;
            if (total == 0 || total < 3 || total > 0x10000) {
                ++g_bad_frames;
                logmsg("bad H4 byte 0x%02x at pos %zu (dropping 1 byte)", buf[pos], pos);
                pos += 1;
                continue;
            }
            if (buf.size() - pos < total) break;
            on_frame(buf.data() + pos, total);
            pos += total;
        }
        if (pos > 0) buf.erase(buf.begin(), buf.begin() + pos);
        if (buf.size() > 0x20000) {
            logmsg("H4 buffer overflow, clearing %zu bytes", buf.size());
            buf.clear();
        }
    }
};

// The WCN7850 vendor firmware returns Command Disallowed for Read Default
// Data Reporting (0x0c5a) even though it advertises support in Read Local
// Supported Commands. Kernel hci_req_sync treats that as fatal and never
// finishes HCI_SETUP (so BlueZ/mgmt never sees an index). Present a benign
// successful response (err_data_reporting=0) to the kernel instead.
static void maybe_fix_event(std::vector<uint8_t>& f) {
    if (f.size() >= 7 && f[0] == 0x04 && f[1] == 0x0e) {
        uint16_t op = (uint16_t)(f[4] | (f[5] << 8));
        uint8_t status = f[6];
        if (op == 0x0c5a && status != 0) {
            logmsg("rewrite Command Complete 0x0c5a status=0x%02x -> success", status);
            f = {0x04, 0x0e, 0x05, 0x01, 0x5a, 0x0c, 0x00, 0x00};
        }
    }
}

static bool framework_alive() {
    char val[64] = {0};
    __system_property_get("init.svc.surfaceflinger", val);
    return strcmp(val, "running") == 0;
}

int main(int argc, char** argv) {
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--no-fuse")) g_fuse = 0;
        if (!strcmp(argv[i], "--debug")) g_debug = 1;
    }
    signal(SIGTERM, on_signal);
    signal(SIGINT, on_signal);
    signal(SIGPIPE, SIG_IGN);

    if (!start_hwbinder_threadpool()) return 1;

    void* h = dlopen("/vendor/lib64/libbt-hidlclient.so", RTLD_NOW | RTLD_GLOBAL);
    if (!h) {
        logmsg("dlopen libbt-hidlclient failed: %s", dlerror());
        return 1;
    }
    typedef int (*init_t)(int, int*);
    typedef void (*close_t)(void);
    init_t init = (init_t)dlsym(h, "hidl_client_initialize");
    close_t closefn = (close_t)dlsym(h, "hidl_client_close");
    if (!init) {
        logmsg("dlsym hidl_client_initialize failed: %s", dlerror());
        return 1;
    }

    int hal_fd = -1;
    int rc = 0;
    for (int attempt = 0; attempt < 20 && g_run; attempt++) {
        hal_fd = -1;
        rc = init(0, &hal_fd);
        if (rc == 1 && hal_fd >= 0) break;
        logmsg("hidl_client_initialize attempt %d failed rc=%d fd=%d; retrying",
               attempt + 1, rc, hal_fd);
        usleep(500000);
    }
    if (!(rc == 1 && hal_fd >= 0)) {
        logmsg("FATAL: hidl_client_initialize failed (rc=%d fd=%d)", rc, hal_fd);
        return 2;
    }
    g_hal_fd = hal_fd;
    int hfl = fcntl(hal_fd, F_GETFL, 0);
    if (hfl >= 0) fcntl(hal_fd, F_SETFL, hfl | O_NONBLOCK);
    logmsg("HIDL HAL client ready: hal_fd=%d", hal_fd);

    if (!attach_hci_pty()) {
        logmsg("FATAL: attach_hci_pty failed");
        if (closefn) closefn();
        return 3;
    }
    logmsg("BRIDGE READY hal_fd=%d pty_master=%d", hal_fd, g_mfd);

    H4Buffer to_pty_buf;
    H4Buffer to_hal_buf;
    auto last_status = std::chrono::steady_clock::now();
    auto last_fuse = std::chrono::steady_clock::now();
    char tmp[4096];

    while (g_run) {
        struct pollfd pfds[2] = {
            {g_mfd, POLLIN, 0},
            {g_hal_fd, POLLIN, 0},
        };
        int s = poll(pfds, 2, 1000);
        if (s < 0) {
            if (errno == EINTR) continue;
            logmsg("poll failed: %s", strerror(errno));
            break;
        }
        if (s == 0) {
            // timeout: fuse/status check below
        }

        if (pfds[0].revents & POLLIN) {
            for (;;) {
                ssize_t r = read(g_mfd, tmp, sizeof(tmp));
                if (r > 0) {
                    to_hal_buf.feed((const uint8_t*)tmp, (size_t)r,
                        [&](const uint8_t* f, size_t n) {
                            ++g_to_hal;
                            if (g_debug) {
                                char dbg[160]; int dp = 0;
                                for (size_t j = 0; j < n && j < 24; j++)
                                    dp += snprintf(dbg + dp, sizeof(dbg) - dp, "%02x ", f[j]);
                                logmsg("K->H (%zu): %s", n, dbg);
                            }
                            write_full_fd(g_hal_fd, f, n);
                        });
                    continue;
                }
                if (r < 0 && errno == EINTR) continue;
                if (r < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) break;
                if (r == 0) {
                    logmsg("pty master EOF");
                    g_run = 0;
                    break;
                }
                logmsg("read pty master failed: %s", strerror(errno));
                g_run = 0;
                break;
            }
        }

        if (pfds[1].revents & POLLIN) {
            for (;;) {
                ssize_t r = read(g_hal_fd, tmp, sizeof(tmp));
                if (r > 0) {
                    to_pty_buf.feed((const uint8_t*)tmp, (size_t)r,
                        [&](const uint8_t* f, size_t n) {
                            ++g_to_kernel;
                            std::vector<uint8_t> frame(f, f + n);
                            maybe_fix_event(frame);
                            if (g_debug) {
                                char dbg[160]; int dp = 0;
                                for (size_t j = 0; j < frame.size() && j < 24; j++)
                                    dp += snprintf(dbg + dp, sizeof(dbg) - dp, "%02x ", frame[j]);
                                logmsg("H->K (%zu): %s", frame.size(), dbg);
                            }
                            write_pty_frame(frame.data(), frame.size());
                        });
                    continue;
                }
                if (r < 0 && errno == EINTR) continue;
                if (r < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) break;
                if (r == 0) {
                    logmsg("HAL socket EOF");
                    g_run = 0;
                    break;
                }
                logmsg("read HAL socket failed: %s", strerror(errno));
                g_run = 0;
                break;
            }
        }

        if ((pfds[0].revents | pfds[1].revents) & (POLLERR | POLLHUP | POLLNVAL)) {
            logmsg("poll error/hup mfd=%x hal=%x", pfds[0].revents, pfds[1].revents);
            g_run = 0;
            break;
        }

        auto now = std::chrono::steady_clock::now();
        if (g_fuse && now - last_fuse >= std::chrono::seconds(2)) {
            last_fuse = now;
            if (framework_alive()) {
                logmsg("fuse: surfaceflinger=running; exiting to hand HAL back to Android");
                break;
            }
        }
        if (now - last_status >= std::chrono::seconds(10)) {
            last_status = now;
            logmsg("status to_kernel=%llu to_hal=%llu bad=%llu dropped=%llu",
                   g_to_kernel, g_to_hal, g_bad_frames, g_dropped_frames);
        }
    }

    logmsg("stopping bridge (to_kernel=%llu to_hal=%llu)", g_to_kernel, g_to_hal);
    if (g_sfd >= 0) {
        int back = N_TTY;
        ioctl(g_sfd, TIOCSETD, &back);
        close(g_sfd);
        g_sfd = -1;
    }
    if (g_mfd >= 0) {
        close(g_mfd);
        g_mfd = -1;
    }
    if (closefn) closefn();
    return 0;
}
