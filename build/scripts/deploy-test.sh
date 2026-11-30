#!/usr/bin/env bash
# deploy-test.sh — package the current objdir and install it as the phone's TEST instance.
#
#   build/scripts/deploy-test.sh [--no-package]
#
# Target: furios:~/furifox-test/furifox/ (a private test directory; the system firefox,
# its profiles and /usr are never touched). A running test instance (a `furifox` process whose
# binary is below ~/furifox-test/furifox/) is stopped first; the installed package is not. The previous tree is kept as ~/furifox-test/furifox.prev for
# quick rollback (mv it back).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=env.sh
source "$ROOT/build/scripts/env.sh"
HOST="${FURIFOX_PHONE_SSH:-furios}"
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=15 "$HOST")

if [ "${1:-}" != "--no-package" ]; then
  mach package > "$FURIFOX_WORK/package.log" 2>&1 || { tail -20 "$FURIFOX_WORK/package.log"; exit 1; }
fi
TARBALL=$(ls -t "$FURIFOX_OBJDIR"/dist/furifox-*.linux-aarch64.tar.xz | head -1)
echo "deploying $(basename "$TARBALL") ($(du -h "$TARBALL" | cut -f1))"
scp -q -o BatchMode=yes "$TARBALL" "$HOST":furifox-test/furifox-new.tar.xz
"${SSH[@]}" 'set -e; cd ~/furifox-test
  # only the test instance (binary below ~/furifox-test/furifox/), never the installed
  # /usr/lib/furifox the user browses with
  stoptest() { for p in $(pgrep -x furifox); do case "$(readlink /proc/$p/exe)" in "$HOME"/furifox-test/furifox/*) kill "$1" "$p" || true;; esac; done; }
  stoptest -TERM; sleep 2; stoptest -KILL
  rm -rf furifox.new furifox.prev; mkdir furifox.new
  tar -xJf furifox-new.tar.xz -C furifox.new --strip-components=1
  [ -d furifox ] && mv furifox furifox.prev
  mv furifox.new furifox; rm -f furifox-new.tar.xz
  ./furifox/furifox --version'
