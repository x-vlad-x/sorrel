/*
 * v4l2_hide_nodes.c -- LD_PRELOAD shim that makes open()/openat() of selected device nodes fail
 * with ENOENT inside the preloaded process ONLY. Used to make FFmpeg's *_v4l2m2m decoders skip the
 * v4l2loopback camera nodes (/dev/video4..7 on the FLX1s) that otherwise shadow the real
 * mtk-vcodec-dec node: FFmpeg's v4l2_m2m probes /dev/video* in readdir() order and has no
 * "device" option, and the loopback nodes accept any format in the probe but fail at REQBUFS (EBUSY).
 *
 *     gcc -O1 -shared -fPIC -o v4l2_hide_nodes.so v4l2_hide_nodes.c -ldl
 *     V4L2_HIDE=/dev/video4,/dev/video5,/dev/video6,/dev/video7 LD_PRELOAD=./v4l2_hide_nodes.so ffmpeg ...
 *
 * Default V4L2_HIDE is exactly that list. Nothing on the system is changed.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>

static int hidden(const char *path)
{
    if (!path) return 0;
    const char *list = getenv("V4L2_HIDE");
    if (!list) list = "/dev/video4,/dev/video5,/dev/video6,/dev/video7";
    size_t plen = strlen(path);
    const char *p = list;
    while (*p) {
        const char *q = strchr(p, ',');
        size_t n = q ? (size_t)(q - p) : strlen(p);
        if (n == plen && !strncmp(p, path, n)) return 1;
        if (!q) break;
        p = q + 1;
    }
    return 0;
}

static int get_mode(int flags, va_list ap)
{
    if (flags & (O_CREAT | O_TMPFILE)) return va_arg(ap, int);
    return 0;
}

#define WRAP_OPEN(NAME)                                                                   \
    int NAME(const char *path, int flags, ...)                                            \
    {                                                                                     \
        static int (*real)(const char *, int, ...) = NULL;                                \
        if (!real) real = dlsym(RTLD_NEXT, #NAME);                                        \
        if (hidden(path)) { errno = ENOENT; return -1; }                                  \
        va_list ap; va_start(ap, flags); int mode = get_mode(flags, ap); va_end(ap);      \
        return real(path, flags, mode);                                                   \
    }
#define WRAP_OPENAT(NAME)                                                                 \
    int NAME(int dirfd, const char *path, int flags, ...)                                 \
    {                                                                                     \
        static int (*real)(int, const char *, int, ...) = NULL;                           \
        if (!real) real = dlsym(RTLD_NEXT, #NAME);                                        \
        if (hidden(path)) { errno = ENOENT; return -1; }                                  \
        va_list ap; va_start(ap, flags); int mode = get_mode(flags, ap); va_end(ap);      \
        return real(dirfd, path, flags, mode);                                            \
    }

WRAP_OPEN(open)
WRAP_OPEN(open64)
WRAP_OPENAT(openat)
WRAP_OPENAT(openat64)
