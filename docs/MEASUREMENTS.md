# Sorrel measurements

This is the measurement log for Sorrel on a FuriPhone FLX1s+ (FuriOS/Phosh; MediaTek hardware video
decoder exposed as `MtkV4l2`, Mali GPU driver used through libhybris, 90 Hz panel). All numbers come
from one phone and should be read as indicative for that device, not as general results.

Conventions:

- **cores** is CPU time divided by wall-clock time, summed over all threads of the measured processes:
  1.0 means one CPU core fully busy for the measurement window. "Whole tree" means all browser processes
  (parent, content, RDD, etc.); "parent" is the main browser process.
- Every result states its date, build, conditions (temperature, brightness, network, charge, warm-up
  where known), the number of repeats (n=) and the spread. Where a run has n=1 it is labelled as such
  and should be treated as indicative only.
- Unless stated otherwise, every run uses a fresh throw-away test profile and variants are compared
  on the same build, toggled by a pref or by an unpacked package.
- Scripts live in `bench/suites/` (benchmarks), `tests/` (scenario and site tests) and `tools/diag/`
  (thread, frame and profiler probes). Speedometer 3.1 and JetStream 2.2 are run with
  `bench/suites/page/speedometer.sh`. Raw per-run data is kept in `bench/results/raw/` or outside the
  repository and is not committed; summaries are in `bench/results/`.
- "mcf" refers to the mobile-config-firefox settings and styles shipped by the distribution
  (`mobile-config-prefs.js`). "uBO" is uBlock Origin. Decision IDs (D15, D18, ...) refer to
  `docs/DECISIONS.md`. Package versions such as `0sorrel1` ... `0sorrel8` are successive development
  builds; names such as media-1, gfx-1, furios-1 and branding-1 are patch series in
  `patches/firefox/`.

## Baseline: stock Firefox 151.0.4 on the FLX1s+ (2026-11-28, n=1, indicative)

Summary: `bench/results/baseline-firefox151.md`; raw: `bench/results/baseline-firefox151-*.{json,txt}`.
Conditions: test profile `/tmp/sorrel-baseline` (default mcf prefs, uBO
via policies), Marionette, phone under unrelated background load (loadavg 4–6, swap in use), no
control of temperature or brightness. No repeats.

| Metric | Value | Source |
|---|---|---|
| WebRender | HW, in-process (GPU process blocked FEATURE_FAILURE_WAYLAND) | about-support.json |
| Video decoding | software (HWDEC in codecSupportInfo is a false positive) | about-support.json |
| firstPaint / sessionRestored | 1911 / 2153 ms after process start (2nd launch, startupCache not found) | startupinfo-launch2.json |
| Memory idle (21.6 s) | resident 529 MiB, unique 263 MiB, heap 114 MiB, peak 595 MiB | memory-idle.json |
| Process-tree memory (13 min, video page) | 14 processes, RSS 1865 MiB, USS 592 MiB, 356 threads | procinfo-phone-videopage.json |
| CPU idle, about:blank | ≈ 0.007 cores (30 s) | manual measurement log |
| CPU, loaded page (duckduckgo) | ≈ 1.48 cores in parent (Renderer, mali-cmar-backe, WRRenderBackend) | manual measurement log |
| CPU, 320x176 mp4 video | ≈ 2.2 cores; 250 frames, 1 dropped | video.json + manual measurement log |
| Mean CPU over the run (773 s) | 1.08 cores (parent 1.06) | procinfo-phone-videopage.json |
| Pageload load/FCP | wikipedia.org 1357/1255; en.wikipedia/Firefox 904/473; mozilla.org 876/615; duckduckgo 2026/504 ms | pageload.json |

Open items for a fair comparison with Sorrel: ≥5 repeats, a quiet phone, fixed brightness and charge,
thermal zones, a perf profile of the 1.48-cores case, `idle_cpu.sh` on a cold profile with and without
the mcf frame-rate prefs, hardware-decoding clips at 720p/1080p.

## Sorrel 161: first build, first launch (2026-11-28, n=1, smoke test)

Summary: `bench/results/sorrel161-first-run.md`; raw: `bench/results/raw/sorrel161-first/` (not in git).
Build `FIREFOX_RELEASE_161_BASE`, no patches, no `sorrel.js`, **clean profile without mcf/uBO**
(Note: not the same configuration as the baseline), phone under unrelated load, no repeats.

