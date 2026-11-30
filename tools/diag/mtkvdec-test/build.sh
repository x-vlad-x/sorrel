#!/bin/sh
# Build mtkvdec_test natively on the phone from the Furifox Firefox tree.
# Run on the workstation: tools/diag/mtkvdec-test/build.sh [ssh-host]
# Copies the decoder core + test to furios:~/furifox-test/mtkvdec/ and builds there
# (g++ on FuriOS, ~5 s). Binary: ~/furifox-test/mtkvdec/mtkvdec_test
set -eu
HOST=${1:-furios}
HERE=$(cd "$(dirname "$0")" && pwd)
CORE=${FURIFOX_SRC:-$HOME/furifox-work/firefox}/dom/media/platforms/mtkv4l2
ssh -o BatchMode=yes "$HOST" 'mkdir -p ~/furifox-test/mtkvdec'
scp -q -o BatchMode=yes "$CORE/MtkV4l2Core.h" "$CORE/MtkV4l2Core.cpp" "$HERE/mtkvdec_test.cpp" \
  "$HOST":furifox-test/mtkvdec/
ssh -o BatchMode=yes "$HOST" 'cd ~/furifox-test/mtkvdec && \
  g++ -std=c++17 -O2 -Wall -Wextra -o mtkvdec_test mtkvdec_test.cpp MtkV4l2Core.cpp -lpthread && \
  echo "built $(pwd)/mtkvdec_test"'
