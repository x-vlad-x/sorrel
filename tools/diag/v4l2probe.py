#!/usr/bin/env python3
"""Read-only V4L2 codec capability probe (stdlib only, Python 3.11+, aarch64/64-bit struct layouts).

v4l2probe.py v2 (2026-11-28) -- Furifox project.

What it does (ioctl only, no buffers are allocated, nothing is streamed):
  * VIDIOC_QUERYCAP, VIDIOC_ENUM_FMT on all four buffer types
  * VIDIOC_ENUM_FRAMESIZES for every enumerated format (compressed and raw)
  * VIDIOC_QUERY_EXT_CTRL walk with NEXT_CTRL|NEXT_COMPOUND (fallback: VIDIOC_QUERYCTRL walk,
    fallback: brute-force scan of the USER/CODEC/MTK ranges) + VIDIOC_QUERYMENU for menu controls
  * VIDIOC_TRY_FMT / VIDIOC_S_FMT / VIDIOC_G_FMT negotiation experiments on a private m2m context
    (every open() of an m2m node gets its own context; S_FMT without REQBUFS allocates nothing)
  * VIDIOC_REQBUFS(count=0) with MMAP/USERPTR/DMABUF to see which memory types are accepted
  * VIDIOC_SUBSCRIBE_EVENT for SOURCE_CHANGE / EOS
  * --buffer-test (opt-in, decoder only): on a private context S_FMT OUTPUT H264 1280x720, REQBUFS(2, MMAP),
    QUERYBUF + mmap of OUTPUT buffer 0, then S_FMT CAPTURE <raw fourcc>, REQBUFS(4, MMAP), QUERYBUF + mmap +
    EXPBUF of CAPTURE buffer 0, for NV12 / YV12 / MM21 / MT21 / M21S.  Everything is unmapped and freed with
    REQBUFS(0) before close(); no STREAMON, no data is queued.  (This is what FFmpeg's v4l2m2m does before
    the first frame, so it pinpoints where "capture buffer[0] initialization (Invalid argument)" comes from.)

Usage: python3 v4l2probe.py [--no-fmt-tests] [--buffer-test] /dev/video1 /dev/video2 ...
"""
import ctypes
import fcntl
import mmap
import os
import struct
import sys

VERSION = "v4l2probe.py v2.2 (2026-11-28; fixed EXPBUF size 64 and SUBSCRIBE_EVENT nr 90/91 -- v2.1 reported bogus ENOTTY for both)"

# ---------------------------------------------------------------- ioctl numbers
_IOC_NRBITS, _IOC_TYPEBITS, _IOC_SIZEBITS = 8, 8, 14
_IOC_NRSHIFT = 0
_IOC_TYPESHIFT = _IOC_NRSHIFT + _IOC_NRBITS
_IOC_SIZESHIFT = _IOC_TYPESHIFT + _IOC_TYPEBITS
_IOC_DIRSHIFT = _IOC_SIZESHIFT + _IOC_SIZEBITS
_IOC_WRITE, _IOC_READ = 1, 2


def _IOC(d, t, nr, size):
    return (d << _IOC_DIRSHIFT) | (ord(t) << _IOC_TYPESHIFT) | (nr << _IOC_NRSHIFT) | (size << _IOC_SIZESHIFT)


def _IOWR(t, nr, size):
    return _IOC(_IOC_READ | _IOC_WRITE, t, nr, size)


def _IOW(t, nr, size):
    return _IOC(_IOC_WRITE, t, nr, size)


def _IOR(t, nr, size):
    return _IOC(_IOC_READ, t, nr, size)


# struct sizes on 64-bit (aarch64)
SZ_CAPABILITY = 104
SZ_FMTDESC = 64
SZ_FORMAT = 208          # u32 type + 4 pad + 200-byte union (8-aligned)
SZ_REQUESTBUFFERS = 20
SZ_QUERYCTRL = 68
SZ_QUERYMENU = 44        # packed
SZ_FRMSIZEENUM = 44
SZ_FRMIVALENUM = 52
SZ_QUERY_EXT_CTRL = 232
SZ_EVENT_SUBSCRIPTION = 32
SZ_BUFFER = 88           # struct v4l2_buffer, 64-bit (timeval is 16 bytes, m union is 8 bytes)
SZ_PLANE = 64            # struct v4l2_plane, 64-bit
SZ_EXPORTBUFFER = 64        # struct v4l2_exportbuffer: 5 x u32 + reserved[11]

