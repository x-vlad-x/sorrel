#!/bin/bash
# procinfo_phone.sh — run ON THE PHONE. /proc-based replacement for ChromeUtils.requestProcInfo()
# (which throws NS_ERROR_FAILURE [nsIURI.userPass] on Firefox 151.0.4/FuriOS). Lists the main
# browser process and ALL ITS DESCENDANTS (fork-server children do not carry the profile path
# in their cmdline, so ancestry via PPid is the only reliable way) with pid, ppid, comm, type,
# VmRSS/VmSwap/RssAnon/RssFile/RssShmem (kB), USS (smaps_rollup Private_*), Threads,
# utime+stime, and prints totals as JSON.
#
# Usage: procinfo_phone.sh [MARKER]   MARKER (default /tmp/furifox-baseline) identifies the
#        main process (cmdline contains MARKER and comm is firefox/furifox).
set -u
MARKER="${1:-/tmp/furifox-baseline}"
CLK=$(getconf CLK_TCK)
main_pid() { for p in /proc/[0-9]*; do
  if tr '\0' ' ' < "$p/cmdline" 2>/dev/null | grep -q -- "$MARKER"; then
    case "$(cat "$p/comm" 2>/dev/null)" in firefox*|furifox*|*-bin) basename "$p";; esac
  fi; done | sort -n | head -1; }
descendants() { local p; for p in $(pgrep -P "$1"); do echo "$p"; descendants "$p"; done; }
MAIN=$(main_pid)
[ -z "$MAIN" ] && { echo "{\"error\": \"no main process matches $MARKER\"}"; exit 1; }
first=1; tot_rss=0; tot_swap=0; tot_uss=0; tot_threads=0; tot_ticks=0; n=0
echo "{\"timestamp\": $(date +%s), \"clk_tck\": $CLK, \"marker\": \"$MARKER\", \"main_pid\": $MAIN, \"processes\": ["
for pid in $MAIN $(descendants "$MAIN"); do
  p=/proc/$pid; [ -r "$p/status" ] || continue
  cmd=$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null)
  comm=$(cat "$p/comm" 2>/dev/null)
  if echo "$cmd" | grep -q -- '-contentproc'; then
    type=$(echo "$cmd" | grep -oE ' (tab|gpu|rdd|socket|utility|forkserver|web|webIsolated|privilegedabout|privilegedmozilla|prealloc|file|extension|inference)( |$)' | tail -1 | tr -d ' ')
    [ -z "$type" ] && type=$(echo "$cmd" | awk '{print $NF}')
  elif [ "$pid" = "$MAIN" ]; then type=parent
  else type=forked; fi
  st=$(cat "$p/status" 2>/dev/null)
  g() { echo "$st" | awk -v k="$1" '$1==k":" {print $2}'; }
  ppid=$(g PPid); rss=$(g VmRSS); swap=$(g VmSwap); anon=$(g RssAnon); file=$(g RssFile); shmem=$(g RssShmem); thr=$(g Threads)
  ticks=$(sed 's/.*) //' "$p/stat" 2>/dev/null | awk '{print $12+$13}')   # comm may contain spaces
  uss=$(awk '/^Private_(Clean|Dirty):/ {s+=$2} END {print s+0}' "$p/smaps_rollup" 2>/dev/null)
  [ $first -eq 1 ] || echo ","
  first=0
  printf '  {"pid": %s, "ppid": %s, "comm": "%s", "type": "%s", "VmRSS_kB": %s, "VmSwap_kB": %s, "RssAnon_kB": %s, "RssFile_kB": %s, "RssShmem_kB": %s, "USS_kB": %s, "threads": %s, "cpu_ticks": %s, "cpu_s": %s}' \
    "$pid" "${ppid:-0}" "$comm" "$type" "${rss:-0}" "${swap:-0}" "${anon:-0}" "${file:-0}" "${shmem:-0}" "${uss:-0}" "${thr:-0}" "${ticks:-0}" "$(awk -v t="${ticks:-0}" -v c="$CLK" 'BEGIN{printf "%.2f", t/c}')"
  tot_rss=$((tot_rss + ${rss:-0})); tot_swap=$((tot_swap + ${swap:-0})); tot_uss=$((tot_uss + ${uss:-0}))
  tot_threads=$((tot_threads + ${thr:-0})); tot_ticks=$((tot_ticks + ${ticks:-0})); n=$((n+1))
done
echo
echo "], \"totals\": {\"processes\": $n, \"VmRSS_kB\": $tot_rss, \"VmSwap_kB\": $tot_swap, \"USS_kB\": $tot_uss, \"threads\": $tot_threads, \"cpu_ticks\": $tot_ticks, \"cpu_s\": $(awk -v t="$tot_ticks" -v c="$CLK" 'BEGIN{printf "%.2f", t/c}')}}"
