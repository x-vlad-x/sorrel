#!/bin/bash
# idle_cpu.sh — run ON THE PHONE. Samples utime+stime of the main browser process AND ALL ITS
# DESCENDANTS (content/RDD/socket/utility children are spawned via the fork server, so their
# /proc/<pid>/cmdline does NOT contain the profile path and `ps -C firefox` misses them —
# they must be found by PPid ancestry) over DURATION seconds and prints the average number
# of CPU cores used.
#
# Usage: idle_cpu.sh [DURATION_S] [MARKER]
#   MARKER (default /tmp/furifox-baseline) identifies the MAIN process: a process whose
#   cmdline contains MARKER and whose comm is firefox/furifox (not a shell).
# Output: per-process deltas (pid, comm, type, ticks, cores) and one summary line
#   "cores=<x> ticks=<n> dur=<s> procs=<k>", plus thermal/cpufreq/screen state at both ends.
set -u
DUR="${1:-30}"
MARKER="${2:-/tmp/furifox-baseline}"
CLK=$(getconf CLK_TCK)

main_pid() { for p in /proc/[0-9]*; do
  if tr '\0' ' ' < "$p/cmdline" 2>/dev/null | grep -q -- "$MARKER"; then
    case "$(cat "$p/comm" 2>/dev/null)" in firefox*|furifox*|*-bin) basename "$p";; esac
  fi; done | sort -n | head -1; }
descendants() { local p; for p in $(pgrep -P "$1"); do echo "$p"; descendants "$p"; done; }
tree() { echo "$1"; descendants "$1"; }
# utime+stime: fields 14/15 counted after the "(comm)" field, which may contain spaces ("Isolated Web Co",
# "RDD Process") — a plain awk $14+$15 read the wrong fields for those (bug fixed 2026-11-29).
ticks() { local s; s=$(sed 's/.*) //' /proc/"$1"/stat 2>/dev/null) && [ -n "$s" ] && echo "$s" | awk '{print $12+$13}' || echo 0; }
ptype() { local c; c=$(tr '\0' ' ' < /proc/"$1"/cmdline 2>/dev/null)
  if echo "$c" | grep -q -- '-contentproc'; then echo "$c" | grep -oE ' (tab|gpu|rdd|socket|utility|forkserver|web|webIsolated|privilegedabout|privilegedmozilla|prealloc|file|extension|inference)( |$)' | tail -1 | tr -d ' '
  elif [ "$1" = "$MAIN" ]; then echo parent
  else echo "forked"; fi; }   # fork-server children carry the fork server's argv; use comm
state() { echo "  cpu_temp=$(cat /sys/class/thermal/thermal_zone2/temp 2>/dev/null) cpu0=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq) cpu6=$(cat /sys/devices/system/cpu/cpu6/cpufreq/scaling_cur_freq) screen_powersave=$(busctl --user get-property org.gnome.Mutter.DisplayConfig /org/gnome/Mutter/DisplayConfig org.gnome.Mutter.DisplayConfig PowerSaveMode 2>/dev/null | awk '{print $2}') loadavg=$(cut -d' ' -f1-3 /proc/loadavg)"; }

MAIN=$(main_pid)
[ -z "$MAIN" ] && { echo "no main process matches $MARKER" >&2; exit 1; }
declare -A T0 TYPE COMM
PIDS=$(tree "$MAIN")
echo "main=$MAIN"
echo "t0 state:"; state
for p in $PIDS; do T0[$p]=$(ticks "$p"); TYPE[$p]=$(ptype "$p"); COMM[$p]=$(cat /proc/"$p"/comm 2>/dev/null | tr ' ' '_'); done
S0=$(date +%s.%N)
sleep "$DUR"
S1=$(date +%s.%N)
echo "t1 state:"; state
TOT=0
for p in $PIDS; do
  t1=$(ticks "$p"); d=$(( t1 - ${T0[$p]} )); [ "$d" -lt 0 ] && d=0
  TOT=$(( TOT + d ))
  echo "  pid=$p comm=${COMM[$p]:-?} type=${TYPE[$p]:-?} ticks=$d cores=$(echo "scale=3; $d / $CLK / ($S1 - $S0)" | bc)"
done
NEW=$(tree "$MAIN" | wc -l)
echo "cores=$(echo "scale=3; $TOT / $CLK / ($S1 - $S0)" | bc) ticks=$TOT dur=$(echo "scale=1; $S1 - $S0" | bc) procs=$(echo "$PIDS" | wc -w) procs_at_end=$NEW clk_tck=$CLK"
