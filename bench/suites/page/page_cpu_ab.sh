#!/bin/bash
# page_cpu_ab.sh — run on the WORKSTATION. Steady-state CPU of the whole browser process tree on
# the phone with one page loaded and no input, for several browser variants (same page, fresh
# throw-away profile each run, variants interleaved per repeat to spread thermal drift).
#
# Usage: page_cpu_ab.sh URL [REPEATS] [SECONDS] [OUTDIR] -- NAME=PHONE_BINARY[?pref=value,...] ...
#   Optional prefs after "?" go into the run's user.js (numbers/true/false as is, else quoted),
#   e.g. nopartial=~/sorrel-test/sorrel/sorrel?gfx.webrender.max-partial-present-rects=0
#   e.g. page_cpu_ab.sh https://duckduckgo.com 3 20 "" -- \
#          plain=~/sorrel-test/sorrel/sorrel mcf=~/sorrel-test/deb-root/usr/lib/sorrel/sorrel
# Each run: launch with URL, wait for Marionette (= startup done) + SETTLE s (default 15) for the
# page to finish loading, then sample idle_cpu.sh for SECONDS. Output: OUTDIR/summary.tsv.
set -u
. "$(dirname "$0")/../../../build/scripts/work-dir.sh"   # SORREL_WORK
URL="${1:?url}"; REPEATS="${2:-3}"; SECS="${3:-20}"; OUT="${4:-}"
shift 4 2>/dev/null || shift $#
[ "${1:-}" = "--" ] && shift
[ $# -gt 0 ] || { echo "need NAME=BINARY variants after --" >&2; exit 1; }
OUT="${OUT:-$SORREL_WORK/bench-raw/page-cpu-$(date +%Y%m%d-%H%M%S)}"
SETTLE="${SETTLE:-15}"
HERE=$(cd "$(dirname "$0")" && pwd)
BASE="$HERE/../baseline"
SSH="ssh -o BatchMode=yes -o ConnectTimeout=15 furios"
mkdir -p "$OUT"
scp -q -o BatchMode=yes "$BASE/launch_test_profile.sh" "$BASE/idle_cpu.sh" furios:~/sorrel-test/
printf "variant\trun\ttotal_cores\tparent\tcontent\tother\tcpu_temp_end\n" > "$OUT/summary.tsv"
for run in $(seq 1 "$REPEATS"); do
  for v in "$@"; do
    name=${v%%=*}; spec=${v#*=}; bin=${spec%%\?*}; prefs=""
    [ "$spec" != "$bin" ] && prefs=${spec#*\?}
    userjs=$(python3 -I -c '
import sys
out = []
for kv in filter(None, sys.argv[1].split(",")):
    k, v = kv.split("=", 1)
    if not (v in ("true", "false") or v.lstrip("-").isdigit()):
        v = "\"" + v + "\""
    out.append(f"user_pref(\"{k}\", {v});")
print("\n".join(out))' "$prefs")
    # The URL argument is ignored under Marionette: start on about:blank and navigate through it.
    printf '%s\n' "$userjs" | $SSH "for p in \$(pgrep -x 'firefox|sorrel'); do grep -qa /tmp/sorrel-test/profile /proc/\$p/cmdline && kill -KILL \$p; done; sleep 1; rm -rf /tmp/sorrel-test/profile; mkdir -p /tmp/sorrel-test/profile;
          cat > /tmp/sorrel-test/profile/user.js;
          setsid nohup ~/sorrel-test/launch_test_profile.sh $bin /tmp/sorrel-test/profile /tmp/sorrel-test 2828 about:blank \
            > /tmp/sorrel-test/launch.out 2>&1 < /dev/null &
          for i in \$(seq 45); do ss -ltn | grep -q 127.0.0.1:2828 && break; sleep 1; done; sleep 3"
    ssh -o BatchMode=yes -o ExitOnForwardFailure=yes -N -L 12828:127.0.0.1:2828 furios > /dev/null 2>&1 &
    TUN=$!
    sleep 2
    "$SORREL_WORK/venv-bench/bin/python" -I "$BASE/marionette_snapshot.py" --port 12828 --out "$OUT" \
      --prefix "$name-$run" pageload "$URL" > "$OUT/$name-$run-pageload.txt" 2>&1
    kill $TUN 2>/dev/null
    $SSH "sleep $SETTLE; bash ~/sorrel-test/idle_cpu.sh $SECS /tmp/sorrel-test" > "$OUT/$name-$run-cpu.txt" 2>&1
    python3 -I - "$OUT/$name-$run-cpu.txt" "$name" "$run" >> "$OUT/summary.tsv" <<'EOF'
import re, sys
path, name, run = sys.argv[1:4]
cpu = open(path, errors="replace").read()
m = re.search(r"^cores=([0-9.]+)", cpu, re.M)
per = {"parent": 0.0, "content": 0.0, "other": 0.0}
for line in cpu.splitlines():
    t = re.search(r"\btype=(\S+).*\bcores=([0-9.]+)", line)
    if t and "pid=" in line:
        k = t.group(1)
        k = "content" if k in ("web", "webIsolated", "tab", "file", "privilegedabout") else ("parent" if k == "parent" else "other")
        per[k] += float(t.group(2))
temp = re.findall(r"cpu_temp=(\d+)", cpu)
print("\t".join([name, run, m.group(1) if m else "NA", *(f"{per[k]:.3f}" for k in ("parent", "content", "other")),
                 temp[-1] if temp else "NA"]))
EOF
  done
done
$SSH "for p in \$(pgrep -x 'firefox|sorrel'); do grep -qa /tmp/sorrel-test/profile /proc/\$p/cmdline && kill -KILL \$p; done" || true
column -t "$OUT/summary.tsv"
echo "raw: $OUT"
