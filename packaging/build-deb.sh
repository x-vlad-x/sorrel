#!/usr/bin/env bash
# build-deb.sh — assemble the binary package sorrel_<version>_arm64.deb on the workstation.
#
#   packaging/build-deb.sh [TARBALL] [DEBIAN_REVISION]
#     TARBALL          default (also when ""): newest $SORREL_OBJDIR/dist/sorrel-*.linux-aarch64.tar.xz
#     DEBIAN_REVISION  default: 1   → version 161.0-1
#
# No dpkg needed: a .deb is an ar archive (debian-binary, control.tar.xz, data.tar.xz). Output is
# reproducible (sorted, root-owned, fixed mtimes = SOURCE_DATE_EPOCH or the tarball's mtime).
# The file is written to $SORREL_OBJDIR/dist.
#
# sorrel (co-installable with the system firefox; nothing outside these paths):
#   /usr/lib/sorrel/                     application (+ mobile UI autoconfig, mobile-ui/ shell,
#                                        sorrel-pwa-runtime)
#   /usr/bin/sorrel                      launcher (packaging/sorrel-launcher: sets MOZ_APP_LAUNCHER,
#                                        then exec /usr/lib/sorrel/sorrel)
#   /usr/bin/sorrel-pwa-runtime          symlink
#   /usr/share/applications/sorrel.desktop, /usr/share/icons/hicolor/*/apps/sorrel*.{png,svg}
#   /usr/share/metainfo/io.github.x_vlad_x.Sorrel.metainfo.xml, /usr/share/doc/sorrel/copyright
# Install on the phone: sudo apt install ./sorrel_*.deb
# Remove: sudo apt remove sorrel (user profiles are never touched by the package).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../build/scripts/env.sh
source "$ROOT/build/scripts/env.sh"
TARBALL="${1:-}"
if [ -z "$TARBALL" ]; then
  TARBALL=$(ls -t "$SORREL_OBJDIR"/dist/sorrel-*.linux-aarch64.tar.xz 2>/dev/null | head -1 || true)
  [ -n "$TARBALL" ] || { echo "no $SORREL_OBJDIR/dist/sorrel-*.linux-aarch64.tar.xz (run mach package)" >&2; exit 1; }
fi
REV="${2:-1}"
OUTDIR="$SORREL_OBJDIR/dist"
MAINTAINER="Vladislav Shadiuk <6992531+x-vlad-x@users.noreply.github.com>"
DISCLAIMER="Sorrel, an independent web browser for the FuriPhone FLX1s, built from the Mozilla Firefox source code. Not affiliated with Mozilla or FuriLabs. Firefox is a trademark of the Mozilla Foundation."
# release packages are multi-locale (D27): build/scripts/l10n-repack.sh leaves <tarball>.l10n
if [ ! -f "$TARBALL.l10n" ] || [ "$(head -1 "$TARBALL.l10n")" != "$(sha256sum "$TARBALL" | cut -d' ' -f1)" ]; then
  echo "WARNING: $(basename "$TARBALL") is not the output of build/scripts/l10n-repack.sh (en-US only?)" >&2
fi
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(stat -c %Y "$TARBALL")}"

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
S="$STAGE/sorrel"   # each package: $pkg/data, $pkg/control
mkdir -p "$S/data/usr/lib" "$S/data/usr/bin" "$S/data/usr/share/applications" \
         "$S/data/usr/share/icons" "$S/data/usr/share/metainfo" "$S/data/usr/share/doc/sorrel" "$S/control"
tar -xJf "$TARBALL" -C "$S/data/usr/lib"
APP="$S/data/usr/lib/sorrel"
[ -x "$APP/sorrel" ] || { echo "tarball has no sorrel/sorrel" >&2; exit 1; }
UPSTREAM=$(sed -n 's/^Version=//p' "$APP/application.ini" | head -1)
VERSION="$UPSTREAM-$REV"

install -m 0644 "$ROOT/config/autoconfig/mobile-ui-autoconfig.js" "$APP/mobile-ui-autoconfig.js"
install -m 0644 "$ROOT/config/autoconfig/mobile-ui-autoconfig-prefs.js" "$APP/defaults/pref/mobile-ui-autoconfig-prefs.js"
# follow the OS language (D27; the locales come from build/scripts/l10n-repack.sh)
install -m 0644 "$ROOT/config/l10n/sorrel-l10n-prefs.js" "$APP/defaults/pref/sorrel-l10n-prefs.js"
install -m 0755 "$ROOT/packaging/sorrel-pwa-runtime" "$APP/sorrel-pwa-runtime"
# the mobile shell (D26): a chrome package next to the application, registered by the autoconfig
(cd "$ROOT/mobile-ui" && find . -type f -print0 | sort -z | while IFS= read -r -d '' f; do
  install -D -m 0644 "$f" "$APP/mobile-ui/${f#./}"
done)
# content hash of the shell as a marker file: the autoconfig compares it to decide whether the
# startup cache must be dropped (all packaged files get the same mtime, so mtimes cannot tell)
TREEHASH=$(cd "$APP/mobile-ui" && find . -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum | cut -c1-64)
: > "$APP/mobile-ui/.tree-$TREEHASH"
install -m 0755 "$ROOT/packaging/sorrel-launcher" "$S/data/usr/bin/sorrel"
ln -s ../lib/sorrel/sorrel-pwa-runtime "$S/data/usr/bin/sorrel-pwa-runtime"
install -m 0644 "$ROOT/packaging/debian/sorrel.desktop" "$S/data/usr/share/applications/sorrel.desktop"
cp -r "$ROOT/branding/icons/hicolor" "$S/data/usr/share/icons/"
install -m 0644 "$ROOT/packaging/debian/io.github.x_vlad_x.Sorrel.metainfo.xml" "$S/data/usr/share/metainfo/"
install -m 0644 "$ROOT/packaging/debian/copyright" "$S/data/usr/share/doc/sorrel/copyright"

