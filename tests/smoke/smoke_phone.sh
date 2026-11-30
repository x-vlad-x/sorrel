#!/bin/bash
# smoke_phone.sh — run on the WORKSTATION. Functional smoke test of a Sorrel build on the phone,
# in a fresh throw-away test profile (never a real profile).
#
# Usage: smoke_phone.sh [APP] [OUTDIR]
#   APP  path of the sorrel binary ON THE PHONE (default ~/sorrel-test/sorrel/sorrel;
#        for an unpacked .deb: ~/sorrel-test/deb-root/usr/lib/sorrel/sorrel)
# Checks (PASS/FAIL per line, exit status = number of failures):
#   identity (name/version/vendor), security (Fission, sandbox levels, RDD), Sorrel default
#   prefs applied (config/prefs/sorrel.js), timer precision intact, hardware video decode used.
set -u
# Workstation work dir, resolved as in build/scripts/env.sh: an existing ~/furifox-work (the
# directory's name before the rename) is still used until it has been moved.
WORK="${SORREL_WORK:-${FURIFOX_WORK:-}}"
if [ -z "$WORK" ]; then
  WORK="$HOME/sorrel-work"
  if [ ! -d "$WORK" ] && [ -d "$HOME/furifox-work" ]; then WORK="$HOME/furifox-work"; fi
fi
APP="${1:-~/sorrel-test/sorrel/sorrel}"
OUT="${2:-$WORK/bench-raw/smoke-$(date +%Y%m%d-%H%M%S)}"
HERE=$(cd "$(dirname "$0")" && pwd)
BASE="$HERE/../../bench/suites/baseline"
PY="$WORK/venv-bench/bin/python"
SSH="ssh -o BatchMode=yes -o ConnectTimeout=15 furios"
CLIP="${SMOKE_CLIP:-http://127.0.0.1:8077/clips/h264_1080p30_60s.mp4}"
mkdir -p "$OUT"
scp -q -o BatchMode=yes "$BASE/launch_test_profile.sh" "$BASE/idle_cpu.sh" furios:~/sorrel-test/

# The test profile may also run a build from before the rename, whose process is still called furifox.
$SSH "for p in \$(pgrep -x 'firefox|sorrel|furifox'); do grep -qa /tmp/sorrel-test/profile /proc/\$p/cmdline && kill -KILL \$p; done; sleep 1; rm -rf /tmp/sorrel-test/profile /tmp/sorrel-test/moz.log*;
      mkdir -p /tmp/sorrel-test/profile;
      echo 'user_pref(\"media.autoplay.default\", 0);' > /tmp/sorrel-test/profile/user.js;
      MOZ_LOG_MODULES='sync,MtkV4l2:4' setsid nohup ~/sorrel-test/launch_test_profile.sh $APP \
        /tmp/sorrel-test/profile /tmp/sorrel-test 2828 about:blank > /tmp/sorrel-test/launch.out 2>&1 < /dev/null &
      for i in \$(seq 45); do ss -ltn | grep -q 127.0.0.1:2828 && break; sleep 1; done; sleep 3"
ssh -o BatchMode=yes -o ExitOnForwardFailure=yes -N -L 12828:127.0.0.1:2828 furios > /dev/null 2>&1 &
TUN=$!
trap 'kill $TUN 2>/dev/null' EXIT
sleep 2
M() { "$PY" -I "$BASE/marionette_snapshot.py" --port 12828 --out "$OUT" --prefix smoke "$@"; }
M support > "$OUT/support.txt" 2>&1
M prefs > "$OUT/prefs.txt" 2>&1
M video "$CLIP" --seconds 10 > "$OUT/video.txt" 2>&1
if [ "${SMOKE_MOBILE:-0}" = 1 ]; then
  M chromejs "$HERE/mobile_ui_check.js" > "$OUT/mobile.json" 2> "$OUT/mobile.err"
  M screenshot > /dev/null 2>&1
fi
$SSH "cat /tmp/sorrel-test/moz.log* 2>/dev/null" > "$OUT/moz.log"
$SSH "for p in \$(pgrep -x 'firefox|sorrel|furifox'); do grep -qa /tmp/sorrel-test/profile /proc/\$p/cmdline && kill -KILL \$p; done" || true

"$PY" -I - "$OUT" "${SMOKE_MOBILE:-0}" <<'EOF'
import json, os, re, sys
out = sys.argv[1]
mobile = sys.argv[2] == "1"
fails = 0
def check(name, ok, detail=""):
    global fails
    print(("PASS " if ok else "FAIL ") + name + (f"  [{detail}]" if detail else ""))
    fails += 0 if ok else 1
