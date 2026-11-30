# Furifox 161 — first run on the FLX1s+ (2026-11-28, n=1, smoke-level numbers)

Build: `FIREFOX_RELEASE_161_BASE` (60c1431d4d86), BuildID 20261128202748, cross-built on the x86_64
workstation (`build/mozconfigs/furifox-aarch64.mozconfig`: release, optimize, no LTO/PGO, no patches,
unofficial branding, `--with-app-name=furifox`). Package
`furifox-161.0.en-US.linux-aarch64.tar.xz` (78 MB) unpacked to `~/furifox-test/furifox/` on the phone.
Reports its version as **161.0b6** (`browser/config/version_display.txt` of the RELEASE_BASE tag) — cosmetic,
fix with the branding/00-build patch.

Raw data: `bench/results/raw/furifox161-first/` (gitignored). Scripts: `bench/suites/baseline/`
(`launch_test_profile.sh` updated for 161: `marionette.port` pref + `MOZ_REMOTE_ALLOW_SYSTEM_ACCESS=1`).

## 1. Conditions (same caveats as the FF151 baseline)

- Throwaway profile `/tmp/furifox-test/profile`, **no mcf prefs, no policies, no uBlock Origin, no
  `config/prefs/furifox.js` yet** — i.e. stock Firefox 161 defaults. The FF151 baseline ran *with* the
  FuriOS mcf prefs and uBO, so the two are not the same configuration; differences below are
  "Furifox build vs. the browser the user has today", not "161 vs 151".
- Phone under its usual foreign load (loadavg 4.3–6.0, zram in use), no temperature / brightness /
  charge control, Wayland session via `phoc` env, `LD_PRELOAD=libglesshadercache.so`.
- One launch, one measurement each. No repeats → no spread. Treat every number as ±30 %.

## 2. about:support (`furifox161-about-support.json`)

| Item | Value |
|---|---|
| windowProtocol / desktopEnvironment | wayland / phosh:gnome |
| Compositing | WebRender, HW, in-process (`isGPU2Active=false`), adapter `Mali-G68 MC4` |
| targetFrameRate | 60 (panel is 90 Hz — same as FF151) |
| Fission / remote | true / true |
| WEBRENDER_COMPOSITOR | blocklisted by gfxInfo |
| DMABUF | **failed — "Failed to configure"** (no `/dev/dri/renderD*`, as predicted in `docs/architecture/firefox-dmabuf-v4l2-code-analysis.md`) |
| HARDWARE_VIDEO_DECODING | unavailable — "Requires DMABUF" |
| HARDWARE_VIDEO_DECODING_VULKAN | force disabled by gfxInfo |
| WEBGL / WEBGPU / ACCELERATED_CANVAS2D | available |
| failures | `vaapitest: VA-API test failed: failed to open renderDeviceFD` (expected, no VA-API) |
| codecSupportInfo | H264/VP9/VP8 "SWDEC HWDEC" (HWDEC still the false positive from `v4l2test`), AV1/HEVC SWDEC |

Conclusion: the gate chain behaves exactly as the code analysis said; the V4L2 path needs our patch set
(`patches/firefox/20-media`), not prefs.

## 3. Startup (`furifox161-startupinfo-warm1.json`, second launch of the profile, startup cache present)

| Phase | Furifox 161 (ms after process) | FF151 baseline |
|---|---|---|
| main | 57 | 85 |
| selectProfile | 143 | 183 |
| sessionRestoreInit | 907 | 771 |
| createTopLevelWindow | 948 | 872 |
| **firstPaint** | **2023** | **1911** |
| **sessionRestored** | **2110** | **2153** |

Time-to-Marionette-port printed by the launcher: 0.96–1.16 s (FF151: not recorded). Startup is within noise
of the baseline; nothing was done for startup yet (and the baseline paid the mcf `invalidateCachesOnRestart`
cost, which this build does not).

## 4. Memory

| Scenario | Furifox 161 | FF151 baseline |
|---|---|---|
| Parent idle on about:support, `memory` snapshot | resident 506 MiB, unique 243 MiB, heap 93 MiB, peak 551 MiB | resident 529, unique 263, heap 114 |
| Tree, idle after start (`procinfo_phone.sh`) | 9 processes, RSS 1159 MiB, **USS 411 MiB**, 244 threads | 14 processes, RSS 1865, USS 592 (after 13 min + video page, with uBO) |

