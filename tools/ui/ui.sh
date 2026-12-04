#!/bin/bash
# ui.sh — workstation-side driver for mobile UI work on the phone (test instance only: throw-away
# profile /tmp/sorrel-test/profile, never the user's browser or profiles).
#
#   ui.sh sync                     rsync mobile-ui/ + autoconfig into the dev app dir on the phone
#   ui.sh start [URL] [prefs]      (re)start the dev build with a fresh profile; prefs = a=b,c=d
#   ui.sh restart [URL]            restart keeping the profile (session, prefs)
#   ui.sh js 'CODE' | ui.sh jsf FILE     run chrome-privileged JS in the browser window (returns JSON)
#   ui.sh cjs 'CODE'               run JS in the current content page
#   ui.sh shot NAME                compositor screenshot (grim) -> $OUT/NAME.png
#   ui.sh touch ARGS...            real touch input through uinput (tools/ui/touch.py on the phone)
#   ui.sh tapel 'JS'               real tap on the centre of an element; JS is an expression in the
#                                  browser window's scope (doc = document, win = window, page = the
#                                  document of the current tab if it is in the parent process), e.g.
#                                  ui.sh tapel 'doc.getElementById("mui-menu")'
#   ui.sh pos 'JS'                 only print the touch-panel coordinates of that element
#                                  (ROT=90 when the output is rotated to landscape)
#   ui.sh stop
# Env: UI_APP (app dir on the phone, default ~/sorrel-test/ui-dev), OUT (default
#      $SORREL_WORK/ui-shots), UI_BIN (binary, default $UI_APP/sorrel), SYSTEM_EXTENSIONS (default 1:
#      OS-installed extensions on, as in an installed Sorrel; see tools/diag/lib_launch.sh).
set -u
. "$(dirname "$0")/../../build/scripts/work-dir.sh"   # SORREL_WORK
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
. "$ROOT/tools/diag/lib_launch.sh"
SYSTEM_EXTENSIONS="${SYSTEM_EXTENSIONS:-1}"
UI_APP="${UI_APP:-sorrel-test/ui-dev}"              # relative to the phone user's home
UI_BIN="${UI_BIN:-\$HOME/$UI_APP/sorrel}"
OUT="${OUT:-$SORREL_WORK/ui-shots}"
CTL=/tmp/sorrel-ui-tunnel.sock
mkdir -p "$OUT"

tunnel() {
  ssh -S "$CTL" -O check furios 2>/dev/null && return 0
  # the master keeps its stdout/stderr: detach them, or a $(...) around the first drv call never returns
  ssh -o BatchMode=yes -o ExitOnForwardFailure=yes -M -S "$CTL" -f -N -L 12829:127.0.0.1:2828 furios >/dev/null 2>&1
}
drv() { tunnel && "$PY" -I "$HERE/uidrv.py" --port 12829 "$@"; }

cmd="${1:-}"; shift || true
case "$cmd" in
sync)
  # dev app dir = hardlinked copy of an extracted .deb tree; rsync replaces files (no in-place writes)
  $SSH "[ -d ~/$UI_APP ] || cp -al ~/sorrel-test/deb-pgo/usr/lib/sorrel ~/$UI_APP"
  rsync -a --delete -e "ssh -o BatchMode=yes" "$ROOT/mobile-ui/" "furios:$UI_APP/mobile-ui/"
  rsync -a -e "ssh -o BatchMode=yes" "$ROOT/config/autoconfig/mobile-ui-autoconfig.js" "furios:$UI_APP/mobile-ui-autoconfig.js"
  rsync -a -e "ssh -o BatchMode=yes" "$ROOT/config/autoconfig/mobile-ui-autoconfig-prefs.js" "furios:$UI_APP/defaults/pref/mobile-ui-autoconfig-prefs.js"
  rsync -a -e "ssh -o BatchMode=yes" "$HERE/touch.py" "furios:sorrel-test/touch.py"
  ;;
start)
  url="${1:-about:blank}"; prefs="${2:-}"
  ssh -S "$CTL" -O exit furios 2>/dev/null
  launch_page "$url" "$UI_BIN${prefs:+?$prefs}" "$OUT/launch" || exit 1
  ;;
restart)
  url="${1:-about:blank}"
  ssh -S "$CTL" -O exit furios 2>/dev/null
  stop_browser
  $SSH "setsid nohup ~/sorrel-test/launch_test_profile.sh $UI_BIN /tmp/sorrel-test/profile /tmp/sorrel-test 2828 about:blank \
        > /tmp/sorrel-test/launch.out 2>&1 < /dev/null &
      for i in \$(seq 45); do ss -ltn | grep -q 127.0.0.1:2828 && break; sleep 1; done; sleep 3; cat /tmp/sorrel-test/launch.out"
  [ "$url" = about:blank ] || drv nav "$url"
  ;;
js)   drv js "$1" ;;
jsf)  drv jsf "$1" ;;
cjs)  drv cjs "$1" ;;
nav)  drv nav "$1" ;;
shot)
  $SSH "grim /tmp/sorrel-test/ui-shot.png" && scp -q -o BatchMode=yes furios:/tmp/sorrel-test/ui-shot.png "$OUT/$1.png" && echo "$OUT/$1.png"
  ;;
touch)
  $SSH "sudo -n python3 ~/sorrel-test/touch.py $*"
  ;;
tapel|pos)
  # window origin on the screen = below the Phosh top bar (TOPBAR device px); device px = CSS px * dpr
  xy=$(drv js "const win = Services.wm.getMostRecentWindow('navigator:browser'); const doc = win.document;
       const page = win.gBrowser.selectedBrowser.contentDocument; const e = ($1);
       if (!e) throw new Error('no element'); const r = e.getBoundingClientRect();
       let ox = 0, oy = 0; if (e.ownerDocument !== doc) { const b = win.gBrowser.selectedBrowser.getBoundingClientRect(); ox = b.x; oy = b.y; }
       const d = win.devicePixelRatio;
       return Math.round((ox + r.x + r.width / 2) * d) + ' ' + Math.round(${TOPBAR:-56} + (oy + r.y + r.height / 2) * d);" \
       | python3 -c "import json,sys; print(json.load(sys.stdin)['ok'])") || { echo "tapel: element not found: $1" >&2; exit 1; }
  # ROT=90: output rotated with wlr-randr --transform 90; the touch panel stays in portrait
  if [ "${ROT:-0}" = 90 ]; then read -r lx ly <<< "$xy"; xy="$ly $((1600 - lx))"; fi
  if [ "$cmd" = pos ]; then echo "$xy"; else $SSH "sudo -n python3 ~/sorrel-test/touch.py tap $xy"; fi
  ;;
stop)
  ssh -S "$CTL" -O exit furios 2>/dev/null
  stop_browser
  ;;
*) sed -n '2,14p' "$0"; exit 1;;
esac
