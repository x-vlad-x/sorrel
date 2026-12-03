# Changelog

Versions are those of the Debian package: the Firefox version, then the package revision.

## Unreleased

### Renamed to Sorrel

Furifox is now called Sorrel: an independent web browser for the FuriPhone FLX1s, built from the
Mozilla Firefox source code. Not affiliated with Mozilla or FuriLabs. The new name follows Mozilla's
trademark guidance for builds made from the Firefox source code.

- New name and a new icon: a sorrel leaf on an enamel tile. The application, its window and its
  launcher entry are called Sorrel, and `sorrel --version` prints "Sorrel 161.0".
- The package is now `sorrel`, installed in `/usr/lib/sorrel` and started as `sorrel`. The
  transitional package `furifox` upgrades an existing installation to `sorrel`.
- Your profile moves automatically: on the first start the launcher moves the Furifox profile to the
  Sorrel profile directory, once. Set `SORREL_NO_MIGRATE=1` to skip the move.
- The switches of the phone interface keep their values: they are migrated once from
  `furifox.mobile-ui.*` to `mobile-ui.*`. The Settings card is now called "Sorrel mobile interface".
- The PWAsForFirefox helper is now `sorrel-pwa-runtime`.

## 161.0-0furifox9 – first public build

The first public build of Furifox, based on Firefox 161.0.

- Videos in H.264, HEVC, VP9 and VP8 are decoded by the phone's MediaTek hardware decoder inside
  Firefox's sandboxed decoder process. A 1080p30 H.264 video costs 0.86 cores instead of 1.53, and
  a 4K video keeps the phone at 39 °C instead of 54 °C. Software decoding takes over automatically
  when the hardware cannot play a stream.
- Every decoded video frame goes to the compositor and the hardware decoder keeps eight frames ahead,
  so a busy page no longer throws away frames that were ready: in a scrolling video feed the share of
  dropped frames went from about 5 % to about 1 %.
- Release builds use cross-language ThinLTO, `armv8.2-a` and profile-guided optimisation: Speedometer 3.1
  5.49 → 8.17 over both steps, JetStream 2.2 101.0 → 107.9 from PGO.
- Texture uploads skip pixel buffer objects, which are slow on the Mali driver: hardware-decoded
  1080p30 video went from 0.85 to 0.55 cores for the whole browser.
- WebRender timing samples are recorded in batches, and H.264 frame type detection reads only the
  slice header, which saves CPU on every frame.
- Browser windows count as hidden while the screen is locked or blanked, so background video
  decoding is suspended.
- A phone interface in the style of Firefox for Android: bottom toolbar, tabs tray, bottom-sheet
  menu, library, gestures, and settings laid out for a narrow screen. Firefox's own panels open
  above the toolbar, so permission prompts and extension popups stay on screen.
- 40 languages, following the language of the system.
- Furifox can be the runtime of PWAsForFirefox web apps (`furifox-pwa-runtime link`).
- No telemetry uploads, no studies, no data submission.
- Installs next to the system Firefox, with its own profile directory.
