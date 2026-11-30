#!/bin/bash
# startup_ab.sh — start-up cost of the multi-locale omni.ja (D27). WORKSTATION; test browsers only
# (throw-away profile /tmp/furifox-test/profile, tools/diag/lib_launch.sh conventions).
#
#   tests/l10n/startup_ab.sh N APPDIR_A APPDIR_B      app dirs relative to the phone user's home
#   e.g. tests/l10n/startup_ab.sh 3 furifox-test/deb-l10n-enus/usr/lib/furifox furifox-test/deb-l10n/usr/lib/furifox
#
# For each variant and round (alternating): a first start creates the profile (not measured), the
# browser is stopped, then started again on the same profile = warm start that is measured with
# Services.startup.getStartupInfo() (ms from process start to main / firstPaint / sessionRestored)
# plus the launcher's seconds until Marionette listens. The phone's LANG (ru_RU.UTF-8) is used.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
. "$ROOT/tools/diag/lib_launch.sh"
N="${1:?N}"; shift
start_on_profile() {   # $1 = app dir; keeps the profile
  $SSH "setsid nohup ~/furifox-test/launch_test_profile.sh \$HOME/$1/furifox /tmp/furifox-test/profile /tmp/furifox-test 2828 about:blank \
      > /tmp/furifox-test/launch.out 2>&1 < /dev/null &
    for i in \$(seq 60); do ss -ltn | grep -q 127.0.0.1:2828 && break; sleep 1; done; sleep 4; tail -1 /tmp/furifox-test/launch.out"
}
for r in $(seq "$N"); do
  for app in "$@"; do
    stop_browser
    $SSH "rm -rf /tmp/furifox-test/profile; mkdir -p /tmp/furifox-test/profile"
    start_on_profile "$app" > /dev/null
    sleep 5; stop_browser; sleep 2
    t=$(start_on_profile "$app" | awk '{print $2}')
    info=$(UI_APP="$app" bash "$ROOT/tools/ui/ui.sh" js 'const s = Services.startup.getStartupInfo(); const d = k => s[k] ? s[k] - s.process : null;
      return [Services.locale.appLocaleAsBCP47, d("main"), d("firstPaint2") ?? d("firstPaint"), d("sessionRestored")].join(" ");' \
      | python3 -c 'import json,sys; print(json.load(sys.stdin)["ok"])')
    echo "round=$r app=$app marionette_s=$t locale/main/firstPaint/sessionRestored_ms=$info"
  done
done
UI_APP="$1" bash "$ROOT/tools/ui/ui.sh" stop
