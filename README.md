<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="branding/design/sorrel-lockup-dark.svg">
  <img src="branding/design/sorrel-lockup.svg" width="320" alt="Sorrel">
</picture>

**An independent web browser for the FuriPhone, built from the Firefox source code**

Hardware video decoding · a phone interface · less CPU per frame · made for FuriOS and Phosh

[![Licence: MPL-2.0](https://img.shields.io/badge/licence-MPL--2.0-blue)](LICENSE)
[![Platform: FuriOS arm64](https://img.shields.io/badge/platform-FuriOS%20arm64-a9532d)](#supported-systems)

</div>

Sorrel is a native Linux web browser for the FuriPhone FLX1s and FLX1s+ (MediaTek Dimensity 900,
Mali-G68), built from the Mozilla Firefox source code. It keeps Firefox's engine, add-ons, sync and
security model. What changes is everything between the engine and the phone's hardware: videos are
**decoded by the phone's hardware decoder** instead of the CPU, per-frame overhead is cut, background
video decoding pauses while the screen is locked, the build is optimised for the phone's CPU, and the
desktop window is turned into a touch interface.

Every change is a small, documented patch or a configuration file, and every performance claim below
was measured on the phone with the scripts in this repository.

> [!NOTE]
> Sorrel is an independent project. It is not an official Firefox build and is not affiliated with
> Mozilla or FuriLabs. Firefox is a trademark of the Mozilla Foundation.

## Screenshots

<p align="center">
  <img src="docs/screenshots/home.png" width="180" alt="Phosh overview with the Sorrel window and the Sorrel icon in the app search">
  <img src="docs/screenshots/page.png" width="180" alt="A Wikipedia article with the address bar at the bottom">
  <img src="docs/screenshots/tabs.png" width="180" alt="The tab overview with three tabs">
  <img src="docs/screenshots/menu.png" width="180" alt="The main menu as a bottom sheet">
</p>
<p align="center">
  <img src="docs/screenshots/new-tab.png" width="180" alt="The new tab page">
  <img src="docs/screenshots/settings.png" width="180" alt="Settings">
  <img src="docs/screenshots/about.png" width="180" alt="The About Sorrel dialog with the trademark notice">
</p>

Taken on a FuriPhone FLX1s+ with FuriOS 14 and Phosh, from the 161.0-1 package. The Wikipedia
article [Sorrel](https://en.wikipedia.org/wiki/Rumex_acetosa) is CC BY-SA 4.0; the photo in it,
[(MHNT) Rumex acetosa – Habit](https://commons.wikimedia.org/wiki/File:(MHNT)_Rumex_acetosa_-_Habit.jpg),
is by Didier Descouens, CC BY-SA 4.0.

## Supported systems

| Device | System | Status |
|---|---|---|
| FuriPhone FLX1 | FuriOS 14 (forky), Phosh | Same SoC; expected to work, not tested |
| FuriPhone FLX1s | FuriOS 14 (forky), Phosh | Same SoC; expected to work, not tested |
| FuriPhone FLX1s+ | FuriOS 14 (forky), Phosh | Tested; every release is checked on it |
| Other arm64 phones with Phosh | Debian forky based | Not supported; hardware decoding stays off, software decoding works |

Sorrel installs next to the system `firefox` and never replaces it. It has its own executable,
application ID and profile directory (`~/.config/sorrel/sorrel`).

## Features

**Video**
- Hardware decoding of H.264, HEVC, VP9 and VP8 up to 4096×2176 through the MediaTek V4L2 decoder,
  inside the sandboxed decoder process. The sandbox is unchanged from upstream Firefox: the decoder
  memory is allocated by the main process on request, with size and rate limits.
- Automatic fallback to software decoding when the hardware is busy or cannot play a stream.
- Browser windows count as hidden while the screen is locked or blanked, as when they are minimised:
  background video decoding is suspended, audio continues.

**Speed**
- Release builds use ThinLTO, `-march=armv8.2-a` and profile-guided optimisation trained on the
  target workloads.
- Immediate WebRender texture uploads, which are cheaper on the Mali driver than pixel buffer objects.
- WebRender timing samples are recorded in batches instead of one dispatch per sample per frame.
- H.264 frame type detection reads only the slice header instead of unescaping the whole slice.

**Phone interface**
- A bottom toolbar with the address field, a tabs tray with thumbnails, swipe to close and private
  tabs, a bottom-sheet menu, bookmarks, history and downloads.
- Gestures: edge swipe for back and forward, swipe on the toolbar to switch tabs, pull to refresh.
- Settings and add-ons pages laid out for a narrow screen; the engine's own panels open above the
  bottom toolbar, so permission prompts and extension popups stay on screen.
- Follows the language of the system (40 bundled locales).
- Can be the runtime of [PWAsForFirefox](https://github.com/filips123/PWAsForFirefox) web apps
  (`sorrel-pwa-runtime link`, undone with `unlink`).

**Privacy**
- No telemetry uploads, no studies and no data submission.
- Security features are never relaxed for speed: Fission, the content and decoder sandboxes, JIT
  hardening and timer precision stay as in Firefox.

## Measurements

FLX1s+, FuriOS 14, CPU time of the whole browser process tree in cores (1.0 = one core fully busy).
Methods, repetitions and the raw summaries are in [docs/MEASUREMENTS.md](docs/MEASUREMENTS.md).

**Video playback**, software decoding against Sorrel's hardware decoding (n=2, 20 s per run):

| Clip | Software | Hardware | Frames dropped (hardware) |
|---|---|---|---|
| H.264 1080p30 | 1.53 | 0.86 | 1 of 630 |
| H.264 1080p60 | 1.98 | 1.31 | 3–5 of 1260 |
| H.264 2160p30 | 2.14 | 1.20 | 1–2 of 630 |
| HEVC 1080p30 | 1.56 | 0.87 | 1 of 630 |
| VP9 1080p30 | 1.34 | 0.85 | 2 of 630 |

During the 2160p30 run the phone stayed at 39 °C with hardware decoding against 54 °C with software
decoding.

**Release build**, each step measured against the previous one on the same source:

| Step | Speedometer 3.1 | JetStream 2.2 |
|---|---|---|
| ThinLTO and `armv8.2-a` (n=3) | 5.49 → 5.84 | – |
| PGO on top (n=3 / n=2) | 5.87 → 8.17 | 101.0 → 107.9 |

Together the two steps raise Speedometer 3.1 from 5.49 to 8.17. Speedometer is part of the PGO
training set, as in Mozilla's own builds; JetStream is not. These runs measure the browser without
the phone interface. The phone interface itself does not change the score (8.01 against 8.05 under
equal conditions, n=3). As installed it scores lower for two reasons that are not the interface's
own code: it honours the `width=850` viewport of Speedometer's page as a phone browser must (7.56), and
it turns on extensions installed by OS packages, such as uBlock Origin on the test phone (7.10); see
[docs/MEASUREMENTS.md](docs/MEASUREMENTS.md). All numbers come from one FLX1s+ (MT6877); other
devices were not measured.

## Installing

### From the APT repository

Sorrel is published in the signed APT repository at `deb.xvlad.com` (suite `stable`, component
`main`), which also delivers updates:

```bash
sudo install -d -m 0755 /etc/apt/keyrings
curl -fsSL https://deb.xvlad.com/xvlad.gpg | sudo tee /etc/apt/keyrings/xvlad.gpg >/dev/null
curl -fsSL https://deb.xvlad.com/xvlad.sources | sudo tee /etc/apt/sources.list.d/xvlad.sources >/dev/null
sudo apt update
sudo apt install sorrel
```

The key is bound to this source only (`Signed-By`) and is not trusted for other repositories.
Updates then arrive with `sudo apt update && sudo apt upgrade`.

### From a release file

Download `sorrel_<version>_arm64.deb` and `SHA256SUMS` from the
[Releases](../../releases) page, check the file and install it with apt on the phone:

```bash
sha256sum --check --ignore-missing SHA256SUMS
sudo apt install ./sorrel_*_arm64.deb
```

Sorrel appears in the app grid next to Firefox. To remove it:

```bash
sudo apt remove sorrel
```

Removing the package never deletes your profile in `~/.config/sorrel/sorrel`.

### Updating

With the APT repository, `sudo apt upgrade` installs new releases. A downloaded `.deb` is installed
the same way as the first one; apt replaces the old version. To go back, install the
previous package with `sudo apt install --allow-downgrades ./sorrel_<old version>_arm64.deb`.

### Web apps

If you use PWAsForFirefox, its web apps can run on Sorrel instead of a downloaded Firefox:

```bash
/usr/lib/sorrel/sorrel-pwa-runtime status   # which runtime the web apps use
/usr/lib/sorrel/sorrel-pwa-runtime link     # switch them to Sorrel
/usr/lib/sorrel/sorrel-pwa-runtime unlink   # switch back, the previous runtime is restored
```

## Known limitations

- 4K video at 60 frames per second still drops frames: 3–13 % for VP9 at 24 Mbit/s, about 35 % for
  H.264 at 30 Mbit/s (2160p30 and lower resolutions play without loss). Every frame is copied twice
  on the way to the screen: the decoder's tiled output is converted while it is written into the
  image sent to the compositor, and the GPU driver copies that image again when it uploads it as a
  texture. The hardware decoder shares the memory bandwidth with these copies. Fewer copies need
  decoding into buffers that the GPU samples directly (gralloc), which the browser does not use yet;
  see [docs/research/video-4k60.md](docs/research/video-4k60.md).
- WebGL and WebRender run on the vendor Mali driver through libhybris. WebGPU is not available:
  the driver offers only Vulkan 1.1 and no DRM render node.
- The hardware decoder needs the vendor property `vendor.mtk.vdec.frame.layout.mode=0`, which
  Sorrel sets once before the decoder process starts. It applies to the whole phone until reboot.
- Hardware decoding is implemented only for the MediaTek MT6877 decoder.

## Building

Sorrel is cross-compiled on an x86_64 Linux workstation; the phone is only used for tests.
The full guide, including the sysroot and the PGO training run, is in
[docs/BUILDING.md](docs/BUILDING.md). In short:

```bash
build/sysroot/build-sysroot.sh            # Debian forky arm64 sysroot (in podman, see the script)
build/scripts/apply-patches.sh            # Firefox 161.0 + patches/firefox/series as a git branch
source build/scripts/env.sh
build/scripts/pgo.sh generate && build/scripts/pgo.sh train && build/scripts/pgo.sh use
build/scripts/l10n-repack.sh              # add the locales listed in config/l10n/locales
packaging/build-deb.sh "" 1               # sorrel_161.0-1_arm64.deb
```

## How it works

| Directory | Contents |
|---|---|
| [`patches/firefox/`](patches/firefox) | The Firefox patch series, by area: build identity, graphics, media, FuriOS integration, branding |
| [`mobile-ui/`](mobile-ui) | The phone interface: privileged JS modules and CSS loaded next to the application |
| [`config/`](config) | Default prefs, the autoconfig loader and the locale list |
| [`branding/`](branding) | The Sorrel icon and wordmark (SVG masters) and the branding directory built from them |
| [`build/`](build) | mozconfigs, the sysroot, the PGO corpus and the build scripts |
| [`packaging/`](packaging) | The Debian packages, the launcher and the PWAsForFirefox runtime switch |
| [`tests/`](tests) | Smoke tests, video scenarios, real-site checks, web app and locale tests, run on the phone |
| [`bench/`](bench) | Measurement scripts and result summaries |
| [`tools/`](tools) | On-device diagnostics (V4L2, EGL, Vulkan, perf, profiler) and touch automation |
| [`docs/`](docs) | Decisions, architecture records, measurements and hardware research |

Start with [docs/DECISIONS.md](docs/DECISIONS.md) for the reasoning behind each choice,
[docs/adr/](docs/adr) for the larger ones, and
[docs/architecture/mobile-shell.md](docs/architecture/mobile-shell.md) for the phone interface.

## Contributing

Bug reports with the device, FuriOS version and Sorrel version are welcome. Read
[CONTRIBUTING.md](CONTRIBUTING.md) before sending a change, and report security problems as
described in [SECURITY.md](SECURITY.md).

## Licence

Sorrel is licensed under the [Mozilla Public License 2.0](LICENSE), like Firefox. The icon and
wordmark are CC BY-SA 4.0 ([branding/LICENSE](branding/LICENSE)); the name and artwork are described
in [docs/BRANDING.md](docs/BRANDING.md). See [NOTICE](NOTICE) for credits and the trademark notice.
