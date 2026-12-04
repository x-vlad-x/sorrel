# Sorrel decisions

Decisions that shape Sorrel, in the order they were made. Longer ones have an ADR in `docs/adr/`.

Each entry gives the date, the decision, the reasoning (with measured numbers where they exist), the
alternatives that were considered and the current status. Measurement details are in
`docs/MEASUREMENTS.md`. Code comments refer to these entries by number (for example "D18").

## D1. Working notes outside the repository

- Date: 2026-11-28
- Decision: working notes are kept outside version control; they are not part of the repository.
- Status: accepted.

## D2. Research reports are versioned

- Date: 2026-11-28
- Decision: raw research reports are kept in the repository under `docs/research/`.
- Why: reproducibility, and so that others can reuse the findings.
- Alternatives: keeping them only in private notes.
- Status: accepted.

## D3. Patch layout by category

- Date: 2026-11-28
- Decision: Firefox patches are grouped by category under `patches/firefox/` (`00-build`, `10-gfx`,
  `20-media`, `30-mobile-ui`, `40-furios-integration`, `90-branding`), with a single `series` file
  giving the order.
- Why: hardware-specific code, mobile adaptation, general optimisations and branding stay separate,
  which keeps rebasing simple.
- Alternatives: one flat patch directory.
- Status: accepted.

## D4. Proprietary blobs stay out of the repository

- Date: 2026-11-28
- Decision: proprietary vendor binaries taken from the phone are analysed only in a temporary
  directory outside the repository and are never committed.
- Why: licensing.
- Alternatives: a git-ignored `hw/blobs` directory inside the repository.
- Status: accepted.

## D5. Cross-compilation on x86_64

- Date: 2026-11-28
- Decision: Sorrel is cross-compiled the way Mozilla does it: on x86_64 with the host's clang, lld and
  Rust, `--target=aarch64-linux-gnu` and `--with-sysroot` pointing at a Debian forky arm64 sysroot
  (`build/sysroot/`, created by `build/scripts/extract-sysroot.sh`). The result is packaged as a
  .deb named `sorrel`.
- Why: native build speed (minutes instead of 12–30 hours under qemu); this is also how Mozilla CI
  builds linux64-aarch64; the sysroot matches the glibc and GTK versions on the phone.
- Alternatives: (a) a Debian dpkg cross build — the control file lacks `:native` annotations;
  (b) a native build under qemu — too slow, and binfmt is already taken by Waydroid.
- Status: accepted.

## D6. Firefox source from the git mirror

- Date: 2026-11-28
- Decision: the Firefox source comes from the `mozilla-firefox/firefox` git mirror, as a partial clone
  (`--filter=blob:none`) in `src/firefox`, which is git-ignored.
- Why: upstream rebases and cherry-picks work through git; a tag for any version is available.
- Alternatives: hg mozilla-unified; release tarballs.
- Status: accepted.

## D7. Base on mozilla-release, currently 161

- Date: 2026-11-28
- Decision: Sorrel is based on **mozilla-release, currently branch 161** (tags
  `FIREFOX_RELEASE_161_BASE` and then `FIREFOX_161_0_RELEASE`), and follows release every four weeks.
  ESR 153 is the fallback, and patches are kept applicable to both. See ADR-0001
  (`docs/adr/0001-firefox-base.md`).
- Why: the project should not start from an outdated base; the upstream V4L2, WebRender and media work
  lands in release; Debian forky only provides ESR 153.
- Alternatives: ESR 153 (fewer rebases, but 8+ versions behind in graphics and media); 151, the version
  on the phone (already outdated).
- Status: provisionally accepted, to be reviewed after the first build.

## D8. Hardware video path: prove decoding first

