#!/usr/bin/env bash
# build-deb.sh — assemble the binary packages sorrel_<version>_arm64.deb and the transitional
# furifox_<version>_arm64.deb on the workstation.
#
#   packaging/build-deb.sh [TARBALL] [DEBIAN_REVISION]
#     TARBALL          default (also when ""): newest $SORREL_OBJDIR/dist/sorrel-*.linux-aarch64.tar.xz
#     DEBIAN_REVISION  default: 1   → version 161.0-1
#
# No dpkg needed: a .deb is an ar archive (debian-binary, control.tar.xz, data.tar.xz). Output is
# reproducible (sorted, root-owned, fixed mtimes = SOURCE_DATE_EPOCH or the tarball's mtime).
# Both files are written to $SORREL_OBJDIR/dist.
#
# sorrel (co-installable with the system firefox; nothing outside these paths):
#   /usr/lib/sorrel/                     application (+ mobile UI autoconfig, mobile-ui/ shell,
#                                        sorrel-pwa-runtime)
#   /usr/bin/sorrel                      launcher (packaging/sorrel-launcher: one-time move of a
#                                        Furifox profile folder, then exec /usr/lib/sorrel/sorrel)
#   /usr/bin/sorrel-pwa-runtime          symlink
#   /usr/share/applications/sorrel.desktop, /usr/share/icons/hicolor/*/apps/sorrel*.{png,svg}
#   /usr/share/metainfo/io.github.x_vlad_x.Sorrel.metainfo.xml, /usr/share/doc/sorrel/copyright
# furifox (transitional, Depends: sorrel (= same version); Sorrel was called Furifox up to
# 161.0-0furifox9, which installed everything below /usr/lib/furifox, no /etc files, no conffiles,
# no maintainer scripts):
#   /usr/bin/furifox -> sorrel                          old command
#   /usr/lib/furifox -> /usr/lib/sorrel                 old install dir; firefoxpwa runtimes and
#                                                       scripts use absolute paths below it. Was a
#                                                       real directory: dpkg-maintscript-helper
#                                                       dir_to_symlink in preinst/postinst/postrm
#   /usr/lib/sorrel/furifox -> sorrel                   so /usr/lib/furifox/furifox still starts
#   /usr/lib/sorrel/furifox-pwa-runtime -> sorrel-pwa-runtime   old documented command
#   /usr/share/applications/furifox.desktop             hidden (NoDisplay) entry for default-browser
#                                                       settings and pinned favourites
#   /usr/share/doc/furifox/copyright
# Install on the phone: sudo apt install ./sorrel_*.deb ./furifox_*.deb
# Remove: sudo apt remove furifox sorrel (user profiles are never touched by the packages).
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
# First version of the transitional furifox package; every furifox below it is the real browser.
TRANSITION="161.0-1~"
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
F="$STAGE/furifox"
mkdir -p "$S/data/usr/lib" "$S/data/usr/bin" "$S/data/usr/share/applications" \
         "$S/data/usr/share/icons" "$S/data/usr/share/metainfo" "$S/data/usr/share/doc/sorrel" "$S/control" \
         "$F/data/usr/lib/sorrel" "$F/data/usr/bin" "$F/data/usr/share/applications" \
         "$F/data/usr/share/doc/furifox" "$F/control"
tar -xJf "$TARBALL" -C "$S/data/usr/lib"
APP="$S/data/usr/lib/sorrel"
[ -x "$APP/sorrel" ] || { echo "tarball has no sorrel/sorrel" >&2; exit 1; }
UPSTREAM=$(sed -n 's/^Version=//p' "$APP/application.ini" | head -1)
VERSION="$UPSTREAM-$REV"
# Breaks/dir_to_symlink below assume that this build is not older than the transition.
if command -v dpkg >/dev/null; then
  dpkg --compare-versions "$VERSION" ge "$TRANSITION" || { echo "version $VERSION < $TRANSITION" >&2; exit 1; }
else
  # without dpkg (workstation): upstream must be >= 161.0, and with 161.0 the revision >= 1
  if [ "$UPSTREAM" != 161.0 ] && [ "$(printf '%s\n' "$UPSTREAM" 161.0 | sort -V | head -1)" = "$UPSTREAM" ]; then
    echo "version $VERSION < $TRANSITION" >&2; exit 1
  fi
  case "$UPSTREAM-$REV" in 161.0-0*|161.0-~*) echo "version $VERSION < $TRANSITION" >&2; exit 1;; esac
fi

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

# transitional furifox: compat paths only (see the header)
ln -s sorrel "$F/data/usr/bin/furifox"
ln -s /usr/lib/sorrel "$F/data/usr/lib/furifox"
ln -s sorrel "$F/data/usr/lib/sorrel/furifox"
ln -s sorrel-pwa-runtime "$F/data/usr/lib/sorrel/furifox-pwa-runtime"
install -m 0644 "$ROOT/packaging/debian/furifox.desktop" "$F/data/usr/share/applications/furifox.desktop"
install -m 0644 "$ROOT/packaging/debian/copyright" "$F/data/usr/share/doc/furifox/copyright"
# /usr/lib/furifox: directory in the old package, symlink now; dpkg does not switch it by itself
for script in preinst postinst postrm; do
  cat > "$F/control/$script" <<EOF
#!/bin/sh
set -e
dpkg-maintscript-helper dir_to_symlink /usr/lib/furifox /usr/lib/sorrel $TRANSITION -- "\$@"
EOF
  chmod 0755 "$F/control/$script"
done
chmod -R u+rwX,go+rX,go-w "$S/data" "$F/data"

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
Breaks: furifox (<< $TRANSITION)
Replaces: furifox (<< $TRANSITION)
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
 Sorrel was previously called Furifox; its profile is taken over on the first
 start.
EOF
cat > "$F/control/control" <<EOF
Package: furifox
Version: $VERSION
Architecture: arm64
Maintainer: $MAINTAINER
Installed-Size: $(du -sk --apparent-size "$F/data" | cut -f1)
Section: oldlibs
Priority: optional
Depends: sorrel (= $VERSION)
Homepage: https://github.com/x-vlad-x/sorrel
Description: transitional package; Furifox is now called Sorrel
 This package keeps the old command, the old installation path (used by
 PWAsForFirefox web apps) and a hidden launcher entry (used by default browser
 settings and pinned favourites) of Furifox working with Sorrel. It can be
 removed once Sorrel is set as the default browser again.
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
build_deb "$F" furifox

# Symbols for offline profiling of the packaged build (tools/diag/perf_fold.py --distbin): the shipped
# ELFs are stripped and the objdir is overwritten by the next build, so keep .symtab-only copies
# (debug info dropped, ~10 % of the unstripped size) keyed by libxul's GNU build id. Outside the repo.
SYMROOT="${SORREL_SYMBOLS:-${FURIFOX_SYMBOLS:-$SORREL_WORK/symbols}}"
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
