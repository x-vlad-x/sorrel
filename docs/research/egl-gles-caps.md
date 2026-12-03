# FuriPhone FLX1s+: EGL / OpenGL ES / Vulkan / Wayland capabilities (2026-11-28)

Device: FuriPhone FLX1s+, FuriOS 14 "forky", kernel `4.19.325-furiphone-radon`, MT6877 with Mali-G68 MC4.
Probes were run as the unprivileged user inside the phosh Wayland session (`WAYLAND_DISPLAY=wayland-0`,
`XDG_RUNTIME_DIR=/run/user/32011`) with the read-only tools in `tools/diag/` (`eglprobe.c` v1.1,
`vkprobe.c` v1, `wlglobals.c` v1). Nothing was drawn and no window was created. Logs are cited by file
name; facts not from a log are marked "(context)"; hypotheses are marked explicitly.

## 1. EGL / GLES through the hybris Mali ICD (`egl_hybris.txt`)

Setup: glvnd `libEGL.so.1` with `__EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/10_libhybris.json`,
`EGL_PLATFORM=wayland`, display obtained via `eglGetPlatformDisplay(EGL_PLATFORM_WAYLAND_KHR, wl_display)`
(l.2-17). This is the same stack Firefox 151 uses on the phone: `about:support` reports
"EGL 1.5 Android META-EGL", "OpenGL ES 3.2 r32p1-01eac0", WebRender HW active (context).

### 1.1 Identity

| Item | Value | Log line |
|---|---|---|
| `eglInitialize` | 1.5 | 18 |
| `EGL_VERSION` / `EGL_VENDOR` | `1.5 Android META-EGL` / `Android` | 19-20 |
| `EGL_CLIENT_APIS` | `OpenGL_ES` only (no desktop GL) | 21 |
| `GL_VENDOR` / `GL_RENDERER` | `ARM` / `Mali-G68 MC4` | 83-84 |
| `GL_VERSION` | `OpenGL ES 3.2 v1.r32p1-01eac0.b8cf1793b1173c0bb23abcfef1974de4` | 85 |
| `GL_SHADING_LANGUAGE_VERSION` | `OpenGL ES GLSL ES 3.20` | 86 |
| Context creation | ES3 context OK; `EGL_KHR_create_context` ES 3.2 OK; `EGL_IMG_context_priority` HIGH OK; surfaceless `eglMakeCurrent` OK | 77-80 |
| Client extensions (`EGL_NO_DISPLAY`) | `EGL_KHR_client_get_all_proc_addresses EGL_EXT_client_extensions EGL_KHR_debug EGL_KHR_platform_android EGL_EXT_platform_wayland EGL_KHR_platform_wayland EGL_EXT_platform_base` | 8-15 |

### 1.2 EGLConfig summary (l.60-74)

25 configs in total; 13 are 8-bit RGB(A). All 8-bit configs are renderable and conformant for ES1/ES2/ES3,
support Window + Pbuffer surfaces (`W`, `P`), the multisample-resolve-box bit (`m`), and -- for the
non-multisampled ones -- `EGL_MUTABLE_RENDER_BUFFER_BIT_KHR` (`M`); none has `EGL_PIXMAP_BIT`. All carry
the float colour-component flag; RGBA8888 configs are additionally `EGL_RECORDABLE_ANDROID`.

| id | RGBA | depth | stencil | samples | surface bits | native visual |
|---|---|---|---|---|---|---|
| 1 | 8/8/8/8 | 0 | 0 | 0 | W P m M | 1 |
| 2 | 8/8/8/8 | 24 | 0 | 0 | W P m M | 1 |
| 3 | 8/8/8/8 | 24 | 8 | 0 | W P m M | 1 |
| 4 / 17 / 20 | 8/8/8/8 | 24 | 8 | 4 / 8 / 16 | W P m | 1 |
| 9 / 23 | 8/8/8/0 | 0 | 0 | 0 | W P m M | 2 |
| 10 | 8/8/8/0 | 24 | 8 | 0 | W P m M | 2 |
| 11 / 12 / 19 / 22 | 8/8/8/0 | 0 or 24 | 0 or 8 | 4 / 4 / 8 / 16 | W P m | 2 |

The native visual IDs 1 and 2 are small integers, consistent with Android `HAL_PIXEL_FORMAT_RGBA_8888`
(1) and `HAL_PIXEL_FORMAT_RGBX_8888` (2) rather than DRM FourCCs (hypothesis; compare the Mesa ICD below,
which reports `AR24`/`XR24`). eglprobe chose config 1 (PBUFFER|WINDOW, ES3, RGBA8888) (l.76).

