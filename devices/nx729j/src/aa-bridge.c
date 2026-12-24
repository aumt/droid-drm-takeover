#define _GNU_SOURCE
/* aa-bridge-nx2: continuously-active AAudio sink for the Armada DRM takeover.
 *
 * Key properties:
 *  - Starts before system_server is frozen and writes silence continuously so
 *    AudioFlinger never puts the track in standby / never restarts AudioPolicy.
 *  - Accepts the container feeder at any time (TCP 127.0.0.1:$PORT).
 *  - Writes available real PCM immediately (no waiting for a full burst), which
 *    avoids the 40ms chunk quantization / underruns with PipeWire's 20-40ms
 *    delivery cadence.
 *  - Falls back to small (256-frame) silence chunks while idle, so switching
 *    between silence and real audio is fast.
 */
#include <arpa/inet.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

typedef void AAudioStreamBuilder;
typedef void AAudioStream;

static struct {
  void* h;
  AAudioStreamBuilder* (*create)(void** outSlot);
  void (*setDirection)(AAudioStreamBuilder*, int32_t);
  void (*setSampleRate)(AAudioStreamBuilder*, int32_t);
  void (*setChannelCount)(AAudioStreamBuilder*, int32_t);
  void (*setFormat)(AAudioStreamBuilder*, int32_t);
  void (*setPerformanceMode)(AAudioStreamBuilder*, int32_t);
  void (*setSharingMode)(AAudioStreamBuilder*, int32_t);
  void (*setUsage)(AAudioStreamBuilder*, int32_t);
  void (*setBufferCapacity)(AAudioStreamBuilder*, int32_t);
  int32_t (*open)(AAudioStreamBuilder*, AAudioStream**);
  int32_t (*start)(AAudioStream*);
  int32_t (*write)(AAudioStream*, const void*, int32_t, int64_t);
  int32_t (*stop)(AAudioStream*);
  int32_t (*close)(AAudioStream*);
  int32_t (*getSampleRate)(const AAudioStream*);
  int32_t (*getChannelCount)(const AAudioStream*);
  int32_t (*getFormat)(const AAudioStream*);
  int32_t (*burst)(const AAudioStream*);
  int32_t (*capacity)(const AAudioStream*);
  int32_t (*getBufSize)(const AAudioStream*);
  int32_t (*setBufSize)(AAudioStream*, int32_t);
  int32_t (*getPerf)(const AAudioStream*);
  int32_t (*getShare)(const AAudioStream*);
  int32_t (*xrun)(const AAudioStream*);
  int32_t (*written)(const AAudioStream*);
  int32_t (*deviceId)(const AAudioStream*);
  const char* (*resultText)(int32_t);
} A;

#define S(field, name) do { *(void**)&A.field = dlsym(A.h, name); } while (0)

static int env(const char* k, int dflt) {
  const char* v = getenv(k);
  return v ? atoi(v) : dflt;
}
static int64_t nowms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}
static int set_nonblock(int fd) {
  int fl = fcntl(fd, F_GETFL, 0);
  if (fl < 0) return -1;
  return fcntl(fd, F_SETFL, fl | O_NONBLOCK);
}

