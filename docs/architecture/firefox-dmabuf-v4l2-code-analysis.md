# Firefox DMABuf / WebRender compositor / GPU process / V4L2 gating on Linux-GTK: code analysis

Scope: how mozilla-central (main, tree sha 0a8b275f, milestone 163.0a1; the Firefox 161 base the
project uses has essentially identical versions of these files) decides whether DMABuf, the
WebRender native (Wayland) compositor, the GPU process and hardware video decoding are usable,
what that chain produces on the target phone (libhybris + Mali + MediaTek, phoc with hwcomposer
backend, no DRM render node, no GBM backend for Mali, no working `EGL_EXT_image_dma_buf_import`,
no `zwp_linux_dmabuf_v1`), and what it would take to get the V4L2 stateful decoder on
`/dev/video1` (EXPBUF -> ENOTTY, REQBUFS(DMABUF) accepted) to produce frames Firefox can show.

All `file:line` references are to the downloaded tree layout (mozilla-central relative paths),
FFmpeg references are to upstream `libavcodec/` (v4l2_m2m*.c, v4l2_context.c, v4l2_buffers.c,
v4l2_fmt.c). Read-only analysis; nothing in this document has been applied to the tree.

## 1. Feature gate chain

```
 gfxtest "glx -w"  (toolkit/xre/gfxtest/glxtest.cpp)
   | VENDOR/RENDERER/VERSION, DRM_RENDERDEVICE, TEST_TYPE, DMABUF_MODIFIERS_*
   v
 GfxInfo::GetData  (widget/gtk/GfxInfo.cpp:245-646)  -> vendor/driver classification
   | GetFeatureStatusImpl (1515-1675): static blocklist + vaapitest/v4l2test probes
   v
 gfxPlatformGtk ctor (gfx/thebes/gfxPlatformGtk.cpp:96-117)
   |  InitDmabufConfig (185-238)  -> Feature::DMABUF -> gfxVars::UseDMABuf
   |  InitWebRenderConfig (298-346) -> Feature::WEBRENDER_COMPOSITOR, Feature::GPU_PROCESS
   v
 gfxPlatform::InitHardwareVideoConfig (gfx/thebes/gfxPlatform.cpp:2824-3061)
   |  -> InitPlatformHardwareVideoConfig (gfxPlatformGtk.cpp:240-296)
   |  -> gfxVars::CanUseHardwareVideoDecoding, UseH264HwDecode/UseVP8HwDecode/UseVP9HwDecode
   v
 RDD process: PDMFactory::CreateRddPDMs (dom/media/platforms/PDMFactory.cpp:664-703)
   |  FFmpegDecoderModule::Init (FFmpegDecoderModule.h:37-145) -> sSupportedHWCodecs
   v
 FFmpegVideoDecoder: ShouldDisableHWDecoding (916-991) -> InitHWDecoderIfAllowed (1020-1055)
   -> ProcessInitHWDecoder (1084-1136) -> InitV4L2Decoder (825-876) -> CreateImageV4L2 (2507-2553)
```

Step by step, with the failure IDs observed on the phone:

1. **glxtest.** On aarch64 it uses GLES (glxtest.cpp:518-522) via `libEGL.so.1` (159, 640).
   After `glGetString` (594-600) it asks `eglQueryDisplayAttribEXT(EGL_DEVICE_EXT)` and
   `eglQueryDeviceStringEXT(EGL_DRM_DEVICE_FILE_EXT)` (606-616), resolves the render node with
   `drmGetDevices2` from `libdrm.so.2` (`get_render_name`, 290-340), and falls back to
   `EGL_DRM_RENDER_NODE_FILE_EXT` (618-623). Only then is `DRM_RENDERDEVICE` emitted
   (`set_render_device_path`, 274-276). Hybris EGL has no `EGL_EXT_device_query` DRM strings and
   there is no `/dev/dri/renderD*`, so `DRM_RENDERDEVICE` is never written. (If hybris does not
   even export `eglQueryDeviceStringEXT`, the whole EGL GL test aborts with "libEGL missing
   methods for GL test", 506-509 -- check with `MOZ_GFX_DEBUG=1`.)
2. **GfxInfo::GetData.** Parses `DRM_RENDERDEVICE` into `mDrmRenderDevice` (335-336, 427).
   `mIsMesa = glVersion.Find("Mesa") != -1` (432) is false for the ARM blob, the vendor is
   neither NVIDIA nor ATI (487-499, "Failed to detect GL vendor!"), there is no DRI driver or
   PCI list, so `mVendorId`/`mDeviceId` fall back to `GL_VENDOR`/`GL_RENDERER` ("ARM",
   "Mali-...") (607-613). `mIsAccelerated` stays at its `Init()` default `true` (GfxInfo.cpp:83).
   `DoesDriverVendorMatch` makes every `DriverVendor::NonMesaAll` blocklist row match (1507-1511);
   the NonMesaAll rows in `GetGfxDriverInfo` are all additionally restricted to NVIDIA/ATI device
   families (e.g. 1214-1235 for FEATURE_DMABUF), so nothing blocks the Mali on the static list.
3. **GfxInfo::GetFeatureStatusImpl for FEATURE_HARDWARE_VIDEO_DECODING** (1653-1672): the static
   list yields OK, so with `mIsAccelerated` it runs `GetDataVAAPI()` and `GetDataV4L2()`.
   - `GetDataVAAPI` spawns `gfxtest vaapi -d <mDrmRenderDevice>` with an **empty** device path
     (723-736); vaapitest does `open("")` and records
     `ERROR "VA-API test failed: failed to open renderDeviceFD."` (vaapitest.cpp:89-92). That is
     the vaapitest error seen on the phone.
   - `GetDataV4L2` (794-817, only under `MOZ_ENABLE_V4L2`) runs `gfxtest v4l2 -d /dev/videoN`
     per device. v4l2test only does `VIDIOC_QUERYCAP` and `VIDIOC_ENUM_FMT` on both queues
     (v4l2test.cpp:69-123); it never allocates or exports a buffer. `V4L2ProbeDevice` sets
     `mIsV4L2Supported = true` and `MCSInfo::AddSupport(...HardwareDecode)` when CAPTURE lists
     `YV12`/`NV12` and OUTPUT lists `H264`/`VP80`/`VP90`/`HEVC`/`AV01` (971-1001).
   - Result: status OK (no `FEATURE_FAILURE_VIDEO_DECODING_TEST_FAILED`).
4. **InitDmabufConfig** (gfxPlatformGtk.cpp:185-238): `Feature::DMABUF` is enabled by default,
   blocklist OK, `UseEGL` is true on Wayland (110-111), `WebglUseHardware` true. Then
   `DMABufDeviceLock` constructs the singleton and `DMABufDevice::Init()` runs
   (widget/gtk/DMABufDevice.cpp:239-290): `GbmLib::Load` dlopens `libgbm.so.1` and `libdrm.so.2`
   (51-52, 89-148; failure -> `FEATURE_FAILURE_NO_LIBGBM`, 244); then
   `MOZ_DRM_DEVICE` env or `gfxVars::DrmRenderDevice()` (262-265) -- both empty on the phone ->
   **`FEATURE_FAILURE_NO_DRM_DEVICE`** (266-270; also 276 if `open()` fails). `IsEnabled()`
   reports it (219-224) and `InitDmabufConfig` does `ForceDisable(Failed, "Failed to configure",
   failureId)` (222-227). `gfxVars::UseDMABuf` therefore stays false (114-116).
5. **InitWebRenderConfig** (298-346): `Feature::WEBRENDER_COMPOSITOR` first goes through
   `gfxConfigManager::ConfigureFromBlocklist(FEATURE_WEBRENDER_COMPOSITOR)`
   (gfx/config/gfxConfigManager.cpp:163). The GTK blocklist row
   **`FEATURE_FAILURE_WEBRENDER_COMPOSITOR_DISABLED`** (GfxInfo.cpp:1402-1408) is added unless
   HDR is possible (needs `WaylandDisplayGet()->GetDMABufFormats()` with dmabuf feedback and
   NV12/P010/ABGR2101010, 1380-1389 -- impossible without `zwp_linux_dmabuf_v1`, bound in
   widget/gtk/nsWaylandDisplay.cpp:867-875) or `layers.gpu-process.enabled/force-enabled` is set
   at startup (1390-1392). If it survives, 313-320 force-disables with
   **`FEATURE_FAILURE_NO_DMABUF`** because `Feature::DMABUF` is off ("We use zwp_linux_dmabuf_v1
   and GBM directly to manage FBOs"). Finally, on Wayland without the native compositor,
   `Feature::GPU_PROCESS` is force-disabled with `FEATURE_FAILURE_WAYLAND_NO_NATIVE_COMPOSITOR`
   (334-345). The bare **`FEATURE_FAILURE_WAYLAND`** ID logged by FF151 is not present anywhere in
   this tree; it was the ID used by the pre-163 `gfxPlatformGtk::InitPlatformGPUProcessPrefs`
   override that blocked the GPU process on every Wayland session (the base class hook at
   gfx/thebes/gfxPlatform.cpp:2397 / gfxPlatform.h:987 is now a no-op on GTK). Either way the GPU
   process is unavailable on this device, so all compositing happens in the parent process.
6. **InitHardwareVideoConfig** (gfxPlatform.cpp:2824-3005): `Feature::HARDWARE_VIDEO_DECODING`
   is enabled by default (2877-2878), optionally `UserForceEnable`d by
   `media.hardware-video-decoding.force-enabled` (2892-2895), passes the gfxInfo check (2904-2912,
   OK thanks to V4L2), and is then handed to `InitPlatformHardwareVideoConfig`
   (gfxPlatformGtk.cpp:240-296): `!gfxVars::UseDMABuf()` ->
   `ForceDisable(Unavailable, "Requires DMABUF", "FEATURE_FAILURE_REQUIRES_DMABUF")` (250-256)
   and early return before zero-copy setup (258-260). `ForceDisable` is a runtime veto and beats
   `UserForceEnable` (FeatureState semantics in gfx/config/gfxFeature.cpp, not in the downloaded
   set). Back in gfxPlatform: `gfxVars::SetCanUseHardwareVideoDecoding(false)` (3004) and, in the
   `CODEC_HW_FEATURE_SETUP` macro, each `Feature::X_HW_DECODE` is only enabled
   `if (featureDec.IsEnabled())` (3018-3028), so `gfxVars::UseH264HwDecode()` etc. are false.
7. **RDD.** `FFmpegDecoderModule::Init` (dom/media/platforms/ffmpeg/FFmpegDecoderModule.h:37-145)
   builds `sSupportedHWCodecs` only from codecs whose `gfxVars::UseXHwDecode()` is true
   (85-102, 115-121); with all false, `IsHWDecodingSupported` (381-391) is false,
   `FFmpegVideoDecoder::ShouldDisableHWDecoding` returns true at 946-974 ("Codec ... is not
   accelerated"), `mHardwareDecodingDisabled` is set in the ctor (1004-1006) and
   `InitHWDecoderIfAllowed` never calls `ProcessInitHWDecoder` (1029-1046). Software decode.

## 2. Why FF151 about:support says HARDWARE_VIDEO_DECODING is "available" while decoding is software

- The about:support row for hardware video decoding and the `codecSupportInfo` list come from
  **nsIGfxInfo**, not from gfxConfig. `GfxInfo::GetFeatureStatusImpl` returns
  `FEATURE_STATUS_OK` for `FEATURE_HARDWARE_VIDEO_DECODING` as soon as `mIsV4L2Supported` is
  true (GfxInfo.cpp:1668-1671), and `FEATURE_H264/VP8/VP9_HW_DECODE` return OK from the
  `kFeatureToCodecs` table when `mV4L2SupportedCodecs` has the bit (1584-1623). Those bits are
  set purely from v4l2test's `VIDIOC_ENUM_FMT` output: CAPTURE contains `NV12`/`YV12` and OUTPUT
  contains `H264`/`VP80`/`VP90` (971-991). No buffer is ever allocated, exported or decoded.
  `MCSInfo::AddSupport(H264HardwareDecode ...)` at 979/984/989 is what populates the
  "H264 HWDEC / VP8 HWDEC / VP9 HWDEC" codec-support string.
- The gate that actually matters at runtime is gfxConfig's `Feature::HARDWARE_VIDEO_DECODING`,
  which `InitPlatformHardwareVideoConfig` force-disables with `FEATURE_FAILURE_REQUIRES_DMABUF`
  (gfxPlatformGtk.cpp:250-256) because `UseDMABuf` is false after `FEATURE_FAILURE_NO_DRM_DEVICE`.
  That drives `gfxVars::CanUseHardwareVideoDecoding` (gfxPlatform.cpp:3004) and the per-codec
  `UseXHwDecode` vars (3018-3028) that the RDD consults (FFmpegDecoderModule.h:85-102,
  FFmpegVideoDecoder.cpp:946-974). about:support's Decision Log shows this one as unavailable;
  the "available" row above it is the gfxInfo verdict.
- Even if the gate were open, `FFmpegDecoderModule::Init` runs only in RDD/Utility processes
  (FFmpegDecoderModule.h:46-52) and `ShouldDisableHWDecoding` additionally requires the decoder
  to run in the RDD/GPU process (975-978) and hardware WebRender in the content allocator
  (982-990: "Hardware WebRender is off, VAAPI is disabled").

## 3. The V4L2 decode data path in FFmpegVideoDecoder and where it breaks on this device

What Firefox expects from FFmpeg:

- `InitV4L2Decoder` (FFmpegVideoDecoder.cpp:825-876) picks the wrapper codec by name:
  `FindVideoHardwareAVCodec(mLib, mCodecID)` with `AV_HWDEVICE_TYPE_NONE` returns
  `avcodec_find_decoder_by_name("h264_v4l2m2m" | "vp8_v4l2m2m" | "vp9_v4l2m2m" | "hevc_v4l2m2m" |
  "av1_v4l2m2m")` (3555-3576). `InitHWCodecContext(ContextType::V4L2)` installs
  `get_format = ChooseV4L2PixelFormat` (1592-1594), which accepts **only `AV_PIX_FMT_DRM_PRIME`**
  (238-251). `apply_cropping = 0` is set because "our frames are opaque DRM buffers" (847-853).
  On success `mUsingV4L2 = true` (873) and `IsHardwareAccelerated()` becomes true (2798-2801).
- Per frame, `CreateImageForFrame` routes `mUsingV4L2` to `CreateImageV4L2` (2611-2621), which
  casts `mFrame->data[0]` to `AVDRMFrameDescriptor*` (2513), notes that the fds are owned by
  FFmpeg and reused (2519-2521), creates a 20-entry `VideoFramePool` (2524-2530) and calls
  `GetVideoFrameSurface(*desc, ...)` (2532-2533). The pool's V4L2 overload converts the FFmpeg
  descriptor into a `VADRMPRIMESurfaceDescriptor` (`FFmpegDescToVA`,
  FFmpegVideoFramePool.cpp:404-520): it refuses non-`DRM_PRIME` frames (408-418), refuses
  top/left crop (421-424), and splits the single contiguous object into planes: `DRM_FORMAT_YUV420`
  -> three `R8` layers at computed offsets (455-480), `DRM_FORMAT_NV12` -> `R8` + `GR88` layers
  with the UV offset `offset + yPitch * height` unless the descriptor carries a second plane
  (481-510). The surface then does `UpdateYUVData` -> `MoveYUVDataImpl` which `dup()`s the
  dma-buf fds (DMABufSurface.cpp:1918-1923, 1698-1712) and `ImportPRIMESurfaceDescriptor`
  records fourcc/modifier/offset/pitch per plane (1646-1682). `VerifyTextureCreation` is run once
  in the RDD (FFmpegVideoFramePool.cpp:381-387) using the snapshot GL context
  (`ClaimSnapshotGLContext` -> `GLContextProvider::CreateHeadless`, DMABufSurface.cpp:221-238).
- The image is a `DMABUFSurfaceImage` (gfx/layers/DMABUFSurfaceImage.cpp:35-77) whose
  `DMABUFTextureData::Serialize` ships the fds across IPC (gfx/layers/opengl/
  DMABUFTextureClientOGL.cpp:22-24, DMABufSurfaceYUV::Serialize 2061 /
  ImportSurfaceDescriptor 2000). In the compositor, `RenderLinuxTextureHost::Lock`
  (gfx/webrender_bindings/RenderLinuxTextureHost.cpp:44-84) calls `CreateTextures`, i.e.
  `DMABufSurfaceYUV::CreateTexture` (DMABufSurface.cpp:2107-2250): `UseDmaBufGL` demands
  `GL_OES_EGL_image` and `EGL_EXT_image_dma_buf_import` (261-288); attributes are
  `EGL_WIDTH/HEIGHT`, `EGL_LINUX_DRM_FOURCC_EXT`, `EGL_DMA_BUF_PLANE0_FD/OFFSET/PITCH_EXT` and,
  when the modifier is not INVALID, `MODIFIER_LO/HI` (2170-2192); then
  `eglCreateImage(EGL_NO_CONTEXT, EGL_LINUX_DMA_BUF_EXT, ...)` (2203-2205) and
  `glEGLImageTargetTexture2DOES(GL_TEXTURE_2D)` (2216). If that errors on a linear buffer it
  falls back to a GL copy (`CreateTextureViaCopyYUV`, 2226-2231).

What upstream FFmpeg's v4l2m2m actually provides:

- The upstream decoders (`M2MDEC`, v4l2_m2m_dec.c:241-268) advertise `AV_CODEC_CAP_HARDWARE`
  (254) and are therefore found by `FindHardwareAVCodec` (FFmpegDataDecoder.cpp:632-696) and by
  name. But they **never call `ff_get_format`** (no `get_format` use in v4l2_m2m_dec.c); the
  capture pixel format is taken straight from `VIDIOC_G_FMT` after `STREAMON`
  (v4l2_try_start, v4l2_m2m_dec.c:58-67) and can only be a software format from the
  `v4l2_fmt.c` table (YUV420 -> `AV_PIX_FMT_YUV420P` line 46, NV12 line 53, NV12M line 66,
  YUV420M line 72). Capture buffers are always `V4L2_MEMORY_MMAP` (v4l2_context.c:730-732,
  v4l2_buffers.c:657) and are `mmap()`ed into the process (688-695); output frames are plain
  sw frames wrapping that mapping (v4l2_buffer_buf_to_swframe, 324-359;
  ff_v4l2_buffer_buf_to_avframe, 575-600). There is no `AV_PIX_FMT_DRM_PRIME`, no
  `VIDIOC_EXPBUF`, no `V4L2_MEMORY_DMABUF` anywhere in these files. Firefox's V4L2 path was
  written against a downstream FFmpeg (the Raspberry Pi fork's `*_v4l2m2m` with DRM_PRIME
  output, which is what the "single buffer with all planes contiguous" comments at
  FFmpegVideoDecoder.cpp:847-853 and FFmpegVideoFramePool.cpp:455-480 describe).
- Consequence with a distro FFmpeg on any device: `avcodec_open2` succeeds, `mUsingV4L2` is set,
  the first frame arrives as `YUV420P`/`NV12` in CPU memory, `CreateImageV4L2` reads pixel bytes
  as a descriptor, `FFmpegDescToVA` returns `Nothing()` because `format != AV_PIX_FMT_DRM_PRIME`
  (408-418), `GetVideoFrameSurface` returns null -> `"V4L2 dmabuf allocation error"` (2534-2537),
  `mVideoFramePool` is dropped (2628-2632) and the decoder is recreated without HW.

Where each step breaks on the phone, in order:

| step | requirement | phone |
|---|---|---|
| gate | `Feature::DMABUF` -> `DMABufDevice::Init` render node + libgbm | no `/dev/dri/renderD*`, no GBM backend for Mali -> `FEATURE_FAILURE_NO_DRM_DEVICE` |
| codec | system libavcodec built with `--enable-v4l2-m2m`, found by name (3555-3576) | depends on the distro build; ffvpx (bundled) has no v4l2m2m |
| FFmpeg output | `AV_PIX_FMT_DRM_PRIME` frames (238-251, 2513) | upstream FFmpeg: never; RPi fork: needs `VIDIOC_EXPBUF`, which returns ENOTTY here |
| import | `EGL_EXT_image_dma_buf_import` in the compositor GL context (261-288, 2203) | missing / crashes in hybris EGL |
| formats | `zwp_linux_dmabuf_v1` only for the native compositor / HDR path (DMABufFormats.cpp, nsWaylandDisplay.cpp:867-875); not needed for plain texture import | absent in phoc hwcomposer backend; irrelevant for Option C |
| RDD check | `VerifyTextureCreation` needs a headless EGL context in the RDD: device or surfaceless platform (GLLibraryEGL.cpp:1205-1213, 192-215, 267-273) | hybris EGL has neither `EGL_EXT_device_enumeration` nor `EGL_MESA_platform_surfaceless` |

## 4. Design options

### Option A: "import-only" DMABuf device (no render node, no GBM)

Touch points: `DMABufDevice::Init` (DMABufDevice.cpp:239-290) would need a mode that reports
enabled without `mDrmRenderNode` (`IsEnabled`, 219-224; `GetDevice` already tolerates a missing
fd by returning null, 194-207). Every GBM allocation site must then cope with a null
`gbm_device`: `DMABufSurfaceRGBA::CreateGBM` (888-960), `DMABufSurfaceYUV::CreateYUVPlaneGBM`
(1714-), `SurfacePoolWayland` (gfx/layers/SurfacePoolWayland.cpp:134) and the HDR/NV12 copy
paths. `InitDmabufConfig` (gfxPlatformGtk.cpp:222-227) would stop force-disabling, and
`InitWebRenderConfig` must still block the native compositor (no `zwp_linux_dmabuf_v1`). Size
~150-250 lines; upstreamable in principle ("import-only DMABuf when there is no render node",
Mozilla already has the `UseDMABufSurfaceExport` split). Risk: low for the gate, but **no payoff
on this GLES stack**: every texture is created through `EGL_EXT_image_dma_buf_import`
(`UseDmaBufGL`, 261-288; `CreateTexture`, 2203-2216) and Firefox's renderer is GL-only. The
device's Vulkan does import dma-bufs (`VK_EXT_external_memory_dma_buf`), and Firefox's Vulkan
video path even maps Vulkan frames back to DRM_PRIME (`av_hwframe_map`, FFmpegVideoDecoder.cpp:
2404-2417) -- but it then imports them with the same EGL extension. A Vulkan import would need a
Vulkan->GL bridge (`GL_EXT_memory_object_fd` on the Mali GLES side, or a Vulkan blit into a
`EGL_ANDROID_image_native_buffer` buffer), i.e. it becomes Option B. Keep A as a later cleanup
once B exists.

### Option B: AHardwareBuffer / gralloc path

Idea: allocate gralloc buffers (hybris `libgralloc`/allocator HAL), hand their fds to the V4L2
capture queue in `V4L2_MEMORY_DMABUF` mode (REQBUFS(DMABUF) is accepted), and in the compositor
wrap the same buffer with `eglCreateImageKHR(EGL_NATIVE_BUFFER_ANDROID)` using
`EGL_ANDROID_image_native_buffer` / `EGL_HYBRIS_native_buffer2`, bound to
`GL_TEXTURE_EXTERNAL_OES` (`GL_OES_EGL_image_external`; `GL_EXT_YUV_target` lets the shader read
the YUV buffer directly).

Touch points:
- FFmpeg: upstream v4l2m2m hard-codes `V4L2_MEMORY_MMAP` (v4l2_context.c:730, v4l2_buffers.c:657)
  and has no API to inject fds; this needs either a downstream libavcodec patch
  (`V4L2_MEMORY_DMABUF` import with a caller-supplied fd pool, exposing the chosen fd per frame
  through `AVDRMFrameDescriptor`) or a Firefox-side V4L2 stateful decoder that bypasses FFmpeg
  (a new `PlatformDecoderModule`, roughly the size of the MediaCodec path).
- Firefox gfx: a new `BufferSurface` subclass next to `DMABufSurface`/`SHMBufSurface`
  (widget/gtk/BufferSurface.h) carrying a `native_handle` (fds + ints) and a stride/format
  description; a new `SurfaceDescriptor` arm; a `RenderTextureHost` that creates the EGLImage from
  the native buffer and samples `TEXTURE_EXTERNAL` (compare `RenderEGLImageTextureHost::
  CreateTextureHandle`, RenderEGLImageTextureHost.cpp:134-153, which already supports the
  `LOCAL_GL_TEXTURE_EXTERNAL` target via `GetPreferredEGLImageTextureTarget`). WebRender must be
  told the image is external (`ImageBufferKind::TextureExternal`), which the Android build already
  exercises.
- Reuse of the Android hosts: `SurfaceDescriptorAndroidHardwareBuffer` is dispatched in
  gfx/layers/composite/TextureHost.cpp:220 and `WebRenderTextureHost::GetAndroidHardwareBuffer`
  (gfx/layers/wr/WebRenderTextureHost.cpp:198-200), implemented in
  `gfx/layers/AndroidHardwareBuffer.{h,cpp}` (not in the downloaded set) on top of the NDK
  `AHardwareBuffer_*` + `eglGetNativeClientBufferANDROID` API and compiled only under
  `MOZ_WIDGET_ANDROID`. libhybris does not provide `libnativewindow`'s AHardwareBuffer entry
  points by default, so the realistic route is a thin GTK-side "NativeBufferSurface" built on
  `EGL_HYBRIS_native_buffer2` (`eglHybrisCreateNativeBuffer`/`eglHybrisLockNativeBuffer`), not a
  port of the Android classes.
- Gating: HARDWARE_VIDEO_DECODING must be allowed without `UseDMABuf` (see Option C), and
  `HW_DECODED_VIDEO_ZERO_COPY` (gfxPlatformGtk.cpp:262-295) stays off.
- Allocation must happen outside the RDD (section 5), so the parent process allocates and passes
  fds to the RDD over PRemoteDecoder/PVideoBridge, mirroring how `DMABufSurfaceYUV` already
  serialises fds (DMABufSurface.cpp:2000-2105).

Size: 1500-3000 lines plus an FFmpeg patch (or a Firefox-side V4L2 decoder). Upstreamability:
low (hybris-specific EGL path), though a generic "V4L2 DMABUF-import with externally allocated
buffers" layer could be argued for. Risk: high -- depends on the MediaTek decoder accepting
imported gralloc dma-bufs (REQBUFS(DMABUF) being accepted does not prove QBUF with a foreign fd
works), on gralloc producing linear or Mali-readable layouts, and on hybris EGL being stable in
a multi-process compositor.

### Option C: software-copy first increment (V4L2 without DMABuf)

Make Firefox treat `*_v4l2m2m` like a software decoder whose output is produced by the hardware.

Touch points:
- Gate: in `InitPlatformHardwareVideoConfig` (gfxPlatformGtk.cpp:250-256) do not force-disable
  when the only provider is V4L2 and DMABuf is unavailable; e.g. a new gfxVar
  (`UseV4L2SoftwareOutput`) set when `GfxInfo::mIsV4L2Supported && !UseDMABuf`, and keep
  `HW_DECODED_VIDEO_ZERO_COPY` disabled (262-295). `ShouldDisableHWDecoding`'s hardware-WebRender
  requirement (FFmpegVideoDecoder.cpp:982-990) can stay. VA-API and Vulkan keep requiring DMABuf.
- Decoder: in `InitHWCodecContext` do not install `ChooseV4L2PixelFormat` for this mode
  (1592-1594; upstream never calls it anyway), set `avctx->pix_fmt` to the preferred sw format
  before `avcodec_open2` (v4l2_decode_init copies it to `capture->av_pix_fmt`, v4l2_m2m_dec.c:206,
  and `v4l2_get_raw_format` tries it first, v4l2_context.c:500-504), and drop
  `apply_cropping = 0` (853) so FFmpeg applies the `VIDIOC_G_SELECTION` crop itself. In
  `CreateImageForFrame` (2611-2621) route `mUsingV4L2 && mFrame->format != AV_PIX_FMT_DRM_PRIME`
  to the ordinary `CreateImage` (2111-2200), which builds a `QuantizableBuffer` from
  `data[]/linesize[]` and copies into a `PlanarYCbCrImage` via `VideoData::CreateAndCopyData`
  (2186-2197). Check `SetChromaPlaneGeometryFromAVFormat` (2132) handles `AV_PIX_FMT_NV12`
  (two planes); if not, prefer `YUV420`/`YUV420M` on the capture queue (v4l2test reports `YV12`
  on this device -- the fourcc list in v4l2_fmt.c has no `YVU420` entry, so NV12 may be the only
  negotiable format and NV12 support in `CreateImage` becomes part of the patch). Keep
  `IsHardwareAccelerated()` true so the slow-decode fallback (1806-1816) and HW telemetry apply.
- Codec selection: `FFmpegDecoderModule::Init` requires `gfxVars::UseXHwDecode` (85-102),
  populated from `Feature::X_HW_DECODE` only when `featureDec.IsEnabled()`
  (gfxPlatform.cpp:3018-3028) -- the gate change above fixes that. PDM order in the RDD is ffvpx
  first, system FFmpeg second (PDMFactory.cpp:676-692), and `CheckAndMaybeCreateDecoder` takes
  the first PDM whose `Supports` is non-empty (370-394). ffvpx has no `*_v4l2m2m`, but it does
  support VP8/VP9/AV1 in software on aarch64 (toolkit/moz.configure:2631-2634), so VP8/VP9 never
  reach the system FFmpeg PDM; H.264/HEVC are only offered by the system FFmpeg (FFmpegDecoderModule.h:
  96-102). First increment therefore: H.264. For VP8/VP9 either generalise the
  `preferSystemForVulkan` insert-at-front logic (PDMFactory.cpp:681-689) to "system FFmpeg has a
  HW codec", or make `PDMFactory` prefer a PDM reporting `HardwareDecode`.
- FFmpeg build: distro libavcodec must include `--enable-v4l2-m2m`; Firefox dlopens
  `libavcodec.so.63 ... .53` (FFmpegRuntimeLinker.cpp:37-68, 79-105) and links the hw helpers it
  needs (FFmpegLibWrapper.cpp:316-365).
- Sandbox: nothing new (section 5).

Copy cost: 1080p NV12 is 1920*1080*1.5 = 3.1 MB per frame, 93 MB/s at 30 fps for one pass. The
path costs roughly three passes (CPU read of the V4L2 MMAP buffer -> shmem `PlanarYCbCrImage`,
IPC to the parent, texture upload in WebRender), ~280 MB/s of memory traffic, plus the fact that
V4L2 MMAP capture buffers are usually uncached CMA memory, so the first read is far slower than a
cached memcpy -- measure with `v4l2-ctl --stream-mmap` or `ffmpeg -c:v h264_v4l2m2m` before
committing. Size: ~200-400 lines across gfxPlatformGtk.cpp, GfxInfo.cpp, FFmpegVideoDecoder.cpp,
FFmpegDecoderModule.h, PDMFactory.cpp. Upstreamability: medium (a "V4L2 without DMABuf, copy
output" mode is a plausible generic fallback; Mozilla already keeps a VA-API copy fallback). Risk:
low-medium; the main unknown is the kernel decoder itself.

### Option D: Codec2 / droidmedia bridge (note only)

A gst-droid-style bridge (droidmedia -> Android OMX/Codec2 via libhybris) is outside Firefox
proper. Prior art exists: Sailfish OS ships `gmp-droid`, a Gecko Media Plugin (GMP) H.264 decoder
on droidmedia that returns I420 frames, i.e. a software-copy path through the GMP sandbox rather
than RDD. It avoids V4L2 entirely but ties the browser to the Android media stack and to a GMP
process that needs binder access. Out of scope for this analysis.

### Recommended order and prerequisites

1. **Prove the decoder from Linux userspace first**: `v4l2-ctl -d /dev/video1 --all`, then a
   full decode with `ffmpeg -c:v h264_v4l2m2m -i clip.mp4 -f null -` (MMAP) and
   `gst-launch-1.0 ... v4l2h264dec`. If the stateful decoder cannot stream with MMAP capture
   buffers, no Firefox option matters.
2. Option C (H.264 first, then the VP8/VP9 PDM-ordering change). This also validates the RDD
   sandbox and the decoder under real page loads.
3. Option B, once gralloc allocation + V4L2 DMABUF import is shown to work in a standalone test
   (allocate with hybris gralloc, QBUF the fds, EGL-import the same buffer in a GLES test app).
4. Option A / Vulkan import only if a Vulkan->GL bridge appears on the Mali stack.

## 5. Sandbox considerations (RDD)

- Broker policy `GetRDDPolicy` (security/sandbox/linux/broker/SandboxBrokerPolicyFactory.cpp:
  1003-1117): `AddGLDependencies` grants `/dev/dri` rdwr, `/dev/nvidia*`, `/etc`, `/usr/share`
  (414-425) plus DRI sysfs paths (85-157); library dirs come from `/lib*`, `/usr/lib*`,
  `/nix/store`, `ld.so.conf` and `LD_LIBRARY_PATH` (1020-1026, 292-320, 1060-1062).
  `AddV4l2Dependencies` (886-937, `MOZ_ENABLE_V4L2`) opens every `/dev/video*`, runs
  `VIDIOC_QUERYCAP`, and grants rdwr only to devices with `V4L2_CAP_VIDEO_M2M[_MPLANE]`
  (924-928), plus `/dev` rdonly because FFmpeg scans it (934-935; v4l2_m2m.c:290-315). So
  `/dev/video1` is already reachable from the RDD for Option C; the only pitfall is that the
  broker's probe opens the device with `O_RDWR|O_NONBLOCK` at policy build time (908) -- a driver
  that refuses a second opener would be excluded.
- Seccomp `RDDSandboxPolicy` (security/sandbox/linux/SandboxFilter.cpp:1988-2328): `ioctl`
  allows type `'d'` (DRM), `'b'` (dma-buf sync/export ioctls; the comment at 2158 notes `'b'` is
  also the binder type), `'V'` (V4L2, 2162-2165) and on aarch64 `'N'`/`'H'` for Tegra
  (2184-2190); `mmap`, `memfd_create` and `eventfd2` are allowed (1155-1175, 2222-2224). V4L2
  MMAP + QBUF/DQBUF therefore work today.
- What Option B would need and does not get: opening `/dev/binder`/`/dev/hwbinder`/
  `/dev/vndbinder` (no broker path; hybris gralloc talks to the allocator HAL through
  hwbinder), `/dev/ion` or `/dev/dma_heap/*` (no broker path; ION ioctl type `'I'` is not in the
  seccomp list, dma-heap type `'H'` would only pass by accident on aarch64), `/dev/ashmem`,
  the property-service socket, and the Android library trees (`/system/lib64`, `/vendor/lib64`,
  `/apex/...`) unless they appear in `ld.so.conf`/`LD_LIBRARY_PATH`. Conclusion: gralloc
  allocation and import must live in the unsandboxed parent process (the GPU process is disabled
  on this Wayland setup, gfxPlatformGtk.cpp:334-345) and only fds travel to the RDD, exactly as
  `DMABufSurface` fds do today. Importing a dma-buf fd into the V4L2 queue inside the RDD only
  needs `'V'` ioctls, which are allowed.
- The Utility process (`GetUtilityProcessPolicy`, 1121-) has no video devices and no GL
  dependencies; video stays in `RemoteMediaIn::RddProcess` (PDMFactory.cpp:756-758,
  RemoteDecodeUtils.cpp:18-39 maps the Utility kinds to audio sandboxes).

## 6. Prefs, env vars and build knobs relevant now

| knob | where | effect on this device |
|---|---|---|
| `media.hardware-video-decoding.enabled` (true) / `.force-enabled` (false) | StaticPrefList.yaml:13608-13616; gfxPlatform.cpp:2880-2895; GfxInfo.cpp:1654-1660 | force-enabled only overrides the blocklist and lets gfxInfo probe; the `FEATURE_FAILURE_REQUIRES_DMABUF` `ForceDisable` (gfxPlatformGtk.cpp:250-256) still wins |
| `widget.dmabuf.enabled` (true) / `widget.dmabuf.force-enabled` (false) | 21730-21740; gfxPlatformGtk.cpp:201-206 | force-enabled overrides the blocklist, not the `DMABufDevice::Init` failure (222-227) |
| `MOZ_DRM_DEVICE=<path>` env | DMABufDevice.cpp:262-278 | any openable path makes `Init()` succeed (plain `open()`), flipping `UseDMABuf` to true; GBM then fails lazily (`GetDevice`, 194-207). Diagnostic only -- it also un-blocks `WEBRENDER_COMPOSITOR` up to the `wp_viewporter` check and makes `SurfacePoolWayland` try `CreateDMABuf` (134) |
| `gfx.webrender.compositor` (true on GTK) / `.force-enabled` | 8789-8838; gfxConfigManager.cpp:163; gfxPlatformGtk.cpp:305-332 | blocked by `FEATURE_FAILURE_WEBRENDER_COMPOSITOR_DISABLED` then `FEATURE_FAILURE_NO_DMABUF`; keep off, phoc has no `zwp_linux_dmabuf_v1` |
| `layers.gpu-process.enabled` (false on Linux) / `.force-enabled` | 10808-10847; GfxInfo.cpp:1390-1392; gfxPlatformGtk.cpp:334-345 | enabling it removes the compositor blocklist row but the GPU process is still force-disabled without the native compositor |
| `media.ffvpx-hw.enabled` (true on GTK) | 13067-13075; FFmpegVideoDecoder.cpp:1096-1099; FFmpegDecoderModule.h:382-386 | gates HW init inside the bundled ffvpx module only |
| `media.rdd-ffmpeg.enabled` (true), `media.ffmpeg.enabled` (true) | 13135-13138, 13337-13344; PDMFactory.cpp:678-679 | required for the system-FFmpeg PDM (the only one with `*_v4l2m2m` and H.264) in the RDD |
| `media.prefer-non-ffvpx` (false) | 13091-13094; PDMFactory.cpp:694-696 | only moves the Agnostic PDM ahead of ffvpx; does not reorder system FFmpeg vs ffvpx |
| `media.ffvpx.enabled` | not present in this tree's StaticPrefList.yaml | there is no pref to drop ffvpx video; ordering must be changed in `CreateRddPDMs` (676-692) |
| `media.hardware-video-decoding-vulkan.prefer-system-ffmpeg` (false) | 13635-13638; PDMFactory.cpp:683-689 | the existing "insert system FFmpeg first" switch, Vulkan-only today; the natural hook for Option C's VP8/VP9 ordering |
| `media.ffmpeg.vaapi.force-surface-zero-copy` (2), `media.ffmpeg.disable-software-fallback` (false), `media.libavcodec.allow-obsolete` (false) | 13399, 13331, 13346 | zero-copy pref is irrelevant without DMABuf; the fallback pref controls the slow-HW -> SW switch (FFmpegVideoDecoder.cpp:1808-1816) |
| `MOZ_ENABLE_V4L2` | toolkit/moz.configure:762-771 | defined for `arm`/`aarch64`/`riscv64` + GTK; gates `GetDataV4L2`, `InitV4L2Decoder`, `AddV4l2Dependencies`, the `'V'` ioctl rule |
| `MOZ_ENABLE_VAAPI`, `MOZ_ENABLE_VULKAN_VIDEO` | 755-759 | always on for GTK; `MOZ_USE_HWDECODE` is set per libavcodec version dir (ffmpeg63/moz.build:44-46) |
| system FFmpeg vs dlopen | FFmpegRuntimeLinker.cpp:37-68; toolkit/moz.configure:946-951 | there is no `--with-system-ffmpeg`: libavcodec is always dlopened at runtime by soname (63..53); `--with-system-libdrm`/`--with-system-gbm` (809-825, 791-807) affect only build-time headers, the runtime still dlopens `libgbm.so.1`/`libdrm.so.2` (DMABufDevice.cpp:51-52) |
| ffvpx on aarch64 Linux | toolkit/moz.configure:2631-2634 | bundled VP8/VP9/AV1 software decoders are built, so they shadow system FFmpeg for those codecs |

Environment variables worth using while debugging: `MOZ_GFX_DEBUG=1` (glxtest/v4l2test/vaapitest
logging), `MOZ_LOG=Dmabuf:5,PlatformDecoderModule:5,FFmpegVideo:5` (`LOGDMABUF`,
`PDM_INIT_LOG`, `FFMPEG_LOG`), `MOZ_GFX_SPOOF_GL_VENDOR/RENDERER/VERSION` (GfxInfo.cpp:393-398,
only useful to test blocklist matching).
