#!/usr/bin/env bash
# l10n-repack.sh — multi-locale Sorrel package from the finished release objdir (D27). WORKSTATION.
#
#   build/scripts/l10n-repack.sh [all]      fetch + repack (default)
#   build/scripts/l10n-repack.sh fetch      only fetch the Firefox l10n strings for this source tree
#   build/scripts/l10n-repack.sh repack     only repack (l10n checkout must be present)
#   build/scripts/l10n-repack.sh reset      remove all staged non-en-US locales from dist/bin
#   build/scripts/l10n-repack.sh locales    print the locale set that would be packaged
#
# What `./mach package-multi-locale --locales …` does, without mach and without compiling anything:
#   1. strings: browser/locales/l10n-changesets.json of the source tree pins ONE revision of the
#      mozilla-l10n/firefox-l10n git monorepo (all locales); it is shallow-fetched into
#      $SORREL_WORK/l10n/firefox-l10n (public repo, nothing is sent but the git protocol).
#   2. `make chrome-<loc>` for every locale (l10n merge + l10n_stage --mode=chrome into dist/bin),
#      with L10NBASEDIR pointing at that checkout (configure's default is ~/.mozbuild/l10n-central;
#      overriding it on the make command line avoids a reconfigure and any global state).
#   3. `make package` with MOZ_CHROME_MULTILOCALE="<locales>" -> res/multilocale.txt + locale
#      manifest entries for all locales; the result replaces dist/sorrel-<ver>.en-US.linux-aarch64.tar.xz
#      (the file name keeps "en-US": it is the AB_CD of the build, packaging/build-deb.sh picks it up).
# Brand: browser/branding/sorrel/locales/jar.mn takes brand.ftl/brand.properties from its en-US/
# directory for every locale (no `%` locale entries), so every locale says "Sorrel"; the l10n
# repo's browser/branding/official (= "Firefox") is never used. Checked after packaging.
# The previous en-US-only tarball is copied to <tarball>.bak before the first repack (a marker file
# <tarball>.l10n records which tarball is ours, so a repack of a repack never overwrites the backup).
# A later `mach build`/`mach package` rewrites the dist/bin chrome manifests without the locales:
# run this script again after every release build (docs/BUILDING.md).
# Safety: aborts if any ELF in dist/bin changed during the run (nothing may be recompiled/relinked).
# Locale set: config/l10n/locales (one per line; `all` = every locale of l10n-changesets.json built
# for linux64-aarch64); override with SORREL_LOCALES="ru uk …".
# Env (besides env.sh): SORREL_LOCALES, SORREL_L10N (l10n checkout); the old FURIFOX_LOCALES /
# FURIFOX_L10N names are still read for one release cycle.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=env.sh
source "$ROOT/build/scripts/env.sh"
OBJ="$SORREL_OBJDIR"
L10N="${SORREL_L10N:-${FURIFOX_L10N:-$SORREL_WORK/l10n/firefox-l10n}}"
CHANGESETS="$SORREL_SRC/browser/locales/l10n-changesets.json"
L10N_REPO=https://github.com/mozilla-l10n/firefox-l10n.git
cmd="${1:-all}"

# -I: the JSON is ours, but keep the interpreter isolated from the cwd anyway
all_locales() {
  python3 -I -c 'import json,sys
d = json.load(open(sys.argv[1]))
print(" ".join(sorted(k for k, v in d.items() if "linux64-aarch64" in v["platforms"])))' "$CHANGESETS"
}
revision() {
  python3 -I -c 'import json,sys
revs = {v["revision"] for v in json.load(open(sys.argv[1])).values()}
assert len(revs) == 1, revs
print(revs.pop())' "$CHANGESETS"
}
wanted_locales() {
  local spec
  spec="${SORREL_LOCALES:-${FURIFOX_LOCALES:-$(grep -v '^#' "$ROOT/config/l10n/locales" | tr '\n' ' ')}}"
  if [ "$(echo "$spec" | xargs)" = all ]; then all_locales; return; fi
  local avail=" $(all_locales) " out=()
  for l in $spec; do
    [ "$l" = en-US ] && continue
    case "$avail" in *" $l "*) out+=("$l");; *) echo "unknown locale: $l" >&2; exit 1;; esac
  done
  echo "${out[@]}"
}

fetch() {
  local rev; rev=$(revision)
  mkdir -p "$L10N"
  if [ ! -d "$L10N/.git" ]; then
    git -C "$L10N" init -q
    git -C "$L10N" remote add origin "$L10N_REPO"
  fi
  if [ "$(git -C "$L10N" rev-parse -q --verify HEAD 2>/dev/null || true)" != "$rev" ]; then
    git -C "$L10N" fetch -q --depth 1 origin "$rev"
    git -C "$L10N" -c advice.detachedHead=false checkout -q --force "$rev"
  fi
  echo "l10n: $L10N at $rev"
}

# Undo every chrome-<loc> staging in dist/bin (en-US is the build's own and stays).
reset_dist() {
  local b="$OBJ/dist/bin" l
  for l in $(all_locales); do
    [ "$l" = en-US ] && continue
    rm -rf "$b/localization/$l" "$b/browser/localization/$l" "$b/chrome/$l" "$b/browser/chrome/$l"
    rm -f "$b/chrome/$l.manifest" "$b/browser/chrome/$l.manifest"
    sed -i "\|^manifest chrome/$l\.manifest\$|d" "$b/chrome.manifest" "$b/browser/chrome.manifest"
  done
}