VIDIOC_QUERYCAP = _IOR("V", 0, SZ_CAPABILITY)
VIDIOC_ENUM_FMT = _IOWR("V", 2, SZ_FMTDESC)
VIDIOC_G_FMT = _IOWR("V", 4, SZ_FORMAT)
VIDIOC_S_FMT = _IOWR("V", 5, SZ_FORMAT)
VIDIOC_REQBUFS = _IOWR("V", 8, SZ_REQUESTBUFFERS)
VIDIOC_QUERYBUF = _IOWR("V", 9, SZ_BUFFER)
VIDIOC_EXPBUF = _IOWR("V", 16, SZ_EXPORTBUFFER)
VIDIOC_QUERYCTRL = _IOWR("V", 36, SZ_QUERYCTRL)
VIDIOC_QUERYMENU = _IOWR("V", 37, SZ_QUERYMENU)
VIDIOC_TRY_FMT = _IOWR("V", 64, SZ_FORMAT)
VIDIOC_ENUM_FRAMESIZES = _IOWR("V", 74, SZ_FRMSIZEENUM)
VIDIOC_ENUM_FRAMEINTERVALS = _IOWR("V", 75, SZ_FRMIVALENUM)
VIDIOC_SUBSCRIBE_EVENT = _IOW("V", 90, SZ_EVENT_SUBSCRIPTION)
VIDIOC_UNSUBSCRIBE_EVENT = _IOW("V", 91, SZ_EVENT_SUBSCRIPTION)
VIDIOC_QUERY_EXT_CTRL = _IOWR("V", 103, SZ_QUERY_EXT_CTRL)

assert VIDIOC_QUERYCAP == 0x80685600 and VIDIOC_ENUM_FMT == 0xC0405602, "ioctl encoding self-check failed"

V4L2_BUF_TYPE_VIDEO_CAPTURE = 1
V4L2_BUF_TYPE_VIDEO_OUTPUT = 2
V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE = 9
V4L2_BUF_TYPE_VIDEO_OUTPUT_MPLANE = 10
BUFTYPES = (
    ("OUTPUT_MPLANE", V4L2_BUF_TYPE_VIDEO_OUTPUT_MPLANE),
    ("CAPTURE_MPLANE", V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE),
    ("OUTPUT", V4L2_BUF_TYPE_VIDEO_OUTPUT),
    ("CAPTURE", V4L2_BUF_TYPE_VIDEO_CAPTURE),
)

V4L2_MEMORY_MMAP, V4L2_MEMORY_USERPTR, V4L2_MEMORY_DMABUF = 1, 2, 4

V4L2_FRMSIZE_TYPE_DISCRETE, V4L2_FRMSIZE_TYPE_CONTINUOUS, V4L2_FRMSIZE_TYPE_STEPWISE = 1, 2, 3

V4L2_CTRL_FLAG_NEXT_CTRL = 0x80000000
V4L2_CTRL_FLAG_NEXT_COMPOUND = 0x40000000
V4L2_CID_USER_BASE = 0x00980900
V4L2_CID_CODEC_BASE = 0x00990900  # a.k.a. V4L2_CID_MPEG_BASE
V4L2_CID_CAMERA_CLASS_BASE = 0x009A0900
V4L2_CID_PRIVATE_BASE = 0x08000000

CAPS = {
    0x00000001: "VIDEO_CAPTURE", 0x00000002: "VIDEO_OUTPUT", 0x00000004: "VIDEO_OVERLAY",
    0x00000010: "VBI_CAPTURE", 0x00000020: "VBI_OUTPUT", 0x00000100: "RDS_CAPTURE",
    0x00000200: "VIDEO_OUTPUT_OVERLAY", 0x00001000: "VIDEO_CAPTURE_MPLANE",
    0x00002000: "VIDEO_OUTPUT_MPLANE", 0x00004000: "VIDEO_M2M_MPLANE", 0x00008000: "VIDEO_M2M",
    0x00010000: "TUNER", 0x00020000: "AUDIO", 0x00040000: "RADIO", 0x00080000: "MODULATOR",
    0x00100000: "SDR_CAPTURE", 0x00200000: "EXT_PIX_FORMAT", 0x00400000: "SDR_OUTPUT",
    0x00800000: "META_CAPTURE", 0x01000000: "READWRITE", 0x02000000: "ASYNCIO",
    0x04000000: "STREAMING", 0x08000000: "META_OUTPUT", 0x10000000: "TOUCH",
    0x20000000: "IO_MC", 0x80000000: "DEVICE_CAPS",
}

FMT_FLAGS = {1: "COMPRESSED", 2: "EMULATED", 4: "CONTINUOUS_BYTESTREAM", 8: "DYN_RESOLUTION",
             0x10: "ENC_CAP_FRAME_INTERVAL", 0x20: "CSC_COLORSPACE", 0x40: "CSC_XFER_FUNC",
             0x80: "CSC_YCBCR_ENC", 0x100: "CSC_QUANTIZATION"}

CTRL_TYPES = {1: "INTEGER", 2: "BOOLEAN", 3: "MENU", 4: "BUTTON", 5: "INTEGER64", 6: "CTRL_CLASS",
              7: "STRING", 8: "BITMASK", 9: "INTEGER_MENU", 0x0100: "U8", 0x0101: "U16", 0x0102: "U32",
              0x0106: "AREA", 0x0200: "H264_SPS", 0x0201: "H264_PPS", 0x0202: "H264_SCALING_MATRIX",
              0x0203: "H264_SLICE_PARAMS", 0x0204: "H264_DECODE_PARAMS", 0x0205: "H264_PRED_WEIGHTS",
              0x0240: "FWHT_PARAMS", 0x0250: "VP8_FRAME", 0x0260: "MPEG2_QUANTISATION",
              0x0261: "MPEG2_SEQUENCE", 0x0262: "MPEG2_PICTURE", 0x0270: "VP9_COMPRESSED_HDR",
              0x0271: "VP9_FRAME", 0x0280: "HEVC_SPS", 0x0281: "HEVC_PPS", 0x0282: "HEVC_SLICE_PARAMS",
              0x0283: "HEVC_SCALING_MATRIX", 0x0284: "HEVC_DECODE_PARAMS"}

