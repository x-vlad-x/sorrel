# ADR-0002: Hardware video decoding path on FLX1s (MT6877 / hybris Mali)

- Status: accepted for the first increment; options B/A remain open
- Date: 2026-11-28
- Related: `docs/research/v4l2-codec-caps.md`, `docs/research/egl-gles-caps.md`,
  `docs/architecture/firefox-dmabuf-v4l2-code-analysis.md`, `docs/research/hardware-audit-raw.md`

## Context

Firefox's only Linux hardware-decode paths are FFmpeg VA-API and FFmpeg V4L2-M2M (bug 1833354,
since 116). Both are gated behind `Feature::DMABUF` (`gfxPlatformGtk::InitPlatformHardwareVideoConfig`
→ `FEATURE_FAILURE_REQUIRES_DMABUF`), and `DMABUF` itself requires `libgbm.so.1` + a DRM render node
(`DMABufDevice::Init` → `FEATURE_FAILURE_NO_DRM_DEVICE`) plus `EGL_EXT_image_dma_buf_import` to turn
the decoder's `AV_PIX_FMT_DRM_PRIME` frames into GL textures.

Measured facts on the device (2026-11-28, see research reports):

- GPU: Mali-G68 blob via libhybris, GLES 3.2. **No render node** (`/dev/dri/card0` is display-only
  mediatek-drm; it does open for the user and reports `DRM_CAP_PRIME=3`). Mesa `libgbm` has only the
  `dri` backend → useless for Mali. FuriLabs has an experimental `libgbm-hybris` (gralloc-backed GBM)
  and `libdrm-hybris` shim, built for compositors, not for clients.
- hybris EGL: `EGL_EXT_image_dma_buf_import` **not advertised**; the entry point resolves but
  **SIGSEGVs** when called (`egl_hybris_force.txt`). Available instead: `EGL_ANDROID_image_native_buffer`,
  `EGL_HYBRIS_native_buffer2`, `EGL_WL_bind_wayland_display`, `EGL_ANDROID_native_fence_sync`,
  `GL_OES_EGL_image_external(_essl3)`, `GL_EXT_YUV_target`.
- hybris Vulkan (Mali 1.1.177): `VK_EXT_external_memory_dma_buf`, `VK_EXT_image_drm_format_modifier`,
  `VK_ANDROID_external_memory_android_hardware_buffer` — the only dma-buf *import* on this stack.
- Compositor (phoc, hwcomposer backend): no `zwp_linux_dmabuf_v1`, no `wl_drm`; `android_wlegl v2`.
- Decoder `/dev/video1` (`mtk-vcodec-dec`, stateful M2M, user-accessible): H264/H265/VP8/VP9/MPEG2/4;
  CAPTURE formats NV12/YV12 + 17 MTK tiled formats, default **M21S** (1080p: M2CS). `VIDIOC_EXPBUF`
  and V4L2 events work (an earlier "ENOTTY" was a probe bug). **Update (same day): decoding from an
  unprivileged Linux process is proven** — `tools/diag/v4l2decode.py --memory dmabuf` decodes 720p
  H.264 60/60 frames, 10 ms to first frame, ~448 fps steady state. The downstream driver passes
  buffers to the userspace VCU daemon `vpud` (Android LXC container) as dma-buf fds
  (`vdec_common_if.c`: `get_mapped_fd()`), therefore **both queues must use `V4L2_MEMORY_DMABUF`**
  (ION legacy API, heap mask 0x400) and capture QBUF must set `v4l2_buffer.reserved = 0xFFFFFFFF`.
  Stock ffmpeg `*_v4l2m2m` and GStreamer `v4l2*dec` use MMAP and therefore fail silently on this
  driver. Codec2 (`libcodec2_mtk_vdec.so`) drives the same V4L2 node with ION buffers.
- Firefox-side finding (`docs/architecture/firefox-dmabuf-v4l2-code-analysis.md` §4): upstream FFmpeg's
  v4l2m2m never produces `AV_PIX_FMT_DRM_PRIME` (MMAP only, no `get_format`); Firefox's
  `InitV4L2Decoder` was written against the Raspberry Pi FFmpeg fork. So even with the DMABUF gate
  fixed, a stock `libavcodec` cannot feed Firefox's V4L2 path.

## Decision

