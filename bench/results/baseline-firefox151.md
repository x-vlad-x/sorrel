# Baseline: stock Firefox 151.0.4 on FuriPhone FLX1s+

Measurement date: 2026-11-28. Single session, n=1 per metric, no repeats, no thermal control.
All numbers are **indicative only** (see "Setup & conditions"). Raw files referenced below live
next to this file in `bench/results/`; scripts in `bench/suites/baseline/`.

## 1. Setup & conditions

| Item | Value |
|---|---|
| Device | FuriPhone FLX1s+, MediaTek MT6877 (2x Cortex-A78 + 6x Cortex-A55), GPU ARM Mali-G68 MC4 |
| RAM | 7.5 GiB (`memorySizeBytes` 8041959424); swap in use during the session |
| Display | 720x1600 @ 90 Hz, phoc scale 1.742 (`Display0: 720x1600@90Hz scales:1.743341`), `devicePixelRatio` 1.7647 in content |
| OS | FuriOS 14 (Debian forky), kernel `4.19.325-furiphone-radon`, Phosh/phoc Wayland (`desktopEnvironment` phosh:gnome) |
| Browser | Firefox 151.0.4 Debian build, buildID 20260608154138, binary `/usr/lib/firefox/firefox`; NSS 3.129, NSPR 4.40 |
| Prefs source | `mobile-config-firefox-furios` 5.4.0 via autoconfig (`general.config.filename = mobile-config-autoconfig.js`, `obscure_value 0`, `sandbox_enabled false`); policies.json active (`policiesStatus 1`), uBlock Origin 1.77.4 force-installed (`app-profile`) |
| UA | `Mozilla/5.0 (Android 15; Mobile; rv:151.0) Gecko/151.0 Firefox/151.0` (mcf override) |
| Profile | throwaway `/tmp/furifox-baseline/profile`; `userJS.exists = false` |
| Launch | `launch_test_profile.sh` inside the live phoc session: `--new-instance --no-remote --profile ... --marionette --marionette-port 2828 --remote-allow-system-access about:blank`; env `MOZ_ENABLE_WAYLAND=1 EGL_PLATFORM=wayland GDK_GL=gles __EGL_VENDOR_LIBRARY_FILENAMES=.../10_libhybris.json LD_PRELOAD=libglesshadercache.so MOZ_LOG=PlatformDecoderModule:3 MOZ_CRASHREPORTER_DISABLE=1` |
| Instrumentation | `marionette_snapshot.py` from the workstation over an ssh-forwarded Marionette port; `/proc` sampling on the phone via `idle_cpu.sh` / `procinfo_phone.sh` (`ChromeUtils.requestProcInfo()` throws `NS_ERROR_FAILURE [nsIURI.userPass]` on this build) |
| Phone load | NOT quiet: other workloads running, load average ~4-6, swap in use. No cpufreq/thermal readout saved. Marionette itself adds some overhead. |
| Sandbox | seccomp-BPF + TSync, user namespaces available; content sandbox level 6 (effective 6) |

The session referred to below as "launch2" is the one whose startup, memory and process-tree
numbers were saved; all Marionette snapshots come from the same running instance.

## 2. Graphics state (about:support `graphics.featureLog`, `failures`, `media`)

