# FuriPhone FLX1s+: V4L2 codec capabilities and real-decode results (2026-11-28)

Device: FuriPhone FLX1s+, FuriOS 14 "forky", kernel `4.19.325-furiphone-radon` (aarch64), SoC MT6877.
All probes were run as the unprivileged user `furios` inside the phosh session, read-only, with the
tools in `tools/diag/` (`v4l2probe.py` v2, `v4l2decode.py` v1, `run-decode-smoke.sh`,
`v4l2_hide_nodes.c`). Raw logs are referenced by file name throughout; facts not taken from a log
are marked "(context)". Hypotheses are marked explicitly.

## 1. Device inventory

| Node | Driver (`VIDIOC_QUERYCAP`) | Card / bus | Driver version | Caps | Access (context) |
|---|---|---|---|---|---|
| `/dev/video1` | `mtk-vcodec-dec` | `platform:mt6877` | 4.19.255 | `VIDEO_M2M_MPLANE EXT_PIX_FORMAT STREAMING` | group `video` + ACL `user:furios:rw` |
| `/dev/video2` | `mtk-vcodec-enc` | `platform:mt6877` | 4.19.255 | `VIDEO_M2M_MPLANE EXT_PIX_FORMAT STREAMING` | same group |
| `/dev/video4..7` | `v4l2 loopback` ("Dummy video device", "Back Camera", "Front Camera", "Back Camera 2") | – | – | splane | shadow the codec node in FFmpeg's probe order |
| `/dev/vcu` | MediaTek VCU (CONFIG_VIDEO_MEDIATEK_VCU=y) | – | – | – | `root:root 0600`; the firmware-side daemon `vpud` (`/vendor/bin/vpud -f`, user `media`) runs in the Android LXC container |

Sources: `v4l2caps.txt` lines 2-4 and 143-145; `ff_h264_720p.log` (loopback node names). Kernel config
(context): `CONFIG_VIDEO_MEDIATEK_VCODEC=y`, `CONFIG_VIDEO_MEDIATEK_VCU=y`, `CONFIG_ION=y`, no
`DMABUF_HEAPS`.

> **Correction (same day, after reading the downstream driver source):** `v4l2probe.py` v2.1 used the
> wrong ioctl numbers for two calls — `VIDIOC_SUBSCRIBE_EVENT` is `_IOW('V', 90)` (the probe used 82) and
> `struct v4l2_exportbuffer` is 64 bytes (the probe used 48). Every `ENOTTY` reported below for
> `SUBSCRIBE_EVENT` and `EXPBUF` is therefore a **probe artefact, not a driver limitation**. Re-tested
> with correct numbers (2026-11-28, inline test): `SOURCE_CHANGE`, `EOS`,
> `V4L2_EVENT_MTK_VDEC_ERROR` (0x08002001) and `V4L2_EVENT_MTK_VDEC_NOHEADER` (0x08002002) all subscribe
> OK, and `VIDIOC_EXPBUF` returns a real dma-buf fd for OUTPUT and for NV12/M21S CAPTURE buffers
> (`/dmabuf:`, 8192 B placeholder size before header parse). The driver ops table confirms both
> (`mtk_vcodec_dec.c`: `.vidioc_expbuf = v4l2_m2m_ioctl_expbuf`, `.vidioc_subscribe_event =
> vidioc_vdec_subscribe_evt`). Fixed in `v4l2probe.py` v2.2 / `v4l2decode.py` v1.1. The remaining
> conclusions (no header parse / no frame from Linux userspace yet) stand.

## 2. Decoder `/dev/video1` formats

### 2.1 OUTPUT_MPLANE (compressed input), `VIDIOC_ENUM_FMT` + `VIDIOC_ENUM_FRAMESIZES` (`v4l2caps.txt` l.5-14)

| FourCC | Description | Min | Max | Step |
|---|---|---|---|---|
| `H264` | H.264 | 16x16 | 4096x2176 | 16x32 |
| `H265` | H.265 | 16x16 | 4096x2176 | 64x64 |
| `HEIF` | HEIF | 16x16 | 16383x16383 | 64x64 |
| `MPG2` | MPEG-2 ES | 16x16 | 2048x1088 | 16x32 |
| `MPG4` | MPEG-4 part 2 ES | 16x16 | 2048x1088 | 16x32 |
| `H263` | H.263 | 16x16 | 1408x1152 | 16x32 |
| `VP80` | VP8 | 16x16 | 2048x1088 | 16x32 |
| `VP90` | VP9 | 16x16 | 4096x2176 | 64x64 |
| `WVC1` | VC-1 (WVC1) | 16x16 | 4096x2176 | 16x16 |

