#!/bin/bash
# run-decode-smoke.sh -- short real-decode smoke tests of the MediaTek V4L2 stateful decoder
# (Furifox project, v1 2026-11-28). Run ON THE PHONE from a directory holding the test clips and
# the v4l2_hide_nodes.so shim (see v4l2_hide_nodes.c). Each decode is capped at 20 s with SIGKILL,
# decodes to a null sink (nothing is displayed, nothing is written except *.log here).
#
#   ./run-decode-smoke.sh [workdir]        # default: directory of the script
#
# Clips expected (any missing clip is skipped):
#   test_h264_720p.mp4 test_h264_1080p_10s.mp4 test_h264_4k_4s.mp4 test_hevc_720p.mp4
#   test_vp9_720p.webm test_vp9_1080p_6s.webm
set -u
cd "${1:-$(dirname "$0")}" || exit 1
SHIM="$PWD/v4l2_hide_nodes.so"
export V4L2_HIDE=/dev/video4,/dev/video5,/dev/video6,/dev/video7

ff() { # ff <decoder> <clip>
    local dec=$1 clip=$2 log="ff_${1}_$(basename "$2" | sed 's/\.[^.]*$//').log"
    [ -f "$clip" ] || { echo "### ffmpeg $dec $clip: clip missing, skipped"; return; }
    echo "### ffmpeg -c:v $dec -i $clip -f null -   (LD_PRELOAD shim hides $V4L2_HIDE)"
    LD_PRELOAD="$SHIM" timeout -s KILL 20 ffmpeg -hide_banner -nostdin -loglevel verbose -benchmark \
        -c:v "$dec" -i "$clip" -f null - > "$log" 2>&1
    echo "exit=$? ($( [ $? -eq 137 ] && echo KILLED-by-timeout || true ))"
    grep -E "Using device|driver '|requesting formats|output VIDIOC|capture VIDIOC|Format .* chosen|v4l2m2m\] .*(format|size|buffers|resolution|change)|Stream #0:0|frame= |speed=|bench:|rror|Could not|Cannot|failed|Decoding failed|Invalid" "$log" \
        | grep -vE "^\s*Metadata|handler_name" | tail -25
    echo
}

gst() { # gst <pipeline...>
    local log="gst_$1.log"; shift
    echo "### gst-launch-1.0 -v $*"
    GST_DEBUG=2,v4l2videodec:4,v4l2:3 timeout -s KILL 20 gst-launch-1.0 -v "$@" > "$log" 2>&1
    echo "exit=$?"
    grep -E "v4l2(h264|vp9|vp8|h265|mpeg)dec0.*GstPad:src: caps|fpsdisplaysink0: last-message|ERROR|WARN|Execution ended|Setting pipeline to PLAYING|Got EOS|v4l2videodec.*(pool|dmabuf|mmap|DMABUF|MMAP|driver|device|format|Negotiat|Allocat)" "$log" \
        | sed -E 's/, framerate=.*$//' | awk '!seen[$0]++' | tail -20
    echo
}

echo "== decode smoke tests $(date -u +%FT%TZ) on $(uname -r) ffmpeg: $(ffmpeg -version 2>/dev/null | head -1 | cut -d' ' -f3) gst: $(gst-launch-1.0 --version 2>/dev/null | head -1)"
echo "== loopback nodes hidden from ffmpeg via LD_PRELOAD: $V4L2_HIDE"; echo
ff h264_v4l2m2m test_h264_720p.mp4
ff h264_v4l2m2m test_h264_1080p_10s.mp4
ff h264_v4l2m2m test_h264_4k_4s.mp4
ff hevc_v4l2m2m test_hevc_720p.mp4
ff vp9_v4l2m2m  test_vp9_720p.webm
ff vp9_v4l2m2m  test_vp9_1080p_6s.webm
echo "### software reference (libavcodec h264, 1080p 10 s, all threads):"
timeout -s KILL 30 ffmpeg -hide_banner -nostdin -loglevel info -benchmark -c:v h264 -i test_h264_1080p_10s.mp4 -f null - 2>&1 | grep -E "frame= |bench:" | tail -2
echo

FPS="fpsdisplaysink video-sink=fakesink text-overlay=false sync=false signal-fps-measurements=true"
[ -f test_h264_720p.mp4 ]      && gst h264_720p  filesrc location=test_h264_720p.mp4 ! qtdemux ! h264parse ! v4l2h264dec ! $FPS
[ -f test_h264_1080p_10s.mp4 ] && gst h264_1080p filesrc location=test_h264_1080p_10s.mp4 ! qtdemux ! h264parse ! v4l2h264dec ! $FPS
[ -f test_h264_4k_4s.mp4 ]     && gst h264_4k    filesrc location=test_h264_4k_4s.mp4 ! qtdemux ! h264parse ! v4l2h264dec ! $FPS
[ -f test_vp9_1080p_6s.webm ]  && gst vp9_1080p  filesrc location=test_vp9_1080p_6s.webm ! matroskademux ! v4l2vp9dec ! $FPS
[ -f test_hevc_720p.mp4 ]      && gst hevc_720p  filesrc location=test_hevc_720p.mp4 ! qtdemux ! h265parse ! v4l2h265dec ! $FPS
echo "== leftover processes:"; pgrep -a "ffmpeg|gst-launch" || echo "none"
