#!/bin/bash
# scroll_ab.sh — run on the WORKSTATION. Scrolling benchmark: the self-scrolling feed page from
# make_scroll_page.sh, per variant (binary + prefs), fresh throw-away profile per run, variants
# interleaved per repeat. Measures CPU of the whole browser tree on the phone (idle_cpu.sh) and
# the page's own rAF frame statistics over the same window (scroll_stats.js).
#
# Usage: scroll_ab.sh [REPEATS] [SECONDS] [OUTDIR] -- NAME=BINARY[?pref=v,...] ...
#   e.g. scroll_ab.sh 3 20 "" -- pbo=/usr/lib/sorrel/sorrel \
#          imm=/usr/lib/sorrel/sorrel?gfx.webrender.pbo-uploads=false
# Env: URL (default http://127.0.0.1:8077/scroll/index.html), SETTLE (default 6 s after load).
# Output: OUTDIR/summary.tsv: variant run total_cores parent content other frames fps mean_ms
#         max_ms over1_5x over3x cpu_temp_end
set -u
. "$(dirname "$0")/../../../build/scripts/work-dir.sh"   # SORREL_WORK
REPEATS="${1:-3}"; SECS="${2:-20}"; OUT="${3:-}"
shift 3 2>/dev/null || shift $#
[ "${1:-}" = "--" ] && shift
[ $# -gt 0 ] || { echo "need NAME=BINARY variants after --" >&2; exit 1; }
OUT="${OUT:-$SORREL_WORK/bench-raw/scroll-$(date +%Y%m%d-%H%M%S)}"
URL="${URL:-http://127.0.0.1:8077/scroll/index.html}"
SETTLE="${SETTLE:-6}"
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/../../../tools/diag/lib_launch.sh"
mkdir -p "$OUT"
scp -q -o BatchMode=yes "$LIB_BASE/idle_cpu.sh" furios:~/sorrel-test/
printf "variant\trun\ttotal_cores\tparent\tcontent\tother\tframes\tfps\tmean_ms\tmax_ms\tover1_5x\tover3x\tcpu_temp_end\n" > "$OUT/summary.tsv"
for run in $(seq 1 "$REPEATS"); do
  for v in "$@"; do
    name=${v%%=*}; spec=${v#*=}
    launch_page "$URL" "$spec" "$OUT/$name-$run"
    sleep "$SETTLE"
    marionette contentjs "$HERE/scroll_stats.js" > /dev/null 2>&1      # reset the page counters
    $SSH "bash ~/sorrel-test/idle_cpu.sh $SECS /tmp/sorrel-test" > "$OUT/$name-$run-cpu.txt" 2>&1
    marionette contentjs "$HERE/scroll_stats.js" > "$OUT/$name-$run-stats.json" 2> "$OUT/$name-$run-stats.err"
    python3 -I - "$OUT/$name-$run-cpu.txt" "$OUT/$name-$run-stats.json" "$name" "$run" "$SECS" >> "$OUT/summary.tsv" <<'EOF'
import json, re, sys
cpu_path, stats_path, name, run, secs = sys.argv[1:6]
cpu = open(cpu_path, errors="replace").read()
m = re.search(r"^cores=([0-9.]+)", cpu, re.M)
per = {"parent": 0.0, "content": 0.0, "other": 0.0}
for line in cpu.splitlines():
    t = re.search(r"\btype=(\S+).*\bcores=([0-9.]+)", line)
    if t and "pid=" in line:
        k = t.group(1)
        k = "content" if k in ("web", "webIsolated", "tab", "file", "privilegedabout") else ("parent" if k == "parent" else "other")
        per[k] += float(t.group(2))
temp = re.findall(r"cpu_temp=(\d+)", cpu)
try:
    st = json.load(open(stats_path))
except Exception:
    st = {}
f = st.get("frames")
row = [name, run, m.group(1) if m else "NA", *(f"{per[k]:.3f}" for k in ("parent", "content", "other")),
       f if f is not None else "NA", f"{1000 / st['mean_ms']:.1f}" if st.get("mean_ms") else "NA",
       f"{st.get('mean_ms', 0):.2f}" if st else "NA", f"{st.get('max_ms', 0):.1f}" if st else "NA",
       st.get("over1_5x", "NA"), st.get("over3x", "NA"), temp[-1] if temp else "NA"]
print("\t".join(map(str, row)))
EOF
  done
done
stop_browser
column -t "$OUT/summary.tsv"
echo "raw: $OUT"
