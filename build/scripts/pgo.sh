#!/usr/bin/env bash
# pgo.sh — cross-language PGO for the release build (D23). Run on the WORKSTATION.
#
#   build/scripts/pgo.sh generate          instrumented build + package (objdir obj-aarch64-furifox-pgogen)
#   build/scripts/pgo.sh train [OUTDIR]    run the training corpus on the phone, fetch + merge profiles
#   build/scripts/pgo.sh use [OUTDIR]      release build (LTO + armv8.2) with the merged profile
#
# OUTDIR default: $FURIFOX_WORK/pgo/current (symlink to the last training, pgo/<date>).
# Training (all local, nothing from the internet): 1) Mozilla's corpus build/pgo/index.html
# (blueprint, sunspider, perf-reftest singletons, Speedometer 2 and 3, webaudio) served from the
# Firefox tree by build/pgo/pgo_server.py, reached by the phone through `ssh -R` on 127.0.0.1;
# 2) build/pgo/furifox-corpus.html: hardware/software video, seeking, the scroll feed, a CSS
# animation (phone loopback server 127.0.0.1:8077 = /tmp/furifox-probe).
# The instrumented build runs from ~/furifox-test/pgogen/ on the phone with a throw-away profile
# below /tmp/furifox-test/ (never the user's profiles; the installed furifox is not touched).
# Sandboxing stays fully on: instrumented builds whitelist the LLVM_PROFILE_FILE directory.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=env.sh
source "$ROOT/build/scripts/env.sh"
HOST="${FURIFOX_PHONE_SSH:-furios}"
RSH=(ssh -o BatchMode=yes -o ConnectTimeout=15 "$HOST")
GEN_OBJDIR="${FURIFOX_PGOGEN_OBJDIR:-$FURIFOX_WORK/obj-aarch64-furifox-pgogen}"
PROFDATA_TOOL="$MOZBUILD_STATE_PATH/clang/bin/llvm-profdata"
PHONE_DIR=furifox-test/pgogen                      # relative to the phone user's home
PHONE_PROFILE=/tmp/furifox-test/profile            # covered by tools/diag/lib_launch.sh stop_browser
cmd="${1:-}"; shift || true

case "$cmd" in
generate)
  ln -sfn "$ROOT/build/mozconfigs/furifox-aarch64-pgo-generate.mozconfig" "$FURIFOX_WORK/mozconfig-pgo-generate"
  cd "$FURIFOX_SRC"
  export MOZCONFIG="$FURIFOX_WORK/mozconfig-pgo-generate"
  unset FURIFOX_OBJDIR
  ./mach build > "$FURIFOX_WORK/build-pgogen.log" 2>&1 || { tail -30 "$FURIFOX_WORK/build-pgogen.log"; exit 1; }
  ./mach package > "$FURIFOX_WORK/package-pgogen.log" 2>&1 || { tail -30 "$FURIFOX_WORK/package-pgogen.log"; exit 1; }
  ls -l "$GEN_OBJDIR"/dist/furifox-*.linux-aarch64.tar.xz
  ;;

