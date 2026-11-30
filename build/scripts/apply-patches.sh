#!/usr/bin/env bash
# apply-patches.sh — apply patches/firefox/series onto a clean Firefox checkout as commits.
#
# Run on the workstation, from anywhere.
#
#   build/scripts/apply-patches.sh [FIREFOX_CHECKOUT] [BRANCH]
#
# Environment:
#   SORREL_SRC   Firefox checkout when FIREFOX_CHECKOUT is not given (default $SORREL_WORK/firefox)
#   SORREL_BASE  upstream tag to branch from (default FIREFOX_161_0_RELEASE)
# The old FURIFOX_SRC / FURIFOX_BASE / FURIFOX_WORK names are still read for one release cycle.
#
# Creates BRANCH (default sorrel-161) at SORREL_BASE (default FIREFOX_161_0_RELEASE) and
# `git am`s every patch from the series. Refuses to run on a dirty tree or an existing branch,
# so it never destroys work. On a conflict git am stops; resolve, `git am --continue`, then
# re-export with build/scripts/export-patches.sh.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=work-dir.sh
. "$ROOT/build/scripts/work-dir.sh"
SRC="${1:-${SORREL_SRC:-${FURIFOX_SRC:-$SORREL_WORK/firefox}}}"
BRANCH="${2:-sorrel-161}"
BASE="${SORREL_BASE:-${FURIFOX_BASE:-FIREFOX_161_0_RELEASE}}"
SERIES="$ROOT/patches/firefox/series"

[ -z "$(git -C "$SRC" status --porcelain --untracked-files=no)" ] || { echo "$SRC is dirty" >&2; exit 1; }
if git -C "$SRC" rev-parse --verify -q "refs/heads/$BRANCH" > /dev/null; then
  echo "branch $BRANCH already exists in $SRC; pick another name" >&2; exit 1
fi
git -C "$SRC" switch -q -c "$BRANCH" "$BASE"
mapfile -t patches < <(grep -v '^[[:space:]]*\(#\|$\)' "$SERIES")
for p in "${patches[@]}"; do
  echo "applying $p"
  git -C "$SRC" am -q --keep-cr "$ROOT/patches/firefox/$p"
done
echo "applied ${#patches[@]} patch(es) on $BRANCH"
