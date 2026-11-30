# MtkV4l2 decoder — integration design

Implementation of ADR-0003 (Firefox branch `furifox-161`, patch `patches/firefox/20-media/0001-*`).
Code: `dom/media/platforms/mtkv4l2/` in the Firefox tree.

## 1. Where it sits

```
content process                    RDD process (sandboxed)                         parent process
MediaFormatReader ──IPC──> RemoteDecoderParent                                     RDDProcessManager
                           └ PDMFactory::CreateRddPDMs                              └ PrepareHardwareInParent()
                              1. MtkV4l2DecoderModule  (first; declines → next)        setprop vendor.mtk.vdec
                              2. FFmpeg / ffvpx / ... (software)                        .frame.layout.mode 0
                           └ MediaChangeMonitor (AnnexB conversion, SPS/VPx changes)
                              └ MtkV4l2VideoDecoder ── TaskQueue (PLATFORM_DECODER pool)
                                  └ mtkv4l2::Decoder (MtkV4l2Core) ── /dev/video1, /dev/ion
                                     picture: ION dma-buf (M21S tiled, cached)
                                        └ NEON de-tile ──> PlanarYCbCrImage in shmem ──> compositor (parent)
```

`MtkV4l2Core.{h,cpp}` has no Gecko dependency; `tools/diag/mtkvdec-test` builds the same files on the
phone (g++), so every driver-level change is tested there first (`build.sh`, then the clip matrix).

## 2. Decoder lifecycle

| Step | Thread | What happens |
|---|---|---|
| `PDM::Startup` | RDD PDM init | `FindDecoderDevice`: `/dev/video*` (sysfs name pre-filter where readable) → QUERYCAP driver `mtk-vcodec-dec`, M2M_MPLANE+STREAMING → ENUM_FMT OUTPUT gives the codec set. No device → module not used. |
| `Supports` | any | codec known + HEVC pref; not LowLatency / HardwareDecoderNotAllowed; no alpha; 8-bit; long side ≤ 4096 / short ≤ 2176 (VP8 2048/1088); ≥ `media.mtk-v4l2.min-pixels`. |
| `AsyncCreateDecoder` | caller | `MtkV4l2VideoDecoder::Create` → `OpenHardware` on the decoder's TaskQueue: open node, SUBSCRIBE_EVENT, S_FMT OUTPUT (codec), S_FMT CAPTURE M21S/1 plane (layout hint), REQBUFS OUTPUT ×6 DMABUF, ION-allocate bitstream buffers (≥1 MiB, ¾·w·h). Failure → creation rejected → next PDM. |
| `Init` | TaskQueue | resolves (core already open). |
| `Decode` | TaskQueue | skip until key frame after start/flush (max 300 samples, then DECODE_ERR); cookie → `SampleInfo` map; `Queue` copies the AU into a free bitstream dma-buf (grown on demand up to 32 MiB) and QBUFs it with the cookie in `timestamp`; first QBUF → STREAMON OUTPUT; header parse is synchronous → `TryConfigureCapture`: G_FMT (must be M21S/1 plane, sane geometry), G_SELECTION visible rect, MIN_BUFFERS_FOR_CAPTURE+2 CAPTURE ION buffers, QBUF all (reserved=~0), STREAMON CAPTURE. If no bitstream buffer is free, `Queue` polls POLLOUT/POLLIN for the remaining budget (1 s total per sample) and returns early when a picture is ready; pictures are collected, then retried. |
| picture out | TaskQueue | DQBUF CAPTURE → cookie → `SampleInfo`; ERROR-flagged pictures are dropped; otherwise `CreateDirect` (ImageContainer shmem image, `BorrowMappedYCbCrData`, DMA_BUF_SYNC around the NEON de-tile) or `CreateCopy` fallback; buffer re-QBUF'd immediately (failure = error). |
| `Drain` | TaskQueue | `V4L2_DEC_CMD_STOP`, dequeue until LAST (≤1 s per picture, else DECODE_ERR), then reset (STREAMOFF/ON). MediaFormatReader re-seeks to a key frame after a mid-stream drain. |
| `Flush` | TaskQueue | STREAMOFF both, requeue all CAPTURE buffers, STREAMON CAPTURE, wait for key frame. Failure → rejected promise. |
| resolution change | TaskQueue | Normally handled above us: MediaChangeMonitor recreates the decoder on SPS / VPx size changes. In-stream: a LAST picture (or EPIPE) outside a drain → STREAMOFF CAPTURE, free, reconfigure from the new G_FMT. |
| `Shutdown` | TaskQueue | core destroyed (STREAMOFF, REQBUFS 0, munmap, close), TaskQueue shut down. |