CTRL_FLAGS = {1: "DISABLED", 2: "GRABBED", 4: "READ_ONLY", 8: "UPDATE", 0x10: "INACTIVE", 0x20: "SLIDER",
              0x40: "WRITE_ONLY", 0x80: "VOLATILE", 0x100: "HAS_PAYLOAD", 0x200: "EXECUTE_ON_WRITE",
              0x400: "MODIFY_LAYOUT", 0x800: "DYNAMIC_ARRAY"}

COLORSPACES = {0: "DEFAULT", 1: "SMPTE170M", 2: "SMPTE240M", 3: "REC709", 4: "BT878", 5: "470_SYSTEM_M",
               6: "470_SYSTEM_BG", 7: "JPEG", 8: "SRGB", 9: "OPRGB", 10: "BT2020", 11: "RAW", 12: "DCI_P3"}
FIELDS = {0: "ANY", 1: "NONE", 2: "TOP", 3: "BOTTOM", 4: "INTERLACED", 5: "SEQ_TB", 6: "SEQ_BT",
          7: "ALTERNATE", 8: "INTERLACED_TB", 9: "INTERLACED_BT"}


def fourcc(v):
    return "".join(chr((v >> (8 * i)) & 0xFF) if 32 <= ((v >> (8 * i)) & 0xFF) < 127 else "." for i in range(4))


def flags_str(v, table):
    out = [n for b, n in table.items() if v & b]
    rest = v & ~sum(table)
    if rest:
        out.append(hex(rest))
    return ",".join(out) or "-"


def decode_caps(c):
    return " ".join(n for b, n in CAPS.items() if c & b) or hex(c)


def cstr(buf, off, n):
    return bytes(buf[off:off + n]).split(b"\0")[0].decode(errors="replace")


# ---------------------------------------------------------------- basic queries
def querycap(fd):
    buf = bytearray(SZ_CAPABILITY)
    fcntl.ioctl(fd, VIDIOC_QUERYCAP, buf)
    driver, card, bus = cstr(buf, 0, 16), cstr(buf, 16, 32), cstr(buf, 48, 32)
    version, caps, devcaps = struct.unpack_from("<III", buf, 80)
    return driver, card, bus, version, caps, devcaps


def enum_fmt(fd, buftype):
    out = []
    for idx in range(128):
        buf = bytearray(SZ_FMTDESC)
        struct.pack_into("<II", buf, 0, idx, buftype)
        try:
            fcntl.ioctl(fd, VIDIOC_ENUM_FMT, buf)
        except OSError:
            break
        _, _, flags = struct.unpack_from("<III", buf, 0)
        desc = cstr(buf, 12, 32)
        pix = struct.unpack_from("<I", buf, 44)[0]
        out.append((pix, desc, flags))
    return out


def enum_framesizes(fd, pix):
    """Returns list of dicts describing frame sizes for a pixel format."""
    res = []
    for idx in range(64):
        buf = bytearray(SZ_FRMSIZEENUM)
        struct.pack_into("<II", buf, 0, idx, pix)
        try:
            fcntl.ioctl(fd, VIDIOC_ENUM_FRAMESIZES, buf)
        except OSError as e:
            if idx == 0:
                return [{"error": os.strerror(e.errno)}]
            break
        typ = struct.unpack_from("<I", buf, 8)[0]
        if typ == V4L2_FRMSIZE_TYPE_DISCRETE:
            w, h = struct.unpack_from("<II", buf, 12)
            res.append({"type": "DISCRETE", "w": w, "h": h})
        else:
            minw, maxw, stepw, minh, maxh, steph = struct.unpack_from("<6I", buf, 12)
            res.append({"type": "STEPWISE" if typ == V4L2_FRMSIZE_TYPE_STEPWISE else "CONTINUOUS",
                        "min_w": minw, "max_w": maxw, "step_w": stepw,
                        "min_h": minh, "max_h": maxh, "step_h": steph})
            break  # stepwise/continuous have exactly one entry
    return res


def fmt_framesizes(fs):
    parts = []
    for e in fs:
        if "error" in e:
            parts.append("ENUM_FRAMESIZES: " + e["error"])
        elif e["type"] == "DISCRETE":
            parts.append(f"{e['w']}x{e['h']}")
        else:
            parts.append(f"{e['type']} {e['min_w']}x{e['min_h']} .. {e['max_w']}x{e['max_h']} "
                         f"step {e['step_w']}x{e['step_h']}")
    return "; ".join(parts) if parts else "(none)"


