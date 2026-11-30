#!/bin/bash
# make_scroll_page.sh — run on the WORKSTATION. Generates a deterministic, offline "news feed" test page
# (text, 48 JPEG images of mixed sizes, rounded cards with shadows, sticky header) that scrolls itself at
# a constant speed with requestAnimationFrame and records frame-interval statistics in
# window.__scrollStats. Copies it to the phone's test web root: furios:/tmp/furifox-probe/scroll/
# (tmpfs: re-run after a phone reboot).
#
# Usage: make_scroll_page.sh [SPEED_PX_PER_S]   (default 1500; ?speed=N in the URL overrides it)
# URL on the phone: http://127.0.0.1:8077/scroll/index.html
# Measure with bench/suites/page/scroll_ab.sh (reads the stats via scroll_stats.js).
set -eu
SPEED="${1:-1500}"
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/scroll"
# Images: ffmpeg test sources (deterministic), different sizes so the texture cache sees varied uploads.
i=0
for src in testsrc2 smptehdbars mandelbrot rgbtestsrc yuvtestsrc cellauto; do
  for size in 1080x720 720x720 1280x540 640x960 960x640 800x450 1200x800 600x600; do
    i=$((i + 1))
    ffmpeg -loglevel error -y -f lavfi -i "$src=size=$size:rate=1" -frames:v 1 -q:v 4 "$W/scroll/img$i.jpg"
  done
done
python3 -I - "$W/scroll/index.html" "$SPEED" "$i" <<'EOF'
import sys, random
path, speed, n = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
rnd = random.Random(1234)
words = ("lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor incididunt ut labore "
         "et dolore magna aliqua furiphone mediatek webrender compositor wayland phosh frame budget").split()
cards = []
for k in range(1, n + 1):
    para = " ".join(rnd.choice(words) for _ in range(rnd.randint(40, 90)))
    cards.append(f'<article class="card"><h2>Card {k}: {" ".join(rnd.choice(words) for _ in range(5))}</h2>'
                 f'<img src="img{k}.jpg" loading="lazy" decoding="async" alt=""><p>{para}</p>'
                 f'<p>{para[::-1]}</p></article>')
html = f"""<!DOCTYPE html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>scroll-feed</title>
<style>
body {{ margin: 0; font: 16px/1.5 sans-serif; background: #eef1f4; color: #222; }}
header {{ position: sticky; top: 0; background: #234; color: #fff; padding: 12px 16px; z-index: 2;
          box-shadow: 0 2px 6px rgba(0,0,0,.3); }}
.card {{ background: #fff; margin: 12px; padding: 12px; border-radius: 12px; box-shadow: 0 2px 8px rgba(0,0,0,.15); }}
.card img {{ width: 100%; height: auto; border-radius: 8px; display: block; }}
h2 {{ font-size: 18px; margin: 4px 0 8px; }}
</style></head><body><header>Furifox scroll feed</header>
{''.join(cards)}
<script>
// Constant-speed auto scroll (px/s), wraps to the top at the end. Stats: frame intervals from rAF.
const speed = Number(new URLSearchParams(location.search).get("speed") || {speed});
const s = window.__scrollStats = {{ frames: 0, over1_5x: 0, over3x: 0, sum: 0, max: 0, start: 0, wraps: 0 }};
let last = 0, pos = 0, vsync = 1000 / 90;
function tick(t) {{
  if (last) {{
    const dt = t - last;
    s.frames++; s.sum += dt; s.max = Math.max(s.max, dt);
    if (s.frames === 30) vsync = s.sum / 30;   // estimate the refresh interval early on
    if (s.frames > 30) {{ if (dt > 1.5 * vsync) s.over1_5x++; if (dt > 3 * vsync) s.over3x++; }}
    pos += speed * dt / 1000;
    const maxY = document.documentElement.scrollHeight - innerHeight;
    if (pos >= maxY) {{ pos = 0; s.wraps++; }}
    window.scrollTo(0, pos);
  }} else s.start = t;
  last = t;
  requestAnimationFrame(tick);
}}
addEventListener("load", () => requestAnimationFrame(tick));
</script></body></html>"""
open(path, "w").write(html)
EOF
ssh -o BatchMode=yes furios 'mkdir -p /tmp/furifox-probe/scroll'
tar cf - -C "$W/scroll" . | ssh -o BatchMode=yes furios 'tar xf - -C /tmp/furifox-probe/scroll'
echo "scroll page: $i images -> furios:/tmp/furifox-probe/scroll/index.html (http://127.0.0.1:8077/scroll/index.html)"
