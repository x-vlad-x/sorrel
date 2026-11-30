#!/bin/bash
# perf_page.sh — run on the WORKSTATION. Loads one page in a fresh throw-away profile on the phone
# (tools/diag/lib_launch.sh), lets it settle, records a system-wide `perf` profile with frame-pointer
# call chains for SECONDS (root on the phone, Debian package linux-perf) and summarises it OFFLINE
# with tools/diag/perf_fold.py:
#   OUT/by-process.txt   CPU (cycles) by process and thread, whole system (phoc, composer, ...)
#   OUT/parent.txt       sorrel parent process: per thread self/inclusive symbols
#   OUT/script.txt.gz    raw `perf script` (re-summarise with perf_fold.py --paths/--match/--threads)
#   OUT/kallsyms         kernel symbols of this boot
#
# Usage: perf_page.sh URL [SECONDS] [OUTDIR] [BINARY[?pref=v,...]]
#   BINARY default /usr/lib/sorrel/sorrel (installed package; matching unstripped libs in
#   DISTBIN, default $SORREL_WORK/obj-aarch64-sorrel/dist/bin — the build id must match).
# Env: SETTLE (default 15), FREQ (default 999 Hz), DISTBIN; BEFORE_RECORD / AFTER_RECORD: shell
#      run on the phone right before / after recording (e.g. blank the screen, see tests/video/screen_off.sh).
#
# Phone kernel 4.19 pitfall: with kptr_restrict<2 and root, `perf report/script`
# reads /proc/kcore and can sit in one read() for hours, unkillable and growing until OOM. Therefore
# only a COPY of /proc/kallsyms is used (`--kallsyms FILE`, no kcore next to it), kptr_restrict is
# relaxed only for that copy, perf record runs with -N (no ~/.debug build-id cache, it copied ~1 GB),
# and symbolization happens on the workstation.
set -u
. "$(dirname "$0")/../../build/scripts/work-dir.sh"   # SORREL_WORK
URL="${1:?url}"; SECS="${2:-10}"; OUT="${3:-}"; SPEC="${4:-/usr/lib/sorrel/sorrel}"
OUT="${OUT:-$SORREL_WORK/bench-raw/perf-$(date +%Y%m%d-%H%M%S)}"
SETTLE="${SETTLE:-15}"; FREQ="${FREQ:-999}"
DISTBIN="${DISTBIN:-$SORREL_WORK/obj-aarch64-sorrel/dist/bin}"
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib_launch.sh"
launch_page "$URL" "$SPEC" "$OUT"
$SSH "sleep $SETTLE
  # parent of the test browser only (the user may run the installed browser at the same time)
  P=\$(for p in \$(pgrep -x 'sorrel|firefox'); do tr '\\0' ' ' < /proc/\$p/cmdline | grep -q -- '--profile /tmp/sorrel-test/profile' && echo \$p; done | head -1)
  [ -n \"\$P\" ] || { echo 'test browser not running'; exit 1; }
  ${BEFORE_RECORD:-}
  cd /tmp/sorrel-test && sudo rm -f perf.data
  KR=\$(cat /proc/sys/kernel/kptr_restrict)
  echo 1 | sudo tee /proc/sys/kernel/kptr_restrict > /dev/null
  sudo cat /proc/kallsyms > kallsyms
  echo \$KR | sudo tee /proc/sys/kernel/kptr_restrict > /dev/null
  sudo perf record -q -N -a -F $FREQ --call-graph fp -o perf.data -- sleep $SECS 2> perf-record.err
  ${AFTER_RECORD:-}
  sudo chown \$(id -u):\$(id -g) perf.data
  echo parent_pid=\$P
  timeout 300 perf script -f -i perf.data --kallsyms kallsyms -F comm,pid,tid,period,ip,sym,dsoff 2>/dev/null | gzip -1 > script.txt.gz
" > "$OUT/remote.txt" 2>&1
$SSH "cd /tmp/sorrel-test && tar cf - script.txt.gz kallsyms perf-record.err" | tar xf - -C "$OUT"
stop_browser
PID=$(sed -n 's/^parent_pid=//p' "$OUT/remote.txt")
fold() { python3 -I "$HERE/perf_fold.py" "$OUT/script.txt.gz" --kallsyms "$OUT/kallsyms" --distbin "$DISTBIN" "$@"; }
fold --by-process --top 12 > "$OUT/by-process.txt"
[ -n "$PID" ] && fold --pid "$PID" --top 25 > "$OUT/parent.txt"
head -40 "$OUT/by-process.txt"
echo "out: $OUT (parent pid $PID)"
