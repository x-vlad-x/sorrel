/*
 * eglprobe.c -- read-only EGL / OpenGL ES capability probe (Furifox project, v1 2026-11-28)
 *
 * Everything is resolved with dlopen()/dlsym(), so no -dev headers or -lEGL/-lGLESv2 are needed:
 *     gcc -O1 -o eglprobe eglprobe.c -ldl
 * Run inside a Wayland session (needs WAYLAND_DISPLAY + XDG_RUNTIME_DIR; honours the system
 * __EGL_VENDOR_LIBRARY_FILENAMES / EGL_PLATFORM):
 *     ./eglprobe            # connect to Wayland, eglGetPlatformDisplay(EGL_PLATFORM_WAYLAND_KHR)
 *     ./eglprobe --no-wayland   # eglGetDisplay(EGL_DEFAULT_DISPLAY) only
 *     ./eglprobe --all-configs  # dump every EGLConfig (default: 8-bit RGB(A) configs only)
 *
 * It creates one ES3 (fallback ES2) context on a surfaceless/pbuffer target, queries strings,
 * limits and extension lists, checks for the extensions that matter for Firefox/WebRender and
 * for V4L2 dma-buf import, and tears everything down. It never creates a window and never draws.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <execinfo.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static const char *stage = "startup";
static void on_fatal_signal(int sig)
{
    char buf[256];
    int n = snprintf(buf, sizeof buf, "\n*** eglprobe caught signal %d during stage: %s\n", sig, stage);
    if (write(1, buf, (size_t)n) < 0) {}
    void *bt[32];
    int c = backtrace(bt, 32);
    backtrace_symbols_fd(bt, c, 1);
    _exit(128 + sig);
}

typedef void *EGLDisplay, *EGLConfig, *EGLContext, *EGLSurface, *EGLImage;
typedef int32_t EGLint;
typedef unsigned EGLBoolean, EGLenum;
typedef intptr_t EGLAttrib;
typedef uint64_t EGLuint64KHR;
typedef void (*PROC)(void);

typedef unsigned GLenum, GLuint, GLbitfield;
typedef int GLint, GLsizei;
typedef unsigned char GLubyte, GLboolean;
typedef int64_t GLint64;
typedef float GLfloat;

/* EGL constants */
#define EGL_FALSE 0
#define EGL_TRUE 1
#define EGL_NONE 0x3038
#define EGL_VENDOR 0x3053
#define EGL_VERSION 0x3054
#define EGL_EXTENSIONS 0x3055
#define EGL_CLIENT_APIS 0x308D
#define EGL_SURFACE_TYPE 0x3033
#define EGL_PBUFFER_BIT 0x0001
#define EGL_PIXMAP_BIT 0x0002
#define EGL_WINDOW_BIT 0x0004
#define EGL_RENDERABLE_TYPE 0x3040
#define EGL_CONFORMANT 0x3042
#define EGL_OPENGL_ES_BIT 0x0001
#define EGL_OPENGL_ES2_BIT 0x0004
#define EGL_OPENGL_ES3_BIT 0x0040
#define EGL_OPENGL_BIT 0x0008
#define EGL_RED_SIZE 0x3024
#define EGL_GREEN_SIZE 0x3023
#define EGL_BLUE_SIZE 0x3022
#define EGL_ALPHA_SIZE 0x3021
#define EGL_BUFFER_SIZE 0x3020
#define EGL_DEPTH_SIZE 0x3025
#define EGL_STENCIL_SIZE 0x3026
#define EGL_SAMPLES 0x3031
#define EGL_SAMPLE_BUFFERS 0x3032
#define EGL_CONFIG_ID 0x3028
#define EGL_NATIVE_VISUAL_ID 0x302E
#define EGL_NATIVE_RENDERABLE 0x302D
#define EGL_MAX_PBUFFER_WIDTH 0x302C
#define EGL_MAX_PBUFFER_HEIGHT 0x302A
#define EGL_BIND_TO_TEXTURE_RGBA 0x303A
#define EGL_COLOR_BUFFER_TYPE 0x303F
#define EGL_RGB_BUFFER 0x308E
#define EGL_COLOR_COMPONENT_TYPE_EXT 0x3339
#define EGL_RECORDABLE_ANDROID 0x3142
#define EGL_WIDTH 0x3057
#define EGL_HEIGHT 0x3056
#define EGL_CONTEXT_CLIENT_VERSION 0x3098
#define EGL_CONTEXT_MAJOR_VERSION_KHR 0x3098
#define EGL_CONTEXT_MINOR_VERSION_KHR 0x30FB
#define EGL_CONTEXT_PRIORITY_LEVEL_IMG 0x3100
#define EGL_CONTEXT_PRIORITY_HIGH_IMG 0x3101
#define EGL_OPENGL_ES_API 0x30A0
#define EGL_PLATFORM_WAYLAND_KHR 0x31D8
#define EGL_NO_DISPLAY ((EGLDisplay)0)
#define EGL_NO_CONTEXT ((EGLContext)0)
#define EGL_NO_SURFACE ((EGLSurface)0)
#define EGL_DEFAULT_DISPLAY ((void *)0)