### 1.3 GL limits (l.194-234)

`GL_MAX_TEXTURE_SIZE` 16383, cube map 16383, renderbuffer 16383, viewport 16383x16383, 3D texture 16383,
array layers 4096; `GL_MAX_COLOR_ATTACHMENTS` 8, `GL_MAX_DRAW_BUFFERS` 8, `GL_MAX_SAMPLES` 4;
texture image units 16 (vertex 16, combined 96); vertex attribs 32; vertex/fragment uniform vectors 4096,
varyings 31; uniform block 64 KiB, 216 UBO bindings, 36 vertex/fragment uniform blocks; SSBO 256 MiB;
compute work-group invocations 512, shared memory 32 KiB; fragment image uniforms 8, atomic counters 8;
texture buffer 65536; anisotropy 16; 69 compressed texture formats (ETC1/ETC2/EAC + ASTC LDR/HDR, no
S3TC/BPTC); 1 program binary format (`0x8f61`). `GL_MAX_SHADER_PIXEL_LOCAL_STORAGE_SIZE_EXT` query
returned error 0x500 (l.227).

### 1.4 EGL extension checklist (display + client lists, l.236-292)

104 GL extensions were enumerated via `glGetStringi` (l.88-192). Checklist results:

| Extension | Result | Extension | Result |
|---|---|---|---|
| `EGL_EXT_image_dma_buf_import` | **no** | `EGL_ANDROID_image_native_buffer` | YES |
| `EGL_EXT_image_dma_buf_import_modifiers` | **no** | `EGL_ANDROID_get_native_client_buffer` | YES |
| `EGL_MESA_image_dma_buf_export` | no | `EGL_ANDROID_native_fence_sync` | YES |
| `EGL_KHR_image` / `EGL_KHR_image_base` | YES / YES | `EGL_KHR_fence_sync` / `EGL_KHR_wait_sync` | YES / YES |
| `EGL_KHR_gl_texture_2D_image` / `_renderbuffer_image` | YES / YES | `EGL_KHR_reusable_sync` | no |
| `EGL_KHR_image_pixmap` | no | `EGL_HYBRIS_native_buffer2` | YES (display list, l.54) |
| `EGL_EXT_buffer_age` | no | `EGL_HYBRIS_WL_acquire_native_buffer` | YES (l.55) |
| `EGL_KHR_partial_update` | YES | `EGL_WL_bind_wayland_display` | YES |
| `EGL_KHR_swap_buffers_with_damage` / `EGL_EXT_...` | YES / YES | `EGL_WL_create_wayland_buffer_from_image` | YES |
| `EGL_KHR_surfaceless_context` | YES | `EGL_KHR_create_context` | YES |
| `EGL_KHR_no_config_context` | YES | `EGL_KHR_create_context_no_error` | no |
| `EGL_EXT_create_context_robustness` | YES | `EGL_IMG_context_priority` | YES |
| `EGL_ANDROID_presentation_time` | YES | `EGL_ANDROID_get_frame_timestamps` | YES |
| `EGL_KHR_mutable_render_buffer` | YES | `EGL_EXT_pixel_format_float` | YES |
| `EGL_KHR_gl_colorspace` | YES | `EGL_EXT_gl_colorspace_bt2020_pq` / `display_p3` / `scrgb_linear` | no / no / no |
| `EGL_ANDROID_recordable` | YES | `EGL_EXT_yuv_surface` | YES |
| `EGL_KHR_lock_surface3` | no | `EGL_EXT_protected_content` | no |
| `EGL_ANDROID_blob_cache` | no | `EGL_ANDROID_framebuffer_target` | no |
| `EGL_KHR_config_attribs` | YES | `EGL_ANDROID_image_crop` | no |
| `EGL_KHR_get_all_proc_addresses` | YES | `EGL_EXT_device_base` / `EGL_EXT_device_query` | no / no |
| platform extensions in the **display** list (`EGL_EXT_platform_base/_wayland`, `EGL_KHR_platform_wayland/_gbm`, `EGL_MESA_platform_gbm/_surfaceless`) | all no | client-only: `EGL_EXT_platform_wayland` YES, `EGL_KHR_platform_wayland` YES, `EGL_KHR_platform_android` YES, `EGL_KHR_debug` YES, `EGL_EXT_platform_device` no | |