int main(int argc, char** argv) {
  const char* path = argc > 1 ? argv[1] : "/data/local/tmp/audio.fifo";
  int port = env("PORT", 0);
  signal(SIGPIPE, SIG_IGN);

  A.h = dlopen("libaaudio.so", RTLD_NOW | RTLD_GLOBAL);
  if (!A.h) { fprintf(stderr, "dlopen libaaudio: %s\n", dlerror()); return 2; }
  S(create, "AAudio_createStreamBuilder");
  S(setDirection, "AAudioStreamBuilder_setDirection");
  S(setSampleRate, "AAudioStreamBuilder_setSampleRate");
  S(setChannelCount, "AAudioStreamBuilder_setChannelCount");
  S(setFormat, "AAudioStreamBuilder_setFormat");
  S(setPerformanceMode, "AAudioStreamBuilder_setPerformanceMode");
  S(setSharingMode, "AAudioStreamBuilder_setSharingMode");
  S(setUsage, "AAudioStreamBuilder_setUsage");
  S(setBufferCapacity, "AAudioStreamBuilder_setBufferCapacityInFrames");
  S(open, "AAudioStreamBuilder_openStream");
  S(start, "AAudioStream_requestStart");
  S(write, "AAudioStream_write");
  S(stop, "AAudioStream_requestStop");
  S(close, "AAudioStream_close");
  S(getSampleRate, "AAudioStream_getSampleRate");
  S(getChannelCount, "AAudioStream_getChannelCount");
  S(getFormat, "AAudioStream_getFormat");
  S(burst, "AAudioStream_getFramesPerBurst");
  S(capacity, "AAudioStream_getBufferCapacityInFrames");
  S(getBufSize, "AAudioStream_getBufferSizeInFrames");
  S(setBufSize, "AAudioStream_setBufferSizeInFrames");
  S(getPerf, "AAudioStream_getPerformanceMode");
  S(getShare, "AAudioStream_getSharingMode");
  S(xrun, "AAudioStream_getXRunCount");
  S(written, "AAudioStream_getFramesWritten");
  S(deviceId, "AAudioStream_getDeviceId");
  *(void**)&A.resultText = dlsym(A.h, "AAudio_convertResultToText");
  if (!A.create || !A.open || !A.start || !A.write || !A.burst || !A.written) return 3;

  const int sr = env("SR", 48000), ch = env("CH", 2), fmt = env("FMT", 1);
  const int apm = env("APM", 10), shr = env("SHR", 0);
  int sample_bytes = 2;
  if (fmt == 2 || fmt == 4) sample_bytes = 4;
  else if (fmt == 3) sample_bytes = 3;
  const int bpf = ch * sample_bytes;
  const int cap_mul = env("CAPMUL", 0);
  const int bsize_mul = env("BSIZEMUL", 0);

  AAudioStreamBuilder* slot = NULL;
  AAudioStreamBuilder* b = A.create((void**)&slot);
  if (!b) b = slot;
  if (!b) { fprintf(stderr, "createStreamBuilder failed\n"); return 4; }
  A.setDirection(b, 0);
  A.setSampleRate(b, sr);
  A.setChannelCount(b, ch);
  A.setFormat(b, fmt);
  A.setPerformanceMode(b, apm);
  A.setSharingMode(b, shr);
  if (A.setUsage) A.setUsage(b, 1);
  /* We can only size capacity via the builder; a generous capacity avoids the
   * HAL rejecting a larger buffer size later. */
  if (A.setBufferCapacity && cap_mul > 0) {
    /* Estimate burst; will be re-clamped by HAL. */
    A.setBufferCapacity(b, 1922 * cap_mul);
  }
  AAudioStream* st = NULL;
  int32_t rc = A.open(b, &st);
  if (rc != 0 || !st) {
    fprintf(stderr, "openStream rc=%d %s\n", rc, A.resultText ? A.resultText(rc) : "");
    return 5;
  }
  int burst = A.burst(st);
  if (burst <= 0) burst = 1922;
  if (A.setBufferCapacity && cap_mul > 0 && A.capacity(st) < burst * cap_mul) {
    /* can't change capacity after open; informational only */
  }
  if (A.setBufSize && bsize_mul > 0) {
    int32_t want = burst * bsize_mul;
    int32_t got = A.setBufSize(st, want);
    if (got < 0) {
      fprintf(stderr, "setBufferSizeInFrames(%d) rc=%d\n", want, got);
    }
  }
  printf("STREAM sr=%d ch=%d fmt=%d burst=%d cap=%d bsize=%d perf=%d share=%d device=%d\n",
         A.getSampleRate(st), A.getChannelCount(st), A.getFormat(st),
         burst, A.capacity(st), A.getBufSize ? A.getBufSize(st) : -1,
         A.getPerf ? A.getPerf(st) : -1, A.getShare ? A.getShare(st) : -1,
         A.deviceId ? A.deviceId(st) : -1);
  fflush(stdout);
  rc = A.start(st);
  if (rc != 0) {
    fprintf(stderr, "requestStart rc=%d %s\n", rc, A.resultText ? A.resultText(rc) : "");
    A.close(st);
    return 6;
  }

  int srv = -1;
  int fd = -1;
  if (port > 0) {
    srv = socket(AF_INET, SOCK_STREAM, 0);
    if (srv < 0) { fprintf(stderr, "socket: %s\n", strerror(errno)); return 7; }
    int one = 1;
    setsockopt(srv, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    struct sockaddr_in a;
    memset(&a, 0, sizeof a);
    a.sin_family = AF_INET;
    a.sin_port = htons((uint16_t)port);
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(srv, (struct sockaddr*)&a, sizeof a) || listen(srv, 4)) {
      fprintf(stderr, "bind/listen %d: %s\n", port, strerror(errno));
      close(srv);
      return 7;
    }
    set_nonblock(srv);
    printf("LISTENING port=%d (silence keepalive)\n", port);
  } else {
    fd = open(path, O_RDONLY | O_NONBLOCK);
    if (fd < 0) {
      fprintf(stderr, "open %s: %s\n", path, strerror(errno));
      A.stop(st); A.close(st);
      return 7;
    }
  }
  fflush(stdout);

  const int MAX_IN_FRAMES = burst * 4;
  size_t inmax = (size_t)MAX_IN_FRAMES * bpf;
  uint8_t* inbuf = calloc(1, inmax + 16);
  const int SIL_FRAMES = env("SIL", 256) > 0 ? env("SIL", 256) : 256;
  size_t silbytes = (size_t)SIL_FRAMES * bpf;
  uint8_t* silbuf = calloc(1, silbytes);
  if (!inbuf || !silbuf) { fprintf(stderr, "oom\n"); return 8; }

  size_t in_have = 0;
  int64_t t0 = nowms(), tReport = t0, lastLogErr = 0;
  int64_t framesFed = 0, framesSilence = 0;
  int errStreak = 0;

  while (1) {
    /* Accept/replace feeder connection. */
    if (srv >= 0) {
      int c = accept4(srv, NULL, NULL, SOCK_NONBLOCK | SOCK_CLOEXEC);
      if (c >= 0) {
        if (fd >= 0) close(fd);
        fd = c;
        in_have = 0;
        int one = 1;
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
        int quick = 1;
        setsockopt(fd, IPPROTO_TCP, TCP_QUICKACK, &quick, sizeof quick);
        int big = 1 << 20;
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &big, sizeof big);
        printf("[%lldms] SRC connected\n", (long long)(nowms() - t0));
        fflush(stdout);
      }
    }

    /* Drain whatever real PCM is available (non-blocking). */
    if (fd >= 0) {
      while (in_have < inmax) {
        ssize_t n = read(fd, inbuf + in_have, inmax - in_have);
        if (n > 0) {
          in_have += (size_t)n;
        } else if (n == 0) {
          printf("[%lldms] SRC EOF\n", (long long)(nowms() - t0));
          fflush(stdout);
          close(fd);
          fd = -1;
          break;
        } else {
          if (errno == EINTR) continue;
          if (errno == EAGAIN || errno == EWOULDBLOCK) break;
          printf("[%lldms] SRC read err: %s\n", (long long)(nowms() - t0), strerror(errno));
          fflush(stdout);
          close(fd);
          fd = -1;
          break;
        }
      }
    }

    int have_frames = (int)(in_have / bpf);
    if (have_frames > 0) {
      int frames = have_frames;
      if (frames > MAX_IN_FRAMES) frames = MAX_IN_FRAMES;
      int sent = 0;
      while (sent < frames) {
        int32_t w = A.write(st, inbuf + (size_t)sent * bpf, frames - sent, 100 * 1000 * 1000);
        if (w < 0) {
          errStreak++;
          int64_t now = nowms();
          if (now - lastLogErr > 1000) {
            fprintf(stderr, "[%lldms] write rc=%d %s (streak=%d)\n",
                    (long long)(now - t0), w,
                    (A.resultText && w > -1000) ? A.resultText(w) : "", errStreak);
            fflush(stderr);
            lastLogErr = now;
          }
          usleep(20 * 1000);
          if (errStreak > 400) break; /* avoid wedging forever */
          continue;
        }
        if (w == 0) { usleep(1000); continue; }
        errStreak = 0;
        sent += w;
      }
      size_t used = (size_t)sent * bpf;
      if (used > 0) {
        if (used < in_have) memmove(inbuf, inbuf + used, in_have - used);
        in_have -= used;
        framesFed += sent;
      }
    } else {
      /* No real audio: keep the AAudio track continuously fed with short
       * silence chunks so it never enters standby. */
      int sent = 0;
      while (sent < SIL_FRAMES) {
        int32_t w = A.write(st, silbuf + (size_t)sent * bpf, SIL_FRAMES - sent, 100 * 1000 * 1000);
        if (w < 0) {
          errStreak++;
          int64_t now = nowms();
          if (now - lastLogErr > 1000) {
            fprintf(stderr, "[%lldms] silence write rc=%d %s (streak=%d)\n",
                    (long long)(now - t0), w,
                    (A.resultText && w > -1000) ? A.resultText(w) : "", errStreak);
            fflush(stderr);
            lastLogErr = now;
          }
          usleep(20 * 1000);
          if (errStreak > 400) break;
          continue;
        }
        if (w == 0) { usleep(1000); continue; }
        errStreak = 0;
        sent += w;
      }
      framesSilence += sent;
    }

    int64_t now = nowms();
    if (now - tReport >= 2000) {
      printf("t=%lldms fed=%lld silence=%lld framesWritten=%lld xrun=%d src=%d have=%zu\n",
             (long long)(now - t0), (long long)framesFed,
             (long long)framesSilence, (long long)A.written(st),
             A.xrun(st), fd, in_have);
      fflush(stdout);
      tReport = now;
    }
  }
}
