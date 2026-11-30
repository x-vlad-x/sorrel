#!/bin/bash
# thread_cpu.sh — run ON THE PHONE. Per-THREAD CPU of a running browser tree over DURATION seconds
# (no perf needed: /proc/<pid>/task/<tid>/stat utime+stime). Shows which threads burn the time,
# e.g. Renderer / Compositor / WRRenderBackend / MediaDecoder / GeckoMain in the parent.
#
# Usage: thread_cpu.sh [DURATION_S] [MARKER] [TOP]
#   MARKER  substring of the main process cmdline (default /tmp/furifox-test)
#   TOP     number of threads to print (default 25)
# Output: "cores  pid  ptype  tid  thread" sorted by cores, then per-process totals.
set -u
export LC_ALL=C   # printf/bc decimal point regardless of the phone locale
DUR="${1:-10}"; MARKER="${2:-/tmp/furifox-test}"; TOP="${3:-25}"
CLK=$(getconf CLK_TCK)
main=$(for p in /proc/[0-9]*; do
  if tr '\0' ' ' < "$p/cmdline" 2>/dev/null | grep -q -- "$MARKER"; then
    case "$(cat "$p/comm" 2>/dev/null)" in firefox*|furifox*|*-bin) basename "$p";; esac
  fi; done | sort -n | head -1)
[ -n "$main" ] || { echo "no browser process with $MARKER" >&2; exit 1; }
desc() { local p; for p in $(pgrep -P "$1"); do echo "$p"; desc "$p"; done; }
pids="$main $(desc "$main")"
ptype() { local c; c=$(tr '\0' ' ' < /proc/"$1"/cmdline 2>/dev/null)
  if [ "$1" = "$main" ]; then echo parent
  else echo "$c" | grep -oE ' (tab|gpu|rdd|socket|utility|forkserver|web|webIsolated|privilegedabout|privilegedmozilla|prealloc|file|extension|inference)( |$)' | tail -1 | tr -d ' '; fi; }
snap() { for p in $pids; do for t in /proc/"$p"/task/*; do
  [ -r "$t/stat" ] || continue
  # comm may contain spaces/parens: take the fields after the last ')'
  ticks=$(sed 's/.*) //' "$t/stat" | awk '{print $12+$13}')
  echo "$p $(basename "$t") $ticks"
done; done; }
declare -A before
while read -r p t k; do before["$p/$t"]=$k; done < <(snap)
sleep "$DUR"
out=$(while read -r p t k; do
  b=${before["$p/$t"]:-$k}
  d=$((k - b)); [ "$d" -gt 0 ] || continue
  printf "%.3f %s %s %s %s\n" "$(echo "$d / $CLK / $DUR" | bc -l)" "$p" "$(ptype "$p")" "$t" \
    "$(tr ' ' '_' < /proc/"$p"/task/"$t"/comm 2>/dev/null)"
done < <(snap) | sort -rn)
echo "cores    pid    ptype   tid    thread"
echo "$out" | head -n "$TOP" | awk '{printf "%-8s %-6s %-7s %-6s %s\n", $1, $2, $3, $4, $5}'
echo "--- per process"
echo "$out" | awk '{s[$2" "$3]+=$1} END {for (k in s) printf "%.3f %s\n", s[k], k}' | sort -rn
echo "--- total $(echo "$out" | awk '{s+=$1} END {printf "%.3f", s}') cores over ${DUR}s"