Also present in the display list but not in the checklist: `EGL_ANDROID_front_buffer_auto_refresh`,
`EGL_EXT_surface_CTA861_3_metadata`, `EGL_EXT_surface_SMPTE2086_metadata`, `EGL_EXT_image_gl_colorspace`,
`EGL_KHR_gl_texture_cubemap_image`, `EGL_NV_context_priority_realtime` (l.23-58).

### 1.5 GL extension checklist, selected rows (l.294-424)

| Extension | Result | Extension | Result |
|---|---|---|---|
| `GL_OES_EGL_image` / `_external` / `_external_essl3` | YES / YES / YES | `GL_EXT_YUV_target` | YES |
| `GL_EXT_EGL_image_storage` | no | `GL_EXT_EGL_image_array` | YES |
| `GL_OES_EGL_sync` | YES | `GL_EXT_external_buffer` | YES |
| `GL_EXT_memory_object` / `_fd`, `GL_EXT_semaphore` / `_fd` | no (all four) | `GL_EXT_buffer_storage` | YES |
| `GL_EXT_texture_format_BGRA8888` / `GL_EXT_read_format_bgra` | YES / YES | `GL_EXT_texture_norm16` | no |
| `GL_EXT_color_buffer_float` / `_half_float` | YES / YES | `GL_OES_texture_half_float` / `_float` | no / no |
| `GL_EXT_disjoint_timer_query` | YES | `GL_KHR_debug` | YES |
| `GL_EXT_robustness` / `GL_KHR_robustness` / `GL_KHR_robust_buffer_access_behavior` | YES x3 | `GL_KHR_no_error` | no |
| `GL_EXT_texture_compression_s3tc` / `_dxt1` / `_bptc` / `_rgtc` | no x4 | `GL_KHR_texture_compression_astc_ldr` / `_hdr` / `_sliced_3d` | YES x3 |
| `GL_EXT_shader_framebuffer_fetch`, `GL_ARM_shader_framebuffer_fetch(_depth_stencil)` | YES x3 | `GL_EXT_shader_pixel_local_storage` | YES (v2 no) |
| `GL_EXT_multisampled_render_to_texture` / `2` | YES / YES | `GL_EXT_map_buffer_range` | no (`GL_OES_mapbuffer` YES) |
| `GL_EXT_geometry_shader`, `GL_EXT_tessellation_shader`, `GL_ANDROID_extension_pack_es31a` | YES | `GL_KHR_parallel_shader_compile` | no |
| `GL_EXT_protected_textures` | YES | `GL_EXT_separate_shader_objects`, `GL_EXT_shader_texture_lod` | no / no |
| `GL_EXT_base_instance` / `_draw_instanced` / `_instanced_arrays` / `_multi_draw_arrays` | no x4 (core ES3 paths only) | `GL_EXT_clip_control`, `GL_EXT_polygon_offset_clamp`, `GL_EXT_texture_mirror_clamp_to_edge` | no x3 |

### 1.6 The dma-buf finding (l.426-467, `egl_hybris_force.txt`)

* Neither `EGL_EXT_image_dma_buf_import` nor `EGL_EXT_image_dma_buf_import_modifiers` is advertised
  (l.237-238, l.466), and `EGL_MESA_image_dma_buf_export` is absent too (l.255).
* `eglGetProcAddress` nevertheless returns non-NULL for `eglQueryDmaBufFormatsEXT` and
  `eglQueryDmaBufModifiersEXT` (l.427-428) -- Android META-EGL hands out entry points for extensions it
  does not implement. `eglExportDMABUFImageMESA` / `...QueryMESA` and `eglHybrisWaylandPostBuffer` are NULL
  (l.441, 445-446).
* With `--force-dmabuf-query` the probe called `eglQueryDmaBufFormatsEXT(dpy, 0, NULL, &count)` and the
  process died with SIGSEGV inside that call: `*** eglprobe caught signal 11 during stage:
  eglQueryDmaBufFormatsEXT(count)` (`egl_hybris_force.txt`, last line; everything else in that log is
  identical to `egl_hybris.txt`).
