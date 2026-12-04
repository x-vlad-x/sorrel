# Changelog

Versions are those of the Debian package: the Firefox version, then the package revision.

## Unreleased

## 161.0-2 – smoother 4K video, search engines and tab count

- 4K video at 60 frames per second drops far fewer frames: the hardware decoder now gets the video's
  frame rate, so its clock is sized for the stream. In a 2160p60 VP9 clip 3–13 % of the frames were
  dropped instead of 21–30 %, in 2160p60 H.264 at 30 Mbit/s 34–40 % instead of 62–69 %. The
  remaining drops come from the memory bandwidth that the decoder shares with the copies of each
  frame (see Known limitations in the README).
- The tabs button shows the right number after the last tab is closed: it showed 2 with a single
  new tab open.
- The search engine button in the address field works on the phone: tapping it opens the list of
  search engines and the chosen engine is used for the search. Before, the tap closed the keyboard
  and the list at once, so only the default engine could be used.
- Speedometer 3.1 measured again with the phone interface: under equal conditions it scores the same
  as without it (8.01 vs 8.05). The lower score of an installed Sorrel (7.1) comes from Speedometer's
  `width=850` viewport, which a phone browser honours, and from extensions installed by OS packages,
  such as uBlock Origin. Benchmark profiles now leave such extensions off, so results do not depend on
  what is installed on the phone.

## 161.0-1 – first public release

The first public release, based on Firefox 161.0. Sorrel is an independent web browser for the
FuriPhone FLX1s, built from the Mozilla Firefox source code. Not affiliated with Mozilla or FuriLabs.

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
- Sorrel can be the runtime of PWAsForFirefox web apps (`sorrel-pwa-runtime link`).
- No telemetry uploads, no studies, no data submission.
- Installs next to the system Firefox, with its own profile directory.