- Date: 2026-11-28
- Decision (ADR-0002, `docs/adr/0002-hw-video-path.md`): Gate 0 is to prove that V4L2 decoding works
  from Linux userspace at all (at the time no path decoded). Then Option C (v4l2m2m with an mmap NV12
  copy, no DMABuf), then Option B (gralloc / `EGL_ANDROID_image_native_buffer` zero-copy). Option A
  (EGL dma-buf import) is rejected for hybris GLES: the extension is missing and calling it crashes with
  SIGSEGV. Vulkan dma-buf import is deferred. The fallback is a Codec2/droidmedia bridge (Option D).
- Why: probes on 2026-11-28 showed `VIDIOC_EXPBUF` returning ENOTTY, no
  `EGL_EXT_image_dma_buf_import` and no `zwp_linux_dmabuf_v1`, and that the decoder depends on the
  `vpud` daemon. See `docs/research/v4l2-codec-caps.md` and `docs/research/egl-gles-caps.md`.
- Alternatives: options A, B, C and D as above.
- Status: accepted; Option C was later replaced by D10.

## D9. Sorrel branding

- Date: 2026-11-28
- Decision: the Sorrel branding directory follows the layout of `browser/branding/unofficial`
  (Nightly) in release 161: `configure.sh` (`MOZ_APP_DISPLAYNAME=Sorrel`),
  `pref/firefox-branding.js`, `content/` (about images, `about-logo.svg`, `about-wordmark.svg`,
  `firefox-wordmark.svg`, `document_pdf.svg`, `aboutDialog.css`, `jar.mn`),
  `locales/en-US/brand.{ftl,properties}` and `default{16,22,24,32,48,64,128,256}.png`.
  `-brand-product-name` and `-vendor-short-name` must not be Firefox or Mozilla. The logo is the first
  iteration from `branding/design/`. The patch is `patches/firefox/90-branding/`.
- Why: Mozilla trademark policy; the structure was checked against upstream `jar.mn` and
  `branding-common.mozbuild`.
- Alternatives: official branding (not permitted).
- Status: accepted; the name, the vendor and the artwork are described in D30.

## D10. Own hardware decoder module (MtkV4l2 PDM)

- Date: 2026-11-29
- Decision (ADR-0003, `docs/adr/0003-mtk-v4l2-decoder.md`): hardware video decoding is a **dedicated
  PDM, `MtkV4l2`, in the RDD process**, not a patch to FFmpeg's v4l2m2m. A Gecko-independent core,
  `MtkV4l2Core`, handles V4L2 DMABUF buffers, legacy ION and NEON de-tiling from M21S to I420 directly
  into the shared-memory picture. The decoder opens the hardware in `AsyncCreateDecoder` (failure moves
  on to the next PDM); run-time errors become `DECODE_ERR` and fall back to software.
- Why: FFmpeg's v4l2m2m supports only MMAP and sits behind the DMABuf gate; a dedicated module means one
  CPU pass per frame and full control over errors and fallback; the core can be tested on the phone
  without Firefox (`tools/diag/mtkvdec-test/`).
- Alternatives: patching the system FFmpeg (LGPL, shared with other applications); a Codec2/droidmedia
  bridge.
- Status: accepted, implemented (`patches/firefox/20-media/0001-...`).

## D11. The parent process switches off UFO

- Date: 2026-11-29
- Decision: the **parent process** switches off UFO compression before launching RDD by running
  `posix_spawn("/usr/bin/setprop", "vendor.mtk.vdec.frame.layout.mode", "0")` with an empty environment,
  fds ≥ 3 closed, default signal handling and a 3 s timeout. It is controlled by the prefs
  `media.mtk-v4l2.enabled` and `media.mtk-v4l2.disable-ufo`. The value is not restored afterwards.
- Why: the property is global and non-persistent and needs no root; the RDD sandbox forbids exec;
  restoring it would race with other instances; UFO is only an optimisation, and other users of the VCU
  keep working without it.
- Alternatives: `dlopen` of libandroid-properties in the parent (pulls bionic/hybris into the browser
  process); a systemd unit in the .deb (ties the setting to the package, not the browser).