| Metric | Sorrel 161 | FF151 baseline |
|---|---|---|
| WebRender / GPU process / DMABUF / HW video | HW in-process / no / **failed** / unavailable (Requires DMABUF) | same |
| firstPaint / sessionRestored (2nd launch) | 2023 / 2110 ms | 1911 / 2153 |
| Parent memory idle | resident 506, unique 243, heap 93 MiB | 529 / 263 / 114 |
| Process-tree memory idle | 9 processes, RSS 1159, USS 411 MiB | 14 processes, RSS 1865, USS 592 (with uBO, 13 min) |
| CPU, duckduckgo loaded, no input, 20 s | **0.24 cores** (whole tree); mcf frame prefs applied at runtime make no difference (0.23) | **≈1.48** |
| Pageload load/FCP | wikipedia 1687/1233; en.wiki 2260/881; mozilla 531/451; ddg 1610/374 | 1357/1255; 904/473; 876/615; 2026/504 |
| Video H.264 1080p30 (software, RDD) | ≈1.2 cores whole tree including navigation; parent 0.44 + RDD 0.32 during playback; 0 dropped | 320x176: ≈2.2 |

Main finding: **the 1.48-cores pathology of the baseline does not reproduce** on 161 with a clean
profile, so the cause lies in the FuriOS configuration (uBO / mcf styles / UA override) or in FF151,
not in the hardware. An A/B on a single build is needed.

## Hardware video decoding: MtkV4l2 vs software decoding (2026-11-29, one build, A/B via pref `media.mtk-v4l2.enabled`)

Build `sorrel-161` @ media-1 `1b7d79c` + branding-1 (Sorrel prefs active); phone: screen on, no mcf,
fresh test profile for every run; `bench/suites/video/hwdec_matrix.sh` (clips from
`bench/suites/video/make_clips.sh`, 60 s, played from a video document served over http://127.0.0.1;
CPU of the whole process tree measured with `bench/suites/baseline/idle_cpu.sh` over 16 s starting at
the 3rd second; dropped frames from `getVideoPlaybackQuality` over 20 s).
Raw data (not in the repository): `hwdec-matrix-prefs-n3/` (n=3) and `hwdec-matrix-fix1/` (n=1, all
9 clips, before the prefs were activated). Script summaries: `bench/results/2026-11-29-hwdec/`.

Note: whole-tree, RDD and content figures in this section were affected by the CPU accounting error
described in "Correction: CPU accounting" below; parent figures are correct.

| Clip | HW whole tree (n=3) | SW whole tree (n=3) | RDD HW / SW | parent HW / SW | dropped HW / SW (per 20 s) | CPU temp. at end HW / SW |
|---|---|---|---|---|---|---|
| H.264 720p30 | 0.82 (0.805–0.823) | 1.30 (1.291–1.322) | 0.05 / 0.48 | 0.73 / 0.78 | 1–2 / 1–2 | 39 / 40–43 °C |
| H.264 1080p30 | **0.85** (0.839–0.855) | **1.58** (1.572–1.587) | 0.09 / 0.74 | 0.72 / 0.80 | 1–2 / 1–2 | 39 / 40 °C |
| H.264 2160p30 | **1.08** (1.061–1.100) | **2.14** (2.104–2.193) | 0.22 / 1.37 | 0.82 / 0.74 | 1–2 / 1–2 | 42–45 / **55–60 °C** |
| VP9 1080p30 | 0.86 (0.847–0.874) | 1.39 (1.364–1.432) | 0.09 / 0.56 | 0.72 / 0.78 | 1–2 / 1–2 | 42–44 / 42–43 °C |

n=1 (without Sorrel prefs): H.264 1080p60 1.39 vs 2.03 (dropped 11 vs 7); portrait 1080×1920 H.264
0.91 vs 1.67; HEVC 1080p 0.86 vs 1.44; VP8 720p 0.84 vs 1.18; VP9 2160p 1.09 vs 2.01. The same number
of frames was presented in every case (≈629 per 20 s at 30 fps).

