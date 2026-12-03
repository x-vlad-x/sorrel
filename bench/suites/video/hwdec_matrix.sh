#!/bin/bash
# hwdec_matrix.sh — run on the WORKSTATION. hwdec_ab.sh over the clip set from make_clips.sh.
#
# Usage: hwdec_matrix.sh [REPEATS] [SECONDS] [OUTDIR] [CLIP...]
#   default clips: every *.mp4/*.webm listed in $SORREL_WORK/clips/SHA256SUMS
# Env: AB_VARIANTS (space-separated hwdec_ab.sh variants, default hw/sw), BIN (phone binary).
# Output: OUTDIR/<clip>/summary.tsv (+ raw) and OUTDIR/matrix.tsv (all rows, clip column first).
set -u
. "$(dirname "$0")/../../../build/scripts/work-dir.sh"   # SORREL_WORK
REPEATS="${1:-1}"
SECS="${2:-20}"
OUT="${3:-$SORREL_WORK/bench-raw/hwdec-matrix-$(date +%Y%m%d-%H%M%S)}"
shift $(( $# < 3 ? $# : 3 ))
HERE=$(cd "$(dirname "$0")" && pwd)
if [ $# -gt 0 ]; then
  clips=("$@")
else
  mapfile -t clips < <(awk '{print $2}' "$SORREL_WORK/clips/SHA256SUMS")
fi
mkdir -p "$OUT"
for c in "${clips[@]}"; do
  echo "== $c"
  # shellcheck disable=SC2086  # AB_VARIANTS is a word list on purpose
  "$HERE/hwdec_ab.sh" "http://127.0.0.1:8077/clips/$c" "$REPEATS" "$SECS" "$OUT/$c" -- ${AB_VARIANTS:-} | tail -n +1
done
{
  printf "clip\t"; head -1 "$OUT/${clips[0]}/summary.tsv"
  for c in "${clips[@]}"; do tail -n +2 "$OUT/$c/summary.tsv" | sed "s|^|$c\t|"; done
} > "$OUT/matrix.tsv"
column -t "$OUT/matrix.tsv"
echo "raw: $OUT"
