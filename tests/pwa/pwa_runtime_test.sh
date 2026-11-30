#!/bin/bash
# pwa_runtime_test.sh — run on the WORKSTATION. End-to-end test of Furifox as the PWAsForFirefox
# (firefoxpwa) runtime (D24) in an ISOLATED firefoxpwa user-data dir on the phone
# (FFPWA_USERDATA=/tmp/furifox-test/ffpwa): the user's own web apps, profiles, runtime and desktop
# entries are never used or touched (--no-system-integration).
#   1. furifox-pwa-runtime link  -> runtime = symlinks to APPDIR
#   2. firefoxpwa site install   -> local test app (tests/pwa/app on the phone's 127.0.0.1:8077)
#   3. firefoxpwa site launch    -> checks: Furifox process on the web app profile, firefoxpwa's
#      chrome loaded (profile prefs written by its boot module), mobile UI loader ran, screenshot
#   4. furifox-pwa-runtime unlink
# Usage: pwa_runtime_test.sh [APPDIR] [OUTDIR]   (APPDIR default /usr/lib/furifox; an extracted
#        .deb tree works too, e.g. ~/furifox-test/deb-X/usr/lib/furifox)
set -u
APPDIR="${1:-/usr/lib/furifox}"
OUT="${2:-$HOME/furifox-work/bench-raw/pwa-$(date +%Y%m%d-%H%M%S)}"
HERE=$(cd "$(dirname "$0")" && pwd)
SSH="ssh -o BatchMode=yes -o ConnectTimeout=15 furios"
mkdir -p "$OUT"
tar -C "$HERE/app" -cf - . | $SSH "rm -rf /tmp/furifox-probe/pwa; mkdir -p /tmp/furifox-probe/pwa; tar -C /tmp/furifox-probe/pwa -xf -"
scp -q -o BatchMode=yes "$HERE/../../packaging/furifox-pwa-runtime" furios:/tmp/furifox-test/furifox-pwa-runtime
$SSH "bash -s" > "$OUT/remote.txt" 2>&1 <<EOF
set -u
export FFPWA_USERDATA=/tmp/furifox-test/ffpwa FURIFOX_APP_DIR=$APPDIR
RT=/tmp/furifox-test/furifox-pwa-runtime
stopapps() { for p in \$(pgrep -f -- "\$FFPWA_USERDATA"); do kill \$1 \$p 2>/dev/null; done; }
stopapps -TERM; sleep 1; stopapps -KILL
rm -rf "\$FFPWA_USERDATA"
echo "== link"; bash \$RT link; bash \$RT status; ls -la "\$FFPWA_USERDATA/runtime"
echo "== install"
firefoxpwa site install http://127.0.0.1:8077/pwa/manifest.json --no-system-integration 2>&1 | tail -3
ID=\$(python3 -c "import json;c=json.load(open('\$FFPWA_USERDATA/config.json'));print(next(iter(c['sites'])))")
PROFILE=\$(python3 -c "import json;c=json.load(open('\$FFPWA_USERDATA/config.json'));print(c['sites']['\$ID']['profile'])")
echo "site=\$ID profile=\$PROFILE"
echo "== launch"
PHOC=\$(pgrep -x phoc | head -1)
for v in XDG_RUNTIME_DIR DBUS_SESSION_BUS_ADDRESS; do
  kv=\$(tr '\0' '\n' < /proc/\$PHOC/environ | grep -m1 "^\$v=") && export "\$kv"
done
# phoc is the compositor itself (no WAYLAND_DISPLAY in its environment); same default as
# bench/suites/baseline/launch_test_profile.sh
export WAYLAND_DISPLAY=wayland-0 XDG_SESSION_TYPE=wayland MOZ_ENABLE_WAYLAND=1 EGL_PLATFORM=wayland \
  __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/10_libhybris.json LD_PRELOAD=libglesshadercache.so
setsid firefoxpwa site launch "\$ID" > /tmp/furifox-test/ffpwa-launch.log 2>&1 < /dev/null &
sleep 20
echo "== processes"; pgrep -af -- "\$FFPWA_USERDATA" | cut -c1-200
P=\$(for p in \$(pgrep -f -- "\$FFPWA_USERDATA/profiles"); do tr '\0' ' ' < /proc/\$p/cmdline | grep -q -- '-contentproc' || echo \$p; done | head -1)
echo "parent=\$P exe=\$(readlink /proc/\$P/exe 2>/dev/null)"
grim /tmp/furifox-test/pwa-screen.png 2>/dev/null && echo screenshot ok
stopapps -TERM; sleep 4; stopapps -KILL
PD="\$FFPWA_USERDATA/profiles/\$PROFILE"
echo "== profile prefs"
grep -E '"furifox.mobile-ui.stamp"|"browser.sessionstore.max_tabs_undo"|"sidebar.revamp"|"browser.shell.checkDefaultBrowser"' "\$PD/prefs.js" | cut -c1-160
# prefs that only firefoxpwa's chrome (pwa/boot.sys.mjs) writes into a web app profile
grep -qE '"browser.sessionstore.max_tabs_undo"|"sidebar.revamp"' "\$PD/prefs.js" && echo "pwa window: firefoxpwa chrome ran"
ls "\$PD/chrome/pwa/chrome.manifest" > /dev/null 2>&1 && echo "pwa chrome present in profile"
# the window really loaded the app (a restored session instead left an empty new tab, 0furifox7)
# (a copy with its WAL: the history of a just-closed profile is still in places.sqlite-wal)
rm -rf /tmp/furifox-test/pwa-places; mkdir -p /tmp/furifox-test/pwa-places
cp "\$PD"/places.sqlite* /tmp/furifox-test/pwa-places/ 2>/dev/null
python3 -I -c "import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); print('visited:', [r[0] for r in c.execute(\"select url from moz_places where url like 'http://127.0.0.1:8077/pwa/%' and visit_count>0\")])" /tmp/furifox-test/pwa-places/places.sqlite 2>&1
echo "== unlink"; bash \$RT unlink; bash \$RT status
EOF
scp -q -o BatchMode=yes furios:/tmp/furifox-test/pwa-screen.png "$OUT/" 2>/dev/null
cat "$OUT/remote.txt"
python3 -I - "$OUT/remote.txt" "$APPDIR" <<'PY'
import re, sys
t = open(sys.argv[1], errors="replace").read()
app = sys.argv[2]
checks = [
    ("runtime linked to Furifox", "web apps use Furifox" in t),
    ("web app installed", re.search(r"^site=\S+ profile=\S+", t, re.M) is not None),
    ("Furifox runs the web app profile", re.search(r"^parent=\d+ exe=" + re.escape(app.rstrip("/")) + r"/furifox$", t, re.M) is not None),
    ("mobile UI loader ran (furifox.mobile-ui.stamp)", '"furifox.mobile-ui.stamp"' in t),
    ("firefoxpwa chrome ran (web app window)", 'pwa window' in t),
    ("the web app's page was loaded", re.search(r"^visited: \['http://127\.0\.0\.1:8077/pwa/", t, re.M) is not None),
    ("unlink restored state", "Furifox runtime removed" in t or "previous runtime restored" in t),
]
fails = 0
for name, ok in checks:
    print(("PASS " if ok else "FAIL ") + name)
    fails += not ok
sys.exit(1 if fails else 0)
PY