Parent USS 284 MiB (FF151: 282). Not comparable beyond "same ballpark": fewer processes mostly because no
uBO and a fresher session.

## 5. CPU (`procinfo_phone.sh` deltas over the whole tree)

| Scenario | Furifox 161 | FF151 baseline |
|---|---|---|
| duckduckgo.com loaded, no input, 20 s | **0.24–0.25 cores** | **≈1.48 cores** (parent) |
| same + mcf prefs set at runtime (`layout.frame_rate=0`, `gfx.display.max-frame-rate=120`, `layers.offmainthreadcomposition.frame-rate=120`, `widget.wayland.vsync.keep-firing-at-idle=true`) | 0.23 | — |
| same + only `keep-firing-at-idle=true` | 0.23 | 1.48 (no change from the prefs either) |

The 1.48-core pathology of the baseline does **not** reproduce on this build with a clean profile, and the
mcf frame-rate prefs do not bring it back when applied at runtime. Candidates for the baseline's extra
~1.2 cores: uBlock Origin, the mcf userChrome/userContent sheets (`StyleSheetManager`), the mcf
`general.useragent.override` → different (mobile) DDG page, FF151 vs 161 WebRender changes. Needs an A/B
on the same build (see TODO). Busiest parent threads over the session: main (717 ticks), `Renderer`
(361), `WRRenderBackend#0` (337), `glean.dispatcher` (176), `Compositor` (150), `mali-cmar-backend` (118).

## 6. Page load (`furifox161-pageload.json`, Navigation Timing, one cold navigation each, same order as baseline, no uBO)

| URL | load (ms) 161 / 151 | FCP (ms) 161 / 151 | TTFB 161 |
|---|---|---|---|
| https://www.wikipedia.org/ | 1687 / 1357 | 1233 / 1255 | 639 (slow first connection) |
| https://en.wikipedia.org/wiki/Firefox | 2260 / 904 | 881 / 473 | 163 |
| https://www.mozilla.org/en-US/ | 531 / 876 | 451 / 615 | 177 |
| https://duckduckgo.com/ | 1610 / 2026 | 374 / 504 | 214 |

Mixed and within single-run noise; en.wikipedia's `load` is inflated by late subresources that uBO blocked in
the baseline (transfer 223 KiB vs 203 KiB). Not a regression signal yet.

## 7. Video (software decode in the RDD process; HW path not wired yet)

Clips served from `127.0.0.1:8077` on the phone (`/tmp/furifox-probe/*.mp4|webm`), played in a media
document via `marionette_snapshot.py video`. `droppedVideoFrames = 0` in every run.

| Clip | Frames (window) | Tree CPU, window incl. navigate | Per-process (window inside playback) |
|---|---|---|---|
| H.264 1280x720, 2 s | 60 | 0.45 cores / 13 s (mostly idle tail) | — |
| H.264 1920x1080 30 fps, 10 s | 274 | **1.23 cores / 13.4 s** | parent 0.44 + RDD 0.32 = 0.76 cores / 10.2 s |
| VP9 1920x1080 30 fps, 6 s | 180 | 0.62 cores / 14.4 s | 0.23 cores / 7.3 s (inconsistent with the first pass — window probably outlived playback; **discard**) |

Indicative only: the window/clip alignment is sloppy and `ChromeUtils.requestProcInfo()` still throws
`NS_ERROR_FAILURE [nsIURI.userPass]` on 161, so the in-browser per-process CPU is unusable.
MOZ_LOG `PlatformDecoderModule:3` produced empty files on 161 — module name or level to be revisited.

## 8. TODO before any Furifox-vs-baseline claim

1. Video protocol: page with `<video loop autoplay muted>` of a 60 s 1080p clip, 30 s `idle_cpu.sh` window,
   per-process deltas from `procinfo_phone.sh`, 3 repeats; same for 720p and 4K; thermal zone before/after.
2. A/B on the *same* 161 build for the 1.48-core case: clean profile vs. +uBO vs. +mcf sheets vs. +UA override.
3. Startup: cold (drop caches) × 5, with and without `config/prefs/furifox.js`.
4. Fix the `requestProcInfo` failure or keep `procinfo_phone.sh` as the only source and say so.
5. Pageload: 5 repeats, uBO state matched to the baseline.