No AV1 format is enumerated.

### 2.2 CAPTURE_MPLANE (decoded output), 19 formats (`v4l2caps.txt` l.15-34)

`ENUM_FRAMESIZES` fails with `EINVAL` for every capture format, so no size table exists on this side.

| FourCC | Description reported by the driver | Flag |
|---|---|---|
| `M21S`, `M2CS`, `MTSR`, `MTST`, `MCSR`, `MCST`, `MACS`, `MJSR`, `MJST`, `JCSR`, `JCST`, `MM21`, `MT21`, `MT2R`, `MT2T`, `MTCR`, `MTCT` | "Mediatek Video Block Format" (17 private block/tiled/compressed layouts) | reported as COMPRESSED |
| `YV12` | Planar YVU 4:2:0 | – |
| `NV12` | Y/CbCr 4:2:0 | – |

Only `NV12` and `YV12` are standard, linear formats usable by generic userspace. `MM21` is the upstream
`V4L2_PIX_FMT_MM21` tiled layout that GStreamer maps to `NV12_16L32S` (context: `gst-inspect-1.0
v4l2h264dec` lists raw `NV12_16L32S, YV12, NV12` and DMABuf `NV12:0x0b00000000000001, YV12, NV12`).

### 2.3 Controls of interest (`VIDIOC_QUERY_EXT_CTRL` walk, 22 controls, `v4l2caps.txt` l.36-58)

| ID | Name | Type / range | Flags |
|---|---|---|---|
| `0x00980927` | `V4L2_CID_MIN_BUFFERS_FOR_CAPTURE` | INTEGER 0..32, default 1 | READ_ONLY, VOLATILE |
| `0x00992000` | Video frame interval | INTEGER 16666..41719, default 33333 | READ_ONLY, VOLATILE |
| `0x00992002` | Video decode mode | INTEGER 0..32 | WRITE_ONLY |
| `0x00992003` | Video frame size | INTEGER 0..65535 | WRITE_ONLY |
| `0x00992004` | Video fixed maximum frame size | INTEGER 0..65535 | WRITE_ONLY |
| `0x00992007` | MTK Color Description for HDR | U32[17] | VOLATILE, HAS_PAYLOAD |
| `0x00992008` | Video aspect ratio | INTEGER, default 65537 (=1:1) | READ_ONLY, VOLATILE |
| `0x00992009` | Wait key frame | INTEGER 0..255 | WRITE_ONLY |
| `0x0099200b` | Video Sec Decode path | INTEGER 0..32 | WRITE_ONLY |
| `0x0099200c` / `0x0099200d` | Video fix buffers / for svp | INTEGER 0..15 | READ_ONLY, VOLATILE |
| `0x0099200e` | MTK Query Interlacing | BOOLEAN | VOLATILE |
| `0x0099200f` | MTK Query HW/SW Codec Type | U32 0..10 | HAS_PAYLOAD |
| `0x00992010` | Vdec Operating Rate | INTEGER 0..4096 | WRITE_ONLY |
| `0x00992012` | Video queued frame buf count | INTEGER 0..64 | WRITE_ONLY |
| `0x0099202e` / `0x0099203f` | Video Log (set) / Get Video Log | STRING 255 / 1024 | WRITE_ONLY / READ_ONLY |
| `0x00992030` | Vdec Realtime Priority | INTEGER -128..1 | WRITE_ONLY |

None of the standard stateful-decoder controls beyond `MIN_BUFFERS_FOR_CAPTURE` exist (no profile/level
read-back, no `V4L2_CID_MPEG_VIDEO_DEC_DISPLAY_DELAY`). The two string controls `Video crc path` /
`Video golden path` (`0x00992005/6`) and `Get Video Log` suggest a debug/verification interface.

### 2.4 REQBUFS memory types (`REQBUFS(count=0)`, allocates nothing, `v4l2caps.txt` l.60-62)