/* GL constants */
#define GL_NO_ERROR 0
#define GL_VENDOR 0x1F00
#define GL_RENDERER 0x1F01
#define GL_VERSION 0x1F02
#define GL_EXTENSIONS 0x1F03
#define GL_SHADING_LANGUAGE_VERSION 0x8B8C
#define GL_NUM_EXTENSIONS 0x821D
#define GL_MAJOR_VERSION 0x821B
#define GL_MINOR_VERSION 0x821C
#define GL_MAX_TEXTURE_SIZE 0x0D33
#define GL_MAX_CUBE_MAP_TEXTURE_SIZE 0x851C
#define GL_MAX_RENDERBUFFER_SIZE 0x84E8
#define GL_MAX_COLOR_ATTACHMENTS 0x8CDF
#define GL_MAX_DRAW_BUFFERS 0x8824
#define GL_MAX_SAMPLES 0x8D57
#define GL_MAX_TEXTURE_IMAGE_UNITS 0x8872
#define GL_MAX_VERTEX_TEXTURE_IMAGE_UNITS 0x8B4C
#define GL_MAX_COMBINED_TEXTURE_IMAGE_UNITS 0x8B4D
#define GL_MAX_VERTEX_ATTRIBS 0x8869
#define GL_MAX_VERTEX_UNIFORM_VECTORS 0x8DFB
#define GL_MAX_VARYING_VECTORS 0x8DFC
#define GL_MAX_FRAGMENT_UNIFORM_VECTORS 0x8DFD
#define GL_MAX_ARRAY_TEXTURE_LAYERS 0x88FF
#define GL_MAX_3D_TEXTURE_SIZE 0x8073
#define GL_MAX_ELEMENTS_INDICES 0x80E9
#define GL_MAX_ELEMENTS_VERTICES 0x80E8
#define GL_MAX_ELEMENT_INDEX 0x8D6B
#define GL_MAX_UNIFORM_BLOCK_SIZE 0x8A30
#define GL_MAX_UNIFORM_BUFFER_BINDINGS 0x8A2F
#define GL_MAX_VERTEX_UNIFORM_BLOCKS 0x8A2B
#define GL_MAX_FRAGMENT_UNIFORM_BLOCKS 0x8A2D
#define GL_MAX_VIEWPORT_DIMS 0x0D3A
#define GL_MAX_TEXTURE_LOD_BIAS 0x84FD
#define GL_MAX_TEXTURE_MAX_ANISOTROPY_EXT 0x84FF
#define GL_NUM_PROGRAM_BINARY_FORMATS 0x87FE
#define GL_PROGRAM_BINARY_FORMATS 0x87FF
#define GL_NUM_SHADER_BINARY_FORMATS 0x8DF9
#define GL_NUM_COMPRESSED_TEXTURE_FORMATS 0x86A2
#define GL_COMPRESSED_TEXTURE_FORMATS 0x86A3
#define GL_MAX_COMPUTE_WORK_GROUP_INVOCATIONS 0x90EB
#define GL_MAX_COMPUTE_SHARED_MEMORY_SIZE 0x8262
#define GL_MAX_SHADER_STORAGE_BLOCK_SIZE 0x90DE
#define GL_MAX_FRAGMENT_IMAGE_UNIFORMS 0x90CE
#define GL_MAX_FRAGMENT_ATOMIC_COUNTERS 0x92D6
#define GL_MAX_TEXTURE_BUFFER_SIZE_EXT 0x8C2B
#define GL_MAX_SERVER_WAIT_TIMEOUT 0x9111
#define GL_ALIASED_LINE_WIDTH_RANGE 0x846E
#define GL_ALIASED_POINT_SIZE_RANGE 0x846D
#define GL_MAX_TRANSFORM_FEEDBACK_SEPARATE_ATTRIBS 0x8C8B
#define GL_SHADER_PIXEL_LOCAL_STORAGE_SIZE_EXT 0x8F67
#define GL_MAX_SHADER_PIXEL_LOCAL_STORAGE_SIZE_EXT 0x8F68

/* ---- EGL entry points ---- */
static EGLDisplay (*p_eglGetDisplay)(void *);
static EGLDisplay (*p_eglGetPlatformDisplay)(EGLenum, void *, const EGLAttrib *);
static EGLBoolean (*p_eglInitialize)(EGLDisplay, EGLint *, EGLint *);
static EGLBoolean (*p_eglTerminate)(EGLDisplay);
static const char *(*p_eglQueryString)(EGLDisplay, EGLint);
static EGLBoolean (*p_eglGetConfigs)(EGLDisplay, EGLConfig *, EGLint, EGLint *);
static EGLBoolean (*p_eglChooseConfig)(EGLDisplay, const EGLint *, EGLConfig *, EGLint, EGLint *);
static EGLBoolean (*p_eglGetConfigAttrib)(EGLDisplay, EGLConfig, EGLint, EGLint *);
static EGLBoolean (*p_eglBindAPI)(EGLenum);
static EGLContext (*p_eglCreateContext)(EGLDisplay, EGLConfig, EGLContext, const EGLint *);
static EGLBoolean (*p_eglDestroyContext)(EGLDisplay, EGLContext);
static EGLSurface (*p_eglCreatePbufferSurface)(EGLDisplay, EGLConfig, const EGLint *);
static EGLBoolean (*p_eglDestroySurface)(EGLDisplay, EGLSurface);
static EGLBoolean (*p_eglMakeCurrent)(EGLDisplay, EGLSurface, EGLSurface, EGLContext);
static EGLint (*p_eglGetError)(void);
static PROC (*p_eglGetProcAddress)(const char *);
static EGLBoolean (*p_eglQueryDmaBufFormatsEXT)(EGLDisplay, EGLint, EGLint *, EGLint *);
static EGLBoolean (*p_eglQueryDmaBufModifiersEXT)(EGLDisplay, EGLint, EGLint, EGLuint64KHR *, EGLBoolean *, EGLint *);

/* ---- GL entry points ---- */
static const GLubyte *(*p_glGetString)(GLenum);
static const GLubyte *(*p_glGetStringi)(GLenum, GLuint);
static void (*p_glGetIntegerv)(GLenum, GLint *);
static void (*p_glGetInteger64v)(GLenum, GLint64 *);
static void (*p_glGetFloatv)(GLenum, GLfloat *);
static GLenum (*p_glGetError)(void);

static const char *egl_err_name(EGLint e)
{
    switch (e) {
    case 0x3000: return "EGL_SUCCESS";
    case 0x3001: return "EGL_NOT_INITIALIZED";
    case 0x3002: return "EGL_BAD_ACCESS";
    case 0x3003: return "EGL_BAD_ALLOC";
    case 0x3004: return "EGL_BAD_ATTRIBUTE";
    case 0x3005: return "EGL_BAD_CONFIG";
    case 0x3006: return "EGL_BAD_CONTEXT";
    case 0x3007: return "EGL_BAD_CURRENT_SURFACE";
    case 0x3008: return "EGL_BAD_DISPLAY";
    case 0x3009: return "EGL_BAD_MATCH";
    case 0x300A: return "EGL_BAD_NATIVE_PIXMAP";
    case 0x300B: return "EGL_BAD_NATIVE_WINDOW";
    case 0x300C: return "EGL_BAD_PARAMETER";
    case 0x300D: return "EGL_BAD_SURFACE";
    case 0x300E: return "EGL_CONTEXT_LOST";
    default: return "?";
    }
}

static void egl_err(const char *what)
{
    EGLint e = p_eglGetError ? p_eglGetError() : 0;
    printf("  %s failed: 0x%x %s\n", what, e, egl_err_name(e));
}

static int has_ext(const char *list, const char *ext)
{
    if (!list) return 0;
    size_t n = strlen(ext);
    const char *p = list;
    while ((p = strstr(p, ext)) != NULL) {
        if ((p == list || p[-1] == ' ') && (p[n] == ' ' || p[n] == '\0')) return 1;
        p += n;
    }
    return 0;
}

static void print_ext_list(const char *list)
{
    if (!list) { printf("    (null)\n"); return; }
    char *copy = strdup(list), *save = NULL;
    for (char *t = strtok_r(copy, " ", &save); t; t = strtok_r(NULL, " ", &save)) printf("    %s\n", t);
    free(copy);
}

static void checklist(const char *title, const char *list, const char *const *names)
{
    printf("%s\n", title);
    for (int i = 0; names[i]; i++) printf("  %-48s %s\n", names[i], has_ext(list, names[i]) ? "YES" : "no");
}

#define LOAD(h, sym) do { p_##sym = dlsym(h, #sym); } while (0)
#define NEED(h, sym) do { p_##sym = dlsym(h, #sym); if (!p_##sym) { printf("missing symbol %s\n", #sym); return 2; } } while (0)

static void fourcc_str(uint32_t v, char out[5])
{
    for (int i = 0; i < 4; i++) { unsigned c = (v >> (8 * i)) & 0xff; out[i] = (c >= 32 && c < 127) ? (char)c : '.'; }
    out[4] = 0;
}

