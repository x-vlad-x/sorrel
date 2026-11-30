#!/bin/sh
# Furifox: create a Debian forky arm64 sysroot for cross-compiling Firefox with
# Mozilla's clang toolchain (mozconfig: --target=aarch64-linux-gnu --with-sysroot=...).
#
# Modeled on mozilla-central taskcluster/scripts/misc/build-sysroot.sh, but:
#   * dist defaults to forky (Debian 14 testing) to match FuriOS forky's glibc/GTK,
#   * package set = Debian firefox-esr Build-Depends (-dev packages) + Mozilla's base set,
#   * no CPU emulation needed: mmdebstrap --variant=extract only unpacks .debs.
#
# Usage (inside the furifox-sysroot-builder image, see Containerfile):
#   podman run --rm -v "$PWD/build/sysroot/out:/out:Z" furifox-sysroot-builder [extra-packages...]
# Env:
#   ARCH      Debian arch (default arm64)
#   DIST      Debian suite (default forky)
#   SNAPSHOT  snapshot.debian.org timestamp (e.g. 20261128T000000Z) for reproducibility;
#             when unset, deb.debian.org/$DIST is used (moving target!)
#   MIRROR    override repo URL entirely
#   OUT       output directory (default /out)
#   NAME      sysroot name (default sysroot-aarch64-linux-gnu, matching Mozilla's naming)
# Output:
#   $OUT/$NAME.tar.zst      the sysroot
#   $OUT/$NAME.packages     resolved package list (name version arch) for provenance
#   $OUT/$NAME.sources      the apt sources line(s) used
set -eu

ARCH=${ARCH:-arm64}
DIST=${DIST:-forky}
OUT=${OUT:-/out}
NAME=${NAME:-sysroot-aarch64-linux-gnu}
GCC_VERSION=${GCC_VERSION:-16}   # forky ships gcc 16 -> libstdc++-16-dev / libgcc-16-dev

if [ -n "${MIRROR:-}" ]; then
  repo_url=$MIRROR
elif [ -n "${SNAPSHOT:-}" ]; then
  repo_url=https://snapshot.debian.org/archive/debian/$SNAPSHOT
else
  repo_url=http://deb.debian.org/debian
fi

# Mozilla's base set (build-sysroot.sh) adapted to forky package names.
base_packages="
  linux-libc-dev
  libc6-dev
  libstdc++-${GCC_VERSION}-dev
  libgcc-${GCC_VERSION}-dev
  libasound2-dev
  libfontconfig-dev
  libfreetype-dev
  libgtk-3-dev
  libpango1.0-dev
  libpulse-dev
  libx11-xcb-dev
  libxt-dev
"

# Debian firefox-esr 153.x Build-Depends (forky) + furifox extras (VA-API, PipeWire,
# Wayland/DRM/GBM for the phone, system codecs). Keep in sync with docs/research/build-environment.md.
ff_packages="
  libx11-dev
  libglib2.0-dev
  libdrm-dev
  libgbm-dev
  libegl-dev
  libgl-dev
  libgles-dev
  libstartup-notification0-dev
  libjpeg-dev
  libpng-dev
  zlib1g-dev
  libnspr4-dev
  libnss3-dev
  libvpx-dev
  libdbus-1-dev
  libdbus-glib-1-dev
  libffi-dev
  libevent-dev
  libicu-dev
  libpixman-1-dev
  libwayland-dev
  libxkbcommon-dev
  libva-dev
  libpipewire-0.3-dev
  libdav1d-dev
  libaom-dev
  libwebp-dev
  libxrandr-dev
  libxcomposite-dev
  libxdamage-dev
  libxcursor-dev
  libxi-dev
  libxext-dev
  libxfixes-dev
  libxrender-dev
  libxtst-dev
  libxss-dev
  libharfbuzz-dev
  libgraphite2-dev
  libsqlite3-dev
  libnotify-dev
  libproxy-dev
"

packages="$base_packages $ff_packages $*"

mkdir -p "$OUT"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sysroot="$work/$NAME"

echo "deb $repo_url $DIST main" > "$OUT/$NAME.sources"
echo "== sysroot: arch=$ARCH dist=$DIST repo=$repo_url name=$NAME" >&2

# Drop package names that do not exist in this suite/arch (warn instead of failing),
# so that package renames in testing do not break the whole run.
aptroot="$work/aptroot"
mkdir -p "$aptroot/etc/apt/preferences.d" "$aptroot/etc/apt/sources.list.d" \
         "$aptroot/var/lib/apt/lists/partial" "$aptroot/var/cache/apt/archives/partial" \
         "$aptroot/var/lib/dpkg"