- Status: accepted.

## D12. ION access inside the RDD sandbox

- Date: 2026-11-29
- Decision: the RDD sandbox broker allows `/dev/ion` read-only **only** when an `mtk-vcodec-dec` device
  exists and the pref is on; seccomp allows exactly `ION_IOC_ALLOC` and `ION_IOC_SHARE`, and only if the
  broker grants `/dev/ion` (checked with `Access()` before the filter is installed). `ION_IOC_FREE` is
  not allowed: each buffer uses its own short-lived ION client, and `close()` releases the handle.
- Why: a security review found the first version of the rule unconditional; `ION_IOC_FREE` is a
  historical source of race bugs (CVE-2016-9120).
- Alternatives: allocating ION in the parent and passing dma-buf fds to RDD (better, but more code) —
  deferred at the time because the RDD process should ideally not reach vendor ION at all.
- Status: superseded by D17.

## D13. Default prefs as a second branding pref file

- Date: 2026-11-29
- Decision: the default prefs ship as a **second branding pref file**,
  `browser/branding/sorrel/pref/00-sorrel.js` (a copy of `config/prefs/sorrel.js`, generated by
  `branding/tools/render-branding.py`), which ends up as
  `omni.ja!/browser/defaults/preferences/00-sorrel.js`. The `00-` prefix makes it load last (files are
  read in reverse alphabetical order in `Preferences.cpp`), so it overrides `firefox.js`.
- Why: no patch to Firefox core, so no rebase risk; `$gre/defaults/pref/*.js` is read before
  `firefox.js` and cannot override it.
- Alternatives: `defaults/pref/` in the application directory (overridden by `firefox.js`); patching
  `browser/app/profile/firefox.js` (rebase risk).
- Status: accepted. Now `render-branding.py` appends `config/prefs/sorrel.js` to the branding's
  `pref/firefox-branding.js`, which is in the packager's manifest and is also read after `firefox.js`.

## D14. MOZ_APP_VENDOR stays Mozilla

- Date: 2026-11-29
- Decision: `MOZ_APP_VENDOR` remains `Mozilla`; only the application name, display name and branding
  change.
- Why: the vendor determines `~/.mozilla/native-messaging-hosts` (used by firefoxpwa, a planned
  sorrel-pwa-link and KeePassXC) and the profile root; `~/.mozilla/sorrel` is already separate from
  `~/.mozilla/firefox`. "Mozilla Sorrel" is visible only in `--version`.
- Alternatives: vendor `Sorrel`, which was expected to move everything to `~/.sorrel` and break
  native messaging.
- Status: superseded by D30, which found that native messaging does not depend on the vendor.

## D15. Remove unnecessary forced prefs

- Date: 2026-11-29
- Decision: two prefs inherited from mobile-config-firefox (mcf) are removed from `sorrel.js`
  (now `config/prefs/sorrel.js`): `media.hardware-video-decoding.force-enabled` (the MtkV4l2 PDM
  does not depend on the graphics gate, and forcing it would enable the non-working FFmpeg DMABuf
  path), and the duplicate
  `extensions.unsignedScopes=12`. Unsigned add-on scopes are set by the build instead, with
  `--with-unsigned-addon-scopes=app,system` as in Debian: unsigned add-ons are accepted only from
  root-owned directories used by `webext-*` packages, and add-ons in the profile are still
  signature-checked.
- Why: security is not traded for convenience; unnecessary forced prefs cause regressions; a single
  source of truth for add-on scopes.
- Alternatives: keep the prefs as in mcf.
- Status: accepted.

## D16. Mobile UI via unmodified mcf

