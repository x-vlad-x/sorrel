# ADR-0001: Firefox base version and source of truth

- Status: accepted (provisional; revisit after the first successful cross-build and on-device run)
- Date: 2026-11-28
- Related: D6, D7 in `docs/DECISIONS.md`; `docs/research/upstream-and-furilabs-research.md`, `docs/research/firefox-audit-raw.md`

## Context

Sorrel (called Furifox until D30) is a browser built from the Firefox source code for the FuriPhone
FLX1s and FLX1s+ (FuriOS, Debian-based, Phosh/Wayland, MT6877 with a Mali-G68 driven through
libhybris). The project's goals require
that we do not build on an outdated base and that the work most relevant to this device — Wayland
widget code, WebRender, DMABuf/V4L2 media paths, mobile/touch UI — tracks upstream closely.

Facts that constrain the choice (see research reports):

- The phone ships Debian's `firefox 151.0.4-1` (plain Debian build, no PGO/LTO, no FuriLabs patches);
  the FuriLabs integration is a prefs/autoconfig package (`mobile-config-firefox-furios`), not a fork.
- The user's PWA runtime (`firefoxpwa` 2.20.1) already runs a separate Firefox 160.0.1, so a 16x
  release is already in daily use on the device.
- Debian forky (the sysroot we cross-compile against) carries only ESR 153 as a packaged source.
- Upstream V4L2 stateful decoding (bug 1833354, since 116) and the DMABuf/Wayland work live on
  mozilla-central and reach users through the 4-week release train; ESR lags by 8+ versions on
  exactly the gfx/media code we must patch.
- Our patch set is intended to stay small (`patches/firefox/<category>/` + `series`), so the rebase
  cost of a 4-week cadence is acceptable; large divergence is explicitly not a goal.

## Decision

1. **Base:** `mozilla-release`, currently version **161**. The working tag is
   `FIREFOX_RELEASE_161_BASE`; stable builds move to `FIREFOX_161_0_RELEASE` / dot-release tags as
   they appear. Sorrel follows the release train every 4 weeks (next: 162).
2. **Fallback:** ESR 153. All patches must be kept applicable (possibly with a separate `series-esr`)
   to ESR 153 so that we can retreat to it if release rebases become too costly or an ESR-only
   requirement (e.g. distro packaging policy) appears.
3. **Source of truth:** the GitHub mirror `mozilla-firefox/firefox` as a partial clone
   (`git clone --filter=blob:none --no-checkout`) in `src/firefox` (git-ignored). Tags of any version
   are available; upstream fixes are cherry-picked by commit, not re-downloaded as tarballs.
4. **Not chosen:** 151 (matches the phone but is already behind on the code we need); mozilla-central
   nightly (too unstable for a daily driver and for perf comparisons).

## Consequences

- Positive: newest Wayland/WebRender/media code; smaller delta to upstream when proposing fixes
  back; PWA runtime and browser share a generation.
- Negative: a rebase every 4 weeks; release branches occasionally change build requirements
  (rustc/cbindgen/clang minimums) — `build/scripts/env.sh` and the `mach bootstrap` step must be
  re-validated on each bump; perf baselines must be re-measured per major version (`docs/MEASUREMENTS.md`
  keeps results per version).
- The Debian package has its own name (`furifox` at first, `sorrel` after D30; co-installable with the
  system `firefox`); the version string is `<upstream>-0<name><N>`, for example `161.0-0furifox9`.

## Verification

- `git -C src/firefox tag | grep FIREFOX_RELEASE_161_BASE` resolves once the clone finishes.
- First cross-build of the untouched tag with `build/mozconfigs/sorrel-aarch64.mozconfig` produces a
  binary that starts on the device from `~/sorrel-test/` (no system changes). If that fails for
  toolchain reasons that ESR 153 would not have, this ADR is revisited.
