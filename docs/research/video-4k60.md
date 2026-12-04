# 4K60 video on the FLX1s: where the frames go (2026-12-04)

Scope: why 2160p60 video drops frames in Sorrel on the FuriPhone FLX1s (MT6877, Mali-G68,
LPDDR4X) although the MediaTek decoder can decode faster than 60 fps. Everything below was
measured on the phone; the tools are in this repository (`tools/diag/mtkvdec-test`,
`bench/suites/video`).

## 1. The decoder clock

The downstream `mtk-vcodec-dec` driver exposes the private control "Vdec Operating Rate"
(`0x00992010`, 0..4096, write-only). The vendor VCU (`vpud`) sizes the decoder clock from it,
like Android's `MediaCodec` `KEY_OPERATING_RATE`. Without it the decoder runs at the driver
default.

`mtkvdec_test` (decoder core alone, de-tiling included, 600 frames, two runs each):

| clip | default | operating rate 90 |
|---|---|---|
| 2160p60 H.264 30 Mbit/s | 73.7 / 73.9 fps | 79.8 / 82.1 fps |
| 2160p60 VP9 24 Mbit/s | 76.1 / 77.9 fps | 88.2 / 87.8 fps |

The rate also takes effect while decoding (`--rate-at 100 90`: 88.9 fps after the change).
`vdec_sel` goes from 218 MHz to 546 MHz during decoding. "Vdec Realtime Priority"
(`0x00992030`, value 0) changed nothing measurable (81.0 vs 84.1 fps alone, 42.5 vs 42.2 fps
under load).

## 2. The memory bandwidth

DRAM already runs at its top frequency (4266 MHz) during 4K decoding; the decoder is limited by
the memory traffic of everything else. `mtkvdec_test --memload` copies memory on one CPU
thread at a fixed rate while the clip decodes (2160p60 H.264, operating rate 90):

| other copying | decoder |
|---|---|
| none | 81–84 fps |
| 750 MB/s | 72–74 fps |
| 1500 MB/s | 62 fps |
| 3000 MB/s | 54 fps |
| unthrottled (~5.8 GB/s) | 42–46 fps |

750 MB/s is one 2160p frame (12.4 MB of I420) copied 60 times a second. The decoder's own
de-tiling (M21S to I420 in the decoder thread) does not show up in this test (80.7 fps with
`--no-detile`), but every further copy in the browser does.

## 3. In the browser

The browser gets a frame per decoder cycle of ~16.7 ms (H.264 2160p60, local clip): ~8 ms
waiting for the hardware, ~5.4 ms de-tiling, ~2.4 ms between two decode calls. The hardware,
not the decode loop, sets the pace, so a faster or parallel de-tiling would not help.

A page with the same 2160p60 H.264 clip (`bench/suites/video/hwdec_ab.sh`, 20 s, n=2,
`media.suspend-background-video.enabled=false`):

| video element | dropped (of ~1205) | parent process |
|---|---|---|
| full width | 337, 468 | 0.59–0.61 cores |
| 16 px wide | 398, 226 | 0.62 cores |
| off screen (not composited) | 58, 69 | 0.22 cores |

So the cost is the texture upload of every frame, not drawing it. With immediate uploads
(`gfx.webrender.pbo-uploads=false`) the Mali driver copies the frame in `glTexSubImage2D`
(libc `memcpy` in the Renderer thread, ~0.4 cores at 2160p60), and the GPU is busy 31 % for
the 16 px element (21 % at 1080p60, 37 % at full width), which suggests that the driver
also converts the texture layout on the GPU. Shared-memory buffers between the decoder process
and the compositor are recycled (about 50 page faults per second in the decoder process).

YouTube (`-IlbhZT71q4`, 2160p60 VP9 itag 315, test profile): with the operating rate,
~175 of ~460 frames were dropped within 7.5 s, then the player stepped down to 1080p60 by
itself.

## 4. What would remove the copies

Per 2160p frame today: hardware write, CPU de-tiling (read 12.5 MB, write 12.4 MB),
driver copy in the upload (read and write 12.4 MB) and, likely, a GPU layout conversion.
The decoder output cannot be imported into GL directly (no `EGL_EXT_image_dma_buf_import` on
the hybris EGL, no UFO conversion from Linux user space). The remaining path is ADR-0002's
Option B: de-tile straight into a gralloc buffer that the GPU samples through
`EGL_ANDROID_image_native_buffer` (`EGL_HYBRIS_native_buffer2` allocates and serialises such
buffers). That leaves one CPU pass per frame instead of two or three.