Conclusion: hardware decoding saves 0.5–1.1 cores and (at 4K) ~15 °C; **what remains is parent
≈0.72 cores at 30 fps regardless of resolution** (1080p60: 1.2), which points to a fixed cost per
composited frame (~16 ms of CPU) — the per-frame compositing cost investigated below.

### Parent threads during hardware-decoded 1080p30 (`tools/diag/thread_cpu.sh 12`, n=1)

Renderer 0.16; mali-utility-wo ×3 0.36; mali-cmar-backe 0.07; Compositor 0.05; WRRenderBackend 0.04;
GeckoMain 0.05; WaylandProxy 0.02; glean 0.03 → ~0.5 cores in the Mali driver plus WebRender rendering
for every new video frame. Partial present is available (`EGL_KHR_partial_update`, WEBRENDER_PARTIAL
available, buffer age allowed). Next step at the time: Gecko profiler with native stacks plus offline
symbolication.

## Loaded-page CPU: Sorrel with and without mcf (2026-11-29, `bench/suites/page/page_cpu_ab.sh`, n=3)

duckduckgo.com opened via Marionette navigation, then 15 s idle, whole-tree CPU over 20 s.
Raw data (not in the repository): `page-cpu-ddg/`.

| Variant | cores (3 runs) | load / FCP of run 1 |
|---|---|---|
| Sorrel (desktop UI, Sorrel prefs) | 0.046 / 0.047 / 0.046 | 1849 / 491 ms |
| Sorrel + mcf (unpacked .deb, autoconfig) | 0.012 / 0.010 / 0.013 | 1412 / 342 ms |

Conclusion: the FF151 baseline pathology (≈1.48 cores on the same page) **does not reproduce on
Sorrel, with or without mcf**. Remaining suspects: FF151 itself, uBO, and the prefs from mcf
`mobile-config-prefs.js` (`layout.frame_rate=0`, `gfx.display.max-frame-rate=120`,
`widget.wayland.vsync.keep-firing-at-idle`), which Sorrel deliberately does not set (D15/D16).

## Robustness of hardware video playback in the browser (2026-11-29, `tests/video/run_scenarios.sh`, build 1b7d79c+09203b4)

| Scenario | Result | Details |
|---|---|---|
| seek 1080p H.264 (→30 s, →5 s) | PASS, HW | time after seek 32.99 / 6.98 s, frame count increasing (89→178→237) |
| loop 720p 3 s | PASS, HW | 2 loops in 8 s, no stall |
| ended (drain) 720p 3 s | PASS, HW | 90/90 frames, 0 dropped, ended event fired |
| pause/resume 1080p | PASS, HW | time stays still while paused (2.952→2.952), advances afterwards (4.95) |
| 3 videos in parallel: H.264 + VP9 + HEVC 1080p | PASS, HW ×3 | ~178 frames each in 6 s |
| MSE 720p → 1080p (resolution change) | PASS, HW ×2 (decoder re-created) | widths 1280 and 1920, 600 frames, 1 dropped |
| Fallback: UFO forced on (`EXPECT_FALLBACK=1`) | PASS | decoder rejects M2CS → DECODE_ERR → software; seek/pause on the page work |

## Per-frame compositing cost (2026-11-29, `page_cpu_ab.sh` with pref variants, n=2, 15 s)

Page: a single 50×50 div with a CSS `transform: rotate` animation (OMTA, 60 Hz), no video.
Raw data is not in the repository.

| Variant | cores, whole tree (2 runs) |
|---|---|
| baseline | 0.675 / 0.712 |
| `gfx.webrender.max-partial-present-rects=0` (partial present off) | 0.715 / 0.720 |
| `datareporting.healthreport.uploadEnabled=false` (Glean) | 0.696 / 0.697 |
| `layout.frame_rate=30` (diagnostic; OMTA does not depend on it) | 0.685 / 0.698 |
| for comparison: about:blank | 0.05 |

Threads (`tools/diag/thread_cpu.sh`, animation): Renderer 0.23, WRRenderBackend 0.17, mali-cmar-backe
0.16, glean 0.07, GeckoMain 0.06, Compositor 0.04, WaylandProxy 0.04. Conclusion: ~11–13 ms of CPU per
composited frame regardless of the area that changes — the per-frame compositing cost.

