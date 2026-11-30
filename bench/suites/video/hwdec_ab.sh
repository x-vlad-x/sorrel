#!/bin/bash
# hwdec_ab.sh — run on the WORKSTATION. A/B of Sorrel hardware (MtkV4l2) vs software video
# decoding on the phone, same build, same clip, same fresh test profile per run.
#
# Usage: hwdec_ab.sh CLIP_URL [REPEATS] [SECONDS] [OUTDIR] [-- NAME=pref=v[,pref=v...] ...]
#   CLIP_URL  e.g. http://127.0.0.1:8077/test_h264_1080p_10s.mp4 (served on the phone by
#             `python3 -m http.server 8077 --bind 127.0.0.1` in /tmp/sorrel-probe)
#   Variants  default: hw=media.mtk-v4l2.enabled=true sw=media.mtk-v4l2.enabled=false; any other
#             pref set can be compared, e.g. -- pbo=gfx.webrender.pbo-uploads=true imm=gfx.webrender.pbo-uploads=false
# Env: BIN (phone binary, default ~/sorrel-test/sorrel/sorrel; e.g. /usr/lib/sorrel/sorrel).
# Needs: the binary on the phone, $SORREL_WORK/venv-bench (marionette-driver).
# For each repeat and variant: start a clean instance with the prefs set in user.js, play the
# clip via Marionette (video document, muted autoplay), sample CPU of the whole process tree on
# the phone with idle_cpu.sh over the playback window, record dropped frames, then restart.
set -u
. "$(dirname "$0")/../../../build/scripts/work-dir.sh"   # SORREL_WORK
URL="${1:?clip url}"
REPEATS="${2:-3}"
SECS="${3:-8}"
OUT="${4:-$SORREL_WORK/bench-raw/hwdec-ab-$(date +%Y%m%d-%H%M%S)}"
shift $(( $# < 4 ? $# : 4 ))
[ "${1:-}" = "--" ] && shift
VARIANTS=("$@")
[ ${#VARIANTS[@]} -gt 0 ] || VARIANTS=(hw=media.mtk-v4l2.enabled=true sw=media.mtk-v4l2.enabled=false)
BIN="${BIN:-~/sorrel-test/sorrel/sorrel}"
HERE=$(cd "$(dirname "$0")" && pwd)
BASE="$HERE/../baseline"
PY="$SORREL_WORK/venv-bench/bin/python"
SSH="ssh -o BatchMode=yes -o ConnectTimeout=15 furios"
mkdir -p "$OUT"
scp -q -o BatchMode=yes "$BASE/launch_test_profile.sh" "$BASE/idle_cpu.sh" "$BASE/procinfo_phone.sh" furios:~/sorrel-test/

userjs() {  # "pref=v,pref=v" -> user.js lines (numbers/true/false as is, else quoted)
  python3 -I -c '
import sys
for kv in filter(None, sys.argv[1].split(",")):
    k, v = kv.split("=", 1)
    if not (v in ("true", "false") or v.lstrip("-").isdigit()):
        v = "\"" + v + "\""
    print(f"user_pref(\"{k}\", {v});")' "media.autoplay.default=0,$1"
}

start_instance() {  # $1 = "pref=v,..." for user.js
  userjs "$1" | $SSH "for p in \$(pgrep -x 'firefox|sorrel'); do grep -qa /tmp/sorrel-test/profile /proc/\$p/cmdline && kill -KILL \$p; done; sleep 1; rm -rf /tmp/sorrel-test/profile /tmp/sorrel-test/moz.log*;
        mkdir -p /tmp/sorrel-test/profile;
        cat > /tmp/sorrel-test/profile/user.js;
        MOZ_LOG_MODULES='sync,MtkV4l2:4' setsid nohup ~/sorrel-test/launch_test_profile.sh $BIN \
          /tmp/sorrel-test/profile /tmp/sorrel-test 2828 about:blank > /tmp/sorrel-test/launch.out 2>&1 < /dev/null &
        for i in \$(seq 45); do ss -ltn | grep -q 127.0.0.1:2828 && break; sleep 1; done
        sleep 3; cat /tmp/sorrel-test/launch.out"
}

summary="$OUT/summary.tsv"
printf "mode\trun\ttotal_cores\tparent\trdd\tcontent\tframes\tdropped\thw_inits\tcpu_temp_end\n" > "$summary"
for run in $(seq 1 "$REPEATS"); do
  for v in "${VARIANTS[@]}"; do
    mode=${v%%=*}; pref=${v#*=}
    for attempt in 1 2; do  # one retry if the harness (not the browser under test) fails
      start_instance "$pref" > "$OUT/$mode-$run-launch.txt" 2>&1
      ssh -o BatchMode=yes -o ExitOnForwardFailure=yes -N -L 12828:127.0.0.1:2828 furios > /dev/null 2>&1 &
      TUN=$!
      sleep 2
      # CPU window: starts 3 s after navigation (decoder warmed up), lasts SECS-4 s
      $SSH "sleep 3; bash ~/sorrel-test/idle_cpu.sh $((SECS - 4)) /tmp/sorrel-test" > "$OUT/$mode-$run-cpu.txt" 2>&1 &
      CPU=$!
      "$PY" -I "$BASE/marionette_snapshot.py" --port 12828 --out "$OUT" --prefix "$mode-$run" video "$URL" --seconds "$SECS" \
        > "$OUT/$mode-$run-video.txt" 2>&1
      rc=$?
      wait $CPU
      kill $TUN 2>/dev/null
      [ $rc -eq 0 ] && [ -s "$OUT/$mode-$run-video.json" ] && break
      echo "attempt $attempt of $mode-$run failed (rc=$rc), retrying" >&2
    done
    hwlog=$($SSH "cat /tmp/sorrel-test/moz.log* 2>/dev/null | grep -ac 'MtkV4l2VideoDecoder.*init'")
    "$PY" -I - "$OUT" "$mode" "$run" "$hwlog" >> "$summary" <<'EOF'
import json, os, re, sys
out, mode, run, hwlog = sys.argv[1:5]
cpu = open(os.path.join(out, f"{mode}-{run}-cpu.txt")).read()
m = re.search(r"^cores=([0-9.]+)", cpu, re.M)
total = m.group(1) if m else "NA"
per = {}
for line in cpu.splitlines():
    t = re.search(r"\btype=(\S+).*\bcores=([0-9.]+)", line)
    if t and "pid=" in line:
        kind = t.group(1)
        kind = "content" if kind in ("web", "webIsolated", "tab", "file", "privilegedabout") else kind
        per[kind] = per.get(kind, 0) + float(t.group(2))
temp = re.findall(r"cpu_temp=(\d+)", cpu)
try:
    q = json.load(open(os.path.join(out, f"{mode}-{run}-video.json")))["quality"]
    frames, dropped = q.get("totalVideoFrames"), q.get("droppedVideoFrames")
except Exception:
    frames = dropped = "NA"
print("\t".join(map(str, [mode, run, total, round(per.get("parent", 0), 3), round(per.get("rdd", 0), 3),
                          round(per.get("content", 0), 3), frames, dropped, hwlog.strip() or 0,
                          temp[-1] if temp else "NA"])))
EOF
  done
done
$SSH "for p in \$(pgrep -x 'firefox|sorrel'); do grep -qa /tmp/sorrel-test/profile /proc/\$p/cmdline && kill -KILL \$p; done" || true
column -t "$summary"
echo "raw: $OUT"