| Feature | Status | Detail / failureId |
|---|---|---|
| Adapter | - | ARM Mali-G68 MC4 (adapterRAM 0, no driver string); WebGL1/2 renderer `ARM -- Mali-G68 MC4`, `OpenGL ES 3.2 v1.r32p1-01eac0...` |
| EGL | - | `EGL_VENDOR: Android`, `EGL 1.5 Android META-EGL` via libhybris (`EGL_HYBRIS_native_buffer2`, `EGL_WL_bind_wayland_display`); WebGL in-process (`outOfProcess: false`) |
| Window | - | `windowProtocol` wayland, layer manager WebRender (remote), 1 accelerated window of 1 |
| HW_COMPOSITING / OPENGL_COMPOSITING | available | default |
| WEBRENDER | **force_enabled** | "Force enabled by pref" (`gfx.webrender.all = true`) |
| WEBRENDER_COMPOSITOR (native compositor) | **unavailable** | force_enabled by pref, then env blocklisted `FEATURE_FAILURE_WEBRENDER_COMPOSITOR_DISABLED`, then runtime `FEATURE_FAILURE_NO_DMABUF` "Hardware Webrender requires DMAbuf support" |
| WEBRENDER_PARTIAL | available | partial present on |
| WEBRENDER_SHADER_CACHE / OPTIMIZED_SHADERS | available | |
| WEBRENDER_SCISSORED_CACHE_CLEARS | force_enabled | by pref |
| WEBRENDER_ANGLE / DCOMP | unavailable | not Windows (`FEATURE_FAILURE_OS_NOT_SUPPORTED`, `..._NO_GPU_PROCESS`, `..._DCOMP_NOT_ANGLE`) |
| GPU_PROCESS | **blocked** | runtime `FEATURE_FAILURE_WAYLAND` "Wayland does not work in the GPU process" -> compositing/WebRender run in the parent process |
| DMABUF | **failed** | runtime `FEATURE_FAILURE_NO_DRM_DEVICE` "Failed to configure" (no DRM render node usable from the libhybris EGL) |
| DMABUF_SURFACE_EXPORT / DMABUF_WEBGL | available (nominal) | feature gates say available although DMABUF itself failed |
| ACCELERATED_CANVAS2D | force_enabled | `gfx.canvas.accelerated.force-enabled = true`; Azure canvas/content backend skia |
| CANVAS_RENDERER_THREAD, BACKDROP_FILTER, GL_NORM16_TEXTURES, MESA_THREADING | available | |
| WEBGL / WEBGPU | available | WEBGPU_EXTERNAL_TEXTURE blocked (unsupported OS) |
| HARDWARE_VIDEO_DECODING | available (nominal) | default only; no runtime probe succeeded (see vaapitest) |
| H264_HW_DECODE / VP8_HW_DECODE / VP9_HW_DECODE | available (nominal) | default only |
| AV1_HW_DECODE / HEVC_HW_DECODE | blocklisted | `FEATURE_FAILURE_VIDEO_DECODING_MISSING` |
| HW_DECODED_VIDEO_ZERO_COPY | available (nominal) | |
| HARDWARE_VIDEO_ENCODING | available, but every codec (VP8/VP9/H264/AV1/HEVC) HW_ENCODE | blocklisted | `FEATURE_FAILURE_VIDEO_ENCODING_MISSING` |
| VIDEO_HDR | available | |
| `graphics.failures` | - | `[GFX1-]: vaapitest: ERROR`, `vaapitest: VA-API test failed: failed to open renderDeviceFD.` |
| `media.codecSupportInfo` | - | `H264 SWDEC HWDEC / VP9 SWDEC HWDEC / VP8 SWDEC HWDEC / AV1 SWDEC / HEVC SWDEC / AAC, MP3, Opus, Vorbis, FLAC, Wave SWDEC` |
| `targetFrameRate` | **60** | panel is 90 Hz; `layout.frame_rate = 0` so Gecko's default 60 Hz target applies on top of Wayland vsync |
| Audio | - | backend `pulse-rust`, 48 kHz, 2 ch |
| `crashGuards` / `fallbacks` | empty | |

Interpretation: the "HWDEC" flags in `codecSupportInfo` and the `*_HW_DECODE = available` rows
are the *default* gate states, not proof of a working decoder: DMABUF failed, vaapitest failed to
open a render device, and the RDD process exists but no decoder log was checked. Treat HW video
decode as **unverified / most likely software** on the stock build.

## 3. Effective key prefs (`baseline-firefox151-effective-prefs.txt`)

Note: mcf autoconfig sets prefs on the *default* branch, so most of its values do **not** carry
`;USER`. Only 10 prefs in the dump are user-branch (`apz.content_response_timeout`,
`browser.tabs.remote.unloadDelayMs`, `dom.ipc.processPriorityManager.enabled=false`,
`dom.ipc.reportProcessHangs=false`, `general.useragent.updates.enabled=false`, four
`media.gmp*` bookkeeping values, `widget.windows.window_occlusion_tracking.enabled`), and most of
those are Marionette test-harness prefs, not mcf.

