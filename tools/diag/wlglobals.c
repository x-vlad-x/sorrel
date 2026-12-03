/*
 * wlglobals.c -- list the wl_registry globals advertised by the running Wayland compositor
 * (substitute for wayland-info, which is not installed on FuriOS). Read-only: it binds nothing.
 *
 *     gcc -O1 -o wlglobals wlglobals.c -ldl
 *     WAYLAND_DISPLAY=wayland-0 XDG_RUNTIME_DIR=/run/user/<uid> ./wlglobals
 *
 * Uses dlopen on libwayland-client.so.0 so no wayland headers are needed.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct wl_proxy;
struct wl_interface;
struct registry_listener {
    void (*global)(void *data, struct wl_proxy *registry, uint32_t name, const char *interface, uint32_t version);
    void (*global_remove)(void *data, struct wl_proxy *registry, uint32_t name);
};

static int count = 0;
static const char *interesting[] = {"zwp_linux_dmabuf_v1", "android_wlegl", "wl_drm", "wl_shm", "wp_linux_drm_syncobj_manager_v1",
                                    "wp_presentation", "zwp_linux_explicit_synchronization_v1", "wp_viewporter",
                                    "wp_fractional_scale_manager_v1", "xdg_wm_base", "zwlr_layer_shell_v1", "wp_single_pixel_buffer_manager_v1",
                                    "zxdg_decoration_manager_v1", "wp_tearing_control_manager_v1", "zwp_idle_inhibit_manager_v1",
                                    "wp_content_type_manager_v1", "zwp_text_input_manager_v3", "wp_color_manager_v1",
                                    "zwp_pointer_gestures_v1", "zwp_tablet_manager_v2", "ext_foreign_toplevel_list_v1",
                                    "zwlr_screencopy_manager_v1", "wp_security_context_manager_v1", "wp_fifo_manager_v1",
                                    "wp_commit_timing_manager_v1", "zwp_relative_pointer_manager_v1", "zwp_pointer_constraints_v1",
                                    "wp_alpha_modifier_v1", "xdg_activation_v1", "wp_cursor_shape_manager_v1", "zwp_primary_selection_device_manager_v1",
                                    "ext_image_copy_capture_manager_v1", "ext_image_capture_source_v1", NULL};
static int seen[64];

static void on_global(void *data, struct wl_proxy *reg, uint32_t name, const char *iface, uint32_t version)
{
    (void)data; (void)reg;
    printf("  %3u  %-52s v%u\n", name, iface, version);
    count++;
    for (int i = 0; interesting[i]; i++) if (!strcmp(interesting[i], iface)) seen[i] = version ? (int)version : -1;
}
static void on_global_remove(void *data, struct wl_proxy *reg, uint32_t name) { (void)data; (void)reg; (void)name; }

int main(void)
{
    void *h = dlopen("libwayland-client.so.0", RTLD_NOW);
    if (!h) { printf("dlopen libwayland-client.so.0 failed: %s\n", dlerror()); return 2; }
    void *(*p_connect)(const char *) = dlsym(h, "wl_display_connect");
    void (*p_disconnect)(void *) = dlsym(h, "wl_display_disconnect");
    int (*p_roundtrip)(void *) = dlsym(h, "wl_display_roundtrip");
    struct wl_proxy *(*p_marshal_flags)(struct wl_proxy *, uint32_t, const struct wl_interface *, uint32_t, uint32_t, ...) = dlsym(h, "wl_proxy_marshal_flags");
    uint32_t (*p_get_version)(struct wl_proxy *) = dlsym(h, "wl_proxy_get_version");
    int (*p_add_listener)(struct wl_proxy *, void (**)(void), void *) = dlsym(h, "wl_proxy_add_listener");
    void (*p_proxy_destroy)(struct wl_proxy *) = dlsym(h, "wl_proxy_destroy");
    const struct wl_interface *registry_iface = dlsym(h, "wl_registry_interface");
    if (!p_connect || !p_disconnect || !p_roundtrip || !p_marshal_flags || !p_get_version || !p_add_listener || !registry_iface) {
        printf("missing libwayland-client symbols (need libwayland >= 1.20 for wl_proxy_marshal_flags)\n");
        return 2;
    }
    void *dpy = p_connect(NULL);
    if (!dpy) { printf("wl_display_connect(NULL) failed (WAYLAND_DISPLAY=%s XDG_RUNTIME_DIR=%s)\n",
                       getenv("WAYLAND_DISPLAY") ? getenv("WAYLAND_DISPLAY") : "(unset)", getenv("XDG_RUNTIME_DIR") ? getenv("XDG_RUNTIME_DIR") : "(unset)"); return 3; }
    printf("wlglobals v1: connected to WAYLAND_DISPLAY=%s\n", getenv("WAYLAND_DISPLAY") ? getenv("WAYLAND_DISPLAY") : "(default)");
    /* wl_display_get_registry == opcode 1 on wl_display */
    struct wl_proxy *reg = p_marshal_flags((struct wl_proxy *)dpy, 1, registry_iface, p_get_version((struct wl_proxy *)dpy), 0, NULL);
    if (!reg) { printf("wl_display_get_registry failed\n"); p_disconnect(dpy); return 3; }
    static struct registry_listener lst = {on_global, on_global_remove};
    p_add_listener(reg, (void (**)(void))&lst, NULL);
    printf("globals:\n");
    p_roundtrip(dpy);
    p_roundtrip(dpy);
    printf("total globals: %d\n\ninteresting globals:\n", count);
    for (int i = 0; interesting[i]; i++) printf("  %-48s %s\n", interesting[i], seen[i] ? "YES" : "no");
    if (p_proxy_destroy) p_proxy_destroy(reg);
    p_disconnect(dpy);
    return 0;
}