train)
  OUT="${1:-$FURIFOX_WORK/pgo/$(date +%Y%m%d-%H%M%S)}"
  mkdir -p "$OUT"
  TARBALL=$(ls -t "$GEN_OBJDIR"/dist/furifox-*.linux-aarch64.tar.xz | head -1)
  echo "instrumented package: $TARBALL"
  # 1. instrumented build -> phone (own directory; stops only browsers on the throw-away profile)
  . "$ROOT/tools/diag/lib_launch.sh"
  stop_browser
  scp -q -o BatchMode=yes "$TARBALL" "$HOST:$PHONE_DIR.tar.xz"
  scp -q -o BatchMode=yes "$ROOT/build/pgo/pgo-phone-run.sh" "$HOST:furifox-test/"
  "${RSH[@]}" "set -e; rm -rf ~/$PHONE_DIR ~/$PHONE_DIR-raw; mkdir -p ~/$PHONE_DIR ~/$PHONE_DIR-raw
    tar -xJf ~/$PHONE_DIR.tar.xz -C ~/$PHONE_DIR --strip-components=1; rm -f ~/$PHONE_DIR.tar.xz
    curl -sf -o /dev/null -r 0-99 http://127.0.0.1:8077/clips/h264_1080p30_60s.mp4 || { echo 'phone loopback server 8077 (/tmp/furifox-probe) is not running'; exit 1; }
    curl -sf -o /dev/null http://127.0.0.1:8077/scroll/index.html || { echo 'scroll feed missing: bench/suites/page/make_scroll_page.sh'; exit 1; }"
  # 2. corpus server + training profile (workstation), reverse tunnel to the phone
  rm -rf "$OUT/profile"
  coproc SRV { cd "$FURIFOX_SRC" && exec ./mach python "$ROOT/build/pgo/pgo_server.py" "$OUT/profile" 2> "$OUT/server.log"; }
  read -r -t 120 line <&"${SRV[0]}" && [ "$line" = READY ] || { echo "pgo_server.py did not start" >&2; cat "$OUT/server.log" >&2; exit 1; }
  ssh -o BatchMode=yes -o ExitOnForwardFailure=yes -N -R 8888:127.0.0.1:8888 -R 8000:127.0.0.1:8000 "$HOST" &
  TUN=$!
  trap 'kill $TUN 2>/dev/null; kill ${SRV_PID:-} 2>/dev/null; stop_browser' EXIT
  sleep 3
  tar -C "$OUT/profile" -cf - . | "${RSH[@]}" "rm -rf $PHONE_PROFILE; mkdir -p $PHONE_PROFILE; tar -C $PHONE_PROFILE -xf -"
  run() {   # timeout url [jarlog]
    "${RSH[@]}" "bash ~/furifox-test/pgo-phone-run.sh ~/$PHONE_DIR/furifox $PHONE_PROFILE ~/$PHONE_DIR-raw $*" | tee -a "$OUT/runs.txt"
  }
  echo "== profile initialisation"; run 300 http://127.0.0.1:8888/quit.html
  echo "== Mozilla corpus";        run 3600 "'http://127.0.0.1:8888/index.html?extendedCorpus=false'" "~/$PHONE_DIR-raw/en-US.log"
  echo "== Furifox corpus";        run 900 http://127.0.0.1:8888/furifox/furifox-corpus.html
  kill $TUN 2>/dev/null || true
  # 3. fetch + merge
  "${RSH[@]}" "cd ~/$PHONE_DIR-raw && grep -a 'LLVM Profile Error' run.log | head -5; ls *.profraw | wc -l; du -sh ."
  "${RSH[@]}" "tar -C ~/$PHONE_DIR-raw -cf - ." | tar -C "$OUT" -xf -
  if grep -q 'EXIT=[^0]' "$OUT/runs.txt"; then echo "WARNING: a training run did not exit cleanly (runs.txt)" >&2; fi
  if grep -aq 'LLVM Profile Error' "$OUT/run.log"; then echo "LLVM Profile Error in run.log" >&2; exit 1; fi
  (cd "$OUT" && "$PROFDATA_TOOL" merge -o merged.profdata ./*.profraw)
  [ -s "$OUT/merged.profdata" ] && [ -s "$OUT/en-US.log" ] || { echo "merged.profdata or en-US.log missing/empty" >&2; exit 1; }
  rm -f "$OUT"/*.profraw
  "$PROFDATA_TOOL" show "$OUT/merged.profdata" | tail -4 > "$OUT/profdata-summary.txt"
  cat "$OUT/profdata-summary.txt"
  ln -sfn "$OUT" "$FURIFOX_WORK/pgo/current"
  "${RSH[@]}" "rm -rf ~/$PHONE_DIR-raw"      # keep ~/$PHONE_DIR (instrumented build) for re-training
  echo "training data: $OUT"
  ;;

use)
  OUT="${1:-$FURIFOX_WORK/pgo/current}"
  OUT=$(readlink -f "$OUT")
  [ -s "$OUT/merged.profdata" ] || { echo "no $OUT/merged.profdata (run: pgo.sh train)" >&2; exit 1; }
  cd "$FURIFOX_SRC"
  FURIFOX_PGO_PROFILE_DIR="$OUT" ./mach build > "$FURIFOX_WORK/build-pgouse.log" 2>&1 || { tail -30 "$FURIFOX_WORK/build-pgouse.log"; exit 1; }
  echo "profile-use build done ($OUT); next: build/scripts/deploy-test.sh / packaging/build-deb.sh"
  ;;

*)
  sed -n '2,15p' "$0"; exit 1;;
esac
