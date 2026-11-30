#!/bin/sh
# Build mtkvdec_test natively on the phone from the patched Firefox tree.
# Run on the workstation: tools/diag/mtkvdec-test/build.sh [ssh-host]
# Copies the decoder core + test to furios:~/sorrel-test/mtkvdec/ and builds there
# (g++ on FuriOS, ~5 s). Binary: ~/sorrel-test/mtkvdec/mtkvdec_test
set -eu
. "$(dirname "$0")/../../../build/scripts/work-dir.sh"   # SORREL_WORK
HOST=${1:-furios}
HERE=$(cd "$(dirname "$0")" && pwd)
CORE=${SORREL_SRC:-${FURIFOX_SRC:-$SORREL_WORK/firefox}}/dom/media/platforms/mtkv4l2
ssh -o BatchMode=yes "$HOST" 'mkdir -p ~/sorrel-test/mtkvdec'
scp -q -o BatchMode=yes "$CORE/MtkV4l2Core.h" "$CORE/MtkV4l2Core.cpp" "$HERE/mtkvdec_test.cpp" \
  "$HOST":sorrel-test/mtkvdec/
ssh -o BatchMode=yes "$HOST" 'cd ~/sorrel-test/mtkvdec && \
  g++ -std=c++17 -O2 -Wall -Wextra -o mtkvdec_test mtkvdec_test.cpp MtkV4l2Core.cpp -lpthread && \
  echo "built $(pwd)/mtkvdec_test"'