| Queue | MMAP | USERPTR | DMABUF |
|---|---|---|---|
| OUTPUT_MPLANE | ok | `EINVAL` | ok |
| CAPTURE_MPLANE | ok | `EINVAL` | ok |

## 3. Decoder format negotiation (`S_FMT` only, fresh fd per test, `v4l2caps.txt` l.63-141)

* Defaults on a fresh context: OUTPUT `H264 64x64`, 1 plane, `sizeimage=4096`; CAPTURE `M21S 64x64`,
  1 plane, `sizeimage=6144`, `bytesperline=64`, colorspace REC709 (l.64-65).
* `VIDIOC_TRY_FMT` on OUTPUT returns `EINVAL` for every codec and every size (9 codecs x 6 sizes, l.66-137),
  while the subsequent `VIDIOC_S_FMT` with the same parameters succeeds and echoes the requested size
  unchanged, including sizes above the enumerated maximum (7680x4320 for H264 is accepted, l.71) and
  `sizeimage=0`. TRY_FMT is therefore unusable for negotiation; S_FMT does not validate against
  `ENUM_FRAMESIZES`.
* After OUTPUT S_FMT the CAPTURE `G_FMT` is unchanged: still `M21S 64x64 sizeimage=6144`, only the
  colorspace flips from REC709 to DEFAULT (l.67, 69, 75, ...). The driver does not derive the capture
  format from the output resolution.
* CAPTURE `S_FMT NV12`/`YV12` is accepted and height-aligned to 1088: `1920x1080 -> 1920x1088`,
  1 plane, `sizeimage=3133440`, `bpl=1920` (l.138, 140). A 3840x2160 request is clamped to
  `2048x1088`, `sizeimage=3342336`, `bpl=2048` (l.139, 141) -- i.e. the capture side on a fresh context
  is limited to 2048x1088 regardless of the 4096x2176 OUTPUT maximum.

## 4. Buffer test (`v4l2probe.py --buffer-test`, private context, H264 1280x720 OUTPUT, `v4l2buftest.txt`)

Sequence per capture format: OUTPUT `S_FMT H264 1280x720 sizeimage=2MiB` -> `REQBUFS(2,MMAP)` ->
`QUERYBUF[0]` (`len=2097152`, mmap ok) -> CAPTURE `S_FMT <fmt> 1280x720` -> `REQBUFS(4)` ->
`QUERYBUF[0]` -> mmap -> `VIDIOC_EXPBUF`. No STREAMON, no QBUF.

| CAPTURE format | S_FMT result | REQBUFS(4, MMAP) | REQBUFS(4, DMABUF) | QUERYBUF[0] plane 0 | mmap | EXPBUF |
|---|---|---|---|---|---|---|
| `M21S` | 1280x768, 1 plane, 1474560 B | 4 | – | `len=6144 off=0x40000000` | ok | `ENOTTY` |
| `MM21` | 1280x768, 2 planes, 983040 + 491520 B | `EINVAL` | `EINVAL` | – | – | – |
| `MT21` | 1280x768, 2 planes, 983040 + 491520 B | `EINVAL` | `EINVAL` | – | – | – |
| `YV12` | 1280x768, 1 plane, 1474560 B | 4 | – | `len=6144 off=0x40000000` | ok | `ENOTTY` |
| `NV12` | 1280x768, 1 plane, 1474560 B | 4 | – | `len=6144 off=0x40000000` | ok | `ENOTTY` |

Observations:
* The capture buffers that `QUERYBUF` reports have `length=6144`, the placeholder size of the default
  64x64 `M21S` format, not the 1474560 bytes that `S_FMT` returned. The mmap succeeds but maps 6 KiB. This
  is the strongest evidence that the driver sizes capture buffers from its own (VCU-side) picture
  information, not from the userspace `S_FMT`.
* ~~`VIDIOC_EXPBUF` returns `ENOTTY` on CAPTURE for every format that allocates~~ — **probe bug**
  (48-byte struct instead of 64; see Correction at the top). With the right ioctl number EXPBUF works
  on both queues.
* The two-plane MediaTek formats `MM21`/`MT21` cannot allocate buffers at all (`EINVAL` for both
  MMAP and DMABUF), even though `S_FMT` accepted them with plausible plane sizes.

