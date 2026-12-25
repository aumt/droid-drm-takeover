#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <xf86drm.h>
#include <xf86drmMode.h>

/*
 * LD_PRELOAD shim for gamescope on NX729J vendor msm DRM (5.15.104).
 *
 * 3. Touch connector association: goodix_ts is a virtual input device with no
 *    i2c/spi parent, so gamescope's wlserver_touch_associate_connector() never
 *    links it to the internal DSI-1 connector and skips its orientation-aware
 *    touch mapping. The Game Mode udev record sets NX_TOUCH_INTERNAL=1; report
 *    subsystem "i2c" for that device so gamescope associates it with the
 *    internal connector and applies its own dynamic orientation transform.
 *
 * 1. DRM_CAP_ADDFB2_MODIFIERS (0x10): the vendor KMS driver has no
 *    IN_FORMATS blobs, so format-modifier scanout is unusable. Report the
 *    capability as unsupported so gamescope creates linear (modifier-less)
 *    scanout buffers.
 * 2. Plane alpha property: the vendor driver exposes alpha as 0..255 while
 *    libliftoff/gamescope expect the standard DRM 0..65535 range and reject
 *    the plane as incompatible (EINVAL on every flip). Widen the range in the
 *    drmModeGetProperty result seen by libliftoff, then scale the value back
 *    down to 0..255 in drmModeAtomicAddProperty before it reaches the kernel.
 */

static void *g_libdrm;
static int (*real_drmGetCap)(int, uint64_t, uint64_t *);
static drmModePropertyPtr (*real_drmModeGetProperty)(int, uint32_t);
static int (*real_drmModeAtomicAddProperty)(drmModeAtomicReqPtr, uint32_t, uint32_t, uint64_t);

#define MAX_ALPHA_PROPS 64
static uint32_t g_alpha_props[MAX_ALPHA_PROPS];
static int g_alpha_props_len;

static void init_real(void) {
    if (g_libdrm) return;
    g_libdrm = dlopen("/usr/lib64/libdrm.so.2", RTLD_NOW | RTLD_LOCAL);
    if (!g_libdrm) g_libdrm = dlopen("libdrm.so.2", RTLD_NOW | RTLD_NOLOAD);
    if (!g_libdrm) return;
    real_drmGetCap = dlsym(g_libdrm, "drmGetCap");
    real_drmModeGetProperty = dlsym(g_libdrm, "drmModeGetProperty");
    real_drmModeAtomicAddProperty = dlsym(g_libdrm, "drmModeAtomicAddProperty");
}

struct udev_device;
static void *g_libudev;
static const char *(*real_udev_device_get_subsystem)(struct udev_device *);
static const char *(*real_udev_device_get_property_value)(struct udev_device *, const char *);

static void init_udev(void) {
    if (g_libudev) return;
    g_libudev = dlopen("/usr/lib64/libudev.so.1", RTLD_NOW | RTLD_LOCAL);
    if (!g_libudev) g_libudev = dlopen("libudev.so.1", RTLD_NOW | RTLD_LOCAL);
    if (!g_libudev) return;
    real_udev_device_get_subsystem = dlsym(g_libudev, "udev_device_get_subsystem");
    real_udev_device_get_property_value = dlsym(g_libudev, "udev_device_get_property_value");
}

const char *udev_device_get_subsystem(struct udev_device *dev) {
    init_udev();
    if (real_udev_device_get_property_value && dev) {
        const char *flag = real_udev_device_get_property_value(dev, "NX_TOUCH_INTERNAL");
        if (flag && strcmp(flag, "1") == 0)
            return "i2c";
    }
    if (!real_udev_device_get_subsystem) return NULL;
    return real_udev_device_get_subsystem(dev);
}

/* Only gamescope itself should have the shim; don't leak to Xwayland/Steam. */
__attribute__((constructor)) static void nxdrm_ctor(void) {
    unsetenv("LD_PRELOAD");
}

static int is_alpha_prop(uint32_t property_id) {
    for (int i = 0; i < g_alpha_props_len; i++)
        if (g_alpha_props[i] == property_id) return 1;
    return 0;
}

static void remember_alpha_prop(uint32_t property_id) {
    if (is_alpha_prop(property_id) || g_alpha_props_len >= MAX_ALPHA_PROPS) return;
    g_alpha_props[g_alpha_props_len++] = property_id;
}

int drmGetCap(int fd, uint64_t capability, uint64_t *value) {
    init_real();
    if (!real_drmGetCap) return -1;
    if (capability == 0x10 /* DRM_CAP_ADDFB2_MODIFIERS */) {
        if (value) *value = 0;
        return 0;
    }
    return real_drmGetCap(fd, capability, value);
}

drmModePropertyPtr drmModeGetProperty(int fd, uint32_t property_id) {
    init_real();
    if (!real_drmModeGetProperty) return NULL;
    drmModePropertyPtr p = real_drmModeGetProperty(fd, property_id);
    if (p && strcmp(p->name, "alpha") == 0 && p->count_values >= 2 && p->values[1] == 255) {
        remember_alpha_prop(p->prop_id);
        p->values[1] = 65535;
    }
    return p;
}

int drmModeAtomicAddProperty(drmModeAtomicReqPtr req, uint32_t object_id, uint32_t property_id, uint64_t value) {
    init_real();
    if (!real_drmModeAtomicAddProperty) return -1;
    if (is_alpha_prop(property_id) && value > 255) {
        uint64_t scaled = (value * 255 + 32767) / 65535;
        if (scaled > 255) scaled = 255;
        value = scaled;
    }
    return real_drmModeAtomicAddProperty(req, object_id, property_id, value);
}