- Date: 2026-11-29
- Decision: the mobile UI is **mobile-config-firefox (mcf), unmodified** (a package recommendation),
  loaded by the project's own autoconfig loader (then `sorrel-mobile-autoconfig.js` plus
  `defaults/pref/sorrel-autoconfig-prefs.js`, now `mobile-ui-autoconfig.js` and
  `mobile-ui-autoconfig-prefs.js`; shipped only in the .deb; sources in `config/autoconfig/`).
  After mcf has loaded, the loader sets `privacy.reduceTimerPrecision*` back to true and clears the
  startup cache only when the mcf files change. mcf's per-site user-agent rules are kept, because
  server-side user-agent sniffing cannot be solved in the engine.
- Why: maximum reuse — UI fixes for new Firefox versions arrive with mcf; the interface is familiar to
  existing users; reduced timer precision protects against side channels.
- Alternatives: forking mcf into `30-mobile-ui` patches (rebase load, divergence from FuriOS); no mobile
  UI (unusable on a phone).
- Status: superseded as the default by D26; mcf remains the fallback.

## D17. The parent allocates ION buffers

- Date: 2026-11-29
- Decision: **ION buffers are allocated by the parent process** over IPC,
  `PRDD::AllocateMtkIonBuffer(size) → FileDescriptor?`. The RDD sandbox is back to upstream.
- Why: following a security review, RDD has no access to vendor ION; an attacker in RDD can only send a
  single number, which is validated and limited (≤ 64 MiB per buffer, 256 buffers / 1 GiB per 10 s,
  at least 1 GiB MemAvailable kept). Measured: CPU use and test results unchanged.
- Alternatives: D12 (ION inside RDD through broker and seccomp).
- Status: accepted, implemented. Replaces D12.

## D18. WebRender PBO uploads off

- Date: 2026-11-29
- Decision: `gfx.webrender.pbo-uploads=false` by default, so textures are uploaded with
  `glTexSubImage2D` directly from client memory.
- Why: on the hybris Mali-G68 stack the PBO path costs a memcpy into the PBO in WebRender plus a slow
  PBO-to-texture memcpy in the `mali-utility-worker` threads, a roughly fixed cost per upload. Measured
  (n=2–3): hardware video, whole process tree −25 to −41 % CPU (1080p30 0.85 → 0.55 cores, 1080p60
  1.37 → 0.84); scrolling a feed −6 %; frame rate, dropped frames and smoothness unchanged; output checked
  with a `grim` screenshot. This is a pref, not a patch — upstream already keeps it false on Windows.
  See docs/MEASUREMENTS.md.
- Alternatives: a WebRender patch selecting the immediate upload path on Mali (needs data from Android
  Mali devices); zero-copy (Option B) — more expensive, and the remaining cost is now about 0.05 cores at
  1080p30.
- Status: accepted, shipped in 0sorrel2.

## D19. Batched Glean timing samples in WebRender

- Date: 2026-11-29
- Decision: patch `10-gfx` gfx-1 (`patches/firefox/10-gfx/0003-...`). Per-frame WebRender Glean timing
  metrics (µs) are collected in batches on the thread and submitted with a single
  `accumulate_samples` call (128 samples or every 2 s); outside the parent process they are still sent
  one by one, because FOG cannot batch from child processes. The C++ side gets
  `TimingDistributionStandalone::AccumulateSamples`.
- Why: Glean took about 10 % of parent CPU during animation and scrolling (a crossbeam send plus a
  dispatcher wake-up for every sample of every frame). Measured (n=3): animation, parent
  0.611 → 0.563 cores; scrolling 0.888 → 0.844. The data recorded in Glean is identical (checked with
  `testGetValue`). Turning upload off does not help, because dispatch still happens.
- Alternatives: `uploadEnabled=false` (no effect, measured); patching glean-core (vendored,
  checksummed); turning telemetry off entirely (no such switch exists).
- Status: accepted after review.

## D20. Rust pinned to 1.97

- Date: 2026-11-29
- Decision: Rust is pinned to **1.97** in the base mozconfig (`RUSTC` and `CARGO` from the 1.97 rustup
  toolchain); see `build/mozconfigs/sorrel-aarch64.mozconfig`.
