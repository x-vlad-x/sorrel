#!/bin/bash
# frame_probe.sh — run on the WORKSTATION. How many frames does the parent really build/render/present
# per second for a page (e.g. a 30 fps video: 30 or 60 composites/s?). Loads URL in a fresh throw-away
# profile on the phone (tools/diag/lib_launch.sh; video documents autoplay), waits SETTLE s, then runs
# the Gecko profiler for SECONDS via tools/diag/profile_threads.js and prints, per thread, the interval
# markers (count, rate per second, mean duration). Output: OUT/markers.json, OUT/markers.txt.
#
# Usage: frame_probe.sh URL [SECONDS] [OUTDIR] [BINARY[?pref=v,...]]
#   e.g. frame_probe.sh http://127.0.0.1:8077/clips/h264_1080p30_60s.mp4 8
# Env: SETTLE (default 8).
set -u
. "$(dirname "$0")/../../build/scripts/work-dir.sh"   # SORREL_WORK
URL="${1:?url}"; SECS="${2:-8}"; OUT="${3:-}"; SPEC="${4:-/usr/lib/sorrel/sorrel}"
OUT="${OUT:-$SORREL_WORK/bench-raw/frames-$(date +%Y%m%d-%H%M%S)}"
SETTLE="${SETTLE:-8}"
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib_launch.sh"
launch_page "$URL" "$SPEC?mobile-ui.diag.profile.seconds=$SECS" "$OUT"
sleep "$SETTLE"
marionette chromejs "$HERE/profile_threads.js" > "$OUT/markers.json" 2> "$OUT/marionette.err"
stop_browser
python3 -I - "$OUT/markers.json" "$SECS" > "$OUT/markers.txt" <<'EOF'
import json, re, sys
data = json.load(open(sys.argv[1])); secs = float(sys.argv[2])
for thread, d in sorted(data.items()):
    rows = []
    for m in d.get("markers", []):
        mm = re.match(r"^(.*): n=(\d+) total=(\d+)ms mean=([0-9.]+)ms$", m)
        if mm:
            rows.append((mm.group(1), int(mm.group(2)), float(mm.group(4))))
    if rows:
        print(f"== {thread}")
        for name, n, mean in rows:
            print(f"   {name:40s} {n:6d}  {n / secs:6.1f}/s  mean {mean:.2f} ms")
EOF
cat "$OUT/markers.txt"
echo "out: $OUT"