def enum_frameintervals(fd, pix, w, h):
    buf = bytearray(SZ_FRMIVALENUM)
    struct.pack_into("<IIII", buf, 0, 0, pix, w, h)
    try:
        fcntl.ioctl(fd, VIDIOC_ENUM_FRAMEINTERVALS, buf)
    except OSError as e:
        return f"ENUM_FRAMEINTERVALS: {os.strerror(e.errno)}"
    typ = struct.unpack_from("<I", buf, 16)[0]
    if typ == 1:
        n, d = struct.unpack_from("<II", buf, 20)
        return f"DISCRETE {n}/{d}"
    mn_n, mn_d, mx_n, mx_d, st_n, st_d = struct.unpack_from("<6I", buf, 20)
    return f"{'STEPWISE' if typ == 3 else 'CONTINUOUS'} {mn_n}/{mn_d} .. {mx_n}/{mx_d} step {st_n}/{st_d}"


# ---------------------------------------------------------------- controls
def querymenu(fd, cid, lo, hi, int_menu):
    items = []
    for i in range(lo, hi + 1):
        buf = bytearray(SZ_QUERYMENU)
        struct.pack_into("<II", buf, 0, cid, i)
        try:
            fcntl.ioctl(fd, VIDIOC_QUERYMENU, buf)
        except OSError:
            continue
        if int_menu:
            items.append((i, str(struct.unpack_from("<q", buf, 8)[0])))
        else:
            items.append((i, cstr(buf, 8, 32)))
    return items


def _parse_ext_ctrl(buf):
    cid, typ = struct.unpack_from("<II", buf, 0)
    name = cstr(buf, 8, 32)
    mn, mx, step, dflt = struct.unpack_from("<qqQq", buf, 40)
    flags, elem_size, elems, ndims = struct.unpack_from("<IIII", buf, 72)
    dims = struct.unpack_from("<4I", buf, 88)[:ndims]
    return dict(id=cid, type=typ, name=name, min=mn, max=mx, step=step, default=dflt, flags=flags,
                elem_size=elem_size, elems=elems, dims=dims)


def _parse_ctrl(buf):
    cid, typ = struct.unpack_from("<II", buf, 0)
    name = cstr(buf, 8, 32)
    mn, mx, step, dflt, flags = struct.unpack_from("<iiiiI", buf, 40)
    return dict(id=cid, type=typ, name=name, min=mn, max=mx, step=step, default=dflt, flags=flags,
                elem_size=0, elems=1, dims=())


def query_controls(fd):
    """Walk all controls. Returns (list_of_ctrl_dicts, method_string)."""
    ctrls = []
    # 1) QUERY_EXT_CTRL with NEXT_CTRL|NEXT_COMPOUND
    cid = 0
    ok = True
    for _ in range(1024):
        buf = bytearray(SZ_QUERY_EXT_CTRL)
        struct.pack_into("<I", buf, 0, cid | V4L2_CTRL_FLAG_NEXT_CTRL | V4L2_CTRL_FLAG_NEXT_COMPOUND)
        try:
            fcntl.ioctl(fd, VIDIOC_QUERY_EXT_CTRL, buf)
        except OSError as e:
            if e.errno not in (22, 25, 61, 95) and not ctrls:  # EINVAL/ENOTTY/ENODATA/EOPNOTSUPP
                ok = False
            break
        c = _parse_ext_ctrl(buf)
        if c["id"] <= cid:
            break
        ctrls.append(c)
        cid = c["id"]
    if ctrls:
        return ctrls, "VIDIOC_QUERY_EXT_CTRL NEXT_CTRL|NEXT_COMPOUND walk"
    # 2) QUERYCTRL with NEXT_CTRL
    cid = 0
    for _ in range(1024):
        buf = bytearray(SZ_QUERYCTRL)
        struct.pack_into("<I", buf, 0, cid | V4L2_CTRL_FLAG_NEXT_CTRL)
        try:
            fcntl.ioctl(fd, VIDIOC_QUERYCTRL, buf)
        except OSError:
            break
        c = _parse_ctrl(buf)
        if c["id"] <= cid:
            break
        ctrls.append(c)
        cid = c["id"]
    if ctrls:
        return ctrls, "VIDIOC_QUERYCTRL NEXT_CTRL walk"
    # 3) brute-force scan of common ranges (driver might not support NEXT_CTRL)
    ranges = [(V4L2_CID_USER_BASE, 0x100), (V4L2_CID_CODEC_BASE, 0x400), (V4L2_CID_CAMERA_CLASS_BASE, 0x80),
              (V4L2_CID_PRIVATE_BASE, 0x100)]
    for base, n in ranges:
        for cid in range(base, base + n):
            buf = bytearray(SZ_QUERY_EXT_CTRL)
            struct.pack_into("<I", buf, 0, cid)
            try:
                fcntl.ioctl(fd, VIDIOC_QUERY_EXT_CTRL, buf)
            except OSError:
                continue
            ctrls.append(_parse_ext_ctrl(buf))
    return ctrls, "brute-force VIDIOC_QUERY_EXT_CTRL scan of USER/CODEC/CAMERA/PRIVATE ranges" + \
        ("" if ok else " (NEXT_CTRL walk returned an unexpected errno)")


