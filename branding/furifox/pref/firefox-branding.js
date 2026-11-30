/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Furifox branding prefs. Updates come from the FuriOS package manager
// (the updater is disabled at build time), so there are no update URLs.
pref("startup.homepage_override_url", "");
pref("startup.homepage_welcome_url", "");
pref("startup.homepage_welcome_url.additional", "");
pref("app.update.url.manual", "");
pref("app.update.url.details", "");
// Number of usages of the web console.
// If this is less than 5, then pasting code into the web console is disabled
pref("devtools.selfxss.count", 5);

// ===== Furifox default prefs: generated from config/prefs/furifox.js =====

// Furifox default preferences (FuriOS / FuriPhone FLX1s and FLX1s+, Phosh/Wayland, hybris Mali-G68).
// Shipped as *default* prefs: branding/tools/render-branding.py appends this file to the branding's
// pref/firefox-branding.js -> omni.ja browser/defaults/preferences/firefox-branding.js, read after
// firefox.js (reverse alphabetical order), so it overrides Firefox's defaults while every value
// can still be overridden by the user's prefs.js / user.js. Nothing here is locked.
//
// Provenance of each block is marked:
//   [mcf]      inherited from mobile-config-firefox-furios 5.4.0 (docs/research/firefox-audit-raw.md §4)
//   [furifox]  our own setting
//   [measure]  hypothesis — must be confirmed by bench/ before it stays (no performance claims
//              without measurements; results in docs/MEASUREMENTS.md).
// Deliberately NOT inherited from mcf (D15 in docs/DECISIONS.md):
//   layout.frame_rate=0, gfx.display.max-frame-rate=120, layers.offmainthreadcomposition.frame-rate=120
//     (panel is 90 Hz; targetFrameRate 60 was observed; forcing 120 only burns CPU — see baseline
//     ~1.48 cores on a loaded page),
//   widget.wayland.vsync.keep-firing-at-idle=true (keeps the vsync source alive while idle),
//   gfx.webrender.* / layers.gpu-process.* / webgl.cgl.* (dead or default-on in 161; the GPU process
//     is blocked on this stack anyway — no zwp_linux_dmabuf_v1),
//   gfx.work-around-driver-bugs=false (hybris Mali needs the workarounds),
//   the autoconfig invalidateCachesOnRestart() call (startup-cache thrown away each launch),
//   general.useragent.override (UA spoofing is handled by a separate, opt-in component later).

// ---------------------------------------------------------------------------------------------
// Touch / mobile UI  [mcf]
// ---------------------------------------------------------------------------------------------
pref("browser.uidensity", 2);                          // touch density
pref("ui.mouse.radius.enabled", true);
pref("ui.mouse.radius.leftmm", 4);
pref("ui.mouse.radius.rightmm", 4);
pref("ui.mouse.radius.topmm", 2);
pref("ui.mouse.radius.bottommm", 2);
pref("ui.touch.radius.enabled", true);
pref("ui.touch.radius.leftmm", 4);
pref("ui.touch.radius.rightmm", 4);
pref("ui.touch.radius.topmm", 2);
pref("ui.touch.radius.bottommm", 2);
pref("ui.touch_activation.delay_ms", 15);
pref("ui.touch_activation.duration_ms", 1);
pref("apz.one_touch_pinch.enabled", true);
pref("apz.gtk.pangesture.enabled", false);
pref("apz.drag.enabled", false);
pref("apz.drag.touch.enabled", false);
pref("apz.enlarge_displayport_when_clipped", true);
pref("apz.content_response_timeout", 1000);
pref("layout.scroll.disable-pixel-alignment", true);  // smoother scrolling at scale 1.74
pref("layout.accessiblecaret.caret_shown_when_long_tapping_on_empty_content", false);
pref("layout.accessiblecaret.extend_selection_for_phone_number", true);
pref("layout.accessiblecaret.script_change_update_mode", 1);
pref("editor.password.mask_delay", 1200);
pref("editor.word_select.delete_space_after_doubleclick_selection", true);
pref("accessibility.browsewithcaret_shortcut.enabled", false);
pref("accessibility.typeaheadfind", false);
pref("accessibility.accesskeycausesactivation", false);
pref("accessibility.tabfocus", 0);
pref("accessibility.tabfocus_applies_to_xul", true);
pref("accessibility.typeaheadfind.flashBar", 0);
pref("svg.context-properties.content.enabled", true);  // icon colouring in userChrome
pref("widget.gtk.rounded-bottom-corners.enabled", false);
pref("widget.disable-swipe-tracker", true);
pref("nglayout.enable_drag_images", false);
pref("clipboard.autocopy", false);                     // no PRIMARY-selection clipboard on a phone
pref("middlemouse.paste", false);
pref("middlemouse.scrollbarPosition", false);
pref("full-screen-api.pointer-lock.enabled", false);   // crashes without a mouse
pref("dom.pointer-lock.enabled", false);
pref("widget.gtk.grab-pointer", 0);
pref("browser.tabs.inTitlebar", 1);                    // [furifox] no CSD double header under Phosh (furios-firefox-tweaks does the same)
pref("dom.w3c_touch_events.enabled", 1);               // [furifox] touch events always on (furios-firefox-tweaks)

