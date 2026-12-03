# Building Sorrel

Sorrel is cross-compiled on an x86_64 Linux workstation, the same way Mozilla builds Firefox for
linux-aarch64 (see [D5](DECISIONS.md#d5-cross-compilation-on-x86_64)). The phone is used only to run
the tests and to train the PGO profile.

## What you need

- An x86_64 Linux workstation with enough disk space for a Firefox checkout and several objdirs.
- podman (for the sysroot), git, Python 3, rustup.
- Rust **1.97** (`rustup toolchain install 1.97 --target aarch64-unknown-linux-gnu`). Its LLVM must match
  the bootstrapped clang for cross-language LTO ([D20](DECISIONS.md#d20-rust-pinned-to-197)).
- For tests and PGO training: a FuriPhone reachable over SSH as the host alias `furios`, or any host
  name in `SORREL_PHONE_SSH`.

`mach` refuses paths that contain a space, so the Firefox checkout and the build output live in a
separate work directory, `~/sorrel-work` by default (`SORREL_WORK`). Every script sources
[`build/scripts/env.sh`](../build/scripts/env.sh), which sets the paths; it installs nothing.

The environment variables were renamed from `FURIFOX_*` to `SORREL_*` with the project
([D30](DECISIONS.md#d30-rename-to-sorrel)). Until the rebase on Firefox 162 the old names are still
read when the new ones are not set, and an existing `~/furifox-work` is used as long as
`~/sorrel-work` does not exist, so an existing checkout and its caches do not have to move.

## 1. Firefox source

A partial clone of the Firefox git repository, checked out at the release tag
([D6](DECISIONS.md#d6-firefox-source-from-the-git-mirror), [D7](DECISIONS.md#d7-base-on-mozilla-release-currently-161)):

```bash
source build/scripts/env.sh
git clone --filter=blob:none --no-checkout https://github.com/mozilla-firefox/firefox "$SORREL_WORK/firefox"
git -C "$SORREL_WORK/firefox" fetch origin tag FIREFOX_161_0_RELEASE
ln -sfn "$SORREL_WORK/firefox" src/firefox
(cd "$SORREL_WORK/firefox" && yes "" | ./mach bootstrap --application-choice browser --no-system-changes)
```

Then apply the Sorrel patches as a git branch:

```bash
build/scripts/apply-patches.sh           # branch sorrel-161 at FIREFOX_161_0_RELEASE + patches/firefox/series
```

## 2. Sysroot

A Debian forky arm64 sysroot, so that the binaries link against the same glibc and GTK as on the
phone. It is made in a container without CPU emulation:

```bash
podman build -t sorrel-sysroot-builder -f build/sysroot/Containerfile build/sysroot
podman run --rm -v "$PWD/build/sysroot/out:/out:Z" -e SNAPSHOT=20261128T000000Z sorrel-sysroot-builder
build/scripts/extract-sysroot.sh         # to ~/.mozbuild/sysroot-aarch64-linux-gnu
```

`SNAPSHOT` pins the Debian archive date, which makes the sysroot reproducible.

## 3. Release build

Release builds use cross-language ThinLTO, `armv8.2-a` and PGO
([D22](DECISIONS.md#d22-release-build-with-cross-language-thinlto-and-armv82-a),
[D23](DECISIONS.md#d23-release-build-with-cross-language-pgo-trained-on-the-phone)):

```bash
source build/scripts/env.sh
build/scripts/pgo.sh generate            # instrumented build
build/scripts/pgo.sh train               # training run on the phone, profiles merged
build/scripts/pgo.sh use                 # the release build with the merged profile
(cd "$SORREL_SRC" && ./mach package)     # $SORREL_OBJDIR/dist/sorrel-161.0.linux-aarch64.tar.xz
build/scripts/l10n-repack.sh             # add the locales of config/l10n/locales (no compilation)
packaging/build-deb.sh                   # the Debian package, see below
packaging/check-deps.sh                  # check the package against the phone without installing it
```

The training profile only has to be made again after large changes or a new Firefox version;
`pgo.sh use` reuses the last one.

`build-deb.sh` writes two packages to `$SORREL_OBJDIR/dist`: `sorrel` (the browser in
`/usr/lib/sorrel` and the launcher `/usr/bin/sorrel`, which moves an existing Furifox profile to the
Sorrel profile directory once on the first start, skipped with `SORREL_NO_MIGRATE=1`) and the
transitional package `furifox`, which upgrades existing installations to `sorrel` and keeps the old
paths (`/usr/bin/furifox`, `/usr/lib/furifox`) as links. The launcher's move is tested on the
workstation with `packaging/tests/test-migration.sh`.

For quick iterations without LTO and PGO use the dev mozconfig, which has its own objdir:

```bash
MOZCONFIG=build/mozconfigs/sorrel-aarch64-dev.mozconfig ./mach build    # in $SORREL_SRC
build/scripts/deploy-test.sh             # copy to ~/sorrel-test on the phone; the installed package is not touched
```

## 4. Tests on the phone

All tests run from the workstation over SSH, in throw-away profiles below `/tmp/sorrel-test`.
They never touch real profiles.

```bash
SMOKE_MOBILE=1 tests/smoke/smoke_phone.sh /usr/lib/sorrel/sorrel   # identity, security, prefs, hardware decoding, phone interface
tests/video/run_scenarios.sh /usr/lib/sorrel/sorrel                 # seek, loop, ended, pause, 3 parallel codecs, MSE resolution change
tests/video/screen_off.sh                                           # decoding stops while the screen is blanked
tests/pwa/pwa_runtime_test.sh                                       # Sorrel as the PWAsForFirefox runtime, isolated
tests/sites/site_video.sh https://m.youtube.com/                    # hardware decoding on a real site
```

Measurements are in [`bench/suites/`](../bench/suites) and the results in
[MEASUREMENTS.md](MEASUREMENTS.md).

## Changing a patch

The patches are commits of the `sorrel-161` branch of the Firefox checkout. Each subject has the form
`Bug sorrel-<area>-<n> - <summary>. r?`, and the body is the patch header: why, what, measurements,
upstream status and the rebase risk. Change or add commits on that branch, then:

```bash
build/scripts/export-patches.sh          # rewrites patches/firefox/ and patches/firefox/series
```

The branding patch is generated: change `config/prefs/sorrel.js` or the SVG files in
`branding/design/`, run `/usr/bin/python3 -I branding/tools/render-branding.py`, copy
`branding/sorrel/` into the branch as `browser/branding/sorrel/` and re-export. See
[BRANDING.md](BRANDING.md).

## A new Firefox version

```bash
ci/check-rebase.sh FIREFOX_162_0_RELEASE --fetch     # does the series apply? (checkout untouched)
build/scripts/apply-patches.sh "$SORREL_SRC" sorrel-162
```

Then a new PGO profile, the release build and all tests above.
