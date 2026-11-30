#!/usr/bin/env bash
# check-deps.sh — verify a furifox .deb against the phone WITHOUT installing it (no root).
#
#   packaging/check-deps.sh [DEB] [SSH_HOST]
#
# 1. dpkg-deb --info / structure check;
# 2. unpack into a temporary directory on the phone and run ldd on every ELF file: any
#    "not found" library means Depends is incomplete (bundled libs resolve via the app dir);
# 3. apt-get --simulate install: Depends/Recommends resolvable on the phone's archive.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../build/scripts/env.sh
source "$ROOT/build/scripts/env.sh"
DEB="${1:-$(ls -t "$FURIFOX_OBJDIR"/dist/furifox_*_arm64.deb | head -1)}"
HOST="${2:-${FURIFOX_PHONE_SSH:-furios}}"
NAME=$(basename "$DEB")
scp -q -o BatchMode=yes "$DEB" "$HOST:/tmp/$NAME"
ssh -o BatchMode=yes "$HOST" "NAME=$NAME bash -s" <<'EOF'
set -eu
D=$(mktemp -d)
trap 'rm -rf "$D" "/tmp/$NAME"' EXIT
dpkg-deb --info "/tmp/$NAME" | sed -n '1,12p'
dpkg-deb -x "/tmp/$NAME" "$D"
missing=0
while IFS= read -r -d '' f; do
  if head -c4 "$f" 2>/dev/null | grep -q $'\x7fELF'; then
    out=$(LD_LIBRARY_PATH="$D/usr/lib/furifox" ldd "$f" 2>&1 | grep "not found" || true)
    if [ -n "$out" ]; then echo "$f: $out"; missing=1; fi
  fi
done < <(find "$D/usr/lib/furifox" -type f -print0)
[ $missing -eq 0 ] && echo "ldd: all libraries resolved"
apt-get -s install "/tmp/$NAME" 2>&1 | grep -E "^(Inst|Conf|E:)|furifox" | head -20
exit $missing
EOF
