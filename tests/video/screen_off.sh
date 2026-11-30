#!/bin/bash
# screen_off.sh — run on the WORKSTATION. Screen blanking during hardware video playback:
# plays a clip (video document, autoplay) in a fresh throw-away profile, blanks the panel through
# phoc's org.gnome.Mutter.DisplayConfig PowerSaveMode (what Phosh does on power-button/idle),
# measures the browser tree's CPU while blank, unblanks, and checks that playback went on, frames
# are presented again and the MtkV4l2 decoder logged no errors.
#
# Usage: screen_off.sh [BINARY] [CLIP] [BLANK_SECONDS] [OUTDIR]
#   defaults: /usr/lib/sorrel/sorrel, h264_1080p30_60s.mp4, 15 s
# Restores PowerSaveMode=0 on exit (also on failure).
set -u
# Workstation work dir, resolved as in build/scripts/env.sh: an existing ~/furifox-work (the
# directory's name before the rename) is still used until it has been moved.
WORK="${SORREL_WORK:-${FURIFOX_WORK:-}}"
if [ -z "$WORK" ]; then
  WORK="$HOME/sorrel-work"
  if [ ! -d "$WORK" ] && [ -d "$HOME/furifox-work" ]; then WORK="$HOME/furifox-work"; fi
fi
BIN="${1:-/usr/lib/sorrel/sorrel}"; CLIP="${2:-h264_1080p30_60s.mp4}"; BLANK="${3:-15}"
OUT="${4:-$WORK/bench-raw/screen-off-$(date +%Y%m%d-%H%M%S)}"
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/../../tools/diag/lib_launch.sh"
mkdir -p "$OUT"
scp -q -o BatchMode=yes "$LIB_BASE/idle_cpu.sh" furios:~/sorrel-test/
# busctl --user needs the session bus of the phone's graphical session (taken from phoc).
PSM='P=$(pgrep -x phoc | head -1); export $(tr "\0" "\n" < /proc/$P/environ | grep -E "^(DBUS_SESSION_BUS_ADDRESS|XDG_RUNTIME_DIR)=" | xargs);
     busctl --user set-property org.gnome.Mutter.DisplayConfig /org/gnome/Mutter/DisplayConfig org.gnome.Mutter.DisplayConfig PowerSaveMode i'
restore() { $SSH "$PSM 0" 2>/dev/null; }
trap restore EXIT
MOZ_LOG_MODULES="${MOZ_LOG_MODULES:-sync,MtkV4l2:3}" launch_page "http://127.0.0.1:8077/clips/$CLIP" "$BIN" "$OUT"
sleep 5
marionette contentjs "$HERE/video_state.js" > "$OUT/before.json" 2>/dev/null
$SSH "$PSM 1"
$SSH "sleep 2; bash ~/sorrel-test/idle_cpu.sh $((BLANK - 2)) /tmp/sorrel-test" > "$OUT/cpu-blank.txt" 2>&1
marionette contentjs "$HERE/video_state.js" > "$OUT/during.json" 2>/dev/null
restore
sleep 4
marionette contentjs "$HERE/video_state.js" > "$OUT/after.json" 2>/dev/null
$SSH "bash ~/sorrel-test/idle_cpu.sh 8 /tmp/sorrel-test" > "$OUT/cpu-on.txt" 2>&1
$SSH "cat /tmp/sorrel-test/moz.log* 2>/dev/null | grep -aiE 'MtkV4l2.*(error|fail)' | head -20" > "$OUT/decoder-errors.txt"
stop_browser
python3 -I - "$OUT" "$BLANK" <<'EOF'
import json, os, re, sys
out, blank = sys.argv[1], float(sys.argv[2])
def load(n):
    try:
        return json.load(open(os.path.join(out, n)))
    except Exception:
        return {}
b, d, a = load("before.json"), load("during.json"), load("after.json")
def cores(n):
    m = re.search(r"^cores=([0-9.]+)", open(os.path.join(out, n), errors="replace").read(), re.M)
    return float(m.group(1)) if m else None
errs = open(os.path.join(out, "decoder-errors.txt")).read().strip()
checks = [
    ("playing before blank", b.get("paused") is False and (b.get("currentTime") or 0) > 1),
    ("time advanced while blank", (d.get("currentTime") or 0) >= (b.get("currentTime") or 0) + blank - 6),
    ("still playing after unblank", a.get("paused") is False and not a.get("error")),
    ("frames presented after unblank", (a.get("totalVideoFrames") or 0) > (d.get("totalVideoFrames") or 0)),
    ("no MtkV4l2 decoder errors", errs == ""),
]
print(f"cpu blank={cores('cpu-blank.txt')} cores, screen on={cores('cpu-on.txt')} cores")
print(f"before={b}\nduring={d}\nafter={a}")
fails = 0
for name, ok in checks:
    print(("PASS " if ok else "FAIL ") + name)
    fails += not ok
print(f"{fails} failure(s); raw: {out}")
sys.exit(1 if fails else 0)
EOF