// ---------------------------------------------------------------------------------------------
// Downloads / PDF  [mcf]
// ---------------------------------------------------------------------------------------------
pref("browser.download.folderList", 1);
pref("browser.download.useDownloadDir", true);
pref("browser.download.open_pdf_attachments_inline", true);
pref("pdfjs.handleOctetStream", true);

// ---------------------------------------------------------------------------------------------
// Memory / processes  [mcf] + [measure]
// ---------------------------------------------------------------------------------------------
pref("browser.tabs.unloadOnLowMemory", true);
pref("dom.ipc.processPrelaunch.lowmem_mb", 1024);
pref("dom.ipc.keepProcessesAlive.web", 1);             // [measure] baseline tree = 14 processes / 1.9 GiB RSS
pref("dom.ipc.keepProcessesAlive.extension", 1);
pref("dom.maxHardwareConcurrency", 8);                 // [furifox] MT6877 has 8 cores (mcf said 16)
pref("image.cache.size", 1048576);                     // [measure]
pref("gfx.content.skia-font-cache-size", 16);          // [measure]
pref("layout.css.stylo-threads", 4);                   // [measure] 2×A78 + 6×A55

// ---------------------------------------------------------------------------------------------
// Scheduling / responsiveness  [mcf] [measure] — keep until bench shows otherwise
// ---------------------------------------------------------------------------------------------
pref("dom.min_timeout_value", 2);
pref("nglayout.initialpaint.delay", 0);
pref("nglayout.initialpaint.delay_in_oopif", 0);
pref("layout.keep_ticking_after_load_ms", 5000);
pref("network.fetchpriority.enabled", true);
pref("network.http.speculative-parallel-limit", 0);    // [measure] saves radio/battery, may cost first-click latency
pref("page_load.deprioritization_period", 1);
pref("dom.animations.offscreen-throttling", false);    // [measure] mcf claims it fixes jank; verify
pref("dom.serviceWorkers.disable_open_click_delay", 100000);

// ---------------------------------------------------------------------------------------------
// Graphics  [furifox]
// WebRender HW on hybris Mali works out of the box (baseline FF151). GPU process / native
// compositor are impossible on this stack (no zwp_linux_dmabuf_v1, no EGL dma-buf import) — do not
// force them. Canvas acceleration: mcf forces it; keep as [measure] since it goes through the same
// in-process GL.
// ---------------------------------------------------------------------------------------------
pref("gfx.canvas.accelerated", true);                  // [measure]
pref("gfx.canvas.accelerated.max-surface-size", 2048); // [mcf]
pref("gfx.webrender.low-quality-pinch-zoom", true);    // [mcf] cheaper pinch zoom
pref("gfx.webrender.program-binary-disk", true);       // [mcf] shader cache on disk (first-start time)
pref("gfx.webrender.precache-shaders", true);          // [measure] +startup time vs -first-paint jank
// Texture uploads straight from client memory (glTexSubImage2D) instead of through a pixel buffer
// object. On the hybris Mali-G68 blob the PBO path costs a CPU memcpy into the PBO in WebRender plus
// a second, slow memcpy PBO -> texture in the driver's mali-utility-worker threads (roughly fixed
// cost per upload, likely uncached PBO reads). Measured 2026-11-29 (n=2-3, same frames/drops; see
// "PBO vs immediate texture uploads" in docs/MEASUREMENTS.md): HW video whole tree 720p30
// 0.81->0.47, 1080p30 0.85->0.55, 1080p60 1.37->0.84, 2160p30 1.07->0.80 cores; scroll feed
// 1.22->1.16 cores, frame pacing unchanged.
pref("gfx.webrender.pbo-uploads", false);              // [furifox][measured] D18
pref("webgl.force-enabled", true);                     // [mcf] GLES 3.2 blob is not on the allowlist
pref("webgl.enable-debug-renderer-info", false);
pref("webgl.default-antialias", false);
pref("webgl.msaa-samples", 0);
pref("webgl.power-preference-override", 2);