def cid_class_name(cid):
    cls = cid & 0x0FFF0000
    return {0x00980000: "USER", 0x00990000: "CODEC", 0x009A0000: "CAMERA", 0x009B0000: "FM_TX",
            0x009C0000: "FLASH", 0x009D0000: "JPEG", 0x009E0000: "IMAGE_SOURCE", 0x009F0000: "IMAGE_PROC",
            0x00A00000: "DV", 0x00A10000: "FM_RX", 0x00A20000: "RF_TUNER", 0x00A30000: "DETECT",
            0x00A40000: "CODEC_STATELESS", 0x00A50000: "COLORIMETRY"}.get(cls, "PRIVATE" if cid >= V4L2_CID_PRIVATE_BASE else hex(cls))


def print_controls(fd, indent="  "):
    ctrls, method = query_controls(fd)
    print(f"{indent}controls ({len(ctrls)}) via {method}:")
    for c in ctrls:
        tname = CTRL_TYPES.get(c["type"], hex(c["type"]))
        rel = c["id"] - V4L2_CID_CODEC_BASE if (c["id"] & 0xFFFF0000) == 0x00990000 else None
        off = f" (CODEC_BASE+{rel})" if rel is not None and 0 <= rel < 0x10000 else ""
        if c["type"] == 6:
            print(f"{indent}  -- class {c['id']:#010x} {c['name']!r}")
            continue
        extra = ""
        if c["elems"] > 1 or c["elem_size"] > 8 or c["dims"]:
            extra = f" elems={c['elems']} elem_size={c['elem_size']} dims={list(c['dims'])}"
        print(f"{indent}  {c['id']:#010x}{off} {c['name']!r} type={tname} min={c['min']} max={c['max']} "
              f"step={c['step']} default={c['default']} flags={flags_str(c['flags'], CTRL_FLAGS)}{extra}")
        if c["type"] in (3, 9) and c["max"] - c["min"] < 256:
            for i, nm in querymenu(fd, c["id"], c["min"], c["max"], c["type"] == 9):
                mark = " *" if i == c["default"] else ""
                print(f"{indent}      [{i}] {nm}{mark}")
    return ctrls


# ---------------------------------------------------------------- formats (G/S/TRY_FMT)
def make_format_mplane(buftype, pix, w, h, nplanes=1, field=1):
    buf = bytearray(SZ_FORMAT)
    struct.pack_into("<I", buf, 0, buftype)
    struct.pack_into("<IIIII", buf, 8, w, h, pix, field, 0)
    struct.pack_into("<B", buf, 8 + 180, nplanes)
    return buf


def parse_format_mplane(buf):
    w, h, pix, field, cs = struct.unpack_from("<IIIII", buf, 8)
    nplanes, flags, ycbcr, quant, xfer = struct.unpack_from("<BBBBB", buf, 8 + 180)
    planes = []
    for i in range(min(nplanes, 8)):
        sizeimage, bpl = struct.unpack_from("<II", buf, 8 + 20 + i * 20)
        planes.append((sizeimage, bpl))
    return dict(w=w, h=h, pix=pix, field=field, colorspace=cs, nplanes=nplanes, flags=flags,
                ycbcr=ycbcr, quant=quant, xfer=xfer, planes=planes)


def fmt_str(f):
    pl = " ".join(f"[{i}] size={s} bpl={b}" for i, (s, b) in enumerate(f["planes"]))
    return (f"{fourcc(f['pix'])} {f['w']}x{f['h']} field={FIELDS.get(f['field'], f['field'])} "
            f"cs={COLORSPACES.get(f['colorspace'], f['colorspace'])} ycbcr={f['ycbcr']} quant={f['quant']} "
            f"xfer={f['xfer']} planes={f['nplanes']} {pl}")


def do_fmt(fd, req, buf):
    try:
        fcntl.ioctl(fd, req, buf)
        return parse_format_mplane(buf), None
    except OSError as e:
        return None, os.strerror(e.errno)


def g_fmt(fd, buftype):
    buf = bytearray(SZ_FORMAT)
    struct.pack_into("<I", buf, 0, buftype)
    return do_fmt(fd, VIDIOC_G_FMT, buf)