- Why: its LLVM 22 matches the bootstrapped clang 22, which cross-language LTO requires (with rustc
  1.100 / LLVM 23, lld fails with "Invalid record"); builds are reproducible regardless of the rustup
  default.
- Alternatives: stable (drifts); updating clang (no bootstrap artefact available).
- Status: accepted.

## D21. Treat windows as occluded while the screen is locked or blanked

- Date: 2026-11-29
- Decision: patch furios-1 (`patches/firefox/40-furios-integration/0005-...`). The
  `org.gnome.ScreenSaver.ActiveChanged` signal (Phosh/GNOME) marks top-level windows as "fully occluded",
  like minimised windows. Controlled by `widget.gtk.screen-shield-occlusion.enabled` (upstream default
  false, Sorrel true).
- Why: on Wayland a window never learns that it is not visible; with the screen off, video kept being
  decoded and composited (0.47 cores). The patch reuses an existing Gecko path (`OcclusionStateChanged` →
  inactive browsing context → hidden documents, compositor paused).
- Alternatives: PowerSaveMode from `Mutter.DisplayConfig` (covers blanking only, not locking); logind
  `LockedHint` (locking only); `xdg_toplevel` suspended state (phoc does not send it).
- Status: accepted; C++ review comments applied.

## D22. Release build with cross-language ThinLTO and armv8.2-a

- Date: 2026-11-29
- Decision: release builds use **cross-language ThinLTO and `-march=armv8.2-a+dotprod+fp16+rcpc`**
  (Rust: `+v8.2a,+lse,+rcpc,+dotprod,+fp16`). Quick iterations use
  `build/mozconfigs/sorrel-aarch64-dev.mozconfig` (no LTO, separate objdir).
- Why: A/B, n=3, same tree, rustc 1.97: Speedometer 3.1 5.49 → 5.84 (+6.4 %, every optimised run above
  every baseline run), scrolling −2.6 % CPU, video −1.7 %, animation unchanged. See docs/MEASUREMENTS.md.
- Alternatives: LTO only or `-march` only (not measured separately — together they are cheap and each is
  justified); PGO as the next step (see D23).
- Status: accepted.

## D23. Release build with cross-language PGO trained on the phone

- Date: 2026-11-29
- Decision: release builds use **cross-language PGO** on top of LTO and armv8.2-a
  (`build/scripts/pgo.sh generate|train|use`, `build/mozconfigs/sorrel-aarch64-pgo-generate.mozconfig`).
  The instrumented build is trained **on the phone** with Mozilla's `build/pgo` corpus plus our own
  corpus (`build/pgo/sorrel-corpus.html`: hardware and software video, scrolling, animation). The
  profile (`merged.profdata` and a jarlog) is stored per date in the work directory. The sandbox is
  not weakened for training.
- Why: A/B, n=3 for Speedometer and CPU, n=2 for JetStream, 0sorrel4 against 0sorrel5:
  Speedometer 3.1 5.87 → 8.17 (+39 %; it is in the training corpus, as at Mozilla);
  **JetStream 2.2, not in the corpus, 101.0 → 107.9 (+6.9 %)**; scrolling −10 % CPU; hardware video
  1080p30 −7 %; animation −9 %; background video 0.294 → 0.235 cores. Smoke tests 21/21, video tests 6/6,
  screen-off test passed. See docs/MEASUREMENTS.md.
- Alternatives: no PGO (loses 7–39 %); training under an emulator or qemu (different CPU and GPU paths);
  Mozilla's corpus only (no hardware video paths).
- Status: accepted, shipped in 0sorrel5.

## D24. Sorrel as the PWAsForFirefox runtime