* Consequence: dma-buf import into GLES textures is **unusable** on the hybris Mali stack. Any
  consumer that probes for the extension string (Firefox's `DMABufDevice`, GStreamer `glupload`) will
  correctly skip it; any consumer that blindly resolves the symbol will crash.

### 1.7 What IS available for buffer sharing (hybris stack)

| Mechanism | Advertised | Entry points resolvable | Notes |
|---|---|---|---|
| `EGL_ANDROID_image_native_buffer` + `EGL_ANDROID_get_native_client_buffer` | YES (l.239-240) | `eglGetNativeClientBufferANDROID` (l.437), `eglCreateImageKHR` (l.429) | EGLImage from an `ANativeWindowBuffer` / `AHardwareBuffer` (gralloc) |
| `EGL_HYBRIS_native_buffer2` | YES (l.54) | `eglHybrisCreateNativeBuffer`, `eglHybrisLockNativeBuffer` (l.442-443) | libhybris API to allocate/lock gralloc buffers from a plain Linux process |
| `EGL_HYBRIS_WL_acquire_native_buffer` | YES (l.55) | `eglHybrisAcquireNativeBufferWL` (l.444) | obtain the native buffer behind a `wl_buffer` (compositor side) |
| `EGL_WL_bind_wayland_display` + `EGL_WL_create_wayland_buffer_from_image` | YES (l.56, 58) | `eglBindWaylandDisplayWL`, `eglQueryWaylandBufferWL`, `eglCreateWaylandBufferFromImageWL` (l.438-440) | the `android_wlegl` protocol path used by phoc/hwcomposer |
| `EGL_ANDROID_native_fence_sync`, `EGL_KHR_fence_sync`, `EGL_KHR_wait_sync` | YES | `eglDupNativeFenceFDANDROID`, `eglCreateSyncKHR`, `eglClientWaitSyncKHR`, `eglWaitSyncKHR` (l.433-436) | sync-file based explicit synchronisation |
| `GL_OES_EGL_image_external(_essl3)`, `GL_EXT_YUV_target` | YES (l.296-298) | `glEGLImageTargetTexture2DOES` (l.432), `glEGLImageTargetTexStorageEXT` (l.460) | sampling YUV native buffers as `samplerExternalOES` / rendering to YUV targets |
| `GL_EXT_external_buffer` | YES (l.413) | `glBufferStorageExternalEXT` (l.461) | buffer objects from `AHardwareBuffer` |

## 2. Mesa ICD comparison (`egl_mesa.txt`)

With `__EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/50_mesa.json` the Mesa EGL initialises
but only after `libEGL warning: failed to get driver name for fd -1 ... MESA-LOADER: failed to retrieve
device information ... egl: failed to create dri2 screen` (l.1-7): there is no DRM render node, so it
falls back to software. `EGL_VENDOR` is `Mesa Project`, `EGL_CLIENT_APIS` `OpenGL OpenGL_ES`, renderer
`llvmpipe (LLVM 21.1.8, 128 bits)`, `OpenGL ES 3.2 Mesa 26.1.6-1` (l.29-31, 113-115). 75 configs with DRM
FourCC visuals (`AR24`, `XR24`).

The Mesa display list does contain `EGL_EXT_image_dma_buf_import` and `_modifiers` (l.44-45, 325-326),
and `eglQueryDmaBufFormatsEXT` returns 72 formats including `NV12`, `NV21`, `YV12`, `P010`, `AR24`,
`XR24`, each with a single linear modifier (`0x0`), YUV ones flagged `external_only`; `I420` and
`N500` are not in the list (l.527-537). `EGL_MESA_image_dma_buf_export` is absent, Android/hybris
extensions are absent, `GL_EXT_memory_object(_fd)` present. This proves the Mesa code path works on the
device, but it is CPU rendering (llvmpipe) and therefore irrelevant for hardware video or WebRender HW.

## 3. Vulkan (`vk_hybris.txt`, `vk_khronos.txt`, `vk_khronos_panfrost.txt`)

| Loader | Result |
|---|---|
| default `libvulkan.so.1` (hybris wrapper, context: `libvulkan.so.1.2.183`) | instance 1.1.0; 10 instance extensions incl. `VK_KHR_wayland_surface`, `VK_KHR_external_{memory,fence,semaphore}_capabilities`; 0 layers; one device **`Mali-G68 MC4`**, apiVersion **1.1.177**, driverVersion 0x08001000 (32.1.0), vendor 0x13b5, INTEGRATED_GPU; 1 queue family (2 queues, GRAPHICS/COMPUTE/TRANSFER); 1 heap of 7654 MiB DEVICE_LOCAL, 3 memory types; 68 device extensions (`vk_hybris.txt` l.3-94) |
| Khronos loader `libvulkan.so.1.4.357` | instance 1.4.357, 26 extensions, 5 Mesa layers; the only device is **`llvmpipe (LLVM 21.1.8, 128 bits)`**, api 1.4.354, type CPU, 177 device extensions (`vk_khronos.txt`) |
| Khronos loader + `VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/panfrost_icd.aarch64.json` | `vkCreateInstance` -> `VK_ERROR_INCOMPATIBLE_DRIVER` for both apiVersion 1.4 and 1.0 (`vk_khronos_panfrost.txt`); PanVK cannot drive the downstream Mali kernel driver |

Hybris Mali device extensions relevant for buffer sharing (`vk_hybris.txt` l.42-45, 55, 80, 89-92):
`VK_KHR_external_memory` / `_fd`, `VK_KHR_external_fence_fd`, `VK_KHR_external_semaphore_fd`,
`VK_KHR_sampler_ycbcr_conversion`, `VK_EXT_queue_family_foreign`, **`VK_EXT_external_memory_dma_buf`**,
**`VK_EXT_image_drm_format_modifier`**, **`VK_ANDROID_external_memory_android_hardware_buffer`**,
`VK_KHR_swapchain` (rev 70), `VK_KHR_timeline_semaphore`. No `VK_KHR_video_*`. Instance surface support:
`VK_KHR_wayland_surface` only. Whether a dma-buf imported through `VK_EXT_external_memory_dma_buf` can
be shared with the GLES context is not tested (no GL memory-object extensions, section 1.5).

## 4. Wayland globals of phoc (`wlglobals.txt`)

46 globals in total (l.3-49). Relevant subset:

| Global | Present | Version |
|---|---|---|
| `wl_shm` | YES | 1 |
| `android_wlegl` | YES | 2 |
| `zwlr_export_dmabuf_manager_v1` | YES | 1 |
| `zwlr_screencopy_manager_v1` | YES | 3 |
| `wp_viewporter` | YES | 1 |
| `wp_fractional_scale_manager_v1` | YES | 1 |
| `wp_presentation` | YES | 1 |
| `wp_single_pixel_buffer_manager_v1` | YES | 1 |
| `xdg_wm_base` / `zxdg_decoration_manager_v1` / `zwlr_layer_shell_v1` | YES | 5 / 1 / 3 |
| `zwp_text_input_manager_v3`, `zwp_idle_inhibit_manager_v1`, `xdg_activation_v1`, `wp_security_context_manager_v1` | YES | 2 / 1 / 1 / 1 |
| **`zwp_linux_dmabuf_v1`** | **no** | – |
| **`wl_drm`** | **no** | – |
| `wp_linux_drm_syncobj_manager_v1`, `zwp_linux_explicit_synchronization_v1` | no | – |
| `wp_tearing_control_manager_v1`, `wp_content_type_manager_v1`, `wp_color_manager_v1`, `wp_fifo_manager_v1`, `wp_commit_timing_manager_v1`, `wp_cursor_shape_manager_v1`, `wp_alpha_modifier_v1` | no | – |
| `ext_foreign_toplevel_list_v1`, `ext_image_copy_capture_manager_v1`, `ext_image_capture_source_v1` | no | – |

Client buffers can therefore reach the compositor only as `wl_shm` or as `android_wlegl` (gralloc)
buffers created through the hybris EGL (`EGL_WL_bind_wayland_display` on the compositor side). The
presence of `zwlr_export_dmabuf_manager_v1` shows that phoc *can* export its own output as dma-buf, but
that is a capture interface, not a client-import interface.

## 5. Implications for Firefox

### 5.1 What works

* **WebRender on GLES**: ES 3.2 context, `EGL_KHR_create_context`, surfaceless/no-config contexts,
  `EGL_KHR_partial_update` + swap-with-damage, fence sync, robustness, `GL_EXT_texture_format_BGRA8888`,
  `GL_EXT_disjoint_timer_query`, 16383-px textures -- all present (`egl_hybris.txt`). This matches the
  phone's `about:support` ("WebRender HW active") (context). `EGL_EXT_buffer_age` is missing, so
  Firefox's partial-present must rely on `EGL_KHR_partial_update` or full redraws.
* `EGL_ANDROID_native_fence_sync` is available for explicit synchronisation if a native-buffer path is built.

### 5.2 What is blocked

* **Firefox DMABuf feature** (`widget/gtk/DMABufDevice`, `gfx.x11-egl`/`widget.dmabuf.*`): requires a
  DRM render node and `EGL_EXT_image_dma_buf_import(_modifiers)`. The device has no render node
  (`/dev/dri/card0` is `mediatek-drm`, display only, `DRM_CAP_PRIME=3`, `DRM_CAP_DUMB_BUFFER=1` --
  context), Mesa falls back to llvmpipe (`egl_mesa.txt` l.1-7), and the hybris EGL does not import
  dma-bufs (section 1.6). Any dma-buf-based texture sharing (WebGL readback, video frames, compositor
  surfaces) is therefore off.
* **Native Wayland compositing with GPU buffers**: Firefox's Wayland backend presents EGL window
  surfaces via `wl_egl_window` (works through hybris/`android_wlegl`), but anything that needs
  `zwp_linux_dmabuf_v1` (dma-buf `wl_buffer`s, Wayland-side video overlays, `WaylandSurface` dmabuf
  swap chains) is impossible: the compositor does not expose it and `wl_drm` is absent (`wlglobals.txt`).
  `wl_shm` remains the only generic client buffer type.
* **HW video zero-copy**: there is no chain V4L2 -> dma-buf -> EGLImage on this device: the decoder
  *does* export dma-bufs (`VIDIOC_EXPBUF` works; the earlier `ENOTTY` was a probe bug, see the
  correction in `v4l2-codec-caps.md`), but hybris EGL cannot import dma-bufs anyway. A
  zero-copy design would have to use gralloc/`AHardwareBuffer` buffers end-to-end
  (`EGL_HYBRIS_native_buffer2` / `EGL_ANDROID_image_native_buffer` + `GL_OES_EGL_image_external`), or
  Vulkan with `VK_EXT_external_memory_dma_buf` / `VK_ANDROID_external_memory_android_hardware_buffer`
  (`vk_hybris.txt`), neither of which Firefox implements on Linux.

### 5.3 Hypotheses and status

| ID | Hypothesis | Status | Evidence |
|---|---|---|---|
| H-A | HW-decoded frames can be imported into GLES as dma-buf EGLImages (`EGL_EXT_image_dma_buf_import`) on the hybris Mali stack | **refuted for GLES**: extension not advertised, forced call SIGSEGVs; additionally no `EXPBUF` on the decoder | `egl_hybris.txt` l.237-238, 466-467; `egl_hybris_force.txt`; `v4l2buftest.txt` |
| H-B | A gralloc / Android native-buffer path (allocate via `eglHybrisCreateNativeBuffer` or the Android allocator, decode into it via DMABUF import on V4L2 or via Codec2/`droidvdec`, sample via `EGL_ANDROID_image_native_buffer` + `samplerExternalOES`, present via `android_wlegl`) works for a Linux process | **possible, untested**: every required EGL/GL extension and the Wayland global are present; no decode-to-gralloc or gralloc-to-texture experiment has been run; decoding itself has not been shown to work yet | `egl_hybris.txt` l.239-240, 54-58, 296-298, 437-444; `wlglobals.txt` l.4 |
| H-C | FFmpeg `*_v4l2m2m` with MMAP `NV12` capture buffers and CPU copies into Firefox's existing software-frame upload path (no zero-copy) | **blocked** until the decoder produces any frame at all: capture-buffer setup fails for FFmpeg and GStreamer, and the driver never reports a picture size to the custom client | `decode-smoke.txt`, `dec_h264_720p.txt`, `v4l2buftest.txt` |
| H-D (new) | Vulkan dma-buf import on the hybris Mali ICD could consume decoder buffers | **open**: extensions advertised (`VK_EXT_external_memory_dma_buf`, `VK_EXT_image_drm_format_modifier`), but no dma-buf source exists today and Firefox has no Vulkan compositor path | `vk_hybris.txt` l.89-90 |

### 5.4 Practical consequences for the Furifox (now Sorrel) build

1. Keep WebRender HW on the hybris GLES path; do not enable `widget.dmabuf.*` / VA-API / `media.ffmpeg.vaapi.enabled`
   (no VA driver, no dma-buf import).
2. `media.ffmpeg.v4l2m2m.enabled`-style paths must stay off until `v4l2-codec-caps.md` section 7.4
   produces decoded frames; otherwise Firefox would reproduce the `capture buffer[0] initialization
   (Invalid argument)` failure per frame.
3. If HW video is pursued, the only plausible route on this software stack is H-B (gralloc buffers
   through libhybris and, most likely, the Android Codec2 stack via gst-droid), which is a large
   downstream integration rather than a configuration change. Re-run `eglprobe`, `vkprobe` and
   `wlglobals` after any FuriOS/libhybris/phoc update, since all three constraints (no dma-buf import,
   no `zwp_linux_dmabuf_v1`, no render node) are properties of the current vendor stack, not of the GPU.