## 5. Real-decode smoke tests (`run-decode-smoke.sh`, 2026-11-28T16:09Z, ffmpeg 9.0.2-1, GStreamer 1.28.7)

The LD_PRELOAD shim `v4l2_hide_nodes.so` hid `/dev/video4..7` from FFmpeg so that it reaches
`/dev/video1` (`decode-smoke.txt` l.2). Every decode was capped at 20 s; no run hit the timeout.

### 5.1 FFmpeg `*_v4l2m2m`

| Clip | Decoder | Device | Formats requested | Failure point | Result |
|---|---|---|---|---|---|
| `test_h264_720p.mp4` (1280x720 CB) | `h264_v4l2m2m` | `/dev/video1 mtk-vcodec-dec` mplane | `output=H264/none capture=M21S/yuv420p` | `capture buffer[0] initialization (Invalid argument)` -> `can't request capture buffers` -> `Error submitting packet to decoder: Cannot allocate memory` on every packet | 60 packets, 0 frames, 60 decode errors, `Decode error rate 1 exceeds maximum 0.666667`, exit 69 |
| `test_h264_1080p_10s.mp4` (1920x1080 High) | `h264_v4l2m2m` | same | same | same | 300 packets, 0 frames, 300 errors, exit 69 |
| `test_h264_4k_4s.mp4` (3840x2160 High) | `h264_v4l2m2m` | same | same | same | 120 packets, 0 frames, 120 errors, exit 69 |
| `test_hevc_720p.mp4` | `hevc_v4l2m2m` | none | – | `Could not find a valid device` -> `can't configure decoder` -> `Error while opening decoder: Invalid argument` | exit 234 (-22) |
| `test_vp9_720p.webm` | `vp9_v4l2m2m` | `/dev/video1` | `output=VP90/none capture=M21S/yuv420p` | identical capture-buffer failure | 60 packets, 0 frames, exit 69 |
| `test_vp9_1080p_6s.webm` | `vp9_v4l2m2m` | `/dev/video1` | same | identical | 180 packets, 0 frames, exit 69 |

Sources: `decode-smoke.txt` l.4-151, `ff_h264_v4l2m2m_test_h264_720p.log` l.15-25,
`ff_h264_v4l2m2m_test_h264_1080p_10s.log`, `ff_h264_v4l2m2m_test_h264_4k_4s.log`,
`ff_vp9_v4l2m2m_test_vp9_720p.log` l.11-21, `ff_vp9_v4l2m2m_test_vp9_1080p_6s.log`,
`ff_hevc_v4l2m2m_test_hevc_720p.log`.

Where in the sequence it fails: FFmpeg opens `/dev/video1`, recognises `mtk-vcodec-dec` in mplane
mode, keeps the driver's default capture FourCC `M21S` (it has no mapping for it, hence
`M21S/yuv420p`), and then fails while initialising capture buffer 0; this happens before any frame is
decoded and is repeated for each packet. Hypothesis (from the structure of FFmpeg's
`ff_v4l2_buffer_initialize`, not from the logs): for CAPTURE buffers that function ends with
`VIDIOC_QBUF`, which the probe's buffer test never issues; since REQBUFS/QUERYBUF/mmap of `M21S` buffers
succeeded in `v4l2buftest.txt`, the `EINVAL` most plausibly comes from the initial `QBUF` of the 6144-byte
placeholder buffer, or from FFmpeg rejecting the plane geometry. A strace of one run would settle this.

The HEVC decoder cannot even find a device because `hevc_v4l2m2m` probes for `V4L2_PIX_FMT_HEVC`
("HEVC") while the driver enumerates `H265` only (`v4l2caps.txt` l.7).