def fmt_experiments(dev, is_encoder, out_fmts, cap_fmts):
    """Each experiment uses a FRESH open() so S_FMT state never leaks between tests."""
    comp_type = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE if is_encoder else V4L2_BUF_TYPE_VIDEO_OUTPUT_MPLANE
    raw_type = V4L2_BUF_TYPE_VIDEO_OUTPUT_MPLANE if is_encoder else V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE
    comp_name = "CAPTURE" if is_encoder else "OUTPUT"
    raw_name = "OUTPUT" if is_encoder else "CAPTURE"
    codecs = [p for p, _, fl in (cap_fmts if is_encoder else out_fmts) if fl & 1]
    raws = [p for p, _, fl in (out_fmts if is_encoder else cap_fmts) if not fl & 1]

    print("  format negotiation experiments (fresh fd per test; S_FMT only, no REQBUFS):")
    fd = os.open(dev, os.O_RDWR | os.O_NONBLOCK)
    try:
        for name, t in ((comp_name, comp_type), (raw_name, raw_type)):
            f, err = g_fmt(fd, t)
            print(f"    default G_FMT {name}: {fmt_str(f) if f else err}")
    finally:
        os.close(fd)

    sizes = [(1920, 1080), (3840, 2160), (4096, 2304), (7680, 4320), (64, 64), (320, 240)]
    for pix in codecs:
        for (w, h) in sizes:
            fd = os.open(dev, os.O_RDWR | os.O_NONBLOCK)
            try:
                tf, terr = do_fmt(fd, VIDIOC_TRY_FMT, make_format_mplane(comp_type, pix, w, h))
                sf, serr = do_fmt(fd, VIDIOC_S_FMT, make_format_mplane(comp_type, pix, w, h))
                tdesc = f"{tf['w']}x{tf['h']} {fourcc(tf['pix'])} size={tf['planes'][0][0] if tf['planes'] else '?'}" if tf else f"ERR {terr}"
                sdesc = f"{sf['w']}x{sf['h']} {fourcc(sf['pix'])} size={sf['planes'][0][0] if sf['planes'] else '?'}" if sf else f"ERR {serr}"
                line = f"    {comp_name} S_FMT {fourcc(pix)} {w}x{h}: TRY-> {tdesc} | SET-> {sdesc}"
                if sf and (sf["w"], sf["h"]) != (w, h):
                    line += "  <-- CLAMPED/ADJUSTED"
                if sf and (w, h) in ((1920, 1080), (3840, 2160)):
                    gf, gerr = g_fmt(fd, raw_type)
                    line += f"\n        then G_FMT {raw_name}: {fmt_str(gf) if gf else gerr}"
                print(line)
            finally:
                os.close(fd)

    # raw-side experiments: for the decoder set H264 OUTPUT then try each CAPTURE raw format;
    # for the encoder try each raw OUTPUT format at 1080p and 4K.
    first_codec = next((p for p in codecs if fourcc(p) == "H264"), codecs[0] if codecs else None)
    for pix in raws:
        for (w, h) in ((1920, 1080), (3840, 2160)):
            fd = os.open(dev, os.O_RDWR | os.O_NONBLOCK)
            try:
                if first_codec is not None and not is_encoder:
                    do_fmt(fd, VIDIOC_S_FMT, make_format_mplane(comp_type, first_codec, w, h))
                nplanes = 2 if fourcc(pix) in ("NM12", "NM21", "MM21", "MT21", "M21S") else (3 if fourcc(pix) in ("YM12", "YM21") else 1)
                sf, serr = do_fmt(fd, VIDIOC_S_FMT, make_format_mplane(raw_type, pix, w, h, nplanes))
                if sf:
                    note = "" if (sf["w"], sf["h"]) == (w, h) else "  <-- ADJUSTED"
                    pl = " ".join(f"[{i}] size={s} bpl={b}" for i, (s, b) in enumerate(sf["planes"]))
                    print(f"    {raw_name} S_FMT {fourcc(pix)} {w}x{h}: -> {fourcc(sf['pix'])} {sf['w']}x{sf['h']} planes={sf['nplanes']} {pl}{note}")
                else:
                    print(f"    {raw_name} S_FMT {fourcc(pix)} {w}x{h}: ERR {serr}")
            finally:
                os.close(fd)


# ---------------------------------------------------------------- misc probes
def reqbufs_probe(dev, buftypes):
    print("  REQBUFS(count=0) memory-type probe (frees nothing, allocates nothing):")
    for name, t in buftypes:
        res = []
        for mname, m in (("MMAP", V4L2_MEMORY_MMAP), ("USERPTR", V4L2_MEMORY_USERPTR), ("DMABUF", V4L2_MEMORY_DMABUF)):
            fd = os.open(dev, os.O_RDWR | os.O_NONBLOCK)
            try:
                buf = bytearray(SZ_REQUESTBUFFERS)
                struct.pack_into("<III", buf, 0, 0, t, m)
                try:
                    fcntl.ioctl(fd, VIDIOC_REQBUFS, buf)
                    res.append(f"{mname}=ok")
                except OSError as e:
                    res.append(f"{mname}={os.strerror(e.errno)}")
            finally:
                os.close(fd)
        print(f"    {name}: {' '.join(res)}")


def event_probe(fd):
    out = []
    for name, typ in (("SOURCE_CHANGE", 5), ("EOS", 2), ("CTRL(any)", 3)):
        buf = bytearray(SZ_EVENT_SUBSCRIPTION)
        struct.pack_into("<III", buf, 0, typ, 0, 0)
        try:
            fcntl.ioctl(fd, VIDIOC_SUBSCRIBE_EVENT, buf)
            out.append(f"{name}=ok")
            fcntl.ioctl(fd, VIDIOC_UNSUBSCRIBE_EVENT, buf)
        except OSError as e:
            out.append(f"{name}={os.strerror(e.errno)}")
    print("  SUBSCRIBE_EVENT: " + " ".join(out))


