#!/usr/bin/env bash
# deploy-test.sh — package the current objdir and install it as the phone's TEST instance.
# Run on the workstation, from anywhere.
#
#   build/scripts/deploy-test.sh [--no-package]
#
# Environment (from env.sh): SORREL_PHONE_SSH (ssh host, default furios), SORREL_OBJDIR,
# SORREL_WORK (package.log is written there).
#
# Target: furios:~/sorrel-test/sorrel/ (a private test directory; the system firefox,
# its profiles and /usr are never touched). A running test instance (a `sorrel` process whose
# binary is below ~/sorrel-test/sorrel/) is stopped first; the installed package is not. The
# previous tree is kept as ~/sorrel-test/sorrel.prev for quick rollback (mv it back).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=env.sh
source "$ROOT/build/scripts/env.sh"
HOST="$SORREL_PHONE_SSH"
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=15 "$HOST")

if [ "${1:-}" != "--no-package" ]; then
  mach package > "$SORREL_WORK/package.log" 2>&1 || { tail -20 "$SORREL_WORK/package.log"; exit 1; }
fi
TARBALL=$(ls -t "$SORREL_OBJDIR"/dist/sorrel-*.linux-aarch64.tar.xz | head -1)
echo "deploying $(basename "$TARBALL") ($(du -h "$TARBALL" | cut -f1))"
# The test directory is new after the rename, so make sure it exists before copying into it.
"${SSH[@]}" 'mkdir -p ~/sorrel-test'
scp -q -o BatchMode=yes "$TARBALL" "$HOST":sorrel-test/sorrel-new.tar.xz
"${SSH[@]}" 'set -e; cd ~/sorrel-test
  # only the test instance (binary below ~/sorrel-test/sorrel/), never the installed
  # /usr/lib/sorrel the user browses with
  stoptest() { for p in $(pgrep -x sorrel); do case "$(readlink /proc/$p/exe)" in "$HOME"/sorrel-test/sorrel/*) kill "$1" "$p" || true;; esac; done; }
  stoptest -TERM; sleep 2; stoptest -KILL
  rm -rf sorrel.new sorrel.prev; mkdir sorrel.new
  tar -xJf sorrel-new.tar.xz -C sorrel.new --strip-components=1
  if [ -d sorrel ]; then mv sorrel sorrel.prev; fi
  mv sorrel.new sorrel; rm -f sorrel-new.tar.xz
  ./sorrel/sorrel --version'