Gecko profiler markers (animation, `tools/diag/profile_threads.js`, ~524 frames): Renderer "Composite"
1.07 ms/frame (Awake 1.1 ms), WRRenderBackend BuildFrame 0.26 ms, Compositor CompositeToTarget 0.03 ms,
content RefreshDriverTick 0.21 ms (ticks on every vsync even for an OMTA animation). Total Gecko work
≈2 ms/frame against ≈11 ms of CPU per frame for the whole parent, so the main cost is inside the GL/EGL
calls of the hybris Mali driver (mali-cmar-backend, native Renderer frames, swap) plus a Glean
TimingDistribution sample on every frame (~0.07 cores). Stacks require a build with frame pointers
(`build/mozconfigs/sorrel-aarch64-fp.mozconfig`, objdir `obj-aarch64-sorrel-fp`).

Native stacks (frame-pointer build, `tools/diag/profile_dump.js` + `tools/diag/profile_native_summary.py`,
animation): Renderer spends 44 % of its CPU weight in a libc wait primitive (nearest symbol
`sem_trywait`; 17 % directly under `RenderThread::UpdateAndRender`, the rest waiting for events),
`render` 16 %, `composite_frame` 4 %; WRRenderBackend: build_frame 41 % (primitive visibility/culling),
the rest waiting on channels (futex). Unwinding through libc stops (libc has no frame pointers).
A/B `gfx.webrender.wait-gpu-finished.disabled=true`: 0.693/0.714 vs 0.700/0.695 — no effect.
Conclusion: the expensive part is inside EGL/GL of the hybris Mali driver (mali-cmar-backend, waits in
the driver), not in WebRender logic.

## Correction: CPU accounting (2026-11-29)

`idle_cpu.sh` and `procinfo_phone.sh` (in `bench/suites/baseline/`) read fields `$14+$15` from
`/proc/PID/stat`, but process names containing spaces ("Isolated Web Co", "RDD Process",
"Web Content") shifted the fields: content was counted as ≈0 and RDD without system time. **The parent
(process name "sorrel") was counted correctly**, so the conclusions about the parent and the per-frame
compositing cost stand; total/RDD/content figures in tables before this date are too low (RDD with
hardware decoding is underestimated by the system time of ioctl calls). Fixed; the measurements below
use the corrected accounting.

## Frame rate (`tools/diag/frame_probe.sh`, Gecko markers, corrected counting)

Panel 90 Hz. OMTA animation, 50 px: 89 composites/s, Composite 2.0 ms wall. Hardware video 1080p30:
exactly 30 composites/s (no extra ones), Composite 10.2 ms wall (including texture upload 2.5 ms).

## PBO vs immediate texture uploads (D18; installed package 0sorrel1 + pref, `hwdec_matrix.sh` with AB_VARIANTS, n=2, 20 s)

| Clip | PBO total / parent | Immediate total / parent | frames, dropped |
|---|---|---|---|
| H.264 720p30 | 0.81 / 0.72 | 0.47 / 0.38 | identical (629, 2) |
| H.264 1080p30 | 0.85 / 0.73 | 0.55 / 0.42 | identical (630, 1–2) |
| H.264 1080p60 | 1.37 / 1.18 | 0.84 / 0.64 | identical (1257, 3–4) |
| H.264 2160p30 | 1.07 / 0.81 | 0.80 / 0.54 | identical (630, 1) |
| VP9 2160p30 | 1.09 / 0.82 | 0.81 / 0.55 | identical |

(RDD in these rows still uses the old accounting, without system time; parent is correct.)
Scrolling feed (`bench/suites/page/scroll_ab.sh`, n=3, corrected accounting): PBO 1.22 (parent 0.965)
→ immediate 1.16 (parent 0.887), mean frame 11.4 ms (~88 fps) in both, long frames within noise.
Raw data (not in the repository): `pbo-matrix/`, `scroll-pbo-ab2/`.

## Glean: batching per-frame metrics (D19, gfx-1; base 0sorrel2 vs 0sorrel3~glean, both with mcf, n=3)

| Workload | base total / parent | batched total / parent |
|---|---|---|
| Compositing-cost animation, 90 fps | 0.665 / 0.611 | 0.616 / 0.563 |
| Scrolling feed | 1.155 / 0.888 | 1.113 / 0.844 (same smoothness) |