| Pref | Effective | Comment |
|---|---|---|
| `layout.frame_rate` | 0 | default -> 60 Hz target (`targetFrameRate 60`) on a 90 Hz panel |
| `gfx.display.max-frame-rate` | 120 | |
| `widget.wayland.vsync.enabled` | true | |
| `widget.wayland.vsync.keep-firing-at-idle` | true | vsync source keeps ticking while idle |
| `gfx.vsync.force-disable-waitforvblank` | false | |
| `gfx.webrender.all` | true | WEBRENDER force_enabled |
| `gfx.webrender.enabled` / `force-disabled` | true / false | |
| `gfx.webrender.compositor` / `.force-enabled` | true / true | requested but unavailable (no DMABUF) |
| `gfx.webrender.software` / `.software.opengl` | false / false | HW WebRender in parent |
| `gfx.webrender.precache-shaders` / `program-binary-disk` | true / true | plus `LD_PRELOAD=libglesshadercache.so` |
| `gfx.webrender.low-quality-pinch-zoom` | true | |
| `gfx.webrender.max-partial-present-rects` | 1 | |
| `gfx.canvas.accelerated` / `.force-enabled` | true / true | |
| `gfx.x11-egl.force-*` | false | |
| `gfx.color_management.mode` | 2 | |
| `gfx.blocklist.all` | 0 | |
| `layers.gpu-process.enabled` / `.force-enabled` | true / false | GPU process still blocked at runtime (Wayland) |
| `layers.gpu-process.max_restarts` | 64 | |
| `layers.acceleration.disabled` / `.force-enabled` | false / false | |
| `widget.dmabuf.enabled` / `.force-enabled` | true / false | fails at runtime (no DRM device) |
| `widget.dmabuf-webgl.enabled` | true | |
| `widget.wayland.fractional-scale.enabled` | true | |
| `widget.wayland.opaque-region.enabled` | true | |
| `dom.ipc.processCount` | 8 | `maxWebContentProcesses 8` |
| `dom.ipc.processCount.webIsolated` | 4 | |
| `dom.ipc.processPrelaunch.enabled` / `.fission.number` | true / 3 | 3 prealloc processes observed |
| `fission.autostart` | true (`fission.autostart.session` LOCKED true) | |
| `browser.tabs.remote.autostart` | true (`remoteAutoStart`) | |
| `media.hardware-video-decoding.enabled` / `.force-enabled` | true / false | |
| `media.ffmpeg.enabled` | true | |
| `media.rdd-process.enabled` / `rdd-ffmpeg` / `rdd-ffvpx` | true / true / true | |
| `media.utility-process.enabled` | true, LOCKED | |
| `media.gpu-process-decoder` | false | |
| `media.av1.enabled` / `media.hevc.enabled` | true / true | both HW-blocklisted -> SW |
| `media.gmp-gmpopenh264.enabled` | false | |
| `media.videocontrols.picture-in-picture.enabled` | false | (mcf) |
| `media.autoplay.default` | 1 | |
| `apz.allow_zooming` / `allow_zooming_out` | true / false | |
| `layout.css.devPixelsPerPx` | "-1.0" | scale from compositor |
| `browser.uidensity` | 0 | |
| `browser.cache.memory.capacity` | -1 | automatic |
| `javascript.options.baselinejit` / `ion` / `wasm` | true / true / true | |
| `dom.maxHardwareConcurrency` | 16 | |
| `security.sandbox.content.level` | 6 | |
| `privacy.resistFingerprinting` | false | |
| `general.useragent.override` | Android 15 mobile UA | |
| `nglayout.initialpaint.delay` | 0 | |
| `idle_period.min` / `.during_page_load.min` | 1 / 2 | |

## 4. Startup (`baseline-firefox151-startupinfo-launch2.json`, launch2, warm-ish disk)

`Services.startup.getStartupInfo()` deltas relative to `process` (ms):

| Phase | ms after process |
|---|---|
| start | 10 |
| main | 85 |
| selectProfile / afterProfileLocked | 183 |
| startupCrashDetectionBegin | 484 |
| sessionRestoreInit | 771 |
| createTopLevelWindow | 872 |
| **firstPaint** | **1911** |
| firstPaint2 | 1966 |
| **sessionRestored** | **2153** |
| startupCrashDetectionEnd | 32752 (timer-based, not a startup cost) |

Startup cache: `startupCache.FoundDiskCacheOnInit = false`, `WroteToDiskCache = false`,
`IgnoreDiskCache = false`, path `/tmp/furifox-baseline/profile/startupCache/startupCache.8.little`.
From session log: the mcf autoconfig invalidates caches on every start (`InvalidateCaches=1` in
`compatibility.ini`, checked by `launch_test_profile.sh`), so every launch pays the
no-startup-cache cost. (`compat_invalidateCaches=false` in the JSON is a probe of the
`toolkit.startup.invalidate` pref, not of `compatibility.ini`.) Time-to-Marionette-port printed by
the launch script was not saved for this launch.

## 5. Memory

### 5a. Parent process, idle on about:blank, 21.6 s after process start
(`baseline-firefox151-memory-idle.json`, `nsIMemoryReporterManager`, parent only; `explicit` not captured)

| Metric | MiB |
|---|---|
| resident | 529.1 |
| residentUnique (USS) | 263.3 |
| residentFast | 526.8 |
| heapAllocated | 114.0 |
| residentPeak | 595.0 |
| vsize | 11455.8 |

