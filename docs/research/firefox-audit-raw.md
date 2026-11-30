# Firefox on FuriOS (FLX1s+) — raw read-only audit

Date: 2026-11-28. Device audited: FuriPhone FLX1s+ (FuriOS 14.0 "forky", kernel 4.19.325-furiphone-radon, aarch64, MediaTek MT6877 / Mali-G68 Valhall via libhybris, 8 cores: 6x Cortex-A55 (0xd05) + 2x Cortex-A78 (0xd41), 7.6 GiB RAM, 11.2 GiB swap, 720x1600 DSI panel, Phosh 0.58 / phoc 0.58 on Wayland).
Audit performed unprivileged over SSH (`sudo -n` requires a password; nothing was modified).

---

## Key findings

### Package origin and build
- **Firefox 151.0.4-1 is Debian's own `firefox` package (Mike Hommey / pkg-mozilla), not a FuriLabs rebuild.** It is installed from `https://sync.furios.io forky/main` (apt pin 1003), which is FuriLabs' snapshot/sync mirror of Debian unstable; `debian.furios.io unstable` (pin 100) already offers 157.0-1, so the sync repo pins the whole base to a frozen Debian snapshot. The Debian changelog contains only "New upstream release" + CVE lists; **no downstream patches** are mentioned, and there is no `apt-cache showsrc` source entry (no deb-src).
- **Channel: `release`** (`channel-prefs.js`: `app.update.channel = "release"`; configure flag `--enable-update-channel=release`; `application.ini` BuildID `20260608154138`, SourceRepository `mozilla-release`, SourceStamp `c3ced093061480f46d51b9b7028ec647c6af5c14`). Not ESR. `mobile-config-firefox-furios` depends on `firefox (>= 151~)` and its `StyleSheetManager` branches on `AppConstants.IS_ESR`, so the *release* theme is active.
- **Compiler/flags (from `chrome/toolkit/content/global/buildconfig.html` inside omni.ja):** `/usr/bin/clang` and `clang++ -std=gnu++20` **21.1.8**, `rustc 1.95.0`, target `aarch64-unknown-linux-gnu`. CFLAGS: `-O2 -fstack-protector-strong -fstack-clash-protection -Wformat -Werror=format-security -mbranch-protection=standard -ffile-prefix-map=... (reproducible build)`; CXXFLAGS additionally `-gdwarf-4 -O2 -fomit-frame-pointer -funwind-tables -fno-rtti -fno-exceptions`. LDFLAGS `-Wl,-z,relro -Wl,--as-needed`. **No PGO, no LTO, no `-march`/`-mcpu` tuning** (generic armv8-a). No `.comment` section (stripped).
- **Configure options:** `--host=aarch64-linux-gnu --target=aarch64-linux-gnu MOZILLA_OFFICIAL=1 --enable-update-channel=release --prefix=/usr CC=clang CXX=clang++ --enable-alsa --with-app-name=firefox --enable-system-ffi --enable-default-toolkit=cairo-gtk3-wayland --with-mozilla-api-keyfile=... --with-google-location-service-api-keyfile=... --with-google-safebrowsing-api-keyfile=... --with-unsigned-addon-scopes=app,system --allow-addon-sideload --with-system-libvpx --with-system-nss --disable-updater --enable-official-branding MOZ_APP_REMOTINGNAME=firefox --with-system-libevent --disable-install-strip --with-system-zlib`.
  - Noteworthy: `--enable-alsa` (PulseAudio is the Debian default path too via cubeb; FuriOS runs PulseAudio 17 + pipewire 1.6.9), **system NSS/libvpx/libevent/zlib/ffi**, **no `--with-system-ffmpeg`** (Firefox dlopens `libavcodec.so.6x` at runtime; `libavcodec62` and `libavcodec63` are installed), no `--disable-crashreporter` (crash reporter is built, but disabled by env `MOZ_CRASHREPORTER_DISABLE=1`), no `--enable-sandbox` changes (default sandbox, `libmozsandbox.so` present).
- Helper binaries present in `/usr/lib/firefox`: `glxtest`, `vaapitest`, `v4l2test`, `libmozwayland.so`, `libmozgtk.so`, `libmozsandbox.so`, `libmozsqlite3.so`, `libgkcodecs.so`, `libmozavcodec.so`, `libmozavutil.so`, `libmozinference.so`, `crashhelper`, `crashreporter`, `pingsender`. `libxul.so` = 169.5 MB; `omni.ja` 42.6 MB + `browser/omni.ja` 49.4 MB. Installed-Size 271.6 MB.
- `/usr/bin/firefox` is a **plain symlink** to `/usr/lib/firefox/firefox` (ELF PIE). There is **no wrapper script** anywhere (no `firefox.sh`, no `/etc/firefox-esr`). Debian-specific defaults live in `/etc/firefox/firefox.js` (symlinked as `browser/defaults/syspref`) and `/usr/share/firefox/browser/defaults/preferences/vendor.js` (`app.update.enabled=false` locked, `extensions.unsignedScopes=12`, hunspell path).

### How mobile-config-firefox-furios hooks in (and the complete pref list)
- Package is a FuriLabs fork of postmarketOS `mobile-config-firefox` 5.4.0 (`Replaces/Provides/Conflicts: furios-firefox-tweaks`). Upstream repo: gitlab.postmarketos.org/postmarketOS/mobile-config-firefox; fork: github.com/FuriLabs/mobile-config-firefox-furios (branch `forky`).
- **Hook chain (three mechanisms):**
  1. **GRE default prefs**: `/usr/lib/firefox/defaults/pref/mobile-config-prefs.js` (9.6 KB) is loaded by Firefox as application default prefs. It sets `general.config.filename = "mobile-config-autoconfig.js"`, `general.config.obscure_value = 0`, `general.config.sandbox_enabled = false`, and ~190 performance/touch prefs (full list below).
  2. **AutoConfig**: `/usr/lib/firefox/mobile-config-autoconfig.js` runs unsandboxed at startup; it creates `<profile>/chrome/`, deletes pre-5.0 userChrome/userContent copies, calls **`Services.appinfo.invalidateCachesOnRestart()` on every start** (sets `InvalidateCaches=1` in `compatibility.ini`, i.e. the startup cache is thrown away each launch — a known TODO in the code and a startup-time cost), then `autoRegister`s `/usr/lib/mobile-config-firefox/chrome.manifest` (`content mobileconfigfirefox ./`, `resource aboutmobile ./aboutmobile`) and imports `chrome://mobileconfigfirefox/content/boot.sys.mjs`.
  3. **Enterprise policies**: `/usr/lib/firefox/distribution/policies.json` (the `distribution` dir is a symlink to `/usr/share/firefox/distribution`, owned by the firefox package; the fork drops its file there).