- Date: 2026-11-29
- Decision: the browser can serve as the **runtime for PWAsForFirefox** (firefoxpwa).
  `sorrel-pwa-runtime link|unlink|status` (source: `packaging/sorrel-pwa-runtime`, installed
  in `/usr/lib/sorrel`) turns the firefoxpwa runtime into symlinks to
  the application directory; the previous runtime is moved aside and nothing is deleted. The
  autoconfig loader does what the firefoxpwa loader does (`chrome/pwa/chrome.manifest` plus
  `resource://pwa/boot.sys.mjs`), **only** for profiles under `<firefoxpwa userdata>/profiles/<ULID>`
  and only when firefoxpwa is installed. Existing web apps are **not** switched automatically; that
  happens only when the user runs the command.
- Why: firefoxpwa only recognises `/usr/lib/firefox*`; a copied runtime falls behind the package,
  whereas symlinks update with it; web apps get the mobile UI without copying its prefs into `user.js` by
  hand. `loadSubScript(file:)` is not permitted, so the loader logic (three actions) is reimplemented.
  Test `tests/pwa/pwa_runtime_test.sh` (isolated `FFPWA_USERDATA`): 6/6 passed, standalone window
  confirmed with a screenshot. Security review: gated on the profile directory, no symlink following;
  `unlink` removes only its own files; `link` rolls back on failure.
- Alternatives: patching firefoxpwa (a separate project); copying the binary (gets out of sync with
  libxul on updates); a shared `_autoconfig.cfg` (lost on `runtime patch`).
- Status: accepted.

## D25. Data reporting, studies and Normandy off

- Date: 2026-11-29
- Decision: `datareporting.policy.dataSubmissionEnabled=false`, `app.shield.optoutstudies.enabled=false`
  and `app.normandy.enabled=false` by default.
- Why: this is not an official build and pings are not sent (`glean_disable_upload`), so the banner
  "Sorrel automatically sends some data" would be untrue; Firefox's Nimbus/Normandy experiments could
  remotely change prefs that the build has been tuned and measured with.
- Alternatives: leave them on (misleading and non-deterministic).
- Status: accepted.

## D26. Own mobile shell replaces mcf

- Date: 2026-11-30
- Decision: the project's **own mobile shell**, `mobile-ui/` (a chrome package installed in the
  application directory as `mobile-ui/` and loaded by the autoconfig loader), **replaces mcf** by
  default. It provides a bottom bar (back, address, tab counter, menu), a full-screen tab tray with
  previews and swipe-to-close, a bottom-sheet menu, a library (bookmarks, history, downloads),
  gestures (screen edge for back/forward, swipe on the bar for tabs and the tray, pull-to-refresh), mobile
  about:preferences and about:addons, bottom-sheet dialogs and download toasts. Firefox is not patched;
  the standard widgets are hidden but stay alive, so panels and extensions keep working. mcf remains a
  fallback (`mobile-ui.legacy-mcf=true`; the package
  is only suggested). Details: `docs/architecture/mobile-shell.md`.
- Why: in use the mcf interface was not good enough; the aim is a Firefox for Android level of UX with
  gestures and mobile tabs and settings, whereas mcf only restyles the desktop UI (tabs remain a desktop
  strip or list, settings remain desktop pages). Tested on the phone with real touch input (uinput):
  portrait and landscape, private mode, dialogs, search in settings, PWA window (6/6). Cost: scrolling
  a feed, A/B n=3, shell against mcf on the same build — whole-tree CPU 0.975 against 0.979 cores, 88 fps
  in both (within noise). `privacy.webrtc.hideGlobalIndicator=true` is kept as in mcf (on Phosh the
  floating indicator becomes a separate full-screen application window); the camera/microphone access
  icon remains in the address bar.
- Alternatives: extending mcf (a separate project; CSS over the desktop UI cannot deliver these tabs and
  settings); `30-mobile-ui` patches to Firefox (rebase load); a WebExtension (no access to the window's
  chrome).
- Status: accepted. Supersedes D16 as the default.

## D27. Multilingual build

