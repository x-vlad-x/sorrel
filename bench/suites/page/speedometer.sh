#!/bin/bash
# speedometer.sh — run on the WORKSTATION. Speedometer 3.1 (browserbench.org, needs network on the
# phone) per variant, fresh throw-away profile per run (tools/diag/lib_launch.sh), variants
# interleaved per repeat. JS/DOM throughput for build-flag A/B (LTO, -march, PGO).
#
# Usage: speedometer.sh [REPEATS] [OUTDIR] -- NAME=BINARY[?pref=v,...] ...
# Env: URL (default https://browserbench.org/Speedometer3.1/?startAutomatically=true),
#      STATE (result probe next to this script, default speedometer_state.js; JetStream 2.2:
#      URL=https://browserbench.org/JetStream2.2/?report=true STATE=jetstream_state.js — not in the
#      PGO training corpus, unlike Speedometer),
#      TIMEOUT (default 1500 s per run), COOL (start a run only below this CPU temp, m°C, default 40000).
# Output: OUTDIR/summary.tsv: variant run score confidence seconds cpu_temp_end
set -u
. "$(dirname "$0")/../../../build/scripts/work-dir.sh"   # SORREL_WORK
REPEATS="${1:-3}"; OUT="${2:-}"
shift 2 2>/dev/null || shift $#
[ "${1:-}" = "--" ] && shift
[ $# -gt 0 ] || { echo "need NAME=BINARY variants after --" >&2; exit 1; }
OUT="${OUT:-$SORREL_WORK/bench-raw/speedometer-$(date +%Y%m%d-%H%M%S)}"
URL="${URL:-https://browserbench.org/Speedometer3.1/?startAutomatically=true}"
TIMEOUT="${TIMEOUT:-1500}"
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/../../../tools/diag/lib_launch.sh"
mkdir -p "$OUT"
printf "variant\trun\tscore\tconfidence\tseconds\tcpu_temp_end\n" > "$OUT/summary.tsv"
for run in $(seq 1 "$REPEATS"); do
  for v in "$@"; do
    name=${v%%=*}; spec=${v#*=}
    # Thermal state dominates the score on this phone (2nd back-to-back run ~13 % lower): wait until
    # the CPU thermal zone is below COOL milli-degC (default 40000), at most 10 min.
    $SSH "for i in \$(seq 60); do [ \$(cat /sys/class/thermal/thermal_zone2/temp) -lt ${COOL:-40000} ] && break; sleep 10; done"
    t0=$(date +%s)
    launch_page "$URL" "$spec" "$OUT/$name-$run"
    state=""
    while [ $(( $(date +%s) - t0 )) -lt "$TIMEOUT" ]; do
      sleep 20
      state=$(marionette contentjs "$HERE/${STATE:-speedometer_state.js}" 2>/dev/null)
      echo "$state" | grep -q '"done": true' && break
    done
    secs=$(( $(date +%s) - t0 ))
    temp=$($SSH "cat /sys/class/thermal/thermal_zone2/temp" 2>/dev/null)
    echo "$state" > "$OUT/$name-$run-state.json"
    python3 -I - "$OUT/$name-$run-state.json" "$name" "$run" "$secs" "$temp" >> "$OUT/summary.tsv" <<'EOF'
import json, sys
path, name, run, secs, temp = sys.argv[1:6]
try:
    st = json.load(open(path))
except Exception:
    st = {}
ok = st.get("done")
print("\t".join([name, run, st.get("score") if ok else "NA", (st.get("confidence") or "NA").replace("± ", "").replace("\u00b1 ", "") if ok else "NA",
                 secs, temp or "NA"]))
EOF
    stop_browser
  done
done
column -t "$OUT/summary.tsv"
echo "raw: $OUT"