chmod -R u+rwX,go+rX,go-w "$S/data"

# Depends: NEEDED libraries of the build mapped to forky packages (packaging/check-deps.sh
# re-derives the list on the phone); NSS/NSPR/ffvpx/sqlite are bundled.
cat > "$S/control/control" <<EOF
Package: sorrel
Version: $VERSION
Architecture: arm64
Maintainer: $MAINTAINER
Installed-Size: $(du -sk --apparent-size "$S/data" | cut -f1)
Section: web
Priority: optional
Depends: libc6 (>= 2.43), libstdc++6 (>= 16), libgcc-s1, zlib1g, libasound2t64, libatk1.0-0t64, libcairo2, libcairo-gobject2, libdbus-1-3, libfontconfig1, libfreetype6, libgdk-pixbuf-2.0-0, libglib2.0-0t64, libgtk-3-0t64, libharfbuzz0b, libpango-1.0-0, libpangocairo-1.0-0, libx11-6, libx11-xcb1, libxcb1, libxcb-shm0, libxcomposite1, libxcursor1, libxdamage1, libxext6, libxfixes3, libxi6, libxrandr2, libxrender1, fontconfig, procps
Suggests: libpulse0 | pipewire-pulse, libavcodec63 | libavcodec62, mobile-config-firefox-furios (>= 5)
Provides: www-browser, gnome-www-browser
Homepage: https://github.com/x-vlad-x/sorrel
Description: web browser for the FuriPhone FLX1s and FLX1s+
 $DISCLAIMER
 .
 Made for FuriOS (Phosh/Wayland on MediaTek MT6877): hardware video decoding
 (H.264, HEVC, VP9, VP8) through the MediaTek V4L2 decoder in the sandboxed
 media process, tuned defaults for the phone and its own touch interface
 (bottom toolbar, tabs tray, gestures, phone-sized settings). It installs next
 to the system firefox and uses its own profile directory (~/.config/sorrel).
EOF
TAR=(tar --sort=name --owner=0 --group=0 --numeric-owner --mtime="@$SOURCE_DATE_EPOCH" --format=gnu)
# build_deb PKGDIR NAME -> $OUTDIR/<name>_<version>_arm64.deb
build_deb() {
  local d="$1" name="$2" deb
  (cd "$d/data" && find . -type f -print0 | sort -z | xargs -0 -r md5sum | sed 's| \./| |') > "$d/control/md5sums"
  chmod 0644 "$d/control/control" "$d/control/md5sums"
  echo "2.0" > "$d/debian-binary"
  "${TAR[@]}" -C "$d/control" -cf - . | xz -T0 -6 > "$d/control.tar.xz"
  "${TAR[@]}" -C "$d/data" -cf - . | xz -T0 -6 > "$d/data.tar.xz"
  deb="$OUTDIR/${name}_${VERSION}_arm64.deb"
  rm -f "$deb"
  touch -d "@$SOURCE_DATE_EPOCH" "$d/debian-binary" "$d/control.tar.xz" "$d/data.tar.xz"
  (cd "$d" && ar -rcD "$deb" debian-binary control.tar.xz data.tar.xz)
  echo "$deb ($(du -h "$deb" | cut -f1), installed $(sed -n 's/^Installed-Size: //p' "$d/control/control") KiB)"
}
mkdir -p "$OUTDIR"
build_deb "$S" sorrel

# Symbols for offline profiling of the packaged build (tools/diag/perf_fold.py --distbin): the shipped
# ELFs are stripped and the objdir is overwritten by the next build, so keep .symtab-only copies
# (debug info dropped, ~10 % of the unstripped size) keyed by libxul's GNU build id. Outside the repo.
SYMROOT="${SORREL_SYMBOLS:-$SORREL_WORK/symbols}"
OBJCOPY="$(command -v llvm-objcopy || echo "$HOME/.mozbuild/clang/bin/llvm-objcopy")"
BUILDID=$(llvm-readelf -n "$APP/libxul.so" 2>/dev/null | sed -n 's/.*Build ID: //p' | head -1 || true)
if [ -n "$BUILDID" ] && [ -x "$OBJCOPY" ]; then
  SYMDIR="$SYMROOT/${VERSION}-${BUILDID:0:12}"
  mkdir -p "$SYMDIR"
  for f in "$APP"/*.so "$APP"/sorrel "$APP"/sorrel-bin; do
    src="$SORREL_OBJDIR/dist/bin/$(basename "$f")"
    [ -f "$src" ] || continue
    # only if the objdir file is the one that was packaged (same build id)
    a=$(llvm-readelf -n "$src" 2>/dev/null | sed -n 's/.*Build ID: //p' | head -1)
    b=$(llvm-readelf -n "$f" 2>/dev/null | sed -n 's/.*Build ID: //p' | head -1)
    [ -n "$a" ] && [ "$a" = "$b" ] && "$OBJCOPY" --strip-debug "$src" "$SYMDIR/$(basename "$f")"
  done
  echo "symbols: $SYMDIR (perf_fold.py --distbin $SYMDIR)"
fi