Early run without the shim (`ff_h264_720p.log` l.59-75): FFmpeg probes `/dev/video7..4` in reverse
readdir order, the loopback nodes claim to accept the format, FFmpeg picks `/dev/video4` ("Dummy
video device"), and fails with `output VIDIOC_REQBUFS failed: Device or resource busy`. Without the
shim FFmpeg never reaches the codec node at all.

Software reference (`decode-smoke.txt` l.153-155): libavcodec `h264`, 1080p 10 s, all threads:
`utime=4.856s stime=0.230s rtime=0.829s`, maxrss 144 MiB -- i.e. ~360 fps on the CPU.

### 5.2 GStreamer `v4l2h264dec` / `v4l2vp9dec`

| Clip | Pipeline | Failure | Log |
|---|---|---|---|
| 720p / 1080p / 4K H.264 (`test_h264_*.mp4`) | `qtdemux ! h264parse ! v4l2h264dec ! fpsdisplaysink` | `failed delayed linking some pad of GstQTDemux ... to some pad of GstH264Parse`, `streaming stopped, reason not-linked (-1)`; the decoder is never opened | `gst_h264_720p.log`, `gst_h264_1080p.log`, `gst_h264_4k.log`, `gst_h264_1088_probe.log` |
| VP9 1080p (`test_vp9_1080p_6s.webm`) | `matroskademux ! v4l2vp9dec` | same `not-linked (-1)` | `gst_vp9_1080p.log` |
| H.264 1920x1088 (coded-size-aligned clip) | same H.264 pipeline | caps negotiated down to `v4l2h264dec0:sink` (`byte-stream, au, high, level 4, 1920x1088`); then `gst_v4l2_object_acquire_format: V4L2 format M21S not supported` -> `not negotiated` -> `Failed to setup capture queue`; also `Failed to get default compose rectangle with VIDIOC_G_SELECTION: Invalid argument` | `gst_h264_1088.log` l.8-18 |
| H.264 3840x2176 | same | identical `V4L2 format M21S not supported` | `gst_h264_2176.log` |
| VP9 1920x1088 | `matroskademux ! v4l2vp9dec` | identical `V4L2 format M21S not supported`, plus a `GStreamer-CRITICAL gst_structure_remove_field: assertion 'IS_MUTABLE'` | `gst_vp9_1088.log` |
| HEVC 720p | `v4l2h265dec` | element does not exist in this GStreamer build (no `H265`/`HEVC` mapping registered) | `gst_hevc_720p.log` |

Hypothesis for the `not-linked` failures with the normal clips: `v4l2h264dec`/`v4l2vp9dec` build their
sink caps from `ENUM_FRAMESIZES` (step 16x32 for H264, 64x64 for VP9, section 2.1); 720, 1080 and 2160
are not multiples of 32 (or 64), so the demuxer output cannot be linked, whereas 1088 and 2176 are.
This is consistent with the clips but not proven by the logs.

Where GStreamer fails for the aligned clips: after queuing the first compressed buffers it calls
`G_FMT` on CAPTURE (`gst_v4l2_object_acquire_format`), receives the driver default `M21S` (the same
`M21S 64x64` seen in section 3) and aborts because it has no GstVideoFormat for `M21S`. It never tries
to `S_FMT` NV12 on CAPTURE, so GStreamer, like FFmpeg, dies at capture-queue setup.

### 5.3 Minimal custom client `v4l2decode.py` (`dec_h264_720p.txt`)

Input: `test_h264_720p.h264` (Annex-B, 60 access units, 804391 bytes), `capture_pref=NV12`.
Sequence and result:

1. OUTPUT `S_FMT -> H264 1920x1088 sizeimage=1048576`; `REQBUFS -> 4 buffers`, plane length 1048576.
2. OUTPUT `STREAMON ok`, 2 AUs (SPS/PPS + IDR) queued.
3. Polled CAPTURE `G_FMT` for 11.999 s: still `M21S 64x64 planes=1 sizes=[6144] bpl=[64] cs=0`.
4. `!! driver never reported a parsed picture size (still 64x64); giving up` -- CAPTURE was never set up.

So even with OUTPUT streaming and headers queued, this driver never updates the capture format. Whether
the VCU actually consumed the two AUs is unknown (no DQBUF on OUTPUT was attempted before the timeout).

## 6. Encoder `/dev/video2` summary (`v4l2caps.txt` l.143-339)

* OUTPUT_MPLANE (raw input), 14 formats: `NM12 NM21 YM12 YM21 YU12 YV12 NV12 NV21 BGR3 RGB3 AR24 BA24 BGR4 RGB4`;
  `ENUM_FRAMESIZES` `EINVAL` for all. `S_FMT` accepts 1920x1080 and 3840x2160 for every format with
  exact plane sizes (e.g. `NM12 3840x2160 -> 8294400 + 4147200`, `RGB4 3840x2160 -> 33177600`).
* CAPTURE_MPLANE (compressed output): `H264` 160x128..4096x2176 step 16x8; `H265` same range; `HEIF`
  16x16..16383x16383; `MPG4` 16x16..640x480; `H263` 176x144 only. `TRY_FMT` works here (returns the
  requested size), unlike on the decoder.
* Defaults: CAPTURE `H264 160x128 sizeimage=20480`; OUTPUT `NM12 160x128`, 2 planes (25600 + 12800).
* 49 controls, including standard `V4L2_CID_MPEG_VIDEO_*` (B frames 0..3, GOP, bitrate mode VBR/CBR/CQ,
  bitrate up to 400 Mbit/s, H264 profile Baseline..High, level 1..5.1, HEVC Main / level up to 5.1,
  I/P/B QP, force key frame) plus MTK private controls (`0x00992011..0x0099203f`: secure path,
  scenario, operation rate, ROI, HEIF grid, max width/height 3840, TSVC, QP control, dummy NAL, logs).
* REQBUFS accepts MMAP, USERPTR and DMABUF on both queues (l.267-268), i.e. the encoder is more
  permissive than the decoder. No SUBSCRIBE_EVENT support either. The encoder was not exercised with real data.

## 7. Conclusions

### 7.1 Proven by the logs

* `/dev/video1` is a MediaTek stateful M2M decoder reachable by the unprivileged user, enumerating 9
  compressed input formats up to 4096x2176 (H264/H265/VP9/VC1) and 19 capture formats of which only
  `NV12` and `YV12` are standard (`v4l2caps.txt`).
* The driver has no V4L2 event support (`SOURCE_CHANGE`/`EOS` `ENOTTY`), `TRY_FMT` always fails on
  the decoder, `S_FMT OUTPUT` is accepted without validation, and the capture format is never derived
  from the output format or from queued headers (`v4l2caps.txt`, `dec_h264_720p.txt`).
* Capture MMAP buffers are allocated with a 6144-byte placeholder length regardless of `S_FMT`, and
  `VIDIOC_EXPBUF` is not implemented (`ENOTTY`) -> no dma-buf export from the decoder (`v4l2buftest.txt`).
* `MM21`/`MT21` cannot allocate buffers at all; only `NV12`, `YV12` and `M21S` reach QUERYBUF.
* Every stock userspace path fails before the first decoded frame: FFmpeg at capture-buffer
  initialisation (`EINVAL`), GStreamer at `acquire_format` (`M21S not supported`) or earlier at caps
  linking, HEVC not even found by either (`decode-smoke.txt`, `gst_*.log`, `ff_*.log`).

### 7.2 Not proven

* **Hardware decoding from Linux userspace is NOT demonstrated.** Zero frames were produced by any path.
  Nothing in the logs shows the VCU/`vpud` processing a single access unit, so it is unknown whether
  the user-side node is functional at all without the Android Codec2 stack.
* It is unknown whether the decoder would work with DMABUF capture buffers (ION-allocated), whether
  `QBUF` on OUTPUT succeeds (never checked by DQBUF), or whether a VCU IPC/permission problem hides
  behind the silent capture format (`/dev/vcu` is root-only; `vpud` lives in the container).
* The exact source of FFmpeg's `EINVAL` (QBUF vs. geometry check) is a hypothesis, see 5.1.

### 7.3 Most likely explanation (hypothesis)

The downstream 4.19 `mtk-vcodec` driver implements MediaTek's own Android-era protocol: the capture
side is set up only after the VCU firmware (via `vpud` over `/dev/vcu`) has parsed the stream headers,
and MediaTek's Codec2 plugin (`libcodec2_mtk_vdec.so`) drives it with private controls (`Video decode
mode`, `Video frame size`, `Video fixed maximum frame size`, `Video queued frame buf count`) and
MMAP/DMABUF buffers backed by gralloc/ION. It does not implement the upstream stateful-decoder contract:
no `SOURCE_CHANGE` event, `TRY_FMT` unimplemented, no capture `ENUM_FRAMESIZES`, no `EXPBUF`,
placeholder buffer sizes. Generic clients (FFmpeg, GStreamer, `v4l2decode.py`) therefore stall at
capture setup. Whether the lack of a visible header parse in `dec_h264_720p.txt` is a protocol
difference (e.g. the driver expects the client to set the capture size itself via the private
controls) or a VCU communication failure for a non-Android client cannot be decided from these logs.

### 7.4 Next experiments

1. Read the driver sources in `FuriLabs/linux-furiphone-radon`:
   `drivers/media/platform/mtk-vcodec/mtk_vcodec_dec.c` (the `vidioc_vdec_s_fmt`/`g_fmt`/`reqbufs`/
   `qbuf` handlers, what updates the capture `q_data`), `vdec_vcu_if.c` (which VCU messages carry
   picture info and when), and `mtk-vcu/mtk_vcu.c` (how `/dev/vcu` is opened and whether a non-Android
   client can obtain VCU service). Check for the `MIN_BUFFERS_FOR_CAPTURE` update path and any
   `V4L2_EVENT_SOURCE_CHANGE` code that might exist but be unreachable.
2. Try DMABUF import mode on CAPTURE with ION-allocated buffers (`/dev/ion`, `CONFIG_ION=y`), sized
   for 1920x1088 NV12, since MMAP buffers come out as 6144-byte placeholders.
3. Study how gst-droid / Codec2 (`libcodec2_mtk_vdec.so`, `android.hardware.media.c2@1.2-mediatek`)
   talks to the same node: strace `vpud` and the Codec2 service inside the container, or run
   `droidvdec` from `gstreamer1.0-droid` (which goes through the Android media stack) as a working
   reference and compare the ioctl sequence.
4. Extend `v4l2decode.py`: DQBUF the OUTPUT buffers to confirm the VCU consumed them; set the private
   controls `Video frame size`/`Video fixed maximum frame size` before STREAMON; try `S_FMT CAPTURE
   NV12 1280x720` + `REQBUFS` + `STREAMON CAPTURE` **before** `STREAMON OUTPUT`; queue many more AUs
   before polling `G_FMT`; read `Get Video Log` (`0x0099203f`) and `MTK Query HW/SW Codec Type`
   (`0x0099200f`) after queuing for diagnostics.
5. strace one FFmpeg run to pin the `EINVAL` ioctl, and run GStreamer with `GST_DEBUG=v4l2*:7` on the
   1088 clip to see if `S_FMT NV12` on CAPTURE before `acquire_format` changes anything.

### 7.5 Firefox upstream requirements vs. this device

| Requirement (Firefox 151 behaviour) | Status on FLX1s+ | Evidence |
|---|---|---|
| `gfxtest` V4L2 check: a `/dev/video*` M2M node whose CAPTURE list contains `NV12` or `YV12` | **passes** (both enumerated) | `v4l2caps.txt` l.33-34 |
| FFmpeg `*_v4l2m2m` decoder opens the node and allocates capture buffers (`REQBUFS` + per-buffer init) | **fails** (`capture buffer[0] initialization (Invalid argument)`) | `decode-smoke.txt`, `ff_*_v4l2m2m_*.log` |
| FFmpeg finds the node at all without a device hint (probe order) | **fails** unless the loopback nodes are hidden | `ff_h264_720p.log` |
| Zero-copy path: `VIDIOC_EXPBUF` -> DRM PRIME dma-buf -> `EGL_EXT_image_dma_buf_import` | **fails** (`EXPBUF ENOTTY`; see also `egl-gles-caps.md`) | `v4l2buftest.txt` |
| HEVC via `hevc_v4l2m2m` (expects `HEVC` fourcc) | **fails** (`Could not find a valid device`; driver exposes `H265`) | `decode-smoke.txt` l.88-95 |
| Stateful-decoder resolution change via `SOURCE_CHANGE` event | **unsupported** (`ENOTTY`) | `v4l2caps.txt` l.35 |
| Software fallback (libavcodec h264 on 8 cores) | works, ~360 fps at 1080p | `decode-smoke.txt` l.153-155 |

Net effect: Firefox's static gfxtest would advertise V4L2 as usable, but the FFmpeg-based decoder
would fail on the first frame exactly like the command-line runs above, so HW video must remain
disabled (or be routed through a different path) until one of the experiments in 7.4 produces frames.