`datareporting.healthreport.uploadEnabled=false` on 0sorrel2 has no effect (0.660 vs 0.671).
Raw data (not in the repository): `glean-*`.

## perf: where the CPU time goes (summary)

Video 1080p30 after D18: parent 20 % of system cycles, phoc 15 %, composer@2.3 (HWC) 13 % — **the OS
display stack costs more than the browser**. What remains in the parent: one copy of the frame in the
driver (glTexSubImage, ≈0.05 cores), eglSwapBuffers, Wayland dispatch on the main thread, Compositor
IPC. Scrolling: Renderer 26 % of the parent, WRRenderBackend 17 % (build_frame: culling/visibility),
Glean 10 % (before D19).

## Hardware vs software decoding, re-measured with corrected accounting (2026-11-29, installed 0sorrel2 = D18, mcf, n=2, 20 s)

`BIN=/usr/lib/sorrel/sorrel hwdec_matrix.sh 2 20`. Raw data (not in the repository): `hwsw-matrix-v2/`.

| Clip | HW total (parent/rdd/content) | SW total (parent/rdd/content) | frames, dropped HW/SW |
|---|---|---|---|
| H.264 1080p30 | 0.86 (0.41/0.16/0.24) | 1.53 (0.46/0.77/0.25) | 630, 1 / 1–2 |
| H.264 1080p60 | 1.31 (0.65/0.27/0.35) | 1.98 (0.66/0.97/0.31) | 1260, 3–5 / 3–5 |
| H.264 2160p30 | 1.20 (0.53/0.34/0.29) | 2.14 (0.51/1.35/0.24) | 630, 1–2; temp. 39 vs 54 °C |
| VP9 1080p30 | 0.85 (0.41/0.15/0.24) | 1.34 (0.45/0.59/0.24) | 630, 2 |
| HEVC 1080p30 | 0.87 (0.42/0.16/0.24) | 1.56 (0.45/0.81/0.25) | 630, 1 |

RDD with hardware decoding is now correctly 0.16 (previously 0.09 — the system time of ioctl calls was
lost). Content ≈0.24 cores per video document: cross-thread wake-ups of the media pipeline (MDSM,
MediaSupervisor, RemVidChild, IPC I/O, ImageBridgeChild: 12–13 % each, ~40 % kernel/futex).

## media.video-queue: mcf (3 / 1) vs Firefox Linux defaults (10 / 9999) — hypothesis rejected (n=2, 0sorrel2)

1080p30 total 0.85/0.86 vs 0.89/0.89 (parent 0.41 vs 0.45); 1080p60 1.30 vs 1.30, dropped 5–7 vs
10–14; 2160p30 1.21 vs 1.25. The mcf values are kept. Raw data (not in the repository): `vqueue-ab/`.

## media-2: H264::GetFrameType parses only the slice prefix (n=3, 2160p30 H.264, HW)

content 0.287 → 0.255 cores (base = gfx-1 without media-2, unpacked .deb packages; blocks run
sequentially, not interleaved — parent is noisy, so the conclusion is based on content). Video
scenarios 6/6 PASS.

## Video summary after the 2026-11-29 optimisations (1080p30 H.264 HW, whole tree)

0sorrel1: parent 0.73 (PBO) → 0sorrel3: parent ≈0.40; whole tree ≈1.1 → ≈0.83 (an exact
recalculation of the old total is impossible because of the accounting bug; parent is comparable).
1080p60: parent 1.18 → 0.64.

## LTO + armv8.2 (D22; same source tree, rustc 1.97; unpacked .deb packages with mcf; n=3, variants interleaved)

| Workload | base | LTO+armv8.2 |
|---|---|---|
| Speedometer 3.1 (cool-down < 40 °C) | 5.51 / 5.44 / 5.52 | 5.75 / 5.94 / 5.84 (+6.4 %) |
| Scrolling feed, whole tree | 1.109 / 1.122 / 1.111 | 1.087 / 1.089 / 1.079 (−2.6 %) |
| Compositing-cost animation | 0.621 / 0.611 / 0.607 | 0.600 / 0.611 / 0.612 (=) |
| HW video 1080p30 | 0.820 / 0.825 / 0.830 | 0.812 / 0.799 / 0.822 (−1.7 %) |

