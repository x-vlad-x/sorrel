#!/usr/bin/env bash
# Extract the Debian forky arm64 sysroot tarball produced by build/sysroot/build-sysroot.sh
# into the location expected by build/mozconfigs/sorrel-aarch64.mozconfig (SORREL_SYSROOT).
# Run on the workstation, from anywhere.
#
# Usage: build/scripts/extract-sysroot.sh [tarball] [destination]
# Env:   SORREL_SYSROOT default destination (the old FURIFOX_SYSROOT is still read for one cycle)
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"

tarball="${1:-$root/build/sysroot/out/sysroot-aarch64-linux-gnu.tar.zst}"
dest="${2:-${SORREL_SYSROOT:-${FURIFOX_SYSROOT:-$HOME/.mozbuild/sysroot-aarch64-linux-gnu}}}"

[ -f "$tarball" ] || { echo "sysroot tarball not found: $tarball (run build/sysroot/build-sysroot.sh)" >&2; exit 1; }

if [ -e "$dest" ] && [ -n "$(ls -A "$dest" 2>/dev/null)" ]; then
  echo "destination not empty: $dest — remove it first if you want to re-extract" >&2
  exit 1
fi

mkdir -p "$dest"
# The tarball has a single top-level directory named after the sysroot; drop it.
tar --use-compress-program=unzstd --strip-components=1 -xf "$tarball" -C "$dest"

# Record provenance next to the sysroot for reproducibility checks.
for f in "${tarball%.tar.zst}.packages" "${tarball%.tar.zst}.sources"; do
  [ -f "$f" ] && cp "$f" "$dest/.$(basename "$f")"
done
sha256sum "$tarball" > "$dest/.tarball.sha256"

echo "sysroot extracted to $dest"
ls "$dest"