: > "$aptroot/var/lib/dpkg/status"
cp "$OUT/$NAME.sources" "$aptroot/etc/apt/sources.list"
APT_OPTS="-o Dir=$aptroot -o Dir::Etc::SourceList=$aptroot/etc/apt/sources.list \
  -o Dir::State::status=$aptroot/var/lib/dpkg/status \
  -o APT::Architecture=$ARCH -o APT::Architectures::=$ARCH \
  -o Dir::Etc::TrustedParts=/usr/share/keyrings \
  -o APT::Install-Recommends=false -o Acquire::Languages=none"
# shellcheck disable=SC2086
apt-get $APT_OPTS update -qq
selected=""
for p in $packages; do
  # shellcheck disable=SC2086
  if apt-cache $APT_OPTS show "$p" >/dev/null 2>&1; then
    selected="$selected $p"
  else
    echo "WARNING: package $p not found in $DIST/$ARCH, skipping" >&2
  fi
done

# Provenance: exact versions apt would pick (best effort; does not download anything).
# shellcheck disable=SC2086
apt-get $APT_OPTS install --print-uris -y --no-install-recommends $selected 2>/dev/null \
  | sed -n "s/^'[^']*' \([^ ]*\)\.deb .*/\1/p" | sort > "$OUT/$NAME.packages" || true

# Extract-only bootstrap: no maintainer scripts run, hence no qemu needed.
# Only keep headers, libraries and pkg-config files (Mozilla's filter list).
# The sources line is fed on stdin ("-"): a file argument ending in .sources would be
# parsed as deb822 by mmdebstrap. Mount/unshare warnings inside rootless podman are harmless
# for the extract variant.
echo "deb $repo_url $DIST main" | mmdebstrap \
  --mode=root \
  --architectures="$ARCH" \
  --variant=extract \
  --include="$(echo $selected | tr ' ' ,)" \
  --aptopt='Apt::Install-Recommends "false"' \
  "$DIST" \
  "$sysroot" \
  - \
  --dpkgopt=path-exclude="*" \
  --dpkgopt=path-include="/lib/*" \
  --dpkgopt=path-exclude="/lib/systemd/*" \
  --dpkgopt=path-include="/lib64/*" \
  --dpkgopt=path-include="/usr/include/*" \
  --dpkgopt=path-include="/usr/lib/*" \
  --dpkgopt=path-include="/usr/lib64/*" \
  --dpkgopt=path-exclude="/usr/lib/debug/*" \
  --dpkgopt=path-exclude="/usr/lib/python*" \
  --dpkgopt=path-exclude="/usr/lib/*/perl" \
  --dpkgopt=path-include="/usr/share/pkgconfig/*" \
  --keyring=/usr/share/keyrings/debian-archive-keyring.gpg \
  -v

# Files created despite path-exclude=*
rm -rf "$sysroot/etc" "$sysroot/dev" "$sysroot/tmp" "$sysroot/var" "$sysroot/run" "$sysroot/proc" "$sysroot/sys"
find "$sysroot" -depth -type d -empty -delete

# forky is merged-/usr: libc.so's linker script references /lib/ld-linux-aarch64.so.1 and
# the dynamic loader path is /lib/..., but the top-level /lib -> usr/lib symlink is dropped by
# the path filters above (it is not matched by "/lib/*"). Recreate the merged-usr symlinks.
for d in lib lib64 bin sbin; do
  if [ ! -e "$sysroot/$d" ] && [ -d "$sysroot/usr/$d" ]; then
    ln -s "usr/$d" "$sysroot/$d"
  fi
done

# Make absolute symlinks relative so they resolve inside the sysroot (not on the host).
find "$sysroot" -type l | while read -r l; do
  t=$(readlink "$l")
  case "$t" in
  /*)
    rel=$(dirname "${l#"$sysroot"}" | sed 's,[^/],,g;s,/,../,g;s,/$,,')
    ln -sf "$rel$t" "$l"
    ;;
  esac
done

# Sanity: these must exist for Mozilla's configure to accept the sysroot.
for f in usr/include/stdio.h usr/lib/aarch64-linux-gnu/libc.so usr/include/c++/$GCC_VERSION/vector \
         usr/lib/aarch64-linux-gnu/pkgconfig/gtk+-3.0.pc lib/ld-linux-aarch64.so.1 \
         usr/lib/gcc/aarch64-linux-gnu/$GCC_VERSION/libgcc.a; do
  [ -e "$sysroot/$f" ] || echo "WARNING: $f missing in sysroot" >&2
done

( cd "$work" && tar --zstd -cf "$OUT/$NAME.tar.zst" "$NAME" )
du -sh "$OUT/$NAME.tar.zst" >&2
echo "== done: $OUT/$NAME.tar.zst ($(wc -l < "$OUT/$NAME.packages") packages listed in $NAME.packages)" >&2