Errors are sticky inside the core: after the first failure every call returns `Error`.

## 3. Error → behaviour

| Failure | Result |
|---|---|
| no device / pref off | module not created; software as before |
| open/ION/REQBUFS fails at creation (instances busy, no memory, vpud down) | creation rejected → next PDM (software) |
| UFO layout (property not applied), odd geometry | `Queue` error → DECODE_ERR → MediaFormatReader retries the track with `HardwareDecoderNotAllowed` → software |
| hardware stalls (no buffer for 1 s, drain without picture for 1 s) | DECODE_ERR → software |
| ERROR-flagged pictures | dropped individually (counted, logged every 30) |

## 4. Memory per decoder (measured geometry)

| Stream | CAPTURE buffers | picture buffer | CAPTURE total | bitstream (6×) |
|---|---|---|---|---|
| 720p H.264 | 12 | 1.35 MiB | 16 MiB | 6 MiB |
| 1080p H.264 | 11 | 2.99 MiB | 33 MiB | 9 MiB |
| 1080p VP9 | 23 | 2.99 MiB | 69 MiB | 9 MiB |
| 4K H.264 | 12 | 11.95 MiB | 143 MiB | 36 MiB |
| 4K VP9 | 23 | 11.95 MiB | 275 MiB | 36 MiB |

ION memory is not counted in the RDD's RSS. The hardware runs ≥3 parallel 1080p instances.

## 5. Security boundary

- RDD keeps the **unmodified upstream** seccomp + broker sandbox (`'V'` V4L2 and `'b'` dma-buf ioctls and
  M2M `/dev/video*` were already allowed upstream). ION buffers come from the parent:
  `MtkV4l2DecoderModule::AllocateDmaBufViaParent` (decoder thread → RDD main thread → `PRDD::AllocateMtkIonBuffer`,
  2 s timeout, fail-fast latch per decoder) → `RDDChild::RecvAllocateMtkIonBuffer` → `AllocateDmaBufForRdd`
  (pref/device/size ≤ 64 MiB, 256 buffers / 1 GiB per 10 s, MemAvailable ≥ 1 GiB + request, background queue,
  `UniqueFileHandle` end to end).
- Driver-reported values are bounded before use: buffer index, geometry ≤ 8192, bytesperline ≤ 16384 and
  16-aligned, picture ≤ 64 MiB, 64-bit size arithmetic, `bytesused` ≤ mapped length; destination strides
  checked before de-tiling.
- The parent runs one helper (`/usr/bin/setprop`, root-owned) with constant arguments; no web content can
  influence it.

## 6. Testing

- Driver level: `tools/diag/mtkvdec-test/build.sh` then `mtkvdec_test <clip> [--flush-at N] [--threads N]
  [--realtime FPS] [--dump F]` on the phone (elementary streams in `/tmp/furifox-probe`).
- Browser level: `bench/suites/video/make_clips.sh` (60 s clips) → `hwdec_matrix.sh` (HW vs SW, same build,
  fresh profile, whole-tree CPU, dropped frames) → results in `docs/MEASUREMENTS.md`.
- Visual: `--dump` + `tools/diag/yuvdump2png.py`.
