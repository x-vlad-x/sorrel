#!/bin/bash
# run_scenarios.sh — run on the WORKSTATION. Video robustness scenarios (tests/video/scenarios.html)
# against a Sorrel build on the phone, fresh throw-away profile, one browser instance.
#
# Usage: run_scenarios.sh [APP] [OUTDIR] [SCENARIO...]
#   APP       sorrel binary on the phone (default ~/sorrel-test/sorrel/sorrel)
#   SCENARIO  default: seek loop ended pause multi mse
# Needs: clips from bench/suites/video/make_clips.sh, http server on the phone (127.0.0.1:8077
# serving /tmp/sorrel-probe). Per scenario: PASS/FAIL from the page + the MtkV4l2 log of that
# scenario (hardware decoder inits, errors). Exit status = number of failed scenarios.
# EXPECT_FALLBACK=1: negative test of the software fallback. The test profile gets
# media.mtk-v4l2.disable-ufo=false and vendor.mtk.vdec.frame.layout.mode is cleared (global,
# non-persistent Android property; restored to 0 at the end), so >=1080p H.264/HEVC comes out
# UFO-compressed: every scenario must then still PASS on the page *and* log a hardware error.
set -u
# Workstation work dir, resolved as in build/scripts/env.sh: an existing ~/furifox-work (the
# directory's name before the rename) is still used until it has been moved.
WORK="${SORREL_WORK:-${FURIFOX_WORK:-}}"
if [ -z "$WORK" ]; then
  WORK="$HOME/sorrel-work"
  if [ ! -d "$WORK" ] && [ -d "$HOME/furifox-work" ]; then WORK="$HOME/furifox-work"; fi
fi
APP="${1:-~/sorrel-test/sorrel/sorrel}"
OUT="${2:-$WORK/bench-raw/video-scenarios-$(date +%Y%m%d-%H%M%S)}"
shift $(( $# < 2 ? $# : 2 ))
SCEN=("$@"); [ ${#SCEN[@]} -gt 0 ] || SCEN=(seek loop ended pause multi mse)
HERE=$(cd "$(dirname "$0")" && pwd)
BASE="$HERE/../../bench/suites/baseline"
PY="$WORK/venv-bench/bin/python"
SSH="ssh -o BatchMode=yes -o ConnectTimeout=15 furios"
mkdir -p "$OUT"
scp -q -o BatchMode=yes "$BASE/launch_test_profile.sh" furios:~/sorrel-test/
scp -q -o BatchMode=yes "$HERE/scenarios.html" furios:/tmp/sorrel-probe/video-scenarios.html
# The test profile may also run a build from before the rename, whose process is still called furifox.
$SSH "for p in \$(pgrep -x 'firefox|sorrel|furifox'); do grep -qa /tmp/sorrel-test/profile /proc/\$p/cmdline && kill -KILL \$p; done; sleep 1; rm -rf /tmp/sorrel-test/profile /tmp/sorrel-test/moz.log*;
      mkdir -p /tmp/sorrel-test/profile;
      echo 'user_pref(\"media.autoplay.default\", 0);' > /tmp/sorrel-test/profile/user.js;
      if [ ${EXPECT_FALLBACK:-0} = 1 ]; then
        echo 'user_pref(\"media.mtk-v4l2.disable-ufo\", false);' >> /tmp/sorrel-test/profile/user.js
        setprop vendor.mtk.vdec.frame.layout.mode ''
      fi;
      MOZ_LOG_MODULES='sync,MtkV4l2:4' setsid nohup ~/sorrel-test/launch_test_profile.sh $APP \
        /tmp/sorrel-test/profile /tmp/sorrel-test 2828 about:blank > /tmp/sorrel-test/launch.out 2>&1 < /dev/null &
      for i in \$(seq 45); do ss -ltn | grep -q 127.0.0.1:2828 && break; sleep 1; done; sleep 3"
ssh -o BatchMode=yes -o ExitOnForwardFailure=yes -N -L 12828:127.0.0.1:2828 furios > /dev/null 2>&1 &
TUN=$!
trap 'kill $TUN 2>/dev/null' EXIT
sleep 2
"$PY" -I - "$OUT" "${EXPECT_FALLBACK:-0}" "${SCEN[@]}" <<'EOF'
import json, subprocess, sys, time
from marionette_driver.marionette import Marionette
out, fallback, scen = sys.argv[1], sys.argv[2] == "1", sys.argv[3:]
def phone_log():
    # parent + child log files are concatenated, so only line *counts* are comparable over time
    return subprocess.run(["ssh", "-o", "BatchMode=yes", "furios",
                           "cat /tmp/sorrel-test/moz.log* 2>/dev/null"], capture_output=True, text=True).stdout
def inits(log):
    return [l for l in log.splitlines() if "MtkV4l2VideoDecoder(" in l and " init " in l]
def errors(log):
    return [l[-160:] for l in log.splitlines() if "MtkV4l2" in l and (" error " in l or "failed" in l)]
m = Marionette(host="127.0.0.1", port=12828)
m.start_session()
fails, results = 0, {}
for s in scen:
    b = phone_log(); before_i, before_e = len(inits(b)), len(errors(b))
    m.navigate("about:blank")
    m.navigate(f"http://127.0.0.1:8077/video-scenarios.html#{s}")
    t0, title = time.time(), ""
    while time.time() - t0 < 90:
        title = m.title
        if title.startswith("DONE:"):
            break
        time.sleep(1)
    res = json.loads(title[5:]) if title.startswith("DONE:") else {"ok": False, "exception": "no result in 90 s"}
    a = phone_log()
    res["hw_inits"] = len(inits(a)) - before_i
    res["hw_errors"] = errors(a)[before_e:][:5]
    if fallback:  # hardware must fail cleanly and the page must not notice
        ok = bool(res.get("ok")) and bool(res["hw_errors"])
    else:
        ok = bool(res.get("ok")) and res["hw_inits"] > 0 and not res["hw_errors"]
    fails += 0 if ok else 1
    results[s] = res
    print(("PASS " if ok else "FAIL ") + s + "  " + json.dumps(res)[:400])
json.dump(results, open(f"{out}/results.json", "w"), indent=1)
m.delete_session()
print(f"{fails} failed of {len(scen)}; raw: {out}")
sys.exit(fails)
EOF
rc=$?
$SSH "cat /tmp/sorrel-test/moz.log* 2>/dev/null; for p in \$(pgrep -x 'firefox|sorrel|furifox'); do grep -qa /tmp/sorrel-test/profile /proc/\$p/cmdline && kill -KILL \$p; done" > "$OUT/moz.log" || true
[ "${EXPECT_FALLBACK:-0}" = 1 ] && $SSH "setprop vendor.mtk.vdec.frame.layout.mode 0; getprop vendor.mtk.vdec.frame.layout.mode"
exit $rc