For comparison: the system Firefox 151 (same phone, test profile) scores Speedometer 3.1 =
4.65 / 4.71 / 4.65. Raw data (not in the repository): `lto-ab/`, `speedometer-base-vs-ff151/`.

## Screen off (furios-1, D21; `tests/video/screen_off.sh`, 1080p30 HW, screen off for 30 s)

| | whole tree | RDD | content | parent |
|---|---|---|---|---|
| pref on | 0.294 | 0.016 | 0.191 | 0.047 |
| pref off | 0.297 | 0.042 | 0.173 | 0.047 |

To be fair, the effect of the patch on the phone is small: RDD video decoding is suspended (after
10 s) and the document becomes hidden; the parent drops even without the patch (phoc stops sending
frame callbacks), and a page with timers (2 ms of JS every 16 ms) uses ≈0.01 cores with the screen off
in both cases (the process is not frozen by the OS; why the timers stop was not determined). What
remains in the "audio in background" case: content ≈0.19 cores (media thread wake-ups,
`AudioStream::GetPosition` 12.5 % of MDSM via cubeb/pulse) + pulseaudio (`audio-manager-s` in FuriOS).

## PGO (D23; 0sorrel4 = LTO+armv8.2 vs 0sorrel5 = +PGO; base with the same D25 prefs; variants interleaved)

| Workload | base | PGO | Δ |
|---|---|---|---|
| Speedometer 3.1 (in the training corpus), n=3 | 5.77 / 5.91 / 5.92 | 8.14 / 8.17 / 8.19 | +39 % |
| **JetStream 2.2 (NOT in the corpus)**, n=2 | 100.7 / 101.3 | 107.2 / 108.6 | +6.9 % |
| Scrolling feed, whole tree, cores | 1.080 / 1.081 / 1.073 | 0.968 / 0.974 / 0.963 | −10.2 % |
| HW video 1080p30, whole tree | 0.802 / 0.808 / 0.794 | 0.748 / 0.741 / 0.743 | −7.1 % |
| Compositing-cost CSS animation, 90 fps | 0.579 / 0.596 / 0.592 | 0.532 / 0.548 / 0.527 | −9.0 % |
| Video with the screen off (`screen_off.sh`) | 0.294 (0sorrel4) | 0.235 | −20 % |

JetStream is mostly JIT code (which PGO does not affect), Speedometer is DOM/style/layout (C++), hence
the difference; scrolling/video/animation were trained on the same pages, but these are general engine
paths. System Firefox 151: Speedometer 4.65–4.71 → Sorrel 0sorrel5 is 1.75× faster.
Raw data (not in the repository): `sp3-pgo/`, `js22-pgo/`, `pgo-cpu/`.

## Real sites (`tests/sites/site_video.sh`, 0sorrel4, test profile without an account)

| Site | Codec/size | HW | frames/s | dropped per 20 s |
|---|---|---|---|---|
| YouTube (m.youtube.com, BBB) | VP9 640x360 | yes (MtkV4l2) | 33 | 0 |
| TikTok (/explore) | H.264 576x1024 | yes | 31–33 | 0–15 (feed start-up) |

## Mobile shell (D26) vs mcf (2026-11-30, one build: 0sorrel5 source tree + `mobile-ui/`, n=3, interleaved)

Variants: `shell` (default) and `mcf` (`mobile-ui.legacy-mcf=true`), fresh test profile for every run.

| Scenario | shell | mcf | Conclusion |
|---|---|---|---|
| Scrolling feed 20 s (`scroll_ab.sh 3 20`): whole tree, cores | 0.975 (0.979/0.978/0.967) | 0.979 (0.975/0.984/0.979) | equal (noise) |
| — parent / content | 0.754 / 0.218 | 0.757 / 0.220 | equal |
| — fps / mean frame / frames >1.5× | 88.1 / 11.35 ms / 18 | 88.1 / 11.36 ms / 15.7 | equal |
| Static page, idle 20 s (`page_cpu_ab.sh example.org 3 20`) | 0.0093 | 0.0100 | equal |

Raw data (not in the repository): `scroll-shell-vs-mcf/`, `idle-shell-vs-mcf/`.

