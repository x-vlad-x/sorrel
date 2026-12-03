#!/usr/bin/env python3
"""Convert a raw decoded frame dump (from v4l2decode.py --dump-first) to PNG for eyeballing the pixel layout.

usage: yuvdump2png.py DUMP.bin WIDTH HEIGHT OUT.png [--format nv12|gray] [--stride N]
Writes the luma plane as 8-bit grayscale (default) or a full NV12->RGB conversion. Run on the workstation
with Pillow available (e.g. a virtualenv with Pillow installed). Needs no other deps.
A correctly decoded NV12 frame shows the picture; a tiled MediaTek format (M21S/MM21: 16x32 blocks)
shows the picture scrambled into block-sized tiles.
"""
import argparse
from PIL import Image

ap = argparse.ArgumentParser()
ap.add_argument("dump")
ap.add_argument("width", type=int)
ap.add_argument("height", type=int)
ap.add_argument("out")
ap.add_argument("--format", choices=["nv12", "gray", "mm21"], default="gray",
                help="mm21: MediaTek 16x32-tiled luma (M21S/MM21) -> detile luma before viewing")
ap.add_argument("--stride", type=int, default=0)
ap.add_argument("--stats", action="store_true", help="print tile-boundary smoothness metric (|dy| at y%%32==31 vs elsewhere)")
a = ap.parse_args()
stride = a.stride or a.width
data = open(a.dump, "rb").read()


def detile_16x32(buf, w, h):
    """MM21/M21S luma: tiles of 16x32 bytes stored linearly, tile rows of 32 lines, row-major within a tile."""
    out = bytearray(w * h)
    tw, th = 16, 32
    tiles_per_row = w // tw
    for ty in range(h // th):
        for tx in range(tiles_per_row):
            base = (ty * tiles_per_row + tx) * tw * th
            for r in range(th):
                dst = (ty * th + r) * w + tx * tw
                out[dst:dst + tw] = buf[base + r * tw: base + (r + 1) * tw]
    return bytes(out)


def stats(img):
    px = img.load(); W, H = img.size
    vb = vn = 0; vbc = vnc = 0
    for yy in range(H - 1):
        for xx in range(0, W, 5):
            d = abs(px[xx, yy + 1] - px[xx, yy])
            if yy % 32 == 31: vb += d; vbc += 1
            else: vn += d; vnc += 1
    print("|dy| at y%%32==31: %.2f  elsewhere: %.2f  (ratio %.2f; ~1 = linear, >>1 = tiled)" % (vb / vbc, vn / vnc, (vb / vbc) / (vn / vnc)))


def detile_16x16(buf, w, h):
    """MM21 chroma: interleaved UV in 16x16-byte tiles (w = bytes per chroma row = luma width)."""
    out = bytearray(w * h)
    tw, th = 16, 16
    tiles_per_row = w // tw
    for ty in range(h // th):
        for tx in range(tiles_per_row):
            base = (ty * tiles_per_row + tx) * tw * th
            for r in range(th):
                dst = (ty * th + r) * w + tx * tw
                out[dst:dst + tw] = buf[base + r * tw: base + (r + 1) * tw]
    return bytes(out)


y = data[: stride * a.height]
if a.format == "mm21":
    y = detile_16x32(y, stride, a.height)
    uv = detile_16x16(data[stride * a.height: stride * a.height + stride * (a.height // 2)], stride, a.height // 2)
    u = bytes(uv[0::2]); v = bytes(uv[1::2])
    img = Image.frombytes("L", (stride, a.height), y)
    uimg = Image.frombytes("L", (stride // 2, a.height // 2), u).resize((stride, a.height))
    vimg = Image.frombytes("L", (stride // 2, a.height // 2), v).resize((stride, a.height))
    img = Image.merge("YCbCr", (img, uimg, vimg)).convert("RGB")
    if a.stats:
        stats(img.convert("L"))
    img.crop((0, 0, a.width, a.height)).save(a.out)
    print("wrote", a.out, "(mm21 detiled luma+chroma)")
    raise SystemExit(0)
img = Image.frombytes("L", (stride, a.height), y)
if a.format == "nv12":
    uv = data[stride * a.height: stride * a.height + stride * (a.height // 2)]
    u = bytes(uv[0::2])
    v = bytes(uv[1::2])
    uimg = Image.frombytes("L", (stride // 2, a.height // 2), u).resize((stride, a.height))
    vimg = Image.frombytes("L", (stride // 2, a.height // 2), v).resize((stride, a.height))
    img = Image.merge("YCbCr", (img, uimg, vimg)).convert("RGB")
img = img.crop((0, 0, a.width, a.height))
if a.stats:
    stats(img.convert("L"))
img.save(a.out)
print("wrote", a.out, img.size, "bytes in dump", len(data))
