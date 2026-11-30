#!/usr/bin/env bash
# build-deb.sh — assemble the binary package furifox_<version>_arm64.deb on the workstation.
#
#   packaging/build-deb.sh [TARBALL] [DEBIAN_REVISION]
#     TARBALL          default: newest $FURIFOX_OBJDIR/dist/furifox-*.linux-aarch64.tar.xz (mach package)
#     DEBIAN_REVISION  default: 0furifox1   → version 161.0-0furifox1
#
# No dpkg needed: a .deb is an ar archive (debian-binary, control.tar.xz, data.tar.xz). Output is
# reproducible (sorted, root-owned, fixed mtimes = SOURCE_DATE_EPOCH or the tarball's mtime).
# Layout (co-installable with the system firefox; nothing outside these paths):
#   /usr/lib/furifox/                    application (+ autoconfig loader, mobile-ui/ shell, furifox-pwa-runtime)
#   /usr/bin/furifox                     symlink
#   /usr/share/applications/furifox.desktop, /usr/share/icons/hicolor/*/apps/furifox*.{png,svg}
#   /usr/share/doc/furifox/copyright
# Install on the phone: sudo apt install ./furifox_*.deb    Remove: sudo apt remove furifox
# (user profiles in ~/.mozilla/furifox are never touched by the package).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../build/scripts/env.sh
source "$ROOT/build/scripts/env.sh"
TARBALL="${1:-$(ls -t "$FURIFOX_OBJDIR"/dist/furifox-*.linux-aarch64.tar.xz | head -1)}"
REV="${2:-0furifox1}"
OUTDIR="$FURIFOX_OBJDIR/dist"
# release packages are multi-locale (D27): build/scripts/l10n-repack.sh leaves <tarball>.l10n
if [ ! -f "$TARBALL.l10n" ] || [ "$(head -1 "$TARBALL.l10n")" != "$(sha256sum "$TARBALL" | cut -d' ' -f1)" ]; then
  echo "WARNING: $(basename "$TARBALL") is not the output of build/scripts/l10n-repack.sh (en-US only?)" >&2
fi
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(stat -c %Y "$TARBALL")}"

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/data/usr/lib" "$STAGE/data/usr/bin" "$STAGE/data/usr/share/applications" \
         "$STAGE/data/usr/share/icons" "$STAGE/data/usr/share/doc/furifox" "$STAGE/control"
tar -xJf "$TARBALL" -C "$STAGE/data/usr/lib"
APP="$STAGE/data/usr/lib/furifox"
[ -x "$APP/furifox" ] || { echo "tarball has no furifox/furifox" >&2; exit 1; }
UPSTREAM=$(sed -n 's/^Version=//p' "$APP/application.ini" | head -1)
VERSION="$UPSTREAM-$REV"

install -m 0644 "$ROOT/config/autoconfig/furifox-mobile-autoconfig.js" "$APP/furifox-mobile-autoconfig.js"
install -m 0644 "$ROOT/config/autoconfig/furifox-autoconfig-prefs.js" "$APP/defaults/pref/furifox-autoconfig-prefs.js"
# follow the OS language (D27; the locales come from build/scripts/l10n-repack.sh)
install -m 0644 "$ROOT/config/l10n/furifox-l10n-prefs.js" "$APP/defaults/pref/furifox-l10n-prefs.js"
install -m 0755 "$ROOT/packaging/furifox-pwa-runtime" "$APP/furifox-pwa-runtime"
# the mobile shell (D26): a chrome package next to the application, registered by the autoconfig
(cd "$ROOT/mobile-ui" && find . -type f -print0 | sort -z | while IFS= read -r -d '' f; do
  install -D -m 0644 "$f" "$APP/mobile-ui/${f#./}"
done)
# content hash of the shell as a marker file: the autoconfig compares it to decide whether the
# startup cache must be dropped (all packaged files get the same mtime, so mtimes cannot tell)
TREEHASH=$(cd "$APP/mobile-ui" && find . -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum | cut -c1-64)
: > "$APP/mobile-ui/.tree-$TREEHASH"
ln -s ../lib/furifox/furifox "$STAGE/data/usr/bin/furifox"
install -m 0644 "$ROOT/packaging/debian/furifox.desktop" "$STAGE/data/usr/share/applications/furifox.desktop"
cp -r "$ROOT/branding/icons/hicolor" "$STAGE/data/usr/share/icons/"
install -m 0644 "$ROOT/packaging/debian/copyright" "$STAGE/data/usr/share/doc/furifox/copyright"
chmod -R u+rwX,go+rX,go-w "$STAGE/data"