## Mobile shell and Speedometer (2026-12-04, package 161.0-1, n=2, interleaved)

Installed package, `speedometer.sh 2 -- shell=/usr/lib/sorrel/sorrel
'mcf=/usr/lib/sorrel/sorrel?mobile-ui.legacy-mcf=true'`, fresh test profile for every run, each run
started below 40 °C, phone under unrelated background load (loadavg about 5).

| Variant | Speedometer 3.1 |
|---|---|
| shell (default) | 7.21 / 7.28 |
| mcf (`mobile-ui.legacy-mcf=true`) | 8.12 / 8.02 |
| same build unpacked, without the package's shell files | 8.09 / 8.09 |
| previous 161.0-1 build, unpacked | 8.09 / 7.98 |

On these runs the shell looked about 11 % slower, while scrolling and an idle page show no
difference (previous section). The release build itself matches the previous one. The breakdown below
shows that the shell's own code is not the cause.

### Where the difference comes from (2026-12-04, package 161.0-1, n=3, interleaved)

A pref bisection (n=1) pointed at two conditions that the shell sets up and mcf does not; neither is
code that runs per page load:

* **Extensions of the OS packages.** The shell turns on system-scope extensions, as the system
  firefox does (D28). The test phone has `webext-ublock-origin-firefox` installed, so uBlock Origin
  1.67.0 was active in every fresh shell profile and inactive under mcf (checked with
  `AddonManager` over Marionette). mcf with `extensions.autoDisableScopes=3` also scored 7.60 instead
  of 7.99 (n=1).
* **Speedometer's own `<meta name="viewport" content="width=850">`.** The shell turns on
  `dom.meta-viewport.enabled`, as a phone browser has to, so the 850 px wide harness is laid out at
  that width and zoomed out to fit the 413 px wide screen; under mcf the tag is ignored and the page
  is laid out at 413 px. mcf without meta-viewport but with `layout.css.devPixelsPerPx=0.847`, which
  gives the same 850 px wide layout, scored 7.57 against 7.99 (n=1): the cost comes from the wider
  layout the page asks for, not from the viewport handling.

`tools/diag/lib_launch.sh` now keeps OS-installed extensions off in its throw-away test profiles
(`SYSTEM_EXTENSIONS=1` keeps them), so results no longer depend on what is installed on the phone.
With that default, `speedometer.sh 3 -- shell=/usr/lib/sorrel/sorrel
'mcf=/usr/lib/sorrel/sorrel?mobile-ui.legacy-mcf=true'` plus matched variants, each run started
below 40 °C:

| Variant | Speedometer 3.1 |
|---|---|
| shell, `dom.meta-viewport.enabled=false` | 8.01 (7.94 / 8.07 / 8.03) |
| mcf | 8.05 (8.05 / 8.10 / 8.00) |
| shell | 7.56 (7.53 / 7.59 / 7.57) |
| mcf, `dom.meta-viewport.enabled=true` | 7.55 (7.57 / 7.51 / 7.57) |
| shell with the OS-installed uBlock Origin (`extensions.autoDisableScopes=3`), as installed | 7.10 (7.17 / 7.18 / 6.96) |

Under equal conditions the shell and mcf score the same (8.01 vs 8.05, 7.56 vs 7.55; the spread
between runs is about ±0.05). The shell's actors, observers and style sheets have no measurable cost
on Speedometer 3.1. Honouring the page's viewport costs about 6 %, and uBlock Origin about 6 % more;
both apply to any browser with that setup, mcf included. Nothing in `mobile-ui/` was changed.
Raw data (not in the repository): `speedometer-shellbisect1-*`, `speedometer-shellbisect2-*`,
`speedometer-shell-decomp-1236/`.

## Multilingual build (D27) (2026-11-30, unpacked 0sorrel7, en-US omni.ja vs 40 locales, n=3, interleaved)

`tests/l10n/startup_ab.sh 3 sorrel-test/deb-l10n-enus/usr/lib/sorrel sorrel-test/deb-l10n/usr/lib/sorrel`
(warm start on an already created profile; with LANG=ru_RU the en-US variant runs in en-US and the
multilingual one in Russian).