- Date: 2026-11-30
- Decision: Sorrel is a **multilingual build**. Locales are repacked into `omni.ja` the way
  `mach package-multi-locale` does it, without recompiling (`build/scripts/l10n-repack.sh` on top of the
  finished PGO objdir). Strings come from the `firefox-l10n` revision listed in `l10n-changesets.json` for
  the same version. The set is 40 locales listed in `config/l10n/locales` (ru, uk, be, kk, the EU/EEA
  languages, the Americas, and major Asian and Middle Eastern languages). The UI language follows the
  OS: `intl.locale.requested=""` in `defaults/pref/sorrel-l10n-prefs.js` of the application directory
  (source: `config/l10n/sorrel-l10n-prefs.js`); `intl.multilingual.downloadEnabled=false` and
  `…aboutWelcome.languageMismatchEnabled=false` are set in the autoconfig.
- Why: the build previously offered only English. Official language packs rewrite the brand to "Firefox"
  (`brand.ftl`, a trademark issue), and our own language packs would be unsigned
  (`extensions.langpacks.signatures.required` must not be weakened). The brand comes from
  the branding directory (now `browser/branding/sorrel`) in every locale, which the script checks.
  All 102 locales would add 148 MB installed (`omni.ja` is not compressed), over the ~60 MB budget;
  40 locales add 61 MB (+6.7 MB to the tarball). Start-up, n=3, unchanged (firstPaint 2300 against
  2306 ms).
- Alternatives: official language packs (Firefox brand); own unsigned language packs (weakened signature
  checks); all 102 locales (a one-line change, `all` in `config/l10n/locales`, if space does not matter);
  compressing `omni.ja` (decompression cost at start-up).
- Status: accepted, shipped in 0sorrel7.

## D28. Mobile shell audit fixes

- Date: 2026-11-30
- Decision: Firefox panels opened from the bottom bar open **upwards** (a wrapper around `openPopup`).
  Extensions installed by OS packages are enabled (`extensions.autoDisableScopes=3`, as in Debian's
  firefox, plus a one-off migration with `seen=false` for profiles where they had stayed disabled). On the
  phone the sidebar, vertical tabs and settings that break the layout are hidden (vertical tabs, opening
  links in new windows, keyboard settings, tab groups, Picture-in-Picture). Printing uses a single
  column. "Site information" opens the site panel. A long press on a link no longer selects a word. The
  menu fits without scrolling (zoom moved under "More"). `browser.startup.page=3` (tabs are restored).
  Address bar quick actions are off.
- Why: problems found in daily use — uBlock Origin appeared permanently disabled (its permission prompt
  was off screen), some settings broke the interface, and a number of smaller glitches. Verified on the
  phone with real touch input (Russian locale, multilingual build from D27). Code review approved; three
  minor comments fixed.
- Alternatives: automatically enabling any sideloaded extension (not for profile or user scopes, which
  require consent); moving panels into shell bottom sheets (would mean rewriting PopupNotifications);
  patching ContextMenuChild to call `preventDefault` as GeckoView does (needs an `omni.ja` rebuild; a
  candidate for later).
- Status: accepted, shipped in 0sorrel7.

## D29. Video queue sizes

- Date: 2026-11-30
- Decision: `media.video-queue.send-to-compositor-size` is the Firefox Linux default (9999, instead of 1
  from mcf), and `media.video-queue.hw-accel-size=8` (instead of 3). This revises an earlier video-queue
  setting.
- Why: on a real short-video feed (TikTok, 20 swipes, n=2–3) dropped frames went from 4.6–5.9 % to
  0.4–1.4 %; on synthetic 1080p60 from about 0.5 % to about 1 %, with CPU within noise. The earlier
  setting had been measured only on an empty page, where the VideoSink timers are not late. See
  docs/MEASUREMENTS.md.
- Alternatives: 3/8 (5–8 % dropped in the feed), 9999/3 (1.3–1.7 %), keeping 1/3.
- Status: accepted, shipped in 0sorrel9.