// ---------------------------------------------------------------------------------------------
// Media / hardware video decoding  [furifox]  (ADR-0002, ADR-0003)
// H.264, HEVC, VP9, VP8 decode in hardware through Furifox's own MtkV4l2 PDM in the RDD process
// (patches/firefox/20-media, media.mtk-v4l2.enabled defaults to true in StaticPrefList); AV1 has
// no HW decoder → dav1d (ffvpx). The PDM does not depend on gfx's HARDWARE_VIDEO_DECODING
// feature, so media.hardware-video-decoding.force-enabled is deliberately NOT set: forcing it
// would only switch on FFmpeg's DMABuf path, which cannot work on this stack (no dma-buf import).
// ---------------------------------------------------------------------------------------------
pref("media.ffmpeg.vaapi.enabled", false);             // no VA-API on this SoC
pref("media.ffvpx.enabled", true);                     // AV1/VP9 software fallback stays in-tree
pref("media.hevc.enabled", true);                      // bool in 161 (StaticPrefList); HEVC HW is available, no software HEVC shipped
// [mcf] queue of software-decoded frames (hardware decoding uses hw-accel-size below).
pref("media.video-queue.default-size", 3);
// [furifox][measured] Every decoded frame goes to the compositor with its timestamp (Firefox's Linux
// default 9999; mcf had Android's 1, which exists there only because SurfaceTexture holds one image),
// and the hardware decoder keeps 8 frames ahead (upstream 3). With 1 frame per transaction each frame
// change waits for a VideoSink timer in the content process: on a busy page (TikTok while scrolling)
// those timers run late and ready frames were discarded as late — 4.6-5.9 % frames dropped vs
// 0.4-1.4 % (n=2-3, 20 swipes in the TikTok web app). Cost: synthetic 1080p60 on an idle page drops
// ~1 % instead of ~0.5 %, CPU unchanged within noise ("video-queue in a real feed" in
// docs/MEASUREMENTS.md).
pref("media.video-queue.hw-accel-size", 8);
pref("media.getusermedia.screensharing.enabled", false); // [mcf] not supported on Phosh (no portal backend)
pref("media.webspeech.synth.dont_notify_on_error", true);
pref("narrate.enabled", false);
pref("media.videocontrols.picture-in-picture.enabled", false); // [furifox] no PiP window management under Phosh; user can re-enable

// ---------------------------------------------------------------------------------------------
// Network  [mcf]
// ---------------------------------------------------------------------------------------------
pref("network.captive-portal-service.enabled", false); // FuriOS/NetworkManager handles captive portals
pref("network.connectivity-service.enabled", false);
pref("network.http.keep-alive.timeout", 109);
pref("network.tickle-wifi.enabled", true);

// ---------------------------------------------------------------------------------------------
// Distribution / housekeeping  [furifox]
// ---------------------------------------------------------------------------------------------
pref("app.update.enabled", false);                     // updates via the .deb
pref("app.update.auto", false);
pref("browser.shell.checkDefaultBrowser", false);
pref("messaging-system.askForFeedback", false);
// [furifox] D25: Furifox is not a Mozilla-official build: Glean/Telemetry pings are never uploaded
// (feature glean_disable_upload fakes success), so the "Furifox automatically sends some data"
// notice is untrue; and Mozilla's experiments/studies (Nimbus/Normandy) target Firefox — enrolling
// Furifox would flip prefs this build is tuned and measured with, remotely and per-user.
pref("datareporting.policy.dataSubmissionEnabled", false);
pref("app.shield.optoutstudies.enabled", false);
pref("app.normandy.enabled", false);
pref("spellchecker.dictionary_path", "/usr/share/hunspell");
// extensions.unsignedScopes is set by the build (--with-unsigned-addon-scopes=app,system, as in
// Debian's firefox): unsigned add-ons only from root-owned locations (install dir, system
// extension dirs, i.e. FuriOS webext-* packages); profile-installed add-ons stay signature-checked.
pref("widget.use-xdg-desktop-portal.file-picker", 1); // [furifox] GTK file chooser is unusable on a phone; portal is Phosh-native
pref("widget.use-xdg-desktop-portal.mime-handler", 1);
// [furifox] patch furios-1: while Phosh's screen shield is up (lock screen / blanked panel,
// org.gnome.ScreenSaver ActiveChanged) windows count as occluded like minimized ones: pages are
// hidden (video decode suspended, audio continues, rAF/timers throttled), compositing paused.
pref("widget.gtk.screen-shield-occlusion.enabled", true);
