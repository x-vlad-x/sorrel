#!/bin/bash
# make_clips.sh — run on the WORKSTATION. Generates the long synthetic test clips used by the
# video suites (hwdec_ab.sh, robustness tests) and copies them to the phone.
#
# Usage: make_clips.sh [OUTDIR] [SECONDS]      (defaults: $SORREL_WORK/clips, 60)
# Content: ffmpeg testsrc2 (moving pattern + counter) blended with temporal noise so that the
# bitrate and motion are closer to real video than a static pattern; a 440 Hz tone as audio
# (AAC in MP4, Opus in WebM) because A/V sync affects frame dropping. Bitrates roughly match
# YouTube's recommended upload rates. GOP = 2 s, closed, like streaming encodes.
# On the phone the clips land in ~/sorrel-test/clips and are linked into /tmp/sorrel-probe/clips
# (served by `python3 -m http.server 8077 --bind 127.0.0.1` from /tmp/sorrel-probe).
set -euo pipefail
. "$(dirname "$0")/../../../build/scripts/work-dir.sh"   # SORREL_WORK
OUT="${1:-$SORREL_WORK/clips}"
SECS="${2:-60}"
mkdir -p "$OUT"

src() {  # $1=WxH $2=fps
  echo "-f lavfi -i testsrc2=size=$1:rate=$2:duration=$SECS -f lavfi -i sine=frequency=440:sample_rate=48000:duration=$SECS"
}
vf="noise=alls=12:allf=t,format=yuv420p"

enc() {  # name size fps codec-args audio-args
  local name=$1 size=$2 fps=$3 vargs=$4 aargs=$5
  [ -s "$OUT/$name" ] && { echo "keep $name"; return; }
  echo "encode $name"
  # shellcheck disable=SC2046,SC2086
  ffmpeg -hide_banner -loglevel error -y $(src "$size" "$fps") -vf "$vf" $vargs -g $((fps * 2)) \
    $aargs -shortest "$OUT/$(dirname "$name")/.$(basename "$name").tmp.${name##*.}"
  mv "$OUT/$(dirname "$name")/.$(basename "$name").tmp.${name##*.}" "$OUT/$name"
}

X264="-c:v libx264 -preset medium -profile:v high -tune film -bf 3 -sc_threshold 0"
AAC="-c:a aac -b:a 128k -movflags +faststart"
OPUS="-c:a libopus -b:a 128k"
enc h264_1080p30_${SECS}s.mp4 1920x1080 30 "$X264 -b:v 5M -maxrate 7M -bufsize 10M" "$AAC"
enc h264_1080p60_${SECS}s.mp4 1920x1080 60 "$X264 -b:v 8M -maxrate 11M -bufsize 16M" "$AAC"
enc h264_720p30_${SECS}s.mp4 1280x720 30 "$X264 -b:v 2500k -maxrate 3500k -bufsize 5M" "$AAC"
enc h264_2160p30_${SECS}s.mp4 3840x2160 30 "$X264 -b:v 20M -maxrate 28M -bufsize 40M" "$AAC"
enc h264_1080x1920p30_${SECS}s.mp4 1080x1920 30 "$X264 -b:v 5M -maxrate 7M -bufsize 10M" "$AAC"
enc hevc_1080p30_${SECS}s.mp4 1920x1080 30 \
  "-c:v libx265 -preset fast -tag:v hvc1 -b:v 3M -x265-params log-level=error:keyint=60:min-keyint=60:scenecut=0" "$AAC"
enc vp9_1080p30_${SECS}s.webm 1920x1080 30 \
  "-c:v libvpx-vp9 -b:v 3M -deadline good -cpu-used 4 -row-mt 1 -tile-columns 2 -threads 16" "$OPUS"
enc vp9_2160p30_${SECS}s.webm 3840x2160 30 \
  "-c:v libvpx-vp9 -b:v 12M -deadline good -cpu-used 5 -row-mt 1 -tile-columns 3 -threads 16" "$OPUS"
# 4K60 at YouTube's 2160p60 rates (VP9 itag 315 is ~28 Mbit/s)
enc vp9_2160p60_${SECS}s.webm 3840x2160 60 \
  "-c:v libvpx-vp9 -b:v 24M -deadline good -cpu-used 5 -row-mt 1 -tile-columns 3 -threads 16" "$OPUS"
enc h264_2160p60_${SECS}s.mp4 3840x2160 60 "$X264 -b:v 30M -maxrate 40M -bufsize 60M" "$AAC"
enc vp8_720p30_${SECS}s.webm 1280x720 30 "-c:v libvpx -b:v 2M -deadline good -cpu-used 4 -threads 8" "$OPUS"

(cd "$OUT" && sha256sum -- *.mp4 *.webm > SHA256SUMS)

# Scenario clips for tests/video (kept out of SHA256SUMS so hwdec_matrix.sh does not pick them up):
# fragmented MP4 (video only, 1 s fragments) for MSE incl. a 720p -> 1080p switch, and a 3 s clip for
# loop / ended (drain) tests.
mkdir -p "$OUT/scenario"
frag() {  # name size
  [ -s "$OUT/scenario/$1" ] && return
  # shellcheck disable=SC2086
  ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc2=size=$2:rate=30:duration=10" -vf "$vf" \
    $X264 -b:v 4M -g 30 -an -movflags frag_keyframe+empty_moov+default_base_moof "$OUT/scenario/$1"
}
frag fmp4_h264_720p_10s.mp4 1280x720
frag fmp4_h264_1080p_10s.mp4 1920x1080
[ -s "$OUT/scenario/h264_720p30_3s.mp4" ] || SECS=3 enc scenario/h264_720p30_3s.mp4 1280x720 30 \
  "$X264 -b:v 2500k" "$AAC"
(cd "$OUT/scenario" && sha256sum -- *.mp4 > SHA256SUMS)
ssh -o BatchMode=yes furios 'mkdir -p ~/sorrel-test/clips /tmp/sorrel-probe && ln -sfn ~/sorrel-test/clips /tmp/sorrel-probe/clips'
rsync -a --info=name "$OUT"/ furios:sorrel-test/clips/
ssh -o BatchMode=yes furios 'cd ~/sorrel-test/clips && sha256sum -c --quiet SHA256SUMS && echo phone: clips ok'
