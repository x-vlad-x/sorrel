# lib_launch.sh — sourced by tools/diag/*.sh (workstation side). Starts a Sorrel/Firefox binary on
# the phone with a fresh throw-away profile (/tmp/sorrel-test/profile, never the user's profiles),
# waits for Marionette and navigates to a URL (the command-line URL is ignored under Marionette).
#
#   launch_page URL SPEC OUTDIR      SPEC = BINARY[?pref=value,...]
#   marionette CMD [ARGS...]         run bench/suites/baseline/marionette_snapshot.py through a tunnel
#   stop_browser
# Prefs always added: media.autoplay.default=0 (video documents start playing without a click), and
# extensions.autoDisableScopes=15 + mobile-ui.migration.system-addons=true: extensions that the
# phone's OS packages install (webext-*, e.g. uBlock Origin) stay off. The mobile shell turns them on,
# as the system firefox does, and they cost Speedometer 3.1 about 6 %, so results would depend on
# what happens to be installed on the phone. Prefs given in SPEC override all of these.
# Env: MOZ_LOG_MODULES is forwarded to the phone (log in /tmp/sorrel-test/moz.log*);
#      SYSTEM_EXTENSIONS=1 keeps the OS-installed extensions as an installed Sorrel has them.
LIB_HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$LIB_HERE/../../build/scripts/work-dir.sh"
LIB_BASE="$LIB_HERE/../../bench/suites/baseline"
SSH="ssh -o BatchMode=yes -o ConnectTimeout=15 furios"
PY="$SORREL_WORK/venv-bench/bin/python"
MARIONETTE_OUT="${MARIONETTE_OUT:-/tmp}"

_userjs() {
  python3 -I -c '
import sys
for kv in filter(None, sys.argv[1].split(",")):
    k, v = kv.split("=", 1)
    if not (v in ("true", "false") or v.lstrip("-").isdigit()):
        v = "\"" + v + "\""
    print(f"user_pref(\"{k}\", {v});")' "$1"
}

marionette() {
  ssh -o BatchMode=yes -o ExitOnForwardFailure=yes -N -L 12828:127.0.0.1:2828 furios > /dev/null 2>&1 &
  local tun=$!
  sleep 2
  "$PY" -I "$LIB_BASE/marionette_snapshot.py" --port 12828 --out "$MARIONETTE_OUT" --prefix diag "$@"
  local rc=$?
  kill $tun 2>/dev/null; wait $tun 2>/dev/null
  return $rc
}

launch_page() {
  local url="$1" spec="$2" out="$3"
  local bin=${spec%%\?*} prefs="" base="media.autoplay.default=0"
  [ "$spec" != "$bin" ] && prefs=${spec#*\?}
  [ "${SYSTEM_EXTENSIONS:-0}" = 1 ] ||
    base="$base,extensions.autoDisableScopes=15,mobile-ui.migration.system-addons=true"
  mkdir -p "$out"; MARIONETTE_OUT="$out"
  scp -q -o BatchMode=yes "$LIB_BASE/launch_test_profile.sh" furios:~/sorrel-test/
  stop_browser
  _userjs "$base${prefs:+,$prefs}" | $SSH "
      rm -rf /tmp/sorrel-test/profile; mkdir -p /tmp/sorrel-test/profile;
      cat > /tmp/sorrel-test/profile/user.js;
      ${MOZ_LOG_MODULES:+MOZ_LOG_MODULES='$MOZ_LOG_MODULES'} setsid nohup ~/sorrel-test/launch_test_profile.sh $bin /tmp/sorrel-test/profile /tmp/sorrel-test 2828 about:blank \
        > /tmp/sorrel-test/launch.out 2>&1 < /dev/null &
      for i in \$(seq 45); do ss -ltn | grep -q 127.0.0.1:2828 && break; sleep 1; done; sleep 3"
  # launch_test_profile.sh refuses when another browser runs; Marionette would then talk to that one.
  if $SSH "grep -qE 'REFUSE|DIED' /tmp/sorrel-test/launch.out"; then
    echo "launch_page: browser did not start:" >&2; $SSH "cat /tmp/sorrel-test/launch.out" >&2
    return 1
  fi
  marionette pageload "$url" > "$out/pageload.txt" 2>&1
}

# Stops every firefox/sorrel process started on our throw-away profile (also system Firefox runs used
# for comparison), never the user's own browser (its cmdline has no /tmp/sorrel-test/profile).
KILL_TEST_BROWSERS='for p in $(pgrep -x "firefox|sorrel"); do grep -qa -- /tmp/sorrel-test/profile /proc/$p/cmdline 2>/dev/null && kill $1 $p; done'
stop_browser() { $SSH "set -- -TERM; $KILL_TEST_BROWSERS; sleep 2; set -- -KILL; $KILL_TEST_BROWSERS" || true; }