1. **Gate 0 — PASSED (2026-11-28).** H.264 720p/1080p/4K, VP9 720p/1080p, HEVC 720p decode from an
   unprivileged process (1080p ≈ 220 fps, 4K ≈ 74 fps in-memory). **Pixel layout verified: the
   decoder always outputs the MediaTek tiled format and ignores `S_FMT NV12`** — 720p luma is 16×32
   tiles (= upstream `V4L2_PIX_FMT_MM21` / GStreamer `NV12_16L32S`; chroma 16×16 tiles of
   interleaved UV, verified with a colour test pattern). For H.264 and HEVC with frame area ≥
   1920×1088 the VCU by default selects UFO frame-buffer compression (`M2CS`/`MT21`, closed format);
   no V4L2 control changes that, but the policy lives in `libvpud_vcodec.so` as
   `layout_mode = atoi(prop "vendor.mtk.vdec.frame.layout.mode") & capability`, and
   **`setprop vendor.mtk.vdec.frame.layout.mode 0` (unprivileged, via libhybris property service,
   effective for every new decoder instance) turns UFO off: 1080p/4K H.264 and 1080p HEVC then come
   out as plain M21S (1080p ≈ 212 fps, 4K ≈ 77 fps). The UFO problem is resolved by this workaround.** VP9 never uses
   UFO. The MDP tile→linear converter stays root-only, so de-tiling remains ours. Remaining items:
   DQBUF latency under real-time feeding, ION cached vs uncached. Option D (Codec2 bridge) is no
   longer needed as a fallback.
   Decision on the property: Furifox sets `vendor.mtk.vdec.frame.layout.mode=0` itself when its
   V4L2 decoder is first used (and only on this platform: guard on `/dev/video*` driver name
   `mtk-vcodec-dec` + presence of `/usr/bin/setprop`/libandroid-properties), because the property
   is global and non-persistent and a system-wide default change belongs to FuriLabs, not to a
   browser package. Side effect to document: Android-container decoders also lose UFO while the
   property is set (slightly higher memory bandwidth, no functional change).
2. **First Firefox increment = Option C (software-copy V4L2 + software de-tile), with our own
   buffer handling.** Stock FFmpeg v4l2m2m is MMAP-only and knows no MM21 → the decoder client must
   be either (a) a patched `libavcodec` v4l2m2m (DMABUF/ION allocation, `reserved=0xFFFFFFFF`,
   MM21→NV12 de-tile on output or `DRM_PRIME` export — upstreamable, and it would make gst/ffmpeg CLI
   work on FuriOS too), or (b) a small dedicated V4L2 PDM inside Firefox (`dom/media/platforms/`),
   modelled on `tools/diag/v4l2decode.py`, de-tiling into a `PlanarYCbCrImage`. The de-tile is a
   NEON-friendly block copy (1080p30 ≈ 93 MB/s in + out); GStreamer's `video-converter` already
   implements `NV12_16L32S` → reuse its loop as reference. (a) is preferred for OS-wide benefit, (b)
   is faster to land; the choice is made when the first Firefox build runs on the phone. The Firefox
   gate change (`FEATURE_FAILURE_REQUIRES_DMABUF` relaxed for V4L2) stays small.
3. **Second increment = Option B (gralloc / native-buffer zero-copy).** Allocate capture buffers
   with hybris gralloc (`libgralloc.so.1`) in a privileged process, pass fds to V4L2 in DMABUF-import
   mode, import into GL via `EGL_ANDROID_image_native_buffer` + `GL_OES_EGL_image_external`.
   Reuse Firefox's Android `AndroidHardwareBuffer*` texture-host machinery where possible. Gate 0
   showed the driver accepts imported dma-bufs; open questions are whether gralloc can allocate a
   buffer in the MM21/M2CS layout the GPU can sample (Codec2 does exactly this: it feeds gralloc
   buffers to the same V4L2 node), and sandbox design (gralloc needs binder → allocation must not
   happen in the RDD process).
4. **Option A (EGL dma-buf import, "import-only DMABufDevice") is refuted for GLES** on this stack
   and is parked. It becomes relevant only via a Vulkan/`wgpu`-based texture path or if FuriLabs
   ships an EGL with working `EGL_EXT_image_dma_buf_import`.
5. AV1 stays on dav1d (SoC has no AV1 decoder). HEVC HW decode is possible (V4L2 lists H265) but
   Firefox gates HEVC separately (`media.hevc.enabled`, blocklist) — handle in increment C.

## Consequences

- `media.hardware-video-decoding.*`, `media.ffvpx.enabled=false` (VP8/VP9 via system FFmpeg) and a
  system `libavcodec` with v4l2m2m (Debian `libavcodec63`, FFmpeg 9.0.2 on the phone) become part of
  the Furifox runtime requirements; packaging must depend on it.
- `WEBRENDER_COMPOSITOR` (native Wayland compositor) and the Wayland GPU process stay unavailable
  regardless of video work: they need `zwp_linux_dmabuf_v1`, which phoc/hwcomposer does not offer.
  WebRender keeps rendering in the parent process through an EGL window surface. This is a separate
  track (compositor/presentation), not part of this ADR.
- Every increment needs on-device measurements before/after (`docs/MEASUREMENTS.md`): CPU cores during
  720p/1080p playback, dropped frames, power.

## Verification

- Gate 0 passes when `tools/diag/v4l2decode.py` (or a revised tool) returns ≥ N decoded frames with
  plausible pixel data for the 720p H.264 clip, as an unprivileged user.
- Option C passes when `about:support` shows the V4L2 decoder in use (MOZ_LOG `PlatformDecoderModule`)
  and RDD CPU during 1080p30 playback drops measurably versus the software baseline.