| Metric (ms from process start) | en-US | 40 locales (ru) | Result |
|---|---|---|---|
| firstPaint | 2293 / 2276 / 2331 (2300) | 2138 / 2420 / 2360 (2306) | within noise |
| sessionRestored | 2458 / 2436 / 2491 (2462) | 2299 / 2579 / 2521 (2466) | within noise |
| Marionette ready, s | 1.38 / 1.38 / 1.47 | 1.27 / 1.49 / 1.49 | within noise |

Size: tarball 78.9 → 85.6 MB, .deb 81.3 → 89.0 MB, installed 302 → 362 MiB (all 102 locales: +148 MB
installed). Raw data (not in the repository): `l10n-startup/`.

## video-queue in a real feed (TikTok web app, 2026-11-30, 0sorrel8)

Method: an out-of-tree harness (not in this repository) driving a TikTok web app feed on the phone
(infinite feed), 20 real swipes (uinput) every 3 s, with a temporary probe in the page
(`getVideoPlaybackQuality` of the current clip every 250 ms → stdout); variants set in the profile's
`user.js`, interleaved. All clips were hardware-decoded (MtkV4l2, H.264 and HEVC; MediaFormatReader log).

| send-to-compositor / hw-accel-size (`media.video-queue.*`) | frames lost (runs) |
|---|---|
| A 1 / 3 (previous) | 5.9 %, 4.6 %, 5.3 % |
| B 9999 / 3 | 1.7 %, 1.3 % |
| C 9999 / 8 (adopted) | 1.4 %, 0.4 % |
| E 3 / 8 | 5.2 %, 8.4 % |

Local clips (`bench/suites/video/hwdec_ab.sh`, n=3, whole tree, cores; dropped out of ~480/~956 frames):
1080×1920p30 H.264 A 1.18/0.80/1.32 (1/2/1) vs C 0.84/0.84/0.81 (3/0/3); HEVC 1080p30 A –/0.80/0.94 vs
C 0.92/1.08/0.88 (drops 0–2); 1080p60 H.264 A 1.22/1.52/1.58 (5/3/6), C 1.41/1.32/1.27 (15/13/8),
B 1.24/1.36/1.36 (12/15/11), E 1.20/1.22/1.21 (11/9/10). CPU is within noise; synthetic 60 fps on an
empty page loses ~1 % instead of ~0.5 % — that is the cost, while the real feed improves 4–10 times.
Raw data (not in the repository): `vq2-*`, `vq3-1080p60`, plus the harness output.

## media-3: decoder operating rate (2026-12-04, D31)

Decoder alone (`tools/diag/mtkvdec-test`, 600 frames, two runs): 2160p60 H.264 30 Mbit/s 73.7/73.9 →
79.8/82.1 fps, 2160p60 VP9 24 Mbit/s 76.1/77.9 → 88.2/87.8 fps with an operating rate of 90.

Browser (`bench/suites/video/hwdec_ab.sh`, 20 s, n=3, variants interleaved): the installed 161.0-1
package tree against the same tree with the new `libxul.so` (phone shell in both), dropped frames and
cores of the whole tree:

| clip | 161.0-1 | with media-3 |
|---|---|---|
| VP9 2160p60 24 Mbit/s (~1270 frames) | 308, 382, 270 (1.64/1.52/1.61) | 33, 50, 166 (1.89/1.41/1.44) |
| H.264 2160p60 30 Mbit/s (~1270) | 876, 804, 792 (1.44/1.35/1.12) | 511, 492, 430 (1.83/1.60/1.51) |
| VP9 2160p30 (~635) | 2, 2, 1 (1.54/1.62/1.41) | 1, 1, 1 (1.40/1.15/1.43) |
| H.264 1080p30 (~635) | 2, 1, 3 (0.78/1.04/0.90) | 2, 0, 1 (0.78/1.06/0.99) |

At 4K60 more CPU goes with more frames shown. `tests/video/run_scenarios.sh` 6/6, smoke 17/17.

Why 4K60 still drops frames — memory bandwidth, the texture upload of every frame; the decoder under
a fixed copying load (`mtkvdec_test --memload`): 0/750/1500/3000 MB/s → 81/72/62/54 fps. Details and
the page experiments (video off screen: 58–69 dropped instead of 337–468):
[research/video-4k60.md](research/video-4k60.md). Raw data (not in the repository): `video-4k60-20261204/`.
