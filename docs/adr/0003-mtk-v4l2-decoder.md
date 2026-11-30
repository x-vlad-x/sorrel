# ADR-0003: Furifox's own V4L2 decoder module for mtk-vcodec-dec (MtkV4l2 PDM)

- Status: accepted, implemented (patch `20-media/0001`, Firefox branch `furifox-161`)
- Date: 2026-11-29
- Supersedes: Option C of ADR-0002 ("FFmpeg v4l2m2m + mmap NV12 copy")
- Related: ADR-0002, `docs/architecture/v4l2-decoder-integration-design.md`, `tools/diag/mtkvdec-test/`,
  `bench/suites/video/`

## Context

ADR-0002 Gate 0 is passed: the MT6877 decoder (`/dev/video1`, driver `mtk-vcodec-dec`, downstream
Android 4.19) decodes from an unprivileged Linux process. Facts learned on the device:

1. Both queues must use `V4L2_MEMORY_DMABUF` (the driver forwards dma-buf fds to the `vpud` VCU daemon);
   MMAP buffers are accepted but never decoded. The dma-bufs come from **legacy ION** (`/dev/ion`, heap
   mask 0x400; the kernel has no dma-heaps). CAPTURE QBUF must carry `reserved = 0xFFFFFFFF`.
2. Output is always MediaTek-tiled. With one CAPTURE plane requested before the header is parsed the
   layout is **M21S** (16×32 luma tiles + 16×16 interleaved-UV tiles); for H.264/HEVC ≥ 1920×1088 the VCU
   switches to closed UFO compression unless `vendor.mtk.vdec.frame.layout.mode=0` (global, non-persistent
   Android property, settable without root via libhybris `setprop`).
3. Upstream FFmpeg `v4l2m2m` (what Firefox's V4L2 path uses) is MMAP-only and never yields DRM_PRIME;
   Firefox's V4L2 path is additionally gated on `Feature::DMABUF`, which cannot be enabled on this stack
   (no render node, no `EGL_EXT_image_dma_buf_import`).

## Decision

Add a dedicated PlatformDecoderModule, `dom/media/platforms/mtkv4l2/`, compiled for
`MOZ_ENABLE_V4L2 && aarch64`, created first in the RDD process, inert on any machine without an
`mtk-vcodec-dec` device:

- `MtkV4l2Core` — Gecko-independent client (V4L2 + ION + NEON M21S→I420 de-tiling). The same file builds
  the on-device test tool `tools/diag/mtkvdec-test`, so driver behaviour is tested outside Firefox.
- `MtkV4l2VideoDecoder` — MediaDataDecoder; de-tiles each picture **directly into the shared-memory
  YCbCr image** sent to the compositor (one CPU pass over the frame, no intermediate copy).
- `MtkV4l2DecoderModule` — PDM: H.264, HEVC (if `media.hevc.enabled`), VP9, VP8; declines alpha,
  >8-bit, LowLatency (WebRTC), `HardwareDecoderNotAllowed`, sizes above the hardware limits and
  tiny videos (`media.mtk-v4l2.min-pixels`, default 256×256).
- **Hardware is opened in `AsyncCreateDecoder`**, so "busy / no ION memory / no vpud" rejects creation and
  PDMFactory falls through to software. Run-time errors are `DECODE_ERR`, which MediaFormatReader turns
  into a software retry for hardware decoders on Linux.
- The parent process sets `vendor.mtk.vdec.frame.layout.mode=0` once before launching RDD
  (`posix_spawn` of `/usr/bin/setprop`, constant arguments, empty environment, fds ≥3 closed, default
  signals, 3 s timeout) when `media.mtk-v4l2.enabled` and `media.mtk-v4l2.disable-ufo` are true. If UFO
  output still appears the decoder rejects it (software fallback) — never garbage.
- Sandbox: **unchanged from upstream.** The RDD process has no access to `/dev/ion`; the decoder's
  dma-bufs are allocated by the parent on request (`PRDD::AllocateMtkIonBuffer(size) → FileDescriptor?`).
  The parent validates pref, device and size (≤ 64 MiB), rate-limits (256 buffers / 1 GiB per 10 s,
  keeps ≥ 1 GiB MemAvailable), chooses heap and caching itself and does fixed-argument ALLOC/SHARE on a
  background queue (short-lived ION client per buffer, no ION_IOC_FREE, FD_CLOEXEC). The RDD keeps only
  the V4L2 (`'V'`) and dma-buf (`'b'`) ioctls upstream already allows. (First iteration widened the RDD
  broker/seccomp for ION; replaced after security review, D12 → D17 in `docs/DECISIONS.md`.)

## Consequences

+ Hardware decode of H.264/HEVC/VP9/VP8 up to 4096×2176 in the sandboxed RDD process; measured RDD CPU
  for 1080p30 H.264 drops from ~0.55–0.77 to ~0.03–0.09 cores (`docs/MEASUREMENTS.md`, `bench/suites/video`).
+ No dependency on FFmpeg patches, DMABuf, GBM or a GPU process; fallback to software is automatic.
− One CPU copy per frame remains (de-tile into shmem) plus the compositor's texture upload in the parent;
  the parent's share is now the dominant video cost → Option B (gralloc / `EGL_ANDROID_image_native_buffer`
  zero-copy) stays on the plan.
− A compromised RDD can ask the parent for ION memory (not charged to its cgroup); bounded by the
  size/rate/MemAvailable limits above. One IPC round trip per buffer at decoder start (~25 buffers).
− The UFO property is global until reboot: other users of the vendor decoder (Waydroid apps, the system
  firefox if it ever decoded through Codec2) get the uncompressed layout as well. UFO is an optimisation,
  so they keep working; Furifox does not try to restore the value (racy with other instances).
− Downstream-only driver quirks are encoded in the core (reserved field, M21S request trick, LAST-based
  resolution change). Upstream mtk-vcodec (mainline, MT8183/8192/8195) uses MMAP + MM21 and stateless
  decoding; this module is not meant for it and declines it (driver-name check).

## Alternatives considered

- **Patch FFmpeg v4l2m2m** for DMABUF/ION + M21S and keep Firefox's FFmpeg path: two code bases to
  carry (system libavcodec is LGPL and shared with other apps; Firefox's bundled ffvpx has no v4l2m2m),
  still gated on `Feature::DMABUF`, and FFmpeg's v4l2m2m threading/buffer model hides the per-frame copy
  we want to control. Rejected.
- **GStreamer / Codec2 bridge (droidmedia)**: adds an out-of-sandbox daemon dependency and IPC per frame;
  Codec2 needs the Android HAL service graph. Kept only as a last resort (ADR-0002 Option D).
- **Waiting for mainline drivers**: not available for MT6877's downstream kernel.

## Upstream status

Not submitted. The core is hardware-specific (downstream driver ABI) and depends on an Android property;
Mozilla is unlikely to take it as-is. Upstreamable pieces, if ever: a generic "stateful V4L2 decoder with
DMABUF queues" PDM. Rebase risk: moderate — touches `PDMFactory::CreateRddPDMs`, `RDDProcessManager`, `PRDD.ipdl` +
`RDDChild` (one message), `StaticPrefList.yaml` (append-only); all hunks are small and self-contained.