static void gl_int(const char *name, GLenum pname)
{
    GLint v[4] = {0, 0, 0, 0};
    p_glGetIntegerv(pname, v);
    GLenum e = p_glGetError();
    if (e != GL_NO_ERROR) printf("  %-44s (error 0x%x)\n", name, e);
    else if (pname == GL_MAX_VIEWPORT_DIMS) printf("  %-44s %d x %d\n", name, v[0], v[1]);
    else printf("  %-44s %d\n", name, v[0]);
}

static void gl_int64(const char *name, GLenum pname)
{
    GLint64 v = 0;
    if (!p_glGetInteger64v) { printf("  %-44s (glGetInteger64v missing)\n", name); return; }
    p_glGetInteger64v(pname, &v);
    GLenum e = p_glGetError();
    if (e != GL_NO_ERROR) printf("  %-44s (error 0x%x)\n", name, e);
    else printf("  %-44s %lld\n", name, (long long)v);
}

static void gl_float2(const char *name, GLenum pname)
{
    GLfloat v[2] = {0, 0};
    p_glGetFloatv(pname, v);
    GLenum e = p_glGetError();
    if (e != GL_NO_ERROR) printf("  %-44s (error 0x%x)\n", name, e);
    else printf("  %-44s %g .. %g\n", name, v[0], v[1]);
}

static const char *const egl_checks[] = {
    "EGL_EXT_image_dma_buf_import", "EGL_EXT_image_dma_buf_import_modifiers", "EGL_ANDROID_image_native_buffer",
    "EGL_ANDROID_get_native_client_buffer", "EGL_ANDROID_native_fence_sync", "EGL_KHR_fence_sync", "EGL_KHR_wait_sync",
    "EGL_KHR_reusable_sync", "EGL_KHR_image", "EGL_KHR_image_base", "EGL_KHR_gl_texture_2D_image",
    "EGL_KHR_gl_renderbuffer_image", "EGL_EXT_buffer_age", "EGL_KHR_partial_update", "EGL_KHR_swap_buffers_with_damage",
    "EGL_EXT_swap_buffers_with_damage", "EGL_KHR_surfaceless_context", "EGL_KHR_no_config_context",
    "EGL_MESA_image_dma_buf_export", "EGL_WL_bind_wayland_display", "EGL_WL_create_wayland_buffer_from_image",
    "EGL_KHR_create_context", "EGL_KHR_create_context_no_error", "EGL_EXT_create_context_robustness",
    "EGL_IMG_context_priority", "EGL_ANDROID_presentation_time", "EGL_ANDROID_get_frame_timestamps",
    "EGL_KHR_mutable_render_buffer", "EGL_EXT_pixel_format_float", "EGL_KHR_gl_colorspace", "EGL_EXT_gl_colorspace_bt2020_pq",
    "EGL_EXT_gl_colorspace_display_p3", "EGL_EXT_gl_colorspace_scrgb_linear", "EGL_ANDROID_recordable", "EGL_KHR_image_pixmap",
    "EGL_KHR_lock_surface3", "EGL_KHR_get_all_proc_addresses", "EGL_EXT_protected_content", "EGL_ANDROID_blob_cache",
    "EGL_ANDROID_framebuffer_target", "EGL_KHR_config_attribs", "EGL_EXT_yuv_surface", "EGL_ANDROID_image_crop",
    "EGL_EXT_platform_base", "EGL_EXT_platform_wayland", "EGL_KHR_platform_wayland", "EGL_KHR_platform_gbm", "EGL_MESA_platform_gbm",
    "EGL_MESA_platform_surfaceless", "EGL_EXT_device_base", "EGL_EXT_device_query", NULL};

static const char *const gl_checks[] = {
    "GL_OES_EGL_image", "GL_OES_EGL_image_external", "GL_OES_EGL_image_external_essl3", "GL_EXT_YUV_target",
    "GL_EXT_EGL_image_storage", "GL_EXT_EGL_image_array", "GL_OES_EGL_sync", "GL_OES_texture_half_float",
    "GL_OES_texture_half_float_linear", "GL_OES_texture_float", "GL_OES_texture_float_linear", "GL_EXT_color_buffer_float",
    "GL_EXT_color_buffer_half_float", "GL_EXT_texture_norm16", "GL_EXT_texture_format_BGRA8888", "GL_EXT_read_format_bgra",
    "GL_OES_rgb8_rgba8", "GL_EXT_disjoint_timer_query", "GL_KHR_debug", "GL_OES_vertex_array_object", "GL_EXT_robustness",
    "GL_KHR_robustness", "GL_KHR_robust_buffer_access_behavior", "GL_EXT_texture_compression_s3tc",
    "GL_EXT_texture_compression_s3tc_srgb", "GL_EXT_texture_compression_dxt1", "GL_EXT_texture_compression_bptc",
    "GL_EXT_texture_compression_rgtc", "GL_KHR_texture_compression_astc_ldr", "GL_KHR_texture_compression_astc_hdr",
    "GL_KHR_texture_compression_astc_sliced_3d", "GL_OES_compressed_ETC1_RGB8_texture", "GL_EXT_texture_filter_anisotropic",
    "GL_OES_depth_texture", "GL_OES_depth24", "GL_OES_depth_texture_cube_map", "GL_OES_packed_depth_stencil",
    "GL_EXT_shader_framebuffer_fetch", "GL_ARM_shader_framebuffer_fetch", "GL_ARM_shader_framebuffer_fetch_depth_stencil",
    "GL_EXT_buffer_storage", "GL_OES_mapbuffer", "GL_EXT_map_buffer_range", "GL_EXT_multisampled_render_to_texture",
    "GL_EXT_multisampled_render_to_texture2", "GL_EXT_sRGB", "GL_EXT_sRGB_write_control", "GL_EXT_texture_sRGB_decode",
    "GL_EXT_texture_sRGB_R8", "GL_EXT_texture_sRGB_RG8", "GL_EXT_shader_pixel_local_storage",
    "GL_EXT_shader_pixel_local_storage2", "GL_EXT_clip_control", "GL_EXT_texture_storage", "GL_EXT_unpack_subimage",
    "GL_EXT_blend_minmax", "GL_EXT_draw_buffers_indexed", "GL_OES_draw_buffers_indexed", "GL_EXT_copy_image", "GL_OES_copy_image",
    "GL_EXT_geometry_shader", "GL_OES_geometry_shader", "GL_EXT_tessellation_shader", "GL_OES_tessellation_shader",
    "GL_OES_texture_buffer", "GL_EXT_texture_buffer", "GL_EXT_shader_io_blocks", "GL_OES_shader_io_blocks",
    "GL_ANDROID_extension_pack_es31a", "GL_EXT_texture_border_clamp", "GL_OES_texture_border_clamp",
    "GL_EXT_primitive_bounding_box", "GL_OES_primitive_bounding_box", "GL_OES_sample_shading", "GL_OES_sample_variables",
    "GL_OES_shader_multisample_interpolation", "GL_OES_texture_stencil8", "GL_OES_texture_storage_multisample_2d_array",
    "GL_OES_texture_cube_map_array", "GL_EXT_texture_cube_map_array", "GL_OES_texture_npot", "GL_OES_texture_3D",
    "GL_OES_element_index_uint", "GL_OES_standard_derivatives", "GL_OES_fbo_render_mipmap", "GL_OES_get_program_binary",
    "GL_OES_surfaceless_context", "GL_EXT_separate_shader_objects", "GL_EXT_shader_non_constant_global_initializers",
    "GL_EXT_shader_texture_lod", "GL_EXT_shadow_samplers", "GL_EXT_occlusion_query_boolean", "GL_EXT_discard_framebuffer",
    "GL_EXT_debug_marker", "GL_EXT_debug_label", "GL_EXT_shader_integer_mix", "GL_EXT_gpu_shader5", "GL_OES_gpu_shader5",
    "GL_EXT_texture_rg", "GL_EXT_texture_type_2_10_10_10_REV", "GL_EXT_float_blend", "GL_EXT_draw_elements_base_vertex",
    "GL_OES_draw_elements_base_vertex", "GL_EXT_multi_draw_arrays", "GL_EXT_base_instance", "GL_EXT_draw_instanced",
    "GL_EXT_instanced_arrays", "GL_EXT_protected_textures", "GL_KHR_blend_equation_advanced",
    "GL_KHR_blend_equation_advanced_coherent", "GL_KHR_no_error", "GL_KHR_parallel_shader_compile",
    "GL_ARM_mali_shader_binary", "GL_ARM_mali_program_binary", "GL_ARM_rgba8", "GL_ARM_texture_unnormalized_coordinates",
    "GL_EXT_texture_mirror_clamp_to_edge", "GL_EXT_polygon_offset_clamp", "GL_EXT_external_buffer", "GL_EXT_memory_object",
    "GL_EXT_memory_object_fd", "GL_EXT_semaphore", "GL_EXT_semaphore_fd", "GL_OVR_multiview", "GL_OVR_multiview2",
    "GL_OVR_multiview_multisampled_render_to_texture", "GL_EXT_shader_framebuffer_fetch_non_coherent",
    "GL_EXT_fragment_shading_rate", "GL_EXT_texture_shadow_lod", "GL_EXT_texture_query_lod", NULL};