# ---------------------------------------------------------------- buffer test (opt-in)
def _reqbufs(fd, buftype, memory, count):
    buf = bytearray(SZ_REQUESTBUFFERS)
    struct.pack_into("<III", buf, 0, count, buftype, memory)
    fcntl.ioctl(fd, VIDIOC_REQBUFS, buf)
    return struct.unpack_from("<I", buf, 0)[0]


def _querybuf_mplane(fd, buftype, index, memory=V4L2_MEMORY_MMAP):
    planes = ctypes.create_string_buffer(SZ_PLANE * 8)
    buf = ctypes.create_string_buffer(SZ_BUFFER)
    struct.pack_into("<II", buf, 0, index, buftype)
    struct.pack_into("<I", buf, 60, memory)
    struct.pack_into("<Q", buf, 64, ctypes.addressof(planes))
    struct.pack_into("<I", buf, 72, 8)  # length = number of planes available
    fcntl.ioctl(fd, VIDIOC_QUERYBUF, buf)
    flags = struct.unpack_from("<I", buf, 12)[0]
    nplanes = struct.unpack_from("<I", buf, 72)[0]
    out = []
    for i in range(min(nplanes, 8)):
        bytesused, length = struct.unpack_from("<II", planes, i * SZ_PLANE)
        mem_offset = struct.unpack_from("<I", planes, i * SZ_PLANE + 8)[0]
        data_offset = struct.unpack_from("<I", planes, i * SZ_PLANE + 16)[0]
        out.append(dict(length=length, mem_offset=mem_offset, data_offset=data_offset, bytesused=bytesused))
    return flags, out


def _expbuf(fd, buftype, index, plane):
    buf = bytearray(SZ_EXPORTBUFFER)
    struct.pack_into("<IIII", buf, 0, buftype, index, plane, os.O_RDWR | os.O_CLOEXEC)
    fcntl.ioctl(fd, VIDIOC_EXPBUF, buf)
    return struct.unpack_from("<i", buf, 16)[0]


def _try_mmap(fd, plane):
    try:
        m = mmap.mmap(fd, plane["length"], flags=mmap.MAP_SHARED, prot=mmap.PROT_READ | mmap.PROT_WRITE, offset=plane["mem_offset"])
        m.close()
        return "mmap ok"
    except (OSError, ValueError) as e:
        return f"mmap FAILED: {e}"


def buffer_test(dev, codec_pix, raw_fourccs, w=1280, h=720):
    """Decoder-only: mimic FFmpeg/GStreamer buffer setup on a private context, then free everything."""
    print(f"  buffer test (private context, {fourcc(codec_pix)} {w}x{h}, MMAP; freed with REQBUFS(0) afterwards):")
    OUT, CAP = V4L2_BUF_TYPE_VIDEO_OUTPUT_MPLANE, V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE
    for raw in raw_fourccs:
        fd = os.open(dev, os.O_RDWR | os.O_NONBLOCK)
        try:
            fmtbuf = make_format_mplane(OUT, codec_pix, w, h)
            struct.pack_into("<I", fmtbuf, 8 + 20, 2 * 1024 * 1024)  # plane_fmt[0].sizeimage: coded buffer size
            sf, err = do_fmt(fd, VIDIOC_S_FMT, fmtbuf)
            if not sf:
                print(f"    OUTPUT S_FMT failed: {err}")
                continue
            print(f"    OUTPUT  S_FMT {fourcc(codec_pix)} {w}x{h} sizeimage=2MiB -> sizeimage={sf['planes'][0][0] if sf['planes'] else '?'}")
            try:
                n = _reqbufs(fd, OUT, V4L2_MEMORY_MMAP, 2)
            except OSError as e:
                n = None
                print(f"    OUTPUT  REQBUFS(2, MMAP) FAILED: {os.strerror(e.errno)}")
            if n is not None:
                try:
                    flags, planes = _querybuf_mplane(fd, OUT, 0)
                    pl = "; ".join(f"len={p['length']} off={p['mem_offset']:#x} {_try_mmap(fd, p)}" for p in planes)
                    print(f"    OUTPUT  REQBUFS(2)->{n} QUERYBUF[0] flags={flags:#x} planes={len(planes)}: {pl}")
                except OSError as e:
                    print(f"    OUTPUT  REQBUFS(2)->{n} QUERYBUF[0] FAILED: {os.strerror(e.errno)}")
            nplanes = 2 if fourcc(raw) in ("NM12", "NM21", "MM21", "MT21", "M21S") else 1
            cf, err = do_fmt(fd, VIDIOC_S_FMT, make_format_mplane(CAP, raw, w, h, nplanes))
            if not cf:
                print(f"    CAPTURE S_FMT {fourcc(raw)}: FAILED {err}")
            else:
                planes_desc = " ".join(f"[{i}] size={s} bpl={b}" for i, (s, b) in enumerate(cf["planes"]))
                print(f"    CAPTURE S_FMT {fourcc(raw)} {w}x{h} -> {fourcc(cf['pix'])} {cf['w']}x{cf['h']} planes={cf['nplanes']} {planes_desc}")
                try:
                    n = _reqbufs(fd, CAP, V4L2_MEMORY_MMAP, 4)
                    print(f"    CAPTURE REQBUFS(4, MMAP) -> {n} buffers")
                    try:
                        flags, planes = _querybuf_mplane(fd, CAP, 0)
                        for i, p in enumerate(planes):
                            try:
                                dfd = _expbuf(fd, CAP, 0, i)
                                os.close(dfd)
                                exp = "EXPBUF ok (dma-buf fd)"
                            except OSError as e:
                                exp = f"EXPBUF FAILED: {os.strerror(e.errno)}"
                            print(f"      QUERYBUF[0] plane {i}: len={p['length']} off={p['mem_offset']:#x} data_off={p['data_offset']} "
                                  f"flags={flags:#x} -> {_try_mmap(fd, p)}; {exp}")
                    except OSError as e:
                        print(f"      QUERYBUF[0] FAILED: {os.strerror(e.errno)}")
                except OSError as e:
                    print(f"    CAPTURE REQBUFS(4, MMAP) FAILED: {os.strerror(e.errno)}")
                    try:
                        n = _reqbufs(fd, CAP, V4L2_MEMORY_DMABUF, 4)
                        print(f"    CAPTURE REQBUFS(4, DMABUF) -> {n} buffers (DMABUF import mode accepted)")
                    except OSError as e2:
                        print(f"    CAPTURE REQBUFS(4, DMABUF) FAILED: {os.strerror(e2.errno)}")
            for t in (CAP, OUT):
                try:
                    _reqbufs(fd, t, V4L2_MEMORY_MMAP, 0)
                except OSError:
                    pass
        finally:
            os.close(fd)