## D30. The name Sorrel

- Date: 2026-11-30
- Decision: the browser is called **Sorrel**: "Sorrel, an independent web browser for the FuriPhone
  FLX1s, built from the Mozilla Firefox source code. Not affiliated with Mozilla or FuriLabs. Firefox
  is a trademark of the Mozilla Foundation." The repository is `x-vlad-x/sorrel`, the app id
  `io.github.x_vlad_x.Sorrel`. The artwork is a sorrel leaf (Rumex acetosa) inlaid in an enamel tile,
  CC BY-SA 4.0 (`branding/`, see `docs/BRANDING.md`). The identifiers follow the name:
  - build: app name `sorrel`, basename `Sorrel`, remoting name and distribution id `sorrel`, branding
    `browser/branding/sorrel`, mozconfigs `build/mozconfigs/sorrel-aarch64*.mozconfig`, Firefox branch
    `sorrel-161`, patch subjects `Bug sorrel-<area>-<n>`, environment variables `SORREL_*` and work
    directory `~/sorrel-work`;
  - vendor: `MOZ_APP_VENDOR` is `Sorrel` (patch `00-build` build-1), so `--version` does not say
    "Mozilla …"; build-2 prints the vendor only when it differs from the name ("Sorrel 161.0", not
    "Sorrel Sorrel 161.0"). The profile root is `$XDG_CONFIG_HOME/sorrel/sorrel`;
  - package: `sorrel`, installed in `/usr/lib/sorrel` with the launcher `/usr/bin/sorrel`;
  - mobile shell: neutral names that do not carry the product name — chrome package
    `chrome://mobile-ui/`, actors `MobileUIGestures*` and `MobileUIViewportChild`, CSS classes and IDs
    `mui-`, prefs `mobile-ui.*`, loader `mobile-ui-autoconfig.js`; l10n prefs `sorrel-l10n-prefs.js`.
- Why: Mozilla's trademark guidance for builds made from the Firefox source code: the Firefox name and
  logo must not be used as the brand of a modified build, and names ending in "-fox" or fox imagery
  suggest a Mozilla product. Names starting with "Furi-" would likewise suggest a FuriLabs product. A
  vendor of `Mozilla` would suggest that Mozilla publishes the build (`--version`, the MPRIS player
  name). Native messaging, PKCS#11, D-Bus remoting, the Wayland app id and the User-Agent do not depend
  on the vendor, so the concern behind D14 does not apply. Neutral `mobile-ui` names keep the shell
  independent of the product name and avoid prefixes that read as "Firefox".
- Alternatives: a name based on Firefox or "fox" (conflicts with the guidance); keeping `Mozilla` as
  the vendor (D14).
- Status: accepted. Supersedes D14.

## D31. Decoder operating rate from the stream

- Date: 2026-12-04
- Decision: the MtkV4l2 decoder sends the driver control "Vdec Operating Rate" (`0x00992010`),
  derived from the sample durations: frame rate × 1.5, in steps of 5, raised at once, lowered after
  60 slower samples, ignored above 240 fps, sent again after a flush (patch `20-media` media-3).
  "Vdec Realtime Priority" stays unset.
- Why: the vendor VCU sizes the decoder clock from this rate; at the driver default 2160p60 decodes at
  74–77 fps, with the hint at 80–88 fps, and in the browser the decoder shares the memory bandwidth
  with the de-tiling and the texture uploads, so 4K60 dropped many frames. Measurements:
  docs/MEASUREMENTS.md, docs/research/video-4k60.md.
- Alternatives: a fixed high rate (keeps the clock at its maximum for every video, power); the
  realtime priority control (no measurable effect); a faster or parallel de-tiling (the hardware,
  not the decode loop, sets the pace). The remaining drops at 4K60 need fewer copies per frame:
  ADR-0002 Option B (de-tiling into gralloc buffers sampled by the GPU).
- Status: accepted.