INSTALLED_KB=$(du -sk --apparent-size "$STAGE/data" | cut -f1)
# Depends: NEEDED libraries of the build mapped to forky packages (packaging/check-deps.sh
# re-derives the list on the phone); NSS/NSPR/ffvpx/sqlite are bundled.
cat > "$STAGE/control/control" <<EOF
Package: furifox
Version: $VERSION
Architecture: arm64
Maintainer: Vladislav Shadiuk <6992531+x-vlad-x@users.noreply.github.com>
Installed-Size: $INSTALLED_KB
Section: web
Priority: optional
Depends: libc6 (>= 2.43), libstdc++6 (>= 16), libgcc-s1, zlib1g, libasound2t64, libatk1.0-0t64, libcairo2, libcairo-gobject2, libdbus-1-3, libfontconfig1, libfreetype6, libgdk-pixbuf-2.0-0, libglib2.0-0t64, libgtk-3-0t64, libharfbuzz0b, libpango-1.0-0, libpangocairo-1.0-0, libx11-6, libx11-xcb1, libxcb1, libxcb-shm0, libxcomposite1, libxcursor1, libxdamage1, libxext6, libxfixes3, libxi6, libxrandr2, libxrender1, fontconfig, procps
Suggests: libpulse0 | pipewire-pulse, libavcodec63 | libavcodec62, mobile-config-firefox-furios (>= 5)
Provides: www-browser, gnome-www-browser
Description: Firefox optimised for FuriOS and the FuriPhone FLX1s and FLX1s+
 Furifox is a build of Mozilla Firefox for FuriOS (Phosh/Wayland on MediaTek
 MT6877): hardware video decoding (H.264, HEVC, VP9, VP8) through the MediaTek
 V4L2 decoder in the sandboxed media process, tuned defaults for the phone and
 its own touch interface (bottom toolbar, tabs tray, gestures, phone-sized
 settings). It installs next to the system
 firefox and uses its own profile directory (~/.mozilla/furifox).
EOF
(cd "$STAGE/data" && find . -type f -print0 | sort -z | xargs -0 md5sum | sed 's| \./| |') \
  > "$STAGE/control/md5sums"

TAR=(tar --sort=name --owner=0 --group=0 --numeric-owner --mtime="@$SOURCE_DATE_EPOCH" --format=gnu)
echo "2.0" > "$STAGE/debian-binary"
"${TAR[@]}" -C "$STAGE/control" -cf - . | xz -T0 -6 > "$STAGE/control.tar.xz"
"${TAR[@]}" -C "$STAGE/data" -cf - . | xz -T0 -6 > "$STAGE/data.tar.xz"
DEB="$OUTDIR/furifox_${VERSION}_arm64.deb"
rm -f "$DEB"
touch -d "@$SOURCE_DATE_EPOCH" "$STAGE/debian-binary" "$STAGE/control.tar.xz" "$STAGE/data.tar.xz"
(cd "$STAGE" && ar -rcD "$DEB" debian-binary control.tar.xz data.tar.xz)
echo "$DEB ($(du -h "$DEB" | cut -f1), installed ${INSTALLED_KB} KiB)"

# Symbols for offline profiling of the packaged build (tools/diag/perf_fold.py --distbin): the shipped
# ELFs are stripped and the objdir is overwritten by the next build, so keep .symtab-only copies
# (debug info dropped, ~10 % of the unstripped size) keyed by libxul's GNU build id. Outside the repo.
SYMROOT="${FURIFOX_SYMBOLS:-$HOME/furifox-work/symbols}"
OBJCOPY="$(command -v llvm-objcopy || echo "$HOME/.mozbuild/clang/bin/llvm-objcopy")"
BUILDID=$(llvm-readelf -n "$APP/libxul.so" 2>/dev/null | sed -n 's/.*Build ID: //p' | head -1)
if [ -n "$BUILDID" ] && [ -x "$OBJCOPY" ]; then
  SYMDIR="$SYMROOT/${VERSION}-${BUILDID:0:12}"
  mkdir -p "$SYMDIR"
  for f in "$APP"/*.so "$APP"/furifox "$APP"/furifox-bin; do
    src="$FURIFOX_OBJDIR/dist/bin/$(basename "$f")"
    [ -f "$src" ] || continue
    # only if the objdir file is the one that was packaged (same build id)
    a=$(llvm-readelf -n "$src" 2>/dev/null | sed -n 's/.*Build ID: //p' | head -1)
    b=$(llvm-readelf -n "$f" 2>/dev/null | sed -n 's/.*Build ID: //p' | head -1)
    [ -n "$a" ] && [ "$a" = "$b" ] && "$OBJCOPY" --strip-debug "$src" "$SYMDIR/$(basename "$f")"
  done
  echo "symbols: $SYMDIR (perf_fold.py --distbin $SYMDIR)"
fi
