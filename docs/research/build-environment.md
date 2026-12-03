# Furifox (now Sorrel) build environment: workstation assessment (2026-11-28)

Scope: cross-compiling Firefox for aarch64 Debian "FuriOS forky" (Debian 14 testing based)
on a CachyOS workstation. Everything below was measured on that workstation;
nothing was installed system-wide. Only user-space installs
(rustup, cargo) and one podman image build were performed.

## 1. Workstation and tooling inventory

Host: CachyOS (Arch-based), x86_64, kernel 7.3.6-3-cachyos, 32 cores, 60 GiB RAM
(43 GiB available at measurement time).

Disk: `/` and `/home` are one LUKS/btrfs volume: 2.9 TiB, 1.2 TiB free (62 % used).
Rootless podman storage is `~/.local/share/containers/storage` (same volume).
`/tmp` is a 31 GiB tmpfs (30 GiB free) -- do **not** put objdirs or sysroots there;
a Firefox objdir is 20-40 GiB.

| Tool | Status | Version / note |
|---|---|---|
| gcc | present | 16.2.1 20261122 |
| clang / llvm / lld | present | 23.1.5 (`/usr/bin/clang`, `llvm-config`, `ld.lld`) |
| python3 (system) | present | `/usr/bin/python3` = **3.14.10** |
| python3 (first in PATH) | caveat | an editor's Python 3.13 venv shadows the system python. `mach` must be invoked with `/usr/bin/python3 ./mach ...` or with a cleaned PATH |
| node | present | v22.23.5 |
| git | present | 2.56.1 |
| mercurial (hg) | missing | not needed if sources come from release tarballs / GitHub (`mozilla-firefox/firefox`) |
| rustup / rustc / cargo | **installed now (user-level)** | rustup 1.29.3; stable = rustc 1.100.1 (2026-11-25), cargo 1.100.1; targets x86_64 + **aarch64-unknown-linux-gnu**; see section 4 |
| cbindgen | **installed now** | 0.29.4 via `cargo install cbindgen --locked` (13 s) at `~/.cargo/bin/cbindgen` |
| nasm | missing | needed by Firefox (dav1d/libjpeg-turbo/libvpx x86 asm on *host*; for an aarch64 target it is still required by configure for some in-tree code paths; `mach bootstrap` can fetch Mozilla's own nasm) |
| yasm | present | 1.3.0 |
| m4 | present | 1.4.21 |
| pkg-config | present | pkgconf 3.0.11 |
| ninja | present | 1.13.2 |
| cmake | missing | not required by Firefox itself; useful for building extra tooling |
| make | present | GNU Make 4.4.1 |
| gn | missing | not required (Mozilla ships generated gn outputs for libwebrtc) |
| zip | missing | **required** by Firefox packaging (`make package`, omni.ja) |
| unzip | present | 6.00 |
| wget / curl | present | 1.25.0 / 8.23.0 |
| ccache | missing | 4.14.1 in extra |
| sccache | missing | 0.19.0 in extra (Mozilla's preferred cache; also handles Rust) |
| docker | present | 29.10.1 |
| podman | present | 6.2.1, rootless works (`Rootless: true`, runtime crun, overlay driver, cgroups v2, NVIDIA CDI devices visible) |
| qemu-user (dynamic) | present | `qemu-aarch64` 11.1.3 from `qemu-user`; `qemu-user-static` / `qemu-user-static-binfmt` **not** installed |
| debootstrap / mmdebstrap | missing on host | available inside the Debian container (mmdebstrap 1.7.0) |
| aarch64-linux-gnu-* cross GCC | not installed | available in `extra`: aarch64-linux-gnu-gcc 16.2.0-1, -binutils 2.47-1, -glibc 2.44-1, -linux-api-headers 7.0-1 |
| AUR helper | present | `paru` |

### arm64 emulation status (important finding)

`/proc/sys/fs/binfmt_misc` contains `arm64_exe`, `arm64_dyn`, `arm_exe`, `arm_dyn` but they
were registered by **Waydroid** (`waydroid-container.service` is active) and point to
`/system/bin/ndk_translation_program_runner_binfmt_misc_arm64` with flags `P` (no `F`).
That interpreter only exists inside the Android LXC container, so:

```
$ podman run --rm --arch arm64 docker.io/library/debian:trixie uname -m
exec container process (missing dynamic library?) `/usr/bin/uname`: No such file or directory
```

qemu-user itself works fine when invoked explicitly (tested on an exported arm64 trixie rootfs):
`qemu-aarch64 -L <rootfs> <rootfs>/bin/uname -m` -> `aarch64`.

To make `podman run --arch arm64` work, root is required: install `qemu-user-static` +
`qemu-user-static-binfmt` (registers `qemu-aarch64` with the `F` flag) **and** either stop
Waydroid (`systemctl stop waydroid-container`) or unregister its entries
(`echo -1 | sudo tee /proc/sys/fs/binfmt_misc/arm64_exe /proc/sys/fs/binfmt_misc/arm64_dyn`)
before the build; Waydroid re-registers them every time its container starts, and the kernel
uses the most recently registered matching entry. This conflict is a real reason to prefer a
build strategy that does **not** depend on emulation (see section 2).

## 2. Build strategy evaluation

### Facts gathered about upstream and Debian

* Mozilla CI builds `linux64-aarch64` **as a cross-compile on amd64 workers**
  (`taskcluster/kinds/build/linux.yml`, jobs `linux64-aarch64/opt` and `-shippable/opt`):
  toolchains `linux64-clang`, `linux64-rust`, `linux64-cbindgen`, `linux64-node`,
  `linux64-pkgconf`, `linux64-dump_syms`, plus `sysroot-aarch64-linux-gnu`,
  `sysroot-x86_64-linux-gnu` (host sysroot) and `sysroot-wasm32-wasi`.
  The mozconfig is just `browser/config/mozconfigs/linux64/nightly` + `ac_add_options --target=aarch64`.
* `taskcluster/scripts/misc/build-sysroot.sh` creates the sysroot with
  `mmdebstrap --variant=extract` (no emulation), Debian **buster** for arm64 (jessie for amd64),
  with `--dpkgopt=path-include` filters keeping only `/lib*`, `/usr/include`, `/usr/lib*`,
  `/usr/share/pkgconfig`, then rewrites absolute symlinks to relative ones.
  Our `build/sysroot/build-sysroot.sh` reproduces this for **forky**.
* `build/moz.configure/toolchain.configure`: `--with-sysroot=DIR` (and `--with-host-sysroot`);
  with `--enable-bootstrap` configure auto-downloads `sysroot-<target-triple>` from Mozilla's
  CI (buster-based for aarch64). System-library options (`--with-system-*`) are refused when
  the sysroot is the bootstrapped one, but allowed with an explicit `--with-sysroot`.
* `mach bootstrap` on Arch (`python/mozboot/mozboot/archlinux.py`) runs `pacman -S --needed`
  via sudo for system deps; everything else (clang, rust via rustup, cbindgen, nasm, node,
  sccache, wasi sysroot) goes to `~/.mozbuild`. Expect a sudo prompt or pre-install the
  pacman packages from section 4 and run `./mach bootstrap --no-system-changes`.
* Mozilla ships its own .deb repackager: `./mach repackage deb` (`python/mozbuild/mozbuild/repackaging/deb.py`)
  runs `dpkg-buildpackage --host-arch=arm64` for aarch64 on an **amd64** host, optionally inside a
  buster-amd64 chroot at `/srv/buster-amd64` for `dpkg-shlibdeps`.
* Debian packaging (`firefox-esr` 153.5.1esr-1 in forky, `firefox` 161.0-1 in sid;
  `debian/rules` from sources.debian.org): configure gets
  `--target=$(DEB_HOST_GNU_TYPE) --host=$(DEB_BUILD_GNU_TYPE)` -- so cross configure flags are
  wired -- and the mipsel branch literally says "Try cross-compilation". **But**
  `debian/control` has zero `:native` annotations on Build-Depends (python3, rustc, cargo,
  clang, lld, nodejs, cbindgen, nasm...). `apt-get build-dep -a arm64` / `sbuild --host=arm64`
  would try to install arm64 compilers and fail. Cross-building the Debian package needs a
  patched `debian/control` (add `:native`) and `crossbuild-essential-arm64`; the Debian
  toolchain uses system clang/rust/cbindgen with `USE_SYSTEM_{zlib,ffi,libevent,nspr,vpx,nss}=1`
  and wasm sandboxing via `libc++-dev-wasm32`/`libclang-rt-dev-wasm32`.
* Firefox source: `https://archive.mozilla.org/pub/firefox/releases/<ver>/source/firefox-<ver>.source.tar.xz`
  (verified HEAD 200: 151.0 = 786 MB, dated 2026-05-18; 153.0 = 804 MB; 159.0.1 = 818 MB,
  dated 2026-11-03). Latest release on archive.mozilla.org is **159.0.1**; ESR line is 153.x
  (latest 153.8.0esr). Git mirror: `https://github.com/mozilla-firefox/firefox` (200);
  `hg.mozilla.org/mozilla-central` redirects to `hg-edge.mozilla.org` (302), still alive.
  Release tags on GitHub: `FIREFOX_<ver>_RELEASE`.

### (a) Mozilla native cross-compile (mach + mozconfig `--target=aarch64-linux-gnu` + forky sysroot)

Pros: this is exactly how Mozilla produces linux64-aarch64; full x86_64 speed (32 cores:
roughly 25-45 min for an opt build, more with LTO/PGO); sccache works; clang/rust from
`mach bootstrap` are what upstream tests. No emulation. Deterministic given pinned source +
`~/.mozbuild` toolchains + pinned sysroot tarball.

Cons: two sysroots needed (target forky arm64 + host; host can be the system or Mozilla's
`sysroot-x86_64-linux-gnu`). Bindgen (Rust FFI) needs `BINDGEN_CFLAGS` pointing at the sysroot
(configure derives `--sysroot` automatically from `--with-sysroot`). WASM sandboxed libraries
(`--with-wasi-sysroot`) need Mozilla's wasi sysroot (bootstrap fetches it) or
`--without-wasm-sandboxed-libraries`. Output is a `dist/firefox-*.tar.xz`, not a .deb.

Sketch (do not run yet):

```sh
# one-time
pacman -S --needed zip nasm sccache ccache ...     # section 4
export PATH="$HOME/.cargo/bin:$PATH"               # rustup (user-level)
cd src/firefox-159.0.1                             # or git checkout FIREFOX_159_0_1_RELEASE
/usr/bin/python3 ./mach --no-interactive bootstrap --application-choice browser --no-system-changes
# produce sysroot (section 5):  build/sysroot/out/sysroot-aarch64-linux-gnu.tar.zst -> ~/.mozbuild/sysroot-aarch64-linux-gnu
```

`build/mozconfigs/furifox-aarch64` (draft):

```
ac_add_options --enable-project=browser
ac_add_options --target=aarch64-linux-gnu
ac_add_options --with-sysroot=~/.mozbuild/sysroot-aarch64-linux-gnu   # forky arm64 (ours)
ac_add_options --enable-bootstrap=no-update   # use ~/.mozbuild clang/rust/cbindgen/nasm/node/wasi
ac_add_options --enable-default-toolkit=cairo-gtk3-wayland   # phone is Wayland (phosh); keep x11 if needed
ac_add_options --enable-optimize
ac_add_options --enable-rust-simd
ac_add_options --disable-debug
ac_add_options --disable-tests
ac_add_options --enable-release
ac_add_options --enable-lto=cross       # optional; slower link, faster binary
ac_add_options --with-ccache=sccache
ac_add_options --with-branding=browser/branding/furifox   # once branding/ exists
ac_add_options --with-app-name=furifox
ac_add_options --with-app-basename=Furifox
ac_add_options --with-distribution-id=org.furilabs
mk_add_options MOZ_OBJDIR=@TOPSRCDIR@/../../build/out/obj-aarch64
mk_add_options MOZ_MAKE_FLAGS="-j32"
export MOZ_APP_REMOTINGNAME=furifox
```

Then `./mach build && ./mach package` -> `obj-aarch64/dist/furifox-<ver>.linux-aarch64.tar.xz`.

### (b) Debian packaging build inside an arm64 container (emulated) or cross via dpkg

* Native-under-qemu: blocked today by the Waydroid binfmt conflict (needs root fix). Even when
  fixed, qemu-user is ~10-20x slower than native and single-threaded per emulated thread;
  Firefox on 32 emulated cores would take an estimated **12-30 h** per build (Debian's own
  arm64 buildds take 4-7 h on real hardware), with a high risk of qemu bugs in Rust/LLVM
  (qemu-user issues with large-RSS processes, `madvise`, io_uring). Not viable for iteration.
* Cross via `dpkg-buildpackage -a arm64` / `sbuild --host=arm64` in an amd64 forky container:
  Debian's `debian/rules` sets `--target/--host` correctly, but `debian/control` lacks `:native`
  markers, so build-dep resolution fails as shipped. It would need a maintained patch to
  `debian/control`, Debian's rust cross wrapper, and `libc++-dev-wasm32:arm64` quirks. The
  reward is a "proper" Debian source package. Reasonable as a *later* goal if FuriOS wants to
  ingest a source package, not as the primary path.

Pros of (b) in general: exact Debian system libs (nss/nspr/icu/vpx/libevent/ffi/zlib) and
dpkg-shlibdeps-correct `Depends`. Cons: slow or unsupported, hard to iterate, tied to Debian's
packaging cadence.

### (c) Hybrid: Mozilla cross build against the forky sysroot + lightweight own `debian/` (RECOMMENDED)

Build with (a) -- fast, upstream-blessed, cache-friendly -- against **our forky arm64 sysroot**
so headers/ABI match the phone (glibc 2.43, GTK 3.24.52, see section 3), then package
`dist/furifox-*.tar.xz` into `furifox_<ver>_arm64.deb` with a small `debian/` of our own:
`Package: furifox`, install prefix `/usr/lib/furifox`, launcher `/usr/bin/furifox`,
desktop file `org.furilabs.furifox.desktop` (app id), `MOZ_APP_REMOTINGNAME=furifox` and a
distinct profile dir (via `--with-app-name=furifox` the default profile base becomes
`~/.furifox` / `~/.mozilla/furifox`; confirm with `--with-app-basename` and `MOZ_APP_PROFILE`).
The .deb can be produced in the **same amd64 forky container** we built for the sysroot
(`furifox-sysroot-builder`, which already has `dpkg-dev debhelper fakeroot binutils-aarch64-linux-gnu`):

```sh
podman run --rm -v "$PWD:/work" furifox-sysroot-builder --entrypoint bash -c \
  'cd /work/packaging/deb && dpkg-buildpackage -us -uc -b --host-arch=arm64 -d'
```

`dpkg-shlibdeps` against the arm64 libs: add `dpkg --add-architecture arm64` + the runtime
packages (`libgtk-3-0t64:arm64`, etc.) to the image, or run shlibdeps with `-l` on the extracted
sysroot (Mozilla's deb.py uses a chroot for the same reason). Alternatively reuse
`./mach repackage deb --arch aarch64 ...` and just override name/paths via its templates
(`browser/installer/linux/app/debian/`).

Why (c): fastest iteration (minutes, not hours), no emulation dependency, reproducible
(pinned source tag + pinned sysroot snapshot + `~/.mozbuild` toolchain versions recorded by
`mach bootstrap`), while still producing a Debian-installable artifact whose shared-library
`Depends` are computed against forky. It is also what Mozilla's own linux64-aarch64 .deb
pipeline does, modulo the newer sysroot.

### Cross-cutting considerations

* **ccache/sccache**: use `sccache` (`ac_add_options --with-ccache=sccache`); it caches Rust too.
  Set `SCCACHE_DIR=~/.cache/sccache`, `SCCACHE_CACHE_SIZE=60G`. ccache works for C/C++ only.
* **glibc/GTK matching**: building against a *newer* sysroot than the phone would produce
  `GLIBC_2.xx` symbol versions the phone lacks. Forky today = glibc 2.43-7, GTK 3.24.52-3
  (section 3). Verify on the phone: `dpkg -s libc6 libgtk-3-0t64 | grep Version`, and pin the
  sysroot snapshot (`SNAPSHOT=`) to a date <= the phone's archive state. Building against Mozilla's
  default buster sysroot would also *run* on the phone (older glibc baseline) but would not let
  us link to forky system libs (VA-API/PipeWire/dav1d versions) -- so our own sysroot is right
  for Furifox.
* **Tests**: mochitest/reftest/web-platform tests need the built binary to run; they cannot run
  on the x86_64 host for an aarch64 build. Options: (1) run `xpcshell` tests under
  `qemu-aarch64 -L sysroot` (slow, flaky; needs the binfmt fix or explicit qemu invocation);
  (2) run tests **on the phone** via `./mach xpcshell-test --xre-path` with a copied dist +
  remote harness (ADB-less; ssh) -- not supported out of the box for desktop Linux, so expect
  scripting; (3) do a **parallel x86_64 build** of the same tree with the same patches for
  functional testing (mochitest etc. run natively), and use the aarch64 build for on-device
  smoke tests + benchmarks (bench/). Recommend (3) + on-device smoke/bench.
* **Reproducibility**: record `firefox` source tag, `~/.mozbuild` toolchain manifest
  (`mach artifact toolchain` versions in `build/`), sysroot `.packages` list (generated by our
  script), `rustup show`, and container image digests in `build/manifest.lock` (to create).

## 3. Debian forky (Debian 14 testing) state on 2026-11-28

`podman run --rm debian:forky cat /etc/debian_version` -> `forky/sid`,
`PRETTY_NAME="Debian GNU/Linux forky/sid"`, `VERSION_CODENAME=forky`.

Candidate versions (`apt-cache policy` after `apt-get update`, forky main; amd64 == arm64 for all):

| package | forky version |
|---|---|
| libc6 | 2.43-7 |
| libstdc++6 / gcc | 16.2.0-5 / 4:16.2.0-1 |
| libgtk-3-0t64 | 3.24.52-3 |
| libgtk-4-1 | 4.24.1+ds-1 |
| libglib2.0-0t64 | 2.90.1-2 |
| rustc / cargo | 1.99.1+dfsg1-1 |
| clang / llvm | 1:23.1-2 |
| libdrm2 | 2.4.134-3 |
| libgbm1 (mesa) | 26.2.7-1 |
| libva2 | 2.24.1-2 |
| libpipewire-0.3-0t64 | (binary renamed; `libpipewire-0.3-dev` exists) |
| libdbus-glib-1-2 | 0.116-1 |
| libffi8 | 3.8.0-2 |
| libxcb1 | 1.17.0-2+b2 |
| libwayland-client0 | 1.26.0-1 |
| libnss3 / libnspr4 | 2:3.134-1 / 2:4.41-1 |
| libicu78 | 78.3-2 |
| libevent-2.1-7t64 | 2.1.13-stable-1 |
| libdav1d7 / libaom3 / libwebp7 | 1.5.5-1 / 3.14.1-1 / 1.6.0-0.1 |
| libharfbuzz0b / libfreetype6 / libfontconfig1 / libpango-1.0-0 | 14.4.0+ds-1 / 2.15.0+dfsg-1 / 2.17.1-5 / 1.58.2-1 |
| libasound2t64 / libpulse0 / libsqlite3-0 | 1.2.16.1-2 / 17.0+dfsg1-3 / 3.54.1-2 |
| nasm / cbindgen | 3.01-1 / 0.29.4+ds-1 |
| gcc-aarch64-linux-gnu / crossbuild-essential-arm64 | 4:16.2.0-1 / 12.12 |
| mmdebstrap / debootstrap / sbuild | 1.7.0-8 / 1.0.145 / 0.91.11 |
| **firefox-esr** | **153.5.1esr-1** (forky); 153.8.0esr-1 in sid |
| **firefox** | not in forky; **161.0-1** in sid (sources.debian.org history: 153.0.3-1, 157.0.1-1, 161.0-1) |

Firefox-esr Build-Depends in forky (for our sysroot package list): debhelper-compat 12,
libx11-dev, libx11-xcb-dev, libxt-dev, libgtk-3-dev, libglib2.0-dev, libdrm-dev,
libstartup-notification0-dev, libjpeg-dev, zlib1g-dev, libreadline-dev, python3 (>= 3.8),
libnspr4-dev (>= 2:4.32~), libnss3-dev (>= 2:3.125~), libvpx-dev (>= 1.10.0), libdbus-1-dev,
libffi-dev, libevent-dev, libpulse-dev, libasound2-dev, nasm [amd64 i386], rustc (>= 1.90),
cargo (>= 1.90), llvm-dev, libclang-dev, clang, libc++-dev-wasm32, libclang-rt-dev-wasm32,
lld, cbindgen (>= 0.29.4), nodejs (>= 12.22.1), zip, unzip, locales, xvfb, ...

**Conclusion on the phone's "firefox 151.x"**: Firefox 151.0 was released 2026-05-18
(archive.mozilla.org). Debian forky never carried non-ESR `firefox` (sid had 151.x only
transiently around May-June 2026, and sources.debian.org lists 153.0.3-1 as the oldest sid
version still indexed). The phone's package is therefore most likely either a FuriLabs/FuriOS
rebuild of Debian's `firefox` source from that period or a Furi-specific package, not current
Debian. **Open question**: on the phone run `dpkg -s firefox | grep -E 'Version|Maintainer|Source'`
and `apt-cache policy firefox` to see the origin repository.

## 4. Installs performed and recommended

### Done now (user-space only, no rc files edited)

* `curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path --default-toolchain stable`
  (55 s). Before this, `~/.rustup/toolchains/stable-x86_64-unknown-linux-gnu` (rustc 1.99.1)
  existed but **no `rustup` binary**; now rustup 1.29.3 updated stable to rustc 1.100.1.
* `rustup target add aarch64-unknown-linux-gnu` -> "already up to date" (the target was
  present from an earlier install).
* `cargo install cbindgen --locked` -> cbindgen 0.29.4 in `~/.cargo/bin` (13 s).

Exact `rustup show` after the install:

```
Default host: x86_64-unknown-linux-gnu
rustup home:  ~/.rustup
installed toolchains: stable-x86_64-unknown-linux-gnu (active, default)
installed targets:    aarch64-unknown-linux-gnu, x86_64-unknown-linux-gnu
rustc 1.100.1 (20ddd0171 2026-11-25), cargo 1.100.1 (3acc79c0c 2026-11-05)
```

`~/.cargo/bin` is **not** on the user's PATH (`rustup`, `cargo`, `rustc`, `cbindgen` are not
found from a plain shell). Add `export PATH="$HOME/.cargo/bin:$PATH"` to the shell rc (fish/zsh/bash) or source `~/.cargo/env`. Note that `mach bootstrap` will also want
to manage rustup; with it already present it just adds the target.

### Recommended system packages (not installed; needs sudo)

```sh
sudo pacman -S --needed zip nasm cmake mercurial ccache sccache \
    qemu-user-static qemu-user-static-binfmt \
    aarch64-linux-gnu-gcc aarch64-linux-gnu-binutils aarch64-linux-gnu-glibc \
    debootstrap python-pip
```

Why each:
* `zip` -- required by Firefox packaging (omni.ja, `mach package`). Hard requirement.
* `nasm` -- required by configure for libjpeg-turbo/dav1d/aom asm (host tools and x86_64 test
  build); `mach bootstrap` can also fetch Mozilla's nasm, so optional if bootstrap is used.
* `cmake` -- not needed by Firefox; needed to build auxiliary tools (e.g. benchmarking helpers).
  Optional.
* `mercurial` -- only for `hg clone` of mozilla-central; optional since GitHub mirror /
  release tarballs are used.
* `ccache` -- C/C++ cache (optional if sccache is used).
* `sccache` -- recommended compiler cache; Mozilla's `--with-ccache=sccache`; caches Rust crates too.
* `qemu-user-static` + `qemu-user-static-binfmt` -- lets `podman run --arch arm64` execute arm64
  containers (needed for xpcshell-under-qemu, for `apt`-based verification of the resulting
  .deb in an arm64 forky container, and for strategy (b)). **Conflicts with Waydroid's binfmt
  entries** (section 1) -- stop `waydroid-container.service` during use.
* `aarch64-linux-gnu-gcc/-binutils/-glibc` -- not needed by Mozilla's clang-based cross build
  (clang + lld + sysroot are self-sufficient), but handy for `aarch64-linux-gnu-objdump`,
  `readelf`, and for quick test programs against the sysroot. Optional.
* `debootstrap` -- only if a *full* arm64 forky chroot (not a sysroot) is wanted on the host;
  our sysroot path uses mmdebstrap inside the container instead. Optional.
* `python-pip` -- `mach` creates its own venv and needs pip available for the system python
  (`/usr/bin/python3 -m pip`); check `python -m pip --version` first; Arch's `python-pip` provides it.

Also recommended (not packages): `lld` is already installed (23.1.5) -- configure will use
`~/.mozbuild/clang/bin/ld.lld` anyway when bootstrapped.

## 5. Sysroot container prepared

Files written:

* `build/sysroot/Containerfile` -- amd64 `debian:forky` image
  with mmdebstrap, debian-archive-keyring, zstd, dpkg-dev, debhelper, fakeroot,
  binutils-aarch64-linux-gnu (so the same image can later run `dpkg-buildpackage --host-arch=arm64`).
* `build/sysroot/build-sysroot.sh` -- forky-arm64 port of
  Mozilla's `build-sysroot.sh`: `mmdebstrap --variant=extract` (no emulation), Mozilla's
  path-include filters, relative-symlink fixup, package-name validation against the archive,
  `.packages` provenance list, `SNAPSHOT=` support for snapshot.debian.org pinning,
  output `build/sysroot/out/sysroot-aarch64-linux-gnu.tar.zst` (gitignored).

Runs performed (all under 5 min each):

* `podman build -t furifox-sysroot-builder -f build/sysroot/Containerfile build/sysroot`:
  67 s, image ~550 MB. All 54 `-dev` package names in the script resolve in forky/arm64
  (`linux-libc-dev` is Architecture: all in forky; fine).
* First full sysroot run: download of 426 .debs (199 MB) took 92-150 s; mmdebstrap's tarfilter
  needed `python3` in the image (added). Second run succeeded in 3 min 21 s and produced
  `build/sysroot/out/sysroot-aarch64-linux-gnu.tar.zst` (199 MB compressed, 677 MB extracted)
  plus `.packages` (426 exact package versions) and `.sources`.
* Bug found and fixed: forky is merged-/usr, and the `path-include=/lib/*` filter kept the
  contents of `/lib` but dropped the top-level `/lib -> usr/lib` symlink, so lld failed with
  `cannot find /lib/ld-linux-aarch64.so.1 inside <sysroot>` (glibc's `libc.so` linker script
  references it). The script now recreates `lib`, `lib64`, `bin`, `sbin -> usr/*` symlinks and
  checks `lib/ld-linux-aarch64.so.1` and `usr/lib/gcc/aarch64-linux-gnu/16/libgcc.a`.
  One harmless dangling symlink remains (`usr/lib/environment.d/99-environment.conf -> /etc/environment`).
* **Cross-compile smoke test passed** with the *host* toolchain (clang 23.1.5 + ld.lld) and the
  fixed sysroot, no Mozilla toolchain yet:

  ```sh
  S=.../sysroot-aarch64-linux-gnu
  export PKG_CONFIG_SYSROOT_DIR=$S PKG_CONFIG_LIBDIR=$S/usr/lib/aarch64-linux-gnu/pkgconfig:$S/usr/share/pkgconfig
  pkg-config --modversion gtk+-3.0 nss          # 3.24.52 / 3.132
  clang++ --target=aarch64-linux-gnu --sysroot=$S -fuse-ld=lld $(pkg-config --cflags --libs gtk+-3.0 nss) hello.cpp -o hello
  qemu-aarch64 -L $S ./hello                     # "hello aarch64 gtk 3.24 nss 3.132 v3"
  rustc --target aarch64-unknown-linux-gnu -C linker=clang -C link-arg=--target=aarch64-linux-gnu \
        -C link-arg=--sysroot=$S -C link-arg=-fuse-ld=lld r.rs -o r
  qemu-aarch64 -L $S ./r                         # "rust aarch64 ok aarch64"
  ```

  This confirms: glibc 2.43 + libstdc++-16 headers/libs, GTK3/NSS pkg-config files, crt objects,
  libgcc, and the Rust `aarch64-unknown-linux-gnu` std all work together, and qemu-user can run
  the result for quick checks. The same `--sysroot`/pkg-config environment is what Mozilla's
  configure derives from `--with-sysroot`.
* Final regenerated artifact (with the merged-usr fix baked in, run time 2 min 27 s):
  `build/sysroot/out/sysroot-aarch64-linux-gnu.tar.zst`, 207,972,899 bytes,
  sha256 `809dbb48da49ec8afd7a8dfa709b9b1e0434f47faa92b3026b2dc79507ba5d22`
  (deb.debian.org forky state of 2026-11-28, not snapshot-pinned; glibc 2.43-7, GTK 3.24.52-3,
  NSS 3.132-1, NSPR 4.40-1, libvpx 1.17.0-1, mesa 26.1.6-1, pipewire 1.6.11-2 per `.packages`).
* Note: the sysroot contains the *runtime* `.so` files too (needed for linking), so it doubles
  as a `qemu-aarch64 -L` root for xpcshell-style smoke tests (no X/Wayland display though).

Usage:

```sh
cd furifox
podman build -t furifox-sysroot-builder -f build/sysroot/Containerfile build/sysroot
mkdir -p build/sysroot/out
podman run --rm -v "$PWD/build/sysroot/out:/out" -e SNAPSHOT=20261128T000000Z furifox-sysroot-builder
mkdir -p ~/.mozbuild && tar --zstd -xf build/sysroot/out/sysroot-aarch64-linux-gnu.tar.zst -C ~/.mozbuild
```

## 6. Open questions

1. Phone package origin: `dpkg -s firefox` Maintainer/Version/Source on the FuriOS device;
   `dpkg -s libc6 libgtk-3-0t64 mesa-libgallium libpipewire-0.3-0t64` versions to pin the
   sysroot snapshot date (forky moves weekly).
2. Which Firefox version to base Furifox on: latest release (159.0.1 today, 160 due ~Dec 2026)
   vs ESR 153.x (what Debian forky ships, longer support). Affects clang/rust minimums.
3. Wayland-only vs x11+wayland toolkit on the phone (phosh = Wayland; x11 via Xwayland rarely needed).
4. WASM sandboxed libraries: use Mozilla's wasi sysroot (bootstrap) or disable
   (`--without-wasm-sandboxed-libraries`, slightly less secure, simpler cross build).
5. Whether to fix the Waydroid/binfmt conflict (root) to enable arm64 containers for .deb
   install testing and xpcshell runs, or rely on the phone for all runtime testing.
6. sccache cache location/size (recommend `~/.cache/sccache`, 60-100 GB) and where the
   source tree lives (`src/` is gitignored; ~5 GB source + 30 GB objdir).
7. PGO: Mozilla's shippable aarch64 build reuses the *x86_64* profile (`use-pgo: linux64-shippable/opt`);
   we can do the same later with an x86_64 profiling run.

## Appendix: raw observations

* `podman info`: rootless, crun, overlay on btrfs, cgroup v2, 32 CPUs, images in
  `~/.local/share/containers/storage` (several unrelated arm64 build images already present).
* Research scratch files (Mozilla taskcluster/mozconfig/configure excerpts, Debian rules/control,
  exported arm64 trixie rootfs) live in `/tmp/furifox-research/` (tmpfs, disposable).