elf_state() { (cd "$OBJ/dist/bin" && find . -maxdepth 2 -type f \( -name '*.so' -o -name 'sorrel*' -o -name 'plugin-container' \) -printf '%p %s %T@\n' | sort); }

repack() {
  local locales tarball bak marker sum before
  locales=$(wanted_locales)
  [ -n "$locales" ] || { echo "empty locale set" >&2; exit 1; }
  [ -d "$L10N/.git" ] && [ "$(git -C "$L10N" rev-parse HEAD)" = "$(revision)" ] \
    || { echo "l10n checkout missing or not at $(revision): run '$0 fetch'" >&2; exit 1; }
  [ -s "$OBJ/dist/bin/libxul.so" ] || { echo "no finished build in $OBJ" >&2; exit 1; }
  tarball=$(ls -t "$OBJ"/dist/sorrel-*.linux-aarch64.tar.xz | head -1)
  bak="$tarball.bak"; marker="$tarball.l10n"
  # back up the tarball unless it is the output of an earlier repack (marker holds its sha256)
  sum=$(sha256sum "$tarball" | cut -d' ' -f1)
  if [ ! -f "$marker" ] || [ "$(head -1 "$marker")" != "$sum" ]; then
    cp --preserve=timestamps "$tarball" "$bak"
    echo "backup: $bak ($(du -h "$bak" | cut -f1))"
  fi
  before=$(elf_state)
  local log="$SORREL_WORK/l10n-repack.log"
  : > "$log"
  echo "repack: $(echo "$locales" | wc -w) locales: $locales"
  reset_dist
  # 2. chrome resources for every locale (parallel: l10n_stage locks the shared chrome manifests)
  # shellcheck disable=SC2046
  MOZ_CHROME_MULTILOCALE="$locales" make -C "$OBJ" -j"$(nproc)" $(printf 'chrome-%s ' $locales) \
    L10NBASEDIR="$L10N" >> "$log" 2>&1 || { tail -30 "$log"; exit 1; }
  # mach package-multi-locale also runs `tools` in browser/app (a no-op for Linux), kept for parity
  MOZ_CHROME_MULTILOCALE="$locales" make -C "$OBJ/browser/app" tools >> "$log" 2>&1 || { tail -30 "$log"; exit 1; }
  # 3. package with the multi-locale manifests
  MOZ_CHROME_MULTILOCALE="$locales" make -C "$OBJ" package >> "$log" 2>&1 || { tail -30 "$log"; exit 1; }
  if [ "$before" != "$(elf_state)" ]; then
    echo "ABORT: binaries in dist/bin changed during the repack (something was rebuilt), see $log" >&2
    exit 1
  fi
  verify "$tarball" "$locales"
  { sha256sum "$tarball" | cut -d' ' -f1; echo "$locales"; } > "$marker"
  echo "multi-locale: $tarball ($(du -h "$tarball" | cut -f1); en-US backup $(du -h "$bak" | cut -f1))"
}

# Packaged omni.ja: multilocale.txt lists the locales; brand strings are Sorrel in every locale.
verify() {
  local tarball="$1" locales="$2" tmp py
  tmp=$(mktemp -d)
  tar -xJf "$tarball" -C "$tmp" sorrel/omni.ja sorrel/browser/omni.ja
  py=$(make -s -C "$OBJ" echo-variable-PYTHON3)    # the build venv: has mozpack (omni.ja reader)
  # shellcheck disable=SC2086
  "$py" -I - "$tmp/sorrel" $locales <<'EOF' || { rm -rf "$tmp"; exit 1; }
import sys
from mozpack.mozjar import JarReader
app, locales = sys.argv[1], sys.argv[2:]
gre = JarReader(app + "/omni.ja")
browser = JarReader(app + "/browser/omni.ja")
packaged = gre["res/multilocale.txt"].read().decode().strip().split(",")
missing = sorted(set(locales + ["en-US"]) - set(packaged))
assert not missing, f"not in multilocale.txt: {missing}"
names = set(browser.entries)
bad = []
for loc in locales + ["en-US"]:
    ftl = browser[f"localization/{loc}/branding/brand.ftl"].read().decode()
    props = browser[f"chrome/{loc}/locale/branding/brand.properties"].read().decode()
    if "-brand-short-name = Sorrel" not in ftl or "brandShortName=Sorrel" not in props:
        bad.append(loc)
assert not bad, f"brand is not Sorrel in: {bad}"
print(f"verify: {len(packaged)} locales in multilocale.txt, brand Sorrel in all; "
      f"omni.ja {len(gre.entries)} + browser/omni.ja {len(names)} entries")
EOF
  rm -rf "$tmp"
}

case "$cmd" in
all)     fetch; repack ;;
fetch)   fetch ;;
repack)  repack ;;
reset)   reset_dist; echo "dist/bin: non-en-US locales removed (run 'make -C \$OBJ package' for an en-US tarball)" ;;
locales) wanted_locales ;;
*) sed -n '2,8p' "$0"; exit 1 ;;
esac
