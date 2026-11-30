#!/bin/bash
# site_video.sh — run on the WORKSTATION. Real-site video check (network on the phone): opens URL in a
# fresh throw-away profile (tools/diag/lib_launch.sh; no account, no cookies of the user), samples the
# first <video> twice (SECS apart) and takes a screenshot. Reports codec/decoder, hardware flag,
# frames presented/dropped, and whether the RDD process holds the hardware decoder open. A cookie-consent dialog is dismissed with
# "Reject all" (consent_reject.js).
# Usage: site_video.sh URL [SECS] [OUTDIR] [BINARY[?pref=v,...]]
set -u
# Workstation work dir, resolved as in build/scripts/env.sh: an existing ~/furifox-work (the
# directory's name before the rename) is still used until it has been moved.
WORK="${SORREL_WORK:-${FURIFOX_WORK:-}}"
if [ -z "$WORK" ]; then
  WORK="$HOME/sorrel-work"
  if [ ! -d "$WORK" ] && [ -d "$HOME/furifox-work" ]; then WORK="$HOME/furifox-work"; fi
fi
URL="${1:?url}"; SECS="${2:-20}"
OUT="${3:-$WORK/bench-raw/site-$(date +%Y%m%d-%H%M%S)}"; SPEC="${4:-/usr/lib/sorrel/sorrel}"
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/../../tools/diag/lib_launch.sh"
launch_page "$URL" "$SPEC" "$OUT" || exit 1
sleep 8
marionette contentjs "$HERE/consent_reject.js" > "$OUT/consent.json" 2>&1   # cookie dialog, if any
sleep 12
marionette contentjs "$HERE/site_video_state.js" > "$OUT/state1.json" 2> "$OUT/state1.err"
sleep "$SECS"
marionette contentjs "$HERE/site_video_state.js" > "$OUT/state2.json" 2> "$OUT/state2.err"
marionette screenshot > "$OUT/screenshot.txt" 2>&1
# Hardware decoding in use = the test browser's RDD process holds the MediaTek decoder node open.
scp -q -o BatchMode=yes "$HERE/rdd_hwdec.sh" furios:~/sorrel-test/
$SSH "bash ~/sorrel-test/rdd_hwdec.sh" > "$OUT/hw.txt" 2>&1
stop_browser
cat "$OUT/state1.json"; echo; cat "$OUT/state2.json"; echo
python3 -I - "$OUT" "$SECS" <<'PY'
import json, os, sys
out, secs = sys.argv[1], float(sys.argv[2])
def load(n):
    try:
        return json.load(open(os.path.join(out, n)))
    except Exception:
        return {}
a, b = load("state1.json"), load("state2.json")
adv = (b.get("currentTime") or 0) - (a.get("currentTime") or 0)
fr = (b.get("total") or 0) - (a.get("total") or 0)
dr = (b.get("dropped") or 0) - (a.get("dropped") or 0)
hw = open(os.path.join(out, "hw.txt"), errors="replace").read()
hwdec = "rdd_video_fds=" in hw and "rdd_video_fds=0" not in hw
print(f"{b.get('w')}x{b.get('h')} hardware decoder (RDD has /dev/video open): {hwdec}")
print(f"position {adv:+.1f} s in ~{secs:.0f} s, frames +{fr} ({fr / secs:.1f}/s), dropped +{dr}")
# Short clips loop (TikTok), so frames presented — not the position — prove playback.
ok = fr >= secs * 15 and dr <= max(2, 0.05 * fr)
print(("PASS" if ok else "FAIL") + f" playback; raw: {out}")
PY
