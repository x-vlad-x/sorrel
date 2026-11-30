# Furifox 161: HW video decode and page CPU (2026-11-29)

Summary of the hardware-decoding measurements of 2026-11-29; the full log is in docs/MEASUREMENTS.md. TSVs in this directory are the summaries produced by the scripts; raw per-run files are not kept in the repository.

Note: whole-tree, RDD and content figures below were affected by a CPU accounting error that was fixed later the same day (see "Correction: CPU accounting" in docs/MEASUREMENTS.md); parent figures are correct.

### Hardware video decoding: MtkV4l2 vs software decoding (2026-11-29, one build, A/B via pref `media.mtk-v4l2.enabled`)
Build `furifox-161` @ media-1 `1b7d79c` + branding-1 (Furifox prefs active); phone: screen on, no mcf, fresh test profile
for every run; `bench/suites/video/hwdec_matrix.sh` (clips from `make_clips.sh`, 60 s, played from a video document served over
http://127.0.0.1; CPU of the whole process tree measured with `idle_cpu.sh` over 16 s starting at the 3rd second; dropped frames from `getVideoPlaybackQuality` over 20 s).
Raw data (not in the repository): `hwdec-matrix-prefs-n3/` (n=3), `hwdec-matrix-fix1/` (n=1, all 9 clips, before the prefs were activated).

| Clip | HW whole tree (n=3) | SW whole tree (n=3) | RDD HW / SW | parent HW / SW | dropped HW / SW (per 20 s) | CPU temp. at end HW / SW |
|---|---|---|---|---|---|---|
| H.264 720p30 | 0.82 (0.805–0.823) | 1.30 (1.291–1.322) | 0.05 / 0.48 | 0.73 / 0.78 | 1–2 / 1–2 | 39 / 40–43 °C |
| H.264 1080p30 | **0.85** (0.839–0.855) | **1.58** (1.572–1.587) | 0.09 / 0.74 | 0.72 / 0.80 | 1–2 / 1–2 | 39 / 40 °C |
| H.264 2160p30 | **1.08** (1.061–1.100) | **2.14** (2.104–2.193) | 0.22 / 1.37 | 0.82 / 0.74 | 1–2 / 1–2 | 42–45 / **55–60 °C** |
| VP9 1080p30 | 0.86 (0.847–0.874) | 1.39 (1.364–1.432) | 0.09 / 0.56 | 0.72 / 0.78 | 1–2 / 1–2 | 42–44 / 42–43 °C |

n=1 (without Furifox prefs): H.264 1080p60 1.39 vs 2.03 (dropped 11 vs 7); portrait 1080×1920 H.264 0.91 vs 1.67; HEVC 1080p 0.86 vs 1.44;
VP8 720p 0.84 vs 1.18; VP9 2160p 1.09 vs 2.01. The same number of frames was presented in every case (≈629 per 20 s at 30 fps).
Conclusion: hardware decoding saves 0.5–1.1 cores and (at 4K) ~15 °C; **what remains is parent ≈0.72 cores at 30 fps regardless of resolution**
(1080p60: 1.2), which points to a fixed cost per composited frame (~16 ms of CPU) — the per-frame compositing cost.

#### Parent threads during hardware-decoded 1080p30 (`tools/diag/thread_cpu.sh 12`, n=1)
Renderer 0.16; mali-utility-wo ×3 0.36; mali-cmar-backe 0.07; Compositor 0.05; WRRenderBackend 0.04; GeckoMain 0.05; WaylandProxy 0.02;
glean 0.03 → ~0.5 cores in the Mali driver plus WebRender rendering for every new video frame. Partial present is available (`EGL_KHR_partial_update`,
WEBRENDER_PARTIAL available, buffer age allowed). Next step at the time: Gecko profiler with native stacks plus offline symbolication.

### Loaded-page CPU: Furifox with and without mcf (2026-11-29, `bench/suites/page/page_cpu_ab.sh`, n=3)
duckduckgo.com opened via Marionette navigation, then 15 s idle, whole-tree CPU over 20 s. Raw data (not in the repository): `page-cpu-ddg/`.

| Variant | cores (3 runs) | load / FCP of run 1 |
|---|---|---|
| Furifox (desktop UI, Furifox prefs) | 0.046 / 0.047 / 0.046 | 1849 / 491 ms |
| Furifox + mcf (unpacked .deb, autoconfig) | 0.012 / 0.010 / 0.013 | 1412 / 342 ms |

Conclusion: the FF151 baseline pathology (≈1.48 cores on the same page) **does not reproduce on Furifox, with or without mcf**. Remaining
suspects: FF151 itself, uBO, and the prefs from mcf `mobile-config-prefs.js` (`layout.frame_rate=0`, `gfx.display.max-frame-rate=120`,
`widget.wayland.vsync.keep-firing-at-idle`), which Furifox deliberately does not set (D15/D16).