### 5b. Whole process tree, 772.8 s after process start, video test page loaded
(`baseline-firefox151-procinfo-phone-videopage.json`, `procinfo_phone.sh`, `/proc` status + `smaps_rollup`; after the
pageload and video runs, several tabs/history in the session)

| pid | comm | type | RSS MiB | RssFile MiB | USS MiB | threads | CPU s (lifetime) |
|---|---|---|---|---|---|---|---|
| 60050 | firefox | parent | 622.2 | 376.9 | 281.9 | 110 | 821.55 |
| 60107 | Socket Process | socket | 46.0 | 36.0 | 9.9 | 6 | 0.03 |
| 60176 | forkserver | forkserver | 35.2 | 26.3 | 0.5 | 1 | 0.11 |
| 5551 | Isolated Web Co | tab | 124.4 | 92.1 | 24.8 | 29 | 0.00 |
| 5587 | Web Content | tab (prealloc) | 74.9 | 59.5 | 7.0 | 24 | 0.23 |
| 15485 | Web Content | tab (prealloc) | 73.9 | 58.6 | 7.0 | 25 | 0.16 |
| 15604 | Web Content | tab (prealloc) | 74.6 | 59.2 | 7.0 | 25 | 0.15 |
| 60218 | Web Content | tab | 93.6 | 73.9 | 10.8 | 25 | 0.57 |
| 60227 | RDD Process | rdd | 52.8 | 36.2 | 9.2 | 5 | 0.32 |
| 60267 | WebExtensions | extension | 196.1 | 87.2 | 101.3 | 25 | 12.40 |
| 60308 | Utility Process | utility | 48.1 | 34.9 | 5.5 | 5 | 0.22 |
| 60326 | Isolated Web Co | tab | 142.9 | 97.6 | 39.0 | 25 | 0.01 |
| 60349 | Privileged Cont | privilegedabout | 119.5 | 84.4 | 28.8 | 26 | 1.11 |
| 60416 | Isolated Web Co | tab | 161.2 | 93.9 | 59.5 | 25 | 0.00 |
| **total (14)** | | | **1865.5** | | **592.3** | **356** | **836.86** |

Notes: VmSwap was 0 for all 14 processes at sample time. RSS double-counts shared file mappings
(libxul etc.), so USS (592 MiB) is the honest footprint; the parent alone is 282 MiB USS, the
uBlock Origin extension process 101 MiB USS. Content processes are small (7-60 MiB USS) because
most pages were idle/unloaded. The about:support `processes` snapshot at the time of the support
dump showed remoteTypes: extension 1, socket 1, prealloc 3, rdd 1, privilegedabout 1, web 1,
forkServer 1, utility_jSOracle 1.

## 6. CPU

| Scenario | Cores (avg) | Source |
|---|---|---|
| Idle, about:blank, 30 s sample, whole tree | ~0.007 | session log, raw `idle_cpu.sh` output not saved |
| Loaded duckduckgo.com page, idle (no input), parent process | **~1.48** | session log, raw sample not saved; busiest threads `Renderer`, `mali-cmar-backe`, `WRRende~ckend#1` |
| Same scenario after runtime `layout.frame_rate=-1` + `widget.wayland.vsync.keep-firing-at-idle=false` | ~1.48 (no change) | session log; prefs set via Marionette `setprefs` at runtime, not a cold-profile test |
| Video playback, 320x176 mp4 | ~2.2 total | session log, raw sample not saved (in-browser procinfo failed, see section 8) |
| Session average over 772.8 s | **1.08** | `procinfo_phone.sh` totals: 836.86 CPU s / 772.8 s; 98.2 % of it in the parent process (821.55 s) |

The parent process (which hosts the compositor/WebRender because the GPU process is blocked)
dominates CPU. The 1.48-core case on a static page strongly suggests continuous re-rendering or
compositing (WR render backend + Mali driver thread), not JS; it was not profiled.

## 7. Page load (`baseline-firefox151-pageload.json`, Navigation Timing, one cold navigation each, in this order)

All over HTTP/2, uBlock Origin active, 407 px CSS viewport, Marionette `navigate()` then 1 s settle.

| URL | load (ms) | FCP (ms) | DNS start | connect | TTFB (responseStart) | responseEnd | domInteractive | DCL end | transfer | decoded |
|---|---|---|---|---|---|---|---|---|---|---|
| https://www.wikipedia.org/ | **1357** | **1255** | 105.5 | 105.7-199.7 | 238.6 | 267.9 | 1324 | 1355 | 28.7 KiB | 119.4 KiB |
| https://en.wikipedia.org/wiki/Firefox | **904** | **473** | 36.9 | reused (37.2) | 80.2 | 80.2 | 483 | 503 | 203.3 KiB | 1639.6 KiB |
| https://www.mozilla.org/en-US/ | **876** | **615** | 53.9 | 55.3-128.8 | 172.1 | 178.5 | 690 | 701 | 18.7 KiB | 109.2 KiB |
| https://duckduckgo.com/ | **2026** | **504** | 43.0 | 43.7-142.0 | 199.4 | 199.4 | 453 | 800 | 61.8 KiB | 268.9 KiB |