int main(int argc, char **argv)
{
    int use_wayland = 1, all_configs = 0, force_dmabuf = 0;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--no-wayland")) use_wayland = 0;
        else if (!strcmp(argv[i], "--all-configs")) all_configs = 1;
        else if (!strcmp(argv[i], "--force-dmabuf-query")) force_dmabuf = 1;
    }
    setvbuf(stdout, NULL, _IOLBF, 0);
    signal(SIGSEGV, on_fatal_signal);
    signal(SIGBUS, on_fatal_signal);
    signal(SIGABRT, on_fatal_signal);
    printf("eglprobe v1.1 (2026-11-28)%s\n", force_dmabuf ? " [--force-dmabuf-query]" : "");
    printf("env: EGL_PLATFORM=%s\n     __EGL_VENDOR_LIBRARY_FILENAMES=%s\n     WAYLAND_DISPLAY=%s XDG_RUNTIME_DIR=%s\n",
           getenv("EGL_PLATFORM") ? getenv("EGL_PLATFORM") : "(unset)",
           getenv("__EGL_VENDOR_LIBRARY_FILENAMES") ? getenv("__EGL_VENDOR_LIBRARY_FILENAMES") : "(unset)",
           getenv("WAYLAND_DISPLAY") ? getenv("WAYLAND_DISPLAY") : "(unset)",
           getenv("XDG_RUNTIME_DIR") ? getenv("XDG_RUNTIME_DIR") : "(unset)");

    /* ---- Wayland ---- */
    void *wl = NULL, *hwl = NULL;
    void (*p_wl_display_disconnect)(void *) = NULL;
    if (use_wayland) {
        hwl = dlopen("libwayland-client.so.0", RTLD_NOW | RTLD_GLOBAL);
        if (!hwl) printf("wayland: dlopen libwayland-client.so.0 failed: %s\n", dlerror());
        else {
            void *(*p_wl_display_connect)(const char *) = dlsym(hwl, "wl_display_connect");
            p_wl_display_disconnect = dlsym(hwl, "wl_display_disconnect");
            wl = p_wl_display_connect ? p_wl_display_connect(NULL) : NULL;
            printf("wayland: wl_display_connect(NULL) -> %s\n", wl ? "OK" : "FAILED (no compositor socket?)");
        }
    }

    /* ---- EGL ---- */
    void *hegl = dlopen("libEGL.so.1", RTLD_NOW | RTLD_GLOBAL);
    if (!hegl) { printf("dlopen libEGL.so.1 failed: %s\n", dlerror()); return 2; }
    Dl_info di;
    void *anysym = dlsym(hegl, "eglGetDisplay");
    if (anysym && dladdr(anysym, &di)) printf("libEGL.so.1 resolved to: %s\n", di.dli_fname);
    NEED(hegl, eglGetDisplay); NEED(hegl, eglInitialize); NEED(hegl, eglTerminate); NEED(hegl, eglQueryString);
    NEED(hegl, eglGetConfigs); NEED(hegl, eglChooseConfig); NEED(hegl, eglGetConfigAttrib); NEED(hegl, eglBindAPI);
    NEED(hegl, eglCreateContext); NEED(hegl, eglDestroyContext); NEED(hegl, eglCreatePbufferSurface);
    NEED(hegl, eglDestroySurface); NEED(hegl, eglMakeCurrent); NEED(hegl, eglGetError); NEED(hegl, eglGetProcAddress);
    LOAD(hegl, eglGetPlatformDisplay);
    if (!p_eglGetPlatformDisplay) p_eglGetPlatformDisplay = (void *)p_eglGetProcAddress("eglGetPlatformDisplayEXT");

    const char *client_exts = p_eglQueryString(EGL_NO_DISPLAY, EGL_EXTENSIONS);
    printf("\nEGL client extensions (EGL_NO_DISPLAY):\n");
    print_ext_list(client_exts);

    EGLDisplay dpy = EGL_NO_DISPLAY;
    const char *how = "";
    if (wl) {
        if (p_eglGetPlatformDisplay) {
            dpy = p_eglGetPlatformDisplay(EGL_PLATFORM_WAYLAND_KHR, wl, NULL);
            how = "eglGetPlatformDisplay(EGL_PLATFORM_WAYLAND_KHR, wl_display)";
            if (dpy == EGL_NO_DISPLAY) egl_err(how);
        }
        if (dpy == EGL_NO_DISPLAY) { dpy = p_eglGetDisplay(wl); how = "eglGetDisplay(wl_display)"; }
    }
    if (dpy == EGL_NO_DISPLAY) { dpy = p_eglGetDisplay(EGL_DEFAULT_DISPLAY); how = "eglGetDisplay(EGL_DEFAULT_DISPLAY)"; }
    printf("\nEGLDisplay via %s -> %p\n", how, dpy);
    if (dpy == EGL_NO_DISPLAY) { egl_err("get display"); return 3; }

    EGLint major = 0, minor = 0;
    if (!p_eglInitialize(dpy, &major, &minor)) { egl_err("eglInitialize"); return 3; }
    printf("eglInitialize -> %d.%d\n", major, minor);
    printf("EGL_VERSION     : %s\n", p_eglQueryString(dpy, EGL_VERSION));
    printf("EGL_VENDOR      : %s\n", p_eglQueryString(dpy, EGL_VENDOR));
    printf("EGL_CLIENT_APIS : %s\n", p_eglQueryString(dpy, EGL_CLIENT_APIS));
    const char *dexts = p_eglQueryString(dpy, EGL_EXTENSIONS);
    printf("EGL display extensions:\n");
    print_ext_list(dexts);

    /* ---- configs ---- */
    EGLint ncfg = 0;
    p_eglGetConfigs(dpy, NULL, 0, &ncfg);
    printf("\nEGLConfigs: %d total%s\n", ncfg, all_configs ? "" : " (showing 8-bit RGB(A) configs; --all-configs for everything)");
    EGLConfig *cfgs = calloc(ncfg > 0 ? ncfg : 1, sizeof(EGLConfig));
    p_eglGetConfigs(dpy, cfgs, ncfg, &ncfg);
    int have_float_ext = has_ext(dexts, "EGL_EXT_pixel_format_float");
    int have_recordable = has_ext(dexts, "EGL_ANDROID_recordable");
    printf("  %4s %3s %-9s %3s %3s %3s %-7s %-10s %-10s %-10s %s\n", "id", "bpp", "rgba", "d", "s", "ms", "surf", "render", "conform", "visual", "extra");
    for (EGLint i = 0; i < ncfg; i++) {
        EGLint id, bpp, r, g, b, a, d, s, ms, st, rt, cf, vis, cct = 0, rec = 0;
        p_eglGetConfigAttrib(dpy, cfgs[i], EGL_CONFIG_ID, &id);
        p_eglGetConfigAttrib(dpy, cfgs[i], EGL_BUFFER_SIZE, &bpp);
        p_eglGetConfigAttrib(dpy, cfgs[i], EGL_RED_SIZE, &r);
        p_eglGetConfigAttrib(dpy, cfgs[i], EGL_GREEN_SIZE, &g);
        p_eglGetConfigAttrib(dpy, cfgs[i], EGL_BLUE_SIZE, &b);
        p_eglGetConfigAttrib(dpy, cfgs[i], EGL_ALPHA_SIZE, &a);
        p_eglGetConfigAttrib(dpy, cfgs[i], EGL_DEPTH_SIZE, &d);
        p_eglGetConfigAttrib(dpy, cfgs[i], EGL_STENCIL_SIZE, &s);
        p_eglGetConfigAttrib(dpy, cfgs[i], EGL_SAMPLES, &ms);
        p_eglGetConfigAttrib(dpy, cfgs[i], EGL_SURFACE_TYPE, &st);
        p_eglGetConfigAttrib(dpy, cfgs[i], EGL_RENDERABLE_TYPE, &rt);
        p_eglGetConfigAttrib(dpy, cfgs[i], EGL_CONFORMANT, &cf);
        p_eglGetConfigAttrib(dpy, cfgs[i], EGL_NATIVE_VISUAL_ID, &vis);
        if (have_float_ext) p_eglGetConfigAttrib(dpy, cfgs[i], EGL_COLOR_COMPONENT_TYPE_EXT, &cct);
        if (have_recordable) p_eglGetConfigAttrib(dpy, cfgs[i], EGL_RECORDABLE_ANDROID, &rec);
        if (!all_configs && !(r == 8 && g == 8 && b == 8)) continue;
        char surf[16] = "", vs[8];
        if (st & EGL_WINDOW_BIT) strcat(surf, "W");
        if (st & EGL_PBUFFER_BIT) strcat(surf, "P");
        if (st & EGL_PIXMAP_BIT) strcat(surf, "X");
        if (st & 0x0400) strcat(surf, "m");       /* EGL_MULTISAMPLE_RESOLVE_BOX_BIT */
        if (st & 0x0200) strcat(surf, "s");       /* EGL_SWAP_BEHAVIOR_PRESERVED_BIT */
        if (st & 0x1000) strcat(surf, "M");       /* EGL_MUTABLE_RENDER_BUFFER_BIT_KHR */
        char rtb[32] = "", cfb[32] = "";
        snprintf(rtb, sizeof rtb, "%s%s%s%s", (rt & EGL_OPENGL_ES_BIT) ? "ES1 " : "", (rt & EGL_OPENGL_ES2_BIT) ? "ES2 " : "",
                 (rt & EGL_OPENGL_ES3_BIT) ? "ES3 " : "", (rt & EGL_OPENGL_BIT) ? "GL" : "");
        snprintf(cfb, sizeof cfb, "%s%s%s", (cf & EGL_OPENGL_ES_BIT) ? "ES1 " : "", (cf & EGL_OPENGL_ES2_BIT) ? "ES2 " : "",
                 (cf & EGL_OPENGL_ES3_BIT) ? "ES3" : "");
        snprintf(vs, sizeof vs, "%d", vis);
        char visdesc[24];
        if (vis > 0xffff) { char fc[5]; fourcc_str((uint32_t)vis, fc); snprintf(visdesc, sizeof visdesc, "0x%x(%s)", vis, fc); }
        else snprintf(visdesc, sizeof visdesc, "%d", vis);
        printf("  %4d %3d %d/%d/%d/%d   %3d %3d %3d %-7s %-10s %-10s %-10s %s%s\n", id, bpp, r, g, b, a, d, s, ms, surf, rtb, cfb, visdesc,
               cct == 0x333A ? "float " : "", rec ? "recordable" : "");
    }

    /* ---- choose config + context ---- */
    const EGLint want_es3[] = {EGL_SURFACE_TYPE, EGL_PBUFFER_BIT | EGL_WINDOW_BIT, EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT,
                               EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8, EGL_NONE};
    const EGLint want_es2[] = {EGL_SURFACE_TYPE, EGL_PBUFFER_BIT | EGL_WINDOW_BIT, EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT,
                               EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_NONE};
    const EGLint want_any[] = {EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT, EGL_NONE};
    EGLConfig cfg = NULL;
    EGLint n = 0;
    const char *cfg_how = "";
    if (p_eglChooseConfig(dpy, want_es3, &cfg, 1, &n) && n == 1) cfg_how = "PBUFFER|WINDOW, ES3, RGBA8888";
    else if (p_eglChooseConfig(dpy, want_es2, &cfg, 1, &n) && n == 1) cfg_how = "PBUFFER|WINDOW, ES2, RGB888";
    else if (p_eglChooseConfig(dpy, want_any, &cfg, 1, &n) && n == 1) cfg_how = "any ES2-renderable config";
    else { egl_err("eglChooseConfig"); printf("no usable config; stopping after EGL info\n"); goto done_egl_only; }
    {
        EGLint id = -1, st = 0;
        p_eglGetConfigAttrib(dpy, cfg, EGL_CONFIG_ID, &id);
        p_eglGetConfigAttrib(dpy, cfg, EGL_SURFACE_TYPE, &st);
        printf("\nchosen config id %d (%s), surface_type 0x%x\n", id, cfg_how, st);
    }
    if (!p_eglBindAPI(EGL_OPENGL_ES_API)) egl_err("eglBindAPI(EGL_OPENGL_ES_API)");

    EGLContext ctx = EGL_NO_CONTEXT;
    int ctx_ver = 0;
    const EGLint ctx3[] = {EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE};
    const EGLint ctx2[] = {EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE};
    ctx = p_eglCreateContext(dpy, cfg, EGL_NO_CONTEXT, ctx3);
    if (ctx != EGL_NO_CONTEXT) ctx_ver = 3; else { egl_err("eglCreateContext(ES3)"); ctx = p_eglCreateContext(dpy, cfg, EGL_NO_CONTEXT, ctx2); if (ctx) ctx_ver = 2; }
    if (ctx == EGL_NO_CONTEXT) { egl_err("eglCreateContext(ES2)"); goto done_egl_only; }
    printf("eglCreateContext -> ES%d context %p\n", ctx_ver, ctx);
    if (has_ext(dexts, "EGL_KHR_create_context")) {
        /* probe the highest minor version accepted for ES3 (3.2, 3.1, 3.0) */
        for (int mnr = 2; mnr >= 0; mnr--) {
            const EGLint a[] = {EGL_CONTEXT_MAJOR_VERSION_KHR, 3, EGL_CONTEXT_MINOR_VERSION_KHR, mnr, EGL_NONE};
            EGLContext t = p_eglCreateContext(dpy, cfg, EGL_NO_CONTEXT, a);
            if (t) { printf("EGL_KHR_create_context: ES 3.%d context creation OK\n", mnr); p_eglDestroyContext(dpy, t); break; }
            else printf("EGL_KHR_create_context: ES 3.%d refused (0x%x)\n", mnr, p_eglGetError());
        }
    }
    if (has_ext(dexts, "EGL_IMG_context_priority")) {
        const EGLint a[] = {EGL_CONTEXT_CLIENT_VERSION, ctx_ver, EGL_CONTEXT_PRIORITY_LEVEL_IMG, EGL_CONTEXT_PRIORITY_HIGH_IMG, EGL_NONE};
        EGLContext t = p_eglCreateContext(dpy, cfg, EGL_NO_CONTEXT, a);
        printf("EGL_IMG_context_priority: HIGH priority context %s\n", t ? "created OK" : "refused");
        if (t) p_eglDestroyContext(dpy, t);
    }

    EGLSurface surf = EGL_NO_SURFACE;
    const char *surf_how = "";
    if (has_ext(dexts, "EGL_KHR_surfaceless_context") && p_eglMakeCurrent(dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, ctx)) surf_how = "surfaceless (EGL_KHR_surfaceless_context)";
    else {
        if (has_ext(dexts, "EGL_KHR_surfaceless_context")) egl_err("eglMakeCurrent(surfaceless)");
        const EGLint pb[] = {EGL_WIDTH, 16, EGL_HEIGHT, 16, EGL_NONE};
        surf = p_eglCreatePbufferSurface(dpy, cfg, pb);
        if (surf == EGL_NO_SURFACE) { egl_err("eglCreatePbufferSurface 16x16"); goto done_ctx; }
        if (!p_eglMakeCurrent(dpy, surf, surf, ctx)) { egl_err("eglMakeCurrent(pbuffer)"); goto done_ctx; }
        surf_how = "16x16 pbuffer";
    }
    printf("eglMakeCurrent OK using %s\n", surf_how);

    /* ---- GL ---- */
    {
        void *hgl = dlopen("libGLESv2.so.2", RTLD_NOW | RTLD_GLOBAL);
        if (!hgl) { printf("dlopen libGLESv2.so.2 failed: %s\n", dlerror()); goto done_ctx; }
        if (dladdr(dlsym(hgl, "glGetString"), &di)) printf("libGLESv2.so.2 resolved to: %s\n", di.dli_fname);
        p_glGetString = dlsym(hgl, "glGetString");
        p_glGetStringi = dlsym(hgl, "glGetStringi");
        p_glGetIntegerv = dlsym(hgl, "glGetIntegerv");
        p_glGetInteger64v = dlsym(hgl, "glGetInteger64v");
        p_glGetFloatv = dlsym(hgl, "glGetFloatv");
        p_glGetError = dlsym(hgl, "glGetError");
        if (!p_glGetString || !p_glGetIntegerv || !p_glGetError || !p_glGetFloatv) { printf("missing core GL symbols\n"); goto done_ctx; }
        printf("\nGL_VENDOR                   : %s\n", (const char *)p_glGetString(GL_VENDOR));
        printf("GL_RENDERER                 : %s\n", (const char *)p_glGetString(GL_RENDERER));
        printf("GL_VERSION                  : %s\n", (const char *)p_glGetString(GL_VERSION));
        printf("GL_SHADING_LANGUAGE_VERSION : %s\n", (const char *)p_glGetString(GL_SHADING_LANGUAGE_VERSION));
        GLint gmaj = 0, gmin = 0;
        p_glGetIntegerv(GL_MAJOR_VERSION, &gmaj); p_glGetIntegerv(GL_MINOR_VERSION, &gmin); p_glGetError();
        printf("GL_MAJOR/MINOR_VERSION      : %d.%d\n", gmaj, gmin);

        const char *glexts = (const char *)p_glGetString(GL_EXTENSIONS);
        GLint nexts = 0;
        if (p_glGetStringi) { p_glGetIntegerv(GL_NUM_EXTENSIONS, &nexts); if (p_glGetError() != GL_NO_ERROR) nexts = 0; }
        printf("GL extensions (%d via glGetStringi; GL_EXTENSIONS string length %zu):\n", nexts, glexts ? strlen(glexts) : 0);
        if (nexts > 0) for (GLint i = 0; i < nexts; i++) printf("    %s\n", (const char *)p_glGetStringi(GL_EXTENSIONS, i));
        else print_ext_list(glexts);

        printf("\nGL limits:\n");
        gl_int("GL_MAX_TEXTURE_SIZE", GL_MAX_TEXTURE_SIZE);
        gl_int("GL_MAX_CUBE_MAP_TEXTURE_SIZE", GL_MAX_CUBE_MAP_TEXTURE_SIZE);
        gl_int("GL_MAX_RENDERBUFFER_SIZE", GL_MAX_RENDERBUFFER_SIZE);
        gl_int("GL_MAX_VIEWPORT_DIMS", GL_MAX_VIEWPORT_DIMS);
        gl_int("GL_MAX_COLOR_ATTACHMENTS", GL_MAX_COLOR_ATTACHMENTS);
        gl_int("GL_MAX_DRAW_BUFFERS", GL_MAX_DRAW_BUFFERS);
        gl_int("GL_MAX_SAMPLES", GL_MAX_SAMPLES);
        gl_int("GL_MAX_TEXTURE_IMAGE_UNITS", GL_MAX_TEXTURE_IMAGE_UNITS);
        gl_int("GL_MAX_VERTEX_TEXTURE_IMAGE_UNITS", GL_MAX_VERTEX_TEXTURE_IMAGE_UNITS);
        gl_int("GL_MAX_COMBINED_TEXTURE_IMAGE_UNITS", GL_MAX_COMBINED_TEXTURE_IMAGE_UNITS);
        gl_int("GL_MAX_VERTEX_ATTRIBS", GL_MAX_VERTEX_ATTRIBS);
        gl_int("GL_MAX_VERTEX_UNIFORM_VECTORS", GL_MAX_VERTEX_UNIFORM_VECTORS);
        gl_int("GL_MAX_VARYING_VECTORS", GL_MAX_VARYING_VECTORS);
        gl_int("GL_MAX_FRAGMENT_UNIFORM_VECTORS", GL_MAX_FRAGMENT_UNIFORM_VECTORS);
        gl_int("GL_MAX_ARRAY_TEXTURE_LAYERS", GL_MAX_ARRAY_TEXTURE_LAYERS);
        gl_int("GL_MAX_3D_TEXTURE_SIZE", GL_MAX_3D_TEXTURE_SIZE);
        gl_int("GL_MAX_ELEMENTS_INDICES", GL_MAX_ELEMENTS_INDICES);
        gl_int("GL_MAX_ELEMENTS_VERTICES", GL_MAX_ELEMENTS_VERTICES);
        gl_int64("GL_MAX_ELEMENT_INDEX", GL_MAX_ELEMENT_INDEX);
        gl_int64("GL_MAX_UNIFORM_BLOCK_SIZE", GL_MAX_UNIFORM_BLOCK_SIZE);
        gl_int("GL_MAX_UNIFORM_BUFFER_BINDINGS", GL_MAX_UNIFORM_BUFFER_BINDINGS);
        gl_int("GL_MAX_VERTEX_UNIFORM_BLOCKS", GL_MAX_VERTEX_UNIFORM_BLOCKS);
        gl_int("GL_MAX_FRAGMENT_UNIFORM_BLOCKS", GL_MAX_FRAGMENT_UNIFORM_BLOCKS);
        gl_int("GL_MAX_TRANSFORM_FEEDBACK_SEPARATE_ATTRIBS", GL_MAX_TRANSFORM_FEEDBACK_SEPARATE_ATTRIBS);
        gl_int64("GL_MAX_SERVER_WAIT_TIMEOUT", GL_MAX_SERVER_WAIT_TIMEOUT);
        gl_int("GL_MAX_COMPUTE_WORK_GROUP_INVOCATIONS (ES3.1)", GL_MAX_COMPUTE_WORK_GROUP_INVOCATIONS);
        gl_int("GL_MAX_COMPUTE_SHARED_MEMORY_SIZE (ES3.1)", GL_MAX_COMPUTE_SHARED_MEMORY_SIZE);
        gl_int64("GL_MAX_SHADER_STORAGE_BLOCK_SIZE (ES3.1)", GL_MAX_SHADER_STORAGE_BLOCK_SIZE);
        gl_int("GL_MAX_FRAGMENT_IMAGE_UNIFORMS (ES3.1)", GL_MAX_FRAGMENT_IMAGE_UNIFORMS);
        gl_int("GL_MAX_FRAGMENT_ATOMIC_COUNTERS (ES3.1)", GL_MAX_FRAGMENT_ATOMIC_COUNTERS);
        gl_int("GL_MAX_TEXTURE_BUFFER_SIZE_EXT", GL_MAX_TEXTURE_BUFFER_SIZE_EXT);
        gl_int("GL_MAX_TEXTURE_MAX_ANISOTROPY_EXT", GL_MAX_TEXTURE_MAX_ANISOTROPY_EXT);
        gl_int("GL_MAX_SHADER_PIXEL_LOCAL_STORAGE_SIZE_EXT", GL_MAX_SHADER_PIXEL_LOCAL_STORAGE_SIZE_EXT);
        gl_float2("GL_ALIASED_LINE_WIDTH_RANGE", GL_ALIASED_LINE_WIDTH_RANGE);
        gl_float2("GL_ALIASED_POINT_SIZE_RANGE", GL_ALIASED_POINT_SIZE_RANGE);
        gl_int("GL_NUM_PROGRAM_BINARY_FORMATS", GL_NUM_PROGRAM_BINARY_FORMATS);
        {
            GLint npb = 0; p_glGetIntegerv(GL_NUM_PROGRAM_BINARY_FORMATS, &npb); p_glGetError();
            if (npb > 0 && npb < 16) { GLint f[16]; p_glGetIntegerv(GL_PROGRAM_BINARY_FORMATS, f); p_glGetError(); printf("  %-44s", "GL_PROGRAM_BINARY_FORMATS"); for (int i = 0; i < npb; i++) printf(" 0x%x", f[i]); printf("\n"); }
        }
        gl_int("GL_NUM_SHADER_BINARY_FORMATS", GL_NUM_SHADER_BINARY_FORMATS);
        gl_int("GL_NUM_COMPRESSED_TEXTURE_FORMATS", GL_NUM_COMPRESSED_TEXTURE_FORMATS);
        {
            GLint nc = 0; p_glGetIntegerv(GL_NUM_COMPRESSED_TEXTURE_FORMATS, &nc); p_glGetError();
            if (nc > 0 && nc <= 256) { GLint *f = calloc(nc, sizeof(GLint)); p_glGetIntegerv(GL_COMPRESSED_TEXTURE_FORMATS, f); p_glGetError(); printf("  %-44s", "GL_COMPRESSED_TEXTURE_FORMATS"); for (int i = 0; i < nc; i++) printf(" 0x%x", f[i]); printf("\n"); free(f); }
        }

        /* checklists */
        char *all_gl = NULL;
        if (nexts > 0) {
            size_t cap = 1; all_gl = calloc(1, 1);
            for (GLint i = 0; i < nexts; i++) { const char *e = (const char *)p_glGetStringi(GL_EXTENSIONS, i); if (!e) continue; size_t l = strlen(e); all_gl = realloc(all_gl, cap + l + 1); strcat(all_gl, e); strcat(all_gl, " "); cap += l + 1; }
        }
        printf("\n");
        checklist("EGL extension checklist (display + client lists):", dexts, egl_checks);
        {   /* client list may carry platform exts */
            printf("  (client-only) %-34s %s\n", "EGL_EXT_platform_wayland", has_ext(client_exts, "EGL_EXT_platform_wayland") ? "YES" : "no");
            printf("  (client-only) %-34s %s\n", "EGL_KHR_platform_wayland", has_ext(client_exts, "EGL_KHR_platform_wayland") ? "YES" : "no");
            printf("  (client-only) %-34s %s\n", "EGL_EXT_platform_device", has_ext(client_exts, "EGL_EXT_platform_device") ? "YES" : "no");
            printf("  (client-only) %-34s %s\n", "EGL_KHR_platform_android", has_ext(client_exts, "EGL_KHR_platform_android") ? "YES" : "no");
            printf("  (client-only) %-34s %s\n", "EGL_KHR_debug", has_ext(client_exts, "EGL_KHR_debug") ? "YES" : "no");
        }
        printf("\n");
        checklist("GL extension checklist:", all_gl ? all_gl : glexts, gl_checks);
        free(all_gl);

        /* ---- dma-buf import query ---- */
        printf("\ndma-buf / sync / wayland entry points via eglGetProcAddress:\n");
        static const char *const procs[] = {
            "eglQueryDmaBufFormatsEXT", "eglQueryDmaBufModifiersEXT", "eglCreateImageKHR", "eglCreateImage", "eglDestroyImageKHR",
            "glEGLImageTargetTexture2DOES", "eglDupNativeFenceFDANDROID", "eglCreateSyncKHR", "eglClientWaitSyncKHR", "eglWaitSyncKHR",
            "eglGetNativeClientBufferANDROID", "eglBindWaylandDisplayWL", "eglQueryWaylandBufferWL", "eglCreateWaylandBufferFromImageWL",
            "eglHybrisWaylandPostBuffer", "eglHybrisCreateNativeBuffer", "eglHybrisLockNativeBuffer", "eglHybrisAcquireNativeBufferWL",
            "eglExportDMABUFImageMESA", "eglExportDMABUFImageQueryMESA", "eglSetDamageRegionKHR", "eglSwapBuffersWithDamageKHR",
            "eglSwapBuffersWithDamageEXT", "eglPresentationTimeANDROID", "eglGetCompositorTimingANDROID", "glGetQueryObjectui64vEXT",
            "glQueryCounterEXT", "glGetGraphicsResetStatusKHR", "glGetGraphicsResetStatusEXT", "glDebugMessageCallbackKHR",
            "glBufferStorageEXT", "glMapBufferRangeEXT", "glFramebufferTexture2DMultisampleEXT", "glEGLImageTargetTexStorageEXT",
            "glBufferStorageExternalEXT", "eglGetFrameTimestampsANDROID", "eglQueryDisplayAttribEXT", "eglQueryDeviceStringEXT", NULL};
        for (int i = 0; procs[i]; i++) {
            stage = procs[i];
            printf("  %-44s %s\n", procs[i], p_eglGetProcAddress(procs[i]) ? "resolvable" : "NULL");
        }
        stage = "dma-buf query";
        p_eglQueryDmaBufFormatsEXT = (void *)p_eglGetProcAddress("eglQueryDmaBufFormatsEXT");
        p_eglQueryDmaBufModifiersEXT = (void *)p_eglGetProcAddress("eglQueryDmaBufModifiersEXT");
        int dmabuf_adv = has_ext(dexts, "EGL_EXT_image_dma_buf_import");
        int dmabuf_mod_adv = has_ext(dexts, "EGL_EXT_image_dma_buf_import_modifiers");
        printf("\ndma-buf import: EGL_EXT_image_dma_buf_import=%s EGL_EXT_image_dma_buf_import_modifiers=%s\n", dmabuf_adv ? "YES" : "no", dmabuf_mod_adv ? "YES" : "no");
        if (p_eglQueryDmaBufFormatsEXT && !dmabuf_mod_adv && !force_dmabuf)
            printf("  eglQueryDmaBufFormatsEXT is resolvable but the extension is NOT advertised -> not calling it (use --force-dmabuf-query to try anyway)\n");
        if (p_eglQueryDmaBufFormatsEXT && (dmabuf_mod_adv || force_dmabuf)) {
            EGLint nf = 0;
            stage = "eglQueryDmaBufFormatsEXT(count)";
            if (!p_eglQueryDmaBufFormatsEXT(dpy, 0, NULL, &nf)) egl_err("eglQueryDmaBufFormatsEXT(count)");
            else {
                printf("  eglQueryDmaBufFormatsEXT: %d formats\n", nf);
                EGLint *fmts = calloc(nf > 0 ? nf : 1, sizeof(EGLint));
                if (nf > 0 && p_eglQueryDmaBufFormatsEXT(dpy, nf, fmts, &nf)) {
                    printf("   ");
                    for (EGLint i = 0; i < nf; i++) { char fc[5]; fourcc_str((uint32_t)fmts[i], fc); printf(" %s(0x%08x)", fc, (unsigned)fmts[i]); }
                    printf("\n");
                    if (p_eglQueryDmaBufModifiersEXT) {
                        const uint32_t interest[] = {0x3231564e /*NV12*/, 0x3132564e /*NV21*/, 0x32315659 /*YV12*/, 0x30323449 /*I420*/,
                                                     0x34325241 /*AR24*/, 0x34325258 /*XR24*/, 0x34324241 /*AB24*/, 0x34324258 /*XB24*/, 0x3030354e /*NV15 P010-ish*/, 0x30313050 /*P010*/};
                        for (size_t k = 0; k < sizeof interest / sizeof interest[0]; k++) {
                            int present = 0;
                            for (EGLint i = 0; i < nf; i++) if ((uint32_t)fmts[i] == interest[k]) present = 1;
                            char fc[5]; fourcc_str(interest[k], fc);
                            if (!present) { printf("  %s: not in format list\n", fc); continue; }
                            EGLint nm = 0;
                            if (!p_eglQueryDmaBufModifiersEXT(dpy, (EGLint)interest[k], 0, NULL, NULL, &nm)) { printf("  %s: eglQueryDmaBufModifiersEXT failed 0x%x\n", fc, p_eglGetError()); continue; }
                            EGLuint64KHR *mods = calloc(nm > 0 ? nm : 1, sizeof(EGLuint64KHR));
                            EGLBoolean *ext_only = calloc(nm > 0 ? nm : 1, sizeof(EGLBoolean));
                            if (nm > 0) p_eglQueryDmaBufModifiersEXT(dpy, (EGLint)interest[k], nm, mods, ext_only, &nm);
                            printf("  %s: %d modifiers:", fc, nm);
                            for (EGLint i = 0; i < nm; i++) printf(" 0x%016llx%s", (unsigned long long)mods[i], ext_only[i] ? "(external_only)" : "");
                            printf("\n");
                            free(mods); free(ext_only);
                        }
                    }
                }
                free(fmts);
            }
        }
        p_eglMakeCurrent(dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    }
done_ctx:
    if (surf != EGL_NO_SURFACE) p_eglDestroySurface(dpy, surf);
    if (ctx != EGL_NO_CONTEXT) p_eglDestroyContext(dpy, ctx);
done_egl_only:
    free(cfgs);
    p_eglTerminate(dpy);
    if (wl && p_wl_display_disconnect) p_wl_display_disconnect(wl);
    printf("\ndone.\n");
    return 0;
}