try:
    s = json.load(open(os.path.join(out, "smoke-about-support.json")))
except Exception as e:
    check("about:support snapshot", False, str(e)); sys.exit(1)
app = s.get("application", {})
check("name is Sorrel", app.get("name") == "Sorrel", app.get("name"))
check("version 161", str(app.get("version", "")).startswith("161."), app.get("version"))
check("vendor not shown as product", "Firefox" not in str(app.get("name")))
check("Fission on", app.get("fissionAutoStart") is True, app.get("fissionAutoStart"))
sb = s.get("sandbox", {})
check("content sandbox level >= 4", int(sb.get("effectiveContentSandboxLevel", 0)) >= 4,
      sb.get("effectiveContentSandboxLevel"))
check("seccomp-bpf + tsync", sb.get("hasSeccompBPF") and sb.get("hasSeccompTSync"))
prefs = {}
for line in open(os.path.join(out, "smoke-effective-prefs.txt"), errors="replace"):
    m = re.match(r"(\S+)\s*=\s*(.*)", line.strip())
    if m:
        prefs[m.group(1)] = m.group(2).strip()
def pref(name):
    return prefs.get(name, "?")
check("sorrel prefs applied (dom.maxHardwareConcurrency=8)", pref("dom.maxHardwareConcurrency") == "8",
      pref("dom.maxHardwareConcurrency"))
check("sorrel prefs applied (browser.uidensity=2)", pref("browser.uidensity") == "2", pref("browser.uidensity"))
check("immediate texture uploads (gfx.webrender.pbo-uploads=false, D18)",
      pref("gfx.webrender.pbo-uploads") == "false", pref("gfx.webrender.pbo-uploads"))
check("screen shield occlusion (widget.gtk.screen-shield-occlusion.enabled, D21)",
      pref("widget.gtk.screen-shield-occlusion.enabled") == "true", pref("widget.gtk.screen-shield-occlusion.enabled"))
check("no data submission / studies (D25)",
      pref("datareporting.policy.dataSubmissionEnabled") == "false" and pref("app.shield.optoutstudies.enabled") == "false"
      and pref("app.normandy.enabled") == "false",
      [pref(n) for n in ("datareporting.policy.dataSubmissionEnabled", "app.shield.optoutstudies.enabled", "app.normandy.enabled")])
check("media.mtk-v4l2.enabled", pref("media.mtk-v4l2.enabled") == "true", pref("media.mtk-v4l2.enabled"))
check("RDD process enabled", pref("media.rdd-process.enabled") in ("true", "?"), pref("media.rdd-process.enabled"))
check("no forced hw-decoding gate", pref("media.hardware-video-decoding.force-enabled") in ("false", "?"),
      pref("media.hardware-video-decoding.force-enabled"))
log = open(os.path.join(out, "moz.log"), errors="replace").read()
check("HW decoder initialised in RDD", "MtkV4l2VideoDecoder" in log and " init " in log)
check("no decoder errors", " error " not in log, (re.findall(r"error [^\n]*", log) or [""])[0][:120])
try:
    q = json.load(open(os.path.join(out, "smoke-video.json")))["quality"]
    check("video frames presented", (q.get("totalVideoFrames") or 0) > 200, q)
except Exception as e:
    check("video playback", False, str(e))
if mobile:
    try:
        mo = json.load(open(os.path.join(out, "mobile.json")))
    except Exception as e:
        mo = {}
        check("mobile UI probe", False, str(e))
    check("autoconfig loader configured", mo.get("autoconfig") == "mobile-ui-autoconfig.js", mo.get("autoconfig"))
    check("mobile shell loaded (stamp, content sheet)", bool(mo.get("shellStamp")) and mo.get("shellContentSheet") is True,
          [mo.get("shellStamp"), mo.get("shellContentSheet")])
    check("mobile shell defaults applied", mo.get("shellDefault_pullToRefresh") is True, mo.get("shellDefault_pullToRefresh"))
    sw = mo.get("shellWindow") or {}
    check("mobile shell active in the browser window", sw.get("touch") and sw.get("mobile") and sw.get("toolbar"), sw)
    check("timer precision kept (Spectre mitigation)", mo.get("reduceTimerPrecision") is True and
          mo.get("reduceTimerPrecisionUnconditional") is True and mo.get("timerJitter") is True)
print(f"{fails} failure(s); raw: {out}")
sys.exit(fails)
EOF
