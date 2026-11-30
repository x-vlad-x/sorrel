#!/bin/bash
# rdd_hwdec.sh — run ON THE PHONE (copied by site_video.sh). Prints rdd_video_fds=N for the RDD
# process of the test browser (profile /tmp/furifox-test/profile): N>0 = the MediaTek hardware
# decoder node is open, i.e. hardware decoding is in use. RDD is started by the fork server, so its
# owner is found through -parentPid; the sandboxed RDD is non-dumpable, so its fd table needs root
# (passwordless sudo on the test phone, read-only).
for p in $(pgrep -x "RDD Process"); do
  # fork-server children carry their whole command line as one space-separated string
  pp=$(tr '\0 ' '\n\n' < "/proc/$p/cmdline" | grep -A1 -x -- -parentPid | tail -1)
  [ -n "$pp" ] && tr '\0' ' ' < "/proc/$pp/cmdline" 2>/dev/null | grep -q -- /tmp/furifox-test/profile || continue
  echo "rdd_video_fds=$(sudo -n ls -l "/proc/$p/fd" 2>/dev/null | grep -c /dev/video)"
done