- `boot.sys.mjs` then: sets ~45 *default-branch* prefs via `PrefManager.defaultPref` (list below), installs a `general.useragent.override` = Firefox-for-Android UA plus an `http-on-modify-request` observer with per-site UA overrides (Google accounts/Maps/AMO/accounts.firefox.com → desktop Firefox UA; drive.google and Google search → Chrome Android UA; Netflix → ChromeOS Chrome UA; YouTube → Firefox Android UA), registers two **user stylesheets through nsIStyleSheetService** (`themes/shared/main.css` + `themes/release/main.css`; no userChrome.css is written to the profile any more), a `TabCounter` (CSS variable `--tab-count` on the root), and an `about:mobile` page.
- **FuriLabs-specific deltas vs upstream pmOS (from the fork's three "adapt for furios" commits):**
  - `prefs: adapt default prefs for furios` (ae8c08e): upstream `mobile-config-prefs.js` only had the autoconfig setup + `browser.uidensity=2`. **All 231 added lines — the whole WebGL / WebRender / canvas / layout / timer / APZ / GPU-process / network block — are FuriLabs additions**, many copied from Fennec ("stole from Fennec").
  - `boot: adapt default pref overrides for furios` (c4862a6): `apz.allow_double_tap_zooming` true→**false**; removed `browser.download.animateNotifications=false`, `browser.newtabpage.enabled=false`, `browser.urlbar.suggest.engines/topsites=false`, `media.webrtc.camera.allow-pipewire=true`, `toolkit.cosmeticAnimations.enabled=false`; added PiP-controls off, timer-precision restore (`privacy.reduceTimerPrecision*=false`), `privacy.webrtc.hideGlobalIndicator`, `dom.disable_window_move_resize`, new clear-history dialog, extra telemetry-off prefs.
  - `UserAgentManager: adapt UAs for furios` (381a5ee): default UA switched from desktop Firefox to **Firefox for Android UA**; Google search gets Chrome Android UA; Maps regex generalised to all Google TLDs.
- **Complete pref list set by `mobile-config-prefs.js` (application defaults, user can override):**
  - Autoconfig: `general.config.filename="mobile-config-autoconfig.js"`, `general.config.obscure_value=0`, `general.config.sandbox_enabled=false`
  - UI density/touch: `browser.uidensity=2`; `ui.mouse.radius.{enabled=true,topmm=2,bottommm=2,leftmm=4,rightmm=4}`; `ui.touch.radius.{enabled=true,topmm=2,bottommm=2,leftmm=4,rightmm=4}`; `ui.touch_activation.delay_ms=15`; `ui.touch_activation.duration_ms=1`
  - WebGL: `webgl.default-antialias=false`, `webgl.enable-debug-renderer-info=false`, **`webgl.force-enabled=true`**, `webgl.cgl.multithreaded=true` (macOS-only pref, no-op), `webgl.out-of-process.async-present=true`, `webgl.msaa-samples=0`, `webgl.out-of-process.shmem-size=1000000`, `webgl.power-preference-override=2`, `gl.use-tls-is-current=1`
  - APZ: `apz.gtk.pangesture.enabled=false`, `apz.one_touch_pinch.enabled=true`, `apz.content_response_timeout=1000`, `apz.drag.enabled=false`, `apz.drag.touch.enabled=false`, `apz.enlarge_displayport_when_clipped=true`
  - Parser/animations: `content.max.deflected.tokens=64`, `content.max.tokenizing.time=10000`, `dom.animations.offscreen-throttling=false`, `dom.animations.mainthread-synchronization-with-geometric-animations=false`
  - Canvas/gfx: `gfx.blithelper.precision=0`, `gfx.canvas.accelerated.aa-stroke.enabled=true`, **`gfx.canvas.accelerated.force-enabled=true`**, `gfx.canvas.accelerated.max-surface-size=2048`, `gfx.canvas.accelerated.stroke-to-fill-path=true`, `gfx.content.skia-font-cache-size=16`, `gfx.canvas.remote.max-spin-count=30`, `gfx.device-reset.limit=1000`, `gfx.font_rendering.ahem_antialias_none=true`, `gfx.text.subpixel-position.force-disabled=true`, **`gfx.work-around-driver-bugs=false`**, `gfx.will-change.ignore-opacity=true`, **`gfx.display.max-frame-rate=120`**
  - WebRender: **`gfx.webrender.all=true`**, `gfx.webrender.blob-tile-size=128`, **`gfx.webrender.compositor=true`**, **`gfx.webrender.compositor.force-enabled=true`**, **`gfx.webrender.fallback.software=false`**, `gfx.webrender.force-disabled=false`, `gfx.webrender.enabled=true`, **`gfx.webrender.force-enabled=true`**, `gfx.webrender.multithreading=true`, `gfx.webrender.prefer-robustness=false`, `gfx.webrender.low-quality-pinch-zoom=true`, `gfx.webrender.max-shared-surface-size=2048`, `gfx.webrender.precache-shaders=true`, `gfx.webrender.allow-partial-present-buffer-age=false`, `gfx.webrender.program-binary-disk=true`, `gfx.webrender.scissored-cache-clears.enabled=true`, `gfx.webrender.scissored-cache-clears.force-enabled=true`, `gfx.webrender.batched-texture-uploads=true`, `gfx.webrender.enable-subpixel-aa=false`, `gfx.webrender.late-scenebuild-threshold=2`, `gfx.webrender.svg-filter-effects.also-convert-css-filters=false`, `gfx.webrender.wait-gpu-finished.disabled=true`
  - Layers/GPU process: **`layers.gpu-process.enabled=true`**, `layers.offmainthreadcomposition.force-disabled=false`, `layers.force-shmem-tiles=true`, `layers.offmainthreadcomposition.frame-rate=120`, `layers.gpu-process.max_restarts=64`, `layers.gpu-process.stable.frame-threshold=1`, `layers.gpu-process.stable.min-uptime-ms=1`, `layout.scrollbars.always-layerize-track=false`
  - Layout/CSS: `layout.display-list.retain.sc=true`, `layout.lower_priority_refresh_driver_during_load=false`, `layout.throttle_in_process_iframes=false`, **`layout.css.backdrop-filter.enabled=false`**, `layout.css.report_errors=false`, `layout.css.stylo-local-work-queue.in-main-thread=8`, `layout.css.stylo-local-work-queue.in-worker=32`, `layout.css.stylo-threads=4`, `layout.css.zoom.enabled=false`, `layout.scroll.disable-pixel-alignment=true`, `svg.context-properties.content.enabled=true`, `svg.new-getBBox.enabled=true`
  - Refresh driver / timers ("very aggressive"): `layout.extra-tick.minimum-ms=1`, **`layout.frame_rate=0`** (ASAP mode: unthrottled painting), `layout.framevisibility.amountscrollbeforeupdatehorizontal=0`, `layout.framevisibility.amountscrollbeforeupdatevertical=0`, `layout.idle_period.required_quiescent_frames=2`, `layout.idle_period.time_limit=0`, `layout.keep_ticking_after_load_ms=5000`, `idle_period.during_page_load.min=2`, `idle_period.min=1`, `nglayout.initialpaint.delay=0`, `nglayout.initialpaint.delay_in_oopif=0`, `timer.minimum_firing_delay_tolerance_ms='1'`, `timer.maximum_firing_delay_tolerance_ms='2'` (note: set as *strings*), `dom.min_timeout_value=2`, **`widget.wayland.vsync.keep-firing-at-idle=true`**
  - Accessibility/editing: `accessibility.browsewithcaret_shortcut.enabled=false`, `accessibility.typeaheadfind=false`, `accessibility.accesskeycausesactivation=false`, `accessibility.tabfocus=0`, `accessibility.tabfocus_applies_to_xul=true`, `accessibility.typeaheadfind.flashBar=0`, `editor.password.mask_delay=1200`, `editor.word_select.delete_space_after_doubleclick_selection=true`, `layout.accessiblecaret.caret_shown_when_long_tapping_on_empty_content=false`, `layout.accessiblecaret.extend_selection_for_phone_number=true`, `layout.accessiblecaret.script_change_update_mode=1`
  - Downloads/PDF: `browser.download.folderList=1`, `browser.download.useDownloadDir=true`, `browser.download.open_pdf_attachments_inline=true`, `pdfjs.handleOctetStream=true`
  - Processes/memory: `dom.ipc.keepProcessesAlive.extension=1`, `dom.ipc.keepProcessesAlive.web=1`, `dom.ipc.processPrelaunch.lowmem_mb=1024`, `browser.tabs.unloadOnLowMemory=true`, `dom.maxHardwareConcurrency=16`, `dom.serviceWorkers.disable_open_click_delay=100000`
  - Media/image/network (Fennec-derived): `image.cache.size=1048576`, `media.video-queue.default-size=3`, `media.video-queue.send-to-compositor-size=1`, `network.http.http2.default-hpack-buffer=4096`, `network.http.http2.push-allowance=32768`, `network.http.keep-alive.timeout=109`, `network.tickle-wifi.enabled=true`, `network.fetchpriority.enabled=true`, `network.http.speculative-parallel-limit=0`, `page_load.deprioritization_period=1`, `network.captive-portal-service.enabled=false`, `network.connectivity-service.enabled=false`
  - Pointer/misc: `full-screen-api.pointer-lock.enabled=false`, `dom.pointer-lock.enabled=false`, `widget.gtk.grab-pointer=0`, `widget.disable-swipe-tracker=true`, `nglayout.enable_drag_images=false`, `clipboard.autocopy=false`, `middlemouse.paste=false`, `middlemouse.scrollbarPosition=false`, `widget.gtk.rounded-bottom-corners.enabled=false`
  - Features off: `media.getusermedia.screensharing.enabled=false`, `media.webspeech.synth.dont_notify_on_error=true`, `narrate.enabled=false`, `messaging-system.askForFeedback=false`
- **Default-branch prefs set at runtime by `boot.sys.mjs`:** `app.shield.optoutstudies.enabled=false`, `apz.allow_zooming=true`, `apz.allow_double_tap_zooming=false`, `browser.ai.control.default='blocked'`, `browser.ai.control.translations='available'`, `browser.ipProtection.enabled=false`, `browser.ml.chat.enabled=false`, `browser.ml.chat.menu=false`, `browser.newtabpage.activity-stream.nova.enabled=false`, `browser.search.suggest.enabled=false`, `browser.tabs.hoverPreview.enabled=false`, `browser.tabs.inTitlebar=1`, `browser.urlbar.clickSelectsAll=true`, `browser.urlbar.trimHttps=true`, `dom.maxtouchpoints.testing.value=1`, `dom.w3c_touch_events.legacy_apis.enabled=true`, `extensions.unifiedExtensions.button.always_visible=true`, `media.videocontrols.picture-in-picture.enabled=false` (+ `.keyboard-controls.enabled=false`, `.urlbar-button.enabled=false`, `.video-toggle.enabled=false`, `.video-toggle.first-seen-secs=1719363395`), `screenshots.browser.component.enabled=false`, `sidebar.main.tools='aichat'`, `sidebar.verticalTabs.dragToPinPromo.dismissed=true`, `toolkit.legacyUserProfileCustomizations.stylesheets=true`, `widget.use-xdg-desktop-portal.file-picker=1`, `mcf.tabs.showFocusedTabOnly.enabled=true`, `mcf.tabs.alwaysShowCloseButton=false`, `mcf.toolbar.tabCounter.enabled=true`, `mcf.toolbar.positionOnTop=false`, `mcf.appmenu.showAllEntries=false`, `mcf.contextmenu.showInspector=false`, `mfc.urlbar.showTrustButton=false` (sic), `privacy.reduceTimerPrecision=false`, `privacy.reduceTimerPrecision.unconditional=false`, `privacy.resistFingerprinting.reduceTimerPrecision.jitter=false`, `privacy.sanitize.useOldClearHistoryDialog=false`, `privacy.webrtc.hideGlobalIndicator=true`, `dom.disable_window_move_resize=true`, `security.app_menu.recordEventTelemetry=false`, `toolkit.telemetry.{bhrPing,firstShutdownPing,newProfilePing,pioneer-new-studies-available,reportingpolicy.firstRun,shutdownPingSender,unified,updatePing}=false`, `general.useragent.override="Mozilla/5.0 (Android 15; Mobile; rv:151.0) Gecko/151.0 Firefox/151.0"`.
- **policies.json**: DisableFirefoxScreenshots, DisableFirefoxStudies, DisableTelemetry, DisablePocket, NoDefaultBookmarks, OverrideFirstRunPage/OverridePostUpdatePage "", Homepage about:home (StartPage homepage), FirefoxHome Search only, SearchEngines Default **DuckDuckGo** + removal of ~100 regional engines (Bing, Yandex, Amazon.*, eBay, Qwant, Ecosia, ...), Preferences `dom.private-attribution.submission.enabled=false` locked, UserMessaging all off (SkipOnboarding false), ExtensionSettings: **uBlock Origin `normal_installed` from AMO** (install_url latest.xpi, default_area menupanel).

### Launch environment actually in effect
- From `/etc/profile.d/zz-wayland.sh` (pkg `furios-quirks-wayland`): **`MOZ_ENABLE_WAYLAND=1`**, `QT_QPA_PLATFORM=wayland`, `QT_WAYLAND_DISABLE_WINDOWDECORATION=1`, `ELECTRON_OZONE_PLATFORM_HINT=wayland`, `QT_QUICK_CONTROLS_MOBILE=true`, `QT_SCALE_FACTOR_ROUNDING_POLICY=Round`.
- From `/etc/profile.d/zz-furios.sh` (pkg `furios-quirks-hybris-gl`): **`EGL_PLATFORM=wayland`**, `COGL_DISABLE_MAPBUFFERRANGE=true`, **`GDK_GL=gles`**, `WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1`, **`__EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/10_libhybris.json`** (forces GLVND to the libhybris EGL ICD `libEGL_libhybris.so.0`; the Mesa ICD `50_mesa.json` is otherwise also present and would be probed), `GST_GL_API=gles2`, `GSK_RENDERER=gl`, **`MOZ_CRASHREPORTER_DISABLE=1`**, `QTWEBENGINE_CHROMIUM_FLAGS=--disable-gpu`.
- From `/etc/profile.d/zz-gles-shader-cache.sh`: **`LD_PRELOAD=libglesshadercache.so`** (from `libfurios-workarounds`) for all non-root processes, including Firefox and all its child processes.
- `systemctl --user show-environment` confirms all of the above are in the systemd user session (so Phosh-launched Firefox gets them): `MOZ_ENABLE_WAYLAND=1 MOZ_CRASHREPORTER_DISABLE=1 EGL_PLATFORM=wayland GDK_GL=gles GSK_RENDERER=gl LD_PRELOAD=libglesshadercache.so __EGL_VENDOR_LIBRARY_FILENAMES=... WAYLAND_DISPLAY=wayland-0 XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=Phosh:GNOME XDG_SESSION_DESKTOP=phosh`.
- **No** `MOZ_LOG`, `MOZ_WEBRENDER`, `MOZ_X11_EGL`, `MOZ_DISABLE_RDD_SANDBOX`, `MOZ_GMP_PATH`, `MOZ_USE_XINPUT2`, `MOZ_DRM_DEVICE`, or `LIBGL_*`/`MESA_*` variables are set anywhere in `/etc`, `/usr/lib/environment.d`, `/etc/environment.d`, or the user session. The `.desktop` file is the stock Debian one: `Exec=/usr/lib/firefox/firefox %u`, `StartupWMClass=firefox`.
- The system default URL handler (`gnome-mimeapps.list`) is `firefox.desktop`; a per-user `~/.config/mimeapps.list` can override it (on the audited device it did, which is not relevant here). The `x-www-browser` alternative can be taken over by any other installed browser with a higher priority (Firefox registers priority 70). Phosh favourites include `firefox.desktop` (`10_furios-default-settings.gschema.override`).

### Running processes
- **Firefox was not running at audit time** (no `firefox`/`firefox-bin` process; no firefoxpwa runtime process). Therefore GPU/RDD/socket/utility child-type presence, live `/proc/<pid>/environ`, and the RSS/PSS baseline **could not be captured**. Phone load at the time: 18.5 h uptime, load avg ~4.6, 5.1 GB used / 0.6 GB free / 2.5 GB cache, 3.3 GB swap in use (other workloads).

### Profile-level state on the audited device
- Profiles live in the **XDG location `~/.config/mozilla/firefox/`** (no `~/.mozilla`). `profiles.ini` lists a `<profile>.default-release` that is the locked default for the `/usr/lib/firefox` install (`[Install<hash>]`), alongside other user profiles that are not relevant here. `compatibility.ini` of default-release: `LastVersion=151.0.4_20260608154138`, `LastPlatformDir=/usr/lib/firefox`, **`InvalidateCaches=1`** (written by the mcf autoconfig).
- The owner's profile had a `user.js` layered over mcf; the mcf prefs it interacts with are listed in §4. The two mcf defaults most worth re-evaluating are covered under "Hardware-acceleration status" below.
- The owner's profile also carried a small user-authored `userChrome.css`; it is not part of the FuriLabs configuration. No `userContent.css`.
- **Extensions:** uBlock Origin is commonly present (here the AMO build was active and the Debian-packaged system uBO 1.67.0 in `app-system-share` was *disabled* in favour of it); the PWAsForFirefox companion extension (`firefoxpwa@filips.si`) is required by firefoxpwa. Built-ins: Data Leak Blocker, Form Autofill, New Tab, PiP, Add-ons Search Detection, WebCompat, IPP Activator (system add-on 0.2.2026…), default/light/dark/alpenglow themes.
- **Profile `prefs.js`**: beyond the `user.js` layer there is **no `gfx.webrender.software`, no `media.ffmpeg.vaapi.enabled`, no `media.hardware-video-decoding.*`, no `layers.acceleration.*` override**, so all hardware-related prefs are at FuriLabs/Mozilla defaults.

### Hardware-acceleration status (static evidence only)
- GPU: ARM **Mali (Valhall, `mediatek,mali` @0x13000000)** in MT6877; exposed only through the Android GSI (api32) blob stack via **libhybris** (`libEGL_libhybris.so.0`, `libGLESv2_libhybris.so.2`). Mesa 26.1.6 is installed (`libEGL_mesa.so.0`, `libgbm.so.1`, `libgl1-mesa-dri` with only the `libdril_dri.so` stub → no Panfrost driver file), so **without the forced GLVND ICD Firefox would fall to Mesa swrast/llvmpipe**; the env var is what makes hybris EGL win. No GBM platform (hybris), hence `EGL_PLATFORM=wayland`.
- `/dev/dri/card0` (driver `platform-14000000.dispsys_config`, MediaTek display, 3 connected connectors: DSI-1 + 2 Writeback) — **no `renderD128` render node** exists, so DMABUF/GBM-based paths (`widget.dmabuf.*`, VA-API via DRM) have nothing to open. User is in `video`, `render`, `input`, `android_graphics` groups.
- **No VA-API driver for this SoC** (`dri/` contains only d3d12/nouveau/r600/radeonsi/virtio `_drv_video.so`); libva 2.24 is present but useless here → `media.ffmpeg.vaapi.enabled` would not work. No V4L2 M2M codec devices were checked (would require `/dev/video*` enumeration; `v4l2test` helper exists). `gstreamer1.0-droid` + `droidmedia` (`libmedia1`) are installed for *GStreamer* (used by the camera/gallery apps), but Firefox has no GStreamer backend → **hardware video decoding in Firefox is unavailable on this stack; all video is software-decoded via bundled/`libavcodec` ffmpeg.**
- Prefs that *force* GPU features on (FuriLabs): `gfx.webrender.force-enabled`, `gfx.webrender.compositor.force-enabled`, `gfx.webrender.fallback.software=false`, `gfx.work-around-driver-bugs=false`, `webgl.force-enabled`, `gfx.canvas.accelerated.force-enabled`, `layers.gpu-process.enabled` (+ 64 restarts). Prefs that *disable* features: `layout.css.backdrop-filter.enabled=false` (blur too slow), `gfx.webrender.enable-subpixel-aa=false`, `media.getusermedia.screensharing.enabled=false`, `media.videocontrols.picture-in-picture.*=false`. `gfx.webrender.software` is not set by any FuriLabs file. Nothing in any FuriLabs file touches `media.ffmpeg.vaapi.enabled`, `media.hardware-video-decoding.*`, `media.rdd-*`, `widget.dmabuf.*`, or `gfx.x11-egl.*`.
- Note on `widget.wayland.vsync.keep-firing-at-idle=true` + `layout.frame_rate=0` + `gfx.display.max-frame-rate=120`: this combination keeps the refresh driver ticking at idle and paints unthrottled; it was observed to cost roughly 25 % CPU at idle and close to an extra core during video-heavy pages. Overriding it with `layout.frame_rate=-1` and `widget.wayland.vsync.keep-firing-at-idle=false` removed the cost. This is the single most impactful FuriLabs default to re-evaluate for Furifox.

### PWA mechanism (firefoxpwa 2.20.1)
- Package from `packagecloud.io/filips/FirefoxPWA` (upstream deb, not FuriLabs). Installs `/usr/bin/firefoxpwa` (16.5 MB Rust binary), `/usr/libexec/firefoxpwa-connector`, native-messaging manifest `/usr/lib/mozilla/native-messaging-hosts/firefoxpwa.json` (allowed extension `firefoxpwa@filips.si`), shell completions, metainfo, and `/usr/share/firefoxpwa/userchrome/{runtime/_autoconfig.cfg, profile/chrome/pwa/...}`.
- **Runtime is a separate, Mozilla-built Firefox 160.0.1** (BuildID 20261116130455, mozilla-release) downloaded into `~/.local/share/firefoxpwa/runtime` (632 MB; has its own `libnss3`, `libonnxruntime.so`, `gfxtest`, etc.). It is patched with `defaults/pref/autoconfig.js` (`general.config.filename=_autoconfig.cfg`, sandbox off) → `_autoconfig.cfg` → registers `<profile>/chrome/pwa/chrome.manifest` and imports `resource://pwa/boot.sys.mjs` (+ optional `resource://user/boot.sys.mjs`). **The PWA runtime therefore does NOT receive mobile-config-firefox-furios** (different GRE dir, no distribution/policies.json beyond `distribution.ini`), so any mcf prefs wanted in PWAs have to be supplied per PWA profile (for example through a `user.js`).
- `config.json`: 15 sites, 13 PWA profiles (one default profile `00000000…`, 12 single-site profiles, one 3-site profile); config flags all false: `always_patch`, `runtime_enable_wayland` (**so the PWA runtime relies on `MOZ_ENABLE_WAYLAND=1` from the session env**), `runtime_use_portals`, `runtime_use_xinput2`, `use_linked_runtime`. Profiles dir = 4.9 GB.
- Desktop entries: 14 `~/.local/share/applications/FFPWA-<ULID>.desktop`, `Exec=/usr/bin/firefoxpwa site launch <ULID> --protocol %u`, `StartupWMClass=FFPWA-<ULID>`. No system-wide firefoxpwa `.desktop`.
- **Per-PWA `user.js` files** (user-authored on the audited device) re-supply the mcf prefs. Technically relevant observations: the mcf value `webgl.out-of-process.shmem-size=1000000` was too small for a MapLibre-based map site (the WebGL context was lost; 16000000 worked), and firefoxpwa honours its own prefs such as `firefoxpwa.launchType`, `firefoxpwa.linksTarget`, `firefoxpwa.openOutOfScopeInDefaultBrowser` and `firefoxpwa.allowedDomains`.

### Memory of the running browser
- **Not measurable: Firefox was not running.** `smem` is not installed; `ps`/`top` are. Re-run while Firefox is open: `ps -eo pid,rss,comm,args --sort=-rss | grep '[f]irefox'`, `cat /proc/<main>/status | grep -E 'VmRSS|VmSwap|Threads'`, `ps -o etimes= -p <main>`.

### Could not determine
1. Live process-type inventory (GPU process present? RDD/utility?), live env, cmdline flags, RSS/PSS — browser not running.
2. Whether WebRender actually runs on the hybris GLES3 context or silently fails and falls back (fallback is *disabled* by pref, so a GL init failure would mean a blank/crashing compositor rather than software) — needs `about:support`.
3. Why **`<profile>/chrome/mobile-config-firefox.log` does not exist in any profile** even though `compatibility.ini` shows the autoconfig's `invalidateCachesOnRestart()` ran (the log is opened before that call). Possibly a `FileUtils.openFileOutputStream` failure is swallowed; worth checking in Browser Console at startup.
4. Whether V4L2 M2M decoders exist (`/dev/video*` not enumerated) — in any case Firefox has no hybris/droidmedia decode path.
5. Exact Debian build-time `mozconfig` beyond what `buildconfig.html` records (no deb-src configured).
6. Upstream pmOS `boot.sys.mjs` baseline (gitlab blocked by Anubis); diffs taken from the FuriLabs fork's own commits.

---

## 1. Package origin (raw)

### apt sources
- `/etc/apt/sources.list.d/debian.sources`: `https://debian.furios.io/` suites `forky`, `forky-updates`, and `unstable` (fallback) — Debian mirror; signed by debian-archive-keyring.
- `/etc/apt/sources.list.d/furilabs-sync.sources`: `https://sync.furios.io/ forky main` (FuriLabs sync snapshot; **this is where `firefox 151.0.4-1` comes from**).
- `/etc/apt/sources.list.d/furilabs.sources`: `https://production.repo.furios.io/ forky main` (FuriLabs own packages; **`mobile-config-firefox-furios`** comes from here).
- `/etc/apt/sources.list.d/firefoxpwa.list`: `https://packagecloud.io/filips/FirefoxPWA/any any main`.
- `/etc/apt/sources.list.d/phone.sources`: furilabs systemd-262 repo, lxc.furios.io. Plus user-added third-party repositories (not relevant).

### apt pins (`/etc/apt/preferences.d/10-furilabs`, `20-debian-sid`, `20-qt-force-gles`, `99-furios-systemd-production`)
- `o=FuriOS`/`o=Droidian`, `production.repo.furios.io`, `sync.furios.io`, `krypton.furios.io` → **1003**; `*-staging` and `lxc` → 1004; `n=sid` → 100; `libqt*gui*` non-GLES variants → -1; FuriOS systemd packages → 1005.

### apt-cache policy
```
firefox:  Installed/Candidate 151.0.4-1  (1003 https://sync.furios.io forky/main arm64)
          157.0-1 available at 100 from http://debian.furios.io unstable/main
firefoxpwa: 2.20.1 (500 packagecloud.io/filips/FirefoxPWA)  — many older versions available
mobile-config-firefox-furios: 5.4.0-1+furios0+git20260701194757.4ff3089.forky.production (1003 production.repo.furios.io forky/main)
          5.2.0-1+furios0+git20260419185746.e9ad17c also in repo
webext-ublock-origin-firefox: 1.67.0+dfsg-1 (500 debian.furios.io forky/main)
```

### dpkg -s firefox (abridged)
```
Package: firefox   Version: 151.0.4-1   Architecture: arm64   Installed-Size: 271594
Maintainer: Maintainers of Mozilla-related packages (Debian pkg-mozilla team)
Provides: gnome-www-browser, www-browser
Depends: libasound2t64, libatk1.0-0t64, libc6 (>= 2.42), libcairo*, libdbus-1-3, libevent-2.1-7t64, libffi8, libfontconfig1, libfreetype6, libgcc-s1, libgdk-pixbuf-2.0-0, libglib2.0-0t64, libgtk-3-0t64 (>= 3.13.7), libnspr4 (>= 2:4.32~), libnss3 (>= 2:3.123.1~), libpango-1.0-0, libstdc++6 (>= 13), libvpx12 (>= 1.16.0), libx11-6, libx11-xcb1, libxcb-shm0, libxcb1, libxcomposite1, libxdamage1, libxext6, libxfixes3, libxrandr2, zlib1g, fontconfig, procps, debianutils
Recommends: libavcodec62 | libavcodec-extra62 | libavcodec61 | ... | libavcodec53
Suggests: fonts-stix | otf-stix, fonts-lmodern, libgssapi-krb5-2 | libkrb53, libcanberra0, pulseaudio
Conffiles: /etc/firefox/firefox.js
```
Note the dependency on **X11 libs** (libX11, libxcb, libXrandr, …) — the binary still links X11 (`readelf -d libxul.so` NEEDED includes libX11.so.6, libXcomposite, libXdamage, libXext, libXfixes, libXrandr, libX11-xcb, libxcb, libxcb-shm) even though `--enable-default-toolkit=cairo-gtk3-wayland` builds both backends.

### dpkg -s mobile-config-firefox-furios
```
Version: 5.4.0-1+furios0+git20260701194757.4ff3089.forky.production   Architecture: all   Installed-Size: 148
Maintainer: Bardia Moshiri (FuriLabs)   Section: x11
Replaces: furios-firefox-tweaks   Provides: furios-firefox-tweaks   Conflicts: furios-firefox-tweaks
Depends: firefox (>= 151~)
Description: Default mobile-friendly configuration for Firefox ESR (default preferences values, custom userChrome.css)
```

### dpkg -s firefoxpwa
```
Version: 2.20.1   Maintainer: filips   Depends: libc6 (>= 2.18)
Recommends: firefox | firefox-esr | firefox-beta | firefox-trunk   Enhances: firefox, ...
Homepage: https://pwasforfirefox.filips.si/   Vcs-Git: https://github.com/filips123/PWAsForFirefox
```

### Debian changelog (firefox) — most recent entries
```
firefox (151.0.4-1) unstable  — New upstream release.                                   Wed, 10 Jun 2026
firefox (151.0.3-1)           — New upstream release. Fixes for mfsa2026-54 (CVE-2026-10701, -10702). Wed, 03 Jun 2026
firefox (151.0.2-1)           — New upstream release.                                   Wed, 27 May 2026
firefox (151.0.1-1)           — New upstream release. debian/control*: bump nss build-dep. debian/upstream.mk: SOURCE_TARBALL_EXT=xz. Fri, 22 May 2026
firefox (151.0-1)             — New upstream release. Fixes for mfsa2026-46 (27 CVEs).  Wed, 20 May 2026
firefox (150.0.3-1) … (148.0-1): upstream releases + CVE lists; 148.0-1 fixes FTBFS missing include in mfbt tests; 148.0.2-1: use rustc-web on trixie, set MACH_BUILD_PYTHON_NATIVE_PACKAGE_SOURCE; 149.0-1: avoid dh_clean removing third_party/rust, drop firefox-l10n.js.
```
No downstream functional patches; all Debian-side changes are packaging/build-dep adjustments.

### Debian changelog (mobile-config-firefox-furios 5.4.0-1+furios0…)
FuriLabs section lists: `debian: initial packaging`, `circleci: add configs`, `UserAgentManager: adapt UAs for furios`, `prefs: adapt default prefs for furios`, `boot: adapt default pref overrides for furios` (Bardia Moshiri) and `css: fade out url bar input overflow`, `urlbar: show forward button if can't go back`, `urlbar: fix missing suggestions`, `home: make new tab page fit better on mobile` (Jesus). The rest (~300 lines) is the imported upstream pmOS history (Oliver Smith, Danny Colin, Peter Mack, Arnaud Ferraris, …).

### File lists
`dpkg -L firefox` (115 entries): `/etc/firefox/firefox.js`; `/usr/lib/firefox/{application.ini, browser/omni.ja, crashhelper, crashreporter, defaults/pref/channel-prefs.js, dependentlibs.list, firefox, firefox-bin→firefox, fonts/TwemojiMozilla.ttf, glxtest, gmp-clearkey/0.1/{libclearkey.so,manifest.json}, libgkcodecs.so, liblgpllibs.so, libmozavcodec.so, libmozavutil.so, libmozgtk.so, libmozinference.so, libmozsandbox.so, libmozsqlite3.so, libmozwayland.so, libxul.so, omni.ja, pingsender, platform.ini, v4l2test, vaapitest}`; `/usr/lib/firefox/browser/{chrome,defaults}→/usr/share/firefox/browser/...`; `/usr/lib/firefox/distribution→/usr/share/firefox/distribution`; `/usr/lib/mime/packages/firefox`; `/usr/lib/mozilla/extensions/{ec8030f7-…}`, `/usr/lib/mozilla/plugins`; `/usr/share/applications/firefox.desktop`; `/usr/share/bug/firefox/*`; `/usr/share/doc/firefox/{README.Debian,changelog.Debian.gz,copyright}`; `/usr/share/firefox/browser/chrome/icons/default/default{16,32,48,64,128}.png`; `/usr/share/firefox/browser/defaults/preferences/{debugger.js,firefox-branding.js,firefox.js (96 KB, 1450 lines, upstream defaults),vendor.js}`; `/usr/share/firefox/browser/defaults/syspref→/etc/firefox`; `/usr/share/firefox/distribution/searchplugins/common/debsearch.xml`; icons; lintian overrides; man page; `/usr/share/mozilla/extensions/{ec8030f7-…}`; `/usr/bin/firefox`.

`dpkg -L mobile-config-firefox-furios` (regular files): `/usr/lib/firefox/defaults/pref/mobile-config-prefs.js`, `/usr/lib/firefox/distribution/policies.json`, `/usr/lib/firefox/mobile-config-autoconfig.js`, `/usr/lib/mobile-config-firefox/{AboutMobile.sys.mjs, PrefManager.sys.mjs, StyleSheetManager.sys.mjs, TabCounter.sys.mjs, UserAgentManager.sys.mjs, boot.sys.mjs, chrome.manifest, aboutmobile/{aboutmobile.css, aboutmobile.js, index.html, locales/en-US/browser/aboutmobile/aboutmobile.ftl}, themes/esr/main.css, themes/release/{main.css, chrome/{private-browsing-indicator.css, tabmenu.css, urlbar.css}}, themes/shared/{main.css, chrome/{browser.css, findbar.css, popups.css, private-browsing-indicator.css, root.css, sidebar.css, tabcounter.css, tabmenu.css, urlbar.css}, content/{addons.css, config.css, home.css, license.css, logins.css, policies.css, preferences.css, protections.css, reader.css, rights.css, sidebar.css}}}`, `/usr/share/doc/mobile-config-firefox-furios/{changelog.Debian.gz,copyright}`, `/usr/share/metainfo/org.postmarketos.mobile_config_firefox.metainfo.xml`. **No symlinks to firefox-esr paths; no `/etc/firefox/*` files; no `autoconfig.js`/`firefox.cfg`.**

`dpkg -L firefoxpwa`: `/usr/bin/firefoxpwa`, `/usr/libexec/firefoxpwa-connector`, `/usr/lib/mozilla/native-messaging-hosts/firefoxpwa.json`, completions (bash/zsh/fish), `/usr/share/doc/firefoxpwa/README*.md`, icon `si.filips.FirefoxPWA.svg`, metainfo, `/usr/share/firefoxpwa/userchrome/runtime/_autoconfig.cfg`, `/usr/share/firefoxpwa/userchrome/profile/chrome/pwa/{content/{browser.css,preferences.css}, localization/{en-US,es,id,pt-BR,ru,sl,...}/pwa/*.ftl, ...}`.

`webext-ublock-origin-firefox` installs into `/usr/share/mozilla/extensions/{ec8030f7-c20a-464f-9b0e-13a3a9e97384}/uBlock0@raymondhill.net/` (system-share scope; present but disabled in the user profile in favour of the AMO version).

---

## 2. Binary build details (raw)

```
$ firefox --version        → Mozilla Firefox 151.0.4
$ file /usr/lib/firefox/firefox   → ELF 64-bit LSB pie executable, ARM aarch64, dynamically linked, interpreter /lib/ld-linux-aarch64.so.1, for GNU/Linux 3.7.0, BuildID[sha1]=38f4c42e…, stripped
$ file /usr/lib/firefox/libxul.so → ELF 64-bit LSB shared object, ARM aarch64, BuildID[sha1]=76979126…, stripped
```
`application.ini`: Vendor=Mozilla, Name=Firefox, RemotingName=firefox, Version=151.0.4, BuildID=20260608154138, SourceRepository=https://hg.mozilla.org/releases/mozilla-release, SourceStamp=c3ced093061480f46d51b9b7028ec647c6af5c14, ID={ec8030f7-c20a-464f-9b0e-13a3a9e97384}, [Gecko] Min/MaxVersion=151.0.4, EnableProfileMigrator=1, [Crash Reporter] Enabled=1 (ServerURL crash-reports.mozilla.com).
`platform.ini`: same BuildID/Milestone/SourceStamp.
`dependentlibs.list`: libmozsandbox.so, libgkcodecs.so, liblgpllibs.so, libmozsqlite3.so, libmozgtk.so, libmozwayland.so, libxul.so.

`readelf -d libxul.so | grep NEEDED`: libmozsandbox, libgkcodecs, liblgpllibs, libmozsqlite3, libmozgtk, libmozwayland, **libX11.so.6, libXcomposite.so.1, libXdamage.so.1, libXext.so.6, libXfixes.so.3, libXrandr.so.2, libX11-xcb.so.1, libxcb.so.1, libxcb-shm.so.0**, libasound.so.2, libc, ld-linux-aarch64, libffi.so.8, libplc4/libnspr4, libz, libm, libnss3/libnssutil3/libsmime3/libssl3, libfreetype.so.6, libfontconfig.so.1, libgtk-3/libgdk-3, libpango-1.0, libatk-1.0, libcairo-gobject/libcairo, libgdk_pixbuf-2.0, libgio/gobject/glib-2.0, libevent-2.1.so.7, libvpx.so.12, libdbus-1.so.3, libstdc++.so.6, libgcc_s.so.1. (No libEGL/libGL/libwayland-client NEEDED — these are dlopen'ed at runtime, so GLVND env steering applies.)

`strings libxul.so | grep '^MOZ_'`: only runtime env names (MOZ_APP_RESTART, MOZ_APP_SILENT_START, MOZ_CRASHREPORTER_*, MOZ_FORCE_QUIC_ON, MOZ_HEADLESS, MOZ_LAUNCHED_CHILD, MOZ_RESET_PROFILE_*, MOZ_SAFE_MODE_RESTART) — configure flags are not embedded in the ELF; they come from `omni.ja:chrome/toolkit/content/global/buildconfig.html` (see Key findings).

`/usr/lib/firefox/defaults/pref/`: `channel-prefs.js` (`app.update.channel="release"`), `mobile-config-prefs.js` (from mcf). `/usr/lib/firefox/browser/defaults/preferences/` → `/usr/share/firefox/browser/defaults/preferences/`: `debugger.js` (devtools debugger defaults), `firefox-branding.js` (official branding: update URLs, `app.update.interval=21600`, …), `firefox.js` (upstream browser defaults; selected lines: `browser.tabs.remote.separatePrivilegedContentProcess=true`, `browser.tabs.remote.separatePrivilegedMozillaWebContentProcess=true`, `security.sandbox.content.level=6`, `security.sandbox.socket.process.level=2`, `media.videocontrols.picture-in-picture.enabled=true`, `browser.tabs.remote.warmup.enabled=true`, `browser.tabs.remote.warmup.maxTabs=3`, `dom.ipc.processPrelaunch.enabled=true`), `vendor.js`:
```
pref("distribution.searchplugins.defaultLocale", "en-US");
pref("app.update.enabled", false, locked);
pref("devtools.webide.autoinstallADBHelper", false);
pref("devtools.webide.autoinstallFxdtAdapters", false);
pref("extensions.unsignedScopes", 12);
pref("spellchecker.dictionary_path", "/usr/share/hunspell");
```
`/etc/firefox/firefox.js` (Debian conffile): `extensions.update.enabled=true`, `intl.locale.requested=""`, `browser.shell.checkDefaultBrowser=false`, `media.gmp-gmpopenh264.enabled=false`, `browser.newtabpage.enhanced=false (sticky)`, `datareporting.healthreport.uploadEnabled=false`, `browser.urlbar.suggest.searches=false`.
`/usr/lib/firefox/distribution/` = `/usr/share/firefox/distribution/`: `policies.json` (mcf), `searchplugins/common/debsearch.xml` (Debian). No `distribution.ini`.

---

## 3. Launch configuration (raw)

`/usr/share/applications/firefox.desktop` (Debian stock):
```
[Desktop Entry]
Name=Firefox  Comment=Browse the World Wide Web  GenericName=Web Browser  X-GNOME-FullName=Firefox Web Browser
Exec=/usr/lib/firefox/firefox %u
Terminal=false  X-MultipleArgs=false  Type=Application  Icon=firefox  Categories=Network;WebBrowser;
MimeType=text/html;text/xml;application/xhtml+xml;application/xml;application/vnd.mozilla.xul+xml;application/rss+xml;application/rdf+xml;image/gif;image/jpeg;image/png;x-scheme-handler/http;x-scheme-handler/https;
StartupWMClass=firefox  StartupNotify=true
```
`~/.local/share/applications/`: 14x `FFPWA-<ULID>.desktop` (`Exec=/usr/bin/firefoxpwa site launch <ULID> --protocol %u`, `StartupWMClass=FFPWA-<ULID>`), plus other user application entries (not relevant).

`/etc/profile.d/zz-wayland.sh` (furios-quirks-wayland):
```sh
export QT_QPA_PLATFORM; QT_QPA_PLATFORM=wayland
export QT_WAYLAND_DISABLE_WINDOWDECORATION; QT_WAYLAND_DISABLE_WINDOWDECORATION=1
export MOZ_ENABLE_WAYLAND; MOZ_ENABLE_WAYLAND=1
export ELECTRON_OZONE_PLATFORM_HINT; ELECTRON_OZONE_PLATFORM_HINT=wayland
export QT_QUICK_CONTROLS_MOBILE; QT_QUICK_CONTROLS_MOBILE=true
export QT_SCALE_FACTOR_ROUNDING_POLICY; QT_SCALE_FACTOR_ROUNDING_POLICY=Round
```
`/etc/profile.d/zz-furios.sh` (furios-quirks-hybris-gl):
```sh
export EGL_PLATFORM=wayland
export COGL_DISABLE_MAPBUFFERRANGE=true
export GDK_GL=gles                      # Force gles on gdk
export WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1
# Force GLVND to use hybris EGL (hybris has no GBM platform; otherwise Mesa surfaceless/llvmpipe wins)
export __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/10_libhybris.json
export GST_GL_API=gles2
export GSK_RENDERER=gl
export MOZ_CRASHREPORTER_DISABLE=1      # Disable firefox crash reporter
export QTWEBENGINE_CHROMIUM_FLAGS="--disable-gpu"
```
`/etc/profile.d/zz-gles-shader-cache.sh`: prepends `libglesshadercache.so` to `LD_PRELOAD` for non-root users.
`/etc/profile.d/zz-gnome-vars.sh`: `XDG_CURRENT_DESKTOP=Phosh:GNOME`, `XDG_SESSION_DESKTOP=phosh`, `XDG_MENU_PREFIX=gnome-`.
`/etc/environment.d/90qt-a11y.conf`: `QT_ACCESSIBILITY=1`. `/usr/lib/environment.d/99-environment.conf → /etc/environment` (empty of relevance). No Firefox-relevant variables in `~/.config/environment.d/`.

`systemctl --user show-environment` (filtered): `QT_ACCESSIBILITY=1 EGL_PLATFORM=wayland ELECTRON_OZONE_PLATFORM_HINT=wayland GDK_GL=gles GSK_RENDERER=gl LD_PRELOAD=libglesshadercache.so MOZ_CRASHREPORTER_DISABLE=1 MOZ_ENABLE_WAYLAND=1 QT_QPA_PLATFORM=wayland QT_QUICK_CONTROLS_MOBILE=true QT_SCALE_FACTOR_ROUNDING_POLICY=Round QT_WAYLAND_DISABLE_WINDOWDECORATION=1 WAYLAND_DISPLAY=wayland-0 XDG_CURRENT_DESKTOP=Phosh:GNOME XDG_SESSION_CLASS=user XDG_SESSION_DESKTOP=phosh XDG_SESSION_TYPE=wayland __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/10_libhybris.json`.

Running Firefox processes: **none** (`pgrep -x firefox`, `pgrep -x firefox-bin`, `ps | grep -i firefox|FFPWA|libxul` all empty).


---

## 4. mobile-config-firefox-furios — full file contents

### `/usr/lib/firefox/defaults/pref/mobile-config-prefs.js` (9656 bytes)
```js
// Copyright 2022 Oliver Smith, Martijn Braam
// SPDX-License-Identifier: MPL-2.0

// Set up autoconfig (we use it to copy/update userChrome.css into profile dir)
pref('general.config.filename', "mobile-config-autoconfig.js");
pref('general.config.obscure_value', 0);
pref('general.config.sandbox_enabled', false);

// Enable touch density
pref('browser.uidensity', 2);

// Snap touches to nearest interactive elemetn
pref('ui.mouse.radius.bottommm', 2);
pref('ui.mouse.radius.enabled', true);
pref('ui.mouse.radius.leftmm', 4);
pref('ui.mouse.radius.rightmm', 4);
pref('ui.mouse.radius.topmm', 2);
pref('ui.touch.radius.bottommm', 2);
pref('ui.touch.radius.enabled', true);
pref('ui.touch.radius.leftmm', 4);
pref('ui.touch.radius.rightmm', 4);
pref('ui.touch.radius.topmm', 2);

// WebGL tweaks
pref('webgl.default-antialias', false);
pref('webgl.enable-debug-renderer-info', false);
pref('webgl.force-enabled', true);

pref('webgl.cgl.multithreaded', true);
pref('webgl.out-of-process.async-present', true);

pref('webgl.msaa-samples', 0);
pref('webgl.out-of-process.shmem-size', 1000000);
pref('webgl.power-preference-override', 2);

pref('gl.use-tls-is-current', 1);

// Improvements for touch gestures (zoom, etc)
pref('apz.gtk.pangesture.enabled', false);
pref('apz.one_touch_pinch.enabled', true);
pref('apz.content_response_timeout', 1000);
pref('apz.drag.enabled', false);
pref('apz.drag.touch.enabled', false);
pref('apz.enlarge_displayport_when_clipped', true);

// Responsiveness tweaks; prioritize user interaction
pref('content.max.deflected.tokens', 64);
pref('content.max.tokenizing.time', 10000);

// Temporary workaround: don't throttle offscreen animations. This fixes the
// animations in the app menu being slow. Should be fixed properly in the future.
pref('dom.animations.offscreen-throttling', false);

// Use lowp precision for blitting
pref('gfx.blithelper.precision', 0);

// More misc rendering performance tweaks
pref('gfx.canvas.accelerated.aa-stroke.enabled', true);
pref('gfx.canvas.accelerated.force-enabled', true);
pref('gfx.canvas.accelerated.max-surface-size', 2048);
pref('gfx.canvas.accelerated.stroke-to-fill-path', true);
pref('gfx.content.skia-font-cache-size', 16);

// WebRender tweaks
pref('gfx.webrender.all', true);
pref('gfx.webrender.blob-tile-size', 128);
pref('gfx.webrender.compositor', true);
pref('gfx.webrender.compositor.force-enabled', true);
pref('gfx.webrender.fallback.software', false);
pref('gfx.webrender.force-disabled', false);
pref('gfx.webrender.enabled', true);
pref('gfx.webrender.force-enabled', true);
pref('gfx.webrender.multithreading', true);
pref('gfx.webrender.prefer-robustness', false);
pref('gfx.webrender.low-quality-pinch-zoom', true);
pref('gfx.webrender.max-shared-surface-size', 2048);
pref('gfx.webrender.precache-shaders', true);
pref('gfx.webrender.allow-partial-present-buffer-age', false);
pref('gfx.webrender.program-binary-disk', true);
pref('gfx.webrender.scissored-cache-clears.enabled', true);
pref('gfx.webrender.scissored-cache-clears.force-enabled', true);
pref('gfx.will-change.ignore-opacity', true);
pref('gfx.webrender.batched-texture-uploads', true);
pref('gfx.webrender.enable-subpixel-aa', false);
pref('gfx.webrender.late-scenebuild-threshold', 2);
pref('gfx.webrender.svg-filter-effects.also-convert-css-filters', false);
pref('gfx.webrender.wait-gpu-finished.disabled', true);
pref('dom.animations.mainthread-synchronization-with-geometric-animations', false);
pref('layers.gpu-process.enabled', true);
pref('layers.offmainthreadcomposition.force-disabled', false);
pref('layers.force-shmem-tiles', true);
pref('layers.offmainthreadcomposition.frame-rate', 120);
pref('layout.scrollbars.always-layerize-track', false);

pref('gfx.display.max-frame-rate', 120);

pref('gfx.canvas.remote.max-spin-count', 30);
pref('gfx.device-reset.limit', 1000);
pref('gfx.font_rendering.ahem_antialias_none', true);
pref('gfx.text.subpixel-position.force-disabled', true);
pref('gfx.work-around-driver-bugs', false);

// Reuse stacking contexts
pref('layout.display-list.retain.sc', true);

pref('layout.lower_priority_refresh_driver_during_load', false);

// Don't throttle iframe layout calculations.
pref('layout.throttle_in_process_iframes', false);

// Disable backdrop-filter - it's usually used for blurs and is very slow right now.
pref('layout.css.backdrop-filter.enabled', false);

// CSS performance tweaks
pref('layout.css.report_errors', false);
pref('layout.css.stylo-local-work-queue.in-main-thread', 8);
pref('layout.css.stylo-local-work-queue.in-worker', 32);
pref('layout.css.stylo-threads', 4);
pref('layout.css.zoom.enabled', false);

// Framerate tweaks - these are very aggressive, but we want to prioritize responsiveness
pref('layout.extra-tick.minimum-ms', 1);
pref('layout.frame_rate', 0);
pref('layout.framevisibility.amountscrollbeforeupdatehorizontal', 0);
pref('layout.framevisibility.amountscrollbeforeupdatevertical', 0);
pref('layout.idle_period.required_quiescent_frames', 2);
pref('layout.idle_period.time_limit', 0);
pref('layout.keep_ticking_after_load_ms', 5000);
pref('idle_period.during_page_load.min', 2);
pref('idle_period.min', 1);
pref('nglayout.initialpaint.delay', 0);
pref('nglayout.initialpaint.delay_in_oopif', 0);
pref('timer.minimum_firing_delay_tolerance_ms', '1');
pref('timer.maximum_firing_delay_tolerance_ms', '2');

// Don't snap to pixels while scrolling, can feel jerky especially at >1x scale
pref('layout.scroll.disable-pixel-alignment', true);

// Fix icon coloring
pref('svg.context-properties.content.enabled', true);

// Disable caret browsing, can be confusing on mobile
pref('accessibility.browsewithcaret_shortcut.enabled', false);
pref('accessibility.typeaheadfind', false);
pref('accessibility.accesskeycausesactivation', false);
pref('accessibility.tabfocus', 0);
pref('accessibility.tabfocus_applies_to_xul', true);
pref('accessibility.typeaheadfind.flashBar', 0);

// Improve text editing experience
pref('editor.password.mask_delay', 1200);
pref('editor.word_select.delete_space_after_doubleclick_selection', true);

// Download without asking
pref('browser.download.folderList', 1);
pref('browser.download.useDownloadDir', true);

// Directly open PDFs
pref('browser.download.open_pdf_attachments_inline', true);
pref('pdfjs.handleOctetStream', true);

// Keep a couple processes alive to improve responsiveness
pref('dom.ipc.keepProcessesAlive.extension', 1);
pref('dom.ipc.keepProcessesAlive.web', 1);

// Allow webpush notifications to open stuff even if they take a bit to start up
pref('dom.serviceWorkers.disable_open_click_delay', 100000);

// Improve caret usability
pref('layout.accessiblecaret.caret_shown_when_long_tapping_on_empty_content', false);
pref('layout.accessiblecaret.extend_selection_for_phone_number', true);
pref('layout.accessiblecaret.script_change_update_mode', 1);

// Not super sure what these actually do; stole from Fennec
pref('image.cache.size', 1048576); // bytes
pref('media.video-queue.default-size', 3);
pref('media.video-queue.send-to-compositor-size', 1);
pref('network.http.http2.default-hpack-buffer', 4096);
pref('network.http.http2.push-allowance', 32768);
pref('network.http.keep-alive.timeout', 109);
pref('network.tickle-wifi.enabled', true);

// Restart the GPU process when it crashes instead of giving up the ghost
pref('layers.gpu-process.max_restarts', 64);
pref('layers.gpu-process.stable.frame-threshold', 1);
pref('layers.gpu-process.stable.min-uptime-ms', 1);

// Correctly calculate vsync rate even if idle -- fixes hitch when interacting after a few seconds
pref('widget.wayland.vsync.keep-firing-at-idle', true);

// Disable pointer lock API, causes crash if no mouse is connected
pref('full-screen-api.pointer-lock.enabled', false);
pref('dom.pointer-lock.enabled', false);
pref('widget.gtk.grab-pointer', 0);
pref('widget.disable-swipe-tracker', true);

// Self explanatory
pref('browser.tabs.unloadOnLowMemory', true);
pref('dom.maxHardwareConcurrency', 16);
pref('dom.min_timeout_value', 2);
pref('dom.ipc.processPrelaunch.lowmem_mb', 1024);
pref('nglayout.enable_drag_images', false);

// Don't put things in the selection clipboard - can end up making the clipboard unusable
pref('clipboard.autocopy', false);

// Disable screen sharing, not supported yet
pref('media.getusermedia.screensharing.enabled', false);

// Stop complaining about speech-dispatcher
pref('media.webspeech.synth.dont_notify_on_error', true);
pref('narrate.enabled', false);
pref('messaging-system.askForFeedback', false);

// Disable middle mouse button in case it gets accidentally triggered
pref('middlemouse.paste', false);
pref('middlemouse.scrollbarPosition', false);
pref('network.captive-portal-service.enabled', false);
pref('network.connectivity-service.enabled', false);

// Prioritize things we need to render the page
pref('network.fetchpriority.enabled', true);
pref('network.http.speculative-parallel-limit', 0);
pref('page_load.deprioritization_period', 1);

// Use new bounding box calculation. Need to benchmark this.
pref('svg.new-getBBox.enabled', true);

// If the user puts a finger down on an element and we think the user
// might be executing a pan gesture, how long do we wait before
// tentatively deciding the gesture is actually a tap and activating
// the target element?
pref('ui.touch_activation.delay_ms', 15);

// If the user has clicked an element, how long do we keep the
// :active state before it is cleared by the mouse sequences
// fired after a touchstart/touchend.
pref('ui.touch_activation.duration_ms', 1);

// Disable rounded bottom window corners
pref("widget.gtk.rounded-bottom-corners.enabled", false);
```

### `/usr/lib/firefox/mobile-config-autoconfig.js` (4357 bytes) — logic summary with key code
```js
const { AppConstants } = ChromeUtils.importESModule("resource://gre/modules/AppConstants.sys.mjs");
const IS_ESM_READY = parseInt(AppConstants.MOZ_APP_VERSION, 10) >= 128;
const { FileUtils } = IS_ESM_READY ? ChromeUtils.importESModule("resource://gre/modules/FileUtils.sys.mjs") : Cu.import("resource://gre/modules/FileUtils.jsm");
// chrome_dir_init(): ProfD/chrome created if missing
// log_init(): opens ProfD/chrome/mobile-config-firefox.log (WRONLY|CREATE|APPEND)
// delete_old_mcf_files(): removes userChrome.css/userContent.css containing the old "DO NOT EDIT THE COPY..." marker
chrome_dir_init(); log_init();
try {
    delete_old_mcf_files();
    // Firefox is caching some files to make the startup time faster. We need to
    // clear the startup cache for the changes in boot.sys.mjs to take effect.
    // TODO: - Find a solution to only trigger a cache clearing when the source files have changed.
    Services.appinfo.invalidateCachesOnRestart();
    const chromeManifest = new FileUtils.File("/usr/lib/mobile-config-firefox/chrome.manifest");
    if (chromeManifest.exists()) {
        Components.manager.QueryInterface(Ci.nsIComponentRegistrar).autoRegister(chromeManifest);
        ChromeUtils.importESModule('chrome://mobileconfigfirefox/content/boot.sys.mjs');
    }
} catch(e) { log("mobile-config-autoconfig failed: " + e); Cu.reportError(`Mobile Config Firefox: ${e}`); }
g_logFileStream.close();
```

### `/usr/lib/mobile-config-firefox/chrome.manifest`
```
content mobileconfigfirefox ./
resource aboutmobile ./aboutmobile
```

### `boot.sys.mjs` — structure
Imports PrefManager, UserAgentManager, StyleSheetManager, AboutMobile, TabCounter; `set_default_preferences()` (list in Key findings); `register_about_mobile()` registers `@mozilla.org/network/protocol/about;1?what=mobile` (classID `{6cb98913-a163-482c-9622-4faedc0e923f}`, flags ALLOW_SCRIPT | IS_SECURE_CHROME_UI); `register_fluent_sources()` adds `resource://aboutmobile/locales/{locale}/` L10nFileSource; `main()` runs all of these in try/catch (errors only `console.log`'d).

### `PrefManager.sys.mjs`
`defaultPref(name, value)` → `Services.prefs.getDefaultBranch(null).set{String,Int,Bool}Pref`; `pref()`/`getPref()` reference an undefined `getPrefBranch()`/`gIsUTF8` (dead code paths, would throw and be caught).

### `StyleSheetManager.sys.mjs`
```js
sss.loadAndRegisterSheet(newURI("chrome://mobileconfigfirefox/content/themes/shared/main.css"), USER_SHEET);
channelStyleURI = AppConstants.IS_ESR ? ".../themes/esr/main.css" : ".../themes/release/main.css";
sss.loadAndRegisterSheet(channelStyleURI, USER_SHEET);
```

### `UserAgentManager.sys.mjs` (FuriLabs-adapted)
```js
APP_VERSION = `${major}.0`
UA_FIREFOX_DESKTOP = `Mozilla/5.0 (X11; Linux x86_64; Mobile; rv:${APP_VERSION}) Gecko/20100101 Firefox/${APP_VERSION}`
UA_FIREFOX_ANDROID = `Mozilla/5.0 (Android 15; Mobile; rv:${APP_VERSION}) Gecko/${APP_VERSION} Firefox/${APP_VERSION}`
UA_CHROME_ANDROID  = "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/149.0.7827.115 Mobile Safari/537.36"
UA_CHROME_CHROMEOS = "Mozilla/5.0 (X11; CrOS aarch64 16640.57.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.7778.250 Safari/537.36"
PrefManager.defaultPref('general.useragent.override', UA_FIREFOX_ANDROID);
rules (first match wins, applied in http-on-modify-request):
  accounts.google.com → DESKTOP; drive.google.com → CHROME_ANDROID; google.<tld>/maps, maps.google.<tld> → DESKTOP;
  accounts.firefox.com → DESKTOP; addons.mozilla.org → DESKTOP; (m.)youtube.com → FIREFOX_ANDROID;
  (www.)netflix.com → CHROME_CHROMEOS; (www.)google.* → CHROME_ANDROID
```

### `TabCounter.sys.mjs`
Observes `domwindowopened`; for `browser.xhtml` sets `--tab-count` CSS custom property on `documentElement` to `gBrowser.tabs.length` (or `∞` >99) on TabOpen/TabClose.

### `/usr/lib/firefox/distribution/policies.json` (4449 bytes; search-engine removal list abbreviated)
```json
{ "policies": {
    "DisableFirefoxScreenshots": true, "DisableFirefoxStudies": true, "DisableTelemetry": true, "DisablePocket": true,
    "NoDefaultBookmarks": true, "OverrideFirstRunPage": "", "OverridePostUpdatePage": "",
    "Homepage": { "URL": "about:home", "Locked": false, "StartPage": "homepage" },
    "FirefoxHome": { "Search": true, "TopSites": false, "Highlights": false, "Pocket": false, "Snippets": false, "Locked": false },
    "SearchEngines": { "Default": "DuckDuckGo", "Remove": [ "1&1 Suche", "Allegro", "Amazon.*" (12 locales), "Bing", "Ecosia", "eBay", "Qwant", "Qwant Junior", "Yandex", "Yandex (Cyrillic-script name)", "百度", "네이버", ... ~100 regional engines ] },
    "Preferences": { "dom.private-attribution.submission.enabled": { "Value": false, "Status": "locked" } },
    "UserMessaging": { "WhatsNew": false, "ExtensionRecommendations": false, "FeatureRecommendations": false, "UrlbarInterventions": false, "SkipOnboarding": false },
    "ExtensionSettings": { "uBlock0@raymondhill.net": { "installation_mode": "normal_installed", "install_url": "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi", "default_area": "menupanel" } }
} }
```

### Themes (CSS) — registered as user sheets; totals 42 KB
`themes/shared/main.css` imports chrome: browser, findbar, popups, private-browsing-indicator, root, sidebar, tabcounter, tabmenu, urlbar; content: addons, config, home, license, logins, policies, preferences, protections, reader, rights, sidebar. `themes/release/main.css` imports release/chrome: private-browsing-indicator, tabmenu, urlbar. `themes/esr/main.css` is empty (header only).

Key chrome rules (all gated on `@media (max-width: 700px)` unless noted):
- `root.css`: `:root { min-width: 300px !important; }`
- `browser.css`: `#browser { order: -1 !important }` when `not (-moz-pref("mcf.toolbar.positionOnTop"))` → **nav bar moved to bottom**; hides `#nav-bar[inFullscreen]`, `#TabsToolbar[inFullscreen]`, `.titlebar-buttonbox-container`.
- `urlbar.css` (shared & release nearly identical; release adds vertical-tabs suggestion width fix): `#urlbar-container { min-width:150px; flex-shrink:1 }`; hides `#forward-button, #home-button, #customizableui-special-spring1/2, #library-button, #sidebar-button, #fxa-toolbar-menu-button`; shows forward when back disabled; `#urlbar-input { font-size: 9pt; mask-image: linear-gradient(to right, black 90%, transparent) }`; hides `#translations-button`, `#identity-permission-box`, `#tracking-protection-icon-container` (unless `mfc.urlbar.showTrustButton`), identity/trust labels; on focus hides identity/reader/page-action/go buttons; `#urlbar[breakout][breakout-extend] { left:11vw; width:80vw; bottom:0; z-index:5 }` (top:0 when bottom toolbar); `.urlbarView { position:fixed; inset:84px 0 0 0 / 0 0 84px 0 }` (full-screen results); hides `#PersonalToolbar`; `--bookmarks-toolbar-overlapping-browser-height: 0`; `vbox.urlbarView` fixed `bottom:82px`, results `flex-direction: column-reverse`; hides Amazon one-off buttons; `#navigator-toolbox { z-index: 9999 }` (ungated).
- `tabmenu.css` (release): `#tabbrowser-tabs { --tab-min-width-pref: calc(100vw - 71px) }` (single full-width tab), `#TabsToolbar { padding-right: 7px }`, hides `hbox.private-browsing-indicator-with-label`, `#firefox-view-button`, titlebar spacers; when `not mcf.tabs.showFocusedTabOnly.enabled` → tabs 75–150px; optional close buttons via `mcf.tabs.alwaysShowCloseButton`; all-tabs arrow points up when toolbar at bottom and no tab counter; hides `#scrollbutton-up/down`, `#allTabsMenu-searchTabs`, `#allTabsMenu-tabsSeparator`. (shared variant has `calc(100vw - 86px)` / `-102px` for uidensity=touch.)
- `tabcounter.css`: when `mcf.toolbar.tabCounter.enabled` and not vertical tabs: `#alltabs-button` shown, its icon collapsed, `::before { content: var(--tab-count, "0") }` styled as a bordered badge (Firefox-Android-like); vertical-tabs variant does the same on `#sidebar-button` (with ESR-140 fallbacks).
- `popups.css`: `.popup-notification-panel { margin-top: -100vh }` (bottom toolbar); `panel { contain: strict; margin:0 }`; `panel, panel > box.panel-viewcontainer { width: 100vw; min/max-height: calc(100vh - 88px) }`; panelview flex tweaks (`align-content: flex-end` when bottom); `.dialogFrame { max-width:100% }`; hides panels while urlbar is breakout-extended; ungated: hides `#appMenu-extensions-themes-button, #appMenu-passwords-button, #appMenu-help-button2(+sep), #appMenu-more-button2, #appMenu-report-broken-site-button` unless `mcf.appmenu.showAllEntries`; hides context items `#context-inspect-a11y, #context-savelinktopocket, #context-searchselect, #context-sendlinktodevice, #context-viewpartialsource-selection, #context-sep-selectall, #frame-sep, #overflowMenu-customize-button`, and `#context-inspect` unless `mcf.contextmenu.showInspector`; `menupopup { width/min/max-width: max-content; block-size: max-content }`; `browser.webextension-popup-browser { background: transparent; min-height:40vh; max-height:80vh }`; `.webextension-popup-browser, .webextension-popup-stack { max-width:100vw; width:100%; overflow-x: scroll }`.
- `findbar.css`: findbar container 30px flex-wrap, textbox 100%, hides highlight/case/whole-word/status/diacritics controls.
- `sidebar.css`: optional close buttons; in portrait ≤720px hides `#sidebar-main:not([sidebar-launcher-expanded])`.
- `private-browsing-indicator.css`: 10px private-browsing icon overlaid on the tab-counter badge in private windows.
Content sheets (via `@-moz-document`): `home.css` (about:home/newtab/blank full-width search, sticky search, hide top-sites padding), `preferences.css` (hide policies hint, fxa promos; `--page-main-content-width: calc(100vw - 60px)`), `addons.css`, `config.css` (about:config column layout ≤644px, 12px rows ≤500px), `protections.css` (hide Android/iOS ad, reflow cards ≤800px), `reader.css` (fixed 74px toolbar ≤800px), `sidebar.css` (50px category sidebar on about:preferences/addons/policies), `logins.css`, `license.css`, `policies.css`, `rights.css`.

### about:mobile
`aboutmobile/index.html` + `aboutmobile.js` + `aboutmobile.ftl`: toggles for `mcf.tabs.alwaysShowCloseButton`, `mcf.toolbar.tabCounter.enabled`, `mcf.toolbar.positionOnTop`, `mcf.appmenu.showAllEntries`, `mfc.urlbar.showTrustButton`, `browser.urlbar.trimHttps`, `extensions.unifiedExtensions.button.always_visible`, `mcf.tabs.showFocusedTabOnly.enabled`, `sidebar.verticalTabs`, `sidebar.position_start`, `app.shield.optoutstudies.enabled`, `toolkit.telemetry.enabled`, `media.videocontrols.picture-in-picture.enabled`, `mcf.contextmenu.showInspector`, `browser.ipProtection.enabled`. JS sets prefs via `Services.prefs.set*Pref` on click (user branch). CSP `default-src chrome:`.

### Metainfo
`org.postmarketos.mobile_config_firefox.metainfo.xml`: id `org.postmarketos.mobile_config_firefox`, extends `org.mozilla.firefox`, requires `display_length >= 360`, supports keyboard/pointing/touch, MPL-2.0; docs at docs.postmarketos.org/mobile-config-firefox.

---

## 5. firefoxpwa (raw)
- `firefoxpwa --version` → 2.20.1; `dpkg -S /usr/bin/firefoxpwa` → firefoxpwa. `/usr/libexec/firefoxpwa-connector` (16.5 MB) present.
- `/usr/lib/mozilla/native-messaging-hosts/firefoxpwa.json`:
```json
{ "name": "firefoxpwa", "description": "The native part of the PWAsForFirefox project", "path": "/usr/libexec/firefoxpwa-connector", "type": "stdio", "allowed_extensions": [ "firefoxpwa@filips.si" ] }
```
- `/usr/share/firefoxpwa/userchrome/runtime/_autoconfig.cfg` (copied into the runtime):
```js
// Register chrome manifest to load chrome modifications
const cmanifest = Services.dirsvc.get('UChrm', Ci.nsIFile); cmanifest.append('pwa'); cmanifest.append('chrome.manifest');
Components.manager.QueryInterface(Ci.nsIComponentRegistrar).autoRegister(cmanifest);
try { ChromeUtils.importESModule('resource://pwa/boot.sys.mjs'); } catch (error) { Cu.reportError(error); }
try { ChromeUtils.importESModule('resource://user/boot.sys.mjs'); } catch (_) {}
```
- `~/.local/share/firefoxpwa/`: `config.json` (26 KB), `firefoxpwa.log`, `profiles/` (13 dirs, 4.9 GB), `runtime/` (632 MB): Firefox **160.0.1** (BuildID 20261116130455, mozilla-release) with `defaults/pref/autoconfig.js` (`general.config.filename='_autoconfig.cfg'; obscure_value 0; sandbox_enabled false`), `channel-prefs.js` (release), `distribution/distribution.ini` only, `gfxtest`, bundled NSS/NSPR, `libonnxruntime.so`, `firefox.sig`/`firefox-bin.sig`.
- `config.json` → `config: {always_patch: false, runtime_enable_wayland: false, runtime_use_xinput2: false, runtime_use_portals: false, use_linked_runtime: false}`; 0 extra arguments/variables; 15 sites; 13 profiles (12 with 1 site, 1 with 3).
- Each PWA profile has `chrome/pwa/{chrome.manifest, boot.sys.mjs, chrome.sys.mjs, utils/, content/, localization/, icons/}` (some also `chrome/user/`). Any mcf prefs in PWA profiles come only from a per-profile `user.js`, as the runtime does not load mcf.

---

## 6. Profile-level config (non-personal)
See Key findings → "Profile-level state on the audited device". Generic shape of `profiles.ini`:
```
[Install<hash>] Default=<profile>.default-release Locked=1
[Profile1] Name=default IsRelative=1 Path=<profile>.default Default=1
[Profile0] Name=default-release IsRelative=1 Path=<profile>.default-release StoreID=<id> ShowSelector=0
[General] StartWithLastProfile=1 Version=2
(further user profiles omitted)
```
`installs.ini`: `[<hash>] Default=<profile>.default-release Locked=1`. `Profile Groups/` holds SQLite stores (profile-groups feature). No `startupCache/` dir in default-release (consistent with per-launch invalidation). No `mobile-config-firefox.log` anywhere.

---

## 7. Hardware acceleration (static)
- `/dev/dri`: `card0` (crw-rw----+ root:video, 226,0) → `platform-14000000.dispsys_config-card`; **no renderD* node**. `/sys/class/drm`: card0, card0-DSI-1, card0-Writeback-1, card0-Writeback-2 (all "connected"); fb0 mode `U:720x1600p-0`.
- GPU node `/sys/class/misc/mali0`: `DRIVER=mali`, `OF_COMPATIBLE=mediatek,mali / arm,mali-valhall` (Mali-G68 in Dimensity 900). Access via Android blobs through libhybris `0.0.5.53-1+furios2`, `android-system-gsi-32 12.1.0`.
- GLVND ICDs: `10_libhybris.json` → `libEGL_libhybris.so.0`; `50_mesa.json` → `libEGL_mesa.so.0` (Mesa 26.1.6: libegl-mesa0, libgbm1, libgl1-mesa-dri (dril stub only), mesa-libgallium, mesa-vulkan-drivers, libglx-mesa0). `libhybris-vulkan` also installed.
- VA-API: libva 2.24.1 present; drivers only d3d12/nouveau/r600/radeonsi/virtio_gpu → **no usable VA driver**. ffmpeg 9.0.2 (`libavcodec63`) and 8.1.2 (`libavcodec62`) installed. `gstreamer1.0-droid`, `libmedia1` (droidmedia) exist for GStreamer only.
- Helpers in GRE: `glxtest`, `vaapitest`, `v4l2test` all present (Firefox runs glxtest/vaapitest at startup to populate gfx info).
- `MOZ_LOG` not set anywhere.

---

## 8. FuriLabs tweaks / related packages
- Firefox-related FuriLabs packages: `mobile-config-firefox-furios` (replaces `furios-firefox-tweaks`), `furios-quirks-wayland` (zz-wayland.sh), `furios-quirks-hybris-gl` (zz-furios.sh, zz-gles-shader-cache.sh), `libfurios-workarounds` (`libglesshadercache.so`), `furios-default-settings` (gschema override with `favorites` incl. `firefox.desktop`). No other `/usr/share/furios*`, `/usr/lib/furios*`, `/etc/furios*` content references firefox.
- Desktop stack: phosh 0.58.0 (furios), phoc 0.58.0 (furios, wlroots 0.17.4 furios), phosh-mobile-settings 0.57, phosh-mobile-tweaks, phosh-osk-stevia 0.57, squeekboard 1.43.1, feedbackd 0.8.9, gnome-settings-daemon 51, mutter 51 (furios), gtk3 3.24.52 (furios), gtk4 4.24 (furios), libadwaita (via gnome 51).
- Portals: `xdg-desktop-portal 1.22.1`, `xdg-desktop-portal-gtk 1.15.3`, `xdg-desktop-portal-phosh 0.57.0`; `/usr/share/xdg-desktop-portal/portals/{gnome-keyring, gtk, phosh-shell, phosh, phrosh}.portal`; `phosh-portals.conf`: `default=phrosh;phosh;gtk;`, Access=phosh-shell, Background/Clipboard/GlobalShortcuts/InputCapture/RemoteDesktop/Usb=none, ScreenCast=wlr, Screenshot=gtk;wlr, Secret=gnome-keyring. (`gnome-portals.conf`: default=gnome;gtk, Secret=oo7-portal;gnome-keyring.) Firefox is told `widget.use-xdg-desktop-portal.file-picker=1` by mcf.
- Audio/geo/secrets: pipewire 1.6.9 (+pipewire-pulse, pipewire-config-droid, gstreamer1.0-pipewire), pulseaudio 17.0 (furios) + pulseaudio-modules-droid-modern, geoclue-2.0 2.7.1 (furios), gnome-keyring 51.1, libsecret 0.21.7 (furios).
- Other browsers: other user-installed browsers may own the `x-www-browser` alternative; `org.lineageos.jelly` (Android browser via Andromeda) also appears as a desktop entry.

---

## 9. Baseline resource snapshot
Not collected: Firefox and all firefoxpwa runtimes were **not running** at audit time. System state: `uptime 18:31`, load 4.75/4.58/4.44, `free -m`: total 7669, used 5104, free 600, buff/cache 2503, available 2564; swap 11482 total / 3261 used. Tools: `ps`, `top` available; `smem`, `htop` not installed.