Observations: network is fast (TTFB 80-240 ms); the time goes into the browser. wikipedia.org
sat ~1.05 s between `responseEnd` (268) and `domInteractive` (1324) - first navigation of the
session (content process warm-up / first WR shader use) is a likely cause but unverified.
duckduckgo.com's `load` is inflated by late subresources (domComplete 2026 vs DCL 800).
`marionette_navigate_wall_s` matched `load` within ~40 ms in every case.

## 8. Video (`baseline-firefox151-video.json`)

| Item | Value |
|---|---|
| Clip | https://www.w3schools.com/html/mov_bbb.mp4, 320x176 H.264, 10.03 s, 250 frames |
| Result | played to end (`ended: true`), `droppedVideoFrames` 1 / 250, `corruptedVideoFrames` not reported |
| CPU | in-browser `ChromeUtils.requestProcInfo()` failed (`NS_ERROR_FAILURE [nsIURI.userPass]`), so `cpu_delta_by_process` is empty / `total_cores 0.0` - **invalid**; session log (`/proc` sampling) gave ~2.2 cores total during playback |
| Decode path | not determined (MOZ_LOG `PlatformDecoderModule:3` was enabled but `moz.log` was not saved into results); given DMABUF/vaapitest failures, assume ffmpeg software decode in the RDD process |

This clip is far too small to characterise decode; 2.2 cores for 320x176 is itself a red flag
(likely dominated by compositing, as in section 6).

## 9. Known gaps / what to re-measure for Furifox comparisons

1. **Repeats and quiet phone**: every number here is n=1 on a loaded phone (loadavg 4-6, swap in
   use). Re-run each metric >= 5 times with a quiet phone, screen on, charger state fixed, and report
   median + spread. `idle_cpu.sh` already prints loadavg/cpufreq/thermal at both ends - save it.
2. **Thermal / cpufreq readout**: record `thermal_zone*/temp` and `scaling_cur_freq` with every
   sample; note throttling. None was saved for this run.
3. **Perf profile of the 1.48-core loaded-page case**: Gecko profiler or `perf top -t` on
   `Renderer` / `mali-cmar-backe` / `WRRende~ckend#1`; check whether it is vsync-driven
   recomposition, a WR fallback (no native compositor, no DMABUF), or the libhybris GL path.
4. **Frame-rate prefs in a cold profile**: the runtime toggle of `layout.frame_rate=-1` and
   `widget.wayland.vsync.keep-firing-at-idle=false` had no effect; retest with the prefs set
   before startup (user.js in a fresh `/tmp` profile), with and without the mcf autoconfig, and
   compare `idle_cpu.sh` on about:blank and on a loaded page. Also test `layout.frame_rate=90`
   vs the current 60 Hz target on the 90 Hz panel.
5. **Real HW-decode test**: 720p and 1080p H.264 (and VP9) clips, local or well-cached, 30-60 s,
   with `MOZ_LOG=PlatformDecoderModule:5` saved, `droppedVideoFrames`, `/proc` CPU per process
   (RDD vs parent), and the decoder name actually used. Verify whether a DRM render node /
   V4L2 or hybris codec path can be exposed at all.
6. **Startup**: cold vs warm (page cache dropped vs not), with and without the mcf
   `InvalidateCaches`, >= 5 launches; save the launch script's time-to-Marionette-port as well.
7. **Memory**: idle tree snapshot with `procinfo_phone.sh` at a fixed time after start (e.g. 60 s,
   about:blank) rather than only the late 772 s snapshot; also `explicit` from the memory
   reporter (the script requests it; the saved file lacks it) and the same for Furifox.
8. **Page load**: fixed URL order with a warm-up navigation first, or a local mirror / replay proxy
   to remove network variance; keep uBlock state identical between baseline and Furifox.
9. **GPU process**: confirm whether `FEATURE_FAILURE_WAYLAND` is a hard blocklist in this
   Firefox version or something Furifox can lift, since compositing-in-parent is the likely root of
   the CPU numbers above.
10. Save every raw sample (`idle_cpu.sh`, `procinfo_phone.sh`, `moz.log`) into
    `bench/results/raw/`; three key numbers in this report exist only in the session log.
