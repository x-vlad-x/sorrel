#!/usr/bin/env bash
# check-rebase.sh — does the Sorrel patch series apply to another Firefox tag?
#
# Run on the workstation, from anywhere.
#
#   ci/check-rebase.sh FIREFOX_TAG [--fetch]
#     e.g. ci/check-rebase.sh FIREFOX_162_0_RELEASE --fetch
#
# Applies patches/firefox/series in order onto TAG using a temporary git index (git apply --cached
# --3way): the checkout, its working tree and branches are not touched. Prints OK / CONFLICT per
# patch and exits with the number of patches that do not apply. A clean result means the real
# rebase is `build/scripts/apply-patches.sh` on a fresh branch at TAG, then build + tests
# (tests/smoke/smoke_phone.sh, tests/video/run_scenarios.sh).
# Env: SORREL_SRC Firefox checkout (default $SORREL_WORK/firefox; the old FURIFOX_SRC is still read
# for one release cycle).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../build/scripts/work-dir.sh
. "$ROOT/build/scripts/work-dir.sh"
SRC="${SORREL_SRC:-${FURIFOX_SRC:-$SORREL_WORK/firefox}}"
TAG="${1:?Firefox tag, e.g. FIREFOX_162_0_RELEASE}"
if [ "${2:-}" = "--fetch" ]; then
  git -C "$SRC" fetch --filter=blob:none origin "refs/tags/$TAG:refs/tags/$TAG" || exit 100
fi
git -C "$SRC" rev-parse --verify -q "$TAG^{commit}" > /dev/null || { echo "unknown tag $TAG (try --fetch)" >&2; exit 100; }
IDX=$(mktemp)
trap 'rm -f "$IDX"' EXIT
export GIT_INDEX_FILE="$IDX"
git -C "$SRC" read-tree "$TAG"
bad=0
while IFS= read -r p; do
  case "$p" in ''|'#'*) continue ;; esac
  if out=$(git -C "$SRC" apply --cached --3way "$ROOT/patches/firefox/$p" 2>&1); then
    if grep -q "with conflicts" <<<"$out"; then echo "CONFLICT $p"; echo "$out" | sed 's/^/    /'; bad=$((bad + 1))
    else echo "OK       $p"; fi
  else
    echo "CONFLICT $p"; echo "$out" | sed 's/^/    /' | head -20; bad=$((bad + 1))
  fi
done < "$ROOT/patches/firefox/series"
echo "$bad patch(es) need attention for $TAG"
exit $bad