# ---------------------------------------------------------------- main
def probe(dev, fmt_tests=True, buf_test=False):
    try:
        fd = os.open(dev, os.O_RDWR | os.O_NONBLOCK)
    except OSError as e:
        print(f"{dev}: open failed: {e}")
        return
    try:
        d, card, bus, ver, caps, devcaps = querycap(fd)
        print(f"{dev}: driver={d} card={card!r} bus={bus} version={ver >> 16}.{(ver >> 8) & 0xff}.{ver & 0xff}")
        print(f"  capabilities: {decode_caps(caps)}")
        print(f"  device_caps : {decode_caps(devcaps)}")
        all_fmts = {}
        for name, t in BUFTYPES:
            fmts = enum_fmt(fd, t)
            all_fmts[t] = fmts
            if fmts:
                print(f"  {name} formats ({len(fmts)}):")
                for pix, desc, fl in fmts:
                    fs = enum_framesizes(fd, pix)
                    print(f"    {fourcc(pix):<6} {desc:<36} {flags_str(fl, FMT_FLAGS):<22} framesizes: {fmt_framesizes(fs)}")
                    if fl & 0x10 and fs and "error" not in fs[0]:  # ENC_CAP_FRAME_INTERVAL
                        e = fs[0]
                        w, h = (e["w"], e["h"]) if e["type"] == "DISCRETE" else (e["max_w"], e["max_h"])
                        print(f"           frameintervals @ {w}x{h}: {enum_frameintervals(fd, pix, w, h)}")
        event_probe(fd)
        print_controls(fd)
        is_m2m = bool(devcaps & 0x4000 or devcaps & 0x8000)
        out_fmts = all_fmts.get(V4L2_BUF_TYPE_VIDEO_OUTPUT_MPLANE) or []
        cap_fmts = all_fmts.get(V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE) or []
    except OSError as e:
        print(f"{dev}: ioctl failed: {e}")
        return
    finally:
        os.close(fd)
    if is_m2m and out_fmts and cap_fmts:
        is_encoder = any(fl & 1 for _, _, fl in cap_fmts) and not any(fl & 1 for _, _, fl in out_fmts)
        print(f"  role: {'ENCODER' if is_encoder else 'DECODER'} (m2m mplane)")
        reqbufs_probe(dev, BUFTYPES[:2])
        if fmt_tests:
            fmt_experiments(dev, is_encoder, out_fmts, cap_fmts)
        if buf_test and not is_encoder:
            h264 = next((p for p, _, fl in out_fmts if fourcc(p) == "H264"), None)
            raws = [p for p, _, _ in cap_fmts if fourcc(p) in ("NV12", "YV12", "MM21", "MT21", "M21S")]
            if h264 is not None and raws:
                buffer_test(dev, h264, raws)


def main(argv):
    fmt_tests = True
    buf_test = False
    devs = []
    for a in argv:
        if a == "--no-fmt-tests":
            fmt_tests = False
        elif a == "--buffer-test":
            buf_test = True
        elif a in ("-h", "--help"):
            print(__doc__)
            return 0
        else:
            devs.append(a)
    if not devs:
        print(__doc__)
        return 1
    print(f"# {VERSION}  python {sys.version.split()[0]}  kernel {os.uname().release} {os.uname().machine}")
    for dev in devs:
        probe(dev, fmt_tests, buf_test)
        print()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
